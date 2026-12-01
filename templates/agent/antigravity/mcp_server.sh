#!/usr/bin/env bash
# MARS Pure Bash Stdio MCP Server (JSON-RPC 2.0 over stdin/stdout)
# Exposes mars_graph_* and mars_agent_context tools so Antigravity can query MARS
# without hitting single-repo terminal sandbox restrictions.

set -u

MARS_BIN="__MARS_BIN__"
if [ ! -x "$MARS_BIN" ] && command -v mars >/dev/null 2>&1; then
    MARS_BIN="$(command -v mars)"
fi

export NO_COLOR=1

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

_tools_list_json() {
    cat <<'EOF'
{
  "tools": [
    {
      "name": "mars_graph_deps",
      "description": "Get direct upstream callers and downstream dependencies for a microservice from the local MARS cross-service knowledge graph.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "project": { "type": "string", "description": "Optional MARS project name" },
          "dir": { "type": "string", "description": "Optional directory inside the MARS project" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service"]
      }
    },
    {
      "name": "mars_graph_impact",
      "description": "Trace multi-hop transitive blast radius across sibling microservices if a service changes.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "service": { "type": "string", "description": "Service/repo name (e.g. fraud-service)" },
          "depth": { "type": "integer", "description": "Max hop depth (default: 3)" },
          "project": { "type": "string", "description": "Optional MARS project name" },
          "dir": { "type": "string", "description": "Optional directory inside the MARS project" },
          "json": { "type": "boolean", "description": "Return structured JSON instead of text" }
        },
        "required": ["service"]
      }
    },
    {
      "name": "mars_graph_query",
      "description": "Search endpoints, gRPC RPCs, event topics, internal packages, and cross-service edges across all repos in a MARS project.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "keyword": { "type": "string", "description": "Search keyword (route, topic, service, package)" },
          "project": { "type": "string", "description": "Optional MARS project name" },
          "dir": { "type": "string", "description": "Optional directory inside the MARS project" }
        },
        "required": ["keyword"]
      }
    },
    {
      "name": "mars_graph_link",
      "description": "Persist a newly discovered cross-service dependency into MARS local knowledge graph overrides.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "source": { "type": "string", "description": "Caller/producer service name" },
          "target": { "type": "string", "description": "Target/consumer service name" },
          "type": { "type": "string", "description": "Relation type: http_call, grpc_call, event_flow, package_dep, or manual" },
          "detail": { "type": "string", "description": "Endpoint, topic, RPC, or description" },
          "project": { "type": "string", "description": "Optional MARS project name" },
          "dir": { "type": "string", "description": "Optional directory inside the MARS project" }
        },
        "required": ["source", "target"]
      }
    },
    {
      "name": "mars_agent_context",
      "description": "Load full MARS workspace context, convention folder paths/skills, and cross-service graph summary for a directory.",
      "inputSchema": {
        "type": "object",
        "properties": {
          "dir": { "type": "string", "description": "Directory path inside a MARS-managed project" },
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

    local work_dir proj out_text="" exit_code=0
    work_dir=$(printf '%s' "$args_json" | jq -r '.dir // empty')
    proj=$(printf '%s' "$args_json" | jq -r '.project // empty')

    local cmd_args=()
    case "$tool_name" in
        mars_graph_deps)
            local svc as_json
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            cmd_args=("graph" "deps" "$svc")
            [ -n "$proj" ] && cmd_args+=("-i" "$proj")
            [ "$as_json" = "true" ] && cmd_args+=("--json")
            ;;
        mars_graph_impact)
            local svc depth as_json
            svc=$(printf '%s' "$args_json" | jq -r '.service // empty')
            depth=$(printf '%s' "$args_json" | jq -r '.depth // 3')
            as_json=$(printf '%s' "$args_json" | jq -r '.json // false')
            cmd_args=("graph" "impact" "$svc" "--depth" "$depth")
            [ -n "$proj" ] && cmd_args+=("-i" "$proj")
            [ "$as_json" = "true" ] && cmd_args+=("--json")
            ;;
        mars_graph_query)
            local kw
            kw=$(printf '%s' "$args_json" | jq -r '.keyword // empty')
            cmd_args=("graph" "query" "$kw")
            [ -n "$proj" ] && cmd_args+=("-i" "$proj")
            ;;
        mars_graph_link)
            local src dst rtype det
            src=$(printf '%s' "$args_json" | jq -r '.source // empty')
            dst=$(printf '%s' "$args_json" | jq -r '.target // empty')
            rtype=$(printf '%s' "$args_json" | jq -r '.type // "manual"')
            det=$(printf '%s' "$args_json" | jq -r '.detail // "manual-link"')
            cmd_args=("graph" "link" "$src" "$dst" "-t" "$rtype" "-d" "$det")
            [ -n "$proj" ] && cmd_args+=("-i" "$proj")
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

    if [ -n "$work_dir" ] && [ -d "$work_dir" ]; then
        out_text=$(cd "$work_dir" && "$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?
    else
        out_text=$("$MARS_BIN" "${cmd_args[@]}" 2>&1) || exit_code=$?
    fi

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
