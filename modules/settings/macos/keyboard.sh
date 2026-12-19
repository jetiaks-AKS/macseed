#!/bin/bash

# ==========================================
# Keyboard Settings
# ==========================================

KEYBOARD_CONFIG="${BLUEPRINT_GENERATED_DIR:-config/generated}/macos/keyboard.conf"

# ==========================================
# Check Keyboard
# ==========================================

check_keyboard() {

    check_defaults_config "$KEYBOARD_CONFIG" keyboard

}

# ==========================================
# Apply Keyboard Settings
# ==========================================

apply_keyboard_settings() {

    info "Configuring Keyboard..."

    if ! apply_defaults_config "$KEYBOARD_CONFIG" keyboard; then
        error "Failed to configure Keyboard"
        return 2
    fi

    if ! check_keyboard; then
        macos_operation keyboard scope verify failure postcondition_failed
        error "Failed to verify Keyboard"
        return 2
    fi

    success "Keyboard configured successfully"
    return 0

}
