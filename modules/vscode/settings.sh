#!/bin/bash

VSCODE_SETTINGS_HELPER="${BASH_SOURCE[0]%/*}/settings.py"

# Comparison: 0 equal, 1 absent/different, 2 observation error.
inspect_vscode_settings() {

    local source_file="$1"
    local target_file="$2"
    local result

    [[ -f "$source_file" && -r "$source_file" ]] || return 2
    if [[ ! -e "$target_file" && ! -L "$target_file" ]]; then
        return 1
    fi
    [[ -f "$target_file" && -r "$target_file" ]] || return 2
    cmp -s "$source_file" "$target_file"
    result=$?
    [[ $result -le 1 ]] || return 2
    return "$result"

}

# Require the descriptor-based qualification and byte comparison to agree.
inspect_vscode_settings_target() {
    local source_file="$1" target_file="$2" expected="${3:-}" result
    VSCODE_SETTINGS_OBSERVATION="$(python3 -B "$VSCODE_SETTINGS_HELPER" inspect "$source_file" "$expected")"
    result=$?
    [[ $result -le 1 && "$VSCODE_SETTINGS_OBSERVATION" =~ ^[1-5]:[0-9a-f]{64}$ ]] || return 2
    inspect_vscode_settings "$source_file" "$target_file"
    [[ $? -eq $result ]] || return 2
    return "$result"
}

validate_vscode_settings_source() {

    local source_file="$1"

    if [[ ! -e "$source_file" && ! -L "$source_file" ]]; then
        return 1
    fi

    # Settings are copied verbatim, including comments; validate file access.
    if [[ ! -f "$source_file" || ! -r "$source_file" ]] ||
       ! cat "$source_file" >/dev/null; then
        error "VS Code settings source is not a readable regular file"
        return 2
    fi

    return 0

}

apply_vscode_settings() {

    local source_file="${BLUEPRINT_GENERATED_DIR:-config/generated}/vscode/settings.json"
    local target_dir="$HOME/Library/Application Support/Code/User"
    local target_file="$target_dir/settings.json"
    local inspection_result
    local publication result

    validate_vscode_settings_source "$source_file"
    local source_result=$?

    if [[ $source_result -eq 1 ]]; then
        warning "Configuration file $source_file not found"
        return 1
    fi

    if [[ $source_result -ne 0 ]]; then
        return 2
    fi

    inspect_vscode_settings_target "$source_file" "$target_file" "${MACSEED_VSCODE_EXPECTED_EVIDENCE:-}"
    inspection_result=$?
    if [[ $inspection_result -eq 0 ]]; then
        success "VS Code Settings already configured"
        return 0
    fi
    if [[ $inspection_result -ne 1 ]]; then
        error "Failed to inspect VS Code Settings"
        return 2
    fi

    publication="$(python3 -B "$VSCODE_SETTINGS_HELPER" apply "$source_file" "$VSCODE_SETTINGS_OBSERVATION")"
    result=$?
    # shellcheck disable=SC2034
    if [[ "$publication" == changed* ]]; then MODULE_CHANGED=true; fi
    if [[ $result -ne 0 || "$publication" != changed* ]]; then
        error "VS Code Settings publication failed. Review settings, backup and retained recovery files."
        return 2
    fi

    if ! inspect_vscode_settings "$source_file" "$target_file"; then
        error "Failed to verify VS Code Settings"
        return 2
    fi

    success "VS Code Settings applied successfully"
    return 0

}

# ==========================================
# Preview VS Code Settings
# ==========================================

preview_vscode_settings() {

    local source_file="${BLUEPRINT_GENERATED_DIR:-config/generated}/vscode/settings.json"
    local target_dir="$HOME/Library/Application Support/Code/User"
    local target_file="$target_dir/settings.json"
    local source_result
    local inspection_result

    validate_vscode_settings_source "$source_file"
    source_result=$?

    if [[ $source_result -eq 1 ]]; then
        warning "Configuration file $source_file not found"
        return 1
    fi

    [[ $source_result -eq 0 ]] || return 2

    inspect_vscode_settings_target "$source_file" "$target_file"
    inspection_result=$?
    if [[ $inspection_result -le 1 && -n "${MACSEED_VSCODE_PREVIEW_EVIDENCE:-}" ]]; then
        (umask 077; set -C; printf '%s' "$VSCODE_SETTINGS_OBSERVATION" > "$MACSEED_VSCODE_PREVIEW_EVIDENCE") || return 2
    fi
    case $inspection_result in
        0) preview_record vscode-settings settings.json none satisfied ;;
        1) preview_record vscode-settings settings.json replace_with_backup planned ;;
        *) preview_record vscode-settings settings.json replace_with_backup blocked target_conflict ;;
    esac

    case $inspection_result in
        0)
            return 0
            ;;
        1)
            preview_action "Would update VS Code settings"
            return 0
            ;;
        *)
            error "Failed to inspect VS Code Settings"
            return 2
            ;;
    esac
}

# Opaque supported payload equality; no assertion about editor runtime state.
verify_vscode_settings() {
    verification_category_selected vscode-settings || return 0
    local source_file="$BLUEPRINT_GENERATED_DIR/vscode/settings.json"
    local target_dir="$HOME/Library/Application Support/Code/User" result
    validate_vscode_settings_source "$source_file"
    result=$?
    case "$result" in
        1)
            verification_coverage vscode-settings scope unresolved unknown
            verification_diagnostic "$GV_LAST_REF" selected_input_unresolved warning scope
            return 0 ;;
        0) ;;
        *) verification_input_error vscode-settings; return 0 ;;
    esac
    verification_coverage vscode-settings settings.json resolved unknown
    inspect_vscode_settings "$source_file" "$target_dir/settings.json"
    result=$?
    local kind=unknown
    if [[ $result -eq 1 ]]; then
        if [[ -e "$target_dir/settings.json" || -L "$target_dir/settings.json" ]]; then kind=different; else kind=absent; fi
    fi
    verification_result vscode-settings settings.json file_content "$result" '' "$kind"
}
