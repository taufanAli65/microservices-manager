#!/usr/bin/env bash
# MARS Pure Bash Stdio MCP Server (JSON-RPC 2.0 over stdin/stdout)
# Enforces strict workspace isolation and uses an in-process SQLite fast-path
# for mars_graph_deps, mars_graph_impact, and mars_graph_query.

set -u

MARS_BIN="__MARS_BIN__"
if [ ! -x "$MARS_BIN" ] && command -v mars >/dev/null 2>&1; then
    MARS_BIN="$(command -v mars)"
fi

export NO_COLOR=1

# Resolve MARS_ROOT and load minimal modules once at startup for fast-path queries
_resolve_mars_root() {
    local src="$MARS_BIN"
    while [ -L "$src" ]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" >/dev/null 2>&1 && pwd)"
        src="$(readlink "$src")"
        case "$src" in
            /*) ;;
            *) src="$dir/$src" ;;
        esac
    done
    cd -P "$(dirname "$src")" >/dev/null 2>&1 && pwd
}

MARS_ROOT="$(_resolve_mars_root)"
export MARS_ROOT

FAST_PATH_READY=0
if [ -f "$MARS_ROOT/lib/core/constants.sh" ] && [ -f "$MARS_ROOT/lib/graph/query.sh" ]; then
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/core/constants.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/core/utils.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/core/git.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/core/config.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/core/context.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/graph/db.sh"
    # shellcheck source=/dev/null
    source "$MARS_ROOT/lib/graph/query.sh"
    FAST_PATH_READY=1
fi

# Workspace roots captured during MCP initialize (one path per line)
MCP_WORKSPACE_ROOTS=""

_jsonrpc_result() {
    local id_json="$1"
    local result_json="$2"
    jq -c -n --argjson id "$id_json" --argjson res "$result_json" \
        '{"jsonrpc":"2.0","id":$id,"result":$res}'
}

_jsonrpc_error() {
    local id_json="$1"
    local code="$2"
    local msg="$3"
    jq -c -n --argjson id "$id_json" --argjson code "$code" --arg msg "$msg" \
        '{"jsonrpc":"2.0","id":$id,"error":{"code":$code,"message":$msg}}'
}

_uri_to_path() {
    local uri="$1"
    uri="${uri#file://}"
    printf '%s\n' "$uri" | sed 's/%20/ /g'
}

_capture_workspace_roots() {
    local params_json="$1"
    local roots=""

    local wf_uris root_uri root_path u p
    wf_uris=$(printf '%s' "$params_json" | jq -r '.workspaceFolders[]?.uri // empty' 2>/dev/null || true)
    if [ -n "$wf_uris" ]; then
        while IFS= read -r u; do
            [ -n "$u" ] || continue
            p=$(_uri_to_path "$u")
            roots="${roots}${p}"$'\n'
        done <<< "$wf_uris"
    fi

    root_uri=$(printf '%s' "$params_json" | jq -r '.rootUri // empty' 2>/dev/null || true)
    if [ -n "$root_uri" ]; then
        p=$(_uri_to_path "$root_uri")
        roots="${roots}${p}"$'\n'
    fi

    root_path=$(printf '%s' "$params_json" | jq -r '.rootPath // empty' 2>/dev/null || true)
    if [ -n "$root_path" ]; then
        roots="${roots}${root_path}"$'\n'
    fi

    MCP_WORKSPACE_ROOTS="$roots"
}

_detect_project_for_dir() {
    local d="$1"
    if [ "$FAST_PATH_READY" -eq 1 ]; then
        if detect_context "$d"; then
            echo "$ACTIVE_PROJECT_NAME"
            return 0
        fi
        return 1
    fi
    local det
    det=$("$MARS_BIN" agent detect --dir "$d" 2>/dev/null || true)
    printf '%s\n' "$det" | awk -F= '/^PROJECT=/{print $2; exit}'
}

# Verify dir belongs to a MARS project AND (if MCP initialize provided workspace roots)
# belongs to the same MARS project as the active MCP workspace.
_validate_workspace_isolation() {
    local target_dir="$1"

    if [ -z "$target_dir" ] || [ ! -d "$target_dir" ]; then
        echo "Access denied: 'dir' must be a valid directory inside a MARS-registered repository."
        return 1
    fi

    local target_proj
    target_proj=$(_detect_project_for_dir "$target_dir" || true)
    if [ -z "$target_proj" ]; then
        echo "Access denied: '${target_dir}' is not inside any MARS-registered project."
        return 1
    fi

    if [ -n "$MCP_WORKSPACE_ROOTS" ]; then
        local ws_allowed=0 ws_root ws_proj
        while IFS= read -r ws_root; do
            [ -n "$ws_root" ] || continue
            ws_proj=$(_detect_project_for_dir "$ws_root" || true)
            if [ -n "$ws_proj" ] && [ "$ws_proj" = "$target_proj" ]; then
                ws_allowed=1
                break
            fi
        done <<< "$MCP_WORKSPACE_ROOTS"

        if [ "$ws_allowed" -eq 0 ]; then
            echo "Access denied: active workspace is not a member of MARS project '${target_proj}'."
            return 1
        fi
    fi

    # Keep target_proj in global for fast-path callers
    MCP_VALIDATED_PROJECT="$target_proj"
    return 0
}

_tools_list_json() {
    cat <<'EOF'
{
  "tools": [
    {
      "name": "mars_graph_deps",
      "description": "Get direct upstream callers and downstream dependencies for a microservice in the current workspace's MARS project. Supports optional keyword/type filtering to return only relevant edges.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "filter": { "type": "string", "description": "Optional keyword filter matching edge detail, relation type, or peer service" },
          "type": { "type": "string", "description": "Optional relation type filter: http_call, grpc_call, event_flow, package_dep, or manual" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service", "dir"]
      }
    },
    {
      "name": "mars_graph_impact",
      "description": "Trace multi-hop transitive blast radius across sibling microservices in the current workspace's MARS project. Supports optional keyword/type filtering to scope impact to a specific endpoint, topic, or protocol.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "depth": { "type": "integer", "description": "Max hop depth (default: 3)" },
          "filter": { "type": "string", "description": "Optional keyword filter scoping hop-1 edges to matching endpoint/topic/RPC" },
          "type": { "type": "string", "description": "Optional relation type filter: http_call, grpc_call, event_flow, package_dep, or manual" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service", "dir"]
      }
    },
    {
      "name": "mars_graph_query",
      "description": "Search endpoints, gRPC RPCs, event topics, internal packages, and relevant cross-service edges within the current workspace's MARS project using detail-first multi-token ranking.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "keyword": { "type": "string", "description": "Search keyword or multi-word query (route, topic, RPC, package, or service)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "service": { "type": "string", "description": "Optional service name to scope results to edges/endpoints involving that service" },
          "type": { "type": "string", "description": "Optional relation type filter: http_call, grpc_call, event_flow, package_dep, or manual" },
          "limit": { "type": "integer", "description": "Maximum results per section (default: 25)" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["keyword", "dir"]
      }
    },
    {
      "name": "mars_graph_link",
      "description": "Persist a newly discovered cross-service dependency within the current workspace's MARS project.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "source": { "type": "string", "description": "Caller/producer service name" },
          "target": { "type": "string", "description": "Target/consumer service name" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "type": { "type": "string", "description": "Relation type: http_call, grpc_call, event_flow, package_dep, or manual" },
          "detail": { "type": "string", "description": "Endpoint, topic, RPC, or description" }
        },
        "required": ["source", "target", "dir"]
      }
    },
    {
      "name": "mars_agent_context",
      "description": "Load MARS workspace context, convention folder paths/skills, and cross-service graph summary for the current workspace directory.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "dir": { "type": "string", "description": "Current workspace directory path" },
          "format": { "type": "string", "description": "Output format: prompt (default) or json" }
        },
        "required": ["dir"]
      }
    }
  ]
}
EOF
}

_handle_tool_call() {
    local id_json="$1"
    local params_json="$2"

    local tool_name args_json
    tool_name=$(printf '%s' "$params_json" | jq -r '.name // empty')
    args_json=$(printf '%s' "$params_json" | jq -c '.arguments // {}')

    local work_dir out_text="" exit_code=0
    work_dir=$(printf '%s' "$args_json" | jq -r '.dir // empty')

    MCP_VALIDATED_PROJECT=""
    local isolation_err=""
    if ! isolation_err=$(_validate_workspace_isolation "$work_dir"); then
        local err_res
        err_res=$(jq -c -n --arg txt "$isolation_err" '{"content":[{"type":"text","text":$txt}],"isError":true}')
        _jsonrpc_result "$id_json" "$err_res"
        return 0
    fi

    # Re-run detect_context in current shell to populate MCP_VALIDATED_PROJECT cleanly
    if [ "$FAST_PATH_READY" -eq 1 ] && [ -z "$MCP_VALIDATED_PROJECT" ]; then
        detect_context "$work_dir" >/dev/null 2>&1 && MCP_VALIDATED_PROJECT="$ACTIVE_PROJECT_NAME"
    fi

    case "$tool_name" in
        mars_graph_deps)
            local svc as_json json_flag=0 flt rtype
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            flt=$(printf '%s' "$args_json" | jq -r '.filter // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // empty')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            [ "$as_json" = "true" ] && json_flag=1
            if [ "$FAST_PATH_READY" -eq 1 ] && [ -n "$MCP_VALIDATED_PROJECT" ]; then
                out_text=$(graph_show_deps "$MCP_VALIDATED_PROJECT" "$svc" "$json_flag" "$flt" "$rtype" 2>&1) || exit_code=$?
            else
                local cmd_args=("graph" "deps" "$svc")
                [ -n "$flt" ] && cmd_args+=("--filter" "$flt")
                [ -n "$rtype" ] && cmd_args+=("-t" "$rtype")
                [ "$json_flag" -eq 1 ] && cmd_args+=("--json")
                out_text=$(cd "$work_dir" && "$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?
            fi
            ;;
        mars_graph_impact)
            local svc depth as_json json_flag=0 flt rtype
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            depth=$(printf '%s' "$args_json" | jq -r '.depth // 3')
            flt=$(printf '%s' "$args_json" | jq -r '.filter // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // empty')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            [ "$as_json" = "true" ] && json_flag=1
            if [ "$FAST_PATH_READY" -eq 1 ] && [ -n "$MCP_VALIDATED_PROJECT" ]; then
                out_text=$(graph_show_impact "$MCP_VALIDATED_PROJECT" "$svc" "$depth" "$json_flag" "$flt" "$rtype" 2>&1) || exit_code=$?
            else
                local cmd_args=("graph" "impact" "$svc" "--depth" "$depth")
                [ -n "$flt" ] && cmd_args+=("--filter" "$flt")
                [ -n "$rtype" ] && cmd_args+=("-t" "$rtype")
                [ "$json_flag" -eq 1 ] && cmd_args+=("--json")
                out_text=$(cd "$work_dir" && "$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?
            fi
            ;;
        mars_graph_query)
            local kw fsvc rtype lim as_json json_flag=0
            kw=$(printf '%s' "$args_json" | jq -r '.keyword // empty')
            fsvc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // empty')
            lim=$(printf '%s' "$args_json" | jq -r '.limit // 25')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            [ "$as_json" = "true" ] && json_flag=1
            if [ "$FAST_PATH_READY" -eq 1 ] && [ -n "$MCP_VALIDATED_PROJECT" ]; then
                out_text=$(graph_search_query "$MCP_VALIDATED_PROJECT" "$kw" "$fsvc" "$rtype" "$lim" "$json_flag" 2>&1) || exit_code=$?
            else
                local cmd_args=("graph" "query" "$kw" "--limit" "$lim")
                [ -n "$fsvc" ] && cmd_args+=("--service" "$fsvc")
                [ -n "$rtype" ] && cmd_args+=("-t" "$rtype")
                [ "$json_flag" -eq 1 ] && cmd_args+=("--json")
                out_text=$(cd "$work_dir" && "$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?
            fi
            ;;
        mars_graph_link)
            local src dst rtype det
            src=$(printf '%s' "$args_json" | jq -r '.source // empty')
            dst=$(printf '%s' "$args_json" | jq -r '.target // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // "manual"')
            det=$(printf '%s' "$args_json" | jq -r '.detail // "manual-link"')
            out_text=$(cd "$work_dir" && "$MARS_BIN" graph link "$src" "$dst" "-t" "$rtype" "-d" "$det" 2>&1) || exit_code=$?
            ;;
        mars_agent_context)
            local fmt
            fmt=$(printf '%s' "$args_json" | jq -r '.format // "prompt"')
            out_text=$(cd "$work_dir" && "$MARS_BIN" agent context "--dir" "$work_dir" "--format" "$fmt" 2>&1) || exit_code=$?
            ;;
        *)
            _jsonrpc_error "$id_json" -32601 "Unknown tool: $tool_name"
            return 0
            ;;
    esac

    local is_err="false"
    [ "$exit_code" -ne 0 ] && is_err="true"

    local res_json
    res_json=$(jq -c -n --arg txt "$out_text" --argjson err "$is_err" \
        '{"content":[{"type":"text","text":$txt}],"isError":$err}')
    _jsonrpc_result "$id_json" "$res_json"
}

while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue

    method=$(printf '%s' "$line" | jq -r '.method // empty' 2>/dev/null || true)
    has_id=$(printf '%s' "$line" | jq -r 'has("id")' 2>/dev/null || echo "false")
    id_json=$(printf '%s' "$line" | jq -c '.id // null' 2>/dev/null || echo "null")

    # Notifications have no id -> do not reply
    if [ "$has_id" != "true" ] || [ "$id_json" = "null" ]; then
        continue
    fi

    case "$method" in
        initialize)
            init_params=$(printf '%s' "$line" | jq -c '.params // {}')
            _capture_workspace_roots "$init_params"
            _jsonrpc_result "$id_json" '{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"mars","version":"2.0.0"}}'
            ;;
        ping)
            _jsonrpc_result "$id_json" '{}'
            ;;
        tools/list)
            _jsonrpc_result "$id_json" "$(_tools_list_json | jq -c '.')"
            ;;
        tools/call)
            params_json=$(printf '%s' "$line" | jq -c '.params // {}')
            _handle_tool_call "$id_json" "$params_json"
            ;;
        *)
            _jsonrpc_error "$id_json" -32601 "Method not found: $method"
            ;;
    esac
done
