#!/usr/bin/env bash
# MARS Command: inventory (-i)

run_inventory() {
    echo -e "${BLUE}${TXT_INV_TITLE}${NC}"
    if [ ! -f "$MARS_CONFIG_FILE" ]; then
        echo -e "${YELLOW}${TXT_INV_EMPTY}${NC}"
        return 0
    fi

    local count=0
    local p_name p_root p_repos_count p_bmode p_dbranch p_conv

    while IFS=$'\t' read -r p_name p_root p_repos_count p_bmode p_dbranch p_conv; do
        [ -z "$p_name" ] && continue
        count=$((count + 1))
        local branch_desc="$p_bmode"
        if [ "$p_bmode" = "fixed" ]; then
            branch_desc="fixed:$p_dbranch"
        fi
        local conv_badge=""
        if [ -n "$p_conv" ]; then
            conv_badge=" ${MAGENTA}[conv: $p_conv]${NC}"
        fi
        echo -e " ${count}. ${CYAN}${p_name}${NC} ${WHITE}(${p_root})${NC} ${DIM}[${p_repos_count} repos | branch: ${branch_desc}]${NC}${conv_badge}"
    done < <(jq -r '.projects | to_entries[] | [
        .key,
        .value.root,
        (.value.repos | length | tostring),
        (.value.branch_mode // "auto"),
        (.value.default_branch // "main"),
        (.value.convention_dir // "")
    ] | @tsv' "$MARS_CONFIG_FILE" 2>/dev/null)

    if [ "$count" -eq 0 ]; then
        echo -e "${YELLOW}${TXT_INV_EMPTY}${NC}"
    fi
}
