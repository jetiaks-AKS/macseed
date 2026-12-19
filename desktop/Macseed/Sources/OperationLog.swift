import Foundation
import CryptoKit
import Darwin

// Desktop-owned projections only. This never reads Core logs or serializes CoreJSON.
enum OperationLogStatus: String, Sendable { case inactive, recording, complete, incomplete, unavailable }
enum OperationLogClient: String, Codable, Sendable {
    case gracefulStopDelivered, gracefulStopDeliveryFailed, forceStopRequested
    case eventSkipped, truncated
}

struct OperationLogFacts: Codable, Equatable, Sendable {
    var codes: [String: String] = [:]
    var counts: [String: Int] = [:]
    var flags: [String: Bool] = [:]
    var references: [String: String] = [:]

    // Admission under pressure only. Owners still have separate records.
    // A changed cause or effect within a domain deserves its own place.
    struct PriorityKey: Hashable {
        let codes: [String: String]
        let flags: [String: Bool]
        let exit: Int?
        let signal: Int?
    }
    var priorityKey: PriorityKey {
        PriorityKey(codes: codes, flags: flags, exit: counts["native_exit_code"], signal: counts["native_signal"])
    }
}

struct OperationLogRecord: Codable, Sendable {
    enum Kind: String, Codable { case header, event, client, finish }
    var schema: Int
    let kind: Kind
    let time: Date // Client receipt time, never Core observation time.
    var storageID: UUID?
    var operationID: UUID?
    var operation: CoreOperation?
    var desktopVersion: String?
    var desktopBuild: String?
    var coreVersion: String?
    var sequence: Int?
    var eventType: String?
    var client: OperationLogClient?
    var facts: OperationLogFacts?
    var evidence: [OperationLogFacts]?
    var omitted: Bool?
    var exitCode: Int32?
    var signalNumber: Int32?
    var signalled: Bool?
    var terminalValid: Bool?
    var processLaunched: Bool?
    var runtimeError: String?
    var verificationStatus: String?
    var detailStatus: String?
    var droppedEvents: Int?
    var incomplete: Bool?
    // Schema 2 only. The digest covers the exact retained bytes, never exported.
    var retainedRecords: Int?
    var integritySHA256: String?
    var losses: [String: Int]?

    init(_ kind: Kind, time: Date = Date()) { schema = 1; self.kind = kind; self.time = time }
    var failedBeforeLaunch: Bool {
        // request_too_large is emitted only by the client encoder, including in
        // older logs without explicit launch evidence. Other missing facts stay unknown.
        kind == .finish && (processLaunched == false || (processLaunched == nil && runtimeError == "request_too_large")) && terminalValid == false
            && eventType == nil && exitCode == nil && signalNumber == nil && signalled != true
            && runtimeError != nil && verificationStatus == "not_run" && detailStatus == "not_run"
    }
}

struct OperationLogRead: Sendable {
    let records: [OperationLogRecord]
    let damaged: Bool
    // Keep the parsed prefix available for inspection. A finish followed by
    // damaged bytes cannot establish the outcome of the saved operation.
    var checkedFinish: OperationLogRecord? { !damaged && records.last?.kind == .finish ? records.last : nil }
    var incomplete: Bool { damaged || records.last?.kind != .finish || records.last?.incomplete == true || records.last?.terminalValid != true }
}

struct OperationLogHistory: Sendable {
    let id: UUID
    let header: OperationLogRecord
    let finish: OperationLogRecord?
    let incomplete: Bool
    var needsInspection = false
}

struct OperationLogLimits: Sendable {
    var fileBytes = 8 * 1024 * 1024
    var recordBytes = 16 * 1024
    var operations = OperationLogHistoryLimit.standard
    var totalBytes = 256 * 1024 * 1024
    var retention: TimeInterval = 90 * 24 * 60 * 60
    var pendingBytes = 8 * 1024 * 1024
    var pendingRecords = 256
    // Reserve inside the existing file and aggregate caps. Small test stores
    // retain the original two-record minimum.
    var reserve: Int { min(4 * recordBytes, max(2 * recordBytes, min(fileBytes, totalBytes) / 2)) }
}

enum OperationLogHistoryLimit {
    static let key = "operationLogs.keepHistory"
    static let choices = [100, 250, 500]
    static let standard = 500

    static func read(_ preferences: UserDefaults) -> Int {
        // NSNumber can bridge whole-valued floats to Int. Only accept stored integers.
        guard let number = preferences.object(forKey: key) as? NSNumber,
              !CFNumberIsFloatType(number), let count = number as? Int,
              choices.contains(count) else { return standard }
        return count
    }
}

enum OperationLogLimitDecision: Equatable, Sendable {
    case saved, needsConfirmation, protectedLogs
}

// A directory snapshot holds identity, never an open descriptor per journal.
struct OperationLogFootprint: Equatable, Sendable {
    let id: UUID
    let device: dev_t
    let inode: ino_t
    let bytes: Int
    let date: Date
    let active: Bool
    let schema: Int?
    var owned: Bool { schema == 1 || schema == 2 }
    var eligible: Bool { !active && schema == 2 }
}

struct OperationLogRotation: Equatable, Sendable {
    let removals: [OperationLogFootprint]
    let remainingBytes: Int
    let fits: Bool

    // Input is sorted by header time with a deterministic UUID tie-breaker.
    // Plan the entire change first. Never purge history for an impossible reservation.
    static func plan(_ files: [OperationLogFootprint], limits: OperationLogLimits, now: Date,
                     bytes: Int = 0, creating: Bool = false, finishing: UUID? = nil) -> Self {
        var count = files.count + (creating ? 1 : 0)
        let writers = files.filter { $0.active && $0.id != finishing }.count + (creating ? 1 : 0)
        var free = limits.totalBytes - writers * limits.reserve - files.reduce(0) { $0 + $1.bytes }
        var removals = [OperationLogFootprint]()
        for file in files where file.eligible {
            if now.timeIntervalSince(file.date) > limits.retention || count > limits.operations || free < bytes {
                removals.append(file)
                free += file.bytes
                count -= 1
            }
        }
        let fits = count <= limits.operations && free >= bytes
        return Self(removals: fits ? removals : [], remainingBytes: fits ? free : 0, fits: fits)
    }
}

enum OperationLogError: Error { case unsafeStorage, storageUnavailable, invalidRecord, capacity }

struct OperationLogCursor: Sendable {
    var offset: Int64 = 0
    var device: dev_t = 0
    var inode: ino_t = 0
    var lastSequence = 0
    var headerSeen = false
    var finishSeen = false
    fileprivate var proof = OperationLogProof()
    fileprivate var tailOperation: CoreOperation?
    fileprivate(set) var tailOnly = false
}
struct OperationLogPage: Sendable {
    let header: OperationLogRecord?
    let records: [OperationLogRecord]
    let cursor: OperationLogCursor
    let atEnd: Bool
    let damaged: Bool
    let active: Bool
    let bytesRead: Int
}

// Hash exact NDJSON bytes, including the finish with its digest slot zeroed.
// This detects loss or damage, not deliberate rewriting by the same account.
private struct OperationLogProof: Sendable {
    private var hash = SHA256()
    private(set) var count = 0
    private(set) var schema: Int?
    private var operation: CoreOperation?
    private var sawEvent = false, started = false, result = false, conflict = false, omitted = false
    private var terminal: String?, terminalExit: Int32?, terminalSequence: Int?
    private var verification: String?, detail: String?
    private var verificationEntered = false
    static let placeholder = String(repeating: "0", count: 64)

    func digest(finish: Data, field: String) -> String? {
        let marker = Data(("\"integritySHA256\":\"" + field + "\"").utf8)
        guard let range = finish.range(of: marker) else { return nil }
        var copy = hash
        copy.update(data: finish[..<range.lowerBound])
        copy.update(data: Data(("\"integritySHA256\":\"" + Self.placeholder + "\"").utf8))
        copy.update(data: finish[range.upperBound...])
        copy.update(data: Data([10]))
        return copy.finalize().map { String(format: "%02x", $0) }.joined()
    }

    mutating func add(_ record: OperationLogRecord, line: Data) {
        if record.schema == 2 { hash.update(data: line); hash.update(data: Data([10])) }
        count += 1
        if record.kind == .header { schema = record.schema; operation = record.operation }
        if record.omitted == true { omitted = true }
        guard record.kind == .event, let type = record.eventType else { return }
        sawEvent = true
        if terminal != nil { conflict = true }
        if type == "started" {
            if started || result { conflict = true }
            started = true
        }
        if type == "result" {
            if result { conflict = true }
            result = true
        }
        if ["failed", "cancelled", "completed"].contains(type) {
            terminal = type; terminalSequence = record.sequence
            let cancelled = type == "cancelled" || (type == "failed" && ["cancelled", "secure_cancelled"].contains(record.facts?.codes["code"] ?? ""))
            terminalExit = cancelled ? 130 : type == "completed" ? 0 : 2
            if type == "completed" && !result { conflict = true }
            if result && operation?.acceptsResult(before: type, cancelled: cancelled) != true { conflict = true }
        }
        if type == "result" || terminal != nil {
            for facts in record.evidence ?? [] {
                guard let status = facts.codes["status"] else { continue }
                switch facts.codes["section"] {
                case "verification": verification = status
                case "verification_details", "records": detail = status
                default: break
                }
            }
        }
    }

    func consistent(_ record: OperationLogRecord, sequence: Int? = nil) -> Bool {
        guard !conflict, let terminal, terminal == record.eventType,
              sequence == nil || sequence == terminalSequence,
              started || terminal == "failed", record.signalled != true, record.signalNumber == nil,
              record.exitCode == terminalExit, record.processLaunched != false else { return false }
        return true
    }

    mutating func accept(_ record: inout OperationLogRecord, line: Data) -> Bool {
        guard schema == nil || record.schema == schema else { return false }
        if record.facts?.codes["status"] == "reviewed", operation != .sshRestoreReview { return false }
        guard record.kind == .finish else {
            add(record, line: line)
            // Older workers could retain the startup default after reporting
            // a real predicate. Check the original bytes and status above.
            // Normalize only the read projection, never the saved journal.
            guard operation == .restoreExecute, record.kind == .event else { return true }
            func ordinary(_ facts: OperationLogFacts) -> Bool {
                guard let predicate = facts.codes["predicate"], facts.codes["domain"] != nil,
                      facts.codes["conformity"] != nil else { return false }
                return predicate != "identity_set_matches_package"
            }
            if (record.eventType == "verification_record" && record.facts.map(ordinary) == true) ||
                record.evidence?.contains(where: { $0.codes["section"] == "verification_records" && ordinary($0) }) == true {
                verificationEntered = true
            }
            if verificationEntered, var facts = record.evidence {
                for index in facts.indices where facts[index].codes["status"] == "not_run" {
                    switch facts[index].codes["section"] {
                    case "verification": facts[index].codes["status"] = "unavailable"
                    case "verification_details": facts[index].codes["status"] = "partial"
                    default: continue
                    }
                    record.omitted = true
                }
                record.evidence = facts
            }
            return true
        }
        if sawEvent && (record.processLaunched == false || record.failedBeforeLaunch) { return false }
        if record.signalled == true {
            guard record.exitCode == nil, let signal = record.signalNumber, (1..<NSIG).contains(signal),
                  record.terminalValid == false else { return false }
        } else if record.signalNumber != nil || record.exitCode.map({ !(0...255).contains($0) }) == true {
            return false
        }
        if record.schema == 2 {
            guard record.retainedRecords == count, let field = record.integritySHA256,
                  digest(finish: line, field: field) == field,
                  !omitted || record.incomplete == true,
                  record.terminalValid != true || consistent(record),
                  record.terminalValid != true || record.runtimeError != "invalid_lifecycle" else { return false }
            if record.incomplete != true {
                guard verification == nil || record.verificationStatus == verification,
                      detail == nil || record.detailStatus == detail else { return false }
            }
        } else {
            // Schema 1 synthesized not_run when projection failed. Retain actual
            // launch rejection and explicit statuses, not that fallback.
            if !record.failedBeforeLaunch {
                if record.verificationStatus == "not_run" && verification != "not_run" { record.verificationStatus = nil }
                if record.detailStatus == "not_run" && detail != "not_run" { record.detailStatus = nil }
            }
            if record.terminalValid == true && !consistent(record) {
                record.incomplete = true
                // A missing event is possible in historical lossy journals. A
                // conflicting retained terminal invalidates the process claim.
                let plausible: Bool
                switch record.eventType {
                case "completed": plausible = record.exitCode == 0
                case "cancelled": plausible = record.exitCode == 130
                case "failed": plausible = record.exitCode == 2 || record.exitCode == 130
                default: plausible = false
                }
                if !plausible || conflict || (terminal != nil && (terminal != record.eventType || record.exitCode != terminalExit)) {
                    record.terminalValid = false
                }
            }
            if omitted || (record.droppedEvents ?? 0) > 0 { record.incomplete = true }
        }
        if verificationEntered && record.verificationStatus == "not_run" {
            record.verificationStatus = "unavailable"
            if record.detailStatus == "not_run" { record.detailStatus = "partial" }
            record.incomplete = true
        }
        return true
    }
}

struct OperationLogSanitizer {
    private let salt = UUID().uuidString
    private let reviewID: String?
    private let preview: (operation: String, plan: String, components: [String: String])?
    private static let components = ["bundle", "stage", "selection", "parameters", "plan", "readiness", "modules",
                                     "ssh_observation", "ssh_control_directories", "workspace_observation", "git_ssh_observation",
                                     "shell_observation", "settings_observation", "git_observation", "operation_predecessor",
                                     "cask_predecessor", "ssh_approvals", "secure_destinations", "ssh_identity_dependencies"]

    init(request: CoreRequest? = nil) {
        reviewID = request?.command.operation == .sshRestoreReview ? request?.operationID : nil
        if let request, case .restoreExecute(_, _, _, let plan, _, _) = request.command,
           let components = request.expectedPlanComponents {
            preview = (request.operationID, plan, components)
        } else { preview = nil }
    }

    private func planChanges(_ validation: [String: CoreJSON], operation: String) -> [String: Bool] {
        func valid(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard let preview, operation == preview.operation, valid(preview.plan),
              validation["expected_id"]?.string == preview.plan, validation["check"]?.string == "prepared_plan_id",
              let after = validation["components"]?.object else { return [:] }
        var changes: [String: Bool] = [:]
        for key in Self.components {
            if let original = preview.components[key], let fresh = after[key]?.string, valid(original), valid(fresh) {
                changes["changed_" + key] = original != fresh
            }
        }
        return changes
    }

    // Operation-local, salted record references -> closed context only. Never persisted.
    // Match Core's 8,192-record reporting bound; an empty domain marks ambiguity.
    private struct Owner: Equatable {
        let domain: String
        let item: String?
        let predicate: String?
        let action: String?
    }
    private var owners: [String: Owner] = [:]
    private(set) var verificationStatus: String?
    private(set) var detailStatus: String?
    private(set) var projectionTruncated = false
    static let events: Set<String> = ["started", "phase_started", "phase_completed", "capture_category", "secure_packaging",
        "secure_publication_started", "secure_challenge_waiting", "secure_retry_required", "ssh_identity_dependencies",
        "execution_event", "operation_record", "verification_record", "coverage_record",
        "diagnostic_record", "result", "completed", "failed", "cancelled", "secret_required", "secret_accepted"]
    // Closed vocabularies: a token-shaped arbitrary string is still private data.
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
    static let derivedCounts: Set<String> = ["planned_count", "manual_count", "auxiliary_count", "executed_count", "failed_count", "operation_record_count"]
    static let countKeys: Set<String> = ["attempt", "selected_item_index", "duration_ms", "native_exit_code", "native_signal", "warning_count", "error_count", "verified_count", "mismatch_count", "unverified_count", "unsupported_count", "unresolved_count",
        "selected_count", "selected_domains", "selected_items", "secure_identity_count", "matching", "missing", "differing", "unverified", "unsupported", "unresolved", "extra", "unknown_difference"]
    private static let comparisonFlags = Set(components.map { "changed_" + $0 })
    static let flagKeys: Set<String> = ["technical_log_unavailable", "observation_truncated", "observation_damaged",
        "eligible_at_inspection", "stage_changed_after_prepare", "bundle_changed_after_prepare", "publication_started", "changed",
        "directory_created", "backup_published", "target_published", "postcheck_failed", "cleanup_failed",
        "quiescent", "read_only", "publication_occurred", "target_mutation_may_have_started", "unknown_consequences", "independent_work_completed", "also_incomplete", "ready", "authorization_required"]

    static func version(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 32,
              value.range(of: "^[0-9]+(\\.[0-9]+){0,3}$", options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func validCount(_ key: String, _ number: Int) -> Bool {
        switch key {
        case "attempt": return (1...3).contains(number)
        case "selected_item_index": return (1...1_000_000_000).contains(number)
        default: return (countKeys.contains(key) || derivedCounts.contains(key)) && (0...1_000_000_000).contains(number)
        }
    }

    private func project(_ data: [String: CoreJSON], omitted: inout Bool) -> OperationLogFacts {
        var facts = OperationLogFacts()
        for (key, allowed) in Self.vocabularies {
            guard let value = data[key], value != .null else { continue }
            if let text = value.string, text.utf8.count <= 64, allowed.contains(text) { facts.codes[key] = text }
            else { omitted = true }
        }
        for key in ["code", "reason"] {
            guard let value = data[key], value != .null else { continue }
            if let text = value.string, text.utf8.count <= 64, Self.reasons.contains(text) { facts.codes[key] = text }
            else { omitted = true }
        }
        for key in Self.countKeys {
            guard let value = data[key] else { continue }
            if let number = value.integer, Self.validCount(key, number) { facts.counts[key] = number }
            else { omitted = true }
        }
        for key in Self.flagKeys {
            guard let value = data[key] else { continue }
            if let flag = value.boolean { facts.flags[key] = flag } else { omitted = true }
        }
        for key in ["item_id", "record_id"] {
            guard let value = data[key], value != .null else { continue }
            if let text = value.string, !text.isEmpty, text.utf8.count <= 1024 {
                // Per-operation random salt is never persisted. No identity map exists.
                let digest = SHA256.hash(data: Data((salt + key + text).utf8))
                facts.references[key] = "anon-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
            } else { omitted = true }
        }
        return facts
    }

    private mutating func rememberOwner(_ facts: OperationLogFacts, omitted: inout Bool) {
        guard let reference = facts.references["record_id"] else { return }
        let owner = Owner(domain: facts.codes["domain"] ?? "", item: facts.references["item_id"],
                          predicate: facts.codes["predicate"], action: facts.codes["action"])
        if let previous = owners[reference] {
            if previous != owner {
                owners[reference] = Owner(domain: "", item: nil, predicate: nil, action: nil)
                omitted = true
            }
        } else if owners.count < 8192 {
            owners[reference] = owner
        } else { omitted = true }
    }

    private func diagnosticContext(_ facts: OperationLogFacts) -> OperationLogFacts {
        var result = facts
        if let reference = result.references["record_id"], let owner = owners[reference], !owner.domain.isEmpty,
           result.codes["domain"] == nil || result.codes["domain"] == owner.domain {
            result.codes["domain"] = owner.domain
            if result.codes["predicate"] == nil { result.codes["predicate"] = owner.predicate }
            if result.codes["action"] == nil { result.codes["action"] = owner.action }
        }
        return result
    }

    fileprivate static func evidencePriority(_ facts: OperationLogFacts) -> Int {
        if facts.codes["failure_class"] != nil || ["unknown", "failed"].contains(facts.codes["effect_status"] ?? "") ||
            facts.codes["recovery_reason"] != nil || facts.codes["outcome"] == "failure" ||
            facts.flags["unknown_consequences"] == true { return 0 }
        if ["diagnostics", "observation_diagnostics"].contains(facts.codes["section"] ?? "") { return 1 }
        if facts.codes["severity"] == "error" || facts.codes["effect_status"] != nil ||
            ["failed", "blocked", "conflict"].contains(facts.codes["state"] ?? "") ||
            ["blocked", "conflict"].contains(facts.codes["disposition"] ?? "") { return 1 }
        if facts.codes["code"] != nil || facts.codes["reason"].map({ !["ready", "match", "not_selected"].contains($0) }) == true ||
            facts.codes.contains(where: { key, value in
                ["severity", "state", "outcome", "conformity", "support", "disposition", "status", "comparison_kind"].contains(key) &&
                ["error", "failure", "failed", "blocked", "conflict", "warning", "unverified", "unsupported", "unresolved", "unknown", "unknown_difference", "mismatch", "missing", "differing", "observation_error", "external_action_required"].contains(value)
            }) { return 2 }
        return 3
    }

    mutating func event(_ event: CoreEvent, at time: Date) -> OperationLogRecord {
        projectionTruncated = false
        guard Self.events.contains(event.type), event.sequence > 0 else {
            var record = OperationLogRecord(.client, time: time); record.client = .eventSkipped; record.omitted = true
            return record
        }
        var record = OperationLogRecord(.event, time: time)
        record.sequence = event.sequence; record.eventType = event.type
        var omitted = false
        // Arrays are scanned only at known positions in the projection, never
        // by recursively copying a whole result. Match Core's record bound.
        func bounded(_ rows: [CoreJSON]) -> ArraySlice<CoreJSON> {
            if rows.count > 8192 { projectionTruncated = true; omitted = true }
            return rows.prefix(8192)
        }
        var data = event.data ?? [:]
        if event.type == "secure_challenge_waiting" || event.type == "secure_retry_required" {
            // This channel carries progress only. Never project a challenge body, identity or response.
            let attempt = data["attempt"]?.integer
            if data["kind"]?.string == nil || attempt == nil || (event.type == "secure_retry_required" && attempt == 1) {
                omitted = true
            }
            data = ["challenge_kind": data["kind"] ?? .null, "attempt": data["attempt"] ?? .null]
        }
        if data["phase"] == nil { data["phase"] = event.fields["phase"] }
        let reviewed = reviewID == event.operationID && event.type == "result" && data["status"]?.string == "reviewed"
        if reviewed { data.removeValue(forKey: "status") }
        var root = project(data, omitted: &omitted)
        if reviewed { root.codes["status"] = "reviewed" }
        let verification = data["verification"]?.object
        let containers = [data, verification?["details"]?.object ?? [:], data["records"]?.object ?? [:], data["readiness"]?.object ?? [:]]
        if ["operation_record", "verification_record", "coverage_record"].contains(event.type) {
            rememberOwner(root, omitted: &omitted)
        }
        // Resolve ownership before selection: the owner may be omitted by the cap,
        // or follow a diagnostic in the result payload. Never infer from row order.
        for container in containers {
            for key in ["operation_records", "verification_records", "coverage_records"] {
                guard case .array(let rows) = container[key] else { continue }
                for row in bounded(rows) {
                    if let object = row.object {
                        let facts = project(object, omitted: &omitted)
                        rememberOwner(facts, omitted: &omitted)
                    }
                }
            }
        }
        if event.type == "diagnostic_record" { root = diagnosticContext(root) }
        var evidence: [(priority: Int, facts: OperationLogFacts)] = []
        func retain(_ facts: OperationLogFacts, priority: Int) {
            // Stable within each priority, bounded even for a large result payload.
            // Summaries, recovery barriers and primary causes outrank routine
            // rows. Give a newly represented failed domain a place even when
            // the first domain alone exceeds the cap.
            if evidence.count == 20 && priority <= 1, let domain = facts.codes["domain"],
               !evidence.contains(where: { $0.facts.priorityKey == facts.priorityKey }),
               let victim = evidence.indices.reversed().first(where: { i in
                   guard evidence[i].priority >= priority, let old = evidence[i].facts.codes["domain"] else { return false }
                   return evidence[..<i].contains { $0.facts.priorityKey == evidence[i].facts.priorityKey } ||
                       (!evidence.contains { $0.facts.codes["domain"] == domain } &&
                        evidence[..<i].contains { $0.facts.codes["domain"] == old })
               }) {
                evidence.remove(at: victim); projectionTruncated = true; omitted = true
            }
            let index = evidence.firstIndex { $0.priority > priority } ?? evidence.count
            if evidence.count == 20 {
                projectionTruncated = true; omitted = true
                guard index < 20 else { return }
                evidence.removeLast()
            }
            evidence.insert((priority, facts), at: index)
        }
        // Project each nested cause under its own section. In particular a PKG
        // predicate cannot replace the terminal code or identify a receipt.
        func detail(_ section: String, _ object: [String: CoreJSON], _ keys: [String: String], priority: Int = 0) {
            var input: [String: CoreJSON] = [:]
            for (source, destination) in keys { input[destination] = object[source] }
            var facts = project(input, omitted: &omitted)
            guard !facts.codes.isEmpty || !facts.flags.isEmpty else { omitted = true; return }
            facts.codes["section"] = section
            retain(facts, priority: priority)
        }
        if let diagnostic = data["diagnostic"] {
            if let object = diagnostic.object {
                detail("diagnostic", object, ["stage": "stage", "reason": "reason", "predicate": "predicate",
                                               "primitive": "primitive", "condition": "condition"])
            } else { omitted = true }
        }
        if let validation = data["plan_validation"] {
            if let object = validation.object {
                var input: [String: CoreJSON] = ["freshness_check": object["check"] ?? .null]
                for key in ["stage_changed_after_prepare", "bundle_changed_after_prepare"] { input[key] = object[key] }
                var facts = project(input, omitted: &omitted)
                if event.type == "failed", data["code"]?.string == "stale_plan" {
                    facts.flags.merge(planChanges(object, operation: event.operationID)) { _, measured in measured }
                }
                if facts.codes.isEmpty && facts.flags.isEmpty { omitted = true }
                else {
                    facts.codes["section"] = "plan_validation"
                    retain(facts, priority: 0)
                }
            } else { omitted = true }
        }
        if let secure = data["secure_identities"]?.object {
            detail("secure_identities", secure, ["status": "status", "reason": "reason"], priority: 2)
        }
        if case .array(let scripts) = data["scripts"] {
            for script in bounded(scripts) {
                guard let object = script.object else { omitted = true; continue }
                detail("scripts", object, ["status": "script_status", "reason": "reason"],
                       priority: object["status"]?.string == "qualified" ? 3 : 1)
            }
        }
        if case .array(let extras) = data["extra"]?.object?["domains"] {
            for extra in bounded(extras) {
                guard let object = extra.object else { omitted = true; continue }
                detail("extra_domains", object, ["domain": "domain", "status": "status", "reason": "reason"], priority: 2)
            }
        }
        if let readiness = data["readiness"]?.object {
            if let recovery = readiness["operation_recovery"] {
                if let object = recovery.object {
                    detail("operation_recovery", object, ["reason": "recovery_reason", "eligible": "eligible_at_inspection"])
                } else { omitted = true }
            }
            if let reconciliation = readiness["cask_resource_reconciliation"] {
                if let object = reconciliation.object {
                    detail("cask_resource_reconciliation", object, ["state": "resource_state", "reason": "recovery_reason"])
                } else { omitted = true }
            }
        }
        // These two sets are independent. Never pair a finding with an adjacent reason.
        if let dependencies = event.type == "ssh_identity_dependencies" ? data :
            data["ssh_identity_dependencies"]?.object ?? data["ssh_resolution"]?.object?["dependencies"]?.object {
            for (source, destination) in [("findings", "dependency_status"), ("reasons", "dependency_reason")] {
                guard let field = dependencies[source] else { continue }
                guard case .array(let values) = field else { omitted = true; continue }
                for value in bounded(values) {
                    detail("ssh_identity_dependencies", [source: value], [source: destination], priority: 2)
                }
            }
        }
        // Preserve the first failing layer even when a large item inventory fills
        // the existing bounded result projection. No raw process text is read.
        if let observations = data["observation_diagnostics"] {
            if case .array(let rows) = observations {
                var accepted = 0
                for row in bounded(rows) {
                    guard accepted < 8 else { root.flags["observation_truncated"] = true; omitted = true; break }
                    guard let object = row.object else { root.flags["observation_damaged"] = true; omitted = true; continue }
                    var lost = false
                    var facts = project(object, omitted: &lost)
                    if lost || facts.codes["reason"] == nil { root.flags["observation_damaged"] = true; omitted = true }
                    guard facts.codes["reason"] != nil else { continue }
                    facts.codes["section"] = "observation_diagnostics"
                    retain(facts, priority: Self.evidencePriority(facts))
                    accepted += 1
                }
            } else { root.flags["observation_damaged"] = true; omitted = true }
        }
        if root.codes["observation_status"] != nil || root.flags["observation_damaged"] == true ||
            root.flags["observation_truncated"] == true { omitted = true }
        record.facts = root
        if event.type == "verification_record" {
            // A package receipt can precede Bootstrap. It cannot say whether
            // Global Verification ran.
            detailStatus = detailStatus ?? "partial"
        }
        let terminalPayload = event.type == "result" || event.isTerminal
        if terminalPayload, let value = data["verification"], value != .null {
            let raw = verification?["status"]?.string
            verificationStatus = Self.verificationStates.contains(raw ?? "") ? raw : "invalid"
            if verificationStatus == "invalid" {
                omitted = true
                if verification == nil {
                    retain(OperationLogFacts(codes: ["section": "verification", "status": "invalid"]), priority: -2)
                }
            }
        }
        if terminalPayload, let value = verification?["details"] ?? data["records"], value != .null {
            let raw = value.object?["status"]?.string
            detailStatus = Self.detailStates.contains(raw ?? "") ? raw : "invalid"
            if detailStatus == "invalid" {
                omitted = true
                if value.object == nil {
                    retain(OperationLogFacts(codes: ["section": "verification_details", "status": "invalid"]), priority: -2)
                }
            }
        }
        // Count only a complete producer array. Never reconstruct a total from
        // the retained subset, never add package receipts to per-key evidence.
        func totals(_ rows: [CoreJSON], plan: Bool) {
            guard rows.count <= 8192 else { omitted = true; return }
            var manual = 0, auxiliary = 0, primary = 0, failed = 0
            var package: String?, bootstrapImport: String?
            for value in rows {
                guard let row = value.object, let action = row["action"]?.string,
                      let domain = row["domain"]?.string, Self.vocabularies["domain"]!.contains(domain),
                      Self.vocabularies["action"]!.contains(action),
                      let disposition = row[plan ? "disposition" : "outcome"]?.string,
                      Self.vocabularies[plan ? "disposition" : "outcome"]!.contains(disposition) else {
                    omitted = true; return
                }
                if domain == "orchestration" { continue }
                // Restore merges one importer receipt with Bootstrap's view of
                // that same selected set. Preserve both owners in the evidence.
                // Never group arbitrary actions by text, item or outcome.
                if !plan, domain == "secure-ssh-identities", ["validate_and_import", "import"].contains(action) {
                    if action == "validate_and_import" {
                        guard package == nil, row["record_id"]?.string == "o:secure:0",
                              row["item_id"]?.string == "encrypted_identity_set",
                              row["effect_scope"]?.string == "secure_import" else { omitted = true; return }
                        package = disposition
                    } else {
                        guard bootstrapImport == nil, row["item_id"]?.string == "secure-selection",
                              row["record_id"]?.string?.range(of: "^o:[0-9]+$", options: .regularExpression) != nil
                        else { omitted = true; return }
                        bootstrapImport = disposition
                    }
                    if let package, let bootstrapImport {
                        guard package == bootstrapImport else { omitted = true; return }
                        continue
                    }
                }
                if domain == "app-store" && row["reason"]?.string == "manual_installation_required" { manual += 1 }
                else if action == "restart_process" {
                    if !plan || disposition == "planned" { auxiliary += 1 }
                } else if disposition == (plan ? "planned" : "success") { primary += 1 }
                else if !plan && disposition == "failure" { failed += 1 }
            }
            var counts = ["manual_count": manual, "auxiliary_count": auxiliary, plan ? "planned_count" : "executed_count": primary]
            if !plan {
                counts["failed_count"] = failed
                counts["operation_record_count"] = rows.count
            }
            let facts = OperationLogFacts(codes: ["section": plan ? "plan" : "operation_records"], counts: counts)
            retain(facts, priority: -1)
        }
        if event.type == "result", case .array(let plan) = data["plan"] { totals(plan, plan: true) }
        if terminalPayload, let details = verification?["details"]?.object,
           details["status"]?.string == "complete", case .array(let operations) = details["operation_records"] {
            totals(operations, plan: false)
        }
        let summaries = [("summary", data["summary"]?.object), ("verification", verification), ("comparison", data["comparison"]?.object),
                         ("verification_details", verification?["details"]?.object), ("records", data["records"]?.object), ("readiness", data["readiness"]?.object)]
        for (section, object) in summaries {
            if let object {
                var facts = project(object, omitted: &omitted)
                if section == "verification", terminalPayload { facts.codes["status"] = verificationStatus }
                if ["verification_details", "records"].contains(section), terminalPayload { facts.codes["status"] = detailStatus }
                facts.codes["section"] = section; retain(facts, priority: -2)
            }
            if let counts = object?["counts"]?.object {
                var facts = project(counts, omitted: &omitted); facts.codes["section"] = section; retain(facts, priority: -2)
            }
        }
        for container in containers {
            for key in ["operation_records", "verification_records", "coverage_records", "diagnostics", "module_outcomes", "operation_failures", "conditions", "inventory", "comparison_records", "plan", "external_tools"] {
                guard let value = container[key] else { continue }
                guard case .array(let rows) = value else { omitted = true; continue }
                for row in bounded(rows) {
                    if let object = row.object {
                        var facts = project(object, omitted: &omitted)
                        if let diagnostic = object["diagnostic"]?.object {
                            let detail = project(diagnostic, omitted: &omitted)
                            for field in ["primitive", "condition"] { facts.codes[field] = detail.codes[field] }
                        }
                        if key == "diagnostics" { facts = diagnosticContext(facts) }
                        facts.codes["section"] = key; retain(facts, priority: Self.evidencePriority(facts))
                    } else { omitted = true }
                }
            }
        }
        record.evidence = evidence.isEmpty ? nil : evidence.map(\.facts)
        record.omitted = omitted
        return record
    }

    static func runtimeCode(_ error: CoreRuntimeError?) -> String? {
        guard let error else { return nil }
        switch error {
        case .coreFailure(let code): return reasons.contains(code) ? code : "redacted"
        case .runtimeUnavailable: return "runtime_unavailable"
        case .invalidRuntimeConfiguration: return "invalid_runtime_configuration"
        case .pythonUnavailable: return "python_unavailable"
        case .writableCoreRequired: return "writable_core_required"
        case .invalidRequest: return "invalid_request"
        case .requestTooLarge: return "request_too_large"
        case .secureBridgeUnavailable: return "secure_bridge_unavailable"
        case .secureChannelInvalid: return "secure_input_invalid"
        case .secureChannelTimeout: return "secure_timeout"
        case .secureChannelDisconnected: return "incomplete_stream"
        case .launchFailed: return "launch_failed"
        case .ioFailed: return "io_failed"
        case .malformedEvent: return "malformed_event"
        case .incompatibleProtocol: return "incompatible_protocol"
        case .operationMismatch: return "operation_mismatch"
        case .sequenceOrder: return "sequence_order"
        case .invalidLifecycle: return "invalid_lifecycle"
        case .eventTooLarge: return "event_too_large"
        case .incompleteStream: return "incomplete_stream"
        case .missingTerminal: return "missing_terminal"
        case .exitMismatch: return "exit_mismatch"
        case .interrupted: return "interrupted"
        }
    }

    static let verificationStates: Set<String> = ["not_run", "not_applicable", "complete", "incomplete", "partial", "invalid", "unavailable"]
    static let detailStates = verificationStates.union(["truncated"])
    static let lossKeys: Set<String> = ["dropped", "unsupported", "malformed", "truncated", "omitted"]

    static func valid(_ record: OperationLogRecord) -> Bool {
        guard (record.schema == 1 || record.schema == 2), record.time.timeIntervalSince1970.isFinite,
              record.evidence?.count ?? 0 <= 20,
              record.droppedEvents == nil || record.droppedEvents! >= 0 else { return false }
        if record.schema == 2 {
            if record.kind != .header && (record.storageID != nil || record.operationID != nil || record.operation != nil ||
                record.desktopVersion != nil || record.desktopBuild != nil || record.coreVersion != nil) { return false }
            if record.kind != .finish && (record.exitCode != nil || record.signalNumber != nil || record.signalled != nil ||
                record.terminalValid != nil || record.incomplete != nil || record.runtimeError != nil ||
                record.verificationStatus != nil || record.detailStatus != nil || record.droppedEvents != nil) { return false }
            if record.kind != .event && (record.facts != nil || record.evidence != nil) { return false }
            if record.kind != .client && record.client != nil { return false }
            if record.kind != .event && record.kind != .finish && record.eventType != nil { return false }
        }
        if record.schema == 2 && record.kind == .finish {
            guard let count = record.retainedRecords, (1...1_000_000).contains(count),
                  let digest = record.integritySHA256, digest.utf8.count == 64,
                  digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  let losses = record.losses, losses.allSatisfy({ lossKeys.contains($0.key) && (1...1_000_000_000).contains($0.value) }),
                  record.droppedEvents == (losses["dropped"] ?? 0),
                  (losses.isEmpty && record.terminalValid == true) || record.incomplete == true,
                  record.verificationStatus.map(verificationStates.contains) ?? true,
                  record.detailStatus.map(detailStates.contains) ?? true else { return false }
        } else if record.retainedRecords != nil || record.integritySHA256 != nil || record.losses != nil { return false }
        if record.processLaunched != nil && record.kind != .finish { return false }
        if record.processLaunched == false && (record.terminalValid != false || record.eventType != nil
            || record.exitCode != nil || record.signalNumber != nil || record.signalled == true
            || record.verificationStatus != "not_run" || record.detailStatus != "not_run") { return false }
        let runtimeCodes: Set<String> = ["runtime_unavailable", "invalid_runtime_configuration", "python_unavailable", "writable_core_required", "request_too_large", "launch_failed", "io_failed", "malformed_event", "incompatible_protocol", "operation_mismatch", "sequence_order", "invalid_lifecycle", "event_too_large", "incomplete_stream", "missing_terminal", "exit_mismatch", "interrupted"]
        guard record.runtimeError == nil || reasons.contains(record.runtimeError!) || runtimeCodes.contains(record.runtimeError!) else { return false }
        guard record.evidence?.contains(where: { $0.codes["status"] == "reviewed" }) != true else { return false }
        for facts in [record.facts].compactMap({ $0 }) + (record.evidence ?? []) {
            for (key, value) in facts.codes {
                if key == "status", value == "reviewed", record.schema == 2, record.kind == .event,
                   record.eventType == "result", facts.codes["section"] == nil, record.facts == facts { continue }
                guard value.utf8.count <= 64,
                      (vocabularies[key]?.contains(value) == true || (["code", "reason"].contains(key) && reasons.contains(value))) else { return false }
            }
            guard facts.counts.allSatisfy({ validCount($0.key, $0.value) }),
                  facts.flags.keys.allSatisfy({ flagKeys.contains($0) ||
                      (facts.codes["section"] == "plan_validation" && comparisonFlags.contains($0)) }),
                  facts.references.allSatisfy({ ["item_id", "record_id"].contains($0.key) && $0.value.range(of: "^anon-[0-9a-f]{24}$", options: .regularExpression) != nil }) else { return false }
        }
        guard [record.desktopVersion, record.desktopBuild, record.coreVersion].allSatisfy({ $0 == nil || version($0) != nil }),
              record.eventType == nil || events.contains(record.eventType!),
              [record.verificationStatus, record.detailStatus].allSatisfy({ $0 == nil || vocabularies["status"]!.contains($0!) }) else { return false }
        switch record.kind {
        case .header: return record.storageID != nil && record.operation != nil && record.sequence == nil
        case .event: return events.contains(record.eventType ?? "") && (record.sequence ?? 0) > 0
        case .client: return record.client != nil && record.sequence == nil
        case .finish: return record.terminalValid != nil && record.incomplete != nil && record.sequence == nil
        }
    }
}

// All filesystem work is serialized off MainActor; ingress is bounded before enqueue.
final class OperationLogStore: @unchecked Sendable {
    #if MACSEED_TESTS
    // Fail closed on accidental shared access. Tests that record logs inject a fixture directory.
    static let shared = OperationLogStore(directory: URL(fileURLWithPath: "/dev/null"))
    #else
    static let shared = OperationLogStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("org.macseed.desktop/Operations", isDirectory: true) ?? URL(fileURLWithPath: "/dev/null"),
        historyPreferences: .standard)
    #endif
    let directory: URL
    let limits: OperationLogLimits
    private let historyPreferences: UserDefaults?
    fileprivate let queue = DispatchQueue(label: "org.macseed.desktop.operations", qos: .utility)
    fileprivate let beforeFinish: @Sendable () -> Void
    fileprivate let syncFinishBody: @Sendable (Int32) -> Int32
    fileprivate let now: @Sendable () -> Date
    private var directoryFD: Int32 = -1
    private var lockFD: Int32 = -1

    init(directory: URL, limits: OperationLogLimits = OperationLogLimits(),
         historyPreferences: UserDefaults? = nil,
         beforeFinish: @escaping @Sendable () -> Void = {},
         syncFinishBody: @escaping @Sendable (Int32) -> Int32 = { Darwin.fsync($0) },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.historyPreferences = historyPreferences
        self.limits = limits; self.now = now; self.beforeFinish = beforeFinish; self.syncFinishBody = syncFinishBody
    }
    deinit { if lockFD >= 0 { Darwin.close(lockFD) }; if directoryFD >= 0 { Darwin.close(directoryFD) } }

    func begin(_ request: CoreRequest, coreVersion: String?, onStatus: @escaping @Sendable (OperationLogStatus) -> Void = { _ in }) -> OperationLogSession {
        let session = OperationLogSession(store: self, request: request, coreVersion: coreVersion, onStatus: onStatus)
        queue.async { session.open() }
        return session
    }

    // A held descriptor can outlive the configured path. Never recreate a
    // missing component or adopt a replacement after binding this store.
    private func openDirectory(create: Bool) throws -> Int32 {
        guard directory.path.hasPrefix("/"), !directory.path.contains("\0"), limits.recordBytes >= 1024,
              limits.recordBytes <= 16 * 1024, limits.fileBytes > limits.reserve, limits.operations > 0,
              limits.operations <= 500, limits.fileBytes <= 8 * 1024 * 1024,
              limits.totalBytes > 0, limits.totalBytes <= 256 * 1024 * 1024,
              limits.retention.isFinite, limits.retention >= 0, limits.retention <= 90 * 86400 else { throw OperationLogError.unsafeStorage }
        var fd = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw OperationLogError.storageUnavailable }
        defer { if fd >= 0 { Darwin.close(fd) } }
        for component in directory.path.split(separator: "/") {
            let name = String(component)
            guard name != ".", name != ".." else { throw OperationLogError.unsafeStorage }
            var next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if create && next < 0 && errno == ENOENT {
                if mkdirat(fd, name, 0o700) != 0 && errno != EEXIST { throw OperationLogError.storageUnavailable }
                next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard next >= 0 else { throw OperationLogError.unsafeStorage }
            Darwin.close(fd); fd = next
            var attributes = stat()
            guard fstat(fd, &attributes) == 0, attributes.st_uid == getuid() || attributes.st_uid == 0 else { throw OperationLogError.unsafeStorage }
        }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_uid == getuid(), attributes.st_mode & 0o777 == 0o700 else { throw OperationLogError.unsafeStorage }
        let result = fd
        fd = -1
        return result
    }

    private func checkDirectory() throws {
        let visible = try openDirectory(create: false)
        defer { Darwin.close(visible) }
        var held = stat(), named = stat()
        guard fstat(directoryFD, &held) == 0, fstat(visible, &named) == 0,
              held.st_dev == named.st_dev, held.st_ino == named.st_ino else { throw OperationLogError.unsafeStorage }
    }

    private func prepare() throws {
        if directoryFD >= 0 {
            try checkDirectory()
            var lockAttributes = stat(), namedLock = stat()
            guard fstat(lockFD, &lockAttributes) == 0,
                  fstatat(directoryFD, ".store-lock", &namedLock, AT_SYMLINK_NOFOLLOW) == 0,
                  namedLock.st_ino == lockAttributes.st_ino, namedLock.st_dev == lockAttributes.st_dev else { throw OperationLogError.unsafeStorage }
            try checkFile(lockFD)
            return
        }
        var fd = try openDirectory(create: true)
        defer { if fd >= 0 { Darwin.close(fd) } }
        let lock = openat(fd, ".store-lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw OperationLogError.unsafeStorage }
        do { try checkFile(lock) } catch { Darwin.close(lock); throw error }
        directoryFD = fd; lockFD = lock; fd = -1
    }

    private func safeFile(_ attributes: stat) -> Bool {
        attributes.st_mode & S_IFMT == S_IFREG && attributes.st_uid == getuid() &&
            attributes.st_nlink == 1 && attributes.st_mode & 0o777 == 0o600
    }
    func checkFile(_ fd: Int32) throws {
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, safeFile(attributes) else { throw OperationLogError.unsafeStorage }
    }
    fileprivate func locked<T>(_ body: () throws -> T) throws -> T {
        try prepare()
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { throw OperationLogError.storageUnavailable }
        defer { flock(lockFD, LOCK_UN) }
        let result = try body()
        try checkDirectory()
        return result
    }
    fileprivate func create(_ id: UUID) throws -> Int32 {
        let fd = openat(directoryFD, id.uuidString + ".jsonl", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw OperationLogError.storageUnavailable }
        do {
            try checkFile(fd)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw OperationLogError.storageUnavailable }
            return fd
        } catch { Darwin.close(fd); throw error }
    }
    fileprivate func attached(_ fd: Int32, id: UUID) throws {
        try checkDirectory()
        try checkFile(fd)
        var current = stat(), named = stat()
        guard fstat(fd, &current) == 0,
              fstatat(directoryFD, id.uuidString + ".jsonl", &named, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_ino == named.st_ino, current.st_dev == named.st_dev else { throw OperationLogError.unsafeStorage }
    }

    private typealias Entry = OperationLogFootprint

    // The append path reuses header metadata only for unchanged files.
    // Always read headers anew for removal, preference checks and history scans.
    private struct HeaderStamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let sec: Int
        let nsec: Int
        init(_ value: stat) {
            device = value.st_dev; inode = value.st_ino; size = value.st_size
            sec = Int(value.st_ctimespec.tv_sec); nsec = Int(value.st_ctimespec.tv_nsec)
        }
    }
    private var headerCache: [UUID: (stamp: HeaderStamp, date: Date, schema: Int)] = [:]

    private func withJournal<T>(_ id: UUID, reuse: Bool = false, _ body: (Entry, Int32) throws -> T) throws -> T {
        let fd = openat(directoryFD, id.uuidString + ".jsonl", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw OperationLogError.unsafeStorage }
        defer { Darwin.close(fd) }
        try checkFile(fd)
        let active = flock(fd, LOCK_EX | LOCK_NB) != 0
        if active && errno != EWOULDBLOCK { throw OperationLogError.storageUnavailable }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_size >= 0, attributes.st_size <= limits.fileBytes else {
            throw OperationLogError.unsafeStorage
        }
        let stamp = HeaderStamp(attributes)
        var date = Date.distantFuture
        var schema: Int?
        if reuse, let cached = headerCache[id], cached.stamp == stamp {
            date = cached.date; schema = cached.schema
        } else {
            let head = try readFile(fd, headerOnly: true)
            if let header = head.records.first, header.kind == .header, header.storageID == id {
                date = header.time; schema = header.schema
                if headerCache.count >= 500 && headerCache[id] == nil { headerCache.removeAll(keepingCapacity: true) }
                headerCache[id] = (stamp, date, header.schema)
            } else {
                headerCache.removeValue(forKey: id)
            }
        }
        return try body(Entry(id: id, device: stamp.device, inode: stamp.inode, bytes: Int(stamp.size),
                              date: date, active: active, schema: schema), fd)
    }

    private func enumerateJournals(_ visit: (String, UUID) throws -> Void) throws {
        let descriptor = openat(directoryFD, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw OperationLogError.storageUnavailable }
        guard let stream = fdopendir(descriptor) else {
            Darwin.close(descriptor)
            throw OperationLogError.storageUnavailable
        }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw OperationLogError.storageUnavailable }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            guard length == 42, let name = withUnsafeBytes(of: entry.pointee.d_name, {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }) else { continue }
            guard name.hasSuffix(".jsonl"), let id = UUID(uuidString: String(name.dropLast(6))),
                  name == id.uuidString + ".jsonl" else { continue }
            try visit(name, id)
        }
    }

    private func entries() throws -> [Entry] {
        var result: [Entry] = []
        try enumerateJournals { _, id in
            result.append(try withJournal(id) { file, _ in file })
        }
        return result.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date }
    }

    // An ordinary append may skip sorting and locking every previous journal
    // only when there is room even if ALL of them have active writers. Scan
    // current names and sizes under the store lock. Any pressure or expiry
    // requires an exact scan with fresh headers and actual writer locks.
    private func spareCapacity(for bytes: Int) throws -> Int? {
        var free = limits.totalBytes, count = 0
        let date = now()
        var expired = false
        let reserve = limits.reserve
        try enumerateJournals { name, id in
            var attributes = stat()
            guard fstatat(directoryFD, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0,
                  safeFile(attributes), attributes.st_size >= 0, attributes.st_size <= limits.fileBytes else {
                throw OperationLogError.unsafeStorage
            }
            count += 1
            free -= reserve
            if let cached = headerCache[id], cached.stamp == HeaderStamp(attributes) {
                free -= Int(attributes.st_size)
                if cached.schema == 2 && date.timeIntervalSince(cached.date) > limits.retention { expired = true }
            } else {
                try withJournal(id) { file, _ in
                    free -= file.bytes
                    if file.eligible && date.timeIntervalSince(file.date) > limits.retention { expired = true }
                }
            }
        }
        return !expired && count <= historyLimit && free >= bytes ? free : nil
    }

    private func remove(_ entry: Entry, explicitClear: Bool = false) throws {
        try withJournal(entry.id) { actual, fd in
            guard actual == entry, actual.owned, !actual.active, explicitClear || actual.eligible else {
                throw OperationLogError.unsafeStorage
            }
            try prepare() // Recheck the named store lock as well as the bound directory.
            try attached(fd, id: entry.id)
            guard unlinkat(directoryFD, entry.id.uuidString + ".jsonl", 0) == 0 else {
                throw OperationLogError.storageUnavailable
            }
            headerCache.removeValue(forKey: entry.id)
        }
    }

    var historyLimit: Int {
        guard let preferences = historyPreferences else { return limits.operations }
        return min(limits.operations, OperationLogHistoryLimit.read(preferences))
    }

    // Only an explicit reduction needs a directory check. Never call history()
    // here, since reading history can itself trigger automatic cleanup.
    func setHistoryLimit(_ value: Int, confirmed: Bool = false) async throws -> OperationLogLimitDecision {
        try await withCheckedThrowingContinuation { continuation in queue.async {
            do {
                guard let preferences = self.historyPreferences, OperationLogHistoryLimit.choices.contains(value),
                      value <= self.limits.operations else { throw OperationLogError.unsafeStorage }
                let decision: OperationLogLimitDecision
                if value < self.historyLimit {
                    decision = try self.locked {
                        let files = try self.entries()
                        // Leave at least one slot for the next operation.
                        guard files.filter({ !$0.eligible }).count < value else { return .protectedLogs }
                        if files.count > value && !confirmed { return .needsConfirmation }
                        try self.prepare()
                        preferences.set(value, forKey: OperationLogHistoryLimit.key)
                        return .saved
                    }
                } else {
                    preferences.set(value, forKey: OperationLogHistoryLimit.key)
                    decision = .saved
                }
                continuation.resume(returning: decision)
            } catch { continuation.resume(throwing: error) }
        } }
    }

    private func rotate(_ files: [Entry], bytes: Int, creating: Bool = false,
                        finishing: UUID? = nil) throws -> OperationLogRotation {
        var effective = limits
        effective.operations = historyLimit
        let plan = OperationLogRotation.plan(files, limits: effective, now: now(),
            bytes: bytes, creating: creating, finishing: finishing)
        for file in plan.removals { try remove(file) }
        return plan
    }

    @discardableResult
    fileprivate func room(bytes: Int, creating: Bool = false, finishing: UUID? = nil) throws -> Int {
        if !creating, finishing == nil, let free = try spareCapacity(for: bytes) { return free }
        let plan = try rotate(entries(), bytes: bytes, creating: creating, finishing: finishing)
        guard plan.fits else { throw OperationLogError.capacity }
        return plan.remainingBytes
    }

    // Keep the existing per-row projection, including any deferred checks.
    // The borrowed descriptor is valid only inside the projection callback.
    private typealias HistoryInput = (id: UUID, fd: Int32, bytes: Int)

    private func readHistory(_ project: (HistoryInput) throws -> OperationLogHistory) throws -> [OperationLogHistory] {
        let files = try entries()
        let plan = try rotate(files, bytes: 0)
        let removed = Set(plan.removals.map(\.id))
        return try files.reversed().filter { $0.owned && !removed.contains($0.id) }.map { entry in
            try withJournal(entry.id, reuse: true) { actual, fd in
                guard actual == entry else { throw OperationLogError.unsafeStorage }
                return try project((entry.id, fd, entry.bytes))
            }
        }
    }

    private func readFile(_ fd: Int32, headerOnly: Bool = false) throws -> OperationLogRead {
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_size >= 0, attributes.st_size <= limits.fileBytes else { throw OperationLogError.unsafeStorage }
        guard lseek(fd, 0, SEEK_SET) >= 0 else { throw OperationLogError.storageUnavailable }
        var buffer = Data(), records: [OperationLogRecord] = []
        var bytes = [UInt8](repeating: 0, count: headerOnly ? 1024 : 32 * 1024)
        var total = 0, lastSequence = 0
        var proof = OperationLogProof()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        while true {
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 { if errno == EINTR { continue }; throw OperationLogError.storageUnavailable }
            if count == 0 { return OperationLogRead(records: records, damaged: !buffer.isEmpty) }
            total += count; guard total <= limits.fileBytes else { throw OperationLogError.unsafeStorage }
            buffer.append(contentsOf: bytes.prefix(count))
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline]); buffer.removeSubrange(...newline)
                guard line.count + 1 <= limits.recordBytes, var record = try? decoder.decode(OperationLogRecord.self, from: line),
                      OperationLogSanitizer.valid(record), records.last?.kind != .finish,
                      (records.isEmpty ? record.kind == .header : record.kind != .header),
                      proof.accept(&record, line: line) else { return OperationLogRead(records: records, damaged: true) }
                if record.kind == .event {
                    guard let sequence = record.sequence, sequence > lastSequence else { return OperationLogRead(records: records, damaged: true) }
                    lastSequence = sequence
                }
                records.append(record)
                if headerOnly { return OperationLogRead(records: records, damaged: false) }
            }
            if buffer.count > limits.recordBytes { return OperationLogRead(records: records, damaged: true) }
        }
    }

    func read(_ id: UUID) async throws -> OperationLogRead {
        try await withCheckedThrowingContinuation { continuation in queue.async {
            do {
                let value = try self.locked {
                    let fd = openat(self.directoryFD, id.uuidString + ".jsonl", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                    guard fd >= 0 else { throw OperationLogError.unsafeStorage }
                    defer { Darwin.close(fd) }; try self.checkFile(fd)
                    let value = try self.readFile(fd)
                    guard value.records.first?.storageID == id else { throw OperationLogError.invalidRecord }
                    return value
                }
                continuation.resume(returning: value)
            } catch { continuation.resume(throwing: error) }
        } }
    }
    func history(previewsOnly: Bool = false) async throws -> [OperationLogHistory] {
        try await withCheckedThrowingContinuation { continuation in queue.async {
            do {
                let value = try self.locked {
                    return try self.readHistory { entry in
                        // A list must not decode every large journal. Never trust a
                        // tail as a substitute for the schema 2 finish proof.
                        let deferred = previewsOnly && entry.bytes > 32 * 1024
                        let value = try self.readFile(entry.fd, headerOnly: deferred)
                        guard let header = value.records.first, header.storageID == entry.id else {
                            throw OperationLogError.invalidRecord
                        }
                        return OperationLogHistory(id: entry.id, header: header, finish: value.checkedFinish, incomplete: value.incomplete, needsInspection: deferred)
                    }
                }
                continuation.resume(returning: value)
            } catch { continuation.resume(throwing: error) }
        } }
    }

    // Reads only a bounded new byte range. An unfinished line remains behind the
    // cursor until its newline is published; inactive crash tails are explicit.
    func page(_ id: UUID, after previous: OperationLogCursor? = nil, tail: Bool = false) async throws -> OperationLogPage {
        try await withCheckedThrowingContinuation { continuation in queue.async {
            do {
                let page = try self.locked {
                    let fd = openat(self.directoryFD, id.uuidString + ".jsonl", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                    guard fd >= 0 else { throw OperationLogError.unsafeStorage }
                    defer { Darwin.close(fd) }; try self.checkFile(fd)
                    var attributes = stat()
                    guard fstat(fd, &attributes) == 0, attributes.st_size <= self.limits.fileBytes else { throw OperationLogError.unsafeStorage }
                    let active = flock(fd, LOCK_EX | LOCK_NB) != 0
                    var cursor = previous ?? OperationLogCursor()
                    var header: OperationLogRecord?
                    if previous != nil {
                        guard cursor.device == attributes.st_dev, cursor.inode == attributes.st_ino,
                              cursor.offset >= 0, cursor.offset <= attributes.st_size else { throw OperationLogError.unsafeStorage }
                    } else {
                        let value = try self.readFile(fd, headerOnly: true)
                        guard let first = value.records.first, first.storageID == id else { throw OperationLogError.invalidRecord }
                        header = first; cursor.device = attributes.st_dev; cursor.inode = attributes.st_ino
                        if tail && attributes.st_size > 32 * 1024 {
                            cursor.tailOperation = first.operation
                            cursor.offset = attributes.st_size - 32 * 1024
                            var boundary = [UInt8](repeating: 0, count: self.limits.recordBytes)
                            let count = pread(fd, &boundary, boundary.count, cursor.offset)
                            guard count > 0, let newline = boundary.prefix(count).firstIndex(of: 10) else { throw OperationLogError.invalidRecord }
                            cursor.offset += Int64(newline + 1); cursor.headerSeen = true; cursor.tailOnly = true
                        }
                    }
                    var bytes = [UInt8](repeating: 0, count: 64 * 1024)
                    let readOffset = cursor.offset
                    let count = pread(fd, &bytes, bytes.count, readOffset)
                    guard count >= 0 else { throw OperationLogError.storageUnavailable }
                    let data = Data(bytes.prefix(count))
                    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
                    var records: [OperationLogRecord] = [], position = 0, damaged = false
                    while records.count < 128, let newline = data[position...].firstIndex(of: 10) {
                        let line = Data(data[position..<newline])
                        guard line.count + 1 <= self.limits.recordBytes,
                              var record = try? decoder.decode(OperationLogRecord.self, from: line), OperationLogSanitizer.valid(record),
                              !cursor.finishSeen, cursor.headerSeen ? record.kind != .header : record.kind == .header,
                              cursor.tailOnly ? (record.facts?.codes["status"] != "reviewed" || cursor.tailOperation == .sshRestoreReview)
                                              : cursor.proof.accept(&record, line: line) else { damaged = true; break }
                        if record.kind == .header {
                            guard record.storageID == id else { throw OperationLogError.invalidRecord }
                            cursor.headerSeen = true
                        }
                        if record.kind == .event {
                            guard let sequence = record.sequence, sequence > cursor.lastSequence else { damaged = true; break }
                            cursor.lastSequence = sequence
                        }
                        if cursor.tailOnly && record.kind == .finish {
                            record.incomplete = true
                            if record.schema == 1 && !record.failedBeforeLaunch {
                                if record.verificationStatus == "not_run" { record.verificationStatus = nil }
                                if record.detailStatus == "not_run" { record.detailStatus = nil }
                            }
                        }
                        cursor.finishSeen = record.kind == .finish
                        records.append(record); position = newline + 1
                    }
                    cursor.offset += Int64(position)
                    let remaining = attributes.st_size - cursor.offset
                    if records.count < 128 && remaining > 0 &&
                        (count - position >= self.limits.recordBytes || position == 0 && !active || (!active && readOffset + Int64(count) == attributes.st_size)) { damaged = true }
                    return OperationLogPage(header: header, records: records, cursor: cursor,
                        atEnd: cursor.offset == attributes.st_size || damaged ||
                            (active && records.count < 128 && readOffset + Int64(count) == attributes.st_size),
                        damaged: damaged, active: active, bytesRead: count)
                }
                continuation.resume(returning: page)
            } catch { continuation.resume(throwing: error) }
        } }
    }

    func clearInactive() async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in queue.async {
            do {
                let count = try self.locked {
                    let entries = try self.entries()
                    var count = 0
                    for entry in entries where entry.owned && !entry.active {
                        try self.remove(entry, explicitClear: true)
                        count += 1
                    }
                    return count
                }
                continuation.resume(returning: count)
            } catch { continuation.resume(throwing: error) }
        } }
    }
}

final class OperationLogSession: @unchecked Sendable {
    let id = UUID()
    private let store: OperationLogStore
    private let operationID: String
    private let operation: CoreOperation
    private let coreVersion: String?
    private let started: Date
    private let onStatus: @Sendable (OperationLogStatus) -> Void
    private let ingress = NSLock()
    private var pendingBytes = 0, pendingRecords = 0, dropped = 0
    private var accepting = true
    private var fd: Int32 = -1, written = 0, unsynced = 0
    private var lastSync = Date()
    private var sanitizer: OperationLogSanitizer
    private var incomplete = false, truncated = false, unavailable = false
    private var lastSequence = 0

    fileprivate init(store: OperationLogStore, request: CoreRequest, coreVersion: String?, onStatus: @escaping @Sendable (OperationLogStatus) -> Void) {
        sanitizer = OperationLogSanitizer(request: request)
        operationID = request.operationID; operation = request.command.operation
        self.store = store; self.coreVersion = coreVersion; self.onStatus = onStatus; started = store.now()
    }
    deinit { if fd >= 0 { Darwin.close(fd) } }
    fileprivate func open() {
        do {
            try store.locked {
                var record = OperationLogRecord(.header, time: started)
                record.schema = 2
                record.storageID = id; record.operationID = UUID(uuidString: operationID); record.operation = operation
                record.desktopVersion = OperationLogSanitizer.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                record.desktopBuild = OperationLogSanitizer.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
                record.coreVersion = OperationLogSanitizer.version(coreVersion)
                let size = try encode(record).count + 1
                guard size <= store.limits.recordBytes, size <= store.limits.fileBytes - store.limits.reserve else {
                    throw OperationLogError.capacity
                }
                try store.room(bytes: size, creating: true)
                fd = try store.create(id)
                try append(record, reserved: false); try sync()
            }
            onStatus(.recording)
        } catch { fail() }
    }
    private func fail() {
        unavailable = true; incomplete = true
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        onStatus(.unavailable)
    }
    private func sync() throws {
        guard fsync(fd) == 0 else { throw OperationLogError.storageUnavailable }
        unsynced = 0; lastSync = store.now()
    }
    private var proof = OperationLogProof()
    private var losses: [String: Int] = [:]
    private var admittedResult = false, admittedTerminal = false
    private var reductionCount = 0, priorityPending = 0
    private var protectedDomains = Set<String>()
    private var statusReported = false
    private var controls = Set<OperationLogClient>()
    private let projection = NSLock()

    private func lose(_ key: String, count: Int = 1) {
        losses[key, default: 0] += count
        incomplete = true
        if !statusReported { statusReported = true; onStatus(.incomplete) }
    }

    private func encode<T: Encodable>(_ record: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(record)
    }

    private func append(_ original: OperationLogRecord, reserved: Bool, keeping keep: Int = 0) throws {
        var record = original
        record.schema = 2
        if record.kind == .finish {
            record.retainedRecords = proof.count
            record.integritySHA256 = OperationLogProof.placeholder
            let line = try encode(record)
            record.integritySHA256 = proof.digest(finish: line, field: OperationLogProof.placeholder)
        }
        try store.attached(fd, id: id)
        var bound = store.limits.recordBytes
        if reserved {
            let room = try store.room(bytes: keep + 1, finishing: id)
            bound = min(bound, min(room, store.limits.fileBytes - written) - keep)
            guard bound > 0 else { throw OperationLogError.capacity }
        }
        var data = try encode(record)
        // The projection is already ordered by importance. If necessary remove
        // low priority detail first, retaining the root and summary evidence.
        let shortened = data.count + 1 > bound && record.kind == .event
        if shortened {
            record.omitted = true
            if var root = record.facts, try encode(root).count > bound / 2 {
                root.counts = root.counts.filter { ["selected_count", "verified_count", "mismatch_count", "unverified_count", "unresolved_count"].contains($0.key) }
                root.codes = root.codes.filter { ["domain", "action", "code", "reason", "failure_class", "state", "outcome", "effect_status", "recovery_reason"].contains($0.key) }
                root.flags = root.flags.filter { ["publication_started", "publication_occurred", "target_mutation_may_have_started", "unknown_consequences", "independent_work_completed", "target_published", "backup_published", "cleanup_failed"].contains($0.key) }
                record.facts = root
                data = try encode(record)
            }
            while data.count + 1 > bound, var evidence = record.evidence, !evidence.isEmpty {
                let last = evidence.count - 1
                let duplicate = evidence.indices.reversed().first { i in
                    guard let domain = evidence[i].codes["domain"],
                          OperationLogSanitizer.evidencePriority(evidence[i]) >= OperationLogSanitizer.evidencePriority(evidence[last]) else { return false }
                    return evidence[..<i].contains { $0.priorityKey == evidence[i].priorityKey && $0.codes["domain"] == domain }
                }
                evidence.remove(at: duplicate ?? last)
                record.evidence = evidence.isEmpty ? nil : evidence
                data = try encode(record)
            }
        }
        guard OperationLogSanitizer.valid(record), data.count + 1 <= bound else { throw OperationLogError.invalidRecord }
        data.append(10)
        guard written + data.count <= store.limits.fileBytes - (reserved ? 0 : store.limits.reserve) else {
            throw OperationLogError.capacity
        }
        if !reserved { try store.room(bytes: data.count) }
        if shortened { lose("truncated") }
        var offset = 0
        try data.withUnsafeBytes { bytes in
            func writeThrough(_ end: Int) throws {
                while offset < end {
                    let result = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), end - offset)
                    if result < 0 && errno == EINTR { continue }
                    guard result > 0 else { throw OperationLogError.storageUnavailable }
                    offset += result
                }
            }
            if record.kind == .finish {
                // A failed sync must leave an unfinished line. Readers require
                // the delimiter before considering the proof independently.
                try writeThrough(bytes.count - 1)
                guard store.syncFinishBody(fd) == 0 else { throw OperationLogError.storageUnavailable }
                try store.attached(fd, id: id)
            }
            try writeThrough(bytes.count)
        }
        if record.kind != .finish { proof.add(record, line: data.dropLast()) }
        written += data.count; unsynced += 1
        if unsynced >= 32 || store.now().timeIntervalSince(lastSync) >= 1 || record.kind == .finish ||
            ["completed", "failed", "cancelled"].contains(record.eventType ?? "") { try sync() }
    }

    private func appendReserved(_ record: OperationLogRecord) throws {
        // Keep space under both caps for a result, its terminal and the proof.
        let terminal = ["completed", "failed", "cancelled"].contains(record.eventType ?? "")
        let unit = min(store.limits.recordBytes, store.limits.reserve / 4)
        let control = record.kind == .event && !terminal && record.eventType != "result" ? 192 : 0
        let keep = 768 + control + (terminal ? 0 : record.eventType == "result" ? unit : 2 * unit)
        try append(record, reserved: true, keeping: keep)
    }

    private func write(_ record: OperationLogRecord, priority: Bool = false) {
        guard !unavailable else { return }
        do {
            try store.locked {
                if !truncated {
                    do { try append(record, reserved: false); return }
                    catch OperationLogError.capacity {
                        if priority {
                            try appendReserved(record)
                            return
                        }
                        var marker = OperationLogRecord(.client, time: store.now())
                        marker.client = .truncated; marker.omitted = true
                        try appendReserved(marker)
                        truncated = true
                    }
                }
                if priority { try appendReserved(record) } else { lose("truncated") }
            }
        } catch OperationLogError.invalidRecord { lose("truncated") }
        catch OperationLogError.capacity { lose("truncated") }
        catch { fail() }
    }

    // Only the transport reader projects raw events. Never queue a raw aggregate
    // or hold the ingress lock during a projection, fsync or store operation.
    // Charge bounded projected dictionaries conservatively against the queue.
    private func weight(_ record: OperationLogRecord) -> Int {
        var bytes = 512
        for facts in [record.facts].compactMap({ $0 }) + (record.evidence ?? []) {
            bytes += 512 + 256 * (facts.codes.count + facts.references.count + facts.counts.count + facts.flags.count)
        }
        return bytes
    }

    private var protectedCauses = Set<OperationLogFacts.PriorityKey>()

    func receive(_ event: CoreEvent, at time: Date = Date()) {
        projection.lock(); defer { projection.unlock() }
        ingress.lock()
        guard accepting else { ingress.unlock(); return }
        let final = event.type == "result" || event.isTerminal
        let duplicate = (event.type == "result" && admittedResult) || admittedTerminal
        guard event.operationID == operationID, event.sequence > lastSequence, !duplicate else {
            reductionCount += 1; ingress.unlock(); return
        }
        lastSequence = event.sequence
        if event.type == "result" { admittedResult = true }
        if event.isTerminal { admittedTerminal = true }
        ingress.unlock()
        // The raw traversal stops at the original depth, byte or node limit.
        // Over-limit input only gets the fixed-field projection, never a copy
        // of the untrusted envelope in the writer backlog.
        var nodes = 8192, rawBytes = store.limits.pendingBytes
        func withinBudget(_ value: CoreJSON, depth: Int) -> Bool {
            nodes -= 1
            guard depth <= 8 && nodes >= 0 else { return false }
            switch value {
            case .object(let fields):
                for (key, child) in fields {
                    rawBytes -= key.utf8.count
                    if rawBytes < 0 || !withinBudget(child, depth: depth + 1) { return false }
                }
            case .array(let array):
                for child in array where !withinBudget(child, depth: depth + 1) { return false }
            case .string(let value): rawBytes -= value.utf8.count
            default: rawBytes -= 16
            }
            return rawBytes >= 0
        }
        let reduced = !withinBudget(.object(event.fields), depth: 0)
        var projected = sanitizer.event(event, at: time)
        if reduced { projected.omitted = true }
        let record = projected
        let clipped = reduced || sanitizer.projectionTruncated || record.facts?.flags["observation_truncated"] == true
        let bytes = weight(record)
        let priority = final || event.type == "started" || event.type == "secure_publication_started" ||
            record.facts.map { OperationLogSanitizer.evidencePriority($0) <= 1 ||
                $0.codes["state"] == "graceful_stop_accepted" ||
                ["publication_occurred", "target_mutation_may_have_started", "unknown_consequences"].contains(where: { key in record.facts?.flags[key] == true })
            } == true
        ingress.lock()
        defer { ingress.unlock() }
        guard accepting else { return }
        let limits = store.limits
        let ordinaryCount = limits.pendingRecords - min(40, limits.pendingRecords / 4)
        // Reserve the maximum charge for both final envelopes under the
        // production byte cap. Include the root and all 20 projected rows.
        let fields = OperationLogSanitizer.vocabularies.count + OperationLogSanitizer.countKeys.count +
            OperationLogSanitizer.flagKeys.count + 4 // reason, code, two references
        let finalBytes = 2 * (512 + 21 * (512 + 256 * fields))
        let priorityBytes = limits.pendingBytes - finalBytes
        let ordinaryBytes = min(priorityBytes, limits.pendingBytes - min(2 * 1024 * 1024, limits.pendingBytes / 4))
        let domain = record.facts?.codes["domain"]
        let key = priority ? record.facts?.priorityKey : nil
        let first = domain.map { !protectedDomains.contains($0) } == true
        let distinct = protectedCauses.count < 80 && key.map { !protectedCauses.contains($0) } == true
        let reserved = priority && (first || distinct || event.type == "started" || event.type == "secure_publication_started" ||
            record.facts?.codes["state"] == "graceful_stop_accepted")
        let fits = pendingRecords < (reserved ? limits.pendingRecords - 12 : ordinaryCount) &&
            pendingBytes + bytes <= (reserved ? priorityBytes : ordinaryBytes)
        // A maximum of two final envelopes. A small, fixed fallback also works
        // with intentionally tiny fixture budgets. Each holds <=20 typed rows.
        let protected = !fits && (final || (reserved && (event.type != "started" || limits.pendingRecords > 0) &&
            priorityPending < 8 && pendingRecords < max(8, limits.pendingRecords - 4) &&
            pendingBytes + bytes <= max(256 * 1024, priorityBytes)))
        guard fits || protected else { dropped += 1; return }
        if reserved, let domain { protectedDomains.insert(domain) }
        if distinct, let key { protectedCauses.insert(key) }
        if protected { priorityPending += 1 }
        pendingBytes += bytes; pendingRecords += 1
        store.queue.async { [self] in
            if record.client == .eventSkipped { lose("unsupported") }
            else if record.omitted == true {
                if clipped { lose("truncated") }
                if record.evidence?.contains(where: { $0.codes["status"] == "invalid" }) == true ||
                    record.facts?.flags["observation_damaged"] == true { lose("malformed") }
                else if !clipped { lose("omitted") }
            }
            // Repeats use ordinary space only, even when the queue drains
            // between writes. Keep the disk reserve for independent evidence.
            write(record, priority: final || reserved)
            ingress.lock()
            pendingBytes -= bytes; pendingRecords -= 1
            if protected { priorityPending -= 1 }
            ingress.unlock()
        }
    }

    func client(_ client: OperationLogClient) {
        ingress.lock(); defer { ingress.unlock() }
        guard accepting else { return }
        // A bounded reserved control path. Repeated delivery attempts are loss,
        // never invented acknowledgements.
        guard controls.insert(client).inserted else { dropped += 1; return }
        store.queue.async { [self] in
            var record = OperationLogRecord(.client, time: store.now())
            record.client = client
            write(record, priority: true)
        }
    }

    func finish(_ outcome: CoreProcessOutcome?, error: CoreRuntimeError?, processLaunched: Bool? = nil) async -> OperationLogStatus {
        await withCheckedContinuation { continuation in
            projection.lock(); defer { projection.unlock() }
            ingress.lock()
            guard accepting else { ingress.unlock(); continuation.resume(returning: .incomplete); return }
            accepting = false
            let droppedCount = dropped, malformed = reductionCount
            store.queue.async { [self] in
                guard !unavailable else { continuation.resume(returning: .unavailable); return }
                store.beforeFinish()
                if droppedCount > 0 {
                    lose("dropped", count: droppedCount)
                    var marker = OperationLogRecord(.client, time: store.now())
                    marker.client = .eventSkipped; marker.omitted = true
                    write(marker)
                }
                if malformed > 0 { lose("malformed", count: malformed) }
                var record = OperationLogRecord(.finish, time: store.now())
                record.signalled = outcome?.signalled
                if outcome?.signalled == true { record.signalNumber = outcome?.exitCode } else { record.exitCode = outcome?.exitCode }
                record.eventType = outcome?.terminal?.type
                record.processLaunched = outcome?.processLaunched ?? processLaunched
                record.runtimeError = OperationLogSanitizer.runtimeCode(error ?? outcome?.error)
                record.terminalValid = outcome?.terminal != nil && outcome?.error == nil &&
                    record.runtimeError != "invalid_lifecycle" && malformed == 0 &&
                    proof.consistent(record, sequence: outcome?.terminal?.sequence)
                if record.runtimeError == "invalid_lifecycle" || record.runtimeError == "malformed_event" {
                    lose("malformed")
                }
                if record.processLaunched == false {
                    record.verificationStatus = "not_run"; record.detailStatus = "not_run"
                } else if record.runtimeError != "invalid_lifecycle" && malformed == 0 {
                    record.verificationStatus = sanitizer.verificationStatus
                    record.detailStatus = sanitizer.detailStatus
                    if record.verificationStatus == nil && ![CoreOperation.restoreExecute, .environmentCompare].contains(operation) {
                        record.verificationStatus = "not_applicable"
                    }
                }
                record.droppedEvents = droppedCount
                record.losses = losses
                record.incomplete = incomplete || record.terminalValid != true
                do {
                    try store.locked { try append(record, reserved: true) }
                    let closed = Darwin.close(fd); fd = -1
                    guard closed == 0 else { throw OperationLogError.storageUnavailable }
                    let status: OperationLogStatus = record.incomplete == true ? .incomplete : .complete
                    onStatus(status); continuation.resume(returning: status)
                } catch { fail(); continuation.resume(returning: .unavailable) }
            }
            ingress.unlock()
        }
    }
}
