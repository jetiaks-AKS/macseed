#!/bin/bash
source "$(dirname "${BASH_SOURCE[0]}")/../application-interface/observation.sh" || return 2

GIT_CONFIGURATION_FILE="${BLUEPRINT_GENERATED_DIR:-config/generated}/git.conf"
GIT_DOMAIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || return 2
GIT_CONFIGURATION_KEYS=()
GIT_CONFIGURATION_NAMES=()
GIT_CONFIGURATION_FORMS=()
GIT_CONFIGURATION_VERSIONS=()
git_configuration_load_catalog() {
    local catalog key normalized version forms alias_pattern
    catalog="$(awk -F '\t' 'NF != 3 { exit 1 } { print $1 "\t" tolower($1) "\t" $2 "\t" $3 }' "$GIT_DOMAIN_DIR/settings.tsv")" || return 2
    [[ -n "$catalog" ]] || return 2
    GIT_GLOBAL_PATTERN='^(include\.path|includeif\..*|core\.excludesfile|core\.attributesfile'
    while IFS=$'\t' read -r key normalized version forms; do
        GIT_CONFIGURATION_KEYS+=("$key")
        GIT_CONFIGURATION_NAMES+=("$normalized")
        GIT_CONFIGURATION_FORMS+=("$forms")
        GIT_CONFIGURATION_VERSIONS+=("$version")
        if [[ "$forms" != ignore && "$forms" != attributes && "$forms" != profile && "$forms" != preference ]]; then
            GIT_GLOBAL_PATTERN+="|${normalized/./[.]}"
            if [[ "$key" == alias.* ]]; then
                alias_pattern="$(printf '%s' "${key#alias.}" | awk '{for(i=1;i<=length;i++) {c=substr($0,i,1); printf "[%s%s]",c,toupper(c)}}')"
                GIT_GLOBAL_PATTERN+="|alias[.]${alias_pattern}[.]command"
            fi
        fi
    done <<< "$catalog"
    GIT_GLOBAL_PATTERN+=')$'
}
git_configuration_load_catalog || return 2
GIT_STATIC_KEY_COUNT=${#GIT_CONFIGURATION_KEYS[@]}
GIT_CONFIGURATION_SET=()
GIT_CONFIGURATION_VALUES=()
GIT_CONFIGURATION_SELECTED=()
GIT_CONFIGURATION_ACTIONS=()
GIT_GLOBAL_IMPLICIT=()
GIT_GLOBAL_COUNTS=()
GIT_GLOBAL_VALUES=()
GIT_GLOBAL_ORIGINS=()
GIT_GLOBAL_WRITE_PATH=""
GIT_GLOBAL_EXTERNAL=false

git_configuration_index() {
    # Native Git lowercases section and variable names in --list output.
    local index
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        if [[ "$1" == "${GIT_CONFIGURATION_NAMES[$index]}" || "$1" == "${GIT_CONFIGURATION_KEYS[$index]}" ]]; then
            echo "$index"
            return 0
        fi
    done
    return 1
}

git_register_dynamic() {
    local key="$1" form
    [[ "$key" =~ ^macseed\.(profile|alias)-[a-z0-9-]{1,42}-[0-9a-f]{24}$ ]] || return 1
    [[ ${#GIT_CONFIGURATION_KEYS[@]} -lt $((GIT_STATIC_KEY_COUNT + 2048)) ]] || return 1
    form=preference
    [[ "$key" != macseed.profile-* ]] || form=profile
    GIT_CONFIGURATION_KEYS+=("$key")
    GIT_CONFIGURATION_NAMES+=("$key")
    GIT_CONFIGURATION_FORMS+=("$form")
    GIT_CONFIGURATION_VERSIONS+=(4)
    local idx=$((${#GIT_CONFIGURATION_KEYS[@]} - 1))
    GIT_CONFIGURATION_SET[$idx]=false
    GIT_CONFIGURATION_SELECTED[$idx]=true
    GIT_CONFIGURATION_ACTIONS[$idx]=skip
    GIT_GLOBAL_IMPLICIT[$idx]=false
    GIT_GLOBAL_COUNTS[$idx]=0
    GIT_GLOBAL_VALUES[$idx]=""
    GIT_GLOBAL_ORIGINS[$idx]=""
}

git_configuration_scope_selected() {
    if declare -F blueprint_exists >/dev/null && blueprint_exists &&
       declare -F blueprint_item_section_exists >/dev/null &&
       blueprint_item_section_exists git-configuration &&
       [[ -z "$(blueprint_selected_items git-configuration)" ]]; then
        return 1
    fi
    return 0
}

git_configuration_editor_binary() {
    case "$1" in
        vi|vim|nano|nvim|emacs) printf '%s\n' "$1" ;;
        'emacsclient -c') printf '%s\n' emacsclient ;;
        'subl -w') printf '%s\n' subl ;;
        'mate -w') printf '%s\n' mate ;;
        'code --wait') printf '%s\n' code ;;
        *) return 1 ;;
    esac
}

git_configuration_editor_available() {
    printf '%s' "$1" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" editor > /dev/null
}

git_configuration_normalize_boolean() {
    local normalized
    normalized="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
    case "$normalized" in
        true|yes|on|1) printf '%s\n' true ;;
        ""|false|no|off|0) printf '%s\n' false ;;
        *) return 1 ;;
    esac
}

git_configuration_validate_value() {
    local key="$1" value="$2" index forms
    case "$key" in
        user.name|user.email)
            [[ -n "$value" && "$value" =~ [^[:space:]] &&
               ! "$value" =~ [[:cntrl:]] ]] &&
                printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" public-value
            ;;
        init.defaultBranch)
            printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" public-value &&
                application_observe local git check-ref-format --branch "$value" >/dev/null 2>&1
            ;;
        core.editor) git_configuration_editor_binary "$value" >/dev/null ;;
        alias.*) printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" alias ;;
        macseed.globalAttributes) printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" validate attributes ;;
        macseed.personalProfile|macseed.workProfile|macseed.profile-*)
            printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/profiles.py" validate "$key"
            ;;
        macseed.globalIgnore)
            printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" validate
            ;;
        *)
            index="$(git_configuration_index "$key")" || return 1
            forms="${GIT_CONFIGURATION_FORMS[$index]}"
            if [[ "$forms" == preference ]]; then
                printf '%s' "$value" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" validate "$key"
                return $?
            fi
            [[ -n "$value" && "$value" != *';'* && ";$forms;" == *";$value;"* ]]
            ;;
    esac
}

git_global_file_stamp() {
    if [[ -L "$1" ]]; then return 2; fi
    if [[ -e "$1" ]]; then
        stat -f '%d:%i:%u:%p:%l:%.9Fm:%.9Fc:%z' "$1"
    else
        printf '%s' absent
    fi
}

# Return 1 for external ownership and 2 for an observation error.
git_global_observe() {
    local mode="${1:-target}"
    local dot="$HOME/.gitconfig" xdg_root="${XDG_CONFIG_HOME:-$HOME/.config}"
    local xdg="$xdg_root/git/config" path parent owner stream
    local scope origin record key value index status dot_stamp xdg_stamp
    GIT_GLOBAL_FILE_EVIDENCE=""
    GIT_PROFILE_GRAPH=""
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        GIT_GLOBAL_IMPLICIT[$index]=false
        GIT_GLOBAL_COUNTS[$index]=0
        GIT_GLOBAL_VALUES[$index]=""
        GIT_GLOBAL_ORIGINS[$index]=""
    done
    GIT_GLOBAL_WRITE_PATH=""
    GIT_GLOBAL_EXTERNAL=false

    [[ -n "$HOME" && "$HOME" == /* && -d "$HOME" && ! -L "$HOME" ]] || return 2
    if [[ -n "${GIT_CONFIG_GLOBAL+x}${GIT_CONFIG_COUNT+x}${GIT_CONFIG_PARAMETERS+x}${GIT_CONFIG+x}" ]]; then
        GIT_GLOBAL_EXTERNAL=true
        return 1
    fi
    [[ "$xdg_root" == /* ]] || return 2
    if [[ -L "$xdg_root" || -L "$xdg_root/git" ]]; then
        GIT_GLOBAL_EXTERNAL=true
        return 1
    fi
    for path in "$dot" "$xdg"; do
        parent="${path%/*}"
        if [[ -L "$path" || -L "$parent" ]]; then
            GIT_GLOBAL_EXTERNAL=true
            return 1
        fi
        if [[ -e "$path" ]]; then
            [[ -f "$path" && -r "$path" ]] || return 2
            owner="$(stat -f '%u' "$path")" || return 2
            if [[ "$owner" != "$(id -u)" ]]; then
                GIT_GLOBAL_EXTERNAL=true
                return 1
            fi
        fi
    done
    if [[ "$mode" == target ]]; then
        [[ ! -e "$dot" || -w "$dot" ]] || return 2
    fi
    GIT_GLOBAL_WRITE_PATH="$dot"
    if [[ ! -e "$dot" && -e "$xdg" ]]; then
        if [[ "$mode" == target ]]; then
            [[ -w "$xdg" ]] || return 2
        fi
        GIT_GLOBAL_WRITE_PATH="$xdg"
    fi
    dot_stamp="$(git_global_file_stamp "$dot")" && xdg_stamp="$(git_global_file_stamp "$xdg")" || return 2
    GIT_GLOBAL_FILE_EVIDENCE="$dot_stamp/$xdg_stamp"
    [[ -e "$dot" || -e "$xdg" ]] || return 0

    stream="$(mktemp)" || return 2
    # Git's --global query can select ~/.gitconfig when both global files
    # exist. Probe that layer, then inventory each validated physical file.
    if ! application_observe local git config --global --no-includes --null --name-only --list --show-origin --show-scope >/dev/null 2>/dev/null; then
        rm -f "$stream"
        return 2
    fi
    for path in "$xdg" "$dot"; do
        [[ -e "$path" ]] || continue
        status=0
        application_observe local git config --file "$path" --no-includes --null --show-origin --show-scope \
            --get-regexp "$GIT_GLOBAL_PATTERN" > "$stream" 2>/dev/null || status=$?
        [[ $status -ne 1 ]] || continue
        if [[ $status -ne 0 ]]; then
            rm -f "$stream"
            return 2
        fi
        while IFS= read -r -d '' scope &&
              IFS= read -r -d '' origin &&
              IFS= read -r -d '' record; do
            [[ "$scope" == command && "$origin" == "file:$path" ]] || {
                rm -f "$stream"
                return 2
            }
            key="${record%%$'\n'*}"
            value="${record#*$'\n'}"
            if [[ "$record" != *$'\n'* ]]; then
                value=true  # The native valueless boolean form.
                case "$key" in
                    fetch.prune|push.autosetupremote|rebase.autosquash|merge.ff|commit.verbose|rerere.enabled) ;;
                    *) index="$(git_configuration_index "$key")" || { rm -f "$stream"; return 2; }
                       [[ "${GIT_CONFIGURATION_FORMS[$index]}" == *true* ]] || { rm -f "$stream"; return 2; } ;;
                esac
            fi
            case "$key" in
                include.path|includeif.*) GIT_GLOBAL_EXTERNAL=true; continue ;;
                macseed.globalignore) continue ;; # Generated-only compound requirement.
                core.excludesfile) key=macseed.globalIgnore ;;
                core.attributesfile) key=macseed.globalAttributes ;;
                alias.*.command)
                    # Preserve a second, subsection-based alias definition even if it is the only one.
                    key="$(printf '%s' "${key%.command}" | tr '[:upper:]' '[:lower:]')"
                    index="$(git_configuration_index "$key")" || continue
                    GIT_GLOBAL_COUNTS[$index]=2
                    continue
                    ;;
            esac
            index="$(git_configuration_index "$key")" || continue
            [[ "$record" == *$'\n'* ]] || GIT_GLOBAL_IMPLICIT[$index]=true
            GIT_GLOBAL_COUNTS[$index]=$((GIT_GLOBAL_COUNTS[$index] + 1))
            GIT_GLOBAL_VALUES[$index]="$value"
            GIT_GLOBAL_ORIGINS[$index]="$path"
        done < "$stream"
    done
    rm -f "$stream"
    [[ "$(git_global_file_stamp "$dot")" == "$dot_stamp" && "$(git_global_file_stamp "$xdg")" == "$xdg_stamp" ]] || return 2
    if [[ "$GIT_GLOBAL_EXTERNAL" == true ]]; then
        local profiles row
        profiles="$(python3 -B "$GIT_DOMAIN_DIR/profiles.py" scan </dev/null)" || return $?
        [[ "$(git_global_file_stamp "$dot")" == "$dot_stamp" && "$(git_global_file_stamp "$xdg")" == "$xdg_stamp" ]] || return 2
        GIT_PROFILE_GRAPH="${profiles%%$'\n'*}"
        [[ "$GIT_PROFILE_GRAPH" =~ ^[0-9a-f]{64}$ ]] || return 2
        while IFS=$'\t' read -r key row; do
            if ! index="$(git_configuration_index "$key")"; then
                git_register_dynamic "$key" || return 2
                index=$((${#GIT_CONFIGURATION_KEYS[@]} - 1))
            fi
            [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile && -n "$row" ]] || return 2
            GIT_GLOBAL_COUNTS[$index]=1
            GIT_GLOBAL_VALUES[$index]="$row"
            GIT_GLOBAL_ORIGINS[$index]="$dot"
        done <<< "${profiles#*$'\n'}"
        GIT_GLOBAL_EXTERNAL=false
    fi
    return 0
}

load_git_configuration() {
    local config_file="${1:-$GIT_CONFIGURATION_FILE}" listed key index value stream
    local counts=() compound_input=false
    [[ -f "$config_file" && -r "$config_file" ]] || {
        error "$config_file not found or unreadable; run Discovery again"
        return 2
    }
    stream="$(mktemp)" || return 2
    if ! application_observe local git config --file "$config_file" --no-includes --null --list > "$stream" 2>/dev/null; then
        rm -f "$stream"
        error "Invalid generated Git configuration; run Discovery again"
        return 2
    fi
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        counts[$index]=0
        GIT_CONFIGURATION_SET[$index]=false
        GIT_CONFIGURATION_VALUES[$index]=""
        GIT_CONFIGURATION_SELECTED[$index]=true
    done
    while IFS= read -r -d '' listed; do
        [[ "$listed" == *$'\n'* ]] || { rm -f "$stream"; return 2; }
        key="${listed%%$'\n'*}"
        value="${listed#*$'\n'}"
        if ! index="$(git_configuration_index "$key")"; then
            git_register_dynamic "$key" || { rm -f "$stream"; error "Unknown generated Git configuration key"; return 2; }
            index=$((${#GIT_CONFIGURATION_KEYS[@]} - 1))
            counts[$index]=0
        fi
        counts[$index]=$((counts[$index] + 1))
        if [[ ${counts[$index]} -ne 1 ]] ||
           ! git_configuration_validate_value "${GIT_CONFIGURATION_KEYS[$index]}" "$value"; then
            rm -f "$stream"
            error "Invalid or duplicate generated Git setting: $key"
            return 2
        fi
        [[ "${GIT_CONFIGURATION_KEYS[$index]}" != macseed.* ]] || compound_input=true
        GIT_CONFIGURATION_SET[$index]=true
        GIT_CONFIGURATION_VALUES[$index]="$value"
    done < "$stream"
    rm -f "$stream"
    if [[ "$compound_input" == true ]]; then
        python3 -B "$GIT_DOMAIN_DIR/profiles.py" snapshot < "$config_file" || return 2
    fi
    if declare -F blueprint_exists >/dev/null && blueprint_exists &&
       declare -F blueprint_item_section_exists >/dev/null &&
       blueprint_item_section_exists git-configuration; then
        for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
            [[ "${GIT_CONFIGURATION_SET[$index]}" == true ]] || continue
            blueprint_item_selected git-configuration "${GIT_CONFIGURATION_KEYS[$index]}" ||
                GIT_CONFIGURATION_SELECTED[$index]=false
        done
    fi
    return 0
}

is_git_installed() { command -v git >/dev/null 2>&1; }
check_git() {
    if is_git_installed; then success "Git already installed"; return 0; fi
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
        if [[ "${MODE:-}" == --dry-run ]] ||
           { ! bootstrap_item_scope_selected git-repositories &&
             { ! blueprint_category_enabled git-configuration || ! git_configuration_scope_selected; }; }; then
            warning "Git is not available for inspection"
            return 1
        fi
    fi
    error "Git is not installed"
    return 2
}

# Bare booleans already arrive as true. Git treats an explicit empty value as false.
git_observed_value() {
    local index="$1" value="${GIT_GLOBAL_VALUES[$1]}" forms="${GIT_CONFIGURATION_FORMS[$1]}"
    if [[ ";$forms;" == *';true;'* && ";$forms;" == *';false;'* ]]; then
        if [[ -z "$value" || ";$forms;" != *";$value;"* ]]; then
            value="$(git_configuration_normalize_boolean "$value")" || return 1
        fi
    fi
    git_configuration_validate_value "${GIT_CONFIGURATION_KEYS[$index]}" "$value" || return 1
    printf '%s' "$value"
}

git_configuration_matches() {
    local actual
    actual="$(git_observed_value "$1")" || return 1
    [[ "$actual" == "${GIT_CONFIGURATION_VALUES[$1]}" ]]
}

git_ignore_call() {
    local mode="$1" index="$2" domain="${GIT_CONFIGURATION_FORMS[$2]}"
    printf '%s\0%s\0%s\0%s' "${GIT_GLOBAL_COUNTS[$index]}" "${GIT_GLOBAL_VALUES[$index]}" \
        "${GIT_CONFIGURATION_VALUES[$index]:-}" "${3:-}" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" "$mode" "$domain"
}

git_ignore_plan() {
    local output result
    output="$(git_ignore_call "${2:-plan}" "$1")"
    result=$?
    GIT_IGNORE_STATE=blocked
    GIT_IGNORE_EVIDENCE=""
    GIT_IGNORE_BINDING=-
    [[ $result -ne 1 ]] || return 0
    [[ $result -eq 0 ]] || return 2
    read -r GIT_IGNORE_STATE GIT_IGNORE_EVIDENCE GIT_IGNORE_BINDING <<< "$output"
    [[ "$GIT_IGNORE_EVIDENCE" =~ ^[0-9a-f]{64}$ ]] || return 2
}

git_configuration_writable_origin() {
    local path="$1" parent="${1%/*}"
    [[ -d "$parent" && ! -L "$parent" && -w "$parent" && -x "$parent" &&
       ! -L "$path" && ( ! -e "$path" || ( -f "$path" && -w "$path" ) ) &&
       ! -e "$path.lock" && ! -L "$path.lock" ]] || return 1
    python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" writable-origin "$path" </dev/null
}

git_scalar_call() {
    local mode="$1" path="$2" key="$3" operation="$4" old="$5" new="$6"
    case "$operation" in 0) operation=create ;; 1) operation=restore ;; esac
    printf '%s\0%s' "$old" "$new" | python3 -B "$GIT_DOMAIN_DIR/snapshot.py" "$mode" "$path" "$key" "$operation"
}

git_ignore_apply() {
    local index="$1" expected="$2" binding="$3" write_path="$4"
    git_ignore_plan "$index" || return 2
    [[ "$GIT_IGNORE_EVIDENCE" == "$expected" && "$GIT_IGNORE_BINDING" == "$binding" ]] || return 1
    [[ "$binding" == - ]] || git_configuration_writable_origin "$write_path" || return 1
    if [[ "$GIT_IGNORE_STATE" == create ]]; then
        local receipt
        receipt="$(git_ignore_call publish "$index" "$expected")" || return 2
        MACSEED_GIT_CREATED_DIRS+=$'\n'"$receipt"
        MODULE_CHANGED=true
    fi
    git_global_observe || return 2
    git_ignore_plan "$index" || return 2
    if [[ "$binding" != - ]]; then
        [[ "$GIT_IGNORE_STATE" == bind && "$GIT_IGNORE_BINDING" == "$binding" &&
           "$GIT_GLOBAL_WRITE_PATH" == "$write_path" ]] || return 2
        git_configuration_writable_origin "$write_path" || return 2
        printf '%s' "${GIT_CONFIGURATION_VALUES[$index]}" | python3 -B "$GIT_DOMAIN_DIR/global_ignore.py" bind \
            "${GIT_CONFIGURATION_FORMS[$index]}" "$write_path" "$GIT_IGNORE_EVIDENCE" || return 2
        MODULE_CHANGED=true
        git_global_observe || return 2
        git_ignore_plan "$index" || return 2
        [[ "${GIT_GLOBAL_ORIGINS[$index]}" == "$write_path" ]] || return 2
    fi
    [[ "$GIT_IGNORE_STATE" == match ]] || return 2
}

git_profile_call() {
    local index
    {
        for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
            if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile && "${GIT_CONFIGURATION_SET[$index]}" == true &&
                  "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]]; then
                printf '%s\t%s\n' "${GIT_CONFIGURATION_KEYS[$index]}" "${GIT_CONFIGURATION_VALUES[$index]}"
            fi
        done
    } | python3 -B "$GIT_DOMAIN_DIR/profiles.py" "$@"
}

git_profiles_plan() {
    local index output key state
    GIT_PROFILE_STATES=()
    GIT_PROFILE_PLAN=""
    GIT_PROFILE_CONFLICT=false
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile && "${GIT_CONFIGURATION_SET[$index]}" == true &&
           "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]] || continue
        GIT_PROFILE_STATES[$index]=blocked
    done
    [[ ${#GIT_PROFILE_STATES[@]} -gt 0 ]] || return 0
    local status=0
    output="$(git_profile_call "${1:-plan}")" || status=$?
    [[ $status -le 1 ]] || return 2
    if [[ $status -eq 1 ]]; then
        GIT_PROFILE_CONFLICT=true
        return 0
    fi
    GIT_PROFILE_PLAN="${output%%$'\n'*}"
    [[ "$GIT_PROFILE_PLAN" =~ ^[0-9a-f]{64}$ ]] || return 2
    while read -r key state; do
        index="$(git_configuration_index "$key")" || return 2
        case "$state" in
            match|create|bind) ;;
            different) GIT_PROFILE_CONFLICT=true ;;
            *) return 2 ;;
        esac
        GIT_PROFILE_STATES[$index]="$state"
    done <<< "${output#*$'\n'}"
}

git_preferences_plan() {
    local index input="" output key state token rc=0
    GIT_PREFERENCE_STATES=() GIT_PREF_PROOFS=()
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference && "${GIT_CONFIGURATION_SET[$index]}" == true &&
           "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]] || continue
        GIT_PREFERENCE_STATES[$index]=blocked
        input+="${GIT_CONFIGURATION_KEYS[$index]}"$'\t'"${GIT_CONFIGURATION_VALUES[$index]}"$'\n'
    done
    [[ -n "$input" ]] || return 0
    output="$(printf '%s' "$input" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" plan)" || rc=$?
    [[ $rc -ne 1 ]] || return 0
    [[ $rc -eq 0 ]] || return 2
    while read -r key state token; do
        index="$(git_configuration_index "$key")" || return 2
        GIT_PREFERENCE_STATES[$index]="$state"
        GIT_PREF_PROOFS[$index]="$token"
    done <<< "$output"
}

git_configuration_bind_observation() {
    local index fingerprint
    [[ -n "${MACSEED_GIT_PREVIEW_EVIDENCE:-}${MACSEED_GIT_EXPECTED_EVIDENCE:-}" ]] || return 0
    fingerprint="$({
        printf '%s\0' "$GIT_GLOBAL_EXTERNAL" "$GIT_GLOBAL_WRITE_PATH" "$GIT_GLOBAL_FILE_EVIDENCE" "$GIT_IGNORE_STATE" "$GIT_IGNORE_BINDING" "$GIT_IGNORE_EVIDENCE"
        printf '%s\0' "$GIT_PROFILE_GRAPH" "$GIT_PROFILE_PLAN" "${GIT_EDITOR_EVIDENCE:-}"
        for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
            [[ "${GIT_CONFIGURATION_SET[$index]}" == true && "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]] || continue
            printf '%s\0' "${GIT_PREF_PROOFS[$index]:-}" "${GIT_FILE_PROOFS[$index]:-}"
            printf '%s\0' "$index" "${GIT_CONFIGURATION_ACTIONS[$index]}" "${GIT_GLOBAL_IMPLICIT[$index]}" "${GIT_GLOBAL_COUNTS[$index]}" \
                "${GIT_GLOBAL_VALUES[$index]}" "${GIT_GLOBAL_ORIGINS[$index]}"
        done
    } | shasum -a 256)" || return 2
    fingerprint="${fingerprint%% *}"
    [[ "$fingerprint" =~ ^[0-9a-f]{64}$ ]] || return 2
    if [[ -n "${MACSEED_GIT_EXPECTED_EVIDENCE:-}" && "$fingerprint" != "$MACSEED_GIT_EXPECTED_EVIDENCE" ]]; then
        error "Selected Git configuration changed after preparation"
        return 2
    fi
    if [[ -n "${MACSEED_GIT_PREVIEW_EVIDENCE:-}" && "${BUNDLE_RESTORE_PREVIEW:-false}" == true ]]; then
        (umask 077; set -C; printf '%s' "$fingerprint" > "$MACSEED_GIT_PREVIEW_EVIDENCE") || return 2
    fi
}

inspect_git_configuration() {
    local index key warnings=false result
    GIT_EDITOR_EVIDENCE=""
    GIT_PROFILE_PLAN=""
    GIT_IGNORE_STATE=unselected
    GIT_IGNORE_BINDING=-
    GIT_IGNORE_EVIDENCE=""
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do GIT_CONFIGURATION_ACTIONS[$index]=skip; done
    load_git_configuration || return 2
    git_global_observe
    result=$?
    if [[ $result -eq 1 ]]; then
        git_configuration_bind_observation || return 2
        preview_record git-configuration scope none conflict external_management
        warning "Global Git configuration is externally managed"
        return 1
    fi
    if [[ $result -ne 0 ]]; then
        error "Failed to inspect direct global Git configuration"
        return 2
    fi
    git_profiles_plan || return 2
    git_preferences_plan || return 2
    GIT_FILE_STATES=() GIT_FILE_BINDINGS=() GIT_FILE_PROOFS=()
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_SET[$index]}" == true &&
           "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]] || continue
        key="${GIT_CONFIGURATION_KEYS[$index]}"
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile ]]; then
            case "${GIT_PROFILE_STATES[$index]}" in
                match) preview_record git-configuration "$key" none satisfied ;;
                create|bind)
                    if [[ "$GIT_PROFILE_CONFLICT" == false ]]; then
                        preview_record git-configuration "$key" set_setting planned
                        GIT_CONFIGURATION_ACTIONS[$index]=create
                    else
                        preview_record git-configuration "$key" none conflict target_conflict
                        warnings=true
                    fi ;;
                *) preview_record git-configuration "$key" none conflict target_conflict
                   warning "Git identity profile origin, scope or fragment conflicts: $key"
                   warnings=true ;;
            esac
        elif [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference ]]; then
            case "${GIT_PREFERENCE_STATES[$index]:-blocked}" in
                match) preview_record git-configuration "$key" none satisfied ;;
                create) preview_record git-configuration "$key" set_setting planned
                        GIT_CONFIGURATION_ACTIONS[$index]=create ;;
                unavailable) preview_record git-configuration "$key" set_setting blocked dependency_unavailable
                             warning "Required Git preference provider or public reference unavailable: $key"
                             warnings=true ;;
                *) preview_record git-configuration "$key" none conflict target_conflict
                   warning "Git preference or required provider could not be qualified: $key"
                   warnings=true ;;
            esac
        elif [[ "$key" == macseed.globalIgnore || "$key" == macseed.globalAttributes ]]; then
            git_ignore_plan "$index" || return 2
            if [[ "$GIT_IGNORE_BINDING" != - ]] && ! git_configuration_writable_origin "$GIT_GLOBAL_WRITE_PATH"; then
                GIT_IGNORE_STATE=blocked
            fi
            GIT_FILE_STATES[$index]="$GIT_IGNORE_STATE" GIT_FILE_PROOFS[$index]="$GIT_IGNORE_EVIDENCE" GIT_FILE_BINDINGS[$index]="$GIT_IGNORE_BINDING"
            case "$GIT_IGNORE_STATE" in
                match) preview_record git-configuration "$key" none satisfied ;;
                create|bind)
                    preview_record git-configuration "$key" set_setting planned
                    GIT_CONFIGURATION_ACTIONS[$index]=create ;;
                different) preview_record git-configuration "$key" none conflict target_conflict
                   warning "Existing global Git ${GIT_CONFIGURATION_FORMS[$index]} rules or binding differ"
                   warnings=true ;;
                *) preview_record git-configuration "$key" none conflict external_management
                   warning "Global Git ${GIT_CONFIGURATION_FORMS[$index]} rules, path or metadata could not be qualified"
                   warnings=true ;;
            esac
        elif [[ "$key" == core.editor ]] && ! GIT_EDITOR_EVIDENCE="$(printf '%s' "${GIT_CONFIGURATION_VALUES[$index]}" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" editor)"; then
            preview_record git-configuration "$key" set_setting blocked editor_unavailable
            warning "Git editor dependency unavailable: $key"
            warnings=true
        elif [[ ${GIT_GLOBAL_COUNTS[$index]} -le 1 ]] &&
             { [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 0 ]] || ! git_configuration_matches "$index"; } &&
             ! git_scalar_call scalar-plan "${GIT_GLOBAL_ORIGINS[$index]:-$GIT_GLOBAL_WRITE_PATH}" "$key" \
                 "${GIT_GLOBAL_COUNTS[$index]}" \
                 "${GIT_GLOBAL_VALUES[$index]}" "${GIT_CONFIGURATION_VALUES[$index]}"; then
            preview_record git-configuration "$key" none conflict target_conflict
            warning "Global Git configuration cannot be written safely: $key"
            warnings=true
        elif [[ ${GIT_GLOBAL_COUNTS[$index]} -gt 1 ]]; then
            preview_record git-configuration "$key" none conflict multiple_values
            warning "Multiple direct global Git values: $key"
            warnings=true
        elif [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 1 ]]; then
            if ! git_configuration_matches "$index"; then
                if [[ "$key" == alias.* || "${GIT_GLOBAL_IMPLICIT[$index]}" == true ]] ||
                   { [[ "${GIT_CONFIGURATION_VERSIONS[$index]}" != 1 ]] && ! git_observed_value "$index" >/dev/null; }; then
                    preview_record git-configuration "$key" none conflict target_conflict
                    warning "Existing Git setting conflicts with the saved requirement: $key"
                    warnings=true
                elif [[ "${BUNDLE_RESTORE_ACTIVE:-false}" == true || "${BUNDLE_RESTORE_PREVIEW:-false}" == true ]]; then
                    preview_record git-configuration "$key" set_setting planned
                    GIT_CONFIGURATION_ACTIONS[$index]=restore
                else
                    preview_record git-configuration "$key" none conflict target_conflict
                    warning "Existing Git setting differs; preserving: $key"
                    warnings=true
                fi
            else
                preview_record git-configuration "$key" none satisfied
            fi
        else
            preview_record git-configuration "$key" set_setting planned
            GIT_CONFIGURATION_ACTIONS[$index]=create
        fi
    done
    git_configuration_bind_observation || return 2
    [[ "$warnings" == false ]]
}

check_git_configuration() {
    local result index
    inspect_git_configuration
    result=$?
    [[ $result -ne 2 ]] || return 2
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_ACTIONS[$index]:-skip}" != create ]] || return 1
    done
    return "$result"
}

preview_git_configuration() {
    local result index
    inspect_git_configuration
    result=$?
    [[ $result -ne 2 ]] || return 2
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_ACTIONS[$index]:-skip}" != skip ]] || continue
        preview_action "Would set Git setting: ${GIT_CONFIGURATION_KEYS[$index]}"
    done
    return "$result"
}

configure_git() {
    local result index key expected_path warnings=false receipt
    local -x MACSEED_GIT_CREATED_DIRS="" MACSEED_GIT_SCOPE_RECEIPTS="${WORKSPACE_GIT_SCOPE_RECEIPTS:-}"
    inspect_git_configuration
    result=$?
    [[ $result -ne 2 ]] || return 2
    [[ "$GIT_GLOBAL_EXTERNAL" == false ]] || return 1
    [[ $result -eq 0 ]] || warnings=true
    local planned=("${GIT_CONFIGURATION_ACTIONS[@]}")
    local observed_implicit=("${GIT_GLOBAL_IMPLICIT[@]}")
    local observed_counts=("${GIT_GLOBAL_COUNTS[@]}") observed_values=("${GIT_GLOBAL_VALUES[@]}")
    local observed_origins=("${GIT_GLOBAL_ORIGINS[@]}") observed_write_path="$GIT_GLOBAL_WRITE_PATH"
    local write_result operation_action
    # Activate the qualified group against its exact Prepare observation before
    # scalar writes change the root. Missing global defaults are inserted before
    # its conditional declarations by the guarded default writer below.
    for index in "${!GIT_PROFILE_STATES[@]}"; do
        [[ "${planned[$index]}" == create ]] || continue
        write_result=0
        receipt="$(git_profile_call apply "$GIT_PROFILE_PLAN")" || write_result=$?
        MACSEED_GIT_CREATED_DIRS+=$'\n'"$receipt"
        if [[ $write_result -ne 0 ]]; then
            [[ $write_result -ne 3 ]] || MODULE_CHANGED=true
            declare -F verification_operation_hook >/dev/null &&
                verification_operation_hook git-configuration "${GIT_CONFIGURATION_KEYS[$index]}" set_setting failure publication_failed
            error "Git profile publication stopped; inspect the configuration and any retained predecessor before retry"
            return 2
        fi
        MODULE_CHANGED=true
        break
    done
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        key="${GIT_CONFIGURATION_KEYS[$index]}"
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile ]]; then
            [[ "${GIT_CONFIGURATION_SET[$index]}" == true && "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]] || continue
            case "${GIT_PROFILE_STATES[$index]}" in
                match) declare -F verification_application_operation_hook >/dev/null &&
                           verification_application_operation_hook git-configuration "$key" create noop ;;
                create|bind)
                    if [[ "${planned[$index]}" == create ]]; then
                        declare -F verification_operation_hook >/dev/null &&
                            verification_operation_hook git-configuration "$key" set_setting success
                    else
                        declare -F verification_application_operation_hook >/dev/null &&
                            verification_application_operation_hook git-configuration "$key" create skipped target_conflict
                    fi ;;
                *) declare -F verification_application_operation_hook >/dev/null &&
                       verification_application_operation_hook git-configuration "$key" create skipped target_conflict ;;
            esac
            continue
        fi
        if [[ "${planned[$index]:-skip}" == skip ]]; then
            if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true && "${GIT_CONFIGURATION_SET[$index]}" == true && "${GIT_CONFIGURATION_SELECTED[$index]}" == true ]]; then
                if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference && "${GIT_PREFERENCE_STATES[$index]:-}" == match ]] ||
                   [[ "${GIT_FILE_STATES[$index]:-}" == match ]]; then
                    verification_application_operation_hook git-configuration "$key" create noop
                elif [[ "${GIT_PREFERENCE_STATES[$index]:-}" == unavailable ]]; then
                    verification_application_operation_hook git-configuration "$key" create skipped dependency_unavailable
                elif [[ "$key" == macseed.globalIgnore || "$key" == macseed.globalAttributes || "${GIT_CONFIGURATION_FORMS[$index]}" == preference ]]; then
                    verification_application_operation_hook git-configuration "$key" create skipped target_conflict
                elif [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 0 ]]; then
                    verification_application_operation_hook git-configuration "$key" create skipped dependency_unavailable
                elif [[ "$GIT_GLOBAL_EXTERNAL" == true || ${GIT_GLOBAL_COUNTS[$index]} -gt 1 ]] || ! git_configuration_matches "$index"; then
                    verification_application_operation_hook git-configuration "$key" create skipped target_conflict
                else
                    verification_application_operation_hook git-configuration "$key" create noop
                fi
            fi
            continue
        fi
        git_global_observe
        result=$?
        if [[ $result -eq 1 ]]; then
            warning "Global Git configuration became externally managed"
            warnings=true
            continue
        fi
        if [[ $result -ne 0 ]]; then
            error "Failed to inspect direct global Git configuration"
            return 2
        fi
        local dependency_status="" editor_evidence
        if [[ "${GIT_GLOBAL_IMPLICIT[$index]}" != "${observed_implicit[$index]}" ||
              ${GIT_GLOBAL_COUNTS[$index]} -ne ${observed_counts[$index]} ||
              "${GIT_GLOBAL_VALUES[$index]}" != "${observed_values[$index]}" ||
              "${GIT_GLOBAL_ORIGINS[$index]}" != "${observed_origins[$index]}" ||
              "$GIT_GLOBAL_WRITE_PATH" != "$observed_write_path" ]]; then
            dependency_status=target_changed
        elif [[ "$key" == core.editor ]]; then
            if ! editor_evidence="$(printf '%s' "${GIT_CONFIGURATION_VALUES[$index]}" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" editor)"; then
                dependency_status=editor_unavailable
            elif [[ "$editor_evidence" != "$GIT_EDITOR_EVIDENCE" ]]; then
                dependency_status=target_changed
            fi
        fi
        if [[ -n "$dependency_status" ]]; then
            declare -F verification_application_operation_hook >/dev/null &&
                verification_application_operation_hook git-configuration "$key" inspect skipped "$dependency_status"
            warning "Git setting changed or dependency unavailable: $key"
            warnings=true
            continue
        fi
        expected_path="$GIT_GLOBAL_WRITE_PATH"
        action "Configuring Git setting: $key"
        write_result=0
        operation_action=create
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference ]]; then
            if ! printf '%s' "${GIT_CONFIGURATION_VALUES[$index]}" | python3 -B "$GIT_DOMAIN_DIR/preferences.py" apply "$key" "${GIT_PREF_PROOFS[$index]}"; then
                declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" set_setting failure publication_failed
                error "Git preference or provider changed during publication"
                return 2
            fi
            MODULE_CHANGED=true
            declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" set_setting success
            continue
        fi
        if [[ "$key" == macseed.globalIgnore || "$key" == macseed.globalAttributes ]]; then
            git_ignore_apply "$index" "${GIT_FILE_PROOFS[$index]}" "${GIT_FILE_BINDINGS[$index]}" "$observed_write_path"
            write_result=$?
            if [[ $write_result -ne 0 ]]; then
                declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" set_setting failure publication_failed
                error "Global Git ${GIT_CONFIGURATION_FORMS[$index]} file or binding changed during publication"
                return 2
            fi
            declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" set_setting success
            continue
        fi
        expected_path="${observed_origins[$index]:-$observed_write_path}"
        if [[ "${planned[$index]}" == restore ]]; then
            operation_action=set_setting
        fi
        if [[ "${planned[$index]}" == create && -n "$GIT_PROFILE_GRAPH" && ( "$key" == user.name || "$key" == user.email ) ]]; then
            printf '%s' "${GIT_CONFIGURATION_VALUES[$index]}" | python3 -B "$GIT_DOMAIN_DIR/profiles.py" default "$key" "$GIT_PROFILE_GRAPH" || write_result=$?
        else
            git_scalar_call scalar "$expected_path" "$key" "${planned[$index]}" "${observed_values[$index]}" "${GIT_CONFIGURATION_VALUES[$index]}" || write_result=$?
        fi
        if [[ $write_result -ne 0 ]]; then
            declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" "$operation_action" failure execution_failed
            error "Failed to configure Git setting: $key"
            return 2
        fi
        # Shared lifecycle flag is read by the calling module wrapper.
        # shellcheck disable=SC2034
        MODULE_CHANGED=true
        declare -F verification_operation_hook >/dev/null && verification_operation_hook git-configuration "$key" "$operation_action" success
        git_global_observe
        result=$?
        if [[ $result -ne 0 || "$GIT_GLOBAL_WRITE_PATH" != "$observed_write_path" ||
              ${GIT_GLOBAL_COUNTS[$index]} -ne 1 ||
              "${GIT_GLOBAL_ORIGINS[$index]}" != "$expected_path" ||
              "${GIT_GLOBAL_VALUES[$index]}" != "${GIT_CONFIGURATION_VALUES[$index]}" ]]; then
            local verify_result=1
            [[ $result -eq 0 ]] || verify_result=2
            declare -F verification_post_hook >/dev/null && verification_post_hook "$verify_result"
            error "Git configuration verification failed: $key"
            return 2
        fi
    done
    [[ "$warnings" == false ]] || return 1
    success "Git configuration verified"
    return 0
}

# Compare direct global values using the production provenance reader. Source
# mode omits target writability gates; mutation policy continues using target.
verify_git_configuration() {
    verification_category_selected git-configuration || return 0
    local keys="" index key result
    if ! git_configuration_scope_selected; then
        verification_coverage git-configuration scope excluded unknown
        return 0
    fi
    load_git_configuration || { verification_input_error git-configuration; return 0; }
    for index in "${!GIT_CONFIGURATION_KEYS[@]}"; do
        [[ "${GIT_CONFIGURATION_SET[$index]}" != true ]] || keys="${keys}${keys:+$'\n'}${GIT_CONFIGURATION_KEYS[$index]}"
    done
    verification_select_subjects git-configuration "$keys" || return 2
    [[ ${#GV_SUBJECTS[@]} -gt 0 ]] || return 0
    git_global_observe source
    result=$?
    git_profiles_plan check || return 2
    git_preferences_plan || return 2
    for key in "${GV_SUBJECTS[@]}"; do
        index="$(git_configuration_index "$key")" || return 2
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == profile ]]; then
            if [[ $result -ne 0 ]]; then
                verification_result git-configuration "$key" configuration_matches 2 external_management
            else
                case "${GIT_PROFILE_STATES[$index]:-blocked}" in
                    match) verification_result git-configuration "$key" configuration_matches 0 ;;
                    create|bind) verification_result git-configuration "$key" configuration_matches 1 '' absent ;;
                    different) verification_result git-configuration "$key" configuration_matches 1 '' different ;;
                    *) verification_result git-configuration "$key" configuration_matches 2 external_management ;;
                esac
            fi
            continue
        fi
        if [[ "${GIT_CONFIGURATION_FORMS[$index]}" == preference ]]; then
            case "$result:${GIT_PREFERENCE_STATES[$index]:-blocked}" in
                0:match) verification_result git-configuration "$key" configuration_matches 0 ;;
                0:create) verification_result git-configuration "$key" configuration_matches 1 '' absent ;;
                0:different) verification_result git-configuration "$key" configuration_matches 1 '' different ;;
                0:unavailable) verification_result git-configuration "$key" configuration_matches 2 dependency_unavailable ;;
                *) verification_result git-configuration "$key" configuration_matches 2 external_management ;;
            esac
            continue
        fi
        if [[ "$key" == macseed.globalIgnore || "$key" == macseed.globalAttributes ]]; then
            if [[ $result -ne 0 ]] || ! git_ignore_plan "$index" check; then
                verification_result git-configuration "$key" configuration_matches 2
            else
                case "$GIT_IGNORE_STATE" in
                    match) verification_result git-configuration "$key" configuration_matches 0 ;;
                    create|bind) verification_result git-configuration "$key" configuration_matches 1 '' absent ;;
                    different) verification_result git-configuration "$key" configuration_matches 1 '' different ;;
                    *) verification_result git-configuration "$key" configuration_matches 2 external_management ;;
                esac
            fi
            continue
        fi
        case "$result" in
            1) verification_result git-configuration "$key" direct_global_value 2 external_management ;;
            0)
                if [[ "$key" == core.editor ]] && ! git_configuration_editor_available "${GIT_CONFIGURATION_VALUES[$index]}"; then
                    verification_result git-configuration "$key" direct_global_value 2 dependency_unavailable
                elif [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 1 ]] && git_configuration_matches "$index"; then
                    verification_result git-configuration "$key" direct_global_value 0
                else
                    if [[ ${GIT_GLOBAL_COUNTS[$index]} -eq 0 ]]; then
                        verification_result git-configuration "$key" direct_global_value 1 '' absent
                    else
                        verification_result git-configuration "$key" direct_global_value 1 '' different
                    fi
                fi ;;
            *) verification_result git-configuration "$key" direct_global_value 2 ;;
        esac
    done
}
