#!/usr/bin/env bash
# MARS Pure Bash Stdio MCP Server (JSON-RPC 2.0 over stdin/stdout)
# Enforces strict workspace isolation: a MARS project can ONLY be queried from
# directories belonging to that registered MARS project.

set -u

MARS_BIN="__MARS_BIN__"
if [ ! -x "$MARS_BIN" ] && command -v mars >/dev/null 2>&1; then
    MARS_BIN="$(command -v mars)"
fi

export NO_COLOR=1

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
    # Decode %20 spaces if present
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

# Verify dir belongs to a MARS project AND (if MCP initialize provided workspace roots)
# belongs to the same MARS project as the active MCP workspace.
_validate_workspace_isolation() {
    local target_dir="$1"

    if [ -z "$target_dir" ] || [ ! -d "$target_dir" ]; then
        echo "Access denied: 'dir' must be a valid directory inside a MARS-registered repository."
        return 1
    fi

    local target_detect target_proj
    target_detect=$("$MARS_BIN" agent detect --dir "$target_dir" 2>/dev/null || true)
    target_proj=$(printf '%s\n' "$target_detect" | awk -F= '/^PROJECT=/{print $2; exit}')
    if [ -z "$target_proj" ]; then
        echo "Access denied: '${target_dir}' is not inside any MARS-registered project."
        return 1
    fi

    if [ -n "$MCP_WORKSPACE_ROOTS" ]; then
        local ws_allowed=0 ws_root ws_detect ws_proj
        while IFS= read -r ws_root; do
            [ -n "$ws_root" ] || continue
            ws_detect=$("$MARS_BIN" agent detect --dir "$ws_root" 2>/dev/null || true)
            ws_proj=$(printf '%s\n' "$ws_detect" | awk -F= '/^PROJECT=/{print $2; exit}')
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

    return 0
}

_tools_list_json() {
    cat <<'EOF'
{
  "tools": [
    {
      "name": "mars_graph_deps",
      "description": "Get direct upstream callers and downstream dependencies for a microservice in the current workspace's MARS project. Only works when the active workspace belongs to that MARS project.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service", "dir"]
      }
    },
    {
      "name": "mars_graph_impact",
      "description": "Trace multi-hop transitive blast radius across sibling microservices in the current workspace's MARS project. Only works when the active workspace belongs to that MARS project.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" },
          "depth": { "type": "integer", "description": "Max hop depth (default: 3)" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service", "dir"]
      }
    },
    {
      "name": "mars_graph_query",
      "description": "Search endpoints, gRPC RPCs, event topics, internal packages, and cross-service edges within the current workspace's MARS project.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "keyword": { "type": "string", "description": "Search keyword (route, topic, service, package)" },
          "dir": { "type": "string", "description": "Current workspace directory inside the MARS project" }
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

    local isolation_err=""
    if ! isolation_err=$(_validate_workspace_isolation "$work_dir"); then
        local err_res
        err_res=$(jq -c -n --arg txt "$isolation_err" '{"content":[{"type":"text","text":$txt}],"isError":true}')
        _jsonrpc_result "$id_json" "$err_res"
        return 0
    fi

    local cmd_args=()
    case "$tool_name" in
        mars_graph_deps)
            local svc as_json
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            cmd_args=("graph" "deps" "$svc")
            [ "$as_json" = "true" ] && cmd_args+=("--json")
            ;;
        mars_graph_impact)
            local svc depth as_json
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            depth=$(printf '%s' "$args_json" | jq -r '.depth // 3')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            cmd_args=("graph" "impact" "$svc" "--depth" "$depth")
            [ "$as_json" = "true" ] && cmd_args+=("--json")
            ;;
        mars_graph_query)
            local kw
            kw=$(printf '%s' "$args_json" | jq -r '.keyword // empty')
            cmd_args=("graph" "query" "$kw")
            ;;
        mars_graph_link)
            local src dst rtype det
            src=$(printf '%s' "$args_json" | jq -r '.source // empty')
            dst=$(printf '%s' "$args_json" | jq -r '.target // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // "manual"')
            det=$(printf '%s' "$args_json" | jq -r '.detail // "manual-link"')
            cmd_args=("graph" "link" "$src" "$dst" "-t" "$rtype" "-d" "$det")
            ;;
        mars_agent_context)
            local fmt
            fmt=$(printf '%s' "$args_json" | jq -r '.format // "prompt"')
            cmd_args=("agent" "context" "--dir" "$work_dir" "--format" "$fmt")
            ;;
        *)
            _jsonrpc_error "$id_json" -32601 "Unknown tool: $tool_name"
            return 0
            ;;
    esac

    out_text=$(cd "$work_dir" && "$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?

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
