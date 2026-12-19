import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Darwin

// The export schema is intentionally independent of the persistent sanitizer.
// No dictionaries, aliases, Core payloads or arbitrary text are serialized.
enum DiagnosticReportPrivacy {
    static let events: Set<String> = ["started", "phase_started", "phase_completed", "capture_category", "secure_packaging",
        "secure_publication_started", "secure_challenge_waiting", "secure_retry_required", "ssh_identity_dependencies",
        "execution_event", "operation_record", "verification_record", "coverage_record",
        "diagnostic_record", "result", "completed", "failed", "cancelled", "secret_required", "secret_accepted"]
    static let vocabularies: [String: Set<String>] = [
        "challenge_kind": ["bundle_unlock", "bundle_encrypt", "ssh_key_unlock", "import_confirmation"],
        "stage": ["metadata_source", "download", "checksum", "archive_inspection", "payload_validation", "evidence_storage"],
        "failure_class": ["invalid_input", "unsupported", "observation_unavailable", "prerequisite", "target_conflict", "freshness",
            "execution", "publication", "restart", "postcondition", "cleanup", "uncertain"],
        "effect_scope": ["bundle", "configuration", "secure_import", "backup", "target", "directory", "restart", "external"],
        "effect_status": ["committed", "not_committed", "unknown", "attempted", "verified", "failed", "unchanged"],
        "freshness_check": ["prepared_plan_id", "input_recheck", "secure_selection", "secure_target", "secure_source",
            "ssh_dependencies", "ssh_approval", "shell_observation", "configuration", "recovery", "bundle", "capture"],
        "delta_class": ["changed", "operation_induced", "unclassified", "observation_failed"],
        "evidence_status": ["available", "unavailable", "invalid", "truncated", "partial"],
        "observation_status": ["unavailable", "invalid", "truncated", "partial"],
        "secure_restore_status": ["not_selected", "selected_pending", "running", "completed", "cancelled", "failed"],
        "decision": ["all_match", "import_required", "conflict"],
        "dependency_status": ["local_satisfied", "selected_expected", "missing", "unresolved", "unsafe_target", "no_file_dependency"],
        "dependency_reason": ["explicit_none", "no_explicit_reference", "nonportable_reference", "observation_limit",
            "checked_absent", "observation_changed", "unsupported_identity", "unsafe_pair", "unsafe_path", "observation_unavailable",
            "ambiguous_destination", "selected_target_conflict", "selected_target_unqualified", "authenticated_destination",
            "verified_import_pair", "authenticated_pair_requires_unlock", "locked_or_invalid_identity", "pair_mismatch",
            "local_pair_qualified", "approved_local_key_unqualified", "approved_identity_destination_changed", "approved_identity_unavailable"],
        "resource_state": ["clear", "unknown", "active", "foreign", "incomplete", "completed"],
        "category": ["homebrew-casks"],
        "compatibility": ["compatible", "item_unsupported", "tool_unavailable", "capability_unavailable", "metadata_incompatible", "observation_failure"],
        "external_lifecycle_cause": ["item_stalled_timeout", "progress_observation_failed", "cancelled", "item_install_failed",
            "vscode_inventory_deadline", "vscode_install_deadline", "vscode_process_observation_failed", "vscode_quiescence_unconfirmed",
            "vscode_lifecycle_state_failed", "vscode_process_interrupted", "git_clone_deadline", "git_clone_no_progress",
            "git_clone_observation_failed", "git_clone_quiescence_unconfirmed", "git_clone_state_failed", "workspace_preservation_unconfirmed",
            "workspace_verification_failed", "external_observation_unquiescent", "external_execution_deadline"],
        "capture_check": ["prepared_capture_id", "source_recheck"],
        "discrepancy": ["selection", "application_precedence", "script_consent", "shell_dependencies",
            "shell_observation", "identity_observation", "selected_source", "unselected_source",
            "inventory", "workspace_metadata", "other_source", "observation_failed", "unclassified"],
        "predecessor_disposition": ["creation_evidence_retained", "operation_receipt_retained"],
        "recovery_reason": ["no_lifecycle", "inherited_lifecycle", "confirmed_lifecycle", "operation_active", "operation_collected", "operation_record_missing", "operation_owner_changed",
            "operation_resource_changed", "operation_collection_missing", "operation_evidence_unreadable", "operation_evidence_incomplete",
            "vscode_collection_unconfirmed", "git_collection_unconfirmed", "historical_evidence_insufficient", "invalid_resource_record",
            "launch_evidence_inconsistent", "launch_not_started", "launch_receipt_missing", "lifecycle_changed", "lifecycle_lock_changed",
            "lifecycle_lock_held", "lifecycle_owner_changed", "lifecycle_unreadable", "native_failed_resources_released",
            "owned_resources_released", "partial_cask_registration", "process_quiescence_unconfirmed", "registration_changed_after_collection",
            "registration_changed_before_launch", "resource_directory_changed", "resource_directory_missing", "resource_observation_failed",
            "resource_parent_changed", "resource_record_missing", "terminal_receipt_mismatch", "unattributed_disk_change",
            "unsafe_resource_owner", "workspace_content_retained", "workspace_image_attached"],
        "phase": ["startup", "secure_packaging", "discovery", "preparation", "validation", "publication", "bundle_creation", "bundle_validation", "bootstrap", "verification", "comparison", "secure_export", "secure_import", "secure_compare", "preview", "execute", "readiness", "capture", "scope", "observation", "apply", "post_apply", "orchestration"],
        "domain": ["Rebuild", "macOS Settings", "Workspace", "orchestration", "verification", "workspace", "workspace-folders", "git-repositories", "vscode-workspaces", "git-configuration", "homebrew-packages", "homebrew-casks", "app-store", "vscode-extensions", "vscode-settings", "shell-zsh", "ssh-configuration", "ssh-identities", "secure-ssh-identities", "ssh-prerequisites", "secure-migration", "launcher", "macos-finder", "macos-dock", "macos-windows", "macos-keyboard", "macos-trackpad", "macos-screenshots"],
        "action": ["execute", "inspect", "install", "reinstall", "configure", "restore", "clone", "create_workspace", "add_worktree", "switch_branch", "checkout", "verify", "compare", "skip", "noop", "import", "validate_and_import", "export", "create", "none", "set_setting", "create_directory", "replace_with_backup", "set_preference", "restart_process"],
        "state": ["installable", "repairable", "unsupported", "observation_error", "incompatible", "applying", "verifying", "satisfied", "started", "completed", "failed", "blocked", "conflict", "interrupted", "skipped", "running", "warning", "changed", "already_satisfied", "graceful_stop_accepted", "graceful_stop_unavailable"],
        "status": ["not_applicable", "success", "authenticated", "checked", "incomplete", "available", "complete", "partial", "not_run", "unavailable", "invalid", "truncated", "present", "absent", "unsupported", "observation_error", "satisfied", "safely_satisfiable", "external_action_required", "not_selected", "completed", "failed", "cancelled"],
        "outcome": ["success", "failure", "warning", "skipped", "noop", "not_run", "cancelled"],
        "execution_status": ["not_started", "started", "completed", "failed", "cancelled", "failed_before_mutation", "failed_after_mutation_may_have_started"],
        "bootstrap_status": ["not_started", "not_run", "success", "warning", "failure"],
        "verdict": ["selected_requirements_verified", "incomplete", "requirements_not_verified", "selected_requirements_not_verified", "differences_detected", "no_differences_detected", "no_comparable_requirements", "no_managed_requirements"],
        "conformity": ["verified", "mismatch", "unverified", "unsupported", "unresolved", "not_applicable"],
        "support": ["supported", "unsupported", "unresolved", "not_applicable"],
        "disposition": ["information", "conflict", "warning", "unknown", "pending_unlock", "satisfied", "planned", "blocked", "unresolved", "selected", "excluded", "supported", "unsupported", "resolved", "no_requirement"],
        "source_status": ["present", "absent", "unavailable", "observation_error", "unsupported", "valid", "invalid", "observed_present", "observed_absent", "partial", "unobserved", "unknown"],
        "severity": ["info", "warning", "error"],
        "comparison_kind": ["matching", "missing", "differing", "unverified", "unsupported", "unresolved", "extra", "unknown_difference"],
        "predicate": ["identity_references_qualified", "variable_declaration", "path_operation", "setting_declaration",
            "starship_configuration", "initializer_declaration", "payload_depth_limit", "payload_entry_limit", "payload_size_limit",
            "package_info_invalid", "receipt_identity_mismatch", "receipt_requirements_mismatch", "install_location_unsupported",
            "payload_structure_unsupported", "portable_requirements_invalid", "app_bundle_missing", "bundle_info_invalid",
            "bundle_info_missing", "bundle_identity_mismatch", "executable_missing", "executable_path_unsupported",
            "exists", "installed", "configured", "matching", "repository", "branch", "remote", "identity", "settings", "folder_exists", "package_installed", "configuration_matches", "identity_pair_matches_package", "identity_set_matches_package", "directory", "file_content", "alias_definition", "alias_recovery", "function_definition", "script_file", "stored_preference", "direct_global_value", "supported_config_match", "worktree", "origin", "revision", "topology", "folder_relationships"],
        "scope": ["operation", "item", "execution_launch"],
        "tool": ["homebrew", "other", "git", "vscode", "defaults", "ssh", "shell", "system"],
        "probe": ["version", "prefix", "inventory", "metadata", "capability", "read", "configuration", "repository", "extensions", "preference", "dependency", "declaration"],
        "primitive": ["payload", "metadata", "historical_metadata", "lifecycle", "requirements", "rosetta", "replacement", "launchctl", "login_item", "pkgutil"],
        "condition": ["provider_conflict", "ownership_unproven", "unsupported_capability", "observation_failed", "malformed_observation", "observation_limit", "ownership_ambiguous", "foreign_target", "conflicting_plist", "live_ownership_unproven", "identity_ambiguous", "authorization_required", "authorization_denied", "application_unavailable", "installation_required", "preparation_required"],
        "script_status": ["qualified", "unsupported", "unverified"],
        "section": ["scripts", "extra_domains", "secure_identities", "operation_recovery", "cask_resource_reconciliation", "plan_validation", "diagnostic", "external_tools",
            "ssh_identity_dependencies", "observation_diagnostics", "summary", "verification", "verification_details", "comparison", "records", "readiness", "operation_records", "verification_records", "coverage_records", "diagnostics", "module_outcomes", "operation_failures", "conditions", "inventory", "comparison_records", "plan"],
    ]
    static let reasons: Set<String> = Set(["git_clone_authentication_failed", "git_clone_host_key_failed", "git_clone_branch_unavailable", "git_clone_remote_unavailable", "git_clone_ssh_configuration_unavailable", "git_clone_failed", "git_clone_admission_failed", "git_clone_observation_failed", "git_clone_worker_interrupted", "git_clone_deadline", "git_clone_no_progress", "git_clone_quiescence_unconfirmed", "git_clone_state_failed", "external_observation_process", "external_observation_launch", "external_observation_failed", "external_observation_deadline", "external_observation_limit", "external_observation_worker", "external_observation_unquiescent", "external_observation_native", "cancelled", "secure_cancelled", "internal_error", "invalid_request", "unsupported_operation", "unsupported_protocol",
        "target_changed", "inventory_invalid", "tool_unavailable", "workspace_topology_unsupported", "no_selectable_content",
        "workspace_descriptor_unsupported", "workspace_head_conflict", "script_format_unsupported", "script_sensitive_indicator",
        "script_sensitive_or_nonportable", "script_dynamic_or_dependency", "script_dependency_unqualified", "script_limit",
        "script_empty", "script_file_limit", "script_total_limit", "script_count_limit", "script_permissions_unsupported",
        "script_metadata_unsupported", "script_quarantine_invalid", "script_path_unsupported", "script_changed",
        "capture_functions_unavailable", "script_observation_failed", "shell_plaintext_consent_required", "inspection_unavailable",
        "secure_inventory_failed", "secure_unlock_required", "no_eligible_identities", "reference_inventory_completeness_unknown",
        "category_excluded", "invalid_reference_inventory", "target_inventory_unavailable", "invalid_target_inventory",
        "invalid_input", "restart_failed", "postcondition_failed", "execution_failed", "observation_unavailable",
        "shell_completion_transition_verified", "verification_summary_invalid", "verification_summary_missing", "verification_evidence_incomplete",
        "pkg_preparation_failed", "checksum_mismatch", "requirements_unproven", "no_executable_work", "script_consent_required",
        "starship_consent_required", "ssh_publication_uncertain", "ssh_identity_unresolved", "ssh_approval_invalid",
        "ssh_review_unavailable", "identity_dependencies_unresolved", "partial_target_coverage", "missing_profiles",
        "secure_component_unavailable", "exit_status_only", "not_observed", "different_pair",
        "target_or_source_conflict", "dependency_failed", "dependency_observation_failed", "homebrew_precondition_changed",
        "homebrew_path_activation", "vscode_bundled_cli", "target_not_repository", "origin_mismatch", "dirty_worktree",
        "editor_unavailable", "multiple_values", "screenshots_location_unsupported", "screenshots_non_file_target",
        "vscode_inventory_deadline", "vscode_install_deadline", "vscode_process_observation_failed", "vscode_quiescence_unconfirmed",
        "vscode_lifecycle_state_failed", "vscode_lifecycle_pending", "vscode_cli_delegation_unsupported", "vscode_process_interrupted",
        "shell_function_functions_unavailable", "shell_function_unsafe_destination", "shell_function_source_prerequisite",
        "shell_function_managed_source_prerequisite", "shell_function_dependency_prerequisite", "shell_function_definition_invalid", "shell_function_observation_failed",
        "bundle_invalid", "bundle_unavailable", "unsupported_bundle", "recovery_required", "invalid_selection", "preview_failed", "stale_plan", "stale_prepared_capture",
        "publication_failed", "publication_cleanup_failed", "bootstrap_failed", "process_observation_unavailable",
        "preview_observation_failed", "shell_function_restore_blocked", "shell_preflight_completion_install_unverified",
        "vscode_settings_recovery_pending", "vscode_settings_target_changed", "vscode_settings_unsafe_backup_permissions",
        "vscode_settings_unsupported_metadata", "vscode_settings_publication_uncertain", "vscode_settings_staging_target_changed",
        "vscode_settings_staging_metadata_copy_failed", "vscode_settings_staging_metadata_copy_mismatch",
        "vscode_settings_staging_uncertain", "vscode_settings_exchange_uncertain", "vscode_settings_verification_uncertain",
        "vscode_settings_verification_target_changed",
        "privileged_lifecycle_unknown", "item_stalled_timeout", "item_install_failed",
        "progress_observation_failed", "observation_failed", "observation_error", "prerequisite_unmet", "unsupported_predicate", "confirmed_mismatch", "unknown_difference",
        "reference_invalid", "comparison_failed", "comparison_reporting_incomplete", "reference_changed", "reference_unavailable", "comparison_unavailable", "capture_failed", "capture_discovery_failed", "capture_inventory_invalid", "capture_validation_failed",
        "capture_source_unavailable", "source_partial", "no_supported_items", "invalid_workspace_selection", "workspace_dependency_missing", "workspace_path_conflict",
        "external_identity_unsafe", "external_identity_name_invalid", "external_identity_pair_missing", "external_identity_pair_invalid", "external_identity_changed", "external_identity_duplicate", "external_identity_invalid_request",
        "invalid_destination", "destination_exists", "destination_changed", "secure_bridge_required", "age_unavailable", "secure_bridge_unavailable", "secure_timeout",
        "secure_comparison_failed", "secure_comparison_unavailable", "secure_target_changed", "secure_import_failed", "secure_export_failed", "secure_input_invalid", "invalid_secure_selection", "readiness_failed", "cask_authorization_required",
        "secure_unlock_rejected", "secure_target_conflict", "target_conflict", "match", "decrypt_failed", "post_validation_failed", "unsafe_target", "secure_channel_timeout", "secure_channel_invalid", "secure_key_unlock_rejected", "secure_tool_failed", "secure_payload_invalid",
        "cask_execution_requirements_unsupported", "cask_target_conflict", "cask_rosetta_required", "rosetta", "installation_required", "cask_observation_failed", "cask_not_ready", "homebrew_unavailable", "homebrew_broken",
        "homebrew_platform_incompatible", "formula_dependency_unavailable", "dependency_unavailable", "unsupported_capability", "authorization_denied", "authorization_unavailable",
        "provider_conflict", "manual_installation_required", "launcher_destination_conflict", "launcher_inspection_failed", "launcher_install_failed", "launcher_verification_failed",
        "foreign_target", "conflicting_plist", "identity_ambiguous", "ownership_ambiguous", "live_ownership_unproven", "malformed_observation", "observation_limit",
        "ssh_configuration_not_ready", "ssh_configuration_observation_failed", "prerequisite_failed", "input_missing", "input_invalid", "unsupported", "not_selected", "redacted",
        "module_failed", "module_warning", "selected_input_unresolved", "operation_failed", "partial_source_coverage", "external_management", "input_changed", "network_reset", "unknown",
        "ready", "authorization_required", "unsupported_interactive_operation", "vscode_cli_required", "vscode_cli_unavailable", "vscode_cli_ambiguous",
        "git_required", "git_unavailable", "repository_target_conflict", "mas_required", "mas_unavailable", "age_required", "homebrew_installation_requires_interaction",
        "homebrew_capability_unavailable", "homebrew_metadata_incompatible", "cask_launchctl_observation_failed", "missing_required_dependency", "secure_bridge_required",
        "script_transfer_unsupported", "invalid_script_consent",
        "shell_tool_prerequisite", "shell_tool_missing_prerequisite", "shell_tool_observation_prerequisite",
        "shell_directory_missing_prerequisite", "shell_directory_observation_prerequisite", "shell_dependency_missing_prerequisite",
        "shell_dependency_observation_prerequisite", "shell_operand_unsupported_prerequisite", "shell_operand_prerequisite", "shell_selection_prerequisite",
        "source_absent", "source_excluded", "shell_publication_uncertain", "shell_activation_unknown",
        "shell_managed_source_prerequisite", "shell_dependency_prerequisite", "shell_source_prerequisite", "shell_startup_prerequisite",
        // Finite codes emitted by aliases.failure_diagnostic; no prefix admission.
        "shell_preflight_observation_failed", "shell_preflight_target_changed", "shell_preflight_target_conflict",
        "shell_preflight_publication_uncertain", "shell_preflight_metadata_copy_failed", "shell_preflight_metadata_copy_mismatch",
        "shell_preflight_unsupported_metadata", "shell_preflight_document_identity_unavailable", "shell_preflight_verification_failed",
        "shell_preflight_script_consent_required",
        "shell_staging_observation_failed", "shell_staging_target_changed", "shell_staging_target_conflict",
        "shell_staging_publication_uncertain", "shell_staging_metadata_copy_failed", "shell_staging_metadata_copy_mismatch",
        "shell_staging_unsupported_metadata", "shell_staging_document_identity_unavailable", "shell_staging_verification_failed",
        "shell_staging_script_consent_required",
        "shell_exchange_observation_failed", "shell_exchange_target_changed", "shell_exchange_target_conflict",
        "shell_exchange_publication_uncertain", "shell_exchange_metadata_copy_failed", "shell_exchange_metadata_copy_mismatch",
        "shell_exchange_unsupported_metadata", "shell_exchange_document_identity_unavailable", "shell_exchange_verification_failed",
        "shell_exchange_script_consent_required",
        "shell_verification_observation_failed", "shell_verification_target_changed", "shell_verification_target_conflict",
        "shell_verification_publication_uncertain", "shell_verification_metadata_copy_failed", "shell_verification_metadata_copy_mismatch",
        "shell_verification_unsupported_metadata", "shell_verification_document_identity_unavailable", "shell_verification_verification_failed",
        "shell_verification_script_consent_required",
        "invalid_selected_input", "cask_metadata_unavailable", "cask_repair_not_supported", "internet_required", "command_line_tools_required"]).union(CoreRestorePreparation.workspacePreviewReasons.keys)
    static let countKeys: Set<String> = ["attempt", "selected_item_index", "duration_ms", "native_exit_code", "native_signal", "warning_count", "error_count", "verified_count", "mismatch_count", "unverified_count", "unsupported_count", "unresolved_count",
        "selected_count", "selected_domains", "selected_items", "secure_identity_count", "matching", "missing", "differing", "unverified", "unsupported", "unresolved", "extra", "unknown_difference",
        "planned_count", "manual_count", "auxiliary_count", "executed_count", "failed_count", "operation_record_count"]
    static let flagKeys: Set<String> = ["technical_log_unavailable", "observation_truncated", "observation_damaged",
        "changed_bundle", "changed_stage", "changed_selection", "changed_parameters", "changed_plan",
        "changed_readiness", "changed_modules", "changed_ssh_observation", "changed_ssh_control_directories",
        "changed_workspace_observation", "changed_git_ssh_observation",
        "changed_shell_observation", "changed_settings_observation", "changed_git_observation",
        "changed_operation_predecessor", "changed_cask_predecessor", "changed_ssh_approvals",
        "changed_secure_destinations", "changed_ssh_identity_dependencies",
        "eligible_at_inspection", "stage_changed_after_prepare", "bundle_changed_after_prepare", "publication_started", "changed",
        "directory_created", "backup_published", "target_published", "postcheck_failed", "cleanup_failed",
        "quiescent", "read_only", "publication_occurred", "target_mutation_may_have_started", "unknown_consequences", "independent_work_completed", "also_incomplete", "ready", "authorization_required"]

    static let runtimeReasons: Set<String> = ["runtime_unavailable", "invalid_runtime_configuration", "python_unavailable", "writable_core_required", "request_too_large", "launch_failed", "io_failed", "malformed_event", "incompatible_protocol", "operation_mismatch", "sequence_order", "invalid_lifecycle", "event_too_large", "incomplete_stream", "missing_terminal", "exit_mismatch", "interrupted"]
    static func code(_ value: String?, key: String) -> String? {
        guard let value, value.utf8.count <= 64 else { return nil }
        return (key == "reason" || key == "code") ? (reasons.contains(value) || runtimeReasons.contains(value) ? value : nil) : (vocabularies[key]?.contains(value) == true ? value : nil)
    }
    static func version(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 32,
              value.range(of: "^[0-9]+(\\.[0-9]+){0,3}$", options: .regularExpression) != nil else { return nil }
        return value
    }
    static func facts(_ input: OperationLogFacts) -> OperationLogFacts {
        var output = OperationLogFacts()
        for key in Array(vocabularies.keys) + ["reason", "code"] {
            if let value = code(input.codes[key], key: key) { output.codes[key] = value }
        }
        for key in countKeys {
            guard let count = input.counts[key], (0...1_000_000_000).contains(count) else { continue }
            if key == "attempt" && !(1...3).contains(count) { continue }
            if key == "selected_item_index" && count == 0 { continue }
            output.counts[key] = count
        }
        for key in flagKeys { output.flags[key] = input.flags[key] }
        // Even local anonymized identities are unnecessary for this report.
        return output
    }
    static func text(_ facts: OperationLogFacts) -> String {
        (facts.codes.keys.sorted().map { "\($0)=\(facts.codes[$0]!)" } +
         facts.counts.keys.sorted().map { "\($0)=\(facts.counts[$0]!)" } +
         facts.flags.keys.sorted().map { "\($0)=\(facts.flags[$0]! ? "true" : "false")" }).joined(separator: "; ")
    }
}

// Shared meaning only. Each caller must apply its own privacy boundary first.
enum DiagnosticSupport {
    // A summary belongs to one event. Never combine unrelated snapshots or
    // reconstruct missing totals from the surviving detail sample.
    struct Totals: Sendable {
        var counts: [String: [String: Int]] = [:]
        private(set) var operationRecords: Int?
        var verification: String?
        var details: String?
        var verdict: String?
        var comparison: String?
        var conflict = false
        private(set) var invalidScopes = Set<String>()
        private var comparisonStatus: String?
        private var alsoIncomplete: Bool?
        private mutating func record(_ value: String?, previous: String?, scope: String) -> String? {
            if let value, let previous, value != previous { invalidScopes.insert(scope) }
            return value ?? previous
        }
        mutating func receive(_ facts: OperationLogFacts, operation: CoreOperation?) {
            let section = facts.codes["section"]
            if section == "operation_records", let n = facts.counts["operation_record_count"] {
                if let operationRecords, operationRecords != n { invalidScopes.insert("execution") }
                operationRecords = n
            }
            if section == "verification" {
                verification = record(facts.codes["status"], previous: verification, scope: "verification")
                verdict = record(facts.codes["verdict"], previous: verdict, scope: "verification")
            } else if section == "comparison" {
                comparisonStatus = record(facts.codes["status"], previous: comparisonStatus, scope: "comparison")
                comparison = record(facts.codes["verdict"], previous: comparison, scope: "comparison")
                if let flag = facts.flags["also_incomplete"] {
                    if let alsoIncomplete, alsoIncomplete != flag { invalidScopes.insert("comparison") }
                    alsoIncomplete = flag
                }
            } else if section == "verification_details" || section == "records" {
                if let status = facts.codes["status"] { details = status }
            }
            for (key, value) in facts.counts {
                guard let scope = DiagnosticSupport.counterScope(key, section: section, operation: operation) else { continue }
                if let old = counts[scope]?[key], old != value { invalidScopes.insert(scope) }
                counts[scope, default: [:]][key] = value
            }
        }

        // A saved status and its counters may be separate rows. Reject only
        // demonstrable contradictions, never supply totals from surviving items.
        mutating func reconcile() {
            let gv = counts["verification"] ?? [:]
            let parts = ["verified_count", "mismatch_count", "unverified_count"].compactMap { gv[$0] }
            if let selected = gv["selected_count"] {
                let sum = parts.reduce(0, +)
                if sum > selected || (parts.count == 3 && sum != selected) ||
                    (gv["unsupported_count"] ?? 0) > selected { invalidScopes.insert("verification") }
            }
            if let unsupported = gv["unsupported_count"], let unverified = gv["unverified_count"], unsupported > unverified {
                invalidScopes.insert("verification")
            }
            if let verdict, verdict != "incomplete", let verification, verification != "complete" {
                invalidScopes.insert("verification")
            }
            switch verdict {
            case "selected_requirements_verified":
                if ["mismatch_count", "unverified_count", "unsupported_count", "unresolved_count"].contains(where: { (gv[$0] ?? 0) > 0 }) ||
                    gv["selected_count"] == 0 || gv["verified_count"] == 0 ||
                    (gv["selected_count"] != nil && gv["verified_count"] != nil && gv["selected_count"] != gv["verified_count"]) {
                    invalidScopes.insert("verification")
                }
            case "no_managed_requirements":
                if ["selected_count", "verified_count", "mismatch_count", "unverified_count", "unresolved_count", "unsupported_count"]
                    .contains(where: { (gv[$0] ?? 0) > 0 }) { invalidScopes.insert("verification") }
            case "differences_detected":
                if gv["mismatch_count"] == 0 || gv["selected_count"] == 0 { invalidScopes.insert("verification") }
            case "requirements_not_verified", "selected_requirements_not_verified":
                // Legacy broad negatives did not distinguish unresolved scope.
                if let selected = gv["selected_count"], selected == gv["verified_count"],
                   gv["unresolved_count"] == 0 { invalidScopes.insert("verification") }
            case "incomplete":
                if verification == "complete" && ((gv["mismatch_count"] ?? 0) > 0 ||
                    ((gv["selected_count"] ?? 0) > 0 && gv["mismatch_count"] == 0 &&
                     gv["unverified_count"] == 0 && gv["unresolved_count"] == 0)) { invalidScopes.insert("verification") }
            case nil: break
            default: invalidScopes.insert("verification")
            }
            let check = counts["comparison"] ?? [:]
            if let comparison, comparison != "incomplete", let comparisonStatus, comparisonStatus != "complete" {
                invalidScopes.insert("comparison")
            }
            if let unverified = check["unverified"],
               (check["unsupported"] ?? 0) + (check["unknown_difference"] ?? 0) > unverified {
                invalidScopes.insert("comparison")
            }
            switch comparison {
            case "no_differences_detected", "no_comparable_requirements":
                if alsoIncomplete == true || ["missing", "differing", "unverified", "unsupported", "unresolved", "extra", "unknown_difference"]
                    .contains(where: { (check[$0] ?? 0) > 0 }) ||
                    (comparison == "no_differences_detected" ? check["matching"] == 0 : (check["matching"] ?? 0) > 0) {
                    invalidScopes.insert("comparison")
                }
            case "differences_detected":
                if ["missing", "differing", "extra"].allSatisfy({ check[$0] == 0 }) { invalidScopes.insert("comparison") }
                if (alsoIncomplete == true && check["unverified"] == 0 && check["unresolved"] == 0) ||
                    (alsoIncomplete == false && ["unverified", "unresolved", "unknown_difference", "unsupported"]
                        .contains(where: { (check[$0] ?? 0) > 0 })) { invalidScopes.insert("comparison") }
            case "incomplete":
                if alsoIncomplete == true || (comparisonStatus == "complete" &&
                    ["missing", "differing", "extra"].contains(where: { (check[$0] ?? 0) > 0 })) {
                    invalidScopes.insert("comparison")
                }
            case nil: break
            default: invalidScopes.insert("comparison")
            }
            for scope in invalidScopes { counts[scope] = nil }
            if invalidScopes.contains("verification") { verification = nil; verdict = nil }
            if invalidScopes.contains("comparison") { comparison = nil }
        }
    }

    static func counterScope(_ key: String, section: String?, operation: CoreOperation?) -> String? {
        switch section {
        case "summary":
            return ["selected_count", "selected_domains", "selected_items", "secure_identity_count"].contains(key) ? "selection" : nil
        case "verification":
            return ["selected_count", "verified_count", "mismatch_count", "unverified_count", "unsupported_count",
                    "unresolved_count", "warning_count", "error_count"].contains(key) ? "verification" : nil
        case "comparison":
            return ["matching", "missing", "differing", "unverified", "unsupported", "unresolved",
                    "extra", "unknown_difference"].contains(key) ? "comparison" : nil
        case "plan", "operation_records":
            if key == "manual_count" { return "manual" }
            if key == "auxiliary_count" { return "auxiliary" }
            if section == "plan" && key == "planned_count" { return "plan" }
            return section == "operation_records" && ["executed_count", "failed_count"].contains(key) ? "execution" : nil
        case nil:
            guard ["warning_count", "error_count"].contains(key) else { return nil }
            switch operation {
            case .restorePrepare: return "plan"
            case .environmentCompare: return "comparison"
            case .capturePrepare, .bundleInspect: return "selection"
            default: return "execution"
            }
        default: return nil
        }
    }

    static func continuation(_ facts: OperationLogFacts) -> String? {
        let code = facts.codes["reason"] ?? facts.codes["code"]
        if code == "vscode_settings_recovery_pending" {
            return "Preserve the pending VS Code Settings files and backup. Resolve recovery before a fresh Preview."
        }
        if facts.flags["unknown_consequences"] == true || code == "privileged_lifecycle_unknown" ||
            code == "recovery_required" || facts.flags["eligible_at_inspection"] == false ||
            ["unknown", "active", "foreign", "incomplete"].contains(facts.codes["resource_state"] ?? "") {
            return "Preserve recovery evidence. Confirm worker and destination state through recovery before another attempt."
        }
        if facts.flags["cleanup_failed"] == true || facts.codes["effect_status"] == "unknown" {
            return "Check the affected destination and retain recovery evidence before any retry."
        }
        if code == "stale_prepared_capture" {
            return "Prepare Capture again and review the current source selection."
        }
        if facts.codes["failure_class"] == "freshness" || code == "stale_plan" || code == "reference_changed" {
            return "Reinspect the affected inputs and review a fresh Preview before making changes."
        }
        if facts.codes["domain"] == "vscode-settings", facts.codes["failure_class"] == "publication" {
            return "Check VS Code Settings and its backup. Preserve any pending recovery files before a fresh Preview."
        }
        if code == "manual_installation_required" {
            return "Review installation in the App Store, then refresh and verify."
        }
        if facts.codes["failure_class"] == "restart" {
            return "Check the saved preference and restart the affected application before verifying its effect."
        }
        if facts.codes["outcome"] == "failure" && facts.codes["domain"] != "orchestration" ||
            ["blocked", "conflict"].contains(facts.codes["disposition"] ?? "") {
            return "Review the failed requirement and its prerequisites before preparing a fresh Preview."
        }
        if ["mismatch", "unverified"].contains(facts.codes["conformity"] ?? "") ||
            ["missing", "differing", "unverified"].contains(facts.codes["comparison_kind"] ?? "") {
            return "Inspect the affected requirements and run Check again."
        }
        return nil
    }
}

struct DiagnosticReportEnvironment: Sendable {
    let version: String?
    let build: String?
    let macOS: OperatingSystemVersion
    let architecture: String
    static func current() -> Self {
        var arm: Int32 = 0, size = MemoryLayout<Int32>.size
        let observed = sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0) == 0
        let architecture: String
        if observed { architecture = arm == 1 ? "arm64" : "x86_64" }
        else {
            #if arch(arm64)
            architecture = "arm64"
            #elseif arch(x86_64)
            architecture = "x86_64"
            #else
            architecture = "Unknown"
            #endif
        }
        return Self(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                    build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                    macOS: ProcessInfo.processInfo.operatingSystemVersion, architecture: architecture)
    }
}

struct DiagnosticReportSnapshot: Sendable {
    let operationID: UUID // Store identity selected at opening, not current UI selection.
    let generatedAt: Date
    let utf8: Data
    var text: String { String(decoding: utf8, as: UTF8.self) }
    fileprivate init(operationID: UUID, generatedAt: Date, text: String) {
        self.operationID = operationID; self.generatedAt = generatedAt; utf8 = Data(text.utf8)
    }
}

// Streaming, bounded projection. Only a small summary and bounded chronology
// survive each page; source records are discarded after projection.
struct DiagnosticReportBuilder {
    static let maximumBytes = 256 * 1024
    static let maximumInputBytes: Int64 = 8 * 1024 * 1024
    private let id: UUID
    private let environment: DiagnosticReportEnvironment
    private let date: Date
    private var header: OperationLogRecord?
    private var finish: OperationLogRecord?
    private var totals = DiagnosticSupport.Totals()
    private var resultSeen = false
    private var resultConflict = false
    private var terminal: String?
    private var integrityChecked = false
    private var schema: Int?
    private var losses: [String: Int] = [:]
    private var stops = Set<String>()
    private var diagnosticFlags: [String: Bool] = [:]
    private var publicationConflict = false
    private var summarizedOwners = Set<Int>()
    private var completionTransition = false
    private struct Finding {
        let owner: Int?
        let domain: String
        let priority: Int
        let body: String
        let sequence: Int
        let guidance: String?
    }
    private var findings: [Finding] = []
    private var omittedFindings = 0
    // A report-local ordinal joins only closed-domain facts. The random,
    // per-operation journal references themselves never leave the builder.
    private var owners: [String: Int] = [:]
    private var reason: String?
    private var chronology = ""
    private var omittedLines = 0
    private var projectedOmissions = false
    var damaged = false
    var unavailable = false
    var truncated = false
    var incomplete = false
    var active = false
    var readLimit = false
    private let formatter: ISO8601DateFormatter = {
        let value = ISO8601DateFormatter(); value.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return value
    }()
    init(id: UUID, environment: DiagnosticReportEnvironment, date: Date = Date()) {
        self.id = id; self.environment = environment; self.date = date
    }
    private func timestamp(_ value: Date) -> String {
        let seconds = value.timeIntervalSince1970
        guard seconds.isFinite, (0...253402300799).contains(seconds) else { return "Unknown" }
        return formatter.string(from: value)
    }
    private mutating func append(_ line: String) {
        // Reserve 96 KiB for causes and 32 KiB for metadata and totals.
        if chronology.utf8.count + line.utf8.count + 1 <= Self.maximumBytes - 128 * 1024 { chronology += line + "\n" }
        else { omittedLines += 1 }
    }
    // Keep distinct owners even if every displayed field is identical. A
    // generic diagnostic attached to an already retained operation is secondary.
    private mutating func retain(_ facts: OperationLogFacts, owner: Int?, sequence: Int, type: String) {
        let codes = facts.codes
        let code = codes["reason"] ?? codes["code"]
        if let state = codes["state"], ["graceful_stop_accepted", "graceful_stop_unavailable"].contains(state) {
            stops.insert(state)
        }
        let domain = codes["domain"] ?? ""
        let priority: Int
        if codes["section"] == "operation_recovery" || codes["section"] == "cask_resource_reconciliation" ||
            codes["recovery_reason"] != nil || codes["external_lifecycle_cause"] != nil || codes["effect_status"] == "unknown" {
            priority = 0
        } else if code == "operation_failed" || code == "module_failed" || domain == "orchestration" && codes["action"] == "execute" {
            priority = 4
        } else if codes["failure_class"] != nil || codes["outcome"] == "failure" || codes["severity"] == "error" ||
                    codes["section"] == "diagnostic" || codes["section"] == "plan_validation" || codes["state"] == "failed" ||
                    codes["disposition"] == "blocked" || codes["disposition"] == "conflict" || codes["decision"] == "conflict" {
            priority = 1
        } else if codes["severity"] == "warning" || codes["conformity"] == "mismatch" || codes["conformity"] == "unverified" ||
                    codes["support"] == "unsupported" || codes["disposition"] == "unresolved" || codes["disposition"] == "warning" ||
                    ["missing", "differing", "unverified", "unsupported"].contains(codes["comparison_kind"] ?? "") ||
                    codes["section"] == "observation_diagnostics" || codes["section"] == "verification" && code != nil {
            priority = 2
        } else if codes["effect_scope"] != nil || codes["delta_class"] != nil || codes["observation_status"] != nil ||
                    codes["execution_status"] != nil || codes["secure_restore_status"] != nil || facts.flags["changed"] == true ||
                    code == "manual_installation_required" || type == "failed" && code != nil {
            priority = 3
        } else { return }

        var detail = facts
        if ["operation_records", "operation_failures", "diagnostics", "verification_records", "coverage_records"].contains(codes["section"] ?? "") {
            detail.codes["section"] = nil
        }
        var body = DiagnosticReportPrivacy.text(detail)
        if body.utf8.count > 1024 {
            // The chronology can be full. Keep a compact cause in the summary.
            omittedFindings += 1
            detail.counts = [:]
            detail.codes = detail.codes.filter { ["domain", "reason", "code", "predicate", "failure_class",
                "recovery_reason", "external_lifecycle_cause", "effect_scope", "effect_status", "outcome"].contains($0.key) }
            detail.flags = detail.flags.filter { ["eligible_at_inspection", "unknown_consequences", "publication_occurred",
                "target_mutation_may_have_started", "backup_published", "target_published", "cleanup_failed"].contains($0.key) }
            body = DiagnosticReportPrivacy.text(detail)
        }
        guard body.utf8.count <= 1024 else { omittedFindings += 1; return }
        if let owner {
            if findings.contains(where: { $0.owner == owner && ($0.body == body || (code == "operation_failed" && $0.priority < 4)) }) { return }
            if priority < 4 { findings.removeAll { $0.owner == owner && $0.priority == 4 && $0.body.contains("code=operation_failed") } }
        }
        let finding = Finding(owner: owner, domain: domain, priority: priority, body: body, sequence: sequence,
                              guidance: DiagnosticSupport.continuation(facts))
        if findings.count < 80 { findings.append(finding); return }
        omittedFindings += 1
        // A late independent domain can displace an earlier duplicate domain,
        // even at equal priority. Never evict a sole higher-priority cause.
        let byDomain = Dictionary(grouping: findings, by: \.domain)
        let byBody = Dictionary(grouping: findings, by: \.body)
        if byBody[body] == nil, let duplicate = findings.lastIndex(where: {
            ($0.priority >= priority || priority <= 1) && (byBody[$0.body]?.count ?? 0) > 1
        }) {
            findings[duplicate] = finding
            return
        }
        if let victim = findings.indices.filter({ i in
            let old = findings[i]
            return old.priority > priority || (old.priority == priority && byDomain[domain] == nil &&
                (byDomain[old.domain]?.count ?? 0) > 1)
        }).max(by: { findings[$0].priority < findings[$1].priority }) {
            findings[victim] = finding
        }
    }
    private mutating func ordinal(for input: OperationLogFacts, domain: String?) -> Int? {
        guard let domain, let reference = input.references["record_id"], reference.utf8.count == 29,
              reference.hasPrefix("anon-"), reference.dropFirst(5).allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
        else { return nil }
        let key = domain + "/" + reference
        if let number = owners[key] { return number }
        guard owners.count < 8192 else { projectedOmissions = true; return nil }
        let number = owners.count + 1
        owners[key] = number
        return number
    }
    mutating func receive(_ record: OperationLogRecord) {
        guard [1, 2].contains(record.schema), schema == nil || schema == record.schema else {
            damaged = true; projectedOmissions = true; return
        }
        incomplete = incomplete || record.incomplete == true || record.omitted == true
        if record.kind == .header {
            guard record.storageID == id, header == nil else { damaged = true; return }
            schema = record.schema
            var safe = OperationLogRecord(.header, time: record.time)
            safe.operationID = record.operationID; safe.operation = record.operation
            safe.desktopVersion = DiagnosticReportPrivacy.version(record.desktopVersion)
            safe.desktopBuild = DiagnosticReportPrivacy.version(record.desktopBuild)
            safe.coreVersion = DiagnosticReportPrivacy.version(record.coreVersion)
            header = safe; return
        }
        if record.kind == .finish {
            guard finish == nil else { damaged = true; return }
            var safe = OperationLogRecord(.finish, time: record.time)
            if let exit = record.exitCode, (0...255).contains(exit) { safe.exitCode = exit }
            safe.signalled = record.signalled
            if let signal = record.signalNumber, (1...255).contains(signal) { safe.signalNumber = signal }
            safe.terminalValid = record.terminalValid
            safe.processLaunched = record.processLaunched
            safe.eventType = ["completed", "failed", "cancelled"].contains(record.eventType ?? "") ? record.eventType : nil
            safe.runtimeError = DiagnosticReportPrivacy.code(record.runtimeError, key: "reason")
            safe.verificationStatus = DiagnosticReportPrivacy.code(record.verificationStatus, key: "status")
            safe.detailStatus = DiagnosticReportPrivacy.code(record.detailStatus, key: "status")
            if schema == 1 && !safe.failedBeforeLaunch {
                if safe.verificationStatus == "not_run" && totals.verification != "not_run" { safe.verificationStatus = nil }
                if safe.detailStatus == "not_run" && totals.verification != "not_run" && totals.details != "not_run" { safe.detailStatus = nil }
            }
            if safe.runtimeError == "invalid_lifecycle" || terminal != nil && safe.terminalValid == true && terminal != safe.eventType {
                resultConflict = true
            }
            if let dropped = record.droppedEvents, (0...1_000_000_000).contains(dropped) { losses["dropped"] = dropped }
            for key in ["dropped", "unsupported", "malformed", "truncated", "omitted"] {
                if let count = record.losses?[key], (0...1_000_000_000).contains(count) { losses[key] = count }
            }
            incomplete = incomplete || losses.values.contains(where: { $0 > 0 })
            truncated = truncated || (losses["truncated"] ?? 0) > 0
            finish = safe
            append("\(timestamp(record.time)) client finish; terminal_valid=\(record.terminalValid.map { $0 ? "true" : "false" } ?? "Unknown")")
            return
        }
        if record.kind == .client, let client = record.client {
            truncated = truncated || client == .truncated
            incomplete = incomplete || client == .eventSkipped || client == .truncated
            if client != .eventSkipped && client != .truncated { stops.insert(client.rawValue) }
            // Delivery/request evidence, never a claim of rollback or safe termination.
            append("\(timestamp(record.time)) client \(client.rawValue)"); return
        }
        guard record.kind == .event, let type = record.eventType, DiagnosticReportPrivacy.events.contains(type),
              let sequence = record.sequence, sequence > 0 else { projectedOmissions = true; return }
        let aggregate = ["result", "failed", "cancelled"].contains(type)
        if type == "result" {
            resultConflict = resultConflict || resultSeen || terminal != nil
            resultSeen = true
        }
        if ["completed", "failed", "cancelled"].contains(type) {
            let cancelled = type == "cancelled" || (type == "failed" && ["cancelled", "secure_cancelled"].contains(record.facts?.codes["code"] ?? ""))
            if terminal != nil || (resultSeen && !(header?.operation?.acceptsResult(before: type, cancelled: cancelled) ?? (type == "completed"))) {
                resultConflict = true
            }
            terminal = type
        }
        var current = DiagnosticSupport.Totals()
        if aggregate, let root = record.facts {
            // An item/Verification reason must never replace the process reason.
            reason = DiagnosticReportPrivacy.code(root.codes["reason"], key: "reason") ?? DiagnosticReportPrivacy.code(root.codes["code"], key: "code") ?? reason
        }
        append("\(timestamp(record.time)) Core #\(sequence) \(type)")
        let inputs = [record.facts].compactMap({ $0 }) + Array((record.evidence ?? []).prefix(20))
        var projected = inputs.map(DiagnosticReportPrivacy.facts)
        if header?.operation == .sshRestoreReview, type == "result", record.facts?.codes["status"] == "reviewed",
           record.facts?.codes["section"] == nil {
            projected[0].codes["status"] = "reviewed"
        }
        if aggregate {
            for (index, facts) in projected.enumerated() where facts.codes["section"] != nil || index == 0 && record.facts != nil {
                current.receive(facts, operation: header?.operation)
            }
            current.reconcile()
        }
        for (index, input) in inputs.enumerated() {
            var safe = projected[index]
            projectedOmissions = projectedOmissions || safe.codes.count != input.codes.count || safe.counts.count != input.counts.count || safe.flags.count != input.flags.count || !input.references.isEmpty
            let section = safe.codes["section"]
            if let section, current.invalidScopes.contains(section) {
                safe.counts = [:]
                safe.flags["also_incomplete"] = nil
                safe.codes["verdict"] = nil
                safe.codes["status"] = nil
            }
            if type == "result", header?.operation == .restorePrepare, section == "readiness",
               let ready = safe.flags["ready"] {
                diagnosticFlags["ready"] = ready && diagnosticFlags["ready"] != false
            }
            // Only operation-level facts belong in the header. In particular
            // a single probe's quiescence or a backup commit says nothing
            // about other workers or publication of the final target.
            let root = index == 0 && record.facts != nil && section == nil
            if root, aggregate || type == "completed" ||
                (safe.codes["domain"] == nil && (type == "execution_event" || type == "operation_record")) {
                // A Restore commit covers the configuration pair only. A
                // Settings backup or target receipt cannot establish it.
                let scope = safe.codes["effect_scope"]
                let expected = header?.operation == .captureExecute ? "bundle" :
                    (header?.operation == .restoreExecute ? "configuration" : nil)
                if scope == nil || scope == expected {
                    let committed = scope != nil && safe.codes["effect_status"] == "committed"
                    let flag = safe.flags["publication_occurred"]
                    let denied = scope != nil && safe.codes["effect_status"] == "not_committed"
                    let previous = diagnosticFlags["publication_occurred"]
                    let positive = committed || flag == true || previous == true
                    if positive && (flag == false || previous == false || denied) { publicationConflict = true }
                    if positive { diagnosticFlags["publication_occurred"] = true }
                    else if (flag == false || denied) && type != "execution_event" { diagnosticFlags["publication_occurred"] = false }
                    // A provisional negative belongs only in the reconciled
                    // summary. A later receipt can still establish publication.
                    if flag == false && (positive || type == "result" || type == "execution_event") {
                        safe.flags["publication_occurred"] = nil
                    }
                    if denied && (positive || type == "result" || type == "execution_event") { safe.codes["effect_status"] = nil }
                }
            }
            if root,
               ["result", "failed", "cancelled", "completed"].contains(type) ||
                   (type == "operation_record" && safe.codes["effect_scope"] == nil && safe.codes["domain"] == nil) {
                for key in ["publication_started", "target_mutation_may_have_started",
                            "unknown_consequences", "independent_work_completed", "read_only", "technical_log_unavailable",
                            "observation_truncated", "observation_damaged"] {
                    if let flag = safe.flags[key] {
                        if key == "independent_work_completed" || key == "read_only" {
                            diagnosticFlags[key] = flag && diagnosticFlags[key] != false
                        } else { diagnosticFlags[key] = flag || diagnosticFlags[key] == true }
                    }
                }
            }
            var details = DiagnosticReportPrivacy.text(safe)
            let number = ordinal(for: input, domain: safe.codes["domain"])
            if let number, safe.codes["code"] == "operation_failed", safe.codes["phase"] == "apply" {
                summarizedOwners.insert(number)
            }
            if safe.codes["domain"] == "shell-zsh", safe.codes["reason"] == "shell_completion_transition_verified",
               safe.codes["delta_class"] == "operation_induced" { completionTransition = true }
            retain(safe, owner: number, sequence: sequence, type: type)
            if let number {
                details = "owner=\(number); " + details
            }
            if !details.isEmpty { append("  " + details) }
        }
        if aggregate {
            // Compare can emit a partial result before failure or cancellation.
            // A terminal summary replaces the earlier snapshot as a whole.
            if !resultSeen || type == "result" || header?.operation == .restorePrepare ||
                current.verification != nil || !current.counts.isEmpty || !current.invalidScopes.isEmpty {
                totals = current
            }
            resultConflict = resultConflict || current.conflict
        }
        if (record.evidence?.count ?? 0) > 20 { projectedOmissions = true }
    }
    func snapshot() -> DiagnosticReportSnapshot {
        let untrusted = damaged || unavailable || readLimit || (schema == 2 && !active && finish == nil)
        let finish = untrusted ? nil : self.finish
        let totals = untrusted ? DiagnosticSupport.Totals() : self.totals
        let valid = finish?.terminalValid == true && !resultConflict
        let process: String
        if finish?.failedBeforeLaunch == true { process = "Failed Before Launch" }
        else if valid {
            switch finish?.eventType {
            case "completed": process = "Completed"
            case "cancelled": process = "Cancelled"
            case "failed": process = finish?.exitCode == 130 || ["cancelled", "secure_cancelled"].contains(finish?.runtimeError ?? "") ? "Cancelled" : "Failed"
            default: process = "Unknown"
            }
        } else { process = finish == nil && active && !unavailable ? "Running" : "Unknown" }
        var lines = ["Macseed Diagnostic Report", "Report schema: 2", "Generated: " + timestamp(date),
            "App version (report host): " + (DiagnosticReportPrivacy.version(environment.version) ?? "Unknown")]
        if let build = DiagnosticReportPrivacy.version(environment.build) { lines.append("App build (report host): " + build) }
        let os = environment.macOS
        if [os.majorVersion, os.minorVersion, os.patchVersion].allSatisfy({ (0...9999).contains($0) }) {
            lines.append("macOS (report host): \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
        }
        lines += ["Mac architecture: " + (["arm64", "x86_64"].contains(environment.architecture) ? environment.architecture : "Unknown"),
                  "", "Operation store ID: " + id.uuidString,
                  "Operation: " + (header?.operation.map { DiagnosticReportBuilder.operation($0) } ?? "Unknown")]
        if let value = header?.operationID { lines.append("Core operation ID: " + value.uuidString) }
        lines.append("Started: " + (header.map { timestamp($0.time) } ?? "Unknown"))
        lines.append("Finished: " + (finish.map { timestamp($0.time) } ?? "Unknown"))
        if let value = header?.desktopVersion { lines.append("App version (operation): " + value) }
        if let value = header?.desktopBuild { lines.append("App build (operation): " + value) }
        if let value = header?.coreVersion { lines.append("Core version (operation): " + value) }
        let terminalValidity = finish?.failedBeforeLaunch == true ? "Not applicable (not launched)" :
            (resultConflict ? "Invalid" : (finish?.terminalValid.map { $0 ? "Valid" : "Invalid" } ?? "Unknown"))
        lines += ["", "Process Result: " + process, "Terminal validity: " + terminalValidity]
        if let launched = finish?.processLaunched { lines.append("Process launched: \(launched)") }
        if let value = finish?.exitCode { lines.append("Exit code: \(value)") }
        if let value = finish?.signalled { lines.append("Signalled: \(value ? "true" : "false")") }
        if let value = finish?.signalNumber { lines.append("Signal: \(value)") }
        if let value = finish?.runtimeError ?? reason { lines.append("Reason: " + value) }
        for key in diagnosticFlags.keys.sorted() where !untrusted {
            if key == "ready" && (!valid || finish?.eventType != "completed") { continue }
            if key == "publication_occurred" && !valid && diagnosticFlags[key] == false { continue }
            lines.append("\(key): \(diagnosticFlags[key]! ? "true" : "false")")
        }
        if publicationConflict && !untrusted { lines.append("Conflicting publication evidence. Confirmed publication is retained.") }
        if !untrusted && diagnosticFlags["independent_work_completed"] == true {
            lines.append("Core reached the end of independent work. Individual actions can still fail or be skipped.")
        }
        if !untrusted && completionTransition {
            lines.append("Core matched the Homebrew completion change to installation evidence from this operation. Interactive completion behavior was not tested.")
        }
        for stop in stops.sorted() { lines.append("Stop evidence: " + stop) }
        let status = resultConflict || totals.invalidScopes.contains("verification") ? "Unknown" : finish?.verificationStatus ?? totals.verification ?? "Unknown"
        let details = resultConflict ? "Unknown" : finish?.detailStatus ?? totals.details ?? "Unknown"
        lines += ["", "Verification status: " + status, "Verification details completeness: " + details]
        if status == "Unknown" { lines.append("Verification evidence is missing, lost or unconfirmed.") }
        if (header?.operation == .capturePrepare || header?.operation == .captureExecute), status == "not_run" {
            lines.append("Capture does not run Restore/Check verification. not_run is expected.")
        }
        if resultConflict {
            lines.append("Conflicting result evidence. Snapshot totals and verdicts are withheld.")
        } else {
            for scope in totals.invalidScopes.sorted() {
                lines.append("Conflicting \(scope) evidence. Its totals and verdict are withheld.")
            }
            if let value = totals.verdict { lines.append("Verification verdict: " + value) }
            if let value = totals.comparison { lines.append("Comparison verdict: " + value) }
            for (scope, label, units) in [
                ("selection", "Selection", "selected areas, items and secure identities"),
                ("plan", "Planned work", "planned rows and Preview module warnings or errors"),
                ("execution", "Execution", "operation records and run warnings or errors"),
                ("manual", "Manual installation", "requirements for user action"),
                ("auxiliary", "Auxiliary actions", "supporting actions"),
                ("comparison", "Comparison", "comparison categories"),
                ("verification", "Verification", "selected predicates and separate unresolved coverage")
            ] {
                guard let values = totals.counts[scope], !values.isEmpty else { continue }
                if scope == "execution", let rows = totals.operationRecords {
                    // Legacy execution counters counted records. Keep their
                    // original unit and never reconstruct actions on read.
                    lines += ["", label, "Execution operation_record_count: \(rows)"]
                } else {
                    lines += ["", label + " (" + units + ")"]
                }
                for key in values.keys.sorted() { lines.append("\(label) \(key): \(values[key]!)") }
            }
        }

        let verifiedHistory = schema == 2 && integrityChecked && !damaged && !unavailable && !readLimit && finish != nil
        let logIncomplete = incomplete || damaged || unavailable || header == nil || finish == nil || !valid || readLimit ||
            !totals.invalidScopes.isEmpty || publicationConflict ||
            (schema == 2 && !verifiedHistory)
        let integrity = schema == 1 ? "Unavailable for legacy schema 1" :
            (verifiedHistory ? "Retained records checked (local, unauthenticated)" : "Unconfirmed")
        let completeness = logIncomplete ? "Incomplete" : verifiedHistory ? "Complete" : "Unknown (legacy writer reported complete)"
        lines += ["", "Journal schema: " + (schema.map(String.init) ?? "Unknown"),
                  "Journal integrity: " + integrity, "Log completeness: " + completeness,
                  "Log availability: " + (unavailable ? "Unavailable" : "Available"),
                  "Log truncation: " + (truncated ? "Truncated" : "Not recorded"),
                  "Log damage: " + (damaged ? "Detected; only valid prefix included" : "Not detected")]
        for key in losses.keys.sorted() { lines.append("Log \(key): \(losses[key]!)") }
        if active && finish == nil { lines.append("Active snapshot: operation may continue; use Refresh Report explicitly.") }
        if self.finish == nil { lines.append("No finish record: successful completion is not established.") }
        if untrusted { lines.append("Retained observations are unconfirmed. Verify current state independently.") }
        if projectedOmissions { lines.append("Privacy projection: non-exportable fields omitted; object identities excluded.") }
        if incomplete { lines.append("Saved diagnostics include omissions or incomplete evidence.") }
        if readLimit { lines.append("Report input limit reached; later saved records may not be included.") }
        if omittedLines > 0 { lines.append("Report chronology capped: \(omittedLines) lines omitted; this is separate from log truncation.") }
        if omittedFindings > 0 { lines.append("Evidence summary capped: \(omittedFindings) additional rows omitted.") }
        if !findings.isEmpty {
            lines += ["", "Causes, observations and scoped effects"]
            let ordered = findings.sorted { $0.sequence < $1.sequence }
            for finding in ordered {
                let owner = finding.owner.map { "owner=\($0); " } ?? ""
                lines.append("Core #\(finding.sequence) " + owner + finding.body)
            }
            if ordered.contains(where: { $0.priority == 1 && $0.owner.map(summarizedOwners.contains) == true }) {
                lines.append("An operation_failed entry for the same owner summarizes the failure. Its apply phase covers the operation as a whole.")
            }
            let guidance = Set(ordered.compactMap(\.guidance))
            if !untrusted && !guidance.isEmpty {
                lines += ["", "Safe continuation"] + guidance.sorted()
            }
        }
        if logIncomplete || damaged || omittedFindings > 0 || !verifiedHistory {
            lines.append("Absent evidence cannot establish an unchanged destination or a safe retry.")
        }
        lines.append("This snapshot does not authorize recovery, cleanup or execution.")
        lines += ["", "Chronology (UTC client receipt times; Core sequences only on Core events)", chronology,
                  "Source: Desktop Operation Log only. No Core/CLI technical logs, payloads or raw process output."]
        return DiagnosticReportSnapshot(operationID: id, generatedAt: date, text: lines.joined(separator: "\n") + "\n")
    }
    private static func operation(_ value: CoreOperation) -> String {
        switch value {
        case .captureIdentityInspect: return "Capture / SSH Identity Inspection"
        case .captureScriptInspect: return "Capture / Script Eligibility"
        case .capturePrepare: return "Capture / Prepare"
        case .captureExecute: return "Capture / Execute"
        case .bundleInspect: return "Rebuild / Inspect"
        case .restorePrepare: return "Rebuild / Prepare"
        case .secureCheckInventory: return "Check / SSH Key Selection"
        case .secureCheckCompare: return "Check / SSH Keys"
        case .sshRestoreReview: return "Rebuild / SSH References"
        case .secureRestoreInventory: return "Rebuild / Secure Destinations"
        case .secureRestoreCompare: return "Rebuild / Secure Comparison"
        case .restoreExecute: return "Rebuild / Execute"
        case .environmentCompare: return ProductTask.status.title
        case .capabilities: return "Capabilities"
        }
    }
    static func generate(id: UUID, environment: DiagnosticReportEnvironment,
        read: @Sendable (UUID, OperationLogCursor?) async throws -> OperationLogPage) async throws -> DiagnosticReportSnapshot {
        var builder = Self(id: id, environment: environment)
        var cursor: OperationLogCursor?
        for _ in 0..<4096 {
            try Task.checkCancellation()
            do {
                let page = try await read(id, cursor)
                builder.active = page.active; builder.damaged = builder.damaged || page.damaged
                for record in page.records { builder.receive(record) }
                let progressed = page.cursor.offset > (cursor?.offset ?? 0)
                cursor = page.cursor
                if page.atEnd || page.damaged || !progressed {
                    if !progressed && !page.atEnd { builder.incomplete = true }
                    builder.integrityChecked = page.atEnd && !page.damaged && progressed
                    return builder.snapshot()
                }
                if page.cursor.offset >= maximumInputBytes { builder.readLimit = true; return builder.snapshot() }
            } catch is CancellationError { throw CancellationError() }
            catch { builder.unavailable = true; return builder.snapshot() }
        }
        builder.readLimit = true; return builder.snapshot()
    }
}

@MainActor final class DiagnosticReportModel: ObservableObject {
    @Published private(set) var snapshot: DiagnosticReportSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var saveFailed = false
    private let id: UUID
    private let environment: DiagnosticReportEnvironment
    private let read: @Sendable (UUID, OperationLogCursor?) async throws -> OperationLogPage
    private var worker: Task<DiagnosticReportSnapshot, Error>?
    private var epoch = UUID()
    init(id: UUID, store: OperationLogStore?, environment: DiagnosticReportEnvironment = .current(),
         read: (@Sendable (UUID, OperationLogCursor?) async throws -> OperationLogPage)? = nil) {
        self.id = id; self.environment = environment
        self.read = read ?? { id, cursor in
            guard let store else { throw OperationLogError.storageUnavailable }
            return try await store.page(id, after: cursor)
        }
    }
    func refresh() async {
        guard !saving else { return }
        worker?.cancel(); let token = UUID(); epoch = token; loading = true
        let id = id, environment = environment, read = read
        let task = Task.detached(priority: .utility) { try await DiagnosticReportBuilder.generate(id: id, environment: environment, read: read) }
        worker = task
        do {
            let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard epoch == token, !Task.isCancelled else { return }
            snapshot = result; loading = false; worker = nil
        } catch { if epoch == token { loading = false; worker = nil } }
    }
    func close() { epoch = UUID(); worker?.cancel(); worker = nil; loading = false }
    @discardableResult func copy(to pasteboard: NSPasteboard = .general) -> Bool {
        guard let snapshot else { return false }
        pasteboard.clearContents(); return pasteboard.setData(snapshot.utf8, forType: .string)
    }
    func save(to destination: URL?) async {
        guard let destination, let snapshot, !saving, !loading else { return } // Panel cancellation writes nothing.
        saving = true; saveFailed = false
        let bytes = snapshot.utf8
        do { try await Task.detached(priority: .utility) { try bytes.write(to: destination, options: .atomic) }.value }
        catch { saveFailed = true }
        saving = false
    }
    func presentSavePanel() async {
        guard snapshot != nil, !saving, !loading else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]; panel.allowsOtherFileTypes = false
        panel.nameFieldStringValue = "Macseed-Diagnostic-Report.txt"
        // Freeze report refresh while the standard asynchronous panel is open.
        saving = true
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        saving = false
        if response == .OK { await save(to: panel.url) }
    }
}

// TextKit owns layout/selection in a fixed scroll viewport, never SwiftUI Text
// sized to the full report. Re-layout happens only on explicit snapshot replacement.
struct DiagnosticReportText: NSViewRepresentable {
    let utf8: Data
    final class Coordinator { var bytes: Data? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false; text.isSelectable = true; text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.autoresizingMask = [.width]; text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = text; return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let text = view.documentView as? NSTextView else { return }
        guard context.coordinator.bytes != utf8 else { return }
        context.coordinator.bytes = utf8
        let value = String(decoding: utf8, as: UTF8.self)
        if text.string != value { text.string = value; view.contentView.scroll(to: .zero) }
    }
}

struct DiagnosticReportView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DiagnosticReportModel
    init(id: UUID, store: OperationLogStore?) { _model = StateObject(wrappedValue: DiagnosticReportModel(id: id, store: store)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostic Report").font(.headline)
            if model.loading { ProgressView("Preparing report…") }
            if let snapshot = model.snapshot { DiagnosticReportText(utf8: snapshot.utf8).frame(maxWidth: .infinity, maxHeight: .infinity) }
            if model.saveFailed { Text("Report could not be saved. The snapshot remains available.").foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Refresh Report") { Task { await model.refresh() } }.disabled(model.loading || model.saving)
                Spacer()
                Button("Copy Report") { model.copy() }.disabled(model.snapshot == nil || model.loading)
                Button("Save Report…") { Task { await model.presentSavePanel() } }.disabled(model.snapshot == nil || model.saving || model.loading)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(minWidth: 640, idealWidth: 720, minHeight: 440, idealHeight: 520)
        .task { await model.refresh() }
        .onDisappear { model.close() }
    }
}
