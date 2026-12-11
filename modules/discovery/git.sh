#!/bin/bash

serialize_git_configuration() {
    local output_file="$1" index
    : > "$output_file" || return 2
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_DISCOVERY_SET[$index]}" == true ]] || continue
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == ignore || "${GIT_CONFIGURATION_FORMS[$index]}" == attributes || "${GIT_CONFIGURATION_FORMS[$index]}" == preference || "${GIT_CONFIGURATION_FORMS[$index]}" == profile ]]; then
            printf '[macseed]\n\t%s = %s\n' "${GIT_CONFIGURATION_KEYS[$index]#macseed.}" "${GIT_DISCOVERY_VALUES[$index]}" >> "$output_file" || return 2
            continue
        fi
        git config --file "$output_file" "${GIT_CONFIGURATION_KEYS[$index]}" \
            "${GIT_DISCOVERY_VALUES[$index]}" || return 2
    done
    git config --file "$output_file" --no-includes --list >/dev/null 2>&1 || return 2
}

discover_git() {
    local output_file="${BLUEPRINT_GENERATED_DIR:-config/generated}/git.conf"
    local index key value result warning_result=0 file_indices=() source_evidence="" preferences="" pref_status=0
    if ! command -v git >/dev/null 2>&1; then
        error "Git is not installed"
        return 2
    fi
    action "Exporting Git configuration..."
    git_global_observe source
    result=$?
    if [[ $result -eq 2 ]]; then
        error "Failed to inspect direct global Git configuration"
        return 2
    fi
    local profile_source="$GIT_PROFILE_GRAPH"
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        GIT_DISCOVERY_SET[$index]=false
        GIT_DISCOVERY_VALUES[$index]=""
    done
    if [[ $result -eq 1 ]]; then
        warning "Global Git configuration is externally managed; exporting empty snapshot"
        warning_result=1
    else
        preferences="$(python3 -B "$GIT_DOMAIN_DIR/preferences.py" capture </dev/null)" || pref_status=$?
        [[ $pref_status -le 1 ]] || { error "Failed to inspect Git preferences"; return 2; }
        if [[ $pref_status -eq 1 ]]; then
            warning "Some direct Git preferences could not be qualified"
            warning_result=1
        fi
        if [[ -n "$preferences" ]]; then
            while IFS=$'\t' read -r key value; do
                if ! index="$(git_configuration_index "$key")"; then
                    git_register_dynamic "$key" || return 2
                    index=$((${#GIT_CONFIGURATION_KEYS[@]} - 1))
                fi
                [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference ]] || return 2
                GIT_DISCOVERY_VALUES[$index]="$value"
                GIT_DISCOVERY_SET[$index]=true
            done <<< "$preferences"
        fi
        for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
            key="${GIT_CONFIGURATION_KEYS[$index]}"
            if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile ]]; then
                if [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 1 ]]; then
                    GIT_DISCOVERY_SET[$index]=true
                    GIT_DISCOVERY_VALUES[$index]="${GIT_GLOBAL_VALUES[$index]}"
                fi
                continue
            fi
            if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == ignore || "${GIT_CONFIGURATION_FORMS[$index]}" == attributes ]]; then
                value="$(git_ignore_call capture "$index")"
                result=$?
                if [[ $result -ne 0 ]]; then
                    [[ $result -eq 1 ]] || { error "Failed to inspect global Git ${GIT_CONFIGURATION_FORMS[$index]} rules"; return 2; }
                    warning "Global Git ${GIT_CONFIGURATION_FORMS[$index]} file or configuration is unsupported"
                    warning_result=1
                elif [[ -n "$value" ]]; then
                    GIT_DISCOVERY_SET[$index]=true
                    GIT_DISCOVERY_VALUES[$index]="$value"
                    file_indices+=("$index")
                    source_evidence="$GIT_GLOBAL_FILE_EVIDENCE"
                fi
                continue
            fi
            [[ ${GIT_GLOBAL_COUNTS[$index]} -gt 0 ]] || continue
            if [[ "$key" == alias.* && -z "${GIT_GLOBAL_ORIGINS[$index]}" ]]; then
                continue  # The source contains only an independently inventoried subsection.
            fi
            if [[ ${GIT_GLOBAL_COUNTS[$index]} -ne 1 ]]; then
                warning "Multiple direct global Git values excluded: $key"
                warning_result=1
                continue
            fi
            if ! value="$(git_observed_value "$index")" ||
               { [[ "$key" == core.editor ]] &&
                 ! git_configuration_editor_available "$value"; }; then
                warning "Unsupported direct global Git setting excluded: $key"
                warning_result=1
                continue
            fi
            GIT_DISCOVERY_SET[$index]=true
            GIT_DISCOVERY_VALUES[$index]="$value"
        done
    fi
    for index in ${file_indices[@]+"${file_indices[@]}"}; do
        # The file and the direct setting must still describe the same source.
        if ! git_global_observe source || [[ "$source_evidence" != "$GIT_GLOBAL_FILE_EVIDENCE" ]] ||
           ! value="$(git_ignore_call capture "$index")" || [[ "$value" != "${GIT_DISCOVERY_VALUES[$index]}" ]]; then
            error "Global Git ${GIT_CONFIGURATION_FORMS[$index]} rules or their binding changed during Discovery"
            return 2
        fi
    done
    if [[ -n "$preferences" || $pref_status -eq 1 ]]; then
        local latest latest_status=0
        latest="$(python3 -B "$GIT_DOMAIN_DIR/preferences.py" capture </dev/null)" || latest_status=$?
        if [[ "$latest" != "$preferences" || $latest_status -ne $pref_status ]]; then
            error "Git preference source changed during Discovery"
            return 2
        fi
    fi
    if [[ -n "$profile_source" ]] &&
       { ! git_global_observe source || [[ "$GIT_PROFILE_GRAPH" != "$profile_source" ]]; }; then
        error "Git profile source changed during Discovery"
        return 2
    fi
    if ! discovery_publish_file "$output_file" serialize_git_configuration; then
        error "Failed to publish Git configuration"
        return 2
    fi
    [[ $warning_result -eq 0 ]] || return 1
    success "Git configuration exported"
    detail "Configuration saved to: $output_file"
    return 0
}
