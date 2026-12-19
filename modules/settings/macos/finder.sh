#!/bin/bash

# ==========================================
# Finder Settings
# ==========================================

FINDER_CONFIG="${BLUEPRINT_GENERATED_DIR:-config/generated}/macos/finder.conf"

# ==========================================
# Check Finder
# ==========================================

check_finder() {

    check_defaults_config "$FINDER_CONFIG" finder

}

# ==========================================
# Apply Finder Settings
# ==========================================

apply_finder_settings() {

    info "Configuring Finder..."

    if ! apply_defaults_config "$FINDER_CONFIG" finder; then
        error "Failed to configure Finder"
        return 2
    fi

    if [[ "$DEFAULTS_CONFIG_CHANGED" == true ]]; then
        macos_restart_process finder Finder || return 2
    fi

    if ! check_finder; then
        macos_operation finder scope verify failure postcondition_failed
        error "Failed to verify Finder"
        return 2
    fi

    success "Finder configured successfully"
    return 0

}
