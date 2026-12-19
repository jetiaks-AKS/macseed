#!/bin/bash

# ==========================================
# Screenshots Settings
# ==========================================

source modules/settings/macos/screenshots-observation.sh

SCREENSHOTS_CONFIG="${BLUEPRINT_GENERATED_DIR:-config/generated}/macos/screenshots.conf"
SCREENSHOTS_DESTINATION=""
SCREENSHOTS_FIRST_MISSING=""
SCREENSHOTS_DIRECTORY_MISSING=false
SCREENSHOTS_PREFERENCE_CHANGED=false
SCREENSHOTS_BOOLEAN_CHANGED=false

screenshots_load_destination() {
    local domain key type value
    SCREENSHOTS_DESTINATION=""
    validate_defaults_config "$SCREENSHOTS_CONFIG" screenshots || return 2
    while IFS='|' read -r domain key type value || [[ -n "$domain$key$type$value" ]]; do
        [[ "$key" == location ]] || continue
        # The literal tilde is config input expanded by the consumer.
        # shellcheck disable=SC2088
        case "$value" in
            '~/'*) value="$HOME/${value#\~/}" ;;
        esac
        while [[ "$value" != / && "$value" == */ ]]; do value="${value%/}"; done
        SCREENSHOTS_DESTINATION="$value"
    done < "$SCREENSHOTS_CONFIG"
    return 0
}

# 0: usable; 1: safely creatable inside HOME; 2: unsafe/observation error.
screenshots_directory_state() {
    local target="$SCREENSHOTS_DESTINATION"
    local root current=/ remaining component physical metadata inside=false
    SCREENSHOTS_FIRST_MISSING=""
    [[ -n "$target" ]] || return 0
    root="$(cd "$HOME" && pwd -P)" || return 2
    case "$target" in "$HOME"|"$HOME"/*) inside=true ;; esac
    remaining="${target#/}"
    while [[ -n "$remaining" ]]; do
        component="${remaining%%/*}"
        current="${current%/}/$component"
        metadata="$(LC_ALL=C stat -f '%HT' "$current" 2>&1)"
        if [[ $? -ne 0 ]]; then
            # A checked searchable parent plus ENOENT is confirmed absence.
            if [[ "$metadata" == *'No such file or directory'* &&
                  "$inside" == true && "$current" == "$HOME"/* &&
                  -d "${current%/*}" && -x "${current%/*}" && -w "${current%/*}" ]]; then
                SCREENSHOTS_FIRST_MISSING="$current"
                return 1
            fi
            error "Failed to inspect screenshots destination: $current"
            return 2
        fi
        if [[ ! -d "$current" || ! -x "$current" ]]; then
            error "Screenshots destination component is not an accessible directory: $current"
            return 2
        fi
        physical="$(cd "$current" && pwd -P)" || return 2
        if [[ "$inside" == true && ( "$current" == "$HOME" || "$current" == "$HOME"/* ) &&
              "$physical" != "$root" && "$physical" != "$root"/* ]]; then
            error "Screenshots destination symlink escapes HOME: $current"
            return 2
        fi
        [[ "$remaining" == */* ]] || break
        remaining="${remaining#*/}"
    done
    if [[ ! -d "$target" || ! -x "$target" || ! -w "$target" ]]; then
        error "Screenshots destination is not writable and accessible: $target"
        return 2
    fi
    return 0
}

# Input safety is independent of target OS support and is mandatory in every mode.
validate_screenshots_input() {
    local result
    screenshots_load_destination || return 2
    screenshots_directory_state
    result=$?
    if [[ $result -eq 2 ]]; then return 2; fi
    return 0
}

validate_screenshots_config() {
    validate_screenshots_input || return 2
    # Both Preview and its separate readiness report are read-only inspection.
    # Publication/Apply readiness must still reject an unqualified backend.
    if [[ "${MODE:-}" == --dry-run ||
          ( "${MODE:-}" == --application-readiness &&
            "${MACSEED_APPLICATION_READINESS_REPORT:-false}" == true ) ]]; then
        return 0
    fi
    [[ -z "$SCREENSHOTS_DESTINATION" ]] || screenshots_location_backend || return 2
    return 0
}

# Domain-owned scalar dispatch. Location never enters this loop; booleans never
# enter directory handling. The caller validates the complete input first.
screenshots_boolean_settings() {
    local mode="$1" domain key type value result label enabled preview_result=0
    while IFS='|' read -r domain key type value || [[ -n "$domain$key$type$value" ]]; do
        [[ "$key" == disable-shadow || "$key" == show-thumbnail ]] || continue
        if [[ "$mode" == apply ]]; then
            apply_defaults_record "$domain" "$key" "$type" "$value" screenshots || return 2
            continue
        fi
        check_defaults_record "$domain" "$key" "$type" "$value"
        result=$?
        if [[ "$mode" == verify ]]; then
            verification_coverage macos-screenshots "$domain/$key" resolved unknown
            if [[ "${CV_ACTIVE:-false}" == true && $result -eq 2 &&
                  "$DEFAULTS_OBSERVATION_KIND" == different ]]; then result=1; fi
            verification_result macos-screenshots "$domain/$key" stored_preference "$result" '' "$DEFAULTS_OBSERVATION_KIND" || return 2
            continue
        fi
        if [[ $result -eq 2 ]]; then
            [[ "$mode" == preview ]] || return 2
            preview_record macos-screenshots "$domain/$key" set_preference blocked observation_failed
            preview_result=2
            continue
        fi
        if [[ "$mode" == preview ]]; then
            if [[ $result -eq 0 ]]; then
                preview_record macos-screenshots "$domain/$key" none satisfied
            else
                preview_record macos-screenshots "$domain/$key" set_preference planned
                enabled=false
                [[ "$value" != true && "$value" != 1 ]] || enabled=true
                if [[ "$key" == disable-shadow ]]; then
                    label="window screenshot shadow"
                    [[ "$enabled" != true ]] && enabled=true || enabled=false
                else
                    label="floating screenshot thumbnail"
                fi
                if [[ "$enabled" == true ]]; then preview_action "Would show $label"; else preview_action "Would hide $label"; fi
            fi
        fi
        [[ $result -ne 1 ]] || SCREENSHOTS_BOOLEAN_CHANGED=true
    done < "$SCREENSHOTS_CONFIG"
    return "$preview_result"
}

inspect_screenshots_settings() {
    local result
    SCREENSHOTS_LOCATION_REASON=observation_failed
    SCREENSHOTS_DIRECTORY_MISSING=false
    SCREENSHOTS_PREFERENCE_CHANGED=false
    SCREENSHOTS_BOOLEAN_CHANGED=false
    screenshots_load_destination || return 2
    if [[ -n "$SCREENSHOTS_DESTINATION" ]]; then
        screenshots_directory_state
        result=$?
        case $result in
            0) ;;
            1) SCREENSHOTS_DIRECTORY_MISSING=true ;;
            *) return 2 ;;
        esac
        screenshots_check_location
        result=$?
        case $result in
            0) ;;
            1) SCREENSHOTS_PREFERENCE_CHANGED=true ;;
            *) return 2 ;;
        esac
    fi
    [[ "${1:-}" != preview ]] || return 0
    screenshots_boolean_settings check
}

check_screenshots() {
    inspect_screenshots_settings || return 2
    [[ "$SCREENSHOTS_DIRECTORY_MISSING" == false && "$SCREENSHOTS_PREFERENCE_CHANGED" == false && "$SCREENSHOTS_BOOLEAN_CHANGED" == false ]]
}

preview_screenshots_settings() {
    screenshots_load_destination || return 2
    if ! inspect_screenshots_settings preview; then
        preview_record macos-screenshots com.apple.screencapture/location inspect blocked "$SCREENSHOTS_LOCATION_REASON"
        screenshots_boolean_settings preview
        return 2
    fi
    if [[ "$SCREENSHOTS_DIRECTORY_MISSING" == true ]]; then
        preview_record macos-screenshots destination create_directory planned
        preview_action "Would create screenshots directory: $SCREENSHOTS_DESTINATION"
    elif [[ -n "$SCREENSHOTS_DESTINATION" ]]; then
        preview_record macos-screenshots destination none satisfied
    fi
    if [[ "$SCREENSHOTS_PREFERENCE_CHANGED" == true ]]; then
        preview_record macos-screenshots com.apple.screencapture/location set_preference planned
        preview_record macos-screenshots SystemUIServer restart_process planned
        local current=absent
        screenshots_check_location
        [[ $? -ne 2 ]] || return 2
        [[ "$DEFAULTS_OBSERVED_PRESENT" != true ]] || current="$DEFAULTS_OBSERVED_VALUE"
        preview_action "Would change macOS setting: com.apple.screencapture/location ($current -> $SCREENSHOTS_DESTINATION)"
        preview_action "Would restart process: SystemUIServer"
    elif [[ -n "$SCREENSHOTS_DESTINATION" ]]; then
        preview_record macos-screenshots com.apple.screencapture/location none satisfied
    fi
    screenshots_boolean_settings preview
}

apply_screenshots_settings() {
    local first_missing restart=false
    inspect_screenshots_settings || return 2
    if [[ "$SCREENSHOTS_DIRECTORY_MISSING" == true ]]; then
        first_missing="$SCREENSHOTS_FIRST_MISSING"
        if ! mkdir -p "$SCREENSHOTS_DESTINATION"; then
            if [[ -d "$first_missing" ]]; then
                MODULE_CHANGED=true
                MACOS_CATEGORY_CHANGED=true
            fi
            macos_operation screenshots destination create_directory failure execution_failed
            error "Failed to create screenshots destination: $SCREENSHOTS_DESTINATION"
            return 2
        fi
        # Shared lifecycle flag is read by the calling module wrapper.
        # shellcheck disable=SC2034
        MODULE_CHANGED=true
        # shellcheck disable=SC2034
        MACOS_CATEGORY_CHANGED=true
        if ! screenshots_directory_state; then
            macos_operation screenshots destination create_directory failure postcondition_failed
            error "Failed to verify screenshots destination: $SCREENSHOTS_DESTINATION"
            return 2
        fi
        macos_operation screenshots destination create_directory success
    fi
    if [[ "$SCREENSHOTS_PREFERENCE_CHANGED" == true ]]; then
        screenshots_observe_location || return 2
        apply_defaults_record com.apple.screencapture "$SCREENSHOTS_LOCATION_KEY" string "$SCREENSHOTS_DESTINATION" screenshots || return 2
        [[ "$DEFAULTS_RECORD_CHANGED" != true ]] || restart=true
    fi
    screenshots_boolean_settings apply || return 2
    if [[ "$restart" == true ]]; then
        macos_restart_process screenshots SystemUIServer || return 2
    fi
    if ! check_screenshots; then
        macos_operation screenshots scope verify failure postcondition_failed
        error "Failed to verify Screenshots"
        return 2
    fi
    success "Screenshots configured successfully"
    return 0
}

# Production readers independently establish stored location and usable folder.
# A directory error must not hide an observable preference, or vice versa.
verify_screenshots() {
    verification_category_selected macos-screenshots || return 0
    local result
    if ! screenshots_load_destination; then verification_input_error macos-screenshots; return 0; fi
    if [[ -n "$SCREENSHOTS_DESTINATION" ]]; then
        verification_coverage macos-screenshots com.apple.screencapture/location resolved unknown
        screenshots_check_location
        result=$?
        if [[ "${CV_ACTIVE:-false}" == true && $result -eq 2 &&
              "$DEFAULTS_OBSERVATION_KIND" == different ]]; then result=1; fi
        verification_result macos-screenshots com.apple.screencapture/location stored_preference "$result" '' "$DEFAULTS_OBSERVATION_KIND" || return 2
        verification_coverage macos-screenshots destination resolved unknown
        screenshots_directory_state
        result=$?
        local kind=unknown
        [[ $result -ne 1 ]] || kind=absent
        verification_result macos-screenshots destination directory "$result" '' "$kind" || return 2
    fi
    screenshots_boolean_settings verify || return 2
    if ! LC_ALL=C awk -F '|' 'NF == 4 { found=1 } END { exit !found }' "$SCREENSHOTS_CONFIG"; then
        verification_coverage macos-screenshots scope no_requirement unknown
    fi
}
