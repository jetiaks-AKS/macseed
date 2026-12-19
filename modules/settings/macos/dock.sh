#!/bin/bash

# ==========================================
# Dock Settings
# ==========================================

DOCK_CONFIG="${BLUEPRINT_GENERATED_DIR:-config/generated}/macos/dock.conf"

# ==========================================
# Check Dock
# ==========================================

check_dock() {

    check_defaults_config "$DOCK_CONFIG" dock

}

# ==========================================
# Apply Dock Settings
# ==========================================

apply_dock_settings() {

    info "Configuring Dock..."

    if ! apply_defaults_config "$DOCK_CONFIG" dock; then
        error "Failed to configure Dock"
        return 2
    fi

    if [[ "$DEFAULTS_CONFIG_CHANGED" == true ]]; then
        macos_restart_process dock Dock || return 2
    fi

    if ! check_dock; then
        macos_operation dock scope verify failure postcondition_failed
        error "Failed to verify Dock"
        return 2
    fi

    success "Dock configured successfully"
    return 0

}
