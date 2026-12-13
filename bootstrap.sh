#!/bin/bash

# Managed Git operations are noninteractive, including after preference recovery.
export GIT_PAGER=cat GIT_EDITOR=/usr/bin/false GIT_SEQUENCE_EDITOR=/usr/bin/false

# Consume Core-validated non-secret evidence and close its descriptor before
# sourcing modules or starting any children. The external secret FD is never here.
unset MACSEED_GIT_SCOPE_RECEIPTS
WORKSPACE_GIT_SCOPE_RECEIPTS=""
APPLICATION_SECURE_ROWS=()
if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true &&
      "${MACSEED_SECURE_EVIDENCE_FD:-}" =~ ^[0-9]+$ &&
      "${MACSEED_SECURE_EVIDENCE_FD}" -gt 2 ]]; then
    while IFS= read -r -u "$MACSEED_SECURE_EVIDENCE_FD" line; do
        APPLICATION_SECURE_ROWS+=("$line")
    done
    # Numeric descriptor only, validated above; compatible with macOS Bash 3.2.
    eval "exec ${MACSEED_SECURE_EVIDENCE_FD}<&-"
    unset MACSEED_SECURE_EVIDENCE_FD
fi

# ==========================================
# Core
# ==========================================

source modules/core/common/common.sh
source modules/core/performance_trace.sh
case "${1:-}" in
    --bootstrap|--dry-run|--application-readiness)
        performance_trace_start
        performance_trace_edge begin shell.startup
        ;;
esac
source modules/core/logger/logger.sh
source modules/core/homebrew/homebrew.sh
source modules/core/git/git.sh
source modules/core/ssh/ssh.sh
source modules/core/terminal/terminal.sh
source modules/core/launcher/launcher.sh
source modules/core/preflight/preflight.sh
source modules/core/config/config.sh
source modules/core/verification/verification.sh

# ==========================================
# Blueprint
# ==========================================

source modules/blueprint/blueprint.sh
source modules/blueprint/selector.sh

# ==========================================
# Applications
# ==========================================

source modules/apps/brew-packages.sh
source modules/apps/brew-casks.sh
source modules/apps/appstore.sh

# ==========================================
# VS Code
# ==========================================

source modules/vscode/extensions.sh
source modules/vscode/settings.sh

# ==========================================
# Shell
# ==========================================

source modules/shell/zsh.sh
source modules/ssh/config.sh

# ==========================================
# macOS Settings
# ==========================================

source modules/settings/macos/macos.sh

# ==========================================
# Discovery
# ==========================================

source modules/discovery/discovery.sh
source modules/discovery/homebrew.sh
source modules/discovery/git.sh
source modules/discovery/ssh.sh
source modules/discovery/vscode.sh
source modules/discovery/macos/macos.sh
source modules/discovery/appstore.sh
source modules/discovery/workspace.sh

# ==========================================
# Bootstrap
# ==========================================

source modules/bootstrap/workspace/workspace.sh
source modules/bundle/commands.sh
source modules/verification/verification.sh
source modules/verification/comparison.sh

# ==========================================
# Toolkit Configuration
# ==========================================

source config/toolkit.conf

# ==========================================
# Toolkit Mode
# ==========================================

MODE=""
EXECUTION_MODE_COUNT=0
VERBOSE=false
RESTORE_BUNDLE=""
if [[ "${1:-}" == --restore && $# -eq 2 ]]; then
    RESTORE_BUNDLE="$2"
    set -- "$1"
fi

for arg in "$@"; do

    case "$arg" in

        --check)

            MODE="--check"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --bootstrap)

            MODE="--bootstrap"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --application-compare)
            MODE="--application-compare"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --application-readiness)
            MODE="--application-readiness"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --discover)

            MODE="--discover"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --blueprint)

            MODE="--blueprint"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --workflow)

            MODE="--workflow"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --capture)
            MODE="--capture"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --restore)
            MODE="--restore"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --dry-run)

            MODE="--dry-run"
            ((EXECUTION_MODE_COUNT++))
            ;;

        --compare)

            MODE="--compare"
            ((EXECUTION_MODE_COUNT++))
            ;;

        -v|--verbose)

            VERBOSE=true
            ;;

        --version)

            echo "$TOOLKIT_NAME"
            echo "Version $TOOLKIT_VERSION"
            exit 0
            ;;

        --help)

            cat << EOF

==========================================
 Macseed — Capture. Rebuild. Continue.
==========================================

Usage:

  ./bootstrap.sh --check
      Check system configuration

  ./bootstrap.sh --bootstrap
      Bootstrap this Mac

  ./bootstrap.sh --discover
      Analyze current Mac and generate Bootstrap configuration

  ./bootstrap.sh --blueprint
      Select what Bootstrap should restore

  ./bootstrap.sh --dry-run
      Preview selected Bootstrap changes without target mutation

  ./bootstrap.sh --compare
      Compare selected environment with this Mac without target mutation

  ./bootstrap.sh --workflow
      Guide Discovery, Blueprint, Preview, and confirmed Bootstrap

  ./bootstrap.sh --capture
      Create a private Bootstrap Bundle from this Mac

  ./bootstrap.sh --restore /absolute/path/bundle.mbt
      Restore selected environment from a Bootstrap Bundle

Options:

  -v, --verbose
      Show detailed output

  ./bootstrap.sh --version
      Show Toolkit version

  ./bootstrap.sh --help
      Show this help

EOF

            exit 0
            ;;

        *)

            error "Unknown option: $arg"

            echo
            echo "Use:"
            echo "  ./bootstrap.sh --help"

            exit 1
            ;;

    esac

done

if [[ $EXECUTION_MODE_COUNT -ne 1 ]]; then
    error "Select exactly one execution mode"
    echo
    echo "Use:"
    echo "  ./bootstrap.sh --help"
    exit 1
fi

if [[ "$MODE" != --restore && -e config/.bundle-publication ]]; then
    error "Incomplete Bundle publication requires bs restore recovery before another Toolkit mode"
    exit 2
fi

MODE_NAME="Unknown"

case "$MODE" in

    --check)
        MODE_NAME="Check"
        ;;

    --bootstrap)
        MODE_NAME="Bootstrap"
        ;;

    --discover)
        MODE_NAME="Discovery"
        ;;

    --blueprint)
        MODE_NAME="Blueprint"
        ;;

    --dry-run)
        MODE_NAME="Preview"
        ;;
    --compare)
        MODE_NAME="Environment Comparison"
        ;;
    --capture)
        MODE_NAME="Capture"
        ;;
    --restore)
        MODE_NAME="Restore"
        ;;

esac

# ==========================================
# Bootstrap Input Validation
# ==========================================

bootstrap_item_scope_selected() {

    local section="$1"

    if blueprint_exists && [[ -z "$(blueprint_selected_items "$section")" ]]; then
        return 1
    fi

    return 0

}

bootstrap_validate_selected_inputs() {

    local config_file
    local source_result

    workspace_validate_bootstrap_inputs || return 2

    if blueprint_category_enabled git-configuration &&
       git_configuration_scope_selected; then
        load_git_configuration || return 2
    fi

    if bootstrap_item_scope_selected homebrew-packages; then
        config_file="$(blueprint_generated_file homebrew-packages)"
        read_brew_packages_configuration "$config_file" >/dev/null || return 2
    fi

    if bootstrap_item_scope_selected homebrew-casks; then
        config_file="$(blueprint_generated_file homebrew-casks)"
        read_brew_casks_configuration "$config_file" >/dev/null || return 2
    fi

    if bootstrap_item_scope_selected app-store; then
        config_file="$(blueprint_generated_file app-store)"
        read_appstore_configuration "$config_file" >/dev/null || return 2
    fi

    if bootstrap_item_scope_selected vscode-extensions; then
        config_file="$(blueprint_generated_file vscode-extensions)"
        read_vscode_extensions_configuration "$config_file" >/dev/null || return 2
    fi

    if blueprint_category_enabled vscode-settings; then
        validate_vscode_settings_source "${BLUEPRINT_GENERATED_DIR:-config/generated}/vscode/settings.json"
        source_result=$?
        [[ $source_result -ne 2 ]] || return 2
    fi

    if blueprint_category_enabled shell-zsh; then
        zsh_snapshot_validate
        source_result=$?
        [[ $source_result -ne 2 ]] || return 2
        if [[ $source_result -eq 1 ]] && blueprint_exists; then
            error "Selected Zsh snapshot is missing"
            return 2
        fi
    fi

    if blueprint_category_enabled ssh-configuration && ssh_configuration_scope_selected; then
        local ssh_payload ssh_result
        ssh_payload="$(mktemp)" || return 2
        ssh_snapshot_validate "$ssh_payload"
        ssh_result=$?
        rm -f "$ssh_payload"
        if [[ $ssh_result -eq 2 ]]; then
            error "Invalid selected SSH snapshot"
            return 2
        fi
        if [[ $ssh_result -eq 1 ]] && blueprint_exists; then
            error "Selected SSH snapshot is missing"
            return 2
        fi
    fi

    validate_macos_settings_inputs || return 2

    return 0

}

bootstrap_run_startup_validation() { performance_measure startup.validation bootstrap_run_startup_validation_timed; }

bootstrap_run_startup_validation_timed() {

    local blueprint_result=0
    local bootstrap_validation_result

    if blueprint_exists; then
        if [[ "$MODE" == "--dry-run" ]]; then
            run_inspection "Blueprint Validation" blueprint_validate
        else
            run_module "Blueprint Validation" blueprint_validate
        fi
        blueprint_result=$?
        [[ $blueprint_result -ne 2 ]] && BLUEPRINT_BOOTSTRAP_SUMMARY=true
    fi

    if [[ $blueprint_result -ne 2 ]]; then
        bootstrap_validate_selected_inputs
        bootstrap_validation_result=$?
        [[ $bootstrap_validation_result -ne 2 ]] || ((ERROR_COUNT++))
    else
        bootstrap_validation_result=2
    fi

    if [[ $blueprint_result -ne 2 && $bootstrap_validation_result -ne 2 ]]; then
        return 0
    fi

    return 2

}

# Internal, read-only gate for a future structured Restore caller. It must run
# against the same staged Blueprint and generated inputs used by Preview.
BOOTSTRAP_READINESS_VALIDATED=false
bootstrap_application_readiness() { performance_measure readiness.live bootstrap_application_readiness_timed "$@"; }

bootstrap_application_readiness_timed() (
    local focus="${1:-all}" needs_network=false needs_clt=false
    performance_measure readiness.lifecycle python3 -B modules/core/application-interface/external_state.py
    local external_state=$?
    if [[ "$external_state" -ne 1 ]]; then
        echo privileged_lifecycle_unknown
        return 2
    fi
    performance_measure readiness.lifecycle python3 -B modules/apps/adapters/homebrew_lifecycle.py --pending
    local lifecycle_state=$?
    if [[ "$lifecycle_state" -ne 1 ]]; then
        echo privileged_lifecycle_unknown
        return 2
    fi
    # VS Code uncertainty blocks fresh Execute even when extensions are unselected.
    performance_measure readiness.lifecycle python3 -B modules/vscode/cli_execution.py --pending
    lifecycle_state=$?
    if [[ "$lifecycle_state" -ne 1 ]]; then
        echo privileged_lifecycle_unknown
        return 2
    fi
    performance_measure readiness.lifecycle python3 -B modules/bootstrap/workspace/clone_execution.py --pending
    lifecycle_state=$?
    if [[ "$lifecycle_state" -ne 1 ]]; then
        echo privileged_lifecycle_unknown
        return 2
    fi
    application_scope_selected() {
        [[ "$focus" == all || "$focus" == "$1" ]] && bootstrap_item_scope_selected "$1"
    }
    if [[ "$focus" == all || "$focus" == secure-ssh-identities ]] &&
       [[ "${MACSEED_APPLICATION_SECURE_SELECTED:-false}" == true ||
          -n "${BUNDLE_RESTORE_SECURE_FILE:-}" ]]; then
        if [[ "${MACSEED_APPLICATION_SECURE_READY:-false}" != true ]]; then
            echo secure_bridge_required
            return 2
        fi
        if [[ "${MACSEED_DESKTOP_BUNDLE+x}" == x ]]; then
            if ! python3 -B modules/migration/age_runtime.py --check; then
                echo age_unavailable
                return 2
            fi
        elif ! command -v age >/dev/null 2>&1; then
            local age_directory old_ifs="$IFS"
            IFS=:
            for age_directory in $PATH; do
                if [[ -e "${age_directory:-.}/age" || -L "${age_directory:-.}/age" ]]; then
                    IFS="$old_ifs"
                    echo age_unavailable
                    return 2
                fi
            done
            IFS="$old_ifs"
            echo age_required
            return 2
        fi
        if [[ "${MACSEED_DESKTOP_BUNDLE+x}" != x ]] && ! age --version >/dev/null 2>&1; then
            echo age_unavailable
            return 2
        fi
    fi
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" != true ||
          "${BUNDLE_RESTORE_ACTIVE:-false}" != true ]]; then
        echo unsupported_interactive_operation
        return 2
    fi
    local result prefix
    # Restore's selected configuration is an operation-wide prerequisite in
    # bundle_restore_prerequisites. Use the same read-only inspector before
    # publication; a warning/conflict cannot be treated as environment readiness.
    if [[ "$focus" == all || "$focus" == ssh-configuration ]] &&
       blueprint_category_enabled ssh-configuration && ssh_configuration_scope_selected; then
        local ssh_payload
        ssh_payload="$(mktemp)" || { echo ssh_configuration_observation_failed; return 2; }
        ssh_configuration_inspect "$ssh_payload" >/dev/null 2>&1
        result=$?
        rm -f "$ssh_payload"
        case "$result" in
            0|3) ;; # Ready, or no source requirement; mirrors the Apply consumer.
            1) echo ssh_configuration_not_ready; return 2 ;;
            *) echo ssh_configuration_observation_failed; return 2 ;;
        esac
    fi
    if application_scope_selected git-repositories && [[ -z "${MACSEED_WORKSPACE_CONTEXT:-}" ]]; then
        if ! repository_application_readiness >/dev/null 2>&1; then
            echo "$REPOSITORY_APPLICATION_CONDITION"
            return 2
        fi
        local repositories repository path remote branch
        repositories="$(workspace_read_bootstrap_repositories "$(blueprint_generated_file git-repositories)" observation)" || return 2
        while IFS=$'\t' read -r repository path remote branch; do
            [[ -n "$repository" ]] || continue
            repository_exists "$path"
            [[ $? -ne 1 ]] || needs_network=true
        done <<< "$repositories"
    fi
    if [[ "${MACSEED_WORKSPACE_CLONE_REQUIRED:-false}" != false &&
          ( "$focus" == all || "$focus" == git-repositories ) ]]; then
        repository_git_readiness >/dev/null 2>&1 || { echo "$REPOSITORY_APPLICATION_CONDITION"; return 2; }
        [[ "$MACSEED_WORKSPACE_CLONE_REQUIRED" == loopback ]] || needs_network=true
    fi
    if [[ "$BOOTSTRAP_READINESS_VALIDATED" != true ]] && ! bootstrap_run_startup_validation >/dev/null 2>&1; then
        echo invalid_selected_input
        return 2
    fi
    # Assisted App Store Restore has no installation prerequisites. Selected
    # configuration was validated above; uncertain inventory stays item-local in
    # Preview/Verification and must not block unrelated executable work.
    if application_scope_selected homebrew-packages || application_scope_selected homebrew-casks; then
        if ! command -v brew >/dev/null 2>&1; then
            homebrew_activate_installed >/dev/null 2>&1 || {
                prefix="$(homebrew_expected_prefix)" || {
                    echo homebrew_unavailable
                    return 2
                }
                if [[ -e "$prefix/bin/brew" ]]; then
                    echo homebrew_unavailable
                else
                    echo homebrew_installation_requires_interaction
                fi
                return 2
            }
        fi
    fi
    if application_scope_selected homebrew-packages; then
        local package packages
        local OBSERVED_FORMULA_STATUS=pending OBSERVED_FORMULA_INVENTORY
        packages="$(read_brew_packages_configuration "$(blueprint_generated_file homebrew-packages)")" || {
            echo invalid_selected_input
            return 2
        }
        while IFS= read -r package || [[ -n "$package" ]]; do
            [[ -n "$package" && "$package" != \#* ]] || continue
            blueprint_item_selected homebrew-packages "$package" || continue
            homebrew_adapter_classify formula "$package" >/dev/null
            result=$?
            if [[ $result -ne 0 ]]; then
                echo "$HOMEBREW_ADAPTER_CONDITION"
                return 2
            fi
            if [[ "$HOMEBREW_ADAPTER_STATE" == installable ]]; then needs_network=true; needs_clt=true; fi
        done <<< "$packages"
    fi
    if application_scope_selected homebrew-casks; then
        command -v jq >/dev/null 2>&1 || { echo missing_required_dependency; return 2; }
        local cask casks index=0
        local OBSERVED_CASK_STATUS=pending OBSERVED_CASK_PREFIX OBSERVED_CASK_INVENTORY
        casks="$(read_brew_casks_configuration "$(blueprint_generated_file homebrew-casks)")" || {
            echo invalid_selected_input
            return 2
        }
        local OBSERVED_CASK_METADATA_STATUS=pending OBSERVED_CASK_METADATA OBSERVED_CASK_CANDIDATES="$casks"
        while IFS= read -r cask || [[ -n "$cask" ]]; do
            [[ -n "$cask" && "$cask" != \#* ]] || continue
            blueprint_item_selected homebrew-casks "$cask" || continue
            ((index++))
            if blueprint_exists; then
                index="$(blueprint_selected_items homebrew-casks | awk -v item="$cask" '$0 == item { print NR; exit }')"
                [[ "$index" =~ ^[1-9][0-9]*$ ]] || { echo invalid_selected_input; return 2; }
            fi
            homebrew_adapter_classify cask "$cask" >/dev/null 2>&1
            result=$?
            [[ "$HOMEBREW_ADAPTER_STATE" != satisfied ]] || continue
            CASK_APPLICATION_CONDITION="$HOMEBREW_ADAPTER_CONDITION"
            if [[ $result -ne 0 ]]; then
                if [[ "${MACSEED_APPLICATION_READINESS_REPORT:-false}" != true ]] &&
                   [[ "$HOMEBREW_ADAPTER_STATE" == incompatible ||
                      "$CASK_APPLICATION_CONDITION" == homebrew_unavailable ]]; then
                    echo "$CASK_APPLICATION_CONDITION"
                    return 2
                fi
                if [[ "${MACSEED_APPLICATION_ALLOW_ITEM_SKIPS:-false}" == true &&
                      "$HOMEBREW_ADAPTER_STATE" == unsupported &&
                      ( "$CASK_APPLICATION_CONDITION" == cask_execution_requirements_unsupported ||
                        "$CASK_APPLICATION_CONDITION" == cask_target_conflict ||
                        "$CASK_APPLICATION_CONDITION" == cask_rosetta_required ) ]]; then
                    if [[ "${MACSEED_APPLICATION_READINESS_REPORT:-false}" == true ]]; then
                        printf '%s\t%s\n' "$CASK_APPLICATION_CONDITION" "$index"
                    fi
                    continue # No installer or dependency work for this item.
                fi
                printf '%s\t%s\n' "$CASK_APPLICATION_CONDITION" "$index"
                # Read-only reporting collects every selected item's requirement;
                # the execution gate still stops at the first unsafe item.
                if [[ "${MACSEED_APPLICATION_READINESS_REPORT:-false}" == true ]]; then
                    continue
                fi
                return 2
            fi
            needs_network=true
            needs_clt=true
        done <<< "$casks"
    fi
    if application_scope_selected vscode-extensions; then
        if ! vscode_cli_resolve; then
            echo "$VSCODE_CLI_CONDITION"
            return 2
        fi
        local extension extensions
        local OBSERVED_VSCODE_STATUS=pending OBSERVED_VSCODE_INVENTORY
        extensions="$(read_vscode_extensions_configuration "$(blueprint_generated_file vscode-extensions)")" || {
            echo invalid_selected_input
            return 2
        }
        while IFS= read -r extension || [[ -n "$extension" ]]; do
            [[ -n "$extension" && "$extension" != \#* ]] || continue
            blueprint_item_selected vscode-extensions "$extension" || continue
            is_vscode_extension_installed "$extension"
            result=$?
            [[ $result -ne 1 ]] || needs_network=true
            if [[ $result -ne 0 && $result -ne 1 ]]; then
                echo vscode_cli_unavailable
                return 2
            fi
        done <<< "$extensions"
    fi
    if [[ "$focus" == all || "$focus" == git-configuration ]] &&
       blueprint_category_enabled git-configuration && git_configuration_scope_selected &&
       ! command -v git >/dev/null 2>&1; then
        echo missing_required_dependency
        return 2
    fi
    if [[ "$needs_clt" == true ]] && ! performance_measure readiness.clt check_xcode >/dev/null 2>&1; then
        echo command_line_tools_required
        return 2
    fi
    if [[ "$needs_network" == true ]] && ! performance_measure readiness.network check_internet >/dev/null 2>&1; then
        echo internet_required
        return 2
    fi
    echo ready
    return 0
)

# Each selected domain runs the same production gate in isolation. A failed
# dependency stops that domain's dependent checks; subsequent domains continue.
bootstrap_application_readiness_report() { performance_measure readiness.report bootstrap_application_readiness_report_timed; }

bootstrap_application_readiness_report_timed() {
    local domain condition line
    local BOOTSTRAP_READINESS_VALIDATED=false validation_attempted=false
    for domain in homebrew-packages homebrew-casks app-store vscode-extensions git-repositories git-configuration ssh-configuration; do
        if [[ "$domain" == git-configuration || "$domain" == ssh-configuration ]]; then
            blueprint_category_enabled "$domain" || continue
            if [[ "$domain" == git-configuration ]]; then
                git_configuration_scope_selected || continue
            else
                ssh_configuration_scope_selected || continue
            fi
        else
            if [[ "$domain" != git-repositories || "${MACSEED_WORKSPACE_CLONE_REQUIRED:-false}" == false ]]; then
                bootstrap_item_scope_selected "$domain" || continue
            fi
        fi
        # Validate private read-only inputs once, only when a domain needs this
        # report. Live-state checks still run at every readiness boundary.
        if [[ "$validation_attempted" != true ]]; then
            validation_attempted=true
            if bootstrap_run_startup_validation >/dev/null 2>&1; then BOOTSTRAP_READINESS_VALIDATED=true; fi
        fi
        condition="$(bootstrap_application_readiness "$domain")"
        while IFS= read -r line; do
            if [[ "$line" == ready ]]; then
                if [[ "$domain" == homebrew-* ]] && ! command -v brew >/dev/null 2>&1; then
                    line=homebrew_path_activation
                elif [[ "$domain" == vscode-extensions ]] && ! command -v code >/dev/null 2>&1; then
                    line=vscode_bundled_cli
                fi
            fi
            printf '%s\t%s\n' "$domain" "$line"
        done <<< "$condition"
    done
    if [[ "${MACSEED_APPLICATION_SECURE_SELECTED:-false}" == true ]]; then
        condition="$(bootstrap_application_readiness secure-ssh-identities)"
        printf 'secure-ssh-identities\t%s\n' "$condition"
    fi
    return 0
}

# A dedicated descriptor, supplied by the owned application subprocess, carries
# the conservative transition. Normal CLI runs have no descriptor and no output.
bootstrap_application_mutation_boundary() {
    [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]] || return 0
    [[ "${MACSEED_EXECUTION_SIGNAL_FD:-}" =~ ^[0-9]+$ ]] || return 2
    printf 'mutation_may_have_started\n' >&"$MACSEED_EXECUTION_SIGNAL_FD"
}

run_preview() {

    # Continue later read-only inspections; run_inspection retains every status.

    run_inspection "Homebrew Packages Preview" preview_brew_packages
    run_inspection "Homebrew Casks Preview" preview_brew_casks
    run_inspection "App Store Preview" preview_appstore_apps
    run_inspection "VS Code Extensions Preview" preview_vscode_extensions

    if blueprint_category_enabled git-configuration &&
       git_configuration_scope_selected; then
        run_inspection "Git Configuration Preview" preview_git_configuration
    fi

    if blueprint_category_enabled vscode-settings; then
        run_inspection "VS Code Settings Preview" preview_vscode_settings
    fi

    if blueprint_category_enabled shell-zsh; then
        run_inspection "Zsh Configuration Preview" preview_zsh
    fi

    if blueprint_category_enabled ssh-configuration && ssh_configuration_scope_selected; then
        run_inspection "SSH Configuration Preview" preview_ssh_configuration
    fi

    run_inspection "Workspace Folders Preview" preview_workspace_folders
    run_inspection "Workspace Repositories Preview" preview_workspace_repositories
    run_inspection "macOS Settings Preview" preview_macos_settings
    return 0

}

# A restored Bundle carries only selected generated inputs. Without a Blueprint,
# retain the all-inclusive Discovery inventory requirement.
workflow_generated_ready() (
    if blueprint_exists; then
        blueprint_validate
        [[ $? -ne 2 ]] || return 2
        if blueprint_category_enabled vscode-settings; then
            validate_vscode_settings_source "${BLUEPRINT_GENERATED_DIR:-config/generated}/vscode/settings.json" || return 2
        fi
    else
        blueprint_exists() { return 1; }
    fi
    blueprint_selector_generated_ready || return 2
    bootstrap_validate_selected_inputs
)

workflow_confirm() {
    local input
    [[ "${MACSEED_APPLICATION_EXECUTION:-false}" != true ]] || return 2
    while true; do
        printf '%s ' "$1"
        IFS= read -r input || return 1
        case "$input" in
            "") [[ "$2" == yes ]]; return $? ;;
            [yY]|[yY][eE][sS]) return 0 ;;
            [nN]|[nN][oO]) return 1 ;;
            *) info "Choose Y or N." ;;
        esac
    done
}

run_workflow() (
    local refresh=false result workflow_result=0
    local WORKFLOW_ACTIVE=true

    if workflow_generated_ready; then
        workflow_confirm "Refresh generated configuration from this Mac? [y/N]" no && refresh=true
    else
        info "No usable generated configuration found (missing, unreadable, or invalid input)."
        info "Discovery is required before continuing."
        workflow_confirm "Run Discovery now? [Y/n]" yes || {
            info "Workflow cancelled."
            return 0
        }
        refresh=true
    fi

    if [[ "$refresh" == true ]]; then
        run_mode --discover Discovery
        result=$?
        [[ $result -le 1 ]] || return "$result"
        workflow_result=$result
        workflow_generated_ready || return 2
    fi

    run_mode --blueprint Blueprint
    result=$?
    if [[ $result -eq 3 ]]; then
        info "Workflow cancelled."
        return "$workflow_result"
    fi
    [[ $result -eq 0 ]] || return "$result"

    local private evidence
    private="$(bundle_stage)" || return 2
    trap 'rm -rf "$private"' EXIT
    MACSEED_VSCODE_PREVIEW_EVIDENCE="$private/settings.evidence" run_mode --dry-run Preview
    result=$?
    # Internal Preview signals: no plans, with success (3) or warnings (4).
    if [[ $result -eq 3 || $result -eq 4 ]]; then
        [[ $result -ne 4 ]] || workflow_result=1
        run_mode --verification-internal Verification not_run
        info "Workflow finished."
        return "$workflow_result"
    fi
    [[ $result -le 1 ]] || return "$result"
    [[ $result -eq 0 ]] || workflow_result=1

    if workflow_confirm "Apply these changes with Bootstrap? [y/N]" no; then
        evidence="$(bundle_settings_evidence "$private/settings.evidence" "$BLUEPRINT_GENERATED_DIR")" || {
            error "VS Code Settings changed or became unavailable. Preview again."
            return 2
        }
        MACSEED_VSCODE_EXPECTED_EVIDENCE="$evidence" run_mode --bootstrap Bootstrap
        result=$?
        [[ $result -le 1 ]] || return "$result"
        [[ $result -eq 0 ]] || workflow_result=1
    else
        run_mode --verification-internal Verification skipped
        info "Workflow finished without applying changes."
    fi
    return "$workflow_result"
)

comparison_operation() {
    comparison_run || return 2
    [[ "$GV_STATUS" == complete ]] || return 2
    return 0
}

# Subshells keep each production stage's logger, traps and counters independent.
run_mode() (
MODE="$1"
MODE_NAME="$2"
PREVIEW_HAS_CHANGES=false

if [[ "$MODE" == --dry-run && "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]] &&
   { bootstrap_item_scope_selected homebrew-packages || bootstrap_item_scope_selected homebrew-casks; } &&
   ! command -v brew >/dev/null 2>&1; then
    # Use the same process-local activation as readiness, so Preview observes
    # the installation Core can safely make available; never install here.
    homebrew_activate_installed >/dev/null 2>&1 || :
fi

if [[ "$MODE" == --bootstrap && "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
    if bootstrap_item_scope_selected homebrew-casks; then
        # Formula installation in a mixed plan must not refresh cask definitions.
        export HOMEBREW_NO_AUTO_UPDATE=1
    fi
    if [[ "${MACSEED_APPLICATION_SECURE_VERIFY_ONLY:-false}" != true ]]; then
        bootstrap_application_readiness || exit 2
    fi
    if { bootstrap_item_scope_selected homebrew-packages || bootstrap_item_scope_selected homebrew-casks; } &&
       ! command -v brew >/dev/null 2>&1; then
        homebrew_activate_installed || exit 2
    fi
fi

verification_reset bootstrap
if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true && ${#APPLICATION_SECURE_ROWS[@]} -ge 2 ]]; then
    GV_SECURE_ROWS=("${APPLICATION_SECURE_ROWS[@]}")
    GV_SECURE_ATTEMPT="$MACSEED_SECURE_ATTEMPT"
    GV_SECURE_EXIT="$MACSEED_SECURE_EXIT"
    GV_SECURE_STATE=received
fi
if [[ "${BUNDLE_RESTORE_ACTIVE:-false}" == true ]]; then
    GV_ORIGIN=restore
elif [[ "${WORKFLOW_ACTIVE:-false}" == true ]]; then
    GV_ORIGIN=workflow
fi

# ==========================================
# Initialize Logger
# ==========================================

init_logger

if [[ "$MODE" == --verification-internal ||
      ( "${MACSEED_APPLICATION_EXECUTION:-false}" == true &&
        "${MACSEED_APPLICATION_SECURE_VERIFY_ONLY:-false}" == true ) ]]; then
    verification_operation orchestration bootstrap execute "${3:-not_run}"
    verification_run
    close_logger
    exit 0
fi

info "Mode: $MODE_NAME"

if [[ "$VERBOSE" == true ]]; then
    info "Output: Verbose"
fi

echo
echo "=========================================="
echo " $TOOLKIT_NAME"
echo "=========================================="
echo
echo "Version : $TOOLKIT_VERSION"
echo "Mode    : $MODE_NAME"
echo

if [[ "$MODE" == "--blueprint" ]]; then
    blueprint_selector_run
    blueprint_result=$?
    close_logger
    if [[ "${WORKFLOW_ACTIVE:-false}" == true && $blueprint_result -le 1 &&
          "${BLUEPRINT_SELECTOR_SAVED:-false}" != true ]]; then
        exit 3 # Internal cancellation signal; standalone selector is unchanged.
    fi
    exit "$blueprint_result"
fi

if [[ "$MODE" == "--compare" ]]; then
    run_inspection "Environment Comparison" comparison_operation no-heading
    show_summary
    toolkit_exit_code
    result=$?
    close_logger
    exit "$result"
fi

if [[ "$MODE" == "--bootstrap" || "$MODE" == "--dry-run" ]]; then
    if ! bootstrap_run_startup_validation; then
        show_summary
        close_logger
        exit 2
    fi
fi


bootstrap_final_verification() {
    if [[ -n "${MACSEED_HOMEBREW_STOP:-}" ]]; then
        python3 -B modules/core/application-interface/homebrew_stop.py || { [[ ${ERROR_COUNT:-0} -eq 0 ]] || exit 2; exit 132; }
    fi
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true && -d "${MACSEED_ITEM_STATE_DIR:-}" &&
          ! -f "$MACSEED_ITEM_STATE_DIR/external-tool-active.json" ]]; then
        # Traversal completed; individual outcomes and final Verification still own success.
        : > "$MACSEED_ITEM_STATE_DIR/execution-complete"
    fi
    toolkit_exit_code
    bootstrap_operation_result=$?
    if [[ $bootstrap_operation_result -eq 2 ]]; then
        verification_operation orchestration bootstrap execute failure
    else
        verification_operation orchestration bootstrap execute success
    fi
    application_stop_checkpoint
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true && -d "${MACSEED_ITEM_STATE_DIR:-}" ]]; then
        : > "$MACSEED_ITEM_STATE_DIR/verification-active"
    fi
    verification_run
    application_stop_checkpoint
}

if [[ "$MODE" == --bootstrap && "${MACSEED_APPLICATION_EXECUTION:-false}" == true &&
      "${MACSEED_APPLICATION_SECURE_ONLY:-false}" == true ]]; then
    [[ "${GV_SECURE_STATE:-}" == received ]] || { close_logger; exit 2; }
    bootstrap_final_verification
    show_summary
    toolkit_exit_code
    result=$?
    close_logger
    exit "$result"
fi

# ==========================================
# Preflight Checks
# ==========================================

if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
    # Work-specific dependencies are checked by application readiness.
    check_macos
elif [[ "$MODE" == "--dry-run" ]]; then
    run_read_only_preflight_checks
else
    run_preflight_checks
fi

if [[ $? -ne 0 ]]; then

    ((ERROR_COUNT++))

    show_summary
    close_logger
    exit 2

fi

# ==========================================
# System Check
# ==========================================

if [[ "$MODE" == "--dry-run" ]]; then
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" != true ]] ||
       bootstrap_item_scope_selected homebrew-packages || bootstrap_item_scope_selected homebrew-casks; then
        run_inspection "Homebrew" check_homebrew_read_only
    fi
elif [[ "$MODE" == "--discover" ]]; then
    run_module "Homebrew" check_homebrew_read_only
elif [[ "$MODE" == "--bootstrap" && "${BUNDLE_RESTORE_ACTIVE:-false}" == true &&
        -z "$(blueprint_selected_items homebrew-packages)" &&
        -z "$(blueprint_selected_items homebrew-casks)" ]]; then
    run_module "Homebrew" check_homebrew_read_only
else
    run_module "Homebrew" check_homebrew
fi
if [[ "$MODE" == "--dry-run" ]]; then
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" != true ]]; then
        run_inspection "Git" check_git
        run_inspection "SSH" check_ssh
        run_inspection "Terminal" check_terminal
    fi
else
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" != true ]]; then
        run_module "Git" check_git
        run_module "SSH" check_ssh
        run_module "Terminal" check_terminal
    fi
fi


# ==========================================
# Execution
# ==========================================

case "$MODE" in

    --check)

        ;;

    --bootstrap)

        bootstrap_application_mutation_boundary || {
            error "Application execution signal unavailable; Bootstrap stopped before mutation"
            ((ERROR_COUNT++))
            show_summary
            close_logger
            exit 2
        }

        if [[ "${BUNDLE_RESTORE_ACTIVE:-false}" == true ]]; then
            run_module "Restore SSH Prerequisites" bundle_restore_prerequisites
            prerequisite_result=$?
            if [[ $prerequisite_result -ne 0 ]]; then
                verification_operation orchestration bootstrap execute skipped prerequisite_failed
                application_stop_checkpoint "$prerequisite_result"
                verification_run
                application_stop_checkpoint "$prerequisite_result"
                show_summary
                toolkit_exit_code
                prerequisite_result=$?
                close_logger
                exit "$prerequisite_result"
            fi
        fi

        performance_trace_edge end shell.startup
        run_module "bs Launcher" configure_bs_launcher

        run_module "Workspace" bootstrap_workspace

        echo

        if blueprint_category_enabled git-configuration &&
           git_configuration_scope_selected; then
            run_module "Git Configuration" configure_git
        fi

        run_module "Homebrew Packages" install_brew_packages

        run_module "Homebrew Casks" install_brew_casks

        run_module "App Store" install_appstore_apps

        run_module "VS Code Extensions" install_vscode_extensions

        if blueprint_category_enabled vscode-settings; then
            run_module "VS Code Settings" apply_vscode_settings
        fi

        if blueprint_category_enabled shell-zsh; then
            run_module "Zsh Configuration" bootstrap_zsh
        fi

        if blueprint_category_enabled ssh-configuration && ssh_configuration_scope_selected; then
            run_module "SSH Configuration" bootstrap_ssh_configuration
        fi

        if blueprint_category_enabled macos-finder ||
           blueprint_category_enabled macos-dock ||
           blueprint_category_enabled macos-windows ||
           blueprint_category_enabled macos-keyboard ||
           blueprint_category_enabled macos-trackpad ||
           blueprint_category_enabled macos-screenshots; then
            apply_macos_settings
        fi

        ;;

    --discover)

        if [[ "${MACSEED_APPLICATION_CAPTURE:-false}" == true && "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
            source modules/core/application-interface/capture-discovery.sh
            capture_discovery || { close_logger; exit 2; }
        else
            run_discovery
        fi

        ;;

    --dry-run)

        run_preview

        ;;

esac

if [[ "$MODE" == --bootstrap ]]; then
    bootstrap_final_verification
fi

show_summary

toolkit_exit_code
result=$?
if [[ "$MODE" == --bootstrap && $result -le 1 ]]; then
    info "For SSH identity migration, after age is available, import separately: ./scripts/ssh-identity-migrate.sh import --input /absolute/path/package.age"
fi
if [[ "$MODE" == --dry-run && "${WORKFLOW_ACTIVE:-false}" == true &&
      $result -le 1 && "$PREVIEW_HAS_CHANGES" == false ]]; then
    success "No changes to apply"
    close_logger
    exit $((result + 3)) # Internal no-plan signal; public Preview stays 0/1/2.
fi

close_logger
exit "$result"

)

# Hold both directory descriptions across nested Restore/Workflow phases.
# The helper locks and checks the actual descriptors, including inherited ones.
case "$MODE" in
    --restore|--bootstrap|--workflow|--discover|--blueprint|--check|--dry-run|--compare)
        if [[ -z "${MACSEED_CONFIG_FD:-}" && -z "${MACSEED_TARGET_FD:-}" ]]; then
            exec 15<config 16<"$HOME" || exit 2
            MACSEED_CONFIG_FD=15
            MACSEED_TARGET_FD=16
        fi
        python3 -B "$BUNDLE_HELPER" admit "$MODE" "${MACSEED_CONFIG_FD:-}" "${MACSEED_TARGET_FD:-}" || exit 2
        export -n MACSEED_CONFIG_FD MACSEED_TARGET_FD
        ;;
esac

if [[ "$MODE" == "--application-compare" ]]; then
    # Internal read-only adapter: no logger, preflight, CLI workflow or Apply.
    [[ "${MACSEED_APPLICATION_COMPARE:-false}" == true ]] || exit 2
    comparison_run >/dev/null
    [[ "$GV_STATUS" == complete ]]
elif [[ "$MODE" == "--application-readiness" ]]; then
    if [[ "${MACSEED_APPLICATION_READINESS_REPORT:-false}" == true ]]; then
        bootstrap_application_readiness_report
        exit $?
    fi
    bootstrap_application_readiness
elif [[ "$MODE" == "--capture" ]]; then
    bundle_capture
elif [[ "$MODE" == "--restore" ]]; then
    bundle_restore "$RESTORE_BUNDLE"
elif [[ "$MODE" == "--workflow" ]]; then
    run_workflow
else
    run_mode "$MODE" "$MODE_NAME"
fi
exit $?
