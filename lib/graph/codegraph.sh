#!/usr/bin/env bash
# MARS Layer 1 Knowledge Graph: Local CodeGraph CLI Wrapper

codegraph_is_available() {
    has_cmd "codegraph"
}

codegraph_is_indexed() {
    local repo_path="$1"
    [ -d "$repo_path/.codegraph" ]
}

codegraph_init_repo() {
    local repo_path="$1"
    local repo_name
    repo_name=$(basename "$repo_path")
    if ! codegraph_is_available; then
        return 1
    fi
    if codegraph_is_indexed "$repo_path"; then
        log_info "CodeGraph syncing $repo_name..."
        codegraph sync "$repo_path" >/dev/null 2>&1 || true
    else
        log_info "CodeGraph initializing $repo_name..."
        codegraph init "$repo_path" >/dev/null 2>&1 || true
    fi
}

codegraph_sync_repo() {
    local repo_path="$1"
    local repo_name
    repo_name=$(basename "$repo_path")
    if ! codegraph_is_available; then
        return 1
    fi
    if codegraph_is_indexed "$repo_path"; then
        log_info "CodeGraph syncing $repo_name..."
        codegraph sync "$repo_path" >/dev/null 2>&1 || true
    fi
}

codegraph_explore_repo() {
    local repo_path="$1"
    shift
    local query="$*"
    if ! codegraph_is_available; then
        log_warn "codegraph CLI not installed; skipping intra-service symbol explore."
        return 1
    fi
    if ! codegraph_is_indexed "$repo_path"; then
        log_warn "No .codegraph index in $repo_path. Run 'mars graph init' first."
        return 1
    fi
    (cd "$repo_path" && codegraph explore "$query")
}
