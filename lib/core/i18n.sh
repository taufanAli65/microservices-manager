#!/usr/bin/env bash
# MARS Localization Loader

set_language() {
    APP_NAME="$MARS_APP_NAME"
    APP_LONG_NAME="$MARS_APP_LONG_NAME"

    local locale_file="$MARS_ROOT/locales/${CURRENT_LANG}.sh"
    if [ ! -f "$locale_file" ]; then
        locale_file="$MARS_ROOT/locales/en.sh"
    fi
    # shellcheck source=/dev/null
    source "$locale_file"
}
