import AppKit
import CoreServices
import SwiftUI
import UniformTypeIdentifiers

private typealias RestoreViewState<Value> = SwiftUI.State<Value>

// Restore peers share slots even when their domain has no disclosure or icon.
enum RestoreRowGrid {
    static let checkboxWidth: CGFloat = 28
    static let disclosureWidth: CGFloat = 12
    static let iconWidth: CGFloat = TaskRowLayout.iconWidth
    static let spacing: CGFloat = 12
    static let titleInset = checkboxWidth + disclosureWidth + iconWidth + spacing * 3
}

struct RestoreRowIcon: View {
    let symbol: String
    static func symbol(for domain: String) -> String {
        WorkspaceCategoryStyle.symbol(domain, fallback: "square.stack")
    }
    var body: some View {
        WorkspaceCategoryIcon(symbol: symbol)
    }
}

struct RestoreAreaSelectionView: View {
    @ObservedObject var model: RestoreModel
    let area: CoreRestoreInspection.Area
    var expansion: Binding<Bool>? = nil
    var hierarchyIndent: CGFloat = CaptureReviewPresentation.hierarchyStep
    @RestoreViewState<Bool> private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RestoreRowGrid.spacing) {
                if area.selectable {
                    NativeSelectionCheckbox("", state: model.selectionState(area), accessibilityTitle: "Select " + (area.id == "shell-zsh" ? DeveloperSelectionGroup.title(area.id, fallback: area.label) : area.label)) {
                        if area.id == "shell-zsh" && area.selectionMode == "items" {
                            model.selectShellItems(Set(area.items.map(\.id)), included: $0)
                        } else { model.selectArea(area.id, included: $0) }
                    }.frame(width: RestoreRowGrid.checkboxWidth, height: 28).padding(.leading, hierarchyIndent)
                } else { Color.clear.frame(width: RestoreRowGrid.checkboxWidth, height: 28).padding(.leading, hierarchyIndent).accessibilityHidden(true) }
                if Self.hasDisclosure(area) {
                    DisclosureGroup(isExpanded: expansion ?? $expanded) { EmptyView() } label: { header }
                        .disclosureGroupStyle(SelectionCategoryDisclosureStyle())
                } else {
                    header.padding(.trailing, 26).frame(minHeight: 48)
                }
            }
            if Self.hasDisclosure(area) && (expansion?.wrappedValue ?? expanded) {
                if area.id == "ssh-configuration", model.canReviewSSHReferences, let message = model.sshReviewMessage {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if model.canRetrySSHReview { Button("Retry Review") { model.reviewSSHReferences(retry: true) } }
                    }.padding(.leading, hierarchyIndent + 40).padding(.vertical, 6)
                }
                if area.id == "ssh-configuration", model.sshReviewMessage == nil, let summary = model.sshCorrectionSummary {
                    let approved = model.sshReview?.items.filter { model.approvedSSHReferences.contains($0.id)
                        && model.selectedItems[area.id]?.contains($0.hostID) == true }.count ?? 0
                    Text(approved > 0 ? "\(approved) path \(approved == 1 ? "change" : "changes") approved."
                         : "SSH key verification is separate from configuration.").font(.caption).foregroundStyle(.secondary)
                        .help(summary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, hierarchyIndent + 40).padding(.vertical, 6)
                }
                if area.selectable && area.selectionMode == "items" {
                    ForEach(area.displayItems) { item in
                        CaptureItemSelectionRow(title: item.label, included: Binding(
                            get: { model.selectedItems[area.id]?.contains(item.id) == true },
                            set: { model.selectItem(area.id, item: item.id, included: $0) }))
                            .padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep)
                        if area.id == "ssh-configuration" {
                            ForEach(model.sshCorrections(for: item.id)) { reference in
                                RestoreSSHReferenceCorrection(model: model, item: reference)
                                    .padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep + 40)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 7) { ForEach(area.displayItems) { item in Text(item.label) } }
                        .padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep).padding(.vertical, 4)
                }
            }
            if area.id == "ssh-configuration", (expansion?.wrappedValue ?? expanded), model.sshResolutionSupported {
                Color.clear.frame(height: 0).task(id: model.sshReviewTrigger) { model.reviewSSHReferences() }
            }
            if !notices.isEmpty { ItemDetails(items: notices, compactAttention: true).padding(.leading, RestoreRowGrid.titleInset + hierarchyIndent) }
        }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
    }
    static func hasDisclosure(_ area: CoreRestoreInspection.Area) -> Bool { !area.items.isEmpty }
    static func selectionDescription(_ id: String) -> String? {
        switch id {
        case "workspace-folders": "Recreates folder structure only. Files aren't transferred."
        case "git-repositories": "Recreates supported repositories and worktrees from remotes. Local changes aren't transferred."
        default: nil
        }
    }
    private var header: some View {
        CaptureRowColumns(title: title, status: status)
    }
    private var title: some View {
        SelectionCategoryTitle(id: area.id, title: DeveloperSelectionGroup.title(area.id, fallback: area.label),
            symbol: RestoreRowIcon.symbol(for: area.id), flow: .rebuild,
            toggle: Self.hasDisclosure(area) ? { (expansion ?? $expanded).wrappedValue.toggle() } : nil,
            information: area.id == "ssh-configuration" ? model.sshCorrectionSummary : nil,
            wholeFileShell: area.id == "shell-zsh" && area.selectionMode == "category")
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !area.selectable {
                CaptureStatusText(title: area.availability == "unsupported" ? "Unsupported" : "Unavailable",
                    state: area.reason == "observation_error" ? .attention : .skipped)
            } else if area.reason != nil || (area.id == "ssh-configuration" && model.sshNeedsAttention) {
                CaptureStatusText(title: "Needs Attention", state: .attention)
            }
            if area.selectable && area.selectionMode == "items" {
                CaptureStatusText(title: CaptureStatusText.selectionCount((model.selectedItems[area.id] ?? []).intersection(area.items.map(\.id)).count, total: area.items.count),
                    secondary: area.id != "shell-zsh")
            }
        }
    }
    private var notices: [DisplayItem] { Self.notices(area) }
    static func notices(_ area: CoreRestoreInspection.Area) -> [DisplayItem] {
        guard !area.selectable || area.reason != nil else { return [] }
        return [DisplayItem(id: area.id + ":availability", title: area.selectable ? "Needs Attention" : area.availability == "unsupported" ? "Unsupported" : "Unavailable",
            status: area.selectable ? .attention : area.availability == "unsupported" ? .unsupported : .information,
            action: area.selectable ? "Some saved content in this category needs review."
                : "No selectable supported content is available in this saved environment.", reason: area.reason)]
    }
}

// Selection projects inspected requirements only. Preview/Result keep their existing projection below.
enum RestoreSelectionPresentation {
    static func includedAreas(_ inspection: CoreRestoreInspection?) -> [CoreRestoreInspection.Area] {
        guard let inspection else { return [] }
        return (inspection.restoreSelection?.inventory ?? []).filter { area in
            guard area.sourcePresent != false, area.captureSelected != false else { return false }
            // Legacy adapters may omit the presence flags. Require affirmative
            // captured-scope evidence instead of displaying their whole inventory.
            if area.captureSelected == nil, area.selectionMode == "items",
               let count = inspection.selectedItemCounts[area.id] { return count > 0 }
            return area.captureSelected == true || inspection.selectedCategories.contains(area.id)
                || (inspection.selectedItemCounts[area.id] ?? 0) > 0 || !area.items.isEmpty
        }
    }
    static func ordered(_ areas: [CoreRestoreInspection.Area]) -> [CoreRestoreInspection.Area] {
        WorkspacePresentationTaxonomy.project(areas).flatMap(\.rows)
    }
    static func disclosureIDs(_ areas: [CoreRestoreInspection.Area], advanced: Bool, secureAvailable: Bool = false) -> Set<String> {
        if advanced {
            let ids = areas.map(\.id) + (secureAvailable ? [CaptureHierarchy.secureTransferID] : [])
                + (areas.contains { $0.id == "shell-zsh" && $0.selectionMode == "items" } ? [ShellCommandPresentation.commandsID] : [])
            return DeveloperSelectionGroup.disclosureIDs(ids).subtracting(areas.filter { !RestoreAreaSelectionView.hasDisclosure($0) }.map(\.id))
        }
        let sections = CaptureHierarchy.project(areas.filter { $0.id != "ssh-configuration" }).filter {
            advanced ? $0.group == .advanced : CaptureHierarchy.ordinaryGroups.contains($0.group)
        }
        var ids = Set(sections.map { CaptureHierarchy.sectionID($0.group) })
        for section in sections {
            if section.group == .vscode { ids.insert(section.group.id) }
            ids.formUnion(section.rows.filter(RestoreAreaSelectionView.hasDisclosure).map(\.id))
        }
        if advanced && (secureAvailable || areas.contains(where: { $0.id == "ssh-configuration" })) {
            ids.insert(CaptureHierarchy.sshID)
            if areas.contains(where: { $0.id == "ssh-configuration" && RestoreAreaSelectionView.hasDisclosure($0) }) {
                ids.insert("ssh-configuration")
            }
            if secureAvailable { ids.insert(CaptureHierarchy.secureTransferID) }
        }
        return ids
    }
    static func group(_ areas: [CoreRestoreInspection.Area]) -> CoreRestoreInspection.Group {
        .init(id: "Restore Selection", domains: areas.map(\.id))
    }
    @MainActor static func summary(_ areas: [CoreRestoreInspection.Area], model: RestoreModel) -> String {
        guard areas.contains(where: \.selectable) else { return "Unavailable" }
        switch model.groupState(group(areas)) {
        case .all: return "All Selected"
        case .mixed: return "Partially Selected"
        case .none: return "Not Selected"
        }
    }
}

struct RestoreGroupControls: View {
    @ObservedObject var model: RestoreModel
    let areas: [CoreRestoreInspection.Area]
    let title: String
    var body: some View {
        let group = RestoreSelectionPresentation.group(areas)
        NativeSelectionCheckbox("", state: model.groupState(group), accessibilityTitle: "Select " + title) {
            model.selectGroup(group, included: $0)
        }.disabled(!areas.contains(where: \.selectable) || model.state != .review || model.runtime.isActive)
            .accessibilityIdentifier("restore.controls." + title)
    }
}

struct RestoreSelectionContent: View {
    @ObservedObject var model: RestoreModel
    var expansion: Binding<Set<String>>? = nil
    var expandAll: Binding<Bool>? = nil
    @RestoreViewState<Set<String>> private var expanded = []
    private var areas: [CoreRestoreInspection.Area] { RestoreSelectionPresentation.ordered(model.selectionAreas) }
    private var integrations: ShellSettingsSelection {
        ShellSettingsSelection(items: model.integrationItems, selected: model.selectedItems["shell-zsh"] ?? [], select: model.selectShellItems)
    }
    private var shellSettings: ShellSettingsSelection {
        ShellSettingsSelection(items: model.shellSettingItems, selected: model.selectedItems["shell-zsh"] ?? [], select: model.selectShellItems)
    }
    private var environmentIDs: Set<String> { Set(model.shellEnvironmentItems.map(\.id)) }
    private var environmentSelected: Set<String> { environmentIDs.intersection(model.selectedItems["shell-zsh"] ?? []) }
    private var commandsState: SelectionState {
        let aliases = areas.first { $0.id == "shell-zsh" }?.items.filter { !CoreCaptureInventoryRow.Item.isEnvironmentID($0.id) } ?? []
        let children = aliases.map(\.id) + model.parentShellScripts.map(\.id)
        return SelectionState.summarize(selected: (model.selectedItems["shell-zsh"] ?? []).union(model.authorizedShellScripts), children: children)
    }
    private func disclosureIDs(advanced: Bool) -> Set<String> {
        RestoreSelectionPresentation.disclosureIDs(areas, advanced: advanced, secureAvailable: model.inspection?.secureComponent == true)
            .union(advanced && !model.shellScriptCandidates.isEmpty ? [ShellCommandPresentation.scriptsID] : [])
            .union(advanced ? (shellSettings.disclosureIDs + integrations.integrationDisclosureIDs) : [])
            .union(advanced && !environmentIDs.isEmpty ? [DeveloperSelectionGroup.environmentID] : [])
    }
    private var treeExpansion: Binding<Set<String>> {
        if let expansion { return expansion }
        if let expandAll {
            return Binding(get: { expandAll.wrappedValue
                ? disclosureIDs(advanced: false).union(disclosureIDs(advanced: true)) : [] },
                set: { expandAll.wrappedValue = !$0.isEmpty })
        }
        return $expanded
    }
    var body: some View {
        WorkflowList {
            CaptureGroupedContent(rows: areas, expanded: treeExpansion,
                selection: { group, rows in
                    AnyView(RestoreGroupControls(model: model, areas: rows, title: group.section.title))
                }, vscodeSelection: AnyView(RestoreGroupControls(model: model,
                    areas: areas.filter { WorkspacePresentationTaxonomy.group(for: $0.id) == .vscode }, title: "VS Code")),
                ordinaryTitle: "Standard Setup",
                ordinaryControls: AnyView(CaptureExpandButton(ids: disclosureIDs(advanced: false), title: "Standard Setup", expanded: treeExpansion)),
                advancedControls: AnyView(CaptureExpandButton(ids: disclosureIDs(advanced: true),
                    title: "For Experienced Users", expanded: treeExpansion)),
                secureTransferGroup: secureTransferGroup,
                developerSelection: { group in AnyView(NativeSelectionCheckbox("", state: model.developerGroupState(group),
                    accessibilityTitle: "Select " + group.title, mixedSelectsAll: group != .shell) { model.selectDeveloperGroup(group, included: $0) }
                    .disabled(!model.developerGroupAvailable(group) || model.state != .review || model.runtime.isActive)) },
                developerSummary: { DeveloperSelectionGroup.summary(model.developerGroupState($0), available: model.developerGroupAvailable($0)) },
                shellCustomCommands: !model.shellScriptCandidates.isEmpty || areas.contains { $0.id == "shell-zsh" && $0.selectionMode == "items" && $0.items.contains { !CoreCaptureInventoryRow.Item.isEnvironmentID($0.id) } },
                shellCommandsSummary: DeveloperSelectionGroup.summary(commandsState, available: true),
                environmentStatus: AnyView(CaptureStatusText.parentSelection(environmentSelected.count, total: environmentIDs.count)),
                environmentSelection: AnyView(NativeSelectionCheckbox("", state: SelectionState.summarize(selected: environmentSelected, children: Array(environmentIDs)),
                    accessibilityTitle: "Select Variables & PATH", helpText: ShellDeclarationHelp.group(model.shellEnvironmentItems.map { .init(itemID: $0.id, label: $0.label, environment: $0.environment) }, capture: false), mixedSelectsAll: false) { model.selectShellItems(environmentIDs, included: $0) }),
                environmentItems: environmentIDs.isEmpty ? nil : AnyView(VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.shellEnvironmentItems) { item in
                        CaptureItemSelectionRow(title: item.label, included: Binding(get: { environmentSelected.contains(item.id) },
                            set: { model.selectItem("shell-zsh", item: item.id, included: $0) }),
                            provenance: item.environment?.provenance)
                    }
                }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset + 2 * CaptureReviewPresentation.hierarchyStep).padding(.trailing, 16)),
                settingsStatus: AnyView(shellSettings.parentStatus),
                settingsSelection: shellSettings.checkbox(model.shellSettingItems, title: DeveloperSelectionGroup.settingsTitle),
                settingsItems: shellSettings.rows(expanded: treeExpansion),
                integrationsStatus: AnyView(integrations.parentStatus),
                integrationsSelection: integrations.checkbox(model.integrationItems, title: DeveloperSelectionGroup.integrationsTitle),
                integrationsItems: integrations.integrationRows(expanded: treeExpansion),
                shellCommandsSelection: AnyView(NativeSelectionCheckbox("", state: commandsState,
                    accessibilityTitle: "Select Custom Commands", mixedSelectsAll: false) { model.selectShellParent(included: $0, commandsOnly: true) }
                    .disabled(!model.developerGroupAvailable(.shell) || model.runtime.isActive)),
                shellScripts: AnyView(ShellScriptSelectionView(scripts: model.shellScriptCandidates,
                    available: Set(model.availableShellScripts.map(\.id)), selected: model.authorizedShellScripts,
                    editable: !model.runtime.isActive, flow: .rebuild,
                    expanded: WorkflowExpansion.binding(ShellCommandPresentation.scriptsID, in: treeExpansion), select: model.selectShellScript,
                    selectAll: model.selectAllShellScripts, inspectionError: model.shellSelectionIssue, collapsedSelection: model.selectCollapsedShellScripts)),
                summary: { RestoreSelectionPresentation.summary($0, model: model) },
                attention: { rows in rows.contains { !$0.selectable || $0.reason != nil } ? "Saved Requirements Need Attention" : nil }) { area in
                    let area = area.id == "shell-zsh" ? CoreRestoreInspection.Area(domain: area.domain, label: area.label, selectionMode: area.selectionMode,
                        availability: area.availability, sourcePresent: area.sourcePresent, captureSelected: area.captureSelected, reason: area.reason,
                        items: area.items.filter { !CoreCaptureInventoryRow.Item.isEnvironmentID($0.id) }) : area
                    if area.id != "shell-zsh" || !area.items.isEmpty || area.selectionMode != "items" {
                    RestoreAreaSelectionView(model: model, area: area,
                        expansion: WorkflowExpansion.binding(area.id, in: treeExpansion),
                        hierarchyIndent: CaptureReviewPresentation.hierarchyStep * (CaptureHierarchy.group(for: area.id) == .vscode || (area.id == "shell-zsh" && area.selectionMode == "items") ? 2 : 1))
                    }
                }
            if !model.canPreview { Text("Choose requirements for this rebuild.").foregroundStyle(.secondary) }
        }.modifier(ShellParentConsentAlert(request: model.shellParentConsent, flow: .rebuild, resolve: model.resolveShellParent))
    }
    private var secureTransferGroup: AnyView? {
        guard model.inspection?.secureComponent == true else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RestoreRowGrid.spacing) {
                NativeSelectionCheckbox("", isOn: Binding(get: { model.includeSecure }, set: { model.selectSecureTransfer($0) }), accessibilityTitle: "Select SSH Keys")
                    .disabled(model.state != .review || model.runtime.isActive)
                    .frame(width: RestoreRowGrid.checkboxWidth, height: 28).padding(.leading, CaptureReviewPresentation.hierarchyStep)
                DisclosureGroup(isExpanded: WorkflowExpansion.binding(CaptureHierarchy.secureTransferID, in: treeExpansion)) { EmptyView() } label: {
                    CaptureRowColumns(
                        title: SelectionCategoryTitle(id: CaptureHierarchy.secureTransferID, title: "SSH Keys", symbol: "lock.shield", flow: .rebuild,
                            toggle: { WorkflowExpansion.binding(CaptureHierarchy.secureTransferID, in: treeExpansion).wrappedValue.toggle() }),
                        status: CaptureGroupStatus(summary: model.includeSecure ? model.identitySelectionSummary ?? "Selected" : "Off"))
                }.disclosureGroupStyle(SelectionCategoryDisclosureStyle())
                    .accessibilityIdentifier("capture.disclosure.SSH Keys")
            }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
            if treeExpansion.wrappedValue.contains(CaptureHierarchy.secureTransferID) {
                Text("Encrypted SSH keys. Existing keys won't be overwritten.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16).padding(.bottom, 8)
                VStack(alignment: .leading, spacing: 6) {
                    if model.secureDestinationsSupported {
                        Button("Customize…") { model.customizeDestinations() }
                            .disabled(!model.canCustomizeDestinations)
                            .accessibilityIdentifier("restore.secure.customize")
                    }
                    if let destinationSummary = model.destinationSummary {
                        Text(destinationSummary).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                    }
                }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16).padding(.bottom, 12)
                if model.secureIdentitySelectionSupported, let inventory = model.destinationInventory {
                    ForEach(inventory.items) { identity in
                        CaptureItemSelectionRow(title: identity.name, included: Binding(
                            get: { model.selectedIdentityIDs.contains(identity.id) },
                            set: { model.selectIdentity(identity.id, included: $0) }))
                            .disabled(!model.canCustomizeDestinations)
                    }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset + CaptureReviewPresentation.hierarchyStep * 2)
                        .padding(.trailing, 16).padding(.bottom, 8)
                }
                if let message = model.destinationMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        })
    }
}

// Only section placement is Desktop-owned; membership, modes and items stay Core-owned.
struct RestorePresentationSection: Identifiable {
    let id: String
    let groups: [CoreRestoreInspection.Group]
    static func project(_ groups: [CoreRestoreInspection.Group]) -> [Self] {
        let known = Set(WorkspaceCategoryStyle.groups.flatMap { $0.1 })
        let fallbackGroups = ["Applications & Tools": ["Applications", "Homebrew"],
            "Settings": ["macOS Settings", "VS Code Settings"], "Git": ["Git"],
            "SSH Configuration": ["SSH Configuration"], "Workspace": ["Workspace"], "Shell": ["Shell"]]
        var claimed = Set<String>()
        var sections = WorkspaceCategoryStyle.groups.map { title, ids in
            Self(id: title, groups: groups.compactMap { group in
                // New/unknown IDs retain their Core-declared visual group. Known
                // IDs use Status placement, including repositories in Workspace.
                let candidates = ids.filter(group.domains.contains) + group.domains.filter {
                    !known.contains($0) && (fallbackGroups[title] ?? []).contains(group.id)
                }
                let domains = candidates.filter { claimed.insert($0).inserted }
                return domains.isEmpty ? nil : CoreRestoreInspection.Group(id: group.id, domains: domains)
            })
        }
        let used = Set(sections.flatMap(\.groups).flatMap(\.domains))
        let other = groups.compactMap { group -> CoreRestoreInspection.Group? in
            let domains = group.domains.filter { !used.contains($0) }
            return domains.isEmpty ? nil : CoreRestoreInspection.Group(id: group.id, domains: domains)
        }
        if !other.isEmpty { sections.append(Self(id: "Other Findings", groups: other)) }
        return sections
    }
    static func includedAreas(_ inventory: [CoreRestoreInspection.Area]) -> [CoreRestoreInspection.Area] {
        // Older adapters without presence evidence remain visible, including empty/unsupported state.
        inventory.filter { $0.sourcePresent != false && $0.captureSelected != false }
    }
    static func visible(_ groups: [CoreRestoreInspection.Group], inventory: [CoreRestoreInspection.Area]) -> [Self] {
        project(groups).filter { !$0.areas(in: inventory).isEmpty }
    }
    func areas(in inventory: [CoreRestoreInspection.Area]) -> [CoreRestoreInspection.Area] {
        let domains = groups.flatMap(\.domains)
        var preferred = WorkspaceCategoryStyle.groups.first { $0.0 == id }?.1 ?? []
        if id == "Applications & Tools" { preferred = ["app-store"] + preferred.filter { $0 != "app-store" } }
        let order = preferred.filter(domains.contains) + domains.filter { !preferred.contains($0) }
        return order.compactMap { domain in inventory.first { $0.id == domain } }
    }
}

struct RestoreMacOSSelectionView: View {
    @ObservedObject var model: RestoreModel
    let group: CoreRestoreInspection.Group
    var expansion: Binding<Bool>? = nil
    var childExpansion: Binding<Bool>? = nil
    @RestoreViewState<Bool> private var expanded = false
    private var detailAreas: [CoreRestoreInspection.Area] {
        CaptureMacOSSettingsGroup.domainIDs.compactMap { id in
            model.areas.first { $0.id == id && group.domains.contains($0.id) && $0.sourcePresent != false && $0.captureSelected != false }
        }
    }
    private var available: Bool { model.areas.contains { group.domains.contains($0.id) && $0.selectable } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                if available {
                    NativeSelectionCheckbox("", state: model.groupState(group), accessibilityTitle: "Select " + group.id) {
                        model.selectGroup(group, included: $0)
                    }.frame(width: RestoreRowGrid.checkboxWidth, height: 48)
                } else { Color.clear.frame(width: RestoreRowGrid.checkboxWidth, height: 48).accessibilityHidden(true) }
                if !detailAreas.isEmpty {
                    DisclosureGroup(isExpanded: expansion ?? $expanded) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(detailAreas) { area in
                                HStack(alignment: .top, spacing: 12) {
                                    if area.selectable {
                                        NativeSelectionCheckbox("", state: model.selectionState(area), accessibilityTitle: "Select " + area.label) {
                                            model.selectArea(area.id, included: $0)
                                        }.frame(width: RestoreRowGrid.checkboxWidth, height: 48)
                                    } else { Color.clear.frame(width: RestoreRowGrid.checkboxWidth, height: 48).accessibilityHidden(true) }
                                    RestoreMacOSAreaDetails(area: area, expansion: childExpansion)
                                }
                            }
                        }.padding(.leading, 36).padding(.vertical, 4)
                    } label: { header }
                        .disclosureGroupStyle(TaskDisclosureStyle(contentTrailingInset: 0))
                } else {
                    header.padding(.trailing, 26).frame(minHeight: 48)
                }
            }
        }.padding(.horizontal, 16)
    }
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { title; Spacer(); status }
            VStack(alignment: .leading, spacing: 8) { title; status }
        }.padding(.vertical, 6)
    }
    private var title: some View {
        WorkspaceCategoryTitle(id: "macos-settings", title: group.id, fallbackSymbol: "slider.horizontal.3")
    }
    private var status: some View {
        HStack(spacing: 7) {
            if model.areas.contains(where: { group.domains.contains($0.id) && $0.sourcePresent != false && $0.captureSelected != false && (!$0.selectable || $0.reason != nil) }) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Needs Attention")
            }
            Text(!available ? "Unavailable" : model.groupState(group) == .none ? "Not selected" : model.groupState(group) == .all ? "Included" : "Partially included")
        }.font(.callout).foregroundStyle(.secondary)
    }
}

// Subdomains explain the existing category-only contract; no individual setting controls.
struct RestoreMacOSAreaDetails: View {
    let area: CoreRestoreInspection.Area
    var expansion: Binding<Bool>? = nil
    @RestoreViewState<Bool> private var expanded = false
    static func hasDetails(_ area: CoreRestoreInspection.Area) -> Bool {
        !area.items.isEmpty || area.reason != nil || !area.selectable
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !area.items.isEmpty {
                DisclosureGroup(isExpanded: expansion ?? $expanded) {
                    VStack(alignment: .leading, spacing: 7) { ForEach(area.displayItems) { item in Text(item.label) } }
                        .padding(.leading, 36).padding(.vertical, 4)
                } label: { title }
                    .disclosureGroupStyle(TaskDisclosureStyle())
            } else { title.frame(minHeight: 48) }
            if !area.selectable {
                Text("No selectable supported content is available in this saved environment.")
                    .font(.callout).foregroundStyle(.secondary).padding(.leading, 36)
            }
        }
    }
    private var title: some View {
        WorkspaceCategoryTitle(id: area.id, title: area.label, fallbackSymbol: "slider.horizontal.3").padding(.vertical, 6)
    }
}

enum RestoreStatusTone: Equatable {
    case success, warning, error, neutral
    var color: Color {
        switch self {
        case .success:
            Color(nsColor: Self.successColor)
        case .warning: Color(nsColor: .systemOrange)
        case .error: Color(nsColor: .systemRed)
        case .neutral: .secondary
        }
    }
    // Retain the system hue, with readable small text on light surfaces.
    static var successColor: NSColor {
        NSColor(name: NSColor.Name("MacseedRestoreSuccess")) { appearance in
            var green = NSColor.systemGreen
            appearance.performAsCurrentDrawingAppearance { green = NSColor.systemGreen.usingColorSpace(.sRGB) ?? .systemGreen }
            return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? green : green.blended(withFraction: 0.40, of: .black) ?? green
        }
    }
    static func status(_ status: DisplayStatus) -> Self {
        switch status {
        case .matching, .complete: .success
        case .attention, .missing, .different, .unverified, .unresolved: .warning
        default: .neutral
        }
    }
    static func domain(_ state: String) -> Self {
        switch state {
        case "Already Matches": .success
        case "Needs Attention": .warning
        case "Error", "Failed": .error
        default: .neutral
        }
    }
    static func prerequisite(_ state: String) -> Self {
        switch state {
        case "satisfied": .success
        case "external_action_required", "unsupported": .warning
        case "error", "failed": .error
        default: .neutral
        }
    }
}

struct RestorePreviewItemDetails: View {
    let items: [DisplayItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(items) { item in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).foregroundStyle(.primary)
                        Text(item.action).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.status == .matching || item.status == .ready {
                        Text(item.status == .matching ? "OK" : item.restoreReadyText ?? "Ready to Restore")
                            .font(.callout.weight(.medium)).foregroundStyle(RestoreStatusTone.status(item.status).color)
                    } else {
                        Label(item.status.rawValue, systemImage: item.status.symbol)
                            .font(.callout).foregroundStyle(RestoreStatusTone.status(item.status).color)
                    }
                }
            }
        }.padding(.vertical, 8)
    }
}

struct RestorePrerequisiteView: View {
    let condition: CoreRestorePreparation.Condition
    let label: String
    var showsHeading: Bool = true
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsHeading {
                HStack {
                    if !["satisfied", "safely_satisfiable"].contains(condition.status) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(RestoreStatusTone.prerequisite(condition.status).color)
                    }
                    Text(label).foregroundStyle(.primary)
                    Text("· " + status).foregroundStyle(RestoreStatusTone.prerequisite(condition.status).color)
                }
            }
            if condition.status != "satisfied" {
                Text(message).font(.callout)
            }
        }
    }
    private var status: String {
        switch condition.status {
        case "satisfied": "Ready"
        case "safely_satisfiable": "Ready during Rebuild"
        case "unsupported": "Unsupported"
        default: condition.code.contains("authorization_required") ? "Authorization Required" : "Action Required"
        }
    }
    var message: String {
        if let diagnostic = condition.diagnostic { return diagnostic.explanation }
        if condition.code == "privileged_lifecycle_unknown" {
            switch condition.recoveryReason {
            case "operation_active", "lifecycle_lock_held":
                return "Another operation holds the recovery lock. Refresh Preview after it finishes."
            case "workspace_image_attached", "unattributed_disk_change":
                return "Disk attachments differ from the saved evidence. Inspect mounted images before refreshing Preview."
            case "workspace_content_retained", "partial_cask_registration":
                return "The interrupted installation left files behind. Preserve them and inspect the Cask before retrying."
            case "operation_owner_changed", "operation_resource_changed", "resource_directory_changed",
                 "registration_changed_after_collection", "terminal_receipt_mismatch":
                return "The retained resources have changed owners or no longer match their record. Preserve them for review."
            case "vscode_collection_unconfirmed":
                return "VS Code extension work has no confirmed completion. Preserve its journal and inspect VS Code before retrying."
            case "git_collection_unconfirmed":
                return "Git work has no confirmed completion. Preserve the checkout and its journal for review."
            case "operation_collection_missing", "process_quiescence_unconfirmed":
                return "The prior process was never confirmed stopped by its owner. Preserve its journal and inspect the operation in View Log."
            case .some:
                return "Recovery evidence is incomplete. Preserve the journals and review the interrupted operation in View Log."
            case nil: break
            }
        }
        return switch condition.code {
        case "homebrew_installation_requires_interaction": "Install Homebrew, then Refresh Preview."
        case "homebrew_unavailable": "Couldn’t read Homebrew state. Rebuild is blocked until it can be checked."
        case "ssh_configuration_not_ready": "The selected SSH configuration is unavailable or conflicts with this Mac. Review it or exclude SSH Configuration, then Refresh Preview."
        case "ssh_configuration_observation_failed": "Couldn’t read SSH configuration. Rebuild is blocked until it can be checked."
        case "privileged_lifecycle_unknown": "External work may still be running. Rebuild is blocked until it can be safely checked."
        case "vscode_cli_required", "vscode_cli_unavailable": "Make the Visual Studio Code command-line tool available, then Refresh Preview."
        case "vscode_cli_ambiguous": "Resolve the multiple Visual Studio Code installations, then Refresh Preview."
        case "git_required", "git_unavailable": "Make Git available, then Refresh Preview."
        case "age_required", "age_unavailable": "The bundled Secure Transfer tool is missing or damaged. Rebuild or reinstall Macseed, then Refresh Preview."
        case "workspace_restore_not_enabled": CoreRestorePreparation.workspacePreviewReasons[condition.code]!
        case "mas_required", "mas_unavailable": "Make the App Store command-line tool available, then Refresh Preview."
        case "internet_required": "Connect this Mac to the internet, then Refresh Preview."
        case "command_line_tools_required": "Install the macOS Command Line Tools outside Macseed, then Refresh Preview."
        case "authorization_required", "cask_authorization_required": "Selected work requires external authorization. Resolve it outside this Preview, then Refresh Preview."
        case "preview_observation_failed": "Current state could not be inspected reliably. Resolve the inspection issue, then Refresh Preview."
        default:
            switch condition.status {
            case "safely_satisfiable": "This prerequisite will be handled during Rebuild."
            case "unsupported": "This requirement cannot be restored in this version."
            default: "Resolve this requirement outside Macseed, then Refresh Preview to inspect the current state."
            }
        }
    }
}

struct RestoreConfirmationSheet: View {
    let plan: CoreRestorePreparation?
    let scriptConsentReady: Bool
    let cancel: () -> Void
    let rebuild: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rebuild this Mac?").font(.title2).accessibilityAddTraits(.isHeader)
            Text("Macseed will apply the changes shown in Preview.")
            if plan?.hasBlockedSelectedWork == true {
                Text("Some selected work is blocked and will remain unchanged.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel", role: .cancel, action: cancel)
                Button("Rebuild", action: rebuild).buttonStyle(.borderedProminent).disabled(!scriptConsentReady)
            }
        }.padding(24).frame(width: 420).interactiveDismissDisabled()
    }
}

struct RestoreView: View {
    @ObservedObject var model: RestoreModel
    @ObservedObject var runtime: CoreRuntime
    var categoryExpansion: Binding<Bool>? = nil
    var selectionExpansion: Binding<Set<String>>? = nil
    var showsRebuildActions = true
    var showsPreviewActions = true
    var showsSelectionActions = true
    var showsPreparationActions = true
    var showsResultActions = true
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            if model.showingAppStore {
                AppStoreRestoreScreen(model: model)
            } else {
            switch model.state {
            case .choose:
                WorkspacePrimaryActionCard(title: "Choose a Saved Environment", symbol: ProductTask.restore.symbol, tint: WorkspaceIdentity.tint(.restore),
                    message: "Choose a captured environment to inspect a read-only Preview before rebuilding this Mac.",
                    notice: "Nothing changes until you explicitly choose Rebuild.") {
                    Button("Choose Saved Environment…", action: chooseBundle).buttonStyle(.borderedProminent).disabled(runtime.isActive)
                }
            case .inspecting, .preparing:
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 16) {
                        ProgressView().controlSize(.large)
                            .frame(width: 40, height: 40).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.unlockingDestinations ? "Unlocking SSH Identity List" : "Preparing Rebuild Preview").font(.title2.weight(.bold))
                                .accessibilityAddTraits(.isHeader)
                            Text(runtime.stopping ? "Stopping Preview…" : model.unlockingDestinations ? "Authenticating the encrypted package to configure destinations…" : "Inspecting the selected environment and checking prerequisites…")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    Label("Read-only inspection — no changes will be made to this Mac.", systemImage: "checkmark.shield")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                if showsPreparationActions { RestorePreparationActions(stopping: runtime.stopping, cancel: { model.cancel() }) }
            case .review, .preview, .confirming:
                if let source = model.source {
                    HStack {
                        Label(source.lastPathComponent, systemImage: "shippingbox").font(.headline)
                        Spacer()
                        Button("Change…", action: chooseBundle).disabled(model.busy || runtime.isActive)
                    }
                }
                if model.state == .review {
                    Text("Choose what to rebuild").font(.headline)
                    RestoreSelectionContent(model: model, expansion: selectionExpansion, expandAll: categoryExpansion)
                    if showsSelectionActions {
                        RestoreSelectionActions(status: model.selectionSummary, canPreview: model.canPreview, preview: { model.refreshPreview() }, reviewModel: model)
                    }
                } else if let prepared = model.preparation, let preview = model.preview {
                    let tasks = RestoreTaskPresentation(preview: preview, plan: prepared)
                    let needsAttention = model.previewNeedsRefresh || preview.needsAttention(prepared)
                    RestorePreviewContent(
                        title: needsAttention ? "Needs Attention" : prepared.hasComparedExecutableChanges ? (model.ready ? "Ready to Rebuild" : "Changes planned") : model.appStoreSelected ? "No automatic changes required" : "Everything already matches",
                        state: needsAttention ? .attention : prepared.hasComparedExecutableChanges ? .planned : .matching,
                        domains: tasks.automaticDomains,
                        scopeWarnings: RestoreTaskPresentation.scopeWarningMessages(prepared),
                        alreadyMatches: !prepared.hasComparedExecutableChanges,
                        previewEvaluated: model.source != nil && [.preview, .confirming].contains(model.state) && prepared.errorCount == 0,
                        prerequisites: RestorePrerequisiteSummaryPresentation(conditions: prepared.readiness.conditions, ready: prepared.readiness.ready, hasInstallerPreparations: !model.installerPreparationRows.isEmpty),
                        areas: model.areas,
                        settingsCategories: RestoreSettingsPresentation.children(tasks.automaticDomains, categories: preview.categories),
                        itemTitles: RestoreSettingsPresentation.titles(prepared.plan),
                        categoryExpansion: categoryExpansion,
                        appStore: model.appStoreSelected ? tasks.appStore : nil, reviewAppStore: { model.reviewAppStore() },
                        showsActions: showsPreviewActions, needsRefresh: model.previewNeedsRefresh, retryMessage: model.prerequisiteRetryMessage, retrying: model.retryingPrerequisites,
                        checkAgain: { Task { await model.checkPrerequisites() } },
                        back: { model.back() }, refresh: { model.refreshPreview() }, rebuild: { model.requestRebuild() }, canRebuild: model.canRebuild, reviewModel: model,
                        plannedShellScripts: prepared.plan.contains { $0.domain == "shell-zsh" && $0.disposition == "planned" } ? prepared.shellScripts ?? [] : [])
                }
            case .rebuilding:
                if let preview = model.executionPreview, let plan = model.executionPlan {
                    let tasks = RestoreTaskPresentation(preview: preview, plan: plan, events: model.categoryPresentationEvents, executing: true, operationProgress: true)
                    RestoreRebuildProgressContent(tasks: tasks, activity: model.activity,
                        stopping: runtime.stopping, gracefulWaiting: runtime.gracefulStopState == .accepted)
                }
                if let message = runtime.gracefulStopMessage { Text(message).font(.callout).foregroundStyle(.secondary) }
                if showsRebuildActions {
                    RestoreRebuildActions(stopping: runtime.stopping, stop: { model.requestStop() }, force: { model.requestForceStop() }, gracefulWaiting: runtime.gracefulStopRequested, logRuntime: runtime)
                }
            case .result:
                if let result = model.executionResult {
                    RestoreResultContent(result: result,
                        showsActions: showsResultActions,
                        tasks: model.executionPreview.flatMap { preview in model.executionPlan.map { plan in
                            RestoreTaskPresentation(preview: preview, plan: plan, events: model.categoryPresentationEvents,
                                result: result, executing: true, operationProgress: true)
                        } },
                        reviewAppStore: model.appStoreSelected ? { model.reviewAppStore() } : nil,
                        refresh: { model.checkCurrentState() }, done: { model.finish() }, logRuntime: runtime)
                }
            case .failed, .cancelled:
                Label(model.state == .cancelled ? "Rebuild Preparation Cancelled" : "Can't Prepare Rebuild", systemImage: "exclamationmark.triangle").font(.title2)
                if let failure = model.failure { Text(failure) }
                HStack {
                    RestoreReviewLogButton(model: model)
                    Button("Choose Saved Environment…", action: chooseBundle)
                    if model.canPreview { Button("Refresh Preview") { model.refreshPreview() } }
                    if model.inspection != nil { Button("Back") { model.back() } }
                }
            }
            }
        }
        .modifier(OperationLogPresenter(runtime: runtime))
        .sheet(item: Binding(get: { runtime.operationID == model.operationID && ([.preparing, .rebuilding].contains(model.state) || (model.state == .review && runtime.operation == .sshRestoreReview)) ? runtime.secureChallenge : nil }, set: { _ in })) { challenge in
            CaptureSecureInputView(runtime: runtime, challenge: challenge, restoring: true, comparing: model.state == .preparing,
                customizing: model.unlockingDestinations || runtime.operation == .sshRestoreReview).id(challenge.id)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: Binding(get: { model.showingDestinations }, set: { if !$0 { model.dismissDestinations() } })) {
            RestoreDestinationsView(model: model)
        }
        .sheet(isPresented: Binding(get: { model.installerConsent }, set: { if !$0 { model.cancelInstallerPreparation() } })) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Prepare installers?").font(.title2)
                Text("Macseed will download and inspect the following installers to determine their application payloads. Installer scripts will not run and no applications will be installed. Rebuild requires separate confirmation.")
                ForEach(model.installerPreparationRows, id: \.itemID) { row in Text(row.displayName ?? row.itemID) }
                HStack {
                    Button("Cancel", role: .cancel) { model.cancelInstallerPreparation() }
                    Button("Download and Inspect") { model.confirmInstallerPreparation() }.buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width: 460).interactiveDismissDisabled()
        }
        .sheet(isPresented: Binding(get: { model.state == .confirming }, set: { if !$0 { model.cancelRebuildConfirmation() } })) {
            RestoreConfirmationSheet(plan: model.preparation, scriptConsentReady: model.shellScriptConsentReady,
                cancel: model.cancelRebuildConfirmation, rebuild: model.confirmRebuild)
        }
        .sheet(isPresented: Binding(get: { model.stopConfirmation }, set: { if !$0 { model.dismissStopConfirmation() } })) {
            VStack(alignment: .leading, spacing: 16) {
                Text(model.forceStopConfirmation ? "Force Stop Rebuild?" : "Stop rebuilding?").font(.title2).accessibilityAddTraits(.isHeader)
                Text(model.forceStopConfirmation ? "Force Stop will interrupt the current operation. This may leave some changes incomplete and require additional steps before rebuilding again." : "Rebuild is still in progress. Stopping it may leave some changes already applied to this Mac. A fresh Rebuild Preview will be required before another Rebuild.")
                HStack {
                    Button(model.forceStopConfirmation ? "Continue Waiting" : "Continue Rebuild") { model.dismissStopConfirmation() }.keyboardShortcut(.defaultAction)
                    Button(model.forceStopConfirmation ? "Force Stop" : "Stop Rebuild", role: model.forceStopConfirmation ? .destructive : nil) { model.confirmStop() }
                        .tint(model.forceStopConfirmation ? .red : .accentColor)
                        .foregroundStyle(model.forceStopConfirmation ? Color.red : Color.primary)
                }
            }.padding(24).frame(width: 420).interactiveDismissDisabled()
                .onExitCommand { model.dismissStopConfirmation() }
        }
    }
    private func chooseBundle() {
        let panel = NSOpenPanel()
        panel.title = "Choose Saved Environment"
        panel.allowedContentTypes = [UTType(filenameExtension: "mbt", conformingTo: .data)!]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { model.choose(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}

// Real and synthetic Preview share the same presentation hierarchy and spacing.
struct RestorePreviewContent: View {
    let title: String
    let state: TaskRowState
    let domains: [TaskDomainPresentation]
    var scopeWarnings: [String] = []
    let alreadyMatches: Bool
    var previewEvaluated = false
    let prerequisites: RestorePrerequisiteSummaryPresentation
    let areas: [CoreRestoreInspection.Area]
    var settingsCategories: [TaskDomainPresentation] = []
    var itemTitles: [String: String] = [:]
    var categoryExpansion: Binding<Bool>? = nil
    var appStore: AppStoreRestorePresentation? = nil
    var reviewAppStore: (() -> Void)? = nil
    var showsActions = true
    var needsRefresh = false
    var retryMessage: String? = nil
    var retrying = false
    var checkAgain: (() -> Void)? = nil
    var back: (() -> Void)? = nil
    var refresh: (() -> Void)? = nil
    var rebuild: (() -> Void)? = nil
    var canRebuild = false
    var reviewModel: RestoreModel? = nil
    var plannedShellScripts: [CoreShellScript] = []
    var showsFixIssues: Bool { prerequisites.canFixIssues }
    var visibleDomains: [TaskDomainPresentation] { domains.filter(RestorePreviewVisibility.includes) }
    var visibleSettings: [TaskDomainPresentation] { settingsCategories.filter(RestorePreviewVisibility.includes) }
    var manualInventory: AppStoreRestorePresentation? { appStore.flatMap { $0.items.isEmpty ? nil : $0 } }
    var manualWork: AppStoreRestorePresentation? { manualInventory.flatMap { $0.allInstalled ? nil : $0 } }
    var unexplainedReadiness: Bool { !prerequisites.ready && prerequisites.conditions.isEmpty }
    var showsPrerequisites: Bool {
        showsFixIssues || !prerequisites.manualConditions.isEmpty || unexplainedReadiness || retryMessage != nil
    }
    var prerequisitesSatisfied: Bool {
        previewEvaluated && !needsRefresh && !retrying && prerequisites.ready && !prerequisites.needsAttention
            // The secure bridge is an execution-launch requirement, not a failed
            // environment observation. Secure comparison still owns item status.
            && prerequisites.conditions.allSatisfy { $0.status == "satisfied" || $0.isSecureLaunchRequirement }
    }
    var allMatchCount: Int? {
        let items = domains.flatMap(\.previewItems)
        guard alreadyMatches, state == .matching, prerequisitesSatisfied, retryMessage == nil, scopeWarnings.isEmpty, !canRebuild,
              items.allSatisfy(RestorePreviewVisibility.isMatching),
              domains.allSatisfy({ !RestorePreviewVisibility.includes($0) }),
              manualInventory == nil || manualInventory?.allInstalled == true else { return nil }
        let count = items.count + (manualInventory?.items.count ?? 0)
        return count > 0 ? count : nil
    }
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            previewHeading
            if needsRefresh {
                Label("Selection changed. Refresh Preview to update counts and prerequisites. The current Preview shows the previous selection.", systemImage: "arrow.clockwise")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Automatic Rebuild").font(.headline)
            if let count = allMatchCount {
                WorkspaceMetricCard(title: "Everything Already Matches", value: "\(count) \(count == 1 ? "item" : "items")",
                    symbol: "checkmark.circle", tint: RestoreStatusTone.success.color,
                    explanation: "All selected items already match this Mac.\nNo changes needed.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("restore.preview.allMatching")
            } else {
                RestorePreviewMetrics(domains: domains)
            }
            ForEach(scopeWarnings, id: \.self) { Text($0).font(.callout).foregroundStyle(.orange) }
            if !visibleDomains.isEmpty || listLeadingContent != nil {
                TaskDomainList(domains: visibleDomains.map { domain in
                    var previewDomain = domain
                    previewDomain.previewOnly = true
                    return previewDomain
                }, leadingContent: listLeadingContent,
                    restoreSettingsPreview: true, restorePreviewHierarchy: true, settingsCategories: visibleSettings, itemTitles: itemTitles,
                    expansion: categoryExpansion.map { binding in Binding(get: { binding.wrappedValue ? RestorePreviewHierarchy.disclosureIDs(visibleDomains, settings: visibleSettings, plannedShellScripts: plannedShellScripts) : [] }, set: { binding.wrappedValue = !$0.isEmpty }) },
                    settingsExpansion: categoryExpansion, prerequisiteReasons: prerequisites.sharedReasons, plannedShellScripts: plannedShellScripts)
                .environment(\.restoreTrailingSamples, manualWork.map { [RestoreTrailingSample(title: $0.categoryStatus, disclosure: false)] } ?? [])
                // Use the workspace's outer padding for the native scrollbar;
                // keep the scroll content and its status column at their existing width.
                .contentMargins(.trailing, pinnedList ? 18 : 0, for: .scrollContent)
                .padding(.trailing, pinnedList ? -18 : 0)
            }
            if showsActions {
                RestorePreviewActions(back: back, refresh: refresh, rebuild: rebuild, canRebuild: canRebuild, showsRebuild: appStore == nil || !domains.isEmpty, reviewModel: reviewModel)
            }
        }
    }
    private var previewHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                previewTitle
                readOnlyNotice
            }
            VStack(alignment: .leading, spacing: 4) {
                previewTitle
                readOnlyNotice
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var previewTitle: some View {
        Text("Rebuild Preview").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
    }
    private var readOnlyNotice: some View {
        Text("Read-only preview — no changes are made.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private var fixIssuesButton: some View {
        Button(retrying ? "Checking…" : "Fix Issues…") { checkAgain?() }
            .disabled(checkAgain == nil || needsRefresh || retrying)
    }
    private var fixIssuesExplanation: some View {
        Text("Macseed will guide you through available fixes. Your approval may be required. No applications will be installed yet.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private var prerequisiteDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceSectionHeader(title: "Prerequisites", prominent: true)
            if showsFixIssues {
                VStack(alignment: .leading, spacing: 6) {
                    fixIssuesButton
                    fixIssuesExplanation
                }
            }
            RestorePrerequisiteSummaryView(summary: prerequisites, areas: areas,
                homebrewRecheck: reviewModel.map { model in { model.refreshPreview() } }, showsHeading: false)
            if unexplainedReadiness {
                Text(previewEvaluated ? "Prerequisite readiness was not confirmed. Refresh Preview."
                    : "Preview evaluation is incomplete. Refresh Preview.")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let retryMessage { Text(retryMessage).font(.callout).foregroundStyle(.secondary) }
        }.accessibilityIdentifier("restore.preview.prerequisites")
    }
    private var listLeadingContent: AnyView? {
        guard showsPrerequisites || prerequisites.operationAvailabilityMessage != nil || manualWork != nil else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            if showsPrerequisites { prerequisiteDetails }
            if let message = prerequisites.operationAvailabilityMessage {
                Label(message, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let appStore = manualWork {
                WorkspaceSectionHeader(title: "Manual Installation", prominent: true)
                AppStoreRestoreCard(summary: appStore, review: reviewAppStore)
            }
        })
    }
}

struct RestorePreparationActions: View {
    let stopping: Bool
    let cancel: () -> Void
    var body: some View {
        HStack {
            Button("Cancel", role: .cancel, action: cancel).disabled(stopping)
            Spacer()
        }
    }
}

struct RestoreSelectionActions: View {
    let status: String
    let canPreview: Bool
    let preview: () -> Void
    var reviewModel: RestoreModel? = nil
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                if let reviewModel { RestoreReviewLogButton(model: reviewModel) }
                if let reviewModel { RestoreReviewCancelButton(model: reviewModel) }
                Text(status).font(.callout).foregroundStyle(.secondary)
                Spacer(); action
            }
            VStack(alignment: .leading, spacing: 8) {
                if let reviewModel { RestoreReviewLogButton(model: reviewModel) }
                if let reviewModel { RestoreReviewCancelButton(model: reviewModel) }
                Text(status).font(.callout).foregroundStyle(.secondary); action
            }
        }
    }
    private var action: some View {
        Button("Preview Rebuild", action: preview).buttonStyle(.borderedProminent).disabled(!canPreview)
    }
}

struct RestoreReviewCancelButton: View {
    @ObservedObject var model: RestoreModel
    var body: some View {
        Button("Cancel", action: model.requestReviewCancellation).disabled(!model.canCancelReview)
            .alert("Discard Current Rebuild Selection?", isPresented: Binding(
                get: { model.reviewCancelConfirmation },
                set: { if !$0 { model.keepReviewSelection() } })) {
                    Button("Keep Selection", role: .cancel, action: model.keepReviewSelection).keyboardShortcut(.defaultAction)
                    Button("Discard and Cancel", role: .destructive, action: model.confirmReviewCancellation)
                        .disabled(!model.canCancelReview)
                } message: {
                    Text("The current Rebuild selection and any prepared Preview will be discarded. The saved environment file will not be changed.")
                }
    }
}

struct RestorePreviewActions: View {
    var back: (() -> Void)? = nil
    var refresh: (() -> Void)? = nil
    var rebuild: (() -> Void)? = nil
    var canRebuild = false
    var showsRebuild = true
    var reviewModel: RestoreModel? = nil
    var body: some View {
        HStack {
            if let reviewModel { RestoreReviewLogButton(model: reviewModel) }
            Button("Back") { back?() }.disabled(back == nil)
            Button("Refresh Preview") { refresh?() }.disabled(refresh == nil)
            Spacer()
            if showsRebuild { Button("Rebuild") { rebuild?() }.buttonStyle(.borderedProminent).disabled(!canRebuild || rebuild == nil) }
        }
    }
}

struct RestoreReviewLogButton: View {
    @ObservedObject var model: RestoreModel
    var body: some View {
        let runtime = model.runtime
        if let reference = runtime.operationLogReference(matching: model.operationID),
           OperationLogVisibility.restore(model.state, active: runtime.isActive, reference: reference,
               terminal: !runtime.isActive, failedOperation: runtime.operationID == model.operationID && [.failed, .cancelled].contains(runtime.state)) {
            OperationLogButton(runtime: runtime, reference: reference)
        } else if [.failed, .cancelled].contains(model.state), !runtime.isActive {
            Text("Log unavailable").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct RestoreRebuildActions: View {
    var stopping = false
    var stop: (() -> Void)? = nil
    var force: (() -> Void)? = nil
    var gracefulWaiting = false
    var logRuntime: CoreRuntime? = nil
    var body: some View {
        HStack {
            Spacer()
            Button("Stop Rebuild", role: .cancel) { stop?() }.disabled(stopping || gracefulWaiting || stop == nil)
            Button("Force Stop", role: .destructive) { force?() }.tint(.red).foregroundStyle(.red).disabled(stopping || force == nil)
        }
    }
}

// Execution content deliberately has no Preview summary or readiness inventory.
struct RestoreRebuildProgressContent: View {
    let tasks: RestoreTaskPresentation
    let activity: String
    let stopping: Bool
    var gracefulWaiting = false
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            Text("Rebuilding this Mac").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                ProgressView()
                Text(stopping ? "Force Stop Requested. Completed changes may remain." : gracefulWaiting ? "Stopping Rebuild…" : activity).foregroundStyle(.secondary)
            }
            RestoreExecutionCategories(domains: tasks.automaticDomains)
        }
    }
}

struct RestoreExecutionCategories: View {
    let domains: [TaskDomainPresentation]
    var showsWarnings = true
    var resultStatuses = false
    var appStore: AppStoreRestorePresentation? = nil
    var reviewAppStore: (() -> Void)? = nil
    var resultTrailingSamples: [RestoreTrailingSample]? = nil
    @RestoreViewState private var expandedCategories: Set<String> = []
    static func disclosureIDs(_ domains: [TaskDomainPresentation], appStore: AppStoreRestorePresentation? = nil) -> Set<String> {
        Set(domains.flatMap { [$0.id] + Array(disclosureIDs($0.rebuildResultChildren)) }
            + (appStore?.items.isEmpty == false ? ["app-store"] : []))
    }
    static func toggledCategories(_ expanded: Set<String>, ids: Set<String>) -> Set<String> {
        WorkflowExpansion.toggled(expanded, available: ids)
    }
    // Flatten the accepted presentation order without changing original row evidence.
    static func orderedRows(_ domains: [TaskDomainPresentation], appStore: AppStoreRestorePresentation? = nil) -> [TaskDomainPresentation] {
        var result = RestorePreviewHierarchy.sections(domains).flatMap(\.rows)
        if let secure = domains.first(where: { $0.id == CoreRestorePreparation.secureDomain }) { result.append(secure) }
        if let appStore, !appStore.items.isEmpty {
            let row = TaskDomainPresentation(id: "app-store", title: "App Store Applications", symbol: "app", items: [])
            result.insert(row, at: 0)
        }
        return result
    }
    static func sectionTitle(_ domain: TaskDomainPresentation) -> String? {
        if [ShellCommandPresentation.scriptsID, DeveloperSelectionGroup.environmentID, DeveloperSelectionGroup.settingsID].contains(domain.id) { return "For Experienced Users" }
        if DeveloperSelectionGroup.group(for: domain.id) != nil { return "For Experienced Users" }
        switch CaptureHierarchy.group(for: domain.id) {
        case .applicationsTools, .macOSSettings, .vscode: return "Standard Setup"
        case .advanced: return "For Experienced Users"
        case .otherFindings: return nil
        }
    }
    private func categoryTitle(_ domain: TaskDomainPresentation) -> some View {
        WorkspaceCategoryTitle(id: domain.id, title: domain.title, fallbackSymbol: domain.symbol,
            usesProvidedTitle: domain.id == "shell-zsh")
    }
    private func categoryStatus(_ domain: TaskDomainPresentation) -> some View {
        Group {
            if resultStatuses { RestoreResultStatusLabel(state: domain.executionStatus) }
            else { TaskStatusLabel(state: domain.executionStatus, title: domain.executionStatusTitle) }
        }.frame(width: TaskRowLayout.statusWidth, alignment: .leading)
    }
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            if resultStatuses && (!domains.isEmpty || appStore != nil) {
                HStack {
                    Text("Details by Category").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    let ids = Self.disclosureIDs(domains, appStore: appStore)
                    if !ids.isEmpty {
                        Button(WorkflowExpansion.allExpanded(expandedCategories, available: ids) ? "Collapse All" : "Expand All") {
                            expandedCategories = Self.toggledCategories(expandedCategories, ids: ids)
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
            }
            if resultStatuses {
                HStack(spacing: 12) {
                    ForEach(RestoreFinalDomain.outcomes, id: \.self) { label in
                        Label(label == "Success" ? "Successful" : label, systemImage: "circle.fill")
                            .font(.caption).foregroundStyle(RestoreFinalDomain.tone(label))
                    }
                }
            }
            if !domains.isEmpty || appStore?.items.isEmpty == false {
                WorkflowList {
                    let rows = Self.orderedRows(domains.filter { $0.id != "app-store" }, appStore: appStore)
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, domain in
                            if let section = Self.sectionTitle(domain), index == 0 || Self.sectionTitle(rows[index - 1]) != section {
                                WorkspaceSectionHeader(title: section)
                                    .padding(.horizontal, 16)
                            }
                            if domain.id == "app-store", let appStore {
                                AppStoreRestoreResultRow(summary: appStore, review: reviewAppStore, expansion: Binding(
                                    get: { expandedCategories.contains("app-store") },
                                    set: { value in
                                        if value { expandedCategories.insert("app-store") } else { expandedCategories.remove("app-store") }
                                    }))
                            } else if resultStatuses {
                                RestoreFinalDomain(domain: domain, expansion: Binding(
                                    get: { expandedCategories.contains(domain.id) },
                                    set: { value in
                                        if value { expandedCategories.insert(domain.id) } else { expandedCategories.remove(domain.id) }
                                    }), treeExpansion: $expandedCategories,
                                    hierarchyStep: domain.id == "shell-zsh" ? CaptureReviewPresentation.hierarchyStep : 36 + 16, rebuildResult: true)
                            } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    categoryTitle(domain)
                                    Spacer()
                                    categoryStatus(domain)
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    categoryTitle(domain)
                                    categoryStatus(domain).frame(maxWidth: .infinity, alignment: .trailing)
                                }
                            }.padding(.vertical, 6).frame(minHeight: 48).padding(.horizontal, 16)
                            }
                            if domain.id != rows.last?.id { Divider() }
                        }
                    }.modifier(WorkspaceCardSurface())
                }
            }
        }.environment(\.restoreTrailingSamples, resultTrailingSamples ?? RestoreTrailingSample.result(domains, appStore: appStore, rebuildResult: resultStatuses))

    }
}

// Retain the accepted status lane measurement; counts and chevrons align within it.
// Narrow rows retain the status origin below the title and use the full row width.
struct RestoreResultColumns: Layout {
    // Preserve the previous 36pt disclosure indentation plus 16pt child inset.
    static func titleInset(depth: Int, item: Bool = false, step: CGFloat = 36 + 16) -> CGFloat {
        CGFloat(depth) * step + (item ? 36 : 0)
    }
    private func geometry(_ width: CGFloat, _ subviews: Subviews) -> (lane: CGFloat, stacked: Bool) {
        let lane = min(width, max(subviews[1].sizeThatFits(.unspecified).width, subviews[2].sizeThatFits(.unspecified).width))
        return (lane, width < lane + 180)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let geometry = geometry(width, subviews)
        let title = subviews[0].sizeThatFits(.init(width: geometry.stacked ? width : width - geometry.lane - 12, height: nil))
        let trailing = subviews[1].sizeThatFits(.init(width: geometry.stacked ? width : geometry.lane, height: nil))
        return CGSize(width: width, height: geometry.stacked ? title.height + 8 + trailing.height : max(title.height, trailing.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let geometry = geometry(bounds.width, subviews)
        let titleWidth = geometry.stacked ? bounds.width : bounds.width - geometry.lane - 12
        let title = subviews[0].sizeThatFits(.init(width: titleWidth, height: nil))
        let trailingWidth = geometry.stacked ? bounds.width : geometry.lane
        let trailing = subviews[1].sizeThatFits(.init(width: trailingWidth, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + (geometry.stacked ? 0 : (bounds.height - title.height) / 2)),
            anchor: .topLeading, proposal: .init(width: titleWidth, height: nil))
        subviews[1].place(at: CGPoint(x: geometry.stacked ? bounds.minX : bounds.maxX - geometry.lane,
            y: bounds.minY + (geometry.stacked ? title.height + 8 : (bounds.height - trailing.height) / 2)),
            anchor: .topLeading, proposal: .init(width: trailingWidth, height: nil))
        // The third child is a hidden measurement reference, not a rendered column.
    }
}

struct RestoreTrailingSample {
    let title: String
    var subtitle: String? = nil
    var counts: [(String, Int)] = []
    var disclosure = true
    static func result(_ domains: [TaskDomainPresentation], appStore: AppStoreRestorePresentation?, rebuildResult: Bool = false) -> [Self] {
        var samples: [Self] = []
        func append(_ domain: TaskDomainPresentation) {
            samples.append(Self(title: RestoreResultDetails.title(domain), counts: RestoreFinalDomain.counts(domain)))
            samples += domain.resultVisibleItems.flatMap { item in
                RestoreResultDetails.labels(item).map { Self(title: $0, disclosure: false) }
            }
            (rebuildResult ? domain.rebuildResultChildren : domain.resultChildren).forEach(append)
        }
        domains.forEach(append)
        if let appStore { samples.append(Self(title: appStore.categoryStatus, counts: appStore.counts)) }
        // Repeated leaf labels need only one measurement, even in large selections.
        var seen = Set<String>()
        return samples.filter {
            let key = $0.title + String($0.disclosure) + $0.counts.map { $0.0 + String($0.1) }.joined(separator: "|")
            return seen.insert(key).inserted
        }
    }
}

private struct RestoreTrailingSamplesKey: EnvironmentKey {
    static let defaultValue: [RestoreTrailingSample] = []
}
extension EnvironmentValues {
    var restoreTrailingSamples: [RestoreTrailingSample] {
        get { self[RestoreTrailingSamplesKey.self] }
        set { self[RestoreTrailingSamplesKey.self] = newValue }
    }
}

struct RestoreTrailingReference: View {
    var statusWidth: CGFloat? = nil
    @Environment(\.restoreTrailingSamples) private var samples
    var body: some View {
        ZStack {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        TaskStatusLabel(state: .waiting, title: sample.title)
                        if let subtitle = sample.subtitle { Text(subtitle).font(.caption).padding(.leading, TaskRowLayout.iconWidth + 7) }
                    }.frame(width: statusWidth, alignment: .leading)
                    if !sample.counts.isEmpty { RestoreCountBadges(counts: sample.counts) }
                    if sample.disclosure { RestoreDisclosureIndicator(expanded: false) }
                }.fixedSize()
            }
        }.hidden().accessibilityHidden(true)
    }
}

struct RestoreDisclosureIndicator: View {
    var expanded: Bool
    var body: some View {
        Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .frame(width: 12).accessibilityHidden(true)
    }
}

struct RestoreCountBadges: View {
    let counts: [(String, Int)]
    static func color(_ label: String) -> Color {
        if label == "Match" { return RestoreStatusTone.success.color }
        if label == "Planned" { return .blue }
        if label == "Attention" { return RestoreStatusTone.warning.color }
        if label == "Unverified" { return .secondary }
        if ["Installed", "All Installed"].contains(label) { return RestoreStatusTone.success.color }
        if label == "Missing" { return .orange }
        return RestoreFinalDomain.tone(label)
    }
    var body: some View {
        HStack(spacing: 6) {
            ForEach(counts.filter { $0.1 > 0 }, id: \.0) { label, count in
                WorkflowCountPill(count: count, label: label, tint: Self.color(label))
            }
        }
    }
}

struct RestoreResultCategoryHeader: View {
    let id: String
    let title: String
    let symbol: String
    let state: TaskRowState
    let status: String
    let counts: [(String, Int)]
    var depth = 0
    var expanded = false
    var showsStatus = true
    var hierarchyStep: CGFloat = 36 + 16
    var body: some View {
        RestoreResultColumns {
            WorkspaceCategoryTitle(id: id, title: title, fallbackSymbol: symbol)
                .padding(.leading, RestoreResultColumns.titleInset(depth: depth, step: hierarchyStep)).fixedSize(horizontal: false, vertical: true)
            RestoreTrailingControls(status: RestoreResultStatusLabel(state: state, title: status)
                .opacity(showsStatus ? 1 : 0).accessibilityHidden(!showsStatus),
                counts: counts, expanded: expanded, statusWidth: TaskRowLayout.statusWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
            RestoreTrailingReference(statusWidth: TaskRowLayout.statusWidth)
        }.padding(.vertical, 6).frame(minHeight: 48).contentShape(Rectangle())
    }
}

// Existing category surfaces and density, with Result-only shared columns.
struct RestoreFinalDomain: View {
    let domain: TaskDomainPresentation
    var expansion: Binding<Bool>? = nil
    var treeExpansion: Binding<Set<String>>? = nil
    var depth = 0
    var childrenByID: [String: [TaskDomainPresentation]] = [:]
    var itemExplanations: [String: String] = [:]
    var hierarchyStep: CGFloat = 36 + 16
    // Capture Result also uses this view and retains its accepted presentation.
    var rebuildResult = false
    @RestoreViewState private var expanded = false
    static let outcomes = ["Success", "Needs Attention", "Skipped"]
    // One requirement, one badge group. Operation and Verification evidence stay independent.
    static func group(_ item: TaskItemPresentation) -> String? {
        RestoreResultDetails.group(item)
    }

    static func counts(_ domain: TaskDomainPresentation) -> [(String, Int)] {
        guard domain.resultTitle != "Not Run" else { return [] }
        var requirements: [String: String] = [:]
        let priority = ["Skipped": 0, "Success": 1, "Needs Attention": 2]
        for item in domain.items {
            guard let group = group(item) else { continue }
            let key = (item.sourceDomain ?? domain.id) + ":" + (item.sourceItemID ?? item.id)
            if priority[group, default: 0] >= priority[requirements[key] ?? "", default: -1] { requirements[key] = group }
        }
        return outcomes.compactMap { label in
            let count = requirements.values.filter { $0 == label }.count
            return count > 0 ? (label, count) : nil
        }
    }
    static func visibleLabels(_ item: TaskItemPresentation, notRun: Bool = false) -> [String] {
        RestoreResultDetails.labels(item, notRun: notRun)
    }
    static func showsItemDetails(_ item: TaskItemPresentation) -> Bool {
        RestoreResultDetails.explanation(item) != nil
    }
    static func finalStatus(_ domain: TaskDomainPresentation) -> TaskRowState {
        switch RestoreResultDetails.title(domain) {
        case "Needs Attention": .attention
        case "Complete": .completed
        case "Already Matches": .matching
        case "Failed": .failed
        case "Skipped": .skipped
        case "Not Run": .notRun
        default: .unverified
        }
    }
    static func tone(_ label: String) -> Color {
        switch label {
        case "Success", "Applied", "Already Matches", "Verified": RestoreStatusTone.success.color
        case "Needs Attention", "Failed", "Mismatch", "Unverified", "Unsupported", "Unresolved": .orange
        default: .secondary
        }
    }
    var categoryExplanation: String? {
        guard domain.resultCategoryIssue else { return nil }
        let message = domain.resultCategoryExplanation
        guard rebuildResult, message == "Some selected requirements in this category could not be resolved." else { return message }
        let explainedScopes = Set(domain.resultVisibleItems.filter {
            $0.sourceItemID == "scope" && RestoreResultDetails.needsAttention($0)
        }.compactMap(\.sourceDomain))
        let problemScopes = domain.resultProblemDomains.isEmpty ? [domain.id] : domain.resultProblemDomains
        if problemScopes.isSubset(of: explainedScopes) { return nil }
        return "Some requirements remain unresolved. See View Log."
    }
    var body: some View {
        let sharedIDs = domain.sharedObservationItemIDs
        let children = childrenByID[domain.id] ?? (rebuildResult ? domain.rebuildResultChildren : domain.resultChildren)
        let shellResult = rebuildResult && DeveloperSelectionGroup.categoryGroup(for: domain.id) == .shell
        let shellRoot = shellResult && domain.id == "shell-zsh" ? DeveloperSelectionGroup.shell : nil
        let groupedIDs = Set(children.flatMap(\.items).map(\.id))
        let directItems = children.isEmpty ? domain.resultVisibleItems : (shellResult ? domain.resultVisibleItems.filter { !groupedIDs.contains($0.id) } : [])
        let isExpanded = expansion?.wrappedValue ?? expanded
        let childScopes = Set(children.map(\.id)).union(children.flatMap(\.resultProblemDomains))
        let independentIssue = domain.resultCategoryIssue && (domain.resultProblemDomains.isEmpty
            || !domain.resultProblemDomains.isSubset(of: childScopes))
        let statusInChildren = isExpanded && !children.isEmpty && (rebuildResult
            ? !independentIssue && directItems.isEmpty : RestoreResultDetails.title(domain) == "Needs Attention" && !domain.resultCategoryIssue)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if let expansion { expansion.wrappedValue.toggle() } else { expanded.toggle() }
            } label: {
                RestoreResultCategoryHeader(id: shellRoot?.id ?? domain.id, title: shellRoot?.title ?? domain.title, symbol: shellRoot?.symbol ?? domain.symbol,
                    state: Self.finalStatus(domain), status: RestoreResultDetails.title(domain),
                    counts: rebuildResult && !shellResult && depth >= 2 ? [] : Self.counts(domain), depth: depth,
                    expanded: isExpanded, showsStatus: !statusInChildren, hierarchyStep: hierarchyStep)
            }.buttonStyle(.plain).accessibilityValue((expansion?.wrappedValue ?? expanded) ? "Expanded" : "Collapsed")
            if expansion?.wrappedValue ?? expanded {
                VStack(alignment: .leading, spacing: 0) {
                    if !children.isEmpty {
                        ForEach(children) { child in
                            RestoreFinalDomain(domain: child,
                                expansion: treeExpansion.map { WorkflowExpansion.binding(child.id, in: $0) },
                                treeExpansion: treeExpansion, depth: depth + 1,
                                childrenByID: childrenByID, itemExplanations: itemExplanations, hierarchyStep: hierarchyStep,
                                rebuildResult: rebuildResult)
                        }
                    }
                    if children.isEmpty || !directItems.isEmpty {
                        ForEach(directItems) { item in
                            RestoreResultItemRow(item: item, notRun: domain.executionStatus == .notRun, depth: depth,
                                suppressExplanation: itemExplanations[item.id] == nil && sharedIDs.contains(item.id),
                                explanation: itemExplanations[item.id], hierarchyStep: hierarchyStep, conciseDiagnostics: rebuildResult)
                        }
                        if itemExplanations.isEmpty, let message = domain.sharedObservationMessage {
                            Text(message).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
                        }
                    }
                    if let categoryExplanation {
                        Text(categoryExplanation)
                            .font(.caption).foregroundStyle(.orange).padding(.vertical, 4)
                    }
                }.padding(.vertical, 4)
            }
        }.padding(.horizontal, depth == 0 ? 16 : 0)
    }
}

struct RestoreResultItemRow: View {
    let item: TaskItemPresentation
    let notRun: Bool
    let depth: Int
    var suppressExplanation = false
    var explanation: String? = nil
    var hierarchyStep: CGFloat = 36 + 16
    var conciseDiagnostics = false
    var detail: String? {
        let original = RestoreResultDetails.explanation(item)
        guard conciseDiagnostics, original == "A prerequisite or selected requirement needs attention." else { return original }
        if item.sourceDomain == "shell-zsh", (item.previewProblem ?? item.item.reason) == "partial_source_coverage" {
            return ShellCommandPresentation.coverageSummary
        }
        return "This requirement needs review. See View Log."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RestoreResultColumns {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.item.title).distinctHelp(item.item.pathHelp, label: item.item.title)
                    if explanation == nil, !suppressExplanation, RestoreFinalDomain.showsItemDetails(item), let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                    if let url = item.assistedAppStore?.productURL { AppStoreProductButton(url: url) }
                }.padding(.leading, RestoreResultColumns.titleInset(depth: depth, item: true, step: hierarchyStep))
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                RestoreTrailingControls(status: VStack(alignment: .leading, spacing: 4) {
                    ForEach(RestoreFinalDomain.visibleLabels(item, notRun: notRun), id: \.self) { label in
                        let iconOnlyAttention = label == "Needs Attention" && !suppressExplanation
                            && (explanation != nil || RestoreResultDetails.explanation(item) != nil)
                        HStack(spacing: 7) {
                            Image(systemName: label == "Needs Attention" ? TaskRowState.attention.symbol : label == "Verified" ? "checkmark.shield" : label == "Failed" || label == "Mismatch" ? "xmark.circle" : ["Unverified", "Outcome Unknown"].contains(label) ? "questionmark.circle" : "circle.fill")
                                .frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true)
                            if !iconOnlyAttention { Text(label) }
                        }.font(.callout).foregroundStyle(label == "Verified"
                            ? RestoreStatusTone.success.color : RestoreResultDetails.group(item) == "Needs Attention" ? .orange : .secondary)
                            .accessibilityElement(children: .ignore).accessibilityLabel(label)
                    }
                }, counts: [], statusWidth: TaskRowLayout.statusWidth)
                RestoreTrailingReference(statusWidth: TaskRowLayout.statusWidth)
            }
            if let explanation, !suppressExplanation {
                Text(explanation).font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, RestoreResultColumns.titleInset(depth: depth, item: true, step: hierarchyStep))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 7).frame(minHeight: 28)
    }
}

// Result-only styling: absence of Verification remains distinct from an observed problem.
struct RestoreResultStatusLabel: View {
    let state: TaskRowState
    var title: String? = nil
    var symbol: String { title == "Partial" ? "circle.lefthalf.filled" : state == .unverified ? "questionmark.circle" : state.symbol }
    var tone: RestoreStatusTone { state == .unverified ? .neutral : state.tone }
    var body: some View {
        if state == .unverified {
            HStack(spacing: 7) {
                Image(systemName: symbol).frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true)
                Text(title ?? state.rawValue)
            }.font(.callout).foregroundStyle(tone.color)
                .accessibilityElement(children: .ignore).accessibilityLabel(title ?? state.rawValue)
        } else { TaskStatusLabel(state: state, title: title) }
    }
}

struct RestoreResultSummaryView: View {
    let summary: RestoreResultSummary
    let outcome: RestoreExecutionPresentation.Outcome
    var verificationNotRun = false
    var verification: RestoreVerificationSummary? = nil
    var unconfirmed: Bool {
        guard let verification else { return false }
        return !verification.complete || !verification.evidenceComplete
    }
    static func completionTitle(_ outcome: RestoreExecutionPresentation.Outcome) -> String {
        [.clean, .attention].contains(outcome) ? "Complete" : "Verification"
    }
    var attentionExplanation: String? {
        if !verificationNotRun, let verification, verification.complete {
            let counts = [(verification.mismatch, "Mismatch"), (verification.unverified, "Unverified"),
                          (verification.unresolved, "Unresolved")]
            // Verification and coverage describe different sets. Keep the two
            // counts labelled and never sum them with a failed module or plan row.
            if (verification.mismatch ?? 0) > 0 || (verification.unverified ?? 0) > 0 ||
                (summary.automaticAttentionCount == nil && summary.manualAttentionCount == 0 && (verification.unresolved ?? 0) > 0) {
                var parts = counts.compactMap { count, title in count.flatMap { $0 > 0 ? "\($0) \(title)" : nil } }
                if summary.manualMissingCount > 0 { parts.append("\(summary.manualMissingCount) to install") }
                if summary.manualUnverifiedCount > 0 { parts.append("\(summary.manualUnverifiedCount) to check") }
                return parts.joined(separator: " · ")
            }
        }
        guard summary.attentionCount != 0 || !summary.issues.isEmpty else { return nil }
        return summary.attentionCaption.isEmpty ? "Rebuild work needs review" : summary.attentionCaption
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rebuild Summary").font(.headline).accessibilityAddTraits(.isHeader)
            WorkspaceThreeMetrics {
                WorkspaceMetricCard(title: unconfirmed ? "Verification" : Self.completionTitle(outcome), value: nil,
                    symbol: verificationNotRun ? "minus.circle" : unconfirmed ? "questionmark.circle" : "checkmark.circle",
                    tint: verificationNotRun || unconfirmed ? RestoreStatusTone.neutral.color : RestoreStatusTone.success.color,
                    explanation: verificationNotRun ? "Not Run" : unconfirmed && summary.verifiedRestorationCount == 0
                        ? "Not confirmed" : "\(summary.verifiedRestorationCount) Verified")
                if let attentionExplanation {
                    WorkspaceMetricCard(title: "Needs Attention", value: nil,
                        symbol: "exclamationmark.triangle", tint: .orange,
                        explanation: attentionExplanation)
                }
            }
        }
    }
}

struct AppStoreRestoreResultRow: View {
    let summary: AppStoreRestorePresentation
    var review: (() -> Void)? = nil
    @Binding var expansion: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { expansion.toggle() } label: {
                RestoreResultCategoryHeader(id: "app-store", title: "App Store Applications", symbol: "app",
                    state: .attention, status: "Needs Attention", counts: [("Needs Attention", summary.attentionCount)], expanded: expansion)
            }.buttonStyle(.plain).accessibilityValue(expansion ? "Expanded" : "Collapsed")
            if expansion {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Review App Store Apps") { review?() }.disabled(review == nil)
                }.padding(.bottom, 12)
            }
        }.padding(.horizontal, 16)
    }
}

struct RestoreVerificationResult: View {
    let outcome: RestoreExecutionPresentation.Outcome
    let payload: [String: CoreJSON]?
    static func resultTone(_ result: String) -> RestoreStatusTone {
        switch result {
        case "OK": .success
        case "Failed": .error
        case "Stopped": .neutral
        default: .warning
        }
    }
    static func countTone(_ count: Int?, problem: RestoreStatusTone) -> RestoreStatusTone {
        (count ?? 0) > 0 ? problem : .neutral
    }

    static func showsCount(_ count: Int?) -> Bool { count.map { $0 > 0 } ?? false }

    var body: some View {
        let summary = RestoreVerificationSummary(payload: payload)
        VStack(alignment: .leading, spacing: 8) {
            Label(summary.title, systemImage: summary.complete ? "checkmark.shield" : "questionmark.shield").font(.callout)
            Text("Requirements: " + summary.requirementsTitle).font(.callout).foregroundStyle(.secondary)
            if !summary.countsDescription.isEmpty {
                Text(summary.countsDescription).font(.callout).foregroundStyle(.secondary)
            }
            if let count = summary.unresolved, count > 0 {
                Text("Some selected scope remains unresolved. Review the category details or View Log.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct RestoreResultContent: View {
    let result: RestoreExecutionPresentation
    var showsActions = true
    var tasks: RestoreTaskPresentation? = nil
    var reviewAppStore: (() -> Void)? = nil
    let refresh: () -> Void
    let done: () -> Void
    var logRuntime: CoreRuntime? = nil
    static func heading(outcome: RestoreExecutionPresentation.Outcome, original: String, pendingManualWork: Bool, automaticProblems: Bool = true) -> String {
        outcome == .attention && pendingManualWork && !automaticProblems ? "Rebuild Completed" : original
    }
    static func message(result: RestoreExecutionPresentation, summary: RestoreResultSummary) -> String {
        if result.failedBeforeLaunch { return result.message }
        if result.structuredEvidence?["unknown_consequences"]?.boolean == true
            || result.structuredEvidence?["code"]?.string == "privileged_lifecycle_unknown" {
            return "Changes may remain and external work may still be running. Rebuild is blocked until that work can be safely checked."
        }
        var explanations: [String] = []
        if summary.issues.contains(where: { $0.id == "launcher:scope" }) {
            explanations.append("Macseed Launcher could not be configured")
        }
        explanations += summary.independentIssueTitles.map { $0 + " needs review" }
        if !explanations.isEmpty { return explanations.joined(separator: "; ") + "." }
        if result.outcome == .attention && summary.manualAttentionCount > 0 && summary.automaticAttentionCount == 0 {
            return "Review the remaining App Store apps."
        }
        if summary.noChangesRequired { return "No changes were needed. The selected requirements already match this Mac." }
        switch result.outcome {
        case .clean: return "The selected work has finished."
        case .partial: return "Some changes completed. Review the remaining work below."
        case .attention: return "Review the remaining work below."
        case .failedBeforeMutation: return "Refresh Preview to check what is needed before rebuilding."
        case .failedAfterMutation: return "Some changes could not be completed. Changes may remain."
        case .interrupted: return "Final results could not be confirmed. Changes may remain."
        case .stoppedBeforeMutation: return "No target changes began. Refresh Preview before rebuilding again."
        case .stoppedAfterMutation: return "Completed changes remain. Refresh Preview before rebuilding again."
        }
    }
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        let summary = RestoreResultSummary(domains: tasks?.automaticDomains ?? [], result: result, appStore: tasks?.appStore)
        let domains = RestoreResultDetails.domains(tasks?.automaticDomains ?? [], result: result)
        let manual = tasks.map { RestoreResultDetails.manual($0.appStore, result: result) }
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            HStack(spacing: 10) {
                Image(systemName: result.outcome == .clean ? "checkmark.circle" : [.stoppedBeforeMutation, .stoppedAfterMutation].contains(result.outcome) ? "stop.circle" : "exclamationmark.triangle")
                    .foregroundStyle(result.outcome == .clean ? RestoreStatusTone.success.color : .orange).accessibilityHidden(true)
                Text(Self.heading(outcome: result.outcome, original: result.title,
                    pendingManualWork: summary.manualAttentionCount > 0, automaticProblems: summary.automaticAttentionCount != 0))
            }.font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(Self.message(result: result, summary: summary)).font(.callout).foregroundStyle(.secondary)
            if let notice = result.stopNotice {
                Label(notice, systemImage: "stop.circle").font(.callout.weight(.semibold))
                if let explanation = result.stopRequestExplanation {
                    Text(explanation).font(.callout).foregroundStyle(.secondary)
                }
            }
            RestoreResultSummaryView(summary: summary, outcome: result.outcome,
                verificationNotRun: result.failedBeforeLaunch || RestoreResultDetails.stoppedWithoutVerification(result),
                verification: RestoreVerificationSummary(payload: result.structuredEvidence))
            if !domains.isEmpty || manual?.items.isEmpty == false {
                RestoreExecutionCategories(domains: domains, showsWarnings: false, resultStatuses: true,
                    appStore: manual, reviewAppStore: reviewAppStore,
                    resultTrailingSamples: RestoreTrailingSample.result(tasks?.automaticDomains ?? [], appStore: tasks?.appStore, rebuildResult: true))
            }
            if showsActions { RestoreResultActions(result: result, refresh: refresh, done: done, logRuntime: logRuntime) }
        }
    }
}


struct RestorePreviewMetrics: View {
    let domains: [TaskDomainPresentation]
    static func counts(_ domains: [TaskDomainPresentation]) -> (changes: Int, attention: Int, matching: Int) {
        let items = domains.flatMap(\.previewItems)
        return (items.filter { $0.state == .planned }.count,
                items.filter { [.attention, .unverified].contains($0.state) }.count,
                items.filter { $0.state == .matching }.count)
    }
    static func badges(_ domain: TaskDomainPresentation) -> [(String, Int)] {
        let counts = Self.counts([domain])
        return [("Planned", counts.changes), ("Attention", counts.attention)]
            .filter { $0.1 > 0 }
    }
    var body: some View {
        let counts = Self.counts(domains)
        if domains.isEmpty {
            Text("No automatic requirements selected.").foregroundStyle(.secondary)
        } else if counts.matching > 0 || counts.changes > 0 || counts.attention > 0 {
            WorkspaceThreeMetrics { cards(counts) }
        }
    }
    @ViewBuilder private func cards(_ counts: (changes: Int, attention: Int, matching: Int)) -> some View {
        if counts.matching > 0 { Self.metric("Already Match", count: counts.matching, symbol: "checkmark.circle", color: RestoreStatusTone.success.color) }
        if counts.changes > 0 { Self.metric("Changes Planned", count: counts.changes, symbol: "arrow.down.circle", color: .blue) }
        if counts.attention > 0 { Self.metric("Need Attention", count: counts.attention, symbol: "exclamationmark.triangle", color: RestoreStatusTone.warning.color) }
    }
    static func metric(_ title: String, count: Int?, symbol: String, color: Color, value: String? = nil) -> some View {
        WorkspaceMetricCard(title: title, value: value ?? count.map(String.init) ?? "—", symbol: symbol, tint: color)
            .accessibilityValue(value ?? count.map(String.init) ?? "Not reported")
    }
}

// Called only from the user's prerequisite retry, never from Prepare.
enum RestoreAutomationPermission {
    enum Outcome: Equatable {
        case available, denied, unavailable
        var message: String? {
            switch self {
            case .available: nil
            case .denied: "Allow Macseed → System Events in System Settings → Privacy & Security → Automation, then Refresh Preview. Access may be restricted by your administrator."
            case .unavailable: "System Events access is unavailable. Resolve the system restriction, then Refresh Preview."
            }
        }
    }
    static func resolve(check: () async -> OSStatus, prompt: () async -> OSStatus,
                        start: () async throws -> Void) async -> Outcome {
        var status = await check()
        if status == OSStatus(procNotFound) {
            do { try await start(); status = await check() }
            catch { return .unavailable }
        }
        // errAEEventWouldRequireUserConsent is returned by the nonprompting check.
        if status == OSStatus(-1744) { status = await prompt() }
        if status == noErr { return .available }
        if status == OSStatus(errAEEventNotPermitted) { return .denied }
        return .unavailable
    }
    @MainActor static func requestAccess() async -> Outcome {
        await resolve(check: { await permission(ask: false) }, prompt: { await permission(ask: true) }, start: {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try await NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: "/System/Library/CoreServices/System Events.app"), configuration: configuration)
        })
    }
    private static func permission(ask: Bool) async -> OSStatus {
        await Task.detached {
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(kCoreEventClass), AEEventID(kAEGetData), ask)
        }.value
    }
}

struct RestoreResultActions: View {
    let result: RestoreExecutionPresentation
    let refresh: () -> Void
    let done: () -> Void
    var logRuntime: CoreRuntime? = nil
    var body: some View {
        HStack {
            Button("Done", action: done).buttonStyle(.borderedProminent)
            if result.outcome != .clean { Button("Refresh Preview", action: refresh) }
            if let logRuntime,
               let reference = logRuntime.operationLogReference(matching: result.operationID),
               OperationLogVisibility.restore(.result, active: logRuntime.isActive, reference: reference, terminal: !logRuntime.isActive) {
                OperationLogButton(runtime: logRuntime, reference: reference)
            } else {
                Text("Log unavailable").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// Only names and nesting are projected here. Plan rows, predicates and task states are unchanged.
enum RestoreSettingsPresentation {
    static func children(_ domains: [TaskDomainPresentation], categories: [DisplayCategory]) -> [TaskDomainPresentation] {
        let items = domains.first { $0.id == "macOS Settings" || $0.id == "macos-settings" }?.items ?? []
        return CaptureMacOSSettingsGroup.domainIDs.compactMap { id in
            guard let category = categories.first(where: { $0.id == id }) else { return nil }
            let ids = Set(category.items.map(\.id))
            let members = items.filter { ids.contains($0.id) }
            return members.isEmpty ? nil : TaskDomainPresentation(id: id, title: category.title,
                symbol: WorkspaceCategoryStyle.symbol(id), items: members, previewOnly: true)
        }
    }
    static func titles(_ plan: [CoreRestorePreparation.Row]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: plan.enumerated().compactMap { index, row in
            guard row.action != "restart_process", let title = WorkspaceSettingLabels.title(domain: row.domain, identity: row.itemID) else { return nil }
            return ("restore-\(index)", title)
        })
    }
}

struct AppStoreRestoreCard: View {
    let summary: AppStoreRestorePresentation
    var review: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RestoreResultColumns {
                WorkspaceCategoryTitle(id: "app-store", title: "App Store Applications", fallbackSymbol: "app.badge")
                TaskStatusLabel(state: summary.categoryState, title: summary.categoryStatus)
                RestoreTrailingReference(statusWidth: TaskRowLayout.statusWidth)
            }
            Text(summary.allInstalled ? summary.resultSummary : "\(summary.installed.count) installed · " + summary.attentionBreakdown)
                .font(.callout).foregroundStyle(.secondary)
            Button("Review App Store Apps") { review?() }.disabled(review == nil)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(WorkspaceCardSurface())
    }
}

struct AppStoreRestoreMetrics: View {
    let summary: AppStoreRestorePresentation
    var body: some View {
        WorkspaceThreeMetrics {
            if !summary.installed.isEmpty {
                WorkspaceMetricCard(title: summary.allInstalled ? "All Installed" : "Installed", value: String(summary.installed.count),
                    symbol: "checkmark.circle", tint: RestoreStatusTone.success.color, explanation: "of \(summary.items.count) selected")
                    .accessibilityValue("\(summary.installed.count) of \(summary.items.count) selected")
            }
            if summary.attentionCount > 0 {
                WorkspaceMetricCard(title: "Needs Attention", value: nil, symbol: "exclamationmark.triangle",
                    tint: .orange, explanation: summary.attentionBreakdown)
            }
        }
    }
}

struct AppStoreRestoreList: View {
    let summary: AppStoreRestorePresentation
    static func statusSamples(_ rows: [TaskItemPresentation]) -> [RestoreTrailingSample] {
        var seen = Set<String>()
        return rows.compactMap {
            let title = $0.assistedAppStore?.statusTitle ?? AppStoreRestorePresentation.status($0).rawValue
            return seen.insert(title).inserted ? RestoreTrailingSample(title: title, disclosure: false) : nil
        }
    }
    var body: some View {
        let rows = summary.pending + summary.installed
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { item in
                appRow(item)
                if item.id != rows.last?.id { Divider() }
            }
        }.padding(.horizontal, 16).modifier(WorkspaceCardSurface())
            .environment(\.restoreTrailingSamples, Self.statusSamples(rows))
    }
    private func appRow(_ item: TaskItemPresentation) -> some View {
        let status = AppStoreRestorePresentation.status(item)
        return VStack(alignment: .leading, spacing: 5) {
            RestoreResultColumns {
                Text(item.item.title)
                    .padding(.leading, RestoreResultColumns.titleInset(depth: 0, item: true))
                    .fixedSize(horizontal: false, vertical: true)
                RestoreResultStatusLabel(state: status == .installed ? .matching : status == .missing ? .attention : .unverified,
                    title: item.assistedAppStore?.statusTitle ?? status.rawValue)
                RestoreTrailingReference()
            }
            VStack(alignment: .leading, spacing: 5) {
                if status != .installed, let app = item.assistedAppStore {
                    Text(app.message).font(.caption).foregroundStyle(.secondary)
                }
                if let url = item.assistedAppStore?.productURL { AppStoreProductButton(url: url) }
            }.padding(.leading, RestoreResultColumns.titleInset(depth: 0, item: true))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 10)
    }
}

struct AppStoreRestoreScreen: View {
    @ObservedObject var model: RestoreModel
    var body: some View {
        let summary = model.appStorePresentation
        VStack(alignment: .leading, spacing: 20) {
            Text("App Store Applications").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text("Install the remaining apps, then Refresh Status.").foregroundStyle(.secondary)
            if let source = model.source { Label(source.lastPathComponent, systemImage: "shippingbox").font(.callout) }
            if model.state == .preparing {
                ProgressView(model.appStoreRefreshState == .cancelling ? "Cancelling refresh…" : "Refreshing status…")
                if model.isRefreshingAppStore {
                    Button("Cancel Refresh") { model.cancelAppStoreRefresh() }
                        .disabled(!model.canCancelAppStoreRefresh)
                }
            } else if model.appStoreRefreshState == .cancelled {
                Text("Refresh cancelled").font(.callout).foregroundStyle(.secondary)
            } else if let failure = model.failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if summary.items.isEmpty {
                Text("No App Store applications selected").foregroundStyle(.secondary)
            } else {
                AppStoreRestoreMetrics(summary: summary)
                AppStoreRestoreList(summary: summary)
                if model.state == .result {
                    Text("Refresh Status checks current state in a new Rebuild Preview. The completed execution is not rerun.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AppStoreRestoreActions: View {
    @ObservedObject var model: RestoreModel
    var body: some View {
        HStack {
            Button("Back to Rebuild") { model.closeAppStore() }.disabled(model.busy || model.runtime.isActive)
            Spacer()
            Button(model.state == .preparing ? "Refreshing…" : "Refresh Status") { model.refreshAppStore() }
                .disabled(!model.canPreview)
        }
    }
}

// Only this explicit private sheet displays authenticated names and destinations.
struct RestoreDestinationsView: View {
    @ObservedObject var model: RestoreModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("SSH Keys").font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text(model.secureIdentitySelectionSupported ? "Choose keys and restore locations." : "Choose where to restore each SSH key.")
                    .font(.callout).foregroundStyle(.secondary)
                if let summary = model.identitySelectionSummary {
                    HStack(spacing: 8) {
                        if model.secureIdentitySelectionSupported {
                            Button(model.allIdentitiesSelected ? "Deselect All" : "Select All") {
                                model.selectAllIdentities(!model.allIdentitiesSelected)
                            }.buttonStyle(.bordered).controlSize(.regular).fontWeight(.medium).fixedSize()
                        }
                        Text(summary).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(model.destinationInventory?.items ?? []) { identity in
                        HStack(spacing: 8) {
                            if model.secureIdentitySelectionSupported {
                                NativeSelectionCheckbox("", isOn: Binding(get: { model.selectedIdentityIDs.contains(identity.id) },
                                    set: { model.selectIdentity(identity.id, included: $0) }), accessibilityTitle: "Select " + identity.name)
                                    .frame(width: 20, height: 20)
                            }
                            Text(identity.name).font(.headline).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                .accessibilityValue(identity.name).frame(maxWidth: .infinity, alignment: .leading)
                        }.gridCellColumns(3)
                        Text(identity.keyType + " · " + identity.fingerprint).font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled).gridCellColumns(3)
                        GridRow(alignment: .top) {
                            Text(model.destinationDirectories[identity.id] ?? "~/.ssh")
                                .font(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                                .accessibilityLabel("Restore location")
                                .accessibilityValue(model.destinationDirectories[identity.id] ?? "~/.ssh")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Choose Folder…") { choose(identity.id) }.fixedSize()
                            Button("Use Default") { model.setDestination(nil, for: identity.id) }.fixedSize()
                                .disabled(model.destinationDirectories[identity.id] == nil)
                                .opacity(model.destinationDirectories[identity.id] == nil ? 0 : 1)
                                .accessibilityHidden(model.destinationDirectories[identity.id] == nil)
                        }.disabled(!model.selectedIdentityIDs.contains(identity.id))
                            .foregroundStyle(model.selectedIdentityIDs.contains(identity.id) ? .primary : .secondary)
                            .padding(.bottom, 14)
                    }
                }.padding(.vertical, 4)
            }.frame(height: min(280, CGFloat(model.destinationInventory?.items.count ?? 0) * 104))
            Text("Existing folders only. SSH settings aren't changed.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Done") { model.dismissDestinations() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 620)
    }
    private func choose(_ identityID: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = false; panel.resolvesAliases = false
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url, url.isFileURL else { return }
        model.setDestination(url.path, for: identityID)
    }
}
