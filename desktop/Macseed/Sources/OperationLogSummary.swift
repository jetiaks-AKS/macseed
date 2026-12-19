import Foundation

// A saved line is addressed within a selection, independent of the visible window.
// Client markers have no Core sequence. Validate the destination before selecting it.
struct LogPosition: Hashable, Sendable {
    let ordinal: Int
    let time: Date
    let sequence: Int?
    let type: String

    init(_ record: OperationLogRecord, _ ordinal: Int) {
        self.ordinal = ordinal
        time = record.time
        sequence = record.sequence
        type = record.client?.rawValue ?? record.eventType ?? record.kind.rawValue
    }

    var label: String { sequence.map { "#\($0)" } ?? "Client" }
    var isAggregate: Bool { sequence != nil && ["result", "failed", "completed", "cancelled"].contains(type) }
}

enum LogLabels {
    static func area(_ domain: String) -> String {
        switch domain {
        case "app-store": "App Store"
        case "shell-zsh": "Shell (Zsh)"
        case "secure-ssh-identities": "SSH Keys"
        case "ssh-identities": "SSH Identities"
        case "ssh-prerequisites": "SSH Prerequisites"
        case "secure-migration": "Secure Migration"
        case "orchestration": "Operation"
        case "verification": "Verification"
        case "workspace": "Workspace"
        case "git-repositories": "Git Repositories / Worktrees"
        case "launcher": "Launcher"
        case "": "Operation"
        default: CaptureCategory.title(for: domain)
        }
    }

    static func name(_ operation: CoreOperation?) -> String {
        switch operation {
        case .restoreExecute: "Rebuild"
        case .captureExecute: "Capture"
        case .restorePrepare: "Rebuild Preview"
        case .environmentCompare: "Check"
        case .bundleInspect: "Environment inspection"
        case .capturePrepare: "Capture scan"
        case .secureRestoreCompare: "Secure comparison"
        default: OperationLogPresentation.operation(operation)
        }
    }

    static func words(_ value: String) -> String {
        value.prefix(1).uppercased() + value.dropFirst().replacingOccurrences(of: "_", with: " ")
    }

    static let locale = Locale(identifier: "en")
    static func timestamp(_ time: Date) -> String {
        time.formatted(.dateTime.year().month(.wide).day().hour().minute().second()
            .secondFraction(.fractional(3)).locale(locale))
    }

    static func duration(_ start: Date, _ end: Date?) -> String? {
        guard let end else { return nil }
        let seconds = end.timeIntervalSince(start)
        guard seconds.isFinite, seconds >= 0, seconds < 253402300800 else { return nil }
        if seconds < 1 { return "<1 s" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(locale))
    }
}

// For Summary display only. Input contains individual facts from one selected operation.
// Keep original indices so that source links still resolve through the existing navigator.
enum OperationLogSummaryLinks {
    struct Fact {
        let sequence: Int
        let eventType: String
        let value: OperationLogFacts
    }

    private struct Key: Hashable {
        let codes: [String: String]
        let counts: [String: Int]
        let flags: [String: Bool]
        let references: [String: String]
    }

    static func isModule(_ facts: OperationLogFacts) -> Bool {
        let reason = facts.codes["reason"]
        return reason == "module_failed" || reason == "module_warning"
    }

    static func groups(_ rows: [Fact]) -> [[Int]] {
        var direct: [Key: [Int]] = [:]
        var rollup: [Key: [Int]] = [:]
        for (index, row) in rows.enumerated() {
            var codes = row.value.codes
            let section = codes.removeValue(forKey: "section")
            guard let domain = codes["domain"], !domain.isEmpty, domain != "unknown",
                  let action = codes["action"], !action.isEmpty, action != "unknown",
                  let reason = codes["reason"], let state = codes["state"],
                  (reason == "module_failed" && state == "failed") ||
                  (reason == "module_warning" && state == "warning") else { continue }
            let key = Key(codes: codes, counts: row.value.counts, flags: row.value.flags,
                          references: row.value.references)
            if row.eventType == "execution_event" && section == nil {
                direct[key, default: []].append(index)
            } else if section == "module_outcomes" &&
                        ["result", "failed", "completed", "cancelled"].contains(row.eventType) {
                rollup[key, default: []].append(index)
            }
        }
        var partners: [Int: Int] = [:]
        for (key, left) in direct where left.count == 1 {
            guard let right = rollup[key], right.count == 1,
                  rows[left[0]].sequence < rows[right[0]].sequence else { continue }
            partners[left[0]] = right[0]
            partners[right[0]] = left[0]
        }
        var result: [[Int]] = []
        for i in rows.indices {
            if let j = partners[i] {
                if i < j { result.append(rows[i].sequence < rows[j].sequence ? [i, j] : [j, i]) }
            } else {
                result.append([i])
            }
        }
        return result
    }

    // Only present flags confirmed by the existing reconciliation for the selected operation.
    static func effectSentences(_ flags: [String: Bool], operation: CoreOperation?) -> [String] {
        var lines: [String] = []
        if flags["publication_occurred"] == true {
            switch operation {
            case .restoreExecute: lines.append("Configuration published.")
            case .captureExecute: lines.append("Bundle published.")
            default: lines.append("Publication completed.")
            }
        }
        if flags["target_mutation_may_have_started"] == true { lines.append("Changes may have started.") }
        if flags["unknown_consequences"] == true { lines.append("The effects are unknown.") }
        return lines
    }
}

struct LogActivity: Sendable {
    struct Receipt: Sendable {
        let domain: String
        let text: String
        let position: LogPosition
        let facts: OperationLogFacts
        let module: Bool
        let action: String?
    }

    struct Effect {
        let text: String
        let action: String?
    }

    private(set) var count = 0
    private(set) var header: OperationLogRecord?
    private(set) var receipts: [Receipt] = []
    private(set) var moreReceipts = false
    private(set) var skipped = 0
    private(set) var omitted = 0
    private(set) var missingPredicates = 0
    private(set) var publication: LogPosition?
    var published: Bool { publication != nil }
    private(set) var settingsCheck: LogPosition?
    private(set) var denied = false
    private(set) var additionalEffects = Set<String>()
    private(set) var ownedModules: [OperationLogReport.Issue] = []
    private(set) var moduleOverflow = false
    private(set) var possible = false
    private(set) var unknown = false
    private(set) var technicalLoss = false
    private(set) var observationLoss = false
    private(set) var timeline: [LogPosition] = []
    private(set) var openPhase: String?
    private(set) var lastPhase: String?
    private(set) var savedMarkers = 0
    private(set) var shellEvidence: [LogPosition] = []
    private(set) var scanLimits = Set<String>()
    private(set) var shellChecks = 0
    private(set) var shellException = false
    private var shellOwners = Set<String>()
    private(set) var domains = Set<String>()
    private(set) var types = Set<String>()

    static func receipt(_ fact: OperationLogFacts, event: String?, operation: CoreOperation?) -> Effect? {
        let codes = fact.codes, flags = fact.flags
        let source = codes["section"] ?? event
        guard operation == .restoreExecute || operation == .captureExecute else { return nil }
        guard ["execution_event", "operation_record", "operation_records", "operation_failures", "module_outcomes",
               "failed", "completed", "result", "cancelled"].contains(source ?? "") else { return nil }
        let action = codes["action"] ?? ""
        var parts: [String] = []
        if flags["directory_created"] == true { parts.append("Directory created") }
        if flags["backup_published"] == true { parts.append("Backup saved") }
        if flags["target_published"] == true { parts.append("Target published") }
        if codes["effect_status"] == "committed", let scope = codes["effect_scope"] {
            switch scope {
            case "backup" where flags["backup_published"] != true: parts.append("Backup saved")
            case "target" where flags["target_published"] != true: parts.append("Target published")
            case "directory" where flags["directory_created"] != true: parts.append("Directory created")
            case "secure_import": parts.append("SSH import confirmed")
            case "restart": parts.append("Restart command completed")
            case "external": parts.append("External change recorded")
            default: break
            }
        }
        var successfulAction: String?
        let actions = ["install", "reinstall", "restore", "clone", "create_workspace", "add_worktree",
                       "switch_branch", "checkout", "create", "set_setting", "set_preference", "create_directory",
                       "configure", "restart_process", "import", "validate_and_import", "replace_with_backup"]
        if parts.isEmpty, operation == .restoreExecute, codes["domain"] != "orchestration",
           ["operation_record", "operation_records"].contains(source ?? ""), codes["outcome"] == "success",
           actions.contains(action), codes["effect_status"].map({ $0 == "committed" }) ?? true {
            successfulAction = action
            parts.append(LogLabels.words(action) + " succeeded")
        }
        if parts.isEmpty, codes["state"] == "changed" || flags["changed"] == true,
           !["noop", "skipped", "not_run"].contains(codes["outcome"] ?? ""),
           !["verify", "inspect", "compare", "noop", "skip"].contains(action),
           !["already_satisfied", "skipped"].contains(codes["state"] ?? ""),
           codes["effect_status"].map({ $0 == "committed" }) ?? true {
            parts.append("Change reported")
        }
        guard !parts.isEmpty else { return nil }
        if codes["effect_scope"] == "target", codes["effect_status"] == "not_committed" {
            parts.append("Target not replaced")
        }
        if flags["postcheck_failed"] == true { parts.append("Postcheck failed") }
        return Effect(text: parts.joined(separator: " · "), action: successfulAction)
    }

    static func milestone(_ record: OperationLogRecord) -> Bool {
        record.kind != .event || ["phase_started", "phase_completed", "completed", "failed", "cancelled"]
            .contains(record.eventType ?? "")
    }

    // Only the operation's own configuration pair or Bundle counts as publication.
    // A module's backup or target receipt cannot speak for either.
    static func publicationEvidence(_ record: OperationLogRecord, operation: CoreOperation?) -> (yes: Bool, no: Bool) {
        guard record.kind == .event, let root = record.facts, root.codes["section"] == nil,
              operation == .restoreExecute || operation == .captureExecute else { return (false, false) }
        let type = record.eventType ?? ""
        let aggregate = ["result", "completed", "failed", "cancelled"].contains(type)
        let expected = operation == .restoreExecute ? "configuration" : "bundle"
        let scope = root.codes["effect_scope"]
        guard aggregate || (root.codes["domain"] == nil && ["execution_event", "operation_record"].contains(type)),
              scope == nil || scope == expected else { return (false, false) }
        let flag = root.flags["publication_occurred"]
        return (flag == true || (scope == expected && root.codes["effect_status"] == "committed"),
                type != "execution_event" && (flag == false || (scope == expected && root.codes["effect_status"] == "not_committed")))
    }

    // Keep distinct receipts and their scopes. Operation-wide publication and
    // uncertainty are resolved separately, after the entire log has been read.
    private static func additionalEffect(_ fact: OperationLogFacts) -> String? {
        let codes = fact.codes, flags = fact.flags
        var parts: [String] = []
        if flags["directory_created"] == true { parts.append("Directory created.") }
        if flags["backup_published"] == true { parts.append("Backup saved.") }
        if flags["target_published"] == true { parts.append("Target published.") }
        if flags["postcheck_failed"] == true { parts.append("Postcheck failed.") }
        if flags["cleanup_failed"] == true { parts.append("Cleanup failed.") }
        if flags["changed"] == true { parts.append("Change reported.") }
        if let scope = codes["effect_scope"], let status = codes["effect_status"] {
            let publication = scope == "configuration" || scope == "bundle"
            if !publication || !["committed", "not_committed"].contains(status) {
                let subject = publication ? "Publication" : LogLabels.words(scope)
                parts.append(subject + " · " + LogLabels.words(status) + ".")
            }
        }
        guard !parts.isEmpty else { return nil }
        let prefix = codes["domain"].map { LogLabels.area($0) + " · " } ?? ""
        return prefix + parts.joined(separator: " ")
    }

    mutating func receive(_ record: OperationLogRecord) {
        let position = LogPosition(record, count)
        count += 1
        if record.kind == .header { header = record }
        if record.client == .eventSkipped { skipped += 1 }
        if record.kind == .event && record.omitted == true { omitted += 1 }
        types.insert(LogEventQuery.kind(record))
        if record.client == .eventSkipped || record.client == .truncated { savedMarkers += 1 }
        if Self.milestone(record) {
            if timeline.count == 32 { timeline.remove(at: timeline.first?.ordinal == 0 ? 1 : 0) }
            timeline.append(position)
        }
        guard record.kind == .event else { return }
        let operation = header?.operation
        let evidence = Self.publicationEvidence(record, operation: operation)
        if evidence.yes { publication = position }
        denied = denied || evidence.no
        if record.eventType == "phase_started" || record.eventType == "phase_completed" {
            let phase = record.facts?.codes["phase"]
            openPhase = record.eventType == "phase_started" ? phase : nil
            lastPhase = phase
        }
        if record.eventType == "failed" || record.eventType == "cancelled", let phase = record.facts?.codes["phase"] {
            openPhase = phase
        }
        if operation == .capturePrepare && record.eventType == "capture_category",
           let facts = record.facts, facts.codes["code"] == "source_partial" || facts.codes["reason"] == "source_partial" {
            scanLimits.insert(facts.codes["domain"] ?? "")
        }
        let factsList = [record.facts ?? OperationLogFacts()] + (record.evidence ?? [])
        // The report coalesces owned observations before rendering. Keep the
        // original sections and multiplicity for the stricter Summary match.
        if factsList.contains(where: { $0.references["record_id"] != nil && OperationLogSummaryLinks.isModule($0) }) {
            for var issue in OperationLogPresentation.issues(record)
            where issue.owner != nil && OperationLogSummaryLinks.isModule(issue.facts) {
                guard ownedModules.count < 128 else { moduleOverflow = true; break }
                issue.locations = [position]
                ownedModules.append(issue)
            }
        }
        for (index, facts) in factsList.enumerated() {
            let codes = facts.codes, flags = facts.flags
            let domain = codes["domain"] ?? ""
            if !domain.isEmpty { domains.insert(domain) }
            if index == 0 && record.eventType == "verification_record" && domain == "vscode-settings" &&
                codes["predicate"] == "file_content" && codes["conformity"] == "verified" {
                settingsCheck = position
            }
            if index == 0 && record.eventType == "verification_record" && domain == "shell-zsh" {
                if codes["predicate"] == nil { missingPredicates += 1 }
                if codes["conformity"] == "verified" && shellEvidence.count < 32 { shellEvidence.append(position) }
                if codes["conformity"] != "verified" { shellException = true }
                else if let owner = facts.references["record_id"] {
                    if shellOwners.count < 8192 {
                        let check = [owner, facts.references["item_id"] ?? "", codes["predicate"] ?? ""].joined(separator: "/")
                        if shellOwners.insert(check).inserted { shellChecks += 1 }
                    } else { shellException = true }
                } else { shellChecks += 1 }
            }
            if additionalEffects.count < 32, let text = Self.additionalEffect(facts) { additionalEffects.insert(text) }
            unknown = unknown || flags["unknown_consequences"] == true || codes["effect_status"] == "unknown"
            if operation == .restoreExecute, index == 0, codes["section"] == nil,
               position.isAggregate || (position.type == "operation_record" && domain.isEmpty && codes["effect_scope"] == nil) {
                possible = possible || flags["target_mutation_may_have_started"] == true
            }
            technicalLoss = technicalLoss || flags["technical_log_unavailable"] == true
            observationLoss = observationLoss || flags["observation_truncated"] == true || flags["observation_damaged"] == true
            if let effect = Self.receipt(facts, event: record.eventType, operation: operation) {
                let text = effect.text
                var comparable = facts
                comparable.codes["section"] = nil
                if comparable.references["record_id"] != nil && receipts.contains(where: {
                    $0.facts == comparable && $0.text == text
                }) { continue }
                if receipts.count < 128 {
                    receipts.append(.init(domain: domain, text: text, position: position, facts: comparable,
                        module: record.eventType == "execution_event" || codes["section"] == "module_outcomes",
                        action: effect.action))
                } else { moreReceipts = true }
            }
        }
    }
}

struct LogOverview {
    typealias Issue = OperationLogReport.Issue
    struct Area: Identifiable {
        let id: String
        let issues: [Issue]
        let summary: String
        let title: String
        let canPair: Bool

        // Replays with a proved owner are already linked by OperationLogReport.
        // Leave an aggregate link here when it is the only evidence for a cause.
        func sources(for issue: Issue) -> [LogPosition] {
            let direct = issue.locations.filter { !$0.isAggregate }
            return direct.isEmpty ? issue.locations : direct
        }
    }
    let report: OperationLogReport
    let active: Bool
    let totals: DiagnosticSupport.Totals
    let areas: [Area]
    let overall: [Issue]
    let primary: Issue?
    var activity: LogActivity { report.activity }
    var finish: OperationLogRecord? { report.unavailable ? nil : report.checkedFinish }
    var operation: CoreOperation? { activity.header?.operation }
    var invalid: Bool {
        report.damaged || report.conflictingResult || totals.conflict || !totals.invalidScopes.isEmpty ||
            (activity.published && activity.denied) ||
            statusConflict
    }
    var statusConflict: Bool {
        (finish?.verificationStatus != nil && totals.verification != nil && finish?.verificationStatus != totals.verification) ||
            (finish?.detailStatus != nil && totals.details != nil && finish?.detailStatus != totals.details)
    }
    var limited: Bool {
        report.incomplete || report.truncated || invalid || activity.skipped > 0 ||
            activity.missingPredicates > 0 || (finish?.droppedEvents ?? 0) > 0 || (!active && !report.loading && finish?.terminalValid != true)
    }

    init(report: OperationLogReport, active: Bool) {
        self.report = report
        self.active = active
        let totals = OperationLogPresentation.totals(report.summaries)
        self.totals = totals
        let bootstrap = report.summaries.contains { $0.eventType == "failed" && $0.facts?.codes["code"] == "bootstrap_failed" }
        var groups: [String: [Issue]] = [:], global: [Issue] = []
        let primary = report.issues.first { issue in
            guard issue.locations.contains(where: { $0.type == "failed" && $0.sequence != nil }),
                  issue.facts.codes["section"] == nil else { return false }
            return issue.code != "bootstrap_failed" && (issue.domain == nil || issue.code == "stale_prepared_capture")
        }
        self.primary = primary
        for issue in report.issues {
            if issue == primary || (bootstrap && issue.priority == 0 &&
                (issue.domain == "orchestration" || (issue.domain == nil && issue.code == "bootstrap_failed"))) {
                global.append(issue)
            } else { groups[issue.domain ?? issue.facts.codes["phase"] ?? "", default: []].append(issue) }
        }
        overall = global
        let originals = Dictionary(grouping: report.activity.ownedModules, by: \.identity)
        let canPair = !report.activity.moduleOverflow && report.overflow == 0
        areas = groups.map { key, values in
            let issues = values.flatMap { issue -> [Issue] in
                guard issue.owner != nil, OperationLogSummaryLinks.isModule(issue.facts) else { return [issue] }
                if !report.activity.moduleOverflow, let rows = originals[issue.identity] { return rows }
                return issue.locations.map { position in
                    var row = issue
                    row.locations = [position]
                    return row
                }
            }.sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                return ($0.locations.first?.ordinal ?? 0) < ($1.locations.first?.ordinal ?? 0)
            }
            let title = issues.first?.domain.map(LogLabels.area) ??
                OperationLogPresentation.phase(key) ?? LogLabels.name(report.activity.header?.operation)
            return Area(id: key, issues: issues, summary: Self.explanation(key, issues, report, totals),
                        title: title, canPair: canPair)
        }.sorted {
            let a = $0.issues.first!, b = $1.issues.first!
            if a.priority != b.priority { return a.priority > b.priority }
            return (a.locations.first?.ordinal ?? 0, $0.id) < (b.locations.first?.ordinal ?? 0, $1.id)
        }
    }

    static func explanation(_ domain: String, _ issues: [Issue], _ report: OperationLogReport,
                            _ totals: DiagnosticSupport.Totals) -> String {
        let codes = issues.map { $0.facts.codes }
        let failed = codes.contains { $0["outcome"] == "failure" || $0["state"] == "failed" }
        let mismatch = codes.contains { $0["conformity"] == "mismatch" }
        if codes.contains(where: { $0["decision"] == "conflict" || $0["disposition"] == "conflict" }) {
            return "A conflict requires review."
        }
        if domain == "app-store", !failed, codes.contains(where: { $0["reason"] == "manual_installation_required" }) {
            let manual = issues.filter { $0.facts.codes["reason"] == "manual_installation_required" && $0.facts.codes["action"] == "install" }
            let count = totals.counts["manual"]?["manual_count"]
            if count == 1 || (count == nil && manual.count == 1) { return "One app requires manual installation." }
            return "Manual installation is required."
        }
        let restoreFailed = codes.contains {
            ($0["outcome"] == "failure" || $0["state"] == "failed") &&
                ["restore", "configure", "replace_with_backup", "set_setting"].contains($0["action"] ?? "")
        }
        if domain == "vscode-settings", restoreFailed, report.activity.header?.operation == .restoreExecute {
            return codes.contains { $0["predicate"] == "file_content" && $0["conformity"] == "mismatch" }
                ? "Restore failed. File contents differ." : "Restore failed."
        }
        if domain == "shell-zsh", restoreFailed, report.activity.header?.operation == .restoreExecute {
            let activity = report.activity
            if activity.shellChecks > 0 && !activity.shellException && !mismatch &&
                report.checkedFinish?.terminalValid == true && report.checkedFinish?.verificationStatus == "complete" &&
                totals.verification == "complete" && totals.details == "complete" && !report.truncated &&
                report.checkedFinish?.detailStatus == "complete" && report.checkedFinish?.droppedEvents == 0 &&
                totals.invalidScopes.isEmpty && !codes.contains(where: { $0["conformity"] != nil }) {
                return activity.shellChecks == 1 ? "Apply failed. One check passed." :
                    "Apply failed. All \(activity.shellChecks) checks passed."
            }
            return mismatch ? "Apply failed. Some checks did not match." : "Apply failed."
        }
        if codes.contains(where: { $0["reason"] == "vscode_settings_recovery_pending" }) { return "Pending recovery requires review." }
        if let message = issues.compactMap({ Self.cause($0.code) }).first { return message }
        if failed { return "An action failed." }
        if mismatch { return "A requirement did not match." }
        if codes.contains(where: { $0["conformity"] == "unverified" }) { return "Verification was inconclusive." }
        if codes.contains(where: { $0["failure_class"] == "freshness" }) { return "The prepared inputs changed." }
        if codes.contains(where: { $0["disposition"] == "blocked" }) { return "An action was blocked." }
        if codes.contains(where: { $0["comparison_kind"] != nil }) { return "Check found a difference or an unavailable item." }
        if issues.contains(where: { $0.priority == 3 }) { return "An error requires review." }
        return "Review the recorded warning."
    }

    var headline: String {
        let name = LogLabels.name(operation)
        if report.unavailable { return "Log unavailable" }
        if report.loading { return "Reading operation log…" }
        if report.damaged { return "\(name) · Damaged log" }
        if report.conflictingResult || totals.conflict { return "\(name) · Conflicting results" }
        if active && finish == nil { return "\(name) in progress" }
        guard let finish else { return "\(name) · Outcome unknown" }
        let outcome = OperationLogPresentation.outcome(finish)
        if outcome == "Completed" && invalid { return "\(name) · Inconsistent summary" }
        if outcome == "Completed" && attention { return "\(name) completed with issues" }
        if outcome == "Stopped" { return "\(name) cancelled" }
        return name + " " + outcome.lowercased()
    }

    var attention: Bool {
        invalid || !areas.isEmpty || activity.unknown || !warnings.isEmpty || !activity.scanLimits.isEmpty ||
            decision == "conflict" || readiness == false || (totals.counts["manual"]?["manual_count"] ?? 0) > 0 ||
            totals.counts.values.contains { ($0["warning_count"] ?? 0) > 0 || ($0["error_count"] ?? 0) > 0 }
    }

    var symbol: String {
        if active && finish == nil { return "clock" }
        if OperationLogPresentation.outcome(finish) == "Failed" || finish?.failedBeforeLaunch == true { return "xmark.circle" }
        if OperationLogPresentation.outcome(finish) == "Stopped" { return "stop.circle" }
        if finish?.terminalValid != true || invalid { return "questionmark.circle" }
        return attention ? "exclamationmark.triangle" : "checkmark.circle"
    }

    var publicationConfirmed: Bool {
        activity.published && !activity.denied && !report.damaged && !report.conflictingResult
    }

    var recordedEffects: [String] {
        let flags = ["publication_occurred": publicationConfirmed,
                     "target_mutation_may_have_started": activity.possible,
                     "unknown_consequences": activity.unknown]
        let summary = OperationLogSummaryLinks.effectSentences(flags, operation: operation).joined(separator: " ")
        return (summary.isEmpty ? [] : [summary]) + activity.additionalEffects.sorted()
    }

    var consequence: String {
        guard !report.loading && !report.unavailable else { return "" }
        if report.damaged { return "The outcome and changes cannot be confirmed." }
        var parts: [String] = []
        if publicationConfirmed { parts.append(operation == .captureExecute ? "Bundle published." : "Configuration published.") }
        else if !active && (operation == .restoreExecute || operation == .captureExecute), finish?.failedBeforeLaunch != true {
            let target = operation == .captureExecute ? "Bundle" : "Configuration"
            parts.append(denialConfirmed ? "\(target) not published." : "Publication not confirmed.")
        }
        if activity.receipts.contains(where: { $0.facts.flags["backup_published"] == true &&
            $0.facts.flags["target_published"] != true && $0.facts.codes["effect_status"] == "not_committed" }) {
            parts.append("A backup was saved. The target was not replaced.")
        } else if !activity.receipts.isEmpty {
            if operation == .restoreExecute, finish?.terminalValid == true, finish?.eventType == "completed", !invalid,
               !changeAreas.isEmpty, changeAreas.count <= 3 {
                parts.append("Changes confirmed in " + changeAreas.formatted(.list(type: .and).locale(LogLabels.locale)) + ".")
            } else {
                parts.append(operation == .restoreExecute ? "Some changes were applied." : "Changes were recorded.")
            }
        } else if activity.possible { parts.append("Changes may have started.") }
        if activity.unknown { parts.append("Some consequences are unknown.") }
        return parts.joined(separator: " ")
    }

    var matched: String? {
        guard !report.unavailable, !invalid, operation == .restoreExecute || operation == .environmentCompare,
              let finish, finish.terminalValid == true, (finish.verificationStatus ?? totals.verification) == "complete",
              totals.verification == nil || totals.verification == "complete",
              let counts = totals.counts["verification"], let selected = counts["selected_count"], selected > 0,
              let verified = counts["verified_count"] else { return nil }
        var text = "\(verified) of \(selected) requirements matched."
        if let mismatches = counts["mismatch_count"], mismatches > 0 {
            text += " " + LogLabels.words(Self.mismatchText(mismatches)) + "."
        }
        return text
    }

    var warnings: [String] {
        var lines: [String] = []
        if activity.published && activity.denied { lines.append("Publication evidence conflicts. Check the destination.") }
        if report.conflictingResult || totals.conflict || !totals.invalidScopes.isEmpty || statusConflict {
            lines.append("Conflicting evidence. Affected results cannot be confirmed.")
        }
        if report.truncated { lines.append("The log was truncated. Some evidence may be missing.") }
        if (finish?.droppedEvents ?? 0) > 0 { lines.append("Some events were dropped.") }
        if activity.technicalLoss { lines.append("Technical logging was unavailable.") }
        if activity.observationLoss { lines.append("Some observations were lost or damaged.") }
        if report.overflow > 0 { lines.append("More findings are available in All events.") }
        if report.issues.contains(where: { $0.facts.flags["eligible_at_inspection"] == false ||
            ["active", "unknown", "foreign", "incomplete"].contains($0.facts.codes["resource_state"] ?? "") ||
            $0.code == "recovery_required" || $0.code == "vscode_settings_recovery_pending" }) {
            lines.append("Recovery needs review. Preserve the recovery evidence.")
        }
        guard !active, !report.loading, !report.unavailable, !report.damaged else { return lines }
        if let status = finish?.verificationStatus ?? totals.verification {
            switch status {
            case "complete":
                if let detail = finish?.detailStatus ?? totals.details, detail != "complete" {
                    lines.append("Verification details: " + LogLabels.words(detail) + ".")
                }
            case "not_applicable": break
            case "not_run": if operation == .restoreExecute { lines.append("Verification did not run.") }
            case "incomplete": lines.append("Verification was interrupted or incomplete.")
            default: lines.append("Verification: " + LogLabels.words(status) + ".")
            }
        } else if operation == .restoreExecute { lines.append("Verification status is unknown.") }
        if let comparison = totals.comparison, comparison != "no_differences_detected" {
            lines.append("Check: " + LogLabels.words(comparison) + ".")
        }
        if operation == .restoreExecute && !areas.contains(where: { $0.id == "app-store" }),
           let manual = totals.counts["manual"]?["manual_count"], manual > 0 {
            lines.append(manual == 1 ? "One app requires manual installation." : "\(manual) apps require manual installation.")
        }
        if operation == .environmentCompare, let check = totals.counts["comparison"] {
            let values = ["missing", "differing", "extra", "unverified", "unresolved", "warning_count"].compactMap { key -> String? in
                guard let count = check[key], count > 0 else { return nil }
                return "\(count) " + (key == "warning_count" ? (count == 1 ? "warning" : "warnings") : key)
            }
            if !values.isEmpty { lines.append(values.joined(separator: " · ")) }
        }
        if let counts = totals.counts["verification"] {
            for key in ["unverified_count", "unresolved_count", "mismatch_count"] where (counts[key] ?? 0) > 0 {
                if key != "mismatch_count" || matched == nil { lines.append(report.verificationIssues[key] ?? "Review Verification.") }
            }
        }
        return lines
    }

    var limitations: [String] {
        var result: [String] = []
        if report.unavailable { return ["The saved log could not be read."] }
        if report.damaged { result.append("Damaged records. Only the readable prefix is available.") }
        if activity.header?.schema == 1 { result.append("This legacy format has no integrity check. This alone does not indicate data loss.") }
        if report.truncated { result.append("The log was truncated.") }
        if activity.skipped > 0 { result.append("Saved skip markers: \(activity.skipped)") }
        if activity.omitted > 0 { result.append("Events with omitted evidence: \(activity.omitted)") }
        if activity.missingPredicates > 0 { result.append("Shell checks without a recorded predicate: \(activity.missingPredicates)") }
        if limited, let dropped = finish?.droppedEvents { result.append("Dropped events: \(dropped)") }
        for (key, value) in (finish?.losses ?? [:]).sorted(by: { $0.key < $1.key }) where key != "dropped" && value > 0 {
            result.append(LogLabels.words(key) + ": \(value)")
        }
        if !active && finish == nil { result.append("No confirmed process result is available.") }
        if limited && result.isEmpty { result.append("The log is incomplete. The cause was not recorded.") }
        return result
    }
}

extension LogOverview {
    var denialConfirmed: Bool {
        activity.denied && !activity.published && !report.damaged && !report.conflictingResult && finish?.terminalValid == true
    }

    var stoppedPhase: (label: String, value: String)? {
        guard !active, !report.unavailable, !report.loading, !report.damaged,
              finish?.failedBeforeLaunch != true, finish?.eventType != "completed" else { return nil }
        if let phase = OperationLogPresentation.phase(activity.openPhase) { return ("Stopped during", phase) }
        if areas.isEmpty, let phase = OperationLogPresentation.phase(activity.lastPhase) {
            return ("Last recorded phase", phase)
        }
        return nil
    }

    var executionLinks: [LogPosition] {
        let sources = overall.flatMap(\.locations) + (activity.publication.map { [$0] } ?? [])
        return Set(sources).sorted { $0.ordinal < $1.ordinal }
    }

    private var result: OperationLogRecord? {
        guard !invalid, !report.unavailable, !active, finish?.terminalValid == true,
              finish?.eventType == "completed" else { return nil }
        return report.summaries.first { $0.kind == .event && $0.eventType == "result" }
    }
    var decision: String? {
        guard operation == .secureRestoreCompare || operation == .secureCheckCompare else { return nil }
        return result?.facts?.codes["decision"]
    }
    var readiness: Bool? {
        guard operation == .restorePrepare, let result else { return nil }
        let values = (result.evidence ?? []).filter { $0.codes["section"] == "readiness" }.compactMap { $0.flags["ready"] }
        return values.isEmpty ? nil : values.allSatisfy { $0 }
    }

    static func cause(_ code: String?) -> String? {
        switch code {
        case "stale_prepared_capture": "The previous scan was out of date."
        case "stale_plan": "The previous Preview was out of date."
        case "invalid_selection": "The selection was invalid."
        case "bundle_invalid": "The saved environment was invalid."
        case "bundle_unavailable": "The saved environment was unavailable."
        case "unsupported_bundle": "The saved environment format was unsupported."
        case "publication_cleanup_failed": "Cleanup failed after publication."
        case "publication_failed": "Publication failed."
        case "recovery_required": "Recovery needs review."
        case "reference_changed": "The reference environment changed."
        case "internet_required": "An internet connection was required."
        case "preview_failed": "The planned changes could not be determined."
        case "observation_failed": "The current state could not be determined."
        case "internal_error": "An internal error was recorded."
        default: nil
        }
    }

    var captureDifference: String? {
        guard operation == .captureExecute, primary?.code == "stale_prepared_capture",
              let codes = primary?.facts.codes, let check = codes["capture_check"] else { return nil }
        let area = codes["domain"].map { LogLabels.area($0) + " · " } ?? ""
        if check == "source_recheck" { return area + "The source could not be confirmed on recheck." }
        guard check == "prepared_capture_id" else { return nil }
        let subject: String
        switch codes["discrepancy"] {
        case "selection": subject = "The selection differed from the scan."
        case "inventory": subject = "The inventory differed from the scan."
        case "selected_source": subject = "The selected source differed from the scan."
        case "unselected_source": subject = "An unselected source differed from the scan."
        case "shell_dependencies": subject = "Shell dependencies differed from the scan."
        case "shell_observation": subject = "The Shell observation differed from the scan."
        case "ssh_identity": subject = "The SSH identity observation differed from the scan."
        case "script_consent": subject = "Script consent differed from the scan."
        case "application_precedence": subject = "Application precedence differed from the scan."
        case "observation_failed": subject = "The source could not be checked."
        default: subject = "The prepared selection could not be confirmed."
        }
        return area + subject
    }

    // Display only evidence for this operation. Process completion alone cannot
    // establish a comparison, a plan, or publication.
    var resultText: String? {
        guard !active, !report.loading, !report.unavailable, !report.damaged, !report.conflictingResult else { return nil }
        if let primary {
            if let message = Self.cause(primary.code) { return message }
            if areas.isEmpty { return "The log does not establish a more specific cause." }
        }
        if finish?.terminalValid != true && finish?.failedBeforeLaunch != true {
            return "The final result could not be confirmed."
        }
        guard finish?.eventType == "completed", !invalid else { return nil }
        switch operation {
        case .capturePrepare, .bundleInspect:
            let counts = totals.counts["selection"]
            var values: [String] = []
            if let n = counts?["selected_items"] ?? counts?["selected_count"] { values.append("\(n) selected " + (n == 1 ? "item" : "items")) }
            if let n = counts?["selected_domains"] { values.append("\(n) selected " + (n == 1 ? "area" : "areas")) }
            if !activity.scanLimits.isEmpty {
                values.append("Partial scan · " + activity.scanLimits.sorted().map(LogLabels.area).joined(separator: ", "))
            }
            if !values.isEmpty { return values.joined(separator: " · ") }
            return operation == .capturePrepare ? "The scan result is unavailable in this log." : "The saved environment was inspected."
        case .restorePrepare:
            var values: [String] = []
            if let n = totals.counts["plan"]?["planned_count"] { values.append("\(n) planned " + (n == 1 ? "action" : "actions")) }
            if let n = totals.counts["manual"]?["manual_count"], n > 0 { values.append("\(n) manual " + (n == 1 ? "installation" : "installations")) }
            if readiness == false { values.append("Prerequisites were not met.") }
            return values.isEmpty ? "The plan is unavailable in this log." : values.joined(separator: " · ")
        case .secureRestoreCompare, .secureCheckCompare:
            switch decision {
            case "all_match": return areas.isEmpty ? "The compared SSH keys matched." : nil
            case "conflict": return areas.isEmpty ? "An SSH key conflict requires review." : nil
            case "import_required": return "The comparison identified keys requiring import."
            default: return areas.isEmpty ? "The comparison result is unavailable in this log." : nil
            }
        case .environmentCompare:
            if totals.comparison == "no_differences_detected" { return areas.isEmpty ? "No differences detected." : nil }
            return totals.comparison == nil && matched == nil ? "The comparison result is unavailable in this log." : nil
        case .sshRestoreReview: return result?.facts?.codes["status"] == "reviewed" ? "SSH references reviewed." : nil
        default: return nil
        }
    }

    static func mismatchText(_ count: Int) -> String {
        switch count {
        case 1: "one mismatch"
        case 2: "two mismatches"
        default: "\(count) mismatches"
        }
    }

    var nextStep: String? {
        guard !active, !report.loading, !report.unavailable, !report.damaged else { return nil }
        // Recovery and uncertain side effects take priority over ordinary advice.
        if let urgent = report.issues.first(where: { issue in
            let facts = issue.facts
            return facts.flags["eligible_at_inspection"] == false || facts.flags["unknown_consequences"] == true ||
                facts.flags["cleanup_failed"] == true || facts.codes["effect_status"] == "unknown" ||
                ["active", "unknown", "foreign", "incomplete"].contains(facts.codes["resource_state"] ?? "") ||
                ["privileged_lifecycle_unknown", "vscode_settings_recovery_pending", "recovery_required"].contains(issue.code ?? "")
        })?.guidance { return urgent }
        guard !invalid, finish?.terminalValid == true else { return nil }
        if primary?.code == "stale_prepared_capture" && operation == .captureExecute {
            return "Scan again and review your selection."
        }
        if let advice = primary?.guidance, operation == .restorePrepare || operation == .restoreExecute ||
            operation == .environmentCompare { return advice }
        if operation == .capturePrepare && !activity.scanLimits.isEmpty { return "Review your selection before saving." }
        if operation == .restoreExecute, matched != nil, let n = totals.counts["verification"]?["mismatch_count"], n > 0 {
            return "Review the \(Self.mismatchText(n)) and run Check again."
        }
        if operation == .restorePrepare || operation == .restoreExecute || operation == .environmentCompare {
            return areas.flatMap(\.issues).compactMap(\.guidance).first
        }
        return nil
    }

    struct Change: Identifiable {
        let id: String
        let text: String
        let sources: [LogPosition]
        let moduleSources: [LogPosition]
        let verification: LogPosition?
    }

    private var changeAreas: [String] {
        let names = changes.map { row in
            ["homebrew-packages", "homebrew-casks"].contains(row.id) ? "Homebrew" : LogLabels.area(row.id)
        }
        return Array(Set(names)).sorted()
    }

    var workspaceSummary: [LogPosition] {
        guard activity.receipts.contains(where: { ["workspace-folders", "git-repositories"].contains($0.domain) })
        else { return [] }
        return activity.receipts.filter { $0.domain == "workspace" && $0.module }.map(\.position)
    }

    var changes: [Change] {
        let order = ["homebrew-packages", "homebrew-casks", "vscode-extensions", "git-repositories", "workspace-folders"]
        let grouped = Dictionary(grouping: activity.receipts, by: \.domain)
        let workspace = Set(workspaceSummary)
        return grouped.keys.sorted {
            (order.firstIndex(of: $0) ?? order.count, $0) < (order.firstIndex(of: $1) ?? order.count, $1)
        }.compactMap { domain in
            let entries = (grouped[domain] ?? []).filter { !workspace.contains($0.position) }
            guard !entries.isEmpty else { return nil }
            let actions = entries.filter { !$0.module }
            let modules = entries.filter(\.module)
            var labels: [String] = []
            var counts: [String: Int] = [:]
            for entry in actions {
                if let action = entry.action {
                    counts[action, default: 0] += 1
                } else { labels.append(entry.text) }
            }
            for (action, n) in counts.sorted(by: { $0.key < $1.key }) {
                let noun: String, verb: String
                switch (domain, action) {
                case ("homebrew-packages", "install"): noun = "package"; verb = "installed"
                case ("homebrew-casks", "reinstall"): noun = "app"; verb = "reinstalled"
                case ("homebrew-casks", "install"): noun = "app"; verb = "installed"
                case ("vscode-extensions", "install"): noun = "extension"; verb = "installed"
                case ("git-repositories", "clone"):
                    labels.append("\(n) " + (n == 1 ? "repository" : "repositories") + " cloned")
                    continue
                case ("workspace-folders", "create_directory"), ("workspace-folders", "create"):
                    noun = "folder"; verb = "created"
                default: labels.append("\(n) × " + LogLabels.words(action) + " succeeded"); continue
                }
                labels.append("\(n) \(noun)\(n == 1 ? "" : "s") \(verb)")
            }
            for entry in modules where actions.isEmpty || entry.text != "Change reported" {
                if !labels.contains(entry.text) { labels.append(entry.text) }
            }
            let check = domain == "vscode-settings" && !report.issues.contains(where: {
                $0.domain == domain && $0.facts.codes["conformity"] == "mismatch"
            }) ? activity.settingsCheck : nil
            if check != nil { labels.append("File contents matched.") }
            return Change(id: domain, text: labels.joined(separator: ". "), sources: actions.map(\.position),
                          moduleSources: modules.map(\.position), verification: check)
        }
    }
}

extension LogOverview {
    var executionReason: String? {
        var reasons: [String] = []
        for record in report.summaries where record.kind == .finish || record.eventType == "failed" {
            if let value = record.runtimeError ?? record.facts?.codes["code"] ?? record.facts?.codes["reason"],
               !reasons.contains(value) { reasons.append(value) }
        }
        return reasons.isEmpty ? nil : reasons.joined(separator: " · ")
    }

    var verificationLabel: String {
        if report.conflictingResult || totals.conflict || statusConflict || totals.invalidScopes.contains("verification") { return "Unknown" }
        guard let status = finish?.verificationStatus ?? totals.verification else { return "Unknown" }
        return LogLabels.words(status)
    }
}

extension LogOverview.Area {
    struct Explanation {
        let text: String
        let locations: [LogPosition]
    }

    var guidance: [String] {
        var seen = Set<String>()
        return issues.compactMap(\.guidance).filter { seen.insert($0).inserted }
    }

    private func reason(_ issue: LogOverview.Issue) -> String {
        let codes = issue.facts.codes
        if let code = issue.code { return LogOverview.cause(code) ?? LogLabels.words(code) }
        if codes["outcome"] == "failure" { return (codes["action"].map(LogLabels.words) ?? "Action") + " failed." }
        if codes["conformity"] == "mismatch" {
            if id == "app-store" { return "Verification did not confirm the app was installed." }
            if codes["predicate"] == "file_content" { return "File contents differ." }
        }
        if let predicate = codes["predicate"], let outcome = codes["conformity"] {
            return LogLabels.words(predicate) + " · " + LogLabels.words(outcome)
        }
        if let severity = codes["severity"], issue.locations.first?.type == "diagnostic_record" {
            return "Diagnostic " + severity
        }
        let fields = ["condition", "comparison_kind", "failure_class", "disposition", "outcome",
                      "conformity", "state", "severity", "status", "decision", "resource_state"]
        return fields.compactMap { codes[$0] }.first.map(LogLabels.words) ?? "Needs attention"
    }

    var explanations: [Explanation] {
        let facts = issues.map { issue -> OperationLogSummaryLinks.Fact in
            let source = issue.locations.first
            return .init(sequence: source?.sequence ?? -1,
                         eventType: canPair && source?.sequence != nil ? source?.type ?? "" : "", value: issue.facts)
        }
        return OperationLogSummaryLinks.groups(facts).map { group in
            let links = group.flatMap { index -> [LogPosition] in
                let issue = issues[index]
                return OperationLogSummaryLinks.isModule(issue.facts) ? issue.locations : sources(for: issue)
            }
            return Explanation(text: reason(issues[group[0]]), locations: links)
        }
    }
}
