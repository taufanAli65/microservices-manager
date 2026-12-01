#!/usr/bin/env bash
# Antigravity SessionStart hook for MARS
# Reads SessionStart JSON payload from stdin, detects whether cwd/workspacePaths
# belongs to a registered MARS project, and injects MARS context + convention folder
# + cross-service knowledge graph summary as a systemMessage step (or {} outside MARS).

set -u

PAYLOAD="$(cat 2>/dev/null || true)"
if [ -z "$PAYLOAD" ] || ! command -v jq >/dev/null 2>&1; then
    echo '{}'
    exit 0
fi

TARGET_DIR="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // .workspacePaths[0] // empty' 2>/dev/null || true)"
if [ -z "$TARGET_DIR" ]; then
    echo '{}'
    exit 0
fi

MARS_BIN=""
if command -v mars >/dev/null 2>&1; then
    MARS_BIN="$(command -v mars)"
elif [ -x "__MARS_ENTRYPOINT__" ]; then
    MARS_BIN="__MARS_ENTRYPOINT__"
fi

if [ -z "$MARS_BIN" ]; then
    echo '{}'
    exit 0
fi

CTX_TEXT="$(NO_COLOR=1 "$MARS_BIN" agent context --dir "$TARGET_DIR" --format prompt 2>/dev/null || true)"
if [ -z "$CTX_TEXT" ]; then
    echo '{}'
    exit 0
fi

jq -n --arg msg "$CTX_TEXT" '{
    "injectSteps": [
        {
            "systemMessage": {
                "systemMessage": $msg
            }
        }
    ]
}'
