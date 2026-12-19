import Combine
import Foundation

enum RestoreFlowState { case choose, inspecting, preparing, review, preview, confirming, rebuilding, result, failed, cancelled }

extension CoreRestorePreparation.Row {
    static let restartAction = "restart_process"
    var isAuxiliaryRestart: Bool { action == Self.restartAction }
}

struct RestorePreviewPresentation {
    let categories: [DisplayCategory]
    let summary: String
    let sections: [Section]
    struct Section: Identifiable {
        let id: String
        let rows: [DisplayCategory]
    }
    static func readyText(action: String) -> String {
        switch action {
        case "install": "Ready to Install"
        case "reinstall": "Ready to Repair"
        case "set_setting", "set_preference", "switch_branch": "Ready to Change"
        case "create_directory", "create", "create_workspace", "add_worktree": "Ready to Create"
        default: "Ready to Restore"
        }
    }
    static func state(_ row: DisplayCategory) -> String {
        if row.items.isEmpty || row.items.contains(where: { ![DisplayStatus.matching, .ready].contains($0.status) }) { return "Needs Attention" }
        return row.items.contains { $0.status == .ready } ? "Changes Planned" : "Already Matches"
    }
    static func summary(changes: Int, matches: Int, attention: Int) -> String {
        "\(changes) \(changes == 1 ? "change" : "changes") · \(matches) already \(matches == 1 ? "matches" : "match") · \(attention) \(attention == 1 ? "needs" : "need") attention"
    }
    func needsAttention(_ plan: CoreRestorePreparation) -> Bool {
        plan.errorCount > 0 || !(plan.scopeWarnings ?? []).isEmpty
            || RestoreTaskPresentation(preview: self, plan: plan).automaticAttentionCount > 0
            || RestorePrerequisiteSummaryPresentation(conditions: plan.readiness.conditions, ready: plan.readiness.ready).needsAttention
    }
    init(_ prepared: CoreRestorePreparation, catalog: CoreRestoreInspection.Inventory) {
        var rows: [String: [DisplayItem]] = [:]
        var identities: [String: String] = [:]
        var order: [String] = []
        for (index, row) in prepared.plan.enumerated() {
            // Preview, Progress and Result share these requirement IDs. Keep the
            // original plan offsets for receipts, including after a restart.
            if row.isAuxiliaryRestart { continue }
            // Retained in Core evidence and category scope help, not an item or warning.
            if row.domain == "shell-zsh" && row.itemID == "scope" && row.action == "none"
                && row.disposition == "information" && row.reason == "shell_activation_unknown" { continue }
            // Core retains the dependency record, but an advisory is not another
            // configuration requirement, planned mutation or attention counter.
            if row.isSSHDependency && prepared.sshResolution?.ready == true { continue }
            if rows[row.domain] == nil { order.append(row.domain) }
            let status: DisplayStatus
            let message: String
            switch row.disposition {
            case _ where row.isSSHDependency && prepared.sshDependenciesReady:
                if prepared.effectiveSSHResolution?.dependencies.findings.contains("selected_expected") == true {
                    status = .ready; message = "Available after Secure Transfer, before SSH configuration is restored."
                } else {
                    status = .matching; message = "Referenced keys are qualified on this Mac."
                }
            case _ where row.isSSHDependency:
                status = .attention; message = "Some key references are missing or unqualified. Review SSH Configuration."
            case "pending_unlock" where row.isSecureImport:
                switch prepared.secureComparison?.decision {
                case .allMatch:
                    status = .matching; message = "All selected SSH identities already match this Mac. Nothing to restore."
                case .importRequired where prepared.secureExecutable:
                    status = .ready; message = "Some selected SSH identities are missing. Rebuild can import them without overwriting existing keys."
                case .conflict:
                    status = .attention; message = "An existing SSH identity conflicts with the saved version. No keys will be overwritten."
                case nil where prepared.recoveryBlocked:
                    status = .unverified; message = "Secure comparison is blocked until recovery is complete. Review Needs Attention."
                default:
                    status = .unverified; message = "Secure comparison is incomplete. Refresh Preview to unlock and compare the selected package."
                }
            case "satisfied": status = .matching; message = "Already Matches"
            case "planned":
                status = .ready
                switch row.action {
                case "install": message = "Will install"
                case "clone": message = "Will clone repository"
                case "add_worktree": message = "Will add linked worktree"
                case "switch_branch": message = row.headKind == "detached" ? "Will restore detached HEAD" : "Will switch branch"
                case "replace_with_backup": message = "Will replace with backup"
                case "create_directory", "create", "create_workspace": message = "Will create"
                case "set_setting", "set_preference": message = "Will restore setting"
                case "reinstall": message = "Will Repair"
                default: message = "Will Restore"
                }
            case "conflict": status = .attention; message = "Conflict: existing state differs from this requirement."
            case "blocked": status = .attention; message = "This requirement cannot currently be restored."
            case "warning": status = .attention; message = "This requirement needs attention."
            default: status = .unverified; message = "This requirement could not be inspected reliably."
            }
            let reasonMessage: String?
            switch row.reason {
            case "partial_source_coverage": reasonMessage = row.domain == "shell-zsh"
                ? ShellCommandPresentation.coverageSummary
                : "The saved SSH configuration covers only part of the source configuration."
            case "source_absent": reasonMessage = row.domain == "shell-zsh"
                ? "No Shell configuration was captured in this saved environment."
                : "No SSH configuration was captured in this saved environment."
            case "source_excluded": reasonMessage = row.domain == "shell-zsh"
                ? "The saved Shell file is not eligible for restoration."
                : "The captured SSH configuration is not eligible for restoration."
            case "shell_managed_source_prerequisite": reasonMessage = "Source is managed externally. Restore it through its manager or Workspace, then refresh."
            case "shell_dependency_prerequisite" where CoreCaptureInventoryRow.Item.isEnvironmentID(row.itemID):
                reasonMessage = "A required declaration or its startup order could not be verified."
            case "shell_dependency_prerequisite": reasonMessage = "Required file unavailable. Go Back to review Scripts, or restore it separately."
            case "shell_tool_prerequisite", "shell_tool_missing_prerequisite", "shell_tool_observation_prerequisite",
                 "shell_directory_missing_prerequisite", "shell_directory_observation_prerequisite", "shell_dependency_missing_prerequisite",
                 "shell_dependency_observation_prerequisite", "shell_operand_unsupported_prerequisite", "shell_operand_prerequisite", "shell_selection_prerequisite":
                reasonMessage = ShellCommandPresentation.dependencyExplanation(row.reason)!
            case "shell_source_prerequisite" where CoreCaptureInventoryRow.Item.isSettingID(row.itemID):
                reasonMessage = "Review the startup file for another setting, a conditional load or a dynamic command, then refresh."
            case "shell_source_prerequisite", "shell_startup_prerequisite": reasonMessage = "Source or path dependency unverified. Resolve it, then refresh."
            case "observation_failed": reasonMessage = "Current state could not be inspected reliably."
            case "vscode_settings_recovery_pending":
                reasonMessage = "A previous VS Code settings update left recovery files. Preserve the settings, backup and recovery files for review."
            case "vscode_settings_unsafe_backup_permissions":
                reasonMessage = "The existing backup has broader access than the current VS Code settings."
            case "vscode_settings_unsupported_metadata":
                reasonMessage = "The settings file or backup has metadata that cannot be preserved safely."
            case "target_conflict": reasonMessage = row.domain == "shell-zsh" && row.disposition == "blocked"
                ? (ShellDefinitionPresentation.kind(row.itemID) ?? "Alias") + " cannot be added safely. Review its source and dependencies."
                : row.domain == "shell-zsh" ? "Saved definition or dependency conflicts. Review existing files."
                : "Conflict: existing state differs from the saved environment and will be preserved."
            case "privileged_lifecycle_unknown": reasonMessage = "External work may still be running. Inspect it before another Rebuild."
            default: reasonMessage = row.reason.flatMap { CoreRestorePreparation.workspacePreviewReasons[$0] }
            }
            let environmentID = row.domain == "shell-zsh" && CoreCaptureInventoryRow.Item.isEnvironmentID(row.itemID) ? row.itemID : nil
            let selectedItem = (row.selectionItemID ?? environmentID).flatMap { id in
                catalog.inventory.first { $0.id == row.domain }?.items.first { $0.id == id }
            }
            let inventoryLabel = selectedItem?.label
            let detail = selectedItem?.environment
            let declarationHelp = detail.map { $0.explanation + " " + $0.context + " · " + $0.origin }
            let isSSHCoverage = row.domain == "ssh-configuration" && row.itemID == "scope"
                && row.disposition == "warning" && row.reason == "partial_source_coverage"
            let isShellCoverage = row.domain == "shell-zsh" && row.itemID == "scope"
                && row.disposition == "warning" && row.reason == "partial_source_coverage"
            let legacyShell = row.domain == "shell-zsh" && catalog.inventory.first(where: { $0.id == row.domain })?.selectionMode == "category"
            let rawTitle = isShellCoverage ? ShellCommandPresentation.coverageTitle : legacyShell ? "Saved Zsh file" : isSSHCoverage ? "SSH configuration coverage" : row.isSSHDependency ? "SSH key references" : row.isSecureImport ? "Encrypted SSH identity package" : inventoryLabel ?? row.displayName ?? (row.itemID.hasPrefix("opaque:") ? "Private item" : (row.itemID == "scope" ? "Selected area" : row.itemID))
            let script = row.domain == "shell-zsh" ? prepared.shellScriptCandidates?.first { "shell-script:" + $0.id == row.itemID } : nil
            let title = script.map { ShellScriptPresentation.title($0.path, paths: (prepared.shellScriptCandidates ?? []).map(\.path)) }
                ?? ShellDefinitionPresentation.title(domain: row.domain, id: row.itemID, name: rawTitle)
            identities["restore-\(index)"] = row.itemID
            let declarationAction: String?
            if let detail {
                switch (row.disposition, row.reason) {
                case ("planned", _) where CoreCaptureInventoryRow.Item.isIntegrationID(row.itemID):
                    declarationAction = row.diagnostic?.explanation ?? reasonMessage ?? ""
                case ("planned", _): declarationAction = "Missing declaration. Will restore in " + detail.origin + "."
                case ("conflict", "target_conflict") where detail.homebrewEnvironment == true:
                    declarationAction = "Review the existing Homebrew declaration in " + detail.origin + ". Rebuild will preserve it."
                case ("conflict", "target_conflict"): declarationAction = "The existing declaration differs and will be preserved."
                case ("blocked", "target_conflict"): declarationAction = "The declaration cannot be added safely at its saved location."
                default: declarationAction = ShellCommandPresentation.dependencyExplanation(row.reason,
                    predicate: CoreCaptureInventoryRow.Item.environmentPredicate(row.itemID))
                }
            } else { declarationAction = nil }
            let action = declarationAction ?? row.assistedAppStoreItem?.message ?? row.unsupportedRepairExplanation ?? row.diagnostic?.explanation ?? reasonMessage ?? (row.authorizationRequired == true ? message + " · Administrator authorization required" : message)
            let conditional = ["workspace_dependency_pending", "workspace_commit_after_clone", "git_ssh_restore_pending"].contains(row.reason ?? "")
            rows[row.domain, default: []].append(DisplayItem(id: "restore-\(index)", title: title, status: status, action: action, reason: row.reason, restoreReadyText: status == .ready ? (row.isSSHDependency ? "After Secure Transfer" : conditional ? "Conditional" : Self.readyText(action: row.action)) : nil, pathHelp: declarationHelp ?? script.map { "~/" + $0.path },
                shellSettingGroup: row.domain == "shell-zsh" && CoreCaptureInventoryRow.Item.isSettingID(row.itemID)
                    ? detail?.settingGroup ?? ShellSettingGroup(referenceLabel: rawTitle) : nil))
        }
        categories = order.map { domain in
            DisplayCategory(id: domain, title: DeveloperSelectionGroup.label(domain, fallback: catalog.inventory.first { $0.id == domain }?.label ?? "Other supported state"), symbol: domain == CoreRestorePreparation.secureDomain ? "lock.shield" : "slider.horizontal.3", items: ShellDefinitionPresentation.ordered(rows[domain] ?? [], domain: domain, id: { identities[$0.id] ?? $0.id }, name: { $0.title }))
        }
        let items = categories.flatMap(\.items)
        let planned = items.filter { $0.status == .ready }.count
        let satisfied = items.filter { $0.status == .matching }.count
        let attention = items.filter { ![.ready, .matching].contains($0.status) }.count
        summary = Self.summary(changes: planned, matches: satisfied, attention: attention)
        let domainRows = categories
        let ordinarySections: [Section] = RestorePresentationSection.project(catalog.groups).compactMap { section in
            var projected: [DisplayCategory] = []
            for group in section.groups {
                if group.id == "macOS Settings" {
                    let selected = domainRows.filter { group.domains.contains($0.id) }
                    if !selected.isEmpty {
                        projected.append(DisplayCategory(id: group.id, title: group.id, symbol: "slider.horizontal.3",
                            items: selected.flatMap { category in category.items.map { item in
                                DisplayItem(id: item.id, title: category.title + " · " + item.title, status: item.status, action: item.action, reason: item.reason, restoreReadyText: item.restoreReadyText)
                            } }))
                    }
                }
            }
            projected += section.areas(in: catalog.inventory).filter { area in
                !section.groups.contains { $0.id == "macOS Settings" && $0.domains.contains(area.id) }
            }.compactMap { area in domainRows.first { $0.id == area.id } }
            return projected.isEmpty ? nil : Section(id: section.id, rows: projected)
        }
        sections = ordinarySections + (categories.first { $0.id == CoreRestorePreparation.secureDomain }.map { [Section(id: "SSH Keys", rows: [$0])] } ?? [])
    }
}

// Operation-local presentation scope. Only domain scope completion confirms a whole row.
struct RestoreProgressRow {
    let id: String
    let title: String
    let domains: Set<String>
    let hasAttention: Bool
    let itemNames: [String: [String: String]]

    static func title(for row: DisplayCategory, plan: CoreRestorePreparation) -> String {
        guard row.id == "shell-zsh" else { return row.title }
        let shell = DeveloperSelectionGroup.shell.title
        var titles = Set<String>()
        let requirements = plan.plan.filter { $0.domain == row.id && $0.itemID != "scope" }
        let pending = requirements.filter { $0.disposition != "satisfied" }
        for entry in pending.isEmpty ? requirements : pending {
            if ShellDefinitionPresentation.kind(entry.itemID) != nil { titles.insert("Aliases & Functions") }
            else if entry.itemID.hasPrefix("shell-script:") { titles.insert("Scripts") }
            else if CoreCaptureInventoryRow.Item.isSettingID(entry.itemID) { titles.insert(DeveloperSelectionGroup.settingsTitle) }
            else if CoreCaptureInventoryRow.Item.isIntegrationID(entry.itemID) { titles.insert(DeveloperSelectionGroup.integrationsTitle) }
            else if CoreCaptureInventoryRow.Item.isEnvironmentID(entry.itemID) { titles.insert("Variables & PATH") }
            else { titles.insert(row.title == DeveloperSelectionGroup.settingsTitle ? DeveloperSelectionGroup.settingsTitle : shell) }
        }
        return titles.count == 1 ? titles.first! : shell
    }

    static func freeze(preview: RestorePreviewPresentation, plan: CoreRestorePreparation) -> [Self] {
        preview.sections.flatMap(\.rows).compactMap { row in
            let itemIDs = Set(row.items.map(\.id))
            let rowDomains = Set(preview.categories.filter { category in
                category.items.contains { itemIDs.contains($0.id) }
            }.map(\.id))
            let relevant = plan.plan.filter { rowDomains.contains($0.domain) && $0.disposition != "satisfied" }
            guard !relevant.isEmpty else { return nil }
            var names: [String: [String: String]] = [:]
            for (index, entry) in plan.plan.enumerated() where rowDomains.contains(entry.domain) && entry.disposition != "satisfied" {
                guard entry.itemID != "scope", !entry.itemID.hasPrefix("opaque:") else { continue }
                if entry.isAuxiliaryRestart {
                    names[entry.domain, default: [:]][entry.itemID] = "Restart " + entry.itemID
                    continue
                }
                guard let item = preview.categories.flatMap(\.items).first(where: { $0.id == "restore-\(index)" }),
                      item.title != "Private item" else { continue }
                names[entry.domain, default: [:]][entry.itemID] = item.title
            }
            return Self(id: row.id, title: title(for: row, plan: plan), domains: Set(relevant.map(\.domain)),
                        hasAttention: relevant.contains { $0.isSecureImport ? !plan.secureExecutable : $0.disposition != "planned" }, itemNames: names)
        }
    }
    func project(events: [CoreEvent]) -> DisplayItem {
        if id == CoreRestorePreparation.secureDomain {
            let evidence = CoreSecureRestoreEvidence(events: events)
            let latest = events.last { $0.phase == "secure_import" || $0.type == "secure_challenge_waiting" || $0.type == "secure_publication_started" }
            let status: DisplayStatus
            let message: String
            if evidence.verified { status = .complete; message = "Verified" }
            else if hasAttention || evidence.available && evidence.operation?["outcome"]?.string != "success" {
                status = .attention; message = "Needs Attention"
            } else if evidence.available || latest?.type == "phase_completed" {
                status = .working; message = "Awaiting Verification"
            } else if latest?.type == "secure_challenge_waiting" {
                status = .working; message = "Awaiting Secure Input"
            } else if latest != nil { status = .working; message = "Importing" }
            else { status = .waiting; message = "Waiting" }
            return DisplayItem(id: id, title: title, status: status, action: message,
                               restoreActivity: status == .working ? message : nil)
        }
        var states: [String: DisplayStatus] = [:]
        var active: [String: (id: String, text: String)] = [:]
        for event in events where ["execution_event", "operation_record"].contains(event.type) {
            guard let domain = event.data?["domain"]?.string,
                  let state = event.data?["state"]?.string ?? event.data?["outcome"]?.string else { continue }
            // Workspace's production module owns both folders and repositories.
            let targets = domain == "workspace" ? domains.intersection(["workspace-folders", "git-repositories", "vscode-workspaces"]) : domains.intersection([domain])
            for target in targets {
                let itemID = event.data?["item_id"]?.string
                if event.type == "operation_record" {
                    if active[target]?.id == itemID { active[target] = nil }
                    if state == "failure" || (state == "skipped" && ["dependency_failed", "cask_execution_requirements_unsupported"].contains(event.data?["reason"]?.string ?? "")) { states[target] = .attention }
                    continue
                }
                if state == "applying" {
                    active[target] = nil
                    if let itemID, let name = itemNames[target]?[itemID],
                       let action = event.data?["action"]?.string {
                        let verb: String?
                        switch action {
                        case "install": verb = "Installing"
                        case "reinstall": verb = "Repairing"
                        case "set_setting", "set_preference": verb = "Restoring"
                        case CoreRestorePreparation.Row.restartAction:
                            active[target] = (itemID, name + "…")
                            verb = nil
                        case "create", "create_directory", "create_workspace": verb = "Creating"
                        case "clone": verb = "Cloning"
                        case "add_worktree": verb = "Adding worktree"
                        case "switch_branch": verb = "Updating HEAD for"
                        default: verb = nil
                        }
                        if let verb { active[target] = (itemID, "\(verb) \(name)…") }
                    }
                } else if itemID == "scope" || active[target]?.id == itemID {
                    active[target] = nil
                }
                if ["warning", "failed", "conflict", "blocked", "cancelled", "interrupted"].contains(state) {
                    states[target] = .attention
                } else if states[target] != .attention {
                    if ["changed", "already_satisfied", "satisfied"].contains(state), event.data?["item_id"]?.string == "scope" {
                        states[target] = .complete
                    } else if ["started", "applying", "verifying", "changed", "already_satisfied", "satisfied"].contains(state), states[target] != .complete {
                        states[target] = .working
                    }
                }
            }
        }
        let status: DisplayStatus
        if hasAttention || states.values.contains(.attention) { status = .attention }
        else if domains.allSatisfy({ states[$0] == .complete }) { status = .complete }
        else if states.values.contains(.working) || states.values.contains(.complete) { status = .working }
        else { status = .waiting }
        let activity = domains.sorted().compactMap { active[$0]?.text }.joined(separator: "\n")
        return DisplayItem(id: id, title: title, status: status,
                           action: status == .complete ? "OK" : status == .working ? "Working…" : status == .attention ? "Needs Attention" : "Waiting",
                           restoreActivity: !activity.isEmpty ? activity : nil)
    }
    static func activity(events: [CoreEvent], rows: [Self], mutationPossible: Bool) -> String {
        var current: CoreEvent?
        for event in events {
            if event.isTerminal || ["phase_started", "phase_completed"].contains(event.type) {
                current = nil
            } else if event.type == "execution_event" {
                let state = event.data?["state"]?.string ?? ""
                if ["started", "applying", "verifying"].contains(state) {
                    // Core executes sequentially; activity is reported, never inferred from the plan.
                    current = event
                } else if current?.data?["domain"] == event.data?["domain"] &&
                            (current?.data?["item_id"] == event.data?["item_id"] || event.data?["item_id"]?.string == "scope") {
                    current = nil
                }
            } else if ["operation_record", "verification_record"].contains(event.type),
                      current?.data?["domain"] == event.data?["domain"],
                      current?.data?["item_id"] == event.data?["item_id"] || event.data?["item_id"]?.string == "scope" {
                current = nil
            }
        }
        let fallback = phase(events: events, mutationPossible: mutationPossible)
        guard !fallback.hasPrefix("Verifying"), let current,
              let domain = current.data?["domain"]?.string,
              let row = rows.first(where: { $0.domains.contains(domain) ||
                  (domain == "workspace" && !$0.domains.isDisjoint(with: ["workspace-folders", "git-repositories", "vscode-workspaces"])) }) else { return fallback }
        if let text = row.project(events: [current]).restoreActivity {
            return domain == "vscode-extensions" && current.data?["action"]?.string == "install"
                ? text.replacingOccurrences(of: "Installing ", with: "Installing VS Code extension: ") : text
        }
        return row.title + "…"
    }
    static func phase(events: [CoreEvent], mutationPossible: Bool) -> String {
        if events.contains(where: { $0.data?["domain"]?.string == "verification" || $0.phase == "verification" }) {
            return "Verifying restored environment…"
        }
        return mutationPossible ? "Rebuilding environment…" : "Preparing rebuild…"
    }
}

@MainActor final class RestoreModel: ObservableObject {
    static let shared = RestoreModel(runtime: .shared)
    @Published private(set) var authorizedShellScripts: Set<String> = []
    @Published private(set) var shellParentConsent: ShellParentConsent?
    private var parentShellAliases: Set<String> {
        Set(eligibleAreas.filter { $0.id == "shell-zsh" && $0.selectionMode == "items" }.flatMap { $0.items.map(\.id) }
            .filter { !CoreCaptureInventoryRow.Item.isEnvironmentID($0) })
    }
    var shellDeclarationItems: [CoreRestoreInspection.Item] {
        selectionAreas.first { $0.id == "shell-zsh" }?.items.filter { CoreCaptureInventoryRow.Item.isEnvironmentID($0.id) } ?? []
    }
    var shellEnvironmentItems: [CoreRestoreInspection.Item] { shellDeclarationItems.filter { $0.environment?.settingGroup == nil && !CoreCaptureInventoryRow.Item.isIntegrationID($0.id) } }
    var integrationItems: [CoreCaptureInventoryRow.Item] {
        shellDeclarationItems.filter { CoreCaptureInventoryRow.Item.isIntegrationID($0.id) }.map { .init(itemID: $0.id, label: $0.label, environment: $0.environment) }
    }
    var shellSettingItems: [CoreCaptureInventoryRow.Item] {
        shellDeclarationItems.filter { $0.environment?.settingGroup != nil }.map { .init(itemID: $0.id, label: $0.label, environment: $0.environment) }
    }
    func selectShellItems(_ ids: Set<String>, included: Bool) {
        guard !busy, !runtime.isActive, state == .review else { return }
        let eligible = Set(eligibleAreas.first { $0.id == "shell-zsh" }?.items.map(\.id) ?? [])
        if included { selectedItems["shell-zsh", default: []].formUnion(ids.intersection(eligible)) }
        else { selectedItems["shell-zsh"]?.subtract(ids) }
        invalidate()
    }
    var parentShellScripts: [CoreShellScript] {
        shellScriptCandidates.filter { $0.independent == true || !Set($0.aliasIDs ?? []).isDisjoint(with: parentShellAliases) }
    }
    func selectShellParent(included: Bool, commandsOnly: Bool = false) {
        guard state == .review, !busy, !runtime.isActive else { return }
        let scripts = parentShellScripts
        let additions = scripts.filter { !authorizedShellScripts.contains($0.id) }
        if included && !additions.isEmpty {
            shellParentConsent = ShellParentConsent(aliases: parentShellAliases, candidates: scripts, newScripts: additions,
                environmentIDs: commandsOnly ? nil : Set(shellDeclarationItems.map(\.id)))
            return
        }
        shellParentConsent = nil
        if !included { authorizedShellScripts = []; invalidate() }
        if commandsOnly { selectShellItems(parentShellAliases, included: included) }
        else { selectArea("shell-zsh", included: included) }
    }
    func resolveShellParent(_ request: ShellParentConsent, choice: ShellParentConsent.Choice) {
        guard shellParentConsent?.id == request.id else { return }
        shellParentConsent = nil
        guard choice != .cancel, state == .review, !busy, !runtime.isActive,
              request.matches(aliases: parentShellAliases, candidates: parentShellScripts) else { return }
        if let ids = request.environmentIDs, ids != Set(shellDeclarationItems.map(\.id)) { return }
        if request.selectAliases { selectShellItems(parentShellAliases.union(request.environmentIDs ?? []), included: true) }
        if choice == .includeScripts {
            for script in request.newScripts { selectShellScript(script.id, included: true) }
        }
    }
    func selectAllShellScripts(included: Bool) {
        guard state == .review, !busy, !runtime.isActive else { return }
        for script in availableShellScripts { selectShellScript(script.id, included: included) }
    }
    func selectCollapsedShellScripts(included: Bool) {
        guard state == .review, !busy, !runtime.isActive else { return }
        let additions = availableShellScripts.filter { !authorizedShellScripts.contains($0.id) }
        if included && !additions.isEmpty {
            shellParentConsent = ShellParentConsent(aliases: parentShellAliases, candidates: parentShellScripts,
                newScripts: additions, selectAliases: false)
        } else { selectAllShellScripts(included: included) }
    }
    var shellScriptCandidates: [CoreShellScript] { inspection?.shellScriptCandidates ?? [] }
    var availableShellScripts: [CoreShellScript] {
        let aliases = selectedItems["shell-zsh"] ?? []
        return shellScriptCandidates.filter { $0.independent == true || !Set($0.aliasIDs ?? []).isDisjoint(with: aliases) || authorizedShellScripts.contains($0.id) }
    }
    var shellSelectionIssue: String? {
        selectedShellScripts.contains { $0.independent != true && Set($0.aliasIDs ?? []).isDisjoint(with: selectedItems["shell-zsh"] ?? []) }
            ? "This saved file needs a related alias. Select an alias or deselect the file." : nil
    }
    var standaloneShellScripts: [CoreShellScript] {
        selectedShellScripts.filter { $0.independent == true && Set($0.aliasIDs ?? []).isDisjoint(with: selectedItems["shell-zsh"] ?? []) }
    }
    private var requirementItems: [String: Set<String>] {
        var items = selectedItems
        for script in standaloneShellScripts { items["shell-zsh", default: []].insert("shell-script:" + script.id) }
        return items
    }
    var selectedShellScripts: [CoreShellScript] { availableShellScripts.filter { authorizedShellScripts.contains($0.id) } }
    private var shellScriptSelection: [String]? { shellScriptCandidates.isEmpty ? nil : authorizedShellScripts.sorted() }
    var shellScriptConsentReady: Bool { Set((preparation?.shellScripts ?? []).map(\.id)).isSubset(of: authorizedShellScripts) }
    func selectShellScript(_ id: String, included: Bool) {
        guard state == .review, !busy, !runtime.isActive, availableShellScripts.contains(where: { $0.id == id }) else { return }
        if included { authorizedShellScripts.insert(id) } else { authorizedShellScripts.remove(id) }
        invalidate()
    }
    @Published private(set) var state: RestoreFlowState = .choose
    @Published private(set) var operationID: String?
    @Published private(set) var source: URL?
    @Published private(set) var inspection: CoreRestoreInspection?
    @Published private(set) var selectedCategories: Set<String> = []
    @Published private(set) var selectedItems: [String: Set<String>] = [:]
    @Published private(set) var preparation: CoreRestorePreparation?
    @Published private(set) var preview: RestorePreviewPresentation?
    @Published private(set) var executionResult: RestoreExecutionPresentation?
    // Retained presentation inputs only; prepared-plan authorization still uses preparation.
    @Published private(set) var executionPreview: RestorePreviewPresentation?
    @Published private(set) var executionPlan: CoreRestorePreparation?
    @Published private(set) var executionStartedAt: Date?
    @Published private(set) var executionFinishedAt: Date?
    @Published private(set) var reviewCancelConfirmation = false
    @Published private(set) var stopConfirmation = false
    private var reviewCancelSource: URL?
    private var stopOperationID: String?
    private var confirmedStopRequest: RestoreStopRequest?
    @Published private(set) var forceStopConfirmation = false
    @Published private(set) var failure: String?
    @Published private(set) var technicalReason: String?
    @Published private(set) var retryingPrerequisites = false
    @Published private(set) var prerequisiteRetryMessage: String?
    let runtime: CoreRuntime
    private let location: CoreLocation?
    private var work: Task<Void, Never>?
    private var cancelRequested = false
    @Published private(set) var categoryEvidenceEvents: [CoreEvent] = []
    private var categoryEvidence: [String: CoreEvent] = [:]
    private var evidenceSubscription: AnyCancellable?
    private var evidenceSequence = 0
    var categoryPresentationEvents: [CoreEvent] {
        (categoryEvidenceEvents + runtime.events.filter { event in !categoryEvidenceEvents.contains(where: { $0.sequence == event.sequence }) && !["verification_record", "coverage_record", "operation_record"].contains(event.type) })
            .sorted { $0.sequence < $1.sequence }
    }

    @Published private(set) var showingAppStore = false
    enum AppStoreRefreshState { case idle, refreshing, cancelling, cancelled }
    @Published private(set) var appStoreRefreshState: AppStoreRefreshState = .idle
    private var appStoreRefreshOperationID: String?
    var isRefreshingAppStore: Bool { state == .preparing && appStoreRefreshOperationID != nil }
    var canCancelAppStoreRefresh: Bool {
        showingAppStore && isRefreshingAppStore && appStoreRefreshState == .refreshing
            && runtime.isActive && !runtime.stopping && runtime.operation == .restorePrepare
            && runtime.operationID == appStoreRefreshOperationID
    }
    var appStoreSelected: Bool {
        let plan = state == .result ? executionPlan : preparation
        if let plan { return (plan.selectedItemCounts["app-store"] ?? 0) > 0 }
        return previewSelectionState("app-store") != .none
    }
    var hasAutomaticSelection: Bool {
        includeSecure || selectedCategories.contains { $0 != "app-store" } || requirementItems.contains { $0.key != "app-store" && !$0.value.isEmpty }
    }
    var appStorePresentation: AppStoreRestorePresentation {
        if state == .result, let preview = executionPreview, let plan = executionPlan {
            return RestoreTaskPresentation(preview: preview, plan: plan, events: categoryPresentationEvents,
                result: executionResult, executing: true, operationProgress: true).appStore
        }
        if state == .preview, let preview, let preparation {
            return RestoreTaskPresentation(preview: preview, plan: preparation).appStore
        }
        return AppStoreRestorePresentation(domains: [])
    }
    func reviewAppStore() {
        guard appStoreSelected, [.preview, .result].contains(state), !busy, !runtime.isActive else { return }
        showingAppStore = true
    }
    func closeAppStore() { showingAppStore = false }
    func refreshAppStore() {
        guard showingAppStore, canPreview else { return }
        // Result recheck deliberately becomes a fresh Preview; never reuse pre-execution evidence.
        if state == .result { state = .review; executionResult = nil }
        refreshPreview(appStoreRefresh: true)
    }
    func cancelAppStoreRefresh() {
        guard canCancelAppStoreRefresh else { return }
        appStoreRefreshState = .cancelling
        runtime.cancel()
    }

    @Published private(set) var sshResolutionSupported = false
    @Published private(set) var sshReview: CoreSSHReview?
    private var sshReviewedScope: String?
    @Published private(set) var sshProposals: [String: CoreSSHApprovals.Item] = [:]
    @Published private(set) var approvedSSHReferences: Set<String> = []
    @Published private(set) var sshReviewMessage: String?
    @Published private(set) var sshReviewFailed = false
    var canReviewSSHReferences: Bool {
        sshResolutionSupported && state == .review && !busy && !runtime.isActive
            && (canonicalSelection.categories.contains("ssh-configuration") || !(canonicalSelection.items["ssh-configuration"] ?? []).isEmpty)
    }
    var privateSSHApprovals: CoreSSHApprovals? {
        guard let review = sshReview else { return nil }
        let hosts = canonicalSelection.items["ssh-configuration"] ?? []
        let all = canonicalSelection.categories.contains("ssh-configuration")
        let items = sshProposals.filter { approvedSSHReferences.contains($0.key) && (all || hosts.contains($0.value.hostID)) }
            .map(\.value).sorted { ($0.hostID, $0.index) < ($1.hostID, $1.index) }
        return items.isEmpty ? nil : CoreSSHApprovals(version: 1, bundleID: review.bundleID, items: items)
    }
    var sshReviewSelection: CoreRestoreSelection {
        // Reuse Restore's bounded whole-category wire form, scoped to SSH only.
        let compact = selection
        return .init(categories: compact.categories.filter { $0 == "ssh-configuration" },
                     items: compact.items.filter { $0.key == "ssh-configuration" })
    }
    var canRetrySSHReview: Bool {
        guard sshReviewFailed, canReviewSSHReferences, let source else { return false }
        return (try? CoreRequest(.sshRestoreReview(path: source.path, selection: sshReviewSelection)).encoded()) != nil
    }
    var sshNeedsAttention: Bool {
        guard !sshReviewScope.isEmpty else { return false }
        return sshReviewMessage != nil
    }
    var sshReviewScope: String {
        (canonicalSelection.categories.contains("ssh-configuration") ? "all" : (canonicalSelection.items["ssh-configuration"] ?? []).joined(separator: ","))
    }
    var sshReviewTrigger: String {
        sshReviewScope + (sshReviewedScope == nil ? ":new" : ":reviewed") + (canReviewSSHReferences ? ":ready" : ":busy")
    }
    func sshCorrections(for hostID: String) -> [CoreSSHReview.Item] {
        guard selectedItems["ssh-configuration"]?.contains(hostID) == true else { return [] }
        return sshReview?.items.filter { $0.hostID == hostID && $0.reason != "locked_or_invalid_identity" } ?? []
    }
    var sshCorrectionSummary: String? {
        let rows = sshReview?.items.filter { selectedItems["ssh-configuration"]?.contains($0.hostID) == true } ?? []
        guard !rows.isEmpty else { return nil }
        let approved = rows.filter { approvedSSHReferences.contains($0.id) }.count
        let remaining = rows.filter { !approvedSSHReferences.contains($0.id) }
        let advisory = CoreSSHResolution.Dependencies(version: 1, findings: remaining.map(\.status)).advisory
        let approval = approved > 0 ? "\(approved) path \(approved == 1 ? "change" : "changes") approved." : nil
        return [approval, advisory].compactMap { $0 }.joined(separator: " ")
    }
    func reviewSSHReferences(proposal: CoreSSHApprovals.Item? = nil, retry: Bool = false) {
        guard canReviewSSHReferences, let source,
              proposal != nil || (retry && canRetrySSHReview) || sshReviewedScope != sshReviewScope else { return }
        let scope = sshReviewScope
        sshReviewedScope = scope; sshReviewMessage = nil; sshReviewFailed = false
        let proposals = proposal.flatMap { item in sshReview.map { CoreSSHApprovals(version: 1, bundleID: $0.bundleID, items: [item]) } }
        let secure = proposal?.identityID != nil
        let request = CoreRequest(.sshRestoreReview(path: source.path, selection: sshReviewSelection, includeSecure: secure),
                                  restoreDestinations: secure ? privateDestinations : nil, sshApprovals: proposals)
        operationID = request.operationID
        runtime.start(request, location: location)
        work = Task {
            await runtime.waitForCompletion()
            guard self.source == source, sshReviewScope == scope, runtime.operationID == request.operationID else { return }
            if runtime.state == .completed, let review = runtime.takeSSHReview() {
                if sshReview?.bundleID != review.bundleID { sshProposals = [:]; approvedSSHReferences = [] }
                sshReview = review
                let ids = Set(review.items.map(\.id))
                sshProposals = sshProposals.filter { ids.contains($0.key) }
                approvedSSHReferences.formIntersection(ids)
                if let proposal {
                    let id = "\(proposal.hostID):\(proposal.index)"
                    if let row = review.items.first(where: { $0.id == id }), row.reference == proposal.original,
                       let qualified = row.proposal, qualified.reference == proposal.reference,
                       qualified.identityID == proposal.identityID {
                        sshProposals[id] = .init(hostID: proposal.hostID, index: proposal.index, original: proposal.original,
                            reference: qualified.reference, identityID: qualified.identityID, approved: true)
                    } else if ids.contains(id) {
                        sshReviewMessage = "The proposed key could not be qualified. The original reference is preserved."
                    }
                }
            } else {
                sshReviewFailed = true
                sshReviewMessage = runtime.error == .requestTooLarge
                    ? "The selected SSH scope exceeds the review limit. Select fewer Hosts or the whole category."
                    : "SSH reference review is unavailable. The selected configuration is unchanged."
            }
        }
    }
    func proposeSSHReference(_ reference: String?, identityID: String? = nil, for item: CoreSSHReview.Item) {
        guard canReviewSSHReferences, sshCorrections(for: item.hostID).contains(where: { $0.id == item.id }),
              identityID == nil || (includeSecure && selectedIdentityIDs.contains(identityID!)) else { return }
        approvedSSHReferences.remove(item.id); sshProposals[item.id] = nil
        invalidate()
        if let reference, reference != item.reference {
            reviewSSHReferences(proposal: .init(hostID: item.hostID, index: item.index, original: item.reference,
                reference: reference, identityID: identityID, approved: false))
        }
    }
    func approveSSHReference(_ item: CoreSSHReview.Item, approved: Bool) {
        guard canReviewSSHReferences, sshProposals[item.id] != nil,
              sshCorrections(for: item.hostID).contains(where: { $0.id == item.id }) else { return }
        if approved { approvedSSHReferences.insert(item.id) } else { approvedSSHReferences.remove(item.id) }
        invalidate()
    }
    func sshDestination(_ identity: CoreRestoreIdentityInventory.Item) -> String {
        let path = (destinationDirectories[identity.id] ?? NSHomeDirectory() + "/.ssh") + "/" + identity.name
        let home = NSHomeDirectory() + "/"
        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }
    private func clearSSHReviewStatus() { sshReviewedScope = nil; sshReviewMessage = nil; sshReviewFailed = false }
    private func clearSSHApprovals() { sshProposals = [:]; approvedSSHReferences = []; sshReview = nil; clearSSHReviewStatus() }

    @Published private(set) var secureDestinationsSupported = false
    @Published private(set) var secureIdentitySelectionSupported = false
    @Published private(set) var selectedIdentityIDs: Set<String> = []
    @Published private(set) var unlockingDestinations = false
    @Published private(set) var showingDestinations = false
    @Published private(set) var destinationInventory: CoreRestoreIdentityInventory?
    @Published private(set) var destinationDirectories: [String: String] = [:]
    @Published private(set) var destinationMessage: String?
    var canCustomizeDestinations: Bool {
        state == .review && !busy && !runtime.isActive && inspection?.secureComponent == true && secureDestinationsSupported
    }
    var privateDestinations: CoreRestoreDestinations? {
        guard includeSecure, let inventory = destinationInventory,
              secureIdentitySelectionSupported || !destinationDirectories.isEmpty else { return nil }
        return CoreRestoreDestinations(version: secureIdentitySelectionSupported ? 2 : 1, bundleID: inventory.bundleID,
            items: inventory.items.map { identity in
                let selected = selectedIdentityIDs.contains(identity.id)
                return .init(identityID: identity.id, directory: selected ? destinationDirectories[identity.id] : nil,
                             selected: secureIdentitySelectionSupported ? selected : nil)
            }.sorted { $0.identityID < $1.identityID })
    }
    var identitySelectionSummary: String? {
        guard let inventory = destinationInventory else { return nil }
        return "\(selectedIdentityIDs.count) of \(inventory.items.count) keys selected"
    }
    var allIdentitiesSelected: Bool {
        guard let inventory = destinationInventory else { return false }
        return selectedIdentityIDs.count == inventory.items.count
    }
    var hasCustomDestinations: Bool { destinationDirectories.keys.contains { selectedIdentityIDs.contains($0) } }
    var destinationSummary: String? {
        guard destinationInventory == nil || !selectedIdentityIDs.isEmpty else { return nil }
        return hasCustomDestinations ? "Custom locations configured" : "Restore to: ~/.ssh"
    }
    func selectIdentity(_ identityID: String, included: Bool) {
        guard secureIdentitySelectionSupported, state == .review, !runtime.isActive,
              destinationInventory?.items.contains(where: { $0.id == identityID }) == true else { return }
        guard selectedIdentityIDs.contains(identityID) != included else { return }
        clearSSHApprovals()
        if included { selectedIdentityIDs.insert(identityID) } else { selectedIdentityIDs.remove(identityID) }
        if selectedIdentityIDs.isEmpty { includeSecure = false }
        invalidate()
    }
    func selectAllIdentities(_ included: Bool) {
        guard secureIdentitySelectionSupported, showingDestinations, state == .review, !runtime.isActive,
              let inventory = destinationInventory else { return }
        let selected: Set<String> = included ? Set(inventory.items.map(\.id)) : []
        guard selectedIdentityIDs != selected else { return }
        clearSSHApprovals()
        selectedIdentityIDs = selected
        if selected.isEmpty { includeSecure = false }
        invalidate()
    }
    func customizeDestinations() {
        guard canCustomizeDestinations, let source else { return }
        invalidate(); destinationMessage = nil; cancelRequested = false
        unlockingDestinations = true; state = .preparing
        let request = CoreRequest(.secureRestoreInventory(path: source.path))
        operationID = request.operationID
        runtime.start(request, location: location)
        work = Task {
            await runtime.waitForCompletion()
            unlockingDestinations = false
            guard self.source == source, runtime.operationID == request.operationID else { return }
            state = .review
            if runtime.state == .completed, let inventory = runtime.takeRestoreIdentityInventory() {
                if let previous = destinationInventory, previous.bundleID != inventory.bundleID {
                    // Retain the old authenticated context so a failed reopen
                    // cannot silently turn a subset into whole-package import.
                    destinationMessage = "The Bundle changed. Choose it again before customizing destinations."
                    return
                }
                // Materialize a prior whole-package opt-in; authentication alone
                // must not select identities or enable Secure Transfer.
                if destinationInventory == nil && includeSecure { selectedIdentityIDs = Set(inventory.items.map(\.id)) }
                destinationInventory = inventory; showingDestinations = true
            } else {
                destinationMessage = runtime.state == .cancelled
                    ? "Unlock cancelled. Destinations are unchanged."
                    : "The identity list could not be authenticated. Check the Bundle and passphrase, then try Customize again."
            }
        }
    }
    func dismissDestinations() { showingDestinations = false }
    func setDestination(_ directory: String?, for identityID: String) {
        guard showingDestinations, state == .review, !runtime.isActive,
              selectedIdentityIDs.contains(identityID),
              destinationInventory?.items.contains(where: { $0.id == identityID }) == true else { return }
        guard destinationDirectories[identityID] != directory else { return }
        clearSSHApprovals()
        destinationDirectories[identityID] = directory
        invalidate()
    }
    private func clearDestinations() {
        clearSSHApprovals(); sshReview = nil; sshReviewMessage = nil; sshReviewFailed = false
        destinationInventory = nil; selectedIdentityIDs = []; destinationDirectories = [:]; destinationMessage = nil
        showingDestinations = false; unlockingDestinations = false
    }

    @Published private(set) var includeSecure = false
    func selectSecureTransfer(_ included: Bool) {
        guard state == .review, !busy, !runtime.isActive, inspection?.secureComponent == true else { return }
        if included, selectedIdentityIDs.isEmpty, let inventory = destinationInventory {
            selectedIdentityIDs = Set(inventory.items.map(\.id))
        }
        if includeSecure != included { clearSSHApprovals() }
        includeSecure = included
        invalidate()
    }

    var busy: Bool { retryingPrerequisites || state == .inspecting || state == .preparing || state == .confirming || state == .rebuilding }
    var areas: [CoreRestoreInspection.Area] { inspection?.restoreSelection?.inventory ?? [] }
    var selectionAreas: [CoreRestoreInspection.Area] {
        RestoreSelectionPresentation.includedAreas(inspection).map { area in
            guard area.id == "shell-zsh", area.selectionMode == "items" else { return area }
            return CoreRestoreInspection.Area(domain: area.domain, label: area.label, selectionMode: area.selectionMode,
                availability: area.availability, sourcePresent: area.sourcePresent, captureSelected: area.captureSelected,
                reason: area.reason, items: area.items.filter { !$0.id.hasPrefix("shell-script:") })
        }
    }
    var eligibleAreas: [CoreRestoreInspection.Area] { selectionAreas.filter(\.selectable) }
    private var defaultAreas: [CoreRestoreInspection.Area] {
        eligibleAreas.filter { CaptureHierarchy.ordinaryGroups.contains(WorkspacePresentationTaxonomy.group(for: $0.id)) }
    }
    var groups: [CoreRestoreInspection.Group] { inspection?.restoreSelection?.groups ?? [] }
    var selection: CoreRestoreSelection {
        let whole = areas.filter { $0.selectionMode == "items" && selectionState($0) == .all && $0.id != "shell-zsh" }.map(\.id)
        return CoreRestoreSelection(categories: selectedCategories.union(whole).sorted(),
            items: requirementItems.filter { !$0.value.isEmpty && !whole.contains($0.key) }.mapValues { $0.sorted() })
    }
    var canonicalSelection: CoreRestoreSelection {
        CoreRestoreSelection(categories: selectedCategories.sorted(), items: requirementItems.filter { !$0.value.isEmpty }.mapValues { $0.sorted() })
    }
    var selectedAreaCount: Int {
        guard [2, 3, 4, 5, 6].contains(inspection?.requiredFeatures?["shell-state"] ?? 0) else {
            return selectedCategories.count + requirementItems.filter { !$0.value.isEmpty }.count
        }
        return CoreCaptureCounts.domains(categories: selectedCategories, items: selectedItems, scripts: authorizedShellScripts)
    }
    var selectedItemCount: Int { requirementItems.values.reduce(0) { $0 + $1.count } }
    var selectionCategoryCounts: (fully: Int, partially: Int, notSelected: Int) {
        var states = eligibleAreas.map(selectionState)
        if !shellDeclarationItems.isEmpty {
            states = eligibleAreas.filter { $0.id != "shell-zsh" }.map(selectionState)
            let selected = selectedItems["shell-zsh"] ?? []
            for ids in [Array(parentShellAliases), shellEnvironmentItems.map(\.id), shellSettingItems.map(\.itemID), integrationItems.map(\.itemID)] where !ids.isEmpty {
                states.append(SelectionState.summarize(selected: selected, children: ids))
            }
            if !parentShellScripts.isEmpty {
                states.append(SelectionState.summarize(selected: authorizedShellScripts, children: parentShellScripts.map(\.id)))
            }
        }
        return states.reduce(into: (fully: 0, partially: 0, notSelected: 0)) { counts, state in
            switch state {
            case .all: counts.fully += 1
            case .mixed: counts.partially += 1
            case .none: counts.notSelected += 1
            }
        }
    }
    var categorySelectionSummary: String {
        let counts = selectionCategoryCounts
        return [(counts.fully, "fully selected"), (counts.partially, "partially selected"),
                (counts.notSelected, "not selected")].filter { $0.0 > 0 }
            .map { "\($0.0) \($0.0 == 1 ? "category" : "categories") \($0.1)" }.joined(separator: " · ")
    }
    var selectionSummary: String {
        if includeSecure && selectedAreaCount == 0 { return "SSH Keys selected" }
        return switch bulkState {
        case .all:
            (inspection?.secureComponent == true && (!includeSecure || (destinationInventory != nil && !allIdentitiesSelected)))
                || parentShellScripts.contains { !authorizedShellScripts.contains($0.id) }
                ? "Some items excluded" : "Everything selected"
        case .mixed: "Some items excluded"
        case .none: "Nothing selected"
        }
    }
    var bulkState: SelectionState {
        let available = eligibleAreas
        if !available.isEmpty && available.allSatisfy({ selectionState($0) == .all }) { return .all }
        if available.isEmpty && !parentShellScripts.isEmpty && parentShellScripts.allSatisfy({ authorizedShellScripts.contains($0.id) }) { return .all }
        return selectedAreaCount == 0 ? .none : .mixed
    }
    var canPreview: Bool { shellSelectionIssue == nil && shellParentConsent == nil && !busy && !runtime.isActive && (selectedAreaCount > 0 || includeSecure) && source != nil && inspection != nil }
    var previewNeedsRefresh: Bool {
        preparation.map { $0.selection != canonicalSelection || $0.includeSecure != includeSecure } ?? false
    }
    var ready: Bool {
        guard !previewNeedsRefresh, state == .preview, let plan = preparation, plan.readiness.ready, plan.sshDependenciesReady, plan.errorCount == 0 else { return false }
        return !plan.plan.contains { row in
            // A conflict with no proposed action is retained by the existing
            // consumer; environmental blockers are owned by Core readiness.
            if row.isSecureImport { return !plan.secureComparedReady }
            if plan.isItemLocalSkip(row) { return false }
            if row.disposition == "conflict" && row.action == "none" { return false }
            return ["conflict", "blocked", "unknown", "pending_unlock"].contains(row.disposition) && !plan.isItemLocalSkip(row) && row.assistedAppStoreItem == nil
        }
    }
    init(runtime: CoreRuntime, location: CoreLocation? = nil) {
        self.runtime = runtime; self.location = location
        evidenceSubscription = runtime.$events.sink { [weak self] events in
            guard let self, self.state == .rebuilding else { return }
            var changed = false
            for event in events where event.sequence > self.evidenceSequence {
                self.evidenceSequence = event.sequence
                if event.operationID == self.runtime.operationID && event.data?["state"]?.string == "graceful_stop_unavailable" && self.confirmedStopRequest?.force == false {
                    self.confirmedStopRequest = nil
                }
                if self.includeSecure && (event.phase == "secure_import" || ["secure_challenge_waiting", "secure_publication_started"].contains(event.type)) {
                    self.categoryEvidence["secure:" + event.type + ":" + (event.phase ?? "")] = event
                    changed = true
                }
                guard ["verification_record", "coverage_record", "operation_record"].contains(event.type),
                      let domain = event.data?["domain"]?.string, let item = event.data?["item_id"]?.string else { continue }
                let key = [event.type, domain, item, event.data?["predicate"]?.string ?? "", event.data?["action"]?.string ?? ""].joined(separator: "|")
                self.categoryEvidence[key] = event
                changed = true
            }
            if changed { self.categoryEvidenceEvents = self.categoryEvidence.values.sorted { $0.sequence < $1.sequence } }
        }
    }
    var canRebuild: Bool {
        ready && !runtime.isActive && preparation?.sshDependenciesReady == true && preparation?.hasComparedExecutableChanges == true
            && preparation?.selection == canonicalSelection && preparation?.includeSecure == includeSecure
    }

    var mutationPossible: Bool {
        runtime.mutationMayHaveStarted == true || runtime.events.contains { $0.phase == "bootstrap" || $0.type == "execution_event" }
    }
    private var progressScope: [RestoreProgressRow] = []
    var activity: String {
        if runtime.secureCancellationRequested { return "Cancelling secure input… Awaiting the Rebuild outcome." }
        return RestoreProgressRow.activity(events: runtime.events, rows: progressScope, mutationPossible: mutationPossible)
    }
    var executionActivities: [DisplayItem] {
        progressScope.map { $0.project(events: categoryPresentationEvents) }
    }
    private func executeRequest(source: URL, plan: CoreRestorePreparation) -> CoreRequest {
        CoreRequest(.restoreExecute(path: source.path, disabledGroups: [], includeSecure: includeSecure,
            preparedID: plan.preparedPlanID, selection: selection, secureComparison: plan.secureComparison),
            restoreDestinations: privateDestinations, sshApprovals: privateSSHApprovals,
            shellScriptIDs: (plan.shellScripts ?? []).map(\.id), shellScriptSelection: shellScriptSelection,
            starshipActivationIDs: plan.starshipActivationIDs ?? [], expectedPlanComponents: plan.planDiagnostics)
    }
    func requestRebuild() {
        guard canRebuild, let source, let plan = preparation else { return }
        do {
            // Encode the complete proposed request, including pending consent IDs.
            // No manifest is written and no authorization is granted here.
            _ = try executeRequest(source: source, plan: plan).wire()
        } catch CoreRuntimeError.requestTooLarge {
            fail("This selection exceeds Core’s request size limit. Review Selection before rebuilding.", code: "request_too_large")
            return
        } catch {
            fail("Rebuild Preview did not provide consistent evidence. Refresh Preview before rebuilding.", code: "invalid_result")
            return
        }
        state = .confirming
    }
    func cancelRebuildConfirmation() { if state == .confirming { state = .preview } }
    func confirmRebuild() {
        guard state == .confirming, shellScriptConsentReady, !runtime.isActive, let source, let plan = preparation, let preview,
              plan.readiness.ready, plan.sshDependenciesReady, plan.errorCount == 0, plan.hasComparedExecutableChanges, plan.selection == canonicalSelection, plan.includeSecure == includeSecure,
              !includeSecure || plan.secureComparedReady else { return }
        let request = executeRequest(source: source, plan: plan)
        progressScope = RestoreProgressRow.freeze(preview: preview, plan: plan)
        executionPreview = preview; executionPlan = plan
        executionStartedAt = Date(); executionFinishedAt = nil
        categoryEvidence = [:]; categoryEvidenceEvents = []; evidenceSequence = 0
        confirmedStopRequest = nil
        executionResult = nil; dismissStopConfirmation(); state = .rebuilding
        // Start synchronously so a second activation cannot launch another operation.
        operationID = request.operationID
        runtime.start(request, location: location)
        work = Task {
            await runtime.waitForCompletion()
            dismissStopConfirmation()
            executionFinishedAt = Date()
            let terminal = runtime.termination?.terminal
            let payload = runtime.latestResult?.data ?? terminal?.data
            let names = progressScope.reduce(into: [String: [String: String]]()) { result, row in
                result.merge(row.itemNames) { previous, _ in previous }
            }
            executionResult = RestoreExecutionPresentation(runtime: runtime, payload: payload, expectedID: plan.preparedPlanID, catalog: inspection?.restoreSelection, itemNames: names, expectedDiagnostics: plan.planDiagnostics, stopRequest: confirmedStopRequest, expectedIncludeSecure: plan.includeSecure)
            invalidate(); state = .result
        }
    }
    func requestStop() {
        guard state == .rebuilding, runtime.isActive, runtime.operation == .restoreExecute,
              !runtime.stopping, !stopConfirmation, let id = runtime.operationID else { return }
        forceStopConfirmation = false
        stopOperationID = id
        stopConfirmation = true
    }
    func dismissStopConfirmation() {
        stopConfirmation = false
        stopOperationID = nil
    }
    func requestForceStop() {
        guard state == .rebuilding, runtime.isActive, !runtime.stopping, let id = runtime.operationID else { return }
        forceStopConfirmation = true; stopOperationID = id; stopConfirmation = true
    }
    func confirmStop() {
        let id = stopOperationID
        let force = forceStopConfirmation
        let pending = stopConfirmation
        dismissStopConfirmation()
        guard pending, let id, state == .rebuilding, runtime.isActive,
              runtime.operation == .restoreExecute, runtime.operationID == id, !runtime.stopping else { return }
        if force {
            confirmedStopRequest = RestoreStopRequest(operationID: id, force: true)
            runtime.cancel()
        } else if runtime.requestGracefulStop() {
            confirmedStopRequest = RestoreStopRequest(operationID: id, force: false)
        }
    }
    func checkCurrentState() {
        guard state == .result, !runtime.isActive else { return }
        state = .review; executionResult = nil; refreshPreview()
    }
    func finish() {
        guard state == .result, !runtime.isActive else { return }
        clearDestinations()
        invalidate(); progressScope = []; executionResult = nil; inspection = nil; source = nil
        executionPreview = nil; executionPlan = nil; executionStartedAt = nil; executionFinishedAt = nil
        categoryEvidence = [:]; categoryEvidenceEvents = []; evidenceSequence = 0
        selectedCategories = []; selectedItems = [:]; includeSecure = false; state = .choose
    }
    var canCancelReview: Bool { state == .review && !busy && !runtime.isActive && !runtime.stopping }
    var reviewCancellationNeedsConfirmation: Bool {
        let initial = CoreRestoreSelection(categories: defaultAreas.map(\.id).sorted(), items: [:])
        return includeSecure || selection != initial || preparation != nil || preview != nil
    }
    func requestReviewCancellation() {
        guard canCancelReview else { return }
        if reviewCancellationNeedsConfirmation { reviewCancelSource = source; reviewCancelConfirmation = true }
        else { resetReviewSession() }
    }
    func keepReviewSelection() { reviewCancelConfirmation = false; reviewCancelSource = nil }
    func confirmReviewCancellation() {
        guard canCancelReview, reviewCancelConfirmation, source == reviewCancelSource else { return }
        resetReviewSession()
    }
    private func resetReviewSession() {
        guard canCancelReview else { return }
        // Review is published only after owned inspection has finished. Other
        // owned async phases and any active shared Core operation are excluded.
        work = nil
        operationID = nil
        clearDestinations()
        invalidate(); source = nil; inspection = nil; selectedCategories = []; selectedItems = [:]; includeSecure = false
        failure = nil; technicalReason = nil; prerequisiteRetryMessage = nil; retryingPrerequisites = false
        cancelRequested = false; reviewCancelConfirmation = false; reviewCancelSource = nil; stopConfirmation = false; stopOperationID = nil
        executionResult = nil; executionPreview = nil; executionPlan = nil
        executionStartedAt = nil; executionFinishedAt = nil; progressScope = []
        categoryEvidence = [:]; categoryEvidenceEvents = []; evidenceSequence = 0
        state = .choose
    }
    func selectionState(_ area: CoreRestoreInspection.Area) -> SelectionState {
        guard area.selectable else { return .none }
        return area.selectionMode == "category" ? (selectedCategories.contains(area.id) ? .all : .none)
            : SelectionState.summarize(selected: selectedItems[area.id] ?? [], children: area.items.map(\.id))
    }
    func groupState(_ group: CoreRestoreInspection.Group) -> SelectionState {
        let children = eligibleAreas.filter { group.domains.contains($0.id) }
        if !children.isEmpty && children.allSatisfy({ selectionState($0) == .all }) { return .all }
        return children.contains { selectionState($0) != .none } ? .mixed : .none
    }
    func choose(_ url: URL) {
        guard !busy, !runtime.isActive else { return }
        keepReviewSelection()
        operationID = nil
        cancelRequested = false
        showingAppStore = false
        appStoreRefreshState = .idle
        clearDestinations(); secureDestinationsSupported = false; secureIdentitySelectionSupported = false
        source = url; inspection = nil; selectedCategories = []; selectedItems = [:]; includeSecure = false
        invalidate(); failure = nil; technicalReason = nil
        guard url.isFileURL, url.pathExtension.lowercased() == "mbt" else {
            fail("Choose a Macseed saved environment (.mbt).", code: nil); return
        }
        state = .inspecting
        work = Task {
            guard await receive(CoreRequest(.capabilities)) else { return }
            guard runtime.capabilities?.supportsRestoreSelection == true else {
                fail("Rebuild selection is unavailable in this build. Use a compatible Macseed version.", code: nil); return
            }
            let capabilities = runtime.capabilities
            sshResolutionSupported = runtime.capabilities?.supportsSSHResolution == true
            secureDestinationsSupported = runtime.capabilities?.supportsSecureRestoreDestinations == true
            secureIdentitySelectionSupported = runtime.capabilities?.supportsSecureRestoreSelection == true
            guard await receive(CoreRequest(.bundleInspect(path: url.path))) else { return }
            do {
                guard let result = runtime.latestResult else { throw CoreRuntimeError.malformedEvent }
                let data = try result.decodeData(CoreRestoreInspection.self)
                if !data.canRestore(using: capabilities) {
                    fail("This version of Macseed cannot rebuild the requirements in this saved environment.", code: "unsupported_bundle")
                    return
                }
                try data.validate(); inspection = data; state = .review
                for area in defaultAreas { updateDraftArea(area, included: true) }
            } catch { fail("The saved environment could not be inspected reliably.", code: "invalid_result") }
        }
    }
    func selectArea(_ id: String, included: Bool) {
        guard !busy, !runtime.isActive, let area = eligibleAreas.first(where: { $0.id == id }) else { return }
        updateDraftArea(area, included: included)
        invalidate(); state = .review
    }
    private func updateDraftArea(_ area: CoreRestoreInspection.Area, included: Bool) {
        let previousSSHScope = sshReviewScope
        let id = area.id
        if area.selectionMode == "category" {
            if included { selectedCategories.insert(id) } else { selectedCategories.remove(id) }
        } else {
            selectedItems[id] = included ? Set(area.items.map(\.id)) : nil
        }
        if sshReviewScope != previousSSHScope { clearSSHReviewStatus() }
    }
    func selectPreviewDomain(_ id: String, included: Bool) {
        guard state == .preview, !runtime.isActive else { return }
        let scope = areas.first(where: { $0.id == id }).map { [$0] }
            ?? groups.first(where: { $0.id == id }).map { group in areas.filter { group.domains.contains($0.id) } }
            ?? []
        for area in scope where eligibleAreas.contains(where: { $0.id == area.id }) { updateDraftArea(area, included: included) }
        // Keep the immutable accepted Preview. Only explicit Refresh invokes Core.
    }
    func previewSelectionState(_ id: String) -> SelectionState {
        if let area = areas.first(where: { $0.id == id }) { return selectionState(area) }
        if let group = groups.first(where: { $0.id == id }) { return groupState(group) }
        return .none
    }
    func selectItem(_ domain: String, item: String, included: Bool) {
        guard !busy, !runtime.isActive, let area = eligibleAreas.first(where: { $0.id == domain }),
              area.selectionMode == "items", area.items.contains(where: { $0.id == item }) else { return }
        let previousSSHScope = sshReviewScope
        if included { selectedItems[domain, default: []].insert(item) }
        else { selectedItems[domain]?.remove(item); if selectedItems[domain]?.isEmpty == true { selectedItems[domain] = nil } }
        if sshReviewScope != previousSSHScope { clearSSHReviewStatus() }
        invalidate(); state = .review
    }
    func selectGroup(_ group: CoreRestoreInspection.Group, included: Bool) {
        for area in areas where group.domains.contains(area.id) { selectArea(area.id, included: included) }
    }
    func toggleAll() {
        guard !busy, !runtime.isActive else { return }
        let included = bulkState != .all
        for area in areas { selectArea(area.id, included: included) }
    }
    @Published private(set) var installerConsent = false
    private var installerConsentPlanID: String?
    private var installerConsentNeedsRecheck = false
    private var installerConsentRetryMessage: String?
    var installerPreparationRows: [CoreRestorePreparation.Row] {
        Array((preparation?.plan.filter { $0.installerPreparationID != nil } ?? []).prefix(32))
    }
    private func dismissInstallerPreparation() {
        installerConsent = false; installerConsentPlanID = nil
        installerConsentNeedsRecheck = false; installerConsentRetryMessage = nil
    }
    func cancelInstallerPreparation() {
        let recheck = installerConsent && installerConsentNeedsRecheck && state == .preview
            && !busy && !runtime.isActive && !previewNeedsRefresh && preparation?.preparedPlanID == installerConsentPlanID
        let message = installerConsentRetryMessage
        dismissInstallerPreparation()
        if recheck { refreshPreview(retryMessage: message) }
    }
    func confirmInstallerPreparation() {
        guard installerConsent, state == .preview, !busy, !runtime.isActive, !previewNeedsRefresh,
              preparation?.preparedPlanID == installerConsentPlanID else { dismissInstallerPreparation(); return }
        let identities = installerPreparationRows.compactMap(\.installerPreparationID)
        let message = installerConsentRetryMessage
        dismissInstallerPreparation()
        guard !identities.isEmpty else { return }
        refreshPreview(installerPreparations: identities, retryMessage: message)
    }
    func checkPrerequisites(permission: () async -> RestoreAutomationPermission.Outcome = RestoreAutomationPermission.requestAccess) async {
        guard state == .preview, !installerConsent, !busy, !runtime.isActive, !previewNeedsRefresh, let plan = preparation else { return }
        prerequisiteRetryMessage = nil
        let automation = plan.readiness.conditions.contains {
            ["external_action_required", "unsupported"].contains($0.status) && $0.diagnostic?.automationPreparationAvailable == true
        }
        if automation {
            retryingPrerequisites = true
            let outcome = await permission()
            retryingPrerequisites = false
            guard preparation?.preparedPlanID == plan.preparedPlanID, !previewNeedsRefresh else { return }
            prerequisiteRetryMessage = outcome.message
        }
        if !installerPreparationRows.isEmpty {
            installerConsentPlanID = plan.preparedPlanID
            installerConsentNeedsRecheck = automation
            installerConsentRetryMessage = prerequisiteRetryMessage
            installerConsent = true
            return
        }
        refreshPreview(retryMessage: prerequisiteRetryMessage)
    }
    func refreshPreview(installerPreparations: [String]? = nil, retryMessage: String? = nil, appStoreRefresh: Bool = false) {
        guard canPreview, let source, let catalog = inspection?.restoreSelection else { return }
        cancelRequested = false
        prerequisiteRetryMessage = retryMessage
        let expected = canonicalSelection
        let expectedSecure = includeSecure
        let requestSelection = selection
        let expectedScripts = shellScriptSelection
        let request = CoreRequest(.restorePrepare(path: source.path, disabledGroups: [], includeSecure: includeSecure, selection: requestSelection, installerPreparations: installerPreparations), restoreDestinations: privateDestinations, sshApprovals: privateSSHApprovals, shellScriptSelection: expectedScripts)
        invalidate(); failure = nil; technicalReason = nil; state = .preparing
        appStoreRefreshState = .idle
        if appStoreRefresh {
            // Bind cancellation synchronously to this read-only operation, even
            // when the user cancels before the completion Task starts running.
            appStoreRefreshOperationID = request.operationID
            appStoreRefreshState = .refreshing
            operationID = request.operationID
            runtime.start(request, location: location)
        }
        work = Task {
            defer {
                if appStoreRefresh {
                    appStoreRefreshOperationID = nil
                    if appStoreRefreshState != .cancelled { appStoreRefreshState = .idle }
                }
            }
            guard await receive(request, alreadyStarted: appStoreRefresh) else {
                if appStoreRefresh {
                    if runtime.operationID == request.operationID, runtime.state == .cancelled,
                       runtime.termination?.terminal?.isCancellation == true, runtime.termination?.error == nil {
                        appStoreRefreshState = .cancelled
                        failure = nil; technicalReason = nil; state = .review
                    } else if appStoreRefreshState == .cancelling, runtime.termination?.terminal == nil {
                        fail("Refresh was interrupted without confirmation. No current App Store status is available. Try Refresh Status again.", code: "refresh_interrupted")
                    }
                }
                return
            }
            do {
                guard let result = runtime.latestResult else { throw CoreRuntimeError.malformedEvent }
                var data = try result.decodeData(CoreRestorePreparation.self)
                try data.validate(expected: expected, catalog: catalog, expectedIncludeSecure: expectedSecure, shellStateVersion: inspection?.requiredFeatures?["shell-state"])
                if expectedSecure && !data.recoveryBlocked {
                    // Reuse Prepare's bounded wire representation. The canonical
                    // scope above still validates Core's expansion against inventory.
                    let compare = CoreRequest(.secureRestoreCompare(path: source.path, preparedID: data.preparedPlanID, selection: requestSelection), restoreDestinations: privateDestinations, sshApprovals: privateSSHApprovals, shellScriptSelection: expectedScripts)
                    guard await receive(compare) else { return }
                    guard let result = runtime.latestResult else { throw CoreRuntimeError.malformedEvent }
                    let comparison = try result.decodeData(CoreSecureComparison.self)
                    try comparison.validate(plan: data, operationID: compare.operationID, requestSelection: requestSelection)
                    guard self.source == source, canonicalSelection == expected, includeSecure == expectedSecure, !cancelRequested else {
                        throw CoreRuntimeError.malformedEvent
                    }
                    data.secureComparison = comparison
                }
                guard data.shellScriptSelection == expectedScripts else { throw CoreRuntimeError.malformedEvent }
                if !authorizedShellScripts.isEmpty {
                    let fresh = data.shellScriptCandidates ?? []
                    guard selectedShellScripts.count == authorizedShellScripts.count,
                          selectedShellScripts.allSatisfy({ previous in fresh.contains {
                              $0.id == previous.id && $0.path == previous.path && $0.observationID == previous.observationID
                          }}) else {
                        authorizedShellScripts = []
                        fail("Saved scripts changed or could not be confirmed. Open the saved environment again and review Scripts.", code: "script_selection_changed")
                        return
                    }
                }
                preparation = data; preview = RestorePreviewPresentation(data, catalog: catalog); state = .preview
            } catch { fail("Rebuild Preview did not provide complete, consistent evidence. Refresh Preview before rebuilding.", code: "invalid_result") }
        }
    }
    func back() {
        guard !busy, !runtime.isActive else { return }
        sshReviewedScope = nil
        invalidate(); state = inspection == nil ? .choose : .review
    }
    func cancel() { if busy { cancelRequested = true; invalidate(); runtime.cancel() } }
    private func invalidate() {
        shellParentConsent = nil
        authorizedShellScripts.formIntersection(availableShellScripts.map(\.id))
        dismissInstallerPreparation(); preparation = nil; preview = nil
    }
    private func receive(_ request: CoreRequest, alreadyStarted: Bool = false) async -> Bool {
        if !alreadyStarted {
            if cancelRequested {
                invalidate(); failure = "Rebuild preparation cancelled. No target changes were made."; state = .cancelled; return false
            }
            operationID = request.operationID
            runtime.start(request, location: location)
        }
        await runtime.waitForCompletion()
        guard runtime.operationID == request.operationID else { fail("Rebuild inspection was interrupted. Try again.", code: "operation_mismatch"); return false }
        switch runtime.state {
        case .completed: return true
        case .cancelled:
            invalidate(); failure = "Rebuild preparation cancelled. No target changes were made. Refresh Preview or choose a saved environment again."
            state = .cancelled; return false
        default:
            let error = runtime.error
            let code: String?
            if case .coreFailure(let value) = error { code = value }
            else if error == .requestTooLarge { code = "request_too_large" }
            else { code = nil }
            let message: String
            switch code {
            case "request_too_large": message = "This selection exceeds Core’s request size limit. No process was launched. Review Selection before trying Preview again."
            case "bundle_invalid": message = "The saved environment is invalid or damaged. Choose another saved environment."
            case "unsupported_bundle": message = "This saved environment uses an unsupported format. Choose a compatible saved environment."
            case "bundle_unavailable": message = "The saved environment is unavailable. Choose an accessible file."
            case "recovery_required": message = "An earlier Rebuild needs recovery through the CLI before another Preview."
            case "secure_unlock_rejected", "secure_key_unlock_rejected": message = "The passphrase was not accepted. Secure comparison is incomplete; Refresh Preview to try again."
            case "secure_channel_timeout": message = "Secure comparison timed out. No SSH identities were changed. Refresh Preview to try again."
            case "secure_comparison_unavailable": message = "Secure comparison could not use the bundled tool or required secure prerequisites. Check the requirement; rebuild or reinstall Macseed if its bundled tool is unavailable, then Refresh Preview."
            case "secure_comparison_failed": message = "Secure comparison could not start or finish safely. No SSH identities were changed. Check the local runtime and temporary-folder access, then Refresh Preview."
            case "secure_target_conflict": message = "An SSH identity destination is unavailable, unsafe, or conflicts with this package. Review Selection and Customize, then Refresh Preview."
            case "secure_input_invalid": message = "The private destination mapping is invalid. Choose the saved environment again and reopen Customize."
            case "secure_channel_invalid", "secure_target_changed": message = "Secure comparison could not confirm a stable target state. No SSH identities were changed. Refresh Preview."
            case "stale_plan": message = privateDestinations == nil ? "The inputs changed. Refresh Preview to inspect the current state." : "The Bundle or destination changed. Review Selection and Refresh Preview. If the Bundle changed, choose it again and reopen Customize."
            case "workspace_dependency_missing", "workspace_path_conflict":
                message = CoreRestorePreparation.workspacePreviewReasons[code!]!
            case "pkg_preparation_failed":
                let diagnostic = runtime.events.last(where: { $0.type == "failed" })?.data?["diagnostic"]?.object
                if diagnostic?["reason"]?.string == "checksum_mismatch" {
                    message = "The installer did not match Homebrew’s checksum. No installer requirements were saved. Refresh Preview before trying again."
                } else {
                    switch diagnostic?["stage"]?.string {
                    case "metadata_source": message = "Installer metadata or source requirements could not be confirmed. Refresh Preview."
                    case "download": message = "The installer download could not complete safely. Check connectivity and available disk space before trying again."
                    case "archive_inspection": message = "The installer archive could not be inspected safely. This installer may be unsupported."
                    case "payload_validation": message = "The installer’s payload requirements could not be confirmed. This installer may be unsupported."
                    case "evidence_storage": message = "Prepared installer requirements could not be saved. Check available disk space and access before trying again."
                    default: message = "Installer preparation failed. Refresh Preview before trying again."
                    }
                }
            default: message = error == .interrupted ? "Rebuild preparation was interrupted. No complete Preview is available. Try again." : "Rebuild preparation could not complete. Try again or choose another saved environment."
            }
            fail(message, code: code)
            if code == "pkg_preparation_failed",
               let predicate = runtime.events.last(where: { $0.type == "failed" })?.data?["diagnostic"]?.object?["predicate"]?.string,
               ["payload_depth_limit", "payload_entry_limit", "payload_size_limit", "package_info_invalid",
                "receipt_identity_mismatch", "install_location_unsupported", "app_bundle_missing", "bundle_info_invalid",
                "bundle_info_missing", "bundle_identity_mismatch", "executable_path_unsupported", "executable_missing",
                "portable_requirements_invalid", "receipt_requirements_mismatch", "payload_structure_unsupported"].contains(predicate) {
                technicalReason = "pkg_preparation_failed · payload_validation · " + predicate
            }
            return false
        }
    }
    private func fail(_ message: String, code: String?) { invalidate(); failure = message; technicalReason = code; state = .failed }
    func waitForCompletion() async { await work?.value }
}

struct RestoreStopRequest {
    let operationID: String
    let force: Bool
    func notice(operationID: String?, outcome: RestoreExecutionPresentation.Outcome, response: GracefulStopState = .requested) -> String? {
        guard self.operationID == operationID else { return nil }
        if force { return "Force Stop Requested" }
        guard ![GracefulStopState.unavailable, .deliveryFailed].contains(response) else { return nil }
        if response == .accepted && ![RestoreExecutionPresentation.Outcome.stoppedBeforeMutation, .stoppedAfterMutation, .interrupted].contains(outcome) { return nil }
        return [.stoppedBeforeMutation, .stoppedAfterMutation].contains(outcome) ? "Stopped by User" : "Stop Requested"
    }
}

struct RestoreExecutionPresentation {
    enum Outcome { case clean, partial, attention, stoppedBeforeMutation, stoppedAfterMutation, interrupted, failedBeforeMutation, failedAfterMutation }
    var stopRequestExplanation: String? {
        Self.stopRequestExplanation(outcome: outcome, notice: stopNotice)
    }
    static func stopRequestExplanation(outcome: Outcome, notice: String?) -> String? {
        guard notice != nil, ![Outcome.stoppedBeforeMutation, .stoppedAfterMutation].contains(outcome) else { return nil }
        return "Completed changes may remain. A stop request does not confirm that all work stopped."
    }
    let outcome: Outcome
    let stopNotice: String?
    let title: String
    let message: String
    let details: [DisplayItem]
    let findings: [DisplayItem]
    let successfulAreas: [String]
    let structuredEvidence: [String: CoreJSON]?
    let failedBeforeLaunch: Bool
    let diagnosticEvents: [CoreEvent]
    // Keep the exact request identity even when transport fails before an event.
    let operationID: String?
    private let expectedPlanID: String
    private let expectedDiagnostics: [String: String]?
    @MainActor init(runtime: CoreRuntime, payload: [String: CoreJSON]?, expectedID: String, catalog: CoreRestoreInspection.Inventory? = nil, itemNames: [String: [String: String]] = [:], expectedDiagnostics: [String: String]? = nil, stopRequest: RestoreStopRequest? = nil, expectedIncludeSecure: Bool = false) {
        self.expectedPlanID = expectedID
        self.expectedDiagnostics = expectedDiagnostics
        structuredEvidence = payload
        diagnosticEvents = runtime.events
        operationID = runtime.operation == .restoreExecute ? runtime.operationID : nil
        let terminal = runtime.termination?.terminal
        let validTerminal: Bool
        if case .coreFailure = runtime.error { validTerminal = true }
        else { validTerminal = runtime.error == nil }
        let mayMutate = payload?["target_mutation_may_have_started"]?.boolean ?? true
        let summary = RestoreVerificationSummary(payload: payload)
        let verified = summary.selectionVerified && summary.executionConsistent
            && (!expectedIncludeSecure || CoreSecureRestoreEvidence(events: runtime.events, payload: payload).verified)
        let notLaunched = runtime.operation == .restoreExecute && runtime.termination?.processLaunched == false
        failedBeforeLaunch = notLaunched
        if notLaunched {
            outcome = .failedBeforeMutation
        } else if payload?["unknown_consequences"]?.boolean == true || !validTerminal || terminal == nil || payload?["target_mutation_may_have_started"]?.boolean == nil {
            outcome = .interrupted
        } else if terminal?.isCancellation == true {
            outcome = mayMutate ? .stoppedAfterMutation : .stoppedBeforeMutation
        } else if terminal?.type == "failed" {
            let secure = CoreSecureRestoreEvidence(events: runtime.events, payload: payload)
            let importedSubset = expectedIncludeSecure && mayMutate && payload?["prepared_plan_id"]?.string == expectedID
                && secure.verified && secure.operation?["outcome"]?.string == "success"
            outcome = importedSubset || Self.hasPartialEvidence(payload: payload, expectedID: expectedID)
                ? .partial : mayMutate ? .failedAfterMutation : .failedBeforeMutation
        } else if runtime.state == .completed && payload?["execution_status"]?.string == "completed"
                    && payload?["prepared_plan_id"]?.string == expectedID {
            outcome = verified && payload?["warning_count"]?.integer == 0 && payload?["error_count"]?.integer == 0 ? .clean : .attention
        } else { outcome = .interrupted }
        stopNotice = stopRequest?.notice(operationID: operationID, outcome: outcome, response: runtime.gracefulStopState)
        switch outcome {
        case .clean: title = "Rebuild Completed"; message = "Your selected environment has been restored and verified."
        case .partial: title = "Partial Rebuild"; message = "Some selected changes completed. Refresh Preview to inspect unresolved items before rebuilding again."
        case .attention: title = "Rebuild Completed with Issues"; message = "Review the observed results, then Refresh Preview to check current state."
        case .stoppedBeforeMutation: title = "Rebuild Cancelled"; message = "Rebuild cancelled before target changes began. Refresh Preview before rebuilding again."
        case .stoppedAfterMutation: title = "Rebuild Stopped"; message = "Rebuild stopped safely. Completed changes remain. Refresh Preview before rebuilding again."
        case .interrupted: title = "Rebuild Interrupted"; message = "Final consequences are unknown. Changes may remain. Refresh Preview to inspect current state."
        case .failedBeforeMutation:
            if notLaunched {
                title = "Rebuild Could Not Start"
                message = runtime.error == .requestTooLarge
                    ? "This selection exceeds Core’s request size limit. Rebuild did not start. Review Selection."
                    : "The Rebuild process did not start. No changes were made by this attempt."
            } else if payload?["code"]?.string == "stale_plan" || terminal?.code == "stale_plan" {
                title = "Rebuild Plan Is Outdated"
                message = "The rebuild plan is no longer valid. Refresh Preview to generate an updated plan before rebuilding."
                    + (payload?["target_mutation_may_have_started"]?.boolean == false
                       ? " No changes were made by this Rebuild attempt." : "")
            } else {
                title = "Rebuild Could Not Start"
                message = "Core reports that no target mutation started. Refresh Preview to check prerequisites and current state."
            }
        case .failedAfterMutation: title = "Rebuild Failed"; message = "Some selected changes could not be completed. Changes may remain. Refresh Preview to inspect the current state before rebuilding again."
        }
        let normalized = RestoreResultFindings(payload: payload, events: runtime.events, catalog: catalog, verified: verified, itemNames: itemNames, completedWithIssues: [.partial, .attention].contains(outcome))
        details = normalized.details.isEmpty && outcome != .clean
            ? [DisplayItem(id: "incomplete", title: "Rebuild result", status: .unverified,
                           action: "Complete final evidence is unavailable. Inspect current state with a fresh Preview.")]
            : normalized.details
        successfulAreas = outcome == .partial ? normalized.successfulAreas : []
        findings = outcome == .clean ? [] : normalized.findings
    }
    static func hasPartialEvidence(payload: [String: CoreJSON]?, expectedID: String) -> Bool {
        func manualInspection(_ row: [String: CoreJSON]) -> Bool {
            row["domain"]?.string == "app-store" && row["action"]?.string == "inspect"
                && row["outcome"]?.string == "skipped"
                && ["manual_installation_required", "observation_failed"].contains(row["reason"]?.string ?? "")
        }
        let verification = payload?["verification"]?.object
        let records = verification?["details"]?.object?["operation_records"]
        let changed: Bool
        if case .array(let rows) = records, case .array(let observed) = verification?["details"]?.object?["verification_records"] {
            changed = rows.contains { value in
                guard let operation = value.object, operation["outcome"]?.string == "success" else { return false }
                let matching = observed.compactMap(\.object).filter {
                    $0["domain"] == operation["domain"] && $0["item_id"] == operation["item_id"]
                }
                return !matching.isEmpty && matching.allSatisfy { $0["conformity"]?.string == "verified" }
            }
        } else { changed = false }
        let concreteFailure: Bool
        let knownItemSkip: Bool
        if case .array(let rows) = records {
            knownItemSkip = rows.contains { value in
                let row = value.object
                return row?["outcome"]?.string == "skipped" && row?["reason"]?.string == "cask_execution_requirements_unsupported"
            }
            concreteFailure = rows.contains { value in
                guard let row = value.object else { return true }
                if ["success", "noop"].contains(row["outcome"]?.string ?? "") { return false }
                if manualInspection(row) { return false }
                if row["outcome"]?.string == "skipped", row["reason"]?.string == "cask_execution_requirements_unsupported" { return false }
                // Only the known Bootstrap aggregate can accompany an item-local skip.
                return !(row["outcome"]?.string == "failure" && row["domain"]?.string == "orchestration"
                    && row["item_id"]?.string == "bootstrap" && row["action"]?.string == "execute"
                    && (row["reason"]?.string == nil || row["reason"]?.string == "bootstrap_failed"))
            }
        } else { concreteFailure = true; knownItemSkip = false }
        let complete = verification?["status"]?.string == "complete" && verification?["details"]?.object?["status"]?.string == "complete"
        let dangerousScope = verification?["details"]?.object?["module_outcomes"]
        let scopeFailure: Bool
        if case .array(let rows) = dangerousScope {
            scopeFailure = rows.compactMap(\.object).contains { row in
                guard ["failed", "blocked", "conflict", "interrupted"].contains(row["state"]?.string ?? "") else { return false }
                return !(row["domain"]?.string == "homebrew-casks" && row["item_id"]?.string == "scope" && row["reason"]?.string == "module_failed" && knownItemSkip)
            }
        } else { scopeFailure = false }
        let details = verification?["details"]?.object
        let operationRows: [[String: CoreJSON]]
        let observationRows: [[String: CoreJSON]]
        if case .array(let values) = records { operationRows = values.compactMap(\.object) } else { operationRows = [] }
        if case .array(let values) = details?["verification_records"] { observationRows = values.compactMap(\.object) } else { observationRows = [] }
        let skipRows = operationRows.filter { ($0["outcome"]?.string == "skipped" && $0["reason"]?.string == "cask_execution_requirements_unsupported") || manualInspection($0) }
        func isSkippedItem(_ row: [String: CoreJSON]) -> Bool {
            skipRows.contains { $0["domain"] == row["domain"] && $0["item_id"] == row["item_id"] }
        }
        let unexplainedObservation = observationRows.contains { $0["conformity"]?.string != "verified" && !isSkippedItem($0) }
        let unexplainedDiagnostic: Bool
        if case .array(let values) = details?["diagnostics"] {
            let owners = restoreDiagnosticOwners(operationRows + observationRows)
            unexplainedDiagnostic = values.compactMap(\.object).contains { row in
                guard row["severity"]?.string == "error" else { return false }
                guard let owner = row["record_id"]?.string, let linked = owners[owner] else { return true }
                if row["code"]?.string == "confirmed_mismatch" {
                    return !observationRows.contains(linked) || !isSkippedItem(linked)
                }
                if row["code"]?.string == "operation_failed" {
                    return !operationRows.contains(linked) || linked["domain"]?.string != "orchestration" ||
                        linked["item_id"]?.string != "bootstrap" || linked["action"]?.string != "execute" || linked["outcome"]?.string != "failure"
                }
                return true
            }
        } else { unexplainedDiagnostic = false }
        let unexplainedTopFailure: Bool
        if case .array(let values) = payload?["operation_failures"] {
            unexplainedTopFailure = values.contains { value in
                guard let row = value.object else { return true }
                return !operationRows.contains { $0["domain"] == row["domain"] && $0["item_id"] == row["item_id"] && $0["action"] == row["action"] && $0["outcome"] == row["outcome"] && $0["reason"] == row["reason"] }
            }
        } else { unexplainedTopFailure = false }
        return knownItemSkip && !concreteFailure && !scopeFailure && !unexplainedObservation && !unexplainedDiagnostic && !unexplainedTopFailure && payload?["unknown_consequences"]?.boolean != true
            && payload?["code"]?.string == "bootstrap_failed" && payload?["independent_work_completed"]?.boolean == true
            && complete && changed && payload?["prepared_plan_id"]?.string == expectedID
    }
    // Short problem-only projection. The full allowlisted report remains separate.
    var compactTechnicalDetails: [String] {
        var seen = Set<String>()
        return technicalDetails.filter { line in
            let problem = ["outcome: failure", "outcome: warning", "outcome: skipped", "conformity: mismatch",
                "conformity: unverified", "conformity: unsupported", "conformity: unresolved",
                "disposition: unresolved", "severity: error", "severity: warning",
                "state: failed", "state: blocked", "state: conflict", "state: interrupted"].contains { line.contains($0) }
            return problem
        }.compactMap { line in
            let fields = line.components(separatedBy: " · ").filter { field in
                ["domain:", "item_id:", "outcome:", "conformity:", "reason:", "code:", "disposition:", "state:"].contains { field.hasPrefix($0) }
            }
            let text = fields.joined(separator: " · ")
            return !text.isEmpty && seen.insert(text).inserted ? text : nil
        }
    }
    var diagnosticReport: String {
        (["Rebuild diagnostic report (allowlisted Protocol fields; raw payloads and process output excluded)."] + technicalDetails + planValidationDetails).joined(separator: "\n")
    }

    private var planValidationDetails: [String] {
        guard structuredEvidence?["code"]?.string == "stale_plan",
              let validation = structuredEvidence?["plan_validation"]?.object else { return [] }
        func hash(_ value: String?) -> String? {
            guard let value, value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
            return value
        }
        var lines = ["Plan validation (fingerprints only; target-state change is not established by a fingerprint mismatch)."]
        if let id = hash(expectedPlanID) { lines.append("Desktop prepared ID: " + id) }
        if let id = hash(validation["expected_id"]?.string) { lines.append("Execute requested ID: " + id) }
        if let id = hash(validation["recomputed_id"]?.string) { lines.append("Core recomputed ID: " + id) }
        if let check = validation["check"]?.string, ["prepared_plan_id", "input_recheck"].contains(check) {
            lines.append("Validation check: " + check)
        }
        for key in ["bundle", "stage", "selection", "parameters", "plan", "readiness", "modules"] {
            let before = hash(expectedDiagnostics?[key])
            let after = hash(validation["components"]?.object?[key]?.string)
            lines.append(key + " changed: " + (before != nil && after != nil ? String(before != after) : "unknown"))
            if let before { lines.append(key + " prepared fingerprint: " + before) }
            if let after { lines.append(key + " recomputed fingerprint: " + after) }
        }
        for key in ["bundle_changed_after_prepare", "stage_changed_after_prepare"] {
            if let changed = validation[key]?.boolean { lines.append(key + ": " + String(changed)) }
        }
        return lines
    }

    var technicalDetails: [String] {
        // Only Protocol diagnostic fields; never dump arbitrary payloads, process output or future fields.
        let keys = ["record_id", "domain", "item_id", "action", "state", "outcome", "reason", "predicate", "conformity", "support", "observed_at", "disposition", "source_status", "code", "severity", "phase", "status", "execution_status", "bootstrap_status", "prepared_plan_id", "verdict", "warning_count", "error_count", "verified_count", "mismatch_count", "unverified_count", "unresolved_count", "target_mutation_may_have_started", "unknown_consequences", "independent_work_completed"]
        var output: [String] = []
        var seen = Set<String>()
        func append(_ kind: String, _ row: [String: CoreJSON]) {
            let fields = keys.compactMap { key -> String? in
                guard let value = row[key], value != .null else { return nil }
                let text: String
                switch value {
                case .string(let string): text = string
                case .integer(let number): text = String(number)
                case .bool(let boolean): text = String(boolean)
                default: return nil
                }
                return key + ": " + text
            }
            let text = ([kind] + fields).joined(separator: " · ")
            if seen.insert(text).inserted { output.append(text) }
        }
        for event in diagnosticEvents where event.isTerminal || ["execution_event", "operation_record", "verification_record", "coverage_record", "diagnostic_record"].contains(event.type) {
            append(event.type, event.data ?? [:])
        }
        if let payload = structuredEvidence {
            append("Rebuild result", payload)
            if case .array(let records) = payload["operation_failures"] {
                for record in records { if let row = record.object { append("operation_failures", row) } }
            }
            if let verification = payload["verification"]?.object {
                append("Verification", verification)
                if let details = verification["details"]?.object {
                    append("Evidence", details)
                    for key in ["operation_records", "verification_records", "coverage_records", "diagnostics", "module_outcomes"] {
                        if case .array(let records) = details[key] {
                            for record in records { if let row = record.object { append(key, row) } }
                        }
                    }
                }
            }
        }
        return output
    }

}

// Separate actionable area summaries from technical evidence, keyed by Protocol identity.
struct RestoreResultFindings {
    private struct Key: Hashable {
        let kind: String
        let domain: String
        let item: String
        let action: String
        let reason: String
    }
    let findings: [DisplayItem]
    let details: [DisplayItem]
    let successfulAreas: [String]
    init(payload: [String: CoreJSON]?, events: [CoreEvent], catalog: CoreRestoreInspection.Inventory?, verified: Bool, itemNames: [String: [String: String]] = [:], completedWithIssues: Bool = false) {
        var detailRows: [DisplayItem] = []
        var seen: Set<Key> = []
        var areaOrder: [String] = []
        var areaStates: [String: DisplayStatus] = [:]
        var failedAreas: Set<String> = []
        var itemFindings: [DisplayItem] = []
        var itemFindingIDs: Set<String> = []
        var itemFindingAreas: Set<String> = []
        var otherIssues: Set<String> = []
        var verifiedAreaOrder: [String] = []
        func area(_ domain: String) -> (String, String)? {
            if domain == CoreRestorePreparation.secureDomain { return (domain, "SSH Keys") }
            if let group = catalog?.groups.first(where: { $0.id == "macOS Settings" && $0.domains.contains(domain) }) {
                return (group.id, group.id)
            }
            guard let entry = catalog?.inventory.first(where: { $0.id == domain }) else { return nil }
            return (domain, DeveloperSelectionGroup.label(domain, fallback: entry.label))
        }
        func append(kind: String, domain: String, item: String = "scope", action: String = "", reason: String,
                    title: String, status: DisplayStatus, message: String) {
            guard seen.insert(Key(kind: kind, domain: domain, item: item, action: action, reason: reason)).inserted else { return }
            detailRows.append(DisplayItem(id: "finding-\(detailRows.count)", title: title, status: status, action: message, reason: reason.isEmpty ? nil : reason))
        }
        func mark(_ domain: String, actionable: Bool, failed: Bool = false) {
            guard let (id, _) = area(domain) else { return }
            if areaStates[id] == nil { areaOrder.append(id) }
            if failed { failedAreas.insert(id) }
            if actionable || areaStates[id] == nil { areaStates[id] = actionable ? .attention : .unverified }
        }
        if let code = payload?["code"]?.string, !(completedWithIssues && code == "bootstrap_failed") {
            append(kind: "rebuild", domain: "", reason: code, title: "Rebuild", status: .attention,
                   message: code == "stale_plan" ? "The Mac or saved environment changed. A fresh Preview is required." : "Rebuild could not complete.")
        }
        let verification = payload?["verification"]?.object
        if let verdict = verification?["verdict"]?.string {
            append(kind: "conformity", domain: "", reason: verdict, title: "Observed environment", status: verified ? .matching : .unverified,
                   message: verified ? "Selected requirements verified" : "Final conformity needs attention.")
        }
        let evidence = verification?["details"]?.object
        func records(_ key: String) -> [CoreJSON] {
            if case .array(let values) = evidence?[key] { return values }
            return []
        }
        let operations = records("operation_records")
        var operationDomains: Set<String> = []
        for value in operations {
            guard let row = value.object, let domain = row["domain"]?.string,
                  let outcome = row["outcome"]?.string, ["failure", "warning"].contains(outcome) || (outcome == "skipped" && ["dependency_failed", "dependency_observation_failed", "cask_execution_requirements_unsupported"].contains(row["reason"]?.string ?? "")) else { continue }
            let reason = row["reason"]?.string ?? outcome
            // A selected-work aggregate may repeat the terminal failure verbatim.
            if area(domain) == nil && reason == payload?["code"]?.string { continue }
            if domain == "orchestration" && row["item_id"]?.string == "bootstrap"
                && row["action"]?.string == "execute" && payload?["code"]?.string == "bootstrap_failed" { continue }
            operationDomains.insert(domain); mark(domain, actionable: true, failed: outcome == "failure")
            let identity = domain + ":" + (row["item_id"]?.string ?? "scope")
            if ["item_stalled_timeout", "cask_execution_requirements_unsupported"].contains(reason),
               let name = itemNames[domain]?[row["item_id"]?.string ?? ""] {
                if itemFindingIDs.insert(identity).inserted {
                    let message = reason == "item_stalled_timeout"
                        ? "Download stalled. Check your network or VPN and try again."
                        : "Skipped — this application’s installation requirements are not safely supported."
                    itemFindings.append(DisplayItem(id: identity, title: name, status: .attention,
                        action: message, reason: reason))
                }
                if let (id, _) = area(domain) { itemFindingAreas.insert(id) }
            } else if let (id, _) = area(domain) { otherIssues.insert(id) }
            append(kind: "operation", domain: domain, item: row["item_id"]?.string ?? "scope", action: row["action"]?.string ?? "",
                   reason: reason, title: area(domain)?.1 ?? "Rebuild", status: .attention,
                   message: outcome == "failure" ? "Rebuild could not complete this selected work." : "This selected work needs attention.")
        }
        // Scope failures fill missing operation evidence, rather than repeating it.
        let lifecycle = records("module_outcomes").compactMap(\.object)
            + events.filter { $0.type == "execution_event" }.compactMap(\.data)
        for row in lifecycle {
            guard let domain = row["domain"]?.string, let state = row["state"]?.string,
                  ["failed", "warning", "conflict", "blocked"].contains(state) else { continue }
            if completedWithIssues && row["reason"]?.string == "bootstrap_failed"
                && ["orchestration", "bootstrap"].contains(domain) { continue }
            if row["item_id"]?.string == "scope" && operationDomains.contains(domain) { continue }
            if operations.contains(where: { value in
                guard let operation = value.object else { return false }
                return operation["domain"] == row["domain"] && operation["item_id"] == row["item_id"]
                    && operation["reason"] == row["reason"]
                    && ["failure", "warning"].contains(operation["outcome"]?.string ?? "")
            }) { continue }
            mark(domain, actionable: true, failed: state == "failed")
            if let (id, _) = area(domain) { otherIssues.insert(id) }
            append(kind: "execution", domain: domain, item: row["item_id"]?.string ?? "scope",
                   reason: row["reason"]?.string ?? state, title: area(domain)?.1 ?? "Rebuild", status: .attention,
                   message: state == "failed" ? "Rebuild could not complete this area." : "This selected area needs attention.")
        }
        for value in records("verification_records") {
            guard let row = value.object, let domain = row["domain"]?.string,
                  let conformity = row["conformity"]?.string else { continue }
            if conformity == "verified" {
                if let (id, _) = area(domain), !verifiedAreaOrder.contains(id) { verifiedAreaOrder.append(id) }
                continue
            }
            if !itemFindingIDs.contains(domain + ":" + (row["item_id"]?.string ?? "scope")), let (id, _) = area(domain) { otherIssues.insert(id) }
            mark(domain, actionable: ["mismatch", "missing", "different"].contains(conformity))
            // Equal conformity/reason within a domain is one final-state finding.
            append(kind: "verification", domain: domain, action: conformity, reason: row["reason"]?.string ?? conformity,
                   title: area(domain)?.1 ?? "Selected environment requirement", status: .unverified,
                   message: "Final state: Unverified")
        }
        for value in records("coverage_records") {
            guard let row = value.object, row["disposition"]?.string == "unresolved", let domain = row["domain"]?.string else { continue }
            mark(domain, actionable: false)
        }
        successfulAreas = verifiedAreaOrder.filter { areaStates[$0] == nil }.map { area($0)?.1 ?? $0 }
        // User issues are keyed by Protocol identity and cause, never by their rendered text.
        var issues: [DisplayItem] = []
        var shellIssueIDs: [String: String] = [:]
        var issueKeys = Set<String>()
        var affectedItems = Set<String>()
        var problemDomains = Set<String>()
        func issue(_ domain: String, _ item: String, _ cause: String, _ message: String, status: DisplayStatus = .attention, action: String = "") {
            let identity = domain + ":" + item
            guard issueKeys.insert(identity + ":" + action + ":" + cause).inserted else { return }
            let name = itemNames[domain]?[item] ?? (domain == "shell-zsh" ? catalog?.inventory.first { $0.id == domain }?.items.first { $0.id == item }?.label : nil)
            if domain == "shell-zsh", ShellDefinitionPresentation.kind(item) != nil {
                shellIssueIDs[identity + ":" + action + ":" + cause] = item
            }
            issues.append(DisplayItem(id: identity + ":" + action + ":" + cause,
                title: ShellDefinitionPresentation.title(domain: domain, id: item, name: name ?? (ShellDefinitionPresentation.kind(item) == nil ? area(domain)?.1 ?? "Selected work" : "Private item")), status: status, action: message, reason: cause))
            affectedItems.insert(identity)
            problemDomains.insert(domain)
        }
        let userOperations = operations.compactMap(\.object) + events.filter { $0.type == "operation_record" }.compactMap(\.data)
        for row in userOperations {
            guard let domain = row["domain"]?.string, let item = row["item_id"]?.string,
                  let outcome = row["outcome"]?.string else { continue }
            let reason = row["reason"]?.string ?? outcome
            if ["cancelled", "secure_cancelled"].contains(reason) { continue }
            guard ["failure", "warning"].contains(outcome) || (outcome == "skipped" && !["not_applicable", "not_selected", "already_satisfied", "no_requirement", "cancelled"].contains(reason)) else { continue }
            if domain == "orchestration" && item == "bootstrap" && row["action"]?.string == "execute" && outcome == "failure" && payload?["code"]?.string == "bootstrap_failed" { continue }
            let message: String
            switch reason {
            case "cask_execution_requirements_unsupported": message = "This application's installation requirements are not supported."
            case "item_stalled_timeout": message = "Download stalled. Check your network or VPN and try again."
            case "dependency_failed", "dependency_observation_failed": message = "A required dependency could not be completed or inspected."
            case "privileged_lifecycle_unknown": message = "Review the interrupted operation in View Log, then refresh Preview to inspect recovery evidence."
            default: message = outcome == "failure" ? "This selected work could not be completed." : "This selected work needs attention."
            }
            issue(domain, item, reason, message, action: row["action"]?.string ?? "")
        }
        for row in lifecycle {
            guard let domain = row["domain"]?.string, let item = row["item_id"]?.string,
                  ["failed", "warning", "conflict", "blocked"].contains(row["state"]?.string ?? "") else { continue }
            let reason = row["reason"]?.string ?? row["state"]?.string ?? ""
            if affectedItems.contains(domain + ":" + item) && userOperations.contains(where: { $0["domain"]?.string == domain && $0["item_id"]?.string == item && $0["reason"]?.string == reason }) { continue }
            if item == "scope" && problemDomains.contains(domain) && ["module_failed", "module_warning"].contains(reason) { continue }
            if completedWithIssues && ["bootstrap", "orchestration"].contains(domain) && reason == "bootstrap_failed" { continue }
            issue(domain, item, reason, "This selected area could not be completed without issues.")
        }
        for row in records("verification_records").compactMap(\.object) {
            guard let domain = row["domain"]?.string, let item = row["item_id"]?.string,
                  let conformity = row["conformity"]?.string, conformity != "verified" else { continue }
            if affectedItems.contains(domain + ":" + item) { continue } // Same item's final consequence remains in Operation Log evidence.
            issue(domain, item, conformity, conformity == "mismatch" ? "The final state does not match the saved environment." : "The final state could not be confirmed.", status: conformity == "mismatch" ? .attention : .unverified)
        }
        for row in records("coverage_records").compactMap(\.object) where row["disposition"]?.string == "unresolved" {
            guard let domain = row["domain"]?.string, let item = row["item_id"]?.string else { continue }
            issue(domain, item, "unresolved", "Some selected requirements could not be resolved.", status: .unresolved)
        }
        let owners = restoreDiagnosticOwners(userOperations + records("verification_records").compactMap(\.object) + records("coverage_records").compactMap(\.object))
        for row in records("diagnostics").compactMap(\.object) {
            guard ["error", "warning"].contains(row["severity"]?.string ?? ""), let code = row["code"]?.string else { continue }
            let owner = row["record_id"]?.string
            if let owner, let linked = owners[owner] {
                let domain = linked["domain"]?.string ?? ""
                let item = linked["item_id"]?.string ?? "scope"
                if ["confirmed_mismatch", "operation_failed", "selected_input_unresolved", "observation_failed"].contains(code) && (affectedItems.contains(domain + ":" + item) || (domain == "orchestration" && item == "bootstrap" && payload?["code"]?.string == "bootstrap_failed" && !issues.isEmpty)) { continue }
                issue(domain, item, code, "Core reported a problem while inspecting or restoring this selected work.")
            } else {
                issue("diagnostic", owner ?? "run", code, "Core reported a problem while inspecting or restoring the selected environment.")
            }
        }
        if issues.isEmpty && (!verified || (payload?["warning_count"]?.integer ?? 0) > 0 || (payload?["error_count"]?.integer ?? 0) > 0) && payload?["code"]?.string != "cancelled" && payload?["code"]?.string != "secure_cancelled" {
            issues.append(DisplayItem(id: "result-incomplete", title: "Rebuild result", status: .unverified,
                action: "Complete final conformity could not be confirmed. Refresh Preview to inspect current state."))
        }
        // Sort only named Shell findings in their existing slots; other domains keep their order.
        var shellIssues = ShellDefinitionPresentation.ordered(issues.filter { shellIssueIDs[$0.id] != nil },
            domain: "shell-zsh", id: { shellIssueIDs[$0.id]! }, name: { $0.title }).makeIterator()
        findings = issues.map { shellIssueIDs[$0.id] == nil ? $0 : shellIssues.next()! }
        details = detailRows
    }
}

// Presentation-only global issues; item/category diagnostics remain in their own rows.
extension RestoreExecutionPresentation {
    static func operationRecords(events: [CoreEvent], payload: [String: CoreJSON]?) -> [[String: CoreJSON]] {
        var records = events.filter { $0.type == "operation_record" }.compactMap(\.data)
        if case .array(let rows) = payload?["verification"]?.object?["details"]?.object?["operation_records"] {
            records += rows.compactMap(\.object)
        }
        return records
    }
    static func launcherFailureReason(events: [CoreEvent], payload: [String: CoreJSON]? = nil) -> String? {
        let failure = operationRecords(events: events, payload: payload).last { $0["domain"]?.string == "launcher" && $0["outcome"]?.string == "failure" }
        guard failure != nil || events.contains(where: { $0.type == "execution_event" && $0.data?["domain"]?.string == "launcher"
            && $0.data?["state"]?.string == "failed" }) else { return nil }
        return failure?["reason"]?.string ?? "unknown"
    }
    static func launcherFailureMessages(events: [CoreEvent], payload: [String: CoreJSON]? = nil) -> [String] {
        guard let reason = launcherFailureReason(events: events, payload: payload) else { return [] }
        let explanation: String
        switch reason {
        case "launcher_destination_conflict": explanation = "An existing bs command points elsewhere or occupies the destination. It was preserved. Choose which Macseed installation should own the command before retrying."
        case "launcher_inspection_failed": explanation = "The launcher destination could not be inspected. Review View Log."
        case "launcher_install_failed": explanation = "The launcher could not be installed. Review View Log."
        case "launcher_verification_failed": explanation = "The launcher installation could not be verified. Review View Log."
        default: explanation = "Review View Log for the reported cause."
        }
        return ["Macseed Launcher could not be restored. " + explanation + " Automatic requirement counts do not include this step."]
    }
    func globalProblemMessages(knownDomains: Set<String>) -> [String] {
        let launcherFailures = Self.launcherFailureMessages(events: diagnosticEvents, payload: structuredEvidence)
        var seen = Set<String>()
        return launcherFailures + findings.filter { finding in
            let domain = String(finding.id.split(separator: ":").first ?? "")
            return (launcherFailures.isEmpty || domain != "launcher") && finding.id != "result-incomplete" && !knownDomains.contains(domain)
                && !["bootstrap_failed", "cancelled", "secure_cancelled"].contains(finding.reason ?? "")
        }.compactMap { finding in
            seen.insert(finding.action).inserted ? finding.action : nil
        }
    }
}
