import SwiftUI

private typealias CapturePresentationState<Value> = SwiftUI.State<Value>

enum CaptureItemRole { case wholeCategory, categoryWarning, selectedSubdomain, configuration }

enum ShellCommandPresentation {
    static let commandsID = "presentation.shell.commands"
    static let aliasesID = "presentation.shell.aliases"
    static let scriptsID = "presentation.shell.scripts"
    static let starshipCaptureInfo = "Selected Starship requirements are saved as plaintext in the Bundle."
    static let captureConsent = "Script files are saved unencrypted."
    static let restoreConsent = "Restore trusted scripts only. They may run later."
    static let captureHelp = "Selecting a script authorizes inspection and unencrypted saving. Secret checks are not exhaustive. Scripts are copied without execution; dependencies may be unknown, and restored code may run later. Restore requires separate consent."
    static let restoreHelp = "Restoring executable code requires explicit authorization for each file. Capture consent does not grant Restore consent. File conformity does not prove safe or successful execution; script dependencies may remain unknown. Existing files are protected against unsafe replacement. Macseed does not execute scripts during Restore or Verification. Restored Shell configuration may execute them in a later interactive session."
    static let coverageTitle = "Shell coverage"
    static let coverageSummary = "Some Shell settings or dependencies are outside the saved scope."
    static let activationScope = "Runtime activation and dynamic Shell startup were not verified."
    static let activationSummary = "Selected Shell definitions and files match. " + activationScope
    static let definitionRestoreNotice = "Selected Shell definitions will be added to qualified source files. Where needed, Macseed will create its own definitions file and connect it to Zsh startup. Conflicting definitions are preserved. This does not verify tools, environment or runtime behavior."
    static func dependencyExplanation(_ reason: String?, predicate: String? = nil) -> String? {
        switch reason {
        case "shell_publication_uncertain": "Shell recovery evidence needs review before retrying. See View Log."
        case "shell_tool_missing_prerequisite": "Required command not found. Make it available, then refresh."
        case "shell_tool_observation_prerequisite" where predicate == "initializer_declaration": "Macseed could not verify the provider installation."
        case "shell_tool_prerequisite", "shell_tool_observation_prerequisite": "Command path safety is unverified. Check ownership and parent-directory permissions, then refresh."
        case "shell_directory_missing_prerequisite": "Required folder is missing. Restore its folder or repository, then refresh."
        case "shell_directory_observation_prerequisite": "Couldn’t inspect the required folder safely. Check access and ownership, then refresh."
        case "shell_dependency_missing_prerequisite": "Required file is missing. Review Scripts or recover it separately, then refresh."
        case "shell_dependency_observation_prerequisite": "Couldn’t inspect the required file safely. Check access and ownership, then refresh."
        case "shell_operand_unsupported_prerequisite", "shell_operand_prerequisite": "Path dependency is not qualified. Review it separately, then refresh."
        case "shell_selection_prerequisite": "Selected Shell recovery has unresolved prerequisites. Review the other blockers, then refresh."
        case "shell_function_functions_unavailable": "Functions observation is unavailable. A trusted parser with enforced launch protection is required."
        case "shell_function_source_prerequisite", "shell_function_managed_source_prerequisite": "The saved source relationship cannot be safely reconstructed here. Review the existing Shell configuration."
        case "shell_function_dependency_prerequisite": "A selected Shell item has an unresolved prerequisite. Review its dependencies, then refresh."
        case "shell_function_unsafe_destination", "shell_function_definition_invalid", "shell_function_observation_failed": "Macseed could not qualify the Shell item or its destination. Existing configuration is preserved."
        default: nil
        }
    }
}

// One reviewed parent-checkbox action. This is an immutable consent snapshot,
// not a new selection engine; the workflow models still select exact Core IDs.
struct ShellParentConsent: Identifiable {
    enum Choice { case aliasesOnly, includeScripts, cancel }
    let id = UUID()
    let aliases: Set<String>
    let candidates: [CoreShellScript]
    let newScripts: [CoreShellScript]
    var environmentIDs: Set<String>? = nil
    var selectAliases = true
    var keepSelectionTitle: String { selectAliases ? "Aliases & Functions only" : "Keep current selection" }
    var keepSelectionExplanation: String {
        selectAliases ? "Aliases & Functions only keeps your existing script choices." : "Keep current selection leaves all choices unchanged."
    }
    var fileSummary: String {
        newScripts.map { ShellScriptPresentation.title($0.path, paths: newScripts.map(\.path)) }.joined(separator: "\n")
    }
    func matches(aliases: Set<String>, candidates: [CoreShellScript]) -> Bool {
        self.aliases == aliases && self.candidates == candidates
    }
}

struct ShellParentConsentAlert: ViewModifier {
    let request: ShellParentConsent?
    let flow: SelectionHelpFlow
    let resolve: (ShellParentConsent, ShellParentConsent.Choice) -> Void
    func body(content: Content) -> some View {
        content.alert("Include executable scripts?", isPresented: Binding(get: { request != nil }, set: { _ in }), presenting: request) { pending in
            Button(flow == .capture ? "Continue Without Scripts" : pending.keepSelectionTitle) { resolve(pending, .aliasesOnly) }
            Button(flow == .capture ? "Include Scripts" : "Include \(pending.newScripts.count) \(pending.newScripts.count == 1 ? "script" : "scripts")") { resolve(pending, .includeScripts) }
            Button("Cancel", role: .cancel) { resolve(pending, .cancel) }
        } message: { pending in
            Text((flow == .capture ? "These files contain executable code and are saved unencrypted."
                : ShellCommandPresentation.restoreConsent + " " + pending.keepSelectionExplanation) + "\n\n" + pending.fileSummary)
        }
    }
}

// Display names and developer groups only. Workflow owners retain selection,
// execution order and read-only comparison layout.
enum DeveloperSelectionGroup: String, CaseIterable, Identifiable {
    case git, ssh, workspace, shell
    var id: String { self == .ssh ? CaptureHierarchy.sshID : "presentation.selection." + rawValue }
    var title: String { switch self { case .git: "Git"; case .ssh: "SSH"; case .workspace: "Workspace"; case .shell: "Shell" } }
    var symbol: String { switch self { case .git: "arrow.triangle.branch"; case .ssh: "key"; case .workspace: "folder"; case .shell: "terminal" } }
    var domains: [String] {
        switch self {
        case .git: ["git-configuration", "git-repositories"]
        case .ssh: ["ssh-configuration", CaptureHierarchy.secureTransferID]
        case .workspace: ["workspace-folders", "vscode-workspaces"]
        case .shell: ["shell-zsh"]
        }
    }
    static func group(for id: String) -> Self? {
        let id = id == CoreRestorePreparation.secureDomain ? CaptureHierarchy.secureTransferID : id
        return allCases.first { $0.domains.contains(id) }
    }
    // Styling includes synthetic group headers without changing domain selection.
    static let integrationsTitle = "Shell Integrations"
    static let integrationsID = "shell-integrations"
    static let starshipID = "shell-starship"
    static let settingsTitle = "Shell Settings"
    static let settingsID = "shell-settings"
    static let environmentID = "shell-environment"
    static func categoryGroup(for id: String) -> Self? {
        if [ShellCommandPresentation.commandsID, ShellCommandPresentation.aliasesID, ShellCommandPresentation.scriptsID, environmentID, settingsID, integrationsID].contains(id) || ShellIntegration.allCases.contains(where: { $0.id == id })
            || ShellSettingGroup.allCases.contains(where: { $0.disclosureID == id }) { return .shell }
        return allCases.first { $0.id == id } ?? group(for: id)
    }
    static func label(_ id: String, fallback: String, parent: Self? = nil) -> String {
        if id == settingsID || (id == "shell-zsh" && ["Settings", settingsTitle].contains(fallback)) { return settingsTitle }
        if id == "shell-zsh", fallback == "Custom Commands" { return fallback }
        let qualified = ["git-configuration": "Git Configuration", "git-repositories": "Git Repositories / Worktrees",
            "ssh-configuration": "SSH Configuration", "workspace-folders": "Workspace Folders",
            "shell-zsh": "Aliases & Functions", "vscode-workspaces": "VS Code Workspace",
            CaptureHierarchy.secureTransferID: "SSH Keys", CoreRestorePreparation.secureDomain: "SSH Keys"]
        if let parent, group(for: id) == parent {
            return ["git-configuration": "Configuration", "git-repositories": "Repositories / Worktrees",
                "ssh-configuration": "Configuration", "workspace-folders": "Folders"][id] ?? qualified[id] ?? fallback
        }
        return qualified[id] ?? fallback
    }
    // Selection rows are rendered beneath their corresponding technology group.
    static func title(_ id: String, fallback: String) -> String {
        label(id, fallback: CaptureHierarchy.title(id, fallback: fallback), parent: group(for: id))
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.95, green: 0.52, blue: 0.34) : Color(red: 0.72, green: 0.26, blue: 0.13)
    }
    static func disclosureIDs(_ ids: [String]) -> Set<String> {
        var result = Set<String>()
        for group in allCases {
            let children = Set(ids).intersection(group.domains)
            if !children.isEmpty { result.formUnion(children); result.insert(group.id) }
        }
        if ids.contains(ShellCommandPresentation.commandsID) { result.insert(ShellCommandPresentation.commandsID) }
        if ids.contains(ShellCommandPresentation.scriptsID) { result.insert(ShellCommandPresentation.scriptsID) }
        if ids.contains(environmentID) { result.insert(environmentID) }
        result.formUnion(Set(ids).intersection([settingsID, integrationsID] + ShellIntegration.allCases.map(\.id) + ShellSettingGroup.allCases.map(\.disclosureID)))
        return result
    }
    static func state(_ children: [SelectionState]) -> SelectionState {
        if !children.isEmpty && children.allSatisfy({ $0 == .all }) { return .all }
        return children.contains { $0 != .none } ? .mixed : .none
    }
    static func summary(_ state: SelectionState, available: Bool) -> String {
        guard available else { return "Unavailable" }
        switch state { case .all: return "All Selected"; case .mixed: return "Partially Selected"; case .none: return "Not Selected" }
    }
}

@MainActor extension CaptureModel {
    func developerCategories(_ group: DeveloperSelectionGroup) -> [CaptureCategory] { categories.filter { group.domains.contains($0.id) } }
    var customCommandsAvailable: Bool {
        developerCategories(.shell).contains { $0.customCommands.selectable } || !parentShellScripts.isEmpty
    }
    func developerGroupAvailable(_ group: DeveloperSelectionGroup) -> Bool {
        developerCategories(group).contains(where: \.selectable)
            || (group == .shell && !availableShellScripts.isEmpty)
            || (group == .ssh && secureInventory.status == "present" && !secureInventory.items.isEmpty)
    }
    func developerGroupState(_ group: DeveloperSelectionGroup, commandsOnly: Bool = false) -> SelectionState {
        let categories = developerCategories(group)
        var states = categories.map(\.customCommands).filter(\.selectable).map(selectionState)
        if group == .shell && !commandsOnly && !environmentItems.isEmpty { states.append(environmentSelectionState) }
        if group == .shell && !commandsOnly && !settingItems.isEmpty {
            states.append(SelectionState.summarize(selected: selectedItems["shell-zsh"] ?? [], children: settingItems.map(\.itemID)))
        }
        if group == .shell && !parentShellScripts.isEmpty {
            states.append(SelectionState.summarize(selected: authorizedShellScripts, children: parentShellScripts.map(\.id)))
        }
        if group == .ssh && secureInventory.status == "present" && !secureInventory.items.isEmpty {
            states.append(SelectionState.summarize(selected: selectedSecureIdentities, children: secureInventory.items.map(\.id)))
        }
        return DeveloperSelectionGroup.state(states)
    }
    func selectDeveloperGroup(_ group: DeveloperSelectionGroup, included: Bool) {
        guard state == .review, !runtime.isActive else { return }
        if group == .shell {
            selectShellParent(included: included, includingEnvironment: true)
            return
        }
        for category in developerCategories(group) { selectCategory(category.id, included: included) }
        if group == .ssh && (!included || selectedSecureIdentities.isEmpty) { selectAllSecureIdentities(included: included) }
    }
}

@MainActor extension RestoreModel {
    func developerAreas(_ group: DeveloperSelectionGroup) -> [CoreRestoreInspection.Area] { selectionAreas.filter { group.domains.contains($0.id) } }
    func developerGroupAvailable(_ group: DeveloperSelectionGroup) -> Bool {
        developerAreas(group).contains(where: \.selectable) || (group == .shell && !parentShellScripts.isEmpty) || (group == .ssh && inspection?.secureComponent == true)
    }
    func developerGroupState(_ group: DeveloperSelectionGroup) -> SelectionState {
        var states = developerAreas(group).filter(\.selectable).map(selectionState)
        if group == .shell && !parentShellScripts.isEmpty {
            states.append(SelectionState.summarize(selected: authorizedShellScripts, children: parentShellScripts.map(\.id)))
        }
        if group == .ssh && inspection?.secureComponent == true {
            states.append(!includeSecure ? .none : destinationInventory == nil ? .all
                : SelectionState.summarize(selected: selectedIdentityIDs, children: destinationInventory!.items.map(\.id)))
        }
        return DeveloperSelectionGroup.state(states)
    }
    func selectDeveloperGroup(_ group: DeveloperSelectionGroup, included: Bool) {
        guard state == .review, !busy, !runtime.isActive else { return }
        if group == .shell { selectShellParent(included: included); return }
        for area in developerAreas(group) { selectArea(area.id, included: included) }
        // Existing Secure Transfer owns whole-package consent and preserves an
        // authenticated nonempty subset; this action neither unlocks nor imports.
        if group == .ssh { selectSecureTransfer(included) }
    }
}

enum SelectionHelpFlow { case capture, rebuild }
enum SelectionCategoryHelp {
    static func text(_ id: String, flow: SelectionHelpFlow) -> String? {
        let capture = flow == .capture
        switch id {
        case ShellCommandPresentation.scriptsID: return capture ? ShellCommandPresentation.captureHelp : ShellCommandPresentation.restoreHelp
        case "git-repositories": return (capture ? "Saves repository and worktree setup." : "Recreates supported repositories and worktrees from remotes.") + " Local changes and untracked files are not transferred. Remote access is required for cloning."
        case "ssh-configuration": return (capture ? "Saves supported Host profiles and IdentityFile references." : "Restores supported Host profiles without overwriting conflicting settings. Path corrections require explicit approval.") + " Keys are selected separately. Configuration matching does not verify keys or remote authentication."
        case CaptureHierarchy.secureTransferID: return (capture ? "Selected SSH identities are encrypted separately. Other saved settings are not encrypted. Keep the Bundle passphrase safe."
            : "Explicitly selected SSH identities are imported only after authentication and confirmation. Existing keys won't be overwritten. Customize supports individual keys and safe destination folders.") + " Key availability does not confirm remote authentication."
        case "workspace-folders": return (capture ? "Saves folder structure only." : "Recreates folder structure only.") + " Files and folder contents are not transferred."
        case "vscode-workspaces": return (capture ? "Saves supported VS Code workspace references." : "Recreates supported VS Code workspace references when their selected folders and repositories are available.") + " Project files are not transferred."
        case "shell-zsh": return capture ? "Saves selected Alias and Function definitions from qualified Shell sources. Definition Match does not prove runtime activation or execution." : ShellCommandPresentation.definitionRestoreNotice
        case "app-store": return (capture ? "Saves selected App Store application requirements." : "Guides you through installing selected apps in the App Store, then checking them.") + " Apps, account credentials and application data are not copied."
        default: return nil
        }
    }
}

private struct SelectionHelpIDKey: EnvironmentKey {
    static let defaultValue: Binding<String?>? = nil
}
private extension EnvironmentValues {
    var selectionHelpID: Binding<String?>? {
        get { self[SelectionHelpIDKey.self] }
        set { self[SelectionHelpIDKey.self] = newValue }
    }
}

// Mounted only behind an open Selection help trigger. Observe its own native
// viewport without changing the scroll view, footer or other workflow screens.
private struct SelectionHelpVisibility: NSViewRepresentable {
    let dismiss: () -> Void
    final class AnchorView: NSView {
        var dismiss: () -> Void = {}
        private var observations: [NSObjectProtocol] = []
        private var origin: NSPoint?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            if let scroll = enclosingScrollView {
                let clip = scroll.contentView
                origin = clip.bounds.origin
                observations.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                    object: clip, queue: .main) { [weak self, weak clip] _ in
                    guard let self, let clip else { return }
                    if self.origin != clip.bounds.origin { self.dismiss() }
                    else { self.checkVisibility() }
                })
                observations.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification,
                    object: scroll, queue: .main) { [weak self] _ in self?.dismiss() })
            }
            if let window {
                observations.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
                    object: window, queue: .main) { [weak self] _ in self?.checkVisibility() })
            }
            checkVisibility()
        }
        override func layout() { super.layout(); checkVisibility() }
        func checkVisibility() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.window == nil || self.isHiddenOrHasHiddenAncestor || !self.visibleRect.contains(self.bounds) {
                    self.dismiss()
                }
            }
        }
        func stopObserving() {
            observations.forEach(NotificationCenter.default.removeObserver)
            observations.removeAll()
        }
        deinit { observations.forEach(NotificationCenter.default.removeObserver) }
    }
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) { view.dismiss = dismiss; view.checkVisibility() }
    static func dismantleNSView(_ view: AnchorView, coordinator: ()) { view.stopObserving(); view.dismiss = {} }
}

struct SelectionCategoryTitle: View {
    let id: String
    let title: String
    let symbol: String
    let flow: SelectionHelpFlow
    var toggle: (() -> Void)? = nil
    var information: String? = nil
    var helpPresentation: Binding<Bool>? = nil
    var wholeFileShell = false
    var helpDescription: String? {
        if wholeFileShell { return flow == .rebuild ? "Historical whole-file snapshots retain their original restoration limits." : information }
        return SelectionCategoryHelp.text(id, flow: flow)
    }
    private var helpTitle: String { DeveloperSelectionGroup.label(id, fallback: title) }
    var body: some View {
        HStack(spacing: 8) {
            if let toggle {
                Button(action: toggle) { WorkspaceCategoryTitle(id: id, title: title, fallbackSymbol: symbol, developerGroup: DeveloperSelectionGroup.group(for: id)) }.buttonStyle(.plain)
            } else { WorkspaceCategoryTitle(id: id, title: title, fallbackSymbol: symbol, developerGroup: DeveloperSelectionGroup.group(for: id)) }
            if let description = helpDescription {
                ContextualHelpButton(id: "selection.help." + id, title: helpTitle, description: description,
                    information: wholeFileShell && flow == .capture ? nil : information, helpPresentation: helpPresentation,
                    hint: "Shows information without changing selection.")
            }
        }
    }
}

// The existing native category-help control, also used for Shell coverage details.
// Keep the same target, popover and dismissal behavior; no selection action lives here.
struct ContextualHelpButton: View {
    let id: String
    let title: String
    let description: String
    var information: String? = nil
    var helpPresentation: Binding<Bool>? = nil
    let hint: String
    @Environment(\.selectionHelpID) private var activeHelpID
    @CapturePresentationState private var showingHelp = false
    private var help: Binding<Bool> {
        if let helpPresentation { return helpPresentation }
        guard let activeHelpID else { return $showingHelp }
        return Binding(get: { activeHelpID.wrappedValue == id }, set: { open in
            if open { activeHelpID.wrappedValue = id }
            else if activeHelpID.wrappedValue == id { activeHelpID.wrappedValue = nil }
        })
    }
    var body: some View {
        Button { help.wrappedValue.toggle() } label: {
            Image(systemName: "info.circle.fill").foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).help("About " + title)
        .accessibilityLabel("About " + title).accessibilityHint(hint)
        .accessibilityIdentifier(id)
        .background {
            if help.wrappedValue { SelectionHelpVisibility { help.wrappedValue = false }.accessibilityHidden(true) }
        }
        .popover(isPresented: help, arrowEdge: .bottom) { helpContents }
        .onDisappear { help.wrappedValue = false }
    }
    private var helpContents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(description).font(.callout)
            if let information { Text(information).font(.callout).foregroundStyle(.secondary) }
        }.fixedSize(horizontal: false, vertical: true).padding(16).frame(width: 340)
    }
}

// Selection has independent interactive help in its label. Do not put those
// controls inside TaskDisclosureStyle's whole-row button or change other screens.
struct SelectionCategoryDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Self.header(expanded: configuration.isExpanded, toggle: { configuration.isExpanded.toggle() }) { configuration.label }
            if configuration.isExpanded { configuration.content.padding(.trailing, 26) }
        }
    }
    static func header<Label: View>(expanded: Bool, toggle: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        HStack(spacing: 14) {
            label().frame(maxWidth: .infinity, alignment: .leading)
            Button(action: toggle) {
                Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: RestoreRowGrid.disclosureWidth, height: 48)
            }.buttonStyle(.plain).accessibilityLabel("Show category details")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        }.frame(minHeight: 48)
    }
}

// Capture's macOS row is already aggregated; it is a display alias, not a Core ID.
enum CaptureHierarchy {
    typealias Group = WorkspacePresentationTaxonomy.Group
    static let initialExpansion: Set<String> = []
    static let ordinaryGroups: [Group] = [.applicationsTools, .macOSSettings, .vscode]
    static let secureTransferID = "presentation.capture.secure-transfer"
    static let sshID = "presentation.ssh"
    static func symbol(_ group: Group) -> String {
        switch group {
        case .applicationsTools: "square.stack.3d.up"
        case .macOSSettings: "slider.horizontal.3"
        case .vscode: "puzzlepiece.extension"
        case .advanced: "wrench.and.screwdriver"
        case .otherFindings: "questionmark.folder"
        }
    }
    static func group(for id: String) -> Group {
        ["macos-settings", "macOS Settings"].contains(id) ? .macOSSettings : WorkspacePresentationTaxonomy.group(for: id)
    }
    static func sectionID(_ group: Group) -> String {
        group == .vscode ? group.section.id : group == .macOSSettings ? "macos-settings" : group.id
    }
    static func sectionTitle(_ group: Group) -> String {
        group.section.title
    }
    static func project<Row: Identifiable>(_ rows: [Row]) -> [WorkspacePresentationTaxonomy.Projection<Row>] where Row.ID == String {
        Group.allCases.compactMap { group in
            let members = rows.filter { Self.group(for: $0.id) == group }
            return members.isEmpty ? nil : .init(group: group, rows: members)
        }
    }
    static func title(_ id: String, fallback: String) -> String {
        DeveloperSelectionGroup.label(id, fallback: ["vscode-extensions": "Extensions", "vscode-settings": "Settings"][id] ?? fallback)
    }
    static func selectionDescription(_ id: String) -> String? {
        switch id {
        case "workspace-folders": "Saves folder structure only. Files aren't included."
        case "git-repositories": "Saves repository and worktree setup. Local changes aren't transferred."
        case "vscode-workspaces": "Saves supported workspace references, not project files."
        default: nil
        }
    }
    static func disclosureIDs(_ ids: [String], scope: CaptureSelectionScope) -> Set<String> {
        if scope == .advanced { return DeveloperSelectionGroup.disclosureIDs(ids) }
        var result = Set(ids.filter { scope.contains($0) || (scope == .ordinary && ["macos-settings", "macOS Settings"].contains($0)) })
        let groups = Set(result.map { Self.group(for: $0) })
        for group in Group.allCases where groups.contains(group) {
            result.insert(sectionID(group))
            if group == .vscode { result.insert(group.id) }
        }
        return result
    }
    static func childDisclosureIDs(_ ids: [String], group: Group) -> Set<String> {
        var result = Set(ids.filter { Self.group(for: $0) == group && $0 != "ssh-configuration" })
        if group == .vscode && !result.isEmpty { result.insert(group.id) }
        return result
    }
    static func toggled(_ expanded: Set<String>, ids: Set<String>) -> Set<String> {
        expanded.subtracting(ids).union(WorkflowExpansion.toggled(expanded.intersection(ids), available: ids))
    }
}

// Presentation over the existing model maps, never a dependency graph or selection store.
@MainActor enum CaptureReviewPresentation {
    static let hierarchyStep: CGFloat = 12
    static func experiencedSelectionSummary(_ model: CaptureModel) -> String? {
        let categories = model.selectedDomainCount(for: bulkCategories(model.categories, group: .advanced))
        let hosts = model.selectedItems["ssh-configuration"]?.count ?? 0
        let identities = model.selectedSecureIdentities.count
        var parts: [String] = []
        if categories > 0 { parts.append("\(categories) developer \(categories == 1 ? "category" : "categories") selected") }
        if hosts > 0 { parts.append("\(hosts) SSH \(hosts == 1 ? "profile" : "profiles") selected") }
        if identities > 0 { parts.append("\(identities) SSH \(identities == 1 ? "identity" : "identities") selected") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func bulkCategories(_ categories: [CaptureCategory], group: CaptureHierarchy.Group) -> [CaptureCategory] {
        // Explicit bulk selection covers the same domains as the group summary;
        // the existing model filters eligibility without inferring dependencies.
        categories.filter { CaptureHierarchy.group(for: $0.id) == group && $0.id != "ssh-configuration" }
    }
    static func selectionLabel(_ category: CaptureCategory, model: CaptureModel) -> String {
        if category.itemSelectable {
            let selected = model.selectedItems[category.id] ?? []
            let count = category.row.items.filter { selected.contains($0.itemID) }.count
            return CaptureStatusText.selectionCount(count, total: category.row.items.count)
        }
        guard model.selectionState(category) != .none else { return "Not Selected" }
        return "Selected"
    }
    static func attention(_ categories: [CaptureCategory], model: CaptureModel) -> String? {
        if categories.contains(where: { $0.row.status == "observation_error" }) { return "Scan Incomplete" }
        if model.scriptsNeedAttention && categories.contains(where: { $0.id == "shell-zsh" }) { return "Script inspection needs attention" }
        if categories.contains(where: { $0.reviewNeedsAttention(model.selection) }) { return "Selected Requirements Need Attention" }
        return nil
    }
    static func summary(_ categories: [CaptureCategory], model: CaptureModel) -> String {
        guard categories.contains(where: \.selectable) else { return "Unavailable" }
        switch model.bulkState(for: categories) {
        case .all: return "All Selected"
        case .mixed: return "Partially Selected"
        case .none: return "Not Selected"
        }
    }
}

struct CaptureExpandButton: View {
    let ids: Set<String>
    let title: String
    @Binding var expanded: Set<String>
    var body: some View {
        if !ids.isEmpty {
            Button(WorkflowExpansion.allExpanded(expanded, available: ids) ? "Collapse All" : "Expand All") {
                expanded = CaptureHierarchy.toggled(expanded, ids: ids)
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel((WorkflowExpansion.allExpanded(expanded, available: ids) ? "Collapse All " : "Expand All ") + title)
        }
    }
}

// Only leading content is indented. All Capture headers reserve the same trailing
// status column and the existing native disclosure indicator, at every depth.
struct CaptureRowColumns<Title: View, Status: View>: View {
    let title: Title
    let status: Status
    var body: some View {
        HStack(spacing: TaskRowLayout.columnSpacing) {
            title.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            status.frame(width: TaskRowLayout.statusWidth, alignment: .leading)
        }.padding(.vertical, 6)
    }
}

// Reserve the status icon slot even for neutral selection text, so labels and
// their secondary counts align with Not Supported and Needs Attention rows.
struct CaptureStatusText: View {
    let title: String
    var state: TaskRowState? = nil
    var secondary = false
    static let textInset = TaskRowLayout.iconWidth + 7
    static func selectionCount(_ selected: Int, total: Int) -> String {
        selected > 0 ? "\(selected) of \(total) selected" : ""
    }
    static func parentSelection(_ selected: Int, total: Int) -> Self {
        if selected == 0 || selected == total {
            return Self(title: DeveloperSelectionGroup.summary(selected == 0 ? .none : .all, available: true), secondary: true)
        }
        return Self(title: selectionCount(selected, total: total))
    }
    var body: some View {
        if title.isEmpty { Color.clear.frame(height: 1).accessibilityHidden(true) }
        else if let state { TaskStatusLabel(state: state, title: title) }
        else {
            HStack(spacing: 7) {
                Color.clear.frame(width: TaskRowLayout.iconWidth, height: 1).accessibilityHidden(true)
                Text(title).font(.callout).foregroundStyle(secondary ? .secondary : .primary)
            }
        }
    }
}

struct CaptureGroupStatus: View {
    let summary: String
    var attention: String? = nil
    var body: some View {
        CaptureStatusText(title: attention == nil ? summary : "Needs Attention", state: attention == nil ? nil : .attention, secondary: true)
            .help(attention ?? summary).accessibilityElement(children: .ignore)
            .accessibilityLabel(attention == nil ? summary : "Needs Attention")
    }
}

// Native button semantics and disclosure value, with a leading indicator for
// presentation containers only. Domain rows retain their trailing indicators.
struct CaptureAccordionStyle: DisclosureGroupStyle {
    var selection: AnyView? = nil
    var reservesSelectionColumn = false
    var selectionLeadingInset: CGFloat = 0
    func makeBody(configuration: Configuration) -> some View {
        if selection != nil || reservesSelectionColumn {
            HStack(spacing: 12) {
                Button { configuration.isExpanded.toggle() } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12, height: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHidden(true)
                Group {
                    if let selection { selection }
                    else { Color.clear.accessibilityHidden(true) }
                }.frame(width: 28, height: 28).padding(.leading, selectionLeadingInset)
                Button { configuration.isExpanded.toggle() } label: {
                    configuration.label.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        } else {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12).accessibilityHidden(true)
                    configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
        }
        if configuration.isExpanded { configuration.content }
    }
}

extension CoreCaptureInventoryRow.Item.EnvironmentDetail {
    var provenance: String { context + " · " + origin }
}

// Existing selection controls own scope help. Keep row-specific consequences
// attached to the name of the requirement they qualify.
enum ShellDeclarationHelp {
    static let plaintext = "Select these declarations for plaintext capture."
    static let captureOnly = "Rebuild and Check are unavailable for this bundle."

    static func group(_ items: [CoreCaptureInventoryRow.Item], capture: Bool, coverage: [String] = [], includeEffects: Bool = true) -> String? {
        guard !items.isEmpty else { return nil }
        var lines = capture ? [plaintext] : []
        for item in items {
            guard includeEffects, let detail = item.environment else { continue }
            // Use the existing sanitized Core guidance for effects a display name
            // cannot convey, including unset and qualifier-only declarations.
            let variableEffect = item.itemID.hasPrefix("shell-variable:") && [
                "Removes this variable", "This setting has shell-owned behavior", "Declares this variable",
                "Makes this variable available", "Saves all variables in this declaration"
            ].contains(where: detail.explanation.hasPrefix)
            if detail.captureOnly || variableEffect || item.itemID.hasPrefix("shell-initializer:") || ShellIntegration.isActivation(item.itemID) ||
                item.label.contains("Replace command search path") || item.label.contains("Initialize with search directory") ||
                detail.explanation.contains("first occurrence") {
                var line = item.label + " — " + detail.explanation
                if detail.captureOnly { line += " " + captureOnly }
                lines.append(line)
            }
        }
        lines += coverage
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

@MainActor struct ShellSettingsSelection {
    let items: [CoreCaptureInventoryRow.Item]
    let selected: Set<String>
    let select: (Set<String>, Bool) -> Void
    var captureCoverage: [String]? = nil
    var disclosureIDs: [String] {
        items.isEmpty ? [] : [DeveloperSelectionGroup.settingsID] + groups.map(\.disclosureID)
    }
    private var groups: [ShellSettingGroup] {
        ShellSettingGroup.allCases.filter { group in items.contains { $0.environment?.settingGroup == group } }
    }
    func state(for items: [CoreCaptureInventoryRow.Item]) -> SelectionState {
        SelectionState.summarize(selected: selected, children: items.map(\.itemID))
    }
    func checkbox(_ items: [CoreCaptureInventoryRow.Item], title: String) -> AnyView {
        let parent = title == DeveloperSelectionGroup.settingsTitle
        let help = ShellDeclarationHelp.group(items, capture: captureCoverage != nil,
            coverage: parent ? captureCoverage ?? [] : [], includeEffects: !parent)
        return AnyView(NativeSelectionCheckbox("", state: state(for: items), accessibilityTitle: "Select " + title, helpText: help) {
            select(Set(items.map(\.itemID)), $0)
        })
    }
    var parentStatus: CaptureGroupStatus {
        CaptureGroupStatus(summary: DeveloperSelectionGroup.summary(state(for: items), available: !items.isEmpty))
    }
    func groupStatus(_ items: [CoreCaptureInventoryRow.Item]) -> CaptureStatusText {
        let count = items.filter { selected.contains($0.itemID) }.count
        return CaptureStatusText(title: CaptureStatusText.selectionCount(count, total: items.count), secondary: count == 0)
    }
    func row(for item: CoreCaptureInventoryRow.Item, detail: CoreCaptureInventoryRow.Item.EnvironmentDetail) -> CaptureItemSelectionRow {
        let setting = ShellSettingPresentation(id: item.itemID, label: item.label)
        let title = setting?.title ?? item.label
        let provenance = [setting?.declaration, detail.provenance].compactMap { $0 }.joined(separator: "\n")
        return CaptureItemSelectionRow(title: title, included: Binding(
            get: { selected.contains(item.itemID) }, set: { select([item.itemID], $0) }), provenance: provenance)
    }
    var providers: [ShellIntegration] {
        ShellIntegration.allCases.filter { provider in items.contains { ShellIntegration.provider($0.itemID) == provider } }
    }
    var integrationDisclosureIDs: [String] {
        providers.isEmpty ? [] : [DeveloperSelectionGroup.integrationsID] + providers.map(\.id)
    }
    func integrationRows(expanded: Binding<Set<String>>) -> AnyView? {
        guard !items.isEmpty else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            ForEach(providers, id: \.self) { provider in
                let members = items.filter { ShellIntegration.provider($0.itemID) == provider }
                CaptureGroupHeader(title: provider.rawValue, statusContent: AnyView(groupStatus(members)), symbol: "terminal",
                    iconCategoryID: provider.id, nested: true, selection: checkbox(members, title: provider.rawValue),
                    expanded: WorkflowExpansion.binding(provider.id, in: expanded))
                if expanded.wrappedValue.contains(provider.id) {
                    ForEach(members, id: \.itemID) { item in
                        if let detail = item.environment { row(for: item, detail: detail) }
                    }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset + 2 * CaptureReviewPresentation.hierarchyStep)
                }
            }
        }.padding(.leading, CaptureReviewPresentation.hierarchyStep))
    }
    func rows(expanded: Binding<Set<String>>) -> AnyView? {
        guard !items.isEmpty else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            ForEach(groups, id: \.self) { group in
                let members = items.filter { $0.environment?.settingGroup == group }
                CaptureGroupHeader(title: group.title, statusContent: AnyView(groupStatus(members)), symbol: "list.bullet",
                    iconCategoryID: group.disclosureID, nested: true, selection: checkbox(members, title: group.title),
                    expanded: WorkflowExpansion.binding(group.disclosureID, in: expanded))
                if expanded.wrappedValue.contains(group.disclosureID) {
                    ForEach(members, id: \.itemID) { item in
                        if let detail = item.environment {
                            row(for: item, detail: detail)
                        }
                    }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset + 2 * CaptureReviewPresentation.hierarchyStep)
                }
            }
        }.padding(.leading, CaptureReviewPresentation.hierarchyStep))
    }
}

struct CaptureGroupHeader: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    var summary: String? = nil
    var statusContent: AnyView? = nil
    var symbol = "square.stack.3d.up"
    var iconCategoryID: String? = nil
    var tint: Color = .blue
    var titleTint: Color = .primary
    var attention: String? = nil
    var showsExpandedAttention = false
    var nested = false
    var selection: AnyView? = nil
    var reservesSelectionColumn = false
    var expanded: Binding<Bool>?
    private var hasSelectionColumn: Bool { selection != nil || reservesSelectionColumn }
    private var titleLabel: some View {
        HStack(spacing: hasSelectionColumn ? 12 : 8) {
            Image(systemName: symbol).foregroundStyle(iconCategoryID.map { WorkspaceCategoryStyle.tint($0, scheme: colorScheme) } ?? tint)
                .frame(width: hasSelectionColumn ? TaskRowLayout.iconWidth : 20).accessibilityHidden(true)
            Text(title).font(nested ? .body.weight(.medium) : .headline).foregroundStyle(titleTint)
        }
    }
    @ViewBuilder private var label: some View {
        if summary != nil || statusContent != nil {
            CaptureRowColumns(title: titleLabel, status: Group {
                if let statusContent { statusContent }
                else if let summary {
                    let hide = !showsExpandedAttention && expanded?.wrappedValue == true && attention != nil
                    CaptureGroupStatus(summary: hide ? "" : summary, attention: hide ? nil : attention)
                }
            }).padding(.trailing, 26)
        } else {
            titleLabel.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    var body: some View {
        Group {
            if let expanded {
                DisclosureGroup(isExpanded: expanded) { EmptyView() } label: { label }
                    .disclosureGroupStyle(CaptureAccordionStyle(selection: selection,
                        reservesSelectionColumn: reservesSelectionColumn,
                        selectionLeadingInset: nested ? CaptureReviewPresentation.hierarchyStep : 0))
                    .accessibilityIdentifier("capture.disclosure." + title)
            } else {
                HStack(spacing: 12) {
                    Color.clear.frame(width: 12).padding(.trailing, nested && hasSelectionColumn ? CaptureReviewPresentation.hierarchyStep : 0)
                        .accessibilityHidden(true)
                    if let selection { selection.frame(width: 28, height: 28) }
                    else if reservesSelectionColumn { Color.clear.frame(width: 28, height: 28).accessibilityHidden(true) }
                    label
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
        }.padding(.leading, 16).padding(.trailing, 16)
    }
}

// Layout only: ordinary sections and independent expert groups, original rows exactly once. The same
// projection serves editable Review and authoritative read-only saved scope.
struct CaptureGroupedContent<Row: Identifiable, RowContent: View>: View where Row.ID == String {
    @Environment(\.colorScheme) private var colorScheme
    @CapturePresentationState private var activeHelpID: String?
    let rows: [Row]
    @Binding var expanded: Set<String>
    var selection: ((CaptureHierarchy.Group, [Row]) -> AnyView?)? = nil
    var vscodeSelection: AnyView? = nil
    var ordinaryTitle: String? = nil
    var ordinaryControls: AnyView? = nil
    var advancedControls: AnyView? = nil
    var experiencedVisibility: Binding<Bool>? = nil
    var hiddenSelectionSummary: String? = nil
    var secureTransferGroup: AnyView? = nil
    var developerSelection: ((DeveloperSelectionGroup) -> AnyView)? = nil
    var developerSummary: ((DeveloperSelectionGroup) -> String)? = nil
    var shellCustomCommands = false
    var shellCommandsSummary: String? = nil
    var shellCommandsAttention: (([Row]) -> String?)?
    var reviewSelection = false
    var secureIssue: String?
    var environmentIssue: String?
    var environmentStatus: AnyView? = nil
    var environmentSelection: AnyView? = nil
    var environmentItems: AnyView? = nil
    var settingsStatus: AnyView? = nil
    var settingsSelection: AnyView? = nil
    var settingsItems: AnyView? = nil
    var integrationsStatus: AnyView? = nil
    var integrationsSelection: AnyView? = nil
    var integrationsItems: AnyView? = nil
    var shellCommandsSelection: AnyView? = nil
    var shellScripts: AnyView? = nil
    let summary: ([Row]) -> String
    let attention: ([Row]) -> String?
    @ViewBuilder let rowContent: (Row) -> RowContent
    private var sections: [WorkspacePresentationTaxonomy.Projection<Row>] { CaptureHierarchy.project(rows) }
    private var advancedTint: Color {
        DeveloperSelectionGroup.accent(colorScheme)
    }
    var body: some View {
        let ordinary = sections.filter { CaptureHierarchy.ordinaryGroups.contains($0.group) }
        VStack(alignment: .leading, spacing: 12) {
            if !ordinary.isEmpty {
                if let ordinaryTitle {
                    WorkspaceSectionHeader.row(controls: ordinaryControls) {
                        WorkspaceSectionHeader(title: ordinaryTitle)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(ordinary, id: \.group.id) { section in
                        accordion(section.group, rows: section.rows)
                        if section.group != ordinary.last?.group { Divider().padding(.horizontal, 16) }
                    }
                }.modifier(WorkspaceCardSurface()).accessibilityIdentifier("capture.container.ordinary")
            }
            let advanced = (sections.first { $0.group == .advanced }?.rows ?? []).filter { $0.id != "ssh-configuration" }
            let configuration = rows.filter { $0.id == "ssh-configuration" }
            let hasSSH = !configuration.isEmpty || secureTransferGroup != nil
            if !advanced.isEmpty || hasSSH {
                WorkspaceSectionHeader.row(controls: experiencedVisibility?.wrappedValue == false ? nil : advancedControls) {
                    VStack(alignment: .leading, spacing: 4) {
                        let heading = WorkspaceSectionHeader(title: "For Experienced Users")
                        if let experiencedVisibility {
                            DisclosureGroup(isExpanded: experiencedVisibility) { EmptyView() } label: { heading }
                                .disclosureGroupStyle(HeaderDisclosureStyle())
                                .accessibilityIdentifier("capture.experienced.disclosure")
                                .help("Show Git, SSH, Workspace and Shell. Collapsing keeps your selections.")
                        } else {
                            heading
                        }
                        if experiencedVisibility?.wrappedValue == false, let hiddenSelectionSummary {
                            Text(hiddenSelectionSummary).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("capture.experienced.hiddenSelection")
                        }
                    }
                }
                if experiencedVisibility?.wrappedValue != false {
                    VStack(alignment: .leading, spacing: 0) {
                        let groups = DeveloperSelectionGroup.allCases.filter { group in
                            rows.contains { group.domains.contains($0.id) } || (group == .ssh && secureTransferGroup != nil)
                        }
                        ForEach(groups) { group in
                            developer(group)
                            if group != groups.last { Divider().padding(.horizontal, 16) }
                        }
                    }
                    .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                    .modifier(WorkspaceCardSurface()).accessibilityIdentifier("capture.container.experienced")
                }
            }
            if let unknown = sections.first(where: { $0.group == .otherFindings }) {
                WorkspaceSectionHeader(title: unknown.group.title)
                members(unknown.rows)
            }
        }.environment(\.selectionHelpID, developerSelection == nil ? nil : $activeHelpID)
    }
    private func accordion(_ group: CaptureHierarchy.Group, rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CaptureGroupHeader(title: CaptureHierarchy.sectionTitle(group), summary: summary(rows),
                symbol: CaptureHierarchy.symbol(group), tint: group == .advanced ? advancedTint : .blue,
                titleTint: group == .advanced ? advancedTint : .primary,
                attention: attention(rows), showsExpandedAttention: reviewSelection, selection: rows.isEmpty ? nil : selection?(group, rows),
                expanded: WorkflowExpansion.binding(CaptureHierarchy.sectionID(group), in: $expanded))
            if expanded.contains(CaptureHierarchy.sectionID(group)) {
                if group == .vscode {
                    CaptureGroupHeader(title: "VS Code", summary: summary(rows), symbol: "curlybraces", attention: attention(rows), showsExpandedAttention: reviewSelection, nested: true,
                        selection: vscodeSelection,
                        expanded: WorkflowExpansion.binding(group.id, in: $expanded))
                    if expanded.contains(group.id) { members(rows) }
                } else {
                    members(rows)
                }
            }
        }
    }
    private func developer(_ group: DeveloperSelectionGroup) -> some View {
        let children = group.domains.compactMap { id in rows.first { $0.id == id } }
        let issue = group == .shell ? environmentIssue : group == .ssh ? secureIssue : nil
        return VStack(alignment: .leading, spacing: 0) {
            CaptureGroupHeader(title: group.title, summary: developerSummary?(group) ?? summary(children), symbol: group.symbol,
                tint: advancedTint, titleTint: advancedTint, attention: issue ?? attention(children), showsExpandedAttention: reviewSelection,
                selection: developerSelection?(group), expanded: WorkflowExpansion.binding(group.id, in: $expanded))
            if expanded.contains(group.id) {
                if group == .shell && shellCustomCommands {
                    shellCategory(id: ShellCommandPresentation.commandsID, title: "Custom Commands", symbol: "terminal",
                        summary: shellCommandsSummary ?? developerSummary?(group) ?? summary(children),
                        attention: (shellCommandsAttention ?? attention)(children), selection: shellCommandsSelection) {
                        members(children)
                        if let shellScripts { shellScripts }
                    }
                } else { members(children) }
                if group == .shell, let environmentStatus, environmentItems != nil || environmentIssue != nil {
                    shellCategory(id: DeveloperSelectionGroup.environmentID, title: "Variables & PATH", symbol: "list.bullet.rectangle",
                        statusContent: environmentStatus, selection: environmentSelection) {
                        if let environmentIssue {
                            CaptureNoticeDetails(items: [DisplayItem(id: DeveloperSelectionGroup.environmentID, title: "Needs Attention",
                                status: .attention, action: environmentIssue)])
                        }
                        environmentItems
                    }
                }
                if group == .shell, let settingsItems {
                    shellCategory(id: DeveloperSelectionGroup.settingsID, title: DeveloperSelectionGroup.settingsTitle, symbol: "slider.horizontal.3",
                        statusContent: settingsStatus, selection: settingsSelection) { settingsItems }
                }
                if group == .shell, let integrationsItems {
                    shellCategory(id: DeveloperSelectionGroup.integrationsID, title: DeveloperSelectionGroup.integrationsTitle,
                        symbol: "terminal", statusContent: integrationsStatus, selection: integrationsSelection) { integrationsItems }
                }
                if group == .ssh, let secureTransferGroup {
                    if !children.isEmpty { Divider().padding(.horizontal, 16) }
                    secureTransferGroup
                }
            }
        }.accessibilityIdentifier("selection.group." + group.rawValue)
    }
    @ViewBuilder private func shellCategory<Content: View>(id: String, title: String, symbol: String,
        summary: String? = nil, statusContent: AnyView? = nil, attention: String? = nil, selection: AnyView?,
        @ViewBuilder content: () -> Content) -> some View {
        CaptureGroupHeader(title: title, summary: summary, statusContent: statusContent, symbol: symbol, tint: advancedTint,
            attention: attention, showsExpandedAttention: reviewSelection, nested: true, selection: selection, expanded: WorkflowExpansion.binding(id, in: $expanded))
        if expanded.contains(id) { content() }
    }
    private func members(_ rows: [Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                rowContent(row)
                if row.id != rows.last?.id { Divider().padding(.horizontal, 16) }
            }
        }
    }
}

// Existing native category/item controls; qualification remains Core-owned.
struct ShellScriptSelectionView: View {
    let scripts: [CoreShellScript]
    let available: Set<String>
    let selected: Set<String>
    let editable: Bool
    let flow: SelectionHelpFlow
    @Binding var expanded: Bool
    let select: (String, Bool) -> Void
    let selectAll: (Bool) -> Void
    var inspections: [String: CoreShellScriptInspection]? = nil
    var inspecting = false
    var pending: Set<String> = []
    var inspectionError: String? = nil
    var collapsedSelection: ((Bool) -> Void)? = nil
    var addScript: (() -> Void)? = nil
    var coverageInformation: String?
    private var hasInspectionIssue: Bool {
        flow == .capture && (inspectionError != nil || inspections?.values.contains { $0.status != "qualified" } == true)
    }
    private var selectionStatus: String {
        if inspecting { return "Checking…" }
        if scripts.isEmpty { return "" }
        if available.isEmpty { return hasInspectionIssue ? "" : "Unavailable" }
        return CaptureStatusText.selectionCount(selected.intersection(available).count, total: available.count)
    }
    var body: some View {
        if !scripts.isEmpty || addScript != nil {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    NativeSelectionCheckbox("", state: SelectionState.summarize(selected: selected, children: scripts.filter { available.contains($0.id) }.map(\.id)),
                        accessibilityTitle: "Select Scripts", setIncluded: { included in
                            if included && !expanded, let collapsedSelection { collapsedSelection(included) }
                            else { selectAll(included) }
                        })
                        .disabled(!editable || available.isEmpty).frame(width: 28).padding(.leading, 24)
                        .help(flow == .capture ? ShellCommandPresentation.captureConsent : ShellCommandPresentation.restoreConsent)
                    // Reuse the category header without an empty DisclosureGroup:
                    // its label would give the Info button a disclosure AX role.
                    SelectionCategoryDisclosureStyle.header(expanded: expanded, toggle: { expanded.toggle() }) {
                        CaptureRowColumns(title: SelectionCategoryTitle(id: ShellCommandPresentation.scriptsID,
                            title: "Scripts", symbol: "applescript", flow: flow, toggle: { expanded.toggle() }, information: coverageInformation),
                            status: VStack(alignment: .leading, spacing: 3) {
                                if hasInspectionIssue { CaptureStatusText(title: "Needs Attention", state: .attention) }
                                CaptureStatusText(title: selectionStatus, secondary: inspecting || available.isEmpty)
                            })
                    }
                }
                if expanded {
                    if let inspectionError {
                        Text(inspectionError).font(.callout).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true).padding(.leading, 64).padding(.vertical, 6)
                    }
                    if flow == .rebuild {
                        Text(ShellCommandPresentation.restoreConsent)
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 64).padding(.vertical, 6)
                    }
                    if let addScript {
                        Button("Add Script…", action: addScript).disabled(!editable)
                            .controlSize(.small).accessibilityIdentifier("capture.addScript")
                            .padding(.leading, 64).padding(.bottom, 8)
                    }
                    ForEach(scripts) { script in
                        CaptureItemSelectionRow(title: ShellScriptPresentation.title(script.path, paths: scripts.map(\.path)), included: Binding(
                            get: { selected.contains(script.id) }, set: { select(script.id, $0) }))
                            .disabled(!editable || !available.contains(script.id))
                            .accessibilityHint("~/" + script.path)
                            .help("~/" + script.path + "\n" + (available.contains(script.id) ? "Explicit authorization for this file only."
                                : inspections != nil && inspections?[script.id]?.status != "qualified"
                                    ? inspections?[script.id]?.explanation ?? "Selecting authorizes this file’s automatic checks."
                                    : "Select a related alias first."))
                            .padding(.leading, 36)
                        if let inspections, pending.contains(script.id) || (inspections[script.id] != nil && inspections[script.id]?.status != "qualified") {
                            Text(pending.contains(script.id) ? "Checking…" : inspections[script.id]?.explanation ?? "")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 76).padding(.bottom, 6)
                        }
                    }
                }
            }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
        }
    }
}

// Read-only presentation of existing selection, preparation and publication facts.
struct CaptureTaskPresentation {
    enum Phase { case confirmation, progress, result }
    let domains: [TaskDomainPresentation]
    init(categories: [CaptureCategory], selection: CoreCaptureSelection, phase: Phase,
         capturedDomains: Set<String>? = nil, publication: CoreCapturePublication? = nil, notices: [DisplayCategory] = [],
         secureIdentities: [CoreCaptureSecureInventory.Identity] = [], standaloneScripts: [CoreShellScript] = []) {
        var selected = phase == .result ? publication?.bundle.capturedDomains ?? capturedDomains ?? [] : Set(selection.categories).union(selection.items.keys)
        if !standaloneScripts.isEmpty { selected.insert("shell-zsh") }
        var output: [TaskDomainPresentation] = []
        let ordered = phase != .progress ? CaptureReviewRow.project(categories).flatMap(\.categories) : categories
        for category in ordered where selected.contains(category.id) {
            let isMacOS = CaptureMacOSSettingsGroup.domainIDs.contains(category.id)
            let domainID = isMacOS ? "macos-settings" : category.id
            let chosen = Set(selection.items[category.id] ?? (selection.categories.contains(category.id) ? category.row.items.map(\.itemID) : []))
            let resultBound = publication?.publicationOccurred == true && publication?.bundle.capturedDomains.contains(category.id) == true
            let fileRequirements = publication?.bundle.typedShell == true ? standaloneScripts.count
                : standaloneScripts.filter { Set($0.aliasIDs ?? []).isDisjoint(with: chosen) }.count
            let exactItems = resultBound && publication?.bundle.selectedItemCounts[category.id] == chosen.count + (category.id == "shell-zsh" ? fileRequirements : 0)
            let realCategoryItems = phase != .progress && category.row.selectionMode == "category" && !category.row.items.isEmpty
            let facts = realCategoryItems ? category.row.items.map {
                DisplayItem(id: $0.itemID, title: $0.label.hasPrefix("opaque:") ? "Private item" : $0.label,
                            status: .ready, action: "Supported state available to save.")
            } : category.display.items.filter { category.row.selectionMode != "items" || chosen.contains($0.id) }
            let resultKnown = resultBound && (category.row.selectionMode == "category" || exactItems)
            let state: TaskRowState = phase == .progress ? .waiting : phase == .result ? (resultKnown ? .completed : .unverified) : .planned
            let wholeCategory = phase != .progress && category.row.selectionMode == "category" && !realCategoryItems
            let role: CaptureItemRole? = wholeCategory ? (isMacOS ? .selectedSubdomain : category.id == "vscode-settings" ? .configuration : .wholeCategory) : nil
            var items = facts.map { item in
                TaskItemPresentation(id: category.id + ":" + item.id,
                    item: DisplayItem(id: category.id + ":" + item.id, title: role == .configuration ? "JSON configuration" : item.title, status: item.status,
                        action: role == .configuration ? (phase == .result ? "Supported VS Code settings were saved. Included file: settings.json." : "Supported VS Code settings will be included in this saved environment. Included file: settings.json.")
                            : role == .wholeCategory ? (phase == .result ? "The whole supported configuration was saved." : "The whole supported configuration will be included in this saved environment.")
                            : phase == .progress ? "Waiting for the saved environment to be created."
                            : phase == .result ? "Included in the published saved environment." : item.action,
                        shellSettingGroup: item.shellSettingGroup), state: state,
                    captureRole: role)
            }
            if category.id == "shell-zsh" {
                items += standaloneScripts.map { script in
                    let id = "shell-zsh:shell-script:" + script.id
                    return TaskItemPresentation(id: id, item: DisplayItem(id: id,
                        title: ShellScriptPresentation.title(script.path, paths: standaloneScripts.map(\.path)),
                        status: .ready, action: "Selected file bytes will be saved.", pathHelp: "~/" + script.path), state: state)
                }
            }
            if phase == .result && !resultKnown {
                items = [TaskItemPresentation(id: category.id + ":content-evidence", item: DisplayItem(id: category.id + ":content-evidence",
                    title: category.title, status: .information, action: "The category was saved, but its exact item contents were not reported."),
                    state: .unverified, captureRole: .wholeCategory)]
            }
            // Scan notices describe the whole alias inventory. File-only consent
            // has no selected alias/startup requirement; keep every other warning.
            let fileOnlyShell = category.id == "shell-zsh" && chosen.isEmpty && !standaloneScripts.isEmpty
            let warnings = phase == .result ? notices.filter { $0.id == category.id }.flatMap(\.items)
                : phase == .confirmation ? category.confirmationNotices(Array(chosen)).filter { !fileOnlyShell || $0.reason != "source_partial" } : []
            items += warnings.map { item in
                let inspectionIssue = phase == .confirmation ? category.shellObservation?.selectionIssue : nil
                let action = category.id == "shell-zsh" && item.reason == "source_partial"
                    ? category.shellObservation?.coverageMessage(aliasCount: chosen.filter { $0.hasPrefix("shell-alias:") }.count,
                        saved: phase == .result, inspectionIssue: inspectionIssue) ?? item.action
                    : item.action
                return TaskItemPresentation(id: category.id + ":" + item.id + ":notice",
                    item: DisplayItem(id: item.id, title: item.title, status: item.status, action: action, reason: item.reason), state: .attention,
                    captureRole: phase != .progress ? .categoryWarning : nil)
            }
            if let index = output.firstIndex(where: { $0.id == domainID }) {
                let old = output[index]
                output[index] = TaskDomainPresentation(id: old.id, title: old.title, symbol: old.symbol, items: old.items + items, activityState: phase == .result ? (!warnings.isEmpty || old.state == .attention ? .attention : old.state == .unverified ? .unverified : state) : nil)
            } else {
                output.append(TaskDomainPresentation(id: domainID, title: isMacOS ? "macOS Settings" : category.title,
                    symbol: isMacOS ? "slider.horizontal.3" : category.symbol, items: items, activityState: phase == .result ? (!warnings.isEmpty ? .attention : state) : nil))
            }
            if category.informationalShellCoverage && chosen.contains(where: { !CoreCaptureInventoryRow.Item.isEnvironmentID($0) }), let index = output.firstIndex(where: { $0.id == domainID }) {
                output[index].scopeInformation = category.shellObservation?.coverageMessage(
                    aliasCount: chosen.filter { $0.hasPrefix("shell-alias:") }.count, saved: phase == .result)
            }
        }
        if phase == .confirmation, !selection.secureIdentities.isEmpty {
            let items = secureIdentities.filter { selection.secureIdentities.contains($0.itemID) }.map { identity in
                TaskItemPresentation(id: identity.itemID, item: DisplayItem(id: identity.itemID, title: identity.label,
                    status: .ready, action: "The SSH key pair will be validated and encrypted during saving."), state: .planned)
            }
            output.append(TaskDomainPresentation(id: CaptureHierarchy.secureTransferID, title: "SSH Keys",
                symbol: "lock.shield", items: items))
        }
        domains = output
    }
}

struct CaptureSummaryPresentation {
    let domainCount: Int
    let itemCount: Int
    let attentionCount: Int
    let unsupportedCount: Int
    var captured = false
    var secureIdentityCount = 0
    var metrics: [OperationMetric] {
        var values = [OperationMetric(title: captured ? "Captured Domains" : "Selected Domains", count: domainCount, symbol: "square.stack", tone: .neutral),
                      OperationMetric(title: captured ? "Captured Items" : "Selected Items", count: itemCount, symbol: "checklist", tone: .neutral)]
        if attentionCount > 0 { values.append(OperationMetric(title: "Needs Attention", count: attentionCount, symbol: "exclamationmark.triangle.fill", tone: .warning)) }
        if unsupportedCount > 0 { values.append(OperationMetric(title: "Not Supported", count: unsupportedCount, symbol: "minus.circle.fill", tone: .warning)) }
        return values
    }
    var scope: String { "\(domainCount) domains · \(itemCount) items " + (captured ? "captured" : "selected") }
    static func review(categories: [CaptureCategory], domainCount: Int, itemCount: Int, selection: CoreCaptureSelection? = nil,
                       secureIdentityCount: Int = 0, scriptsNeedAttention: Bool = false, environmentInspectionFailed: Bool = false, secureInspectionFailed: Bool = false) -> Self {
        Self(domainCount: domainCount, itemCount: itemCount,
             attentionCount: categories.filter { $0.reviewNeedsAttention(selection) || ($0.id == "shell-zsh" && environmentInspectionFailed) }.count
                + (scriptsNeedAttention ? 1 : 0) + (secureInspectionFailed ? 1 : 0),
             unsupportedCount: categories.filter { $0.row.status == "unsupported" || !["category", "items"].contains($0.row.selectionMode) }.count,
             secureIdentityCount: secureIdentityCount)
    }
}

struct CaptureCategorySelectionView: View {
    @ObservedObject var model: CaptureModel
    let category: CaptureCategory
    var expansion: Binding<Bool>? = nil
    var displayTitle: String? = nil
    var leadingInset: CGFloat = 0
    var hierarchyIndent: CGFloat = CaptureReviewPresentation.hierarchyStep
    @CapturePresentationState<Bool> private var expanded = false
    static func hasDisclosure(_ category: CaptureCategory) -> Bool {
        !(category.id == "vscode-settings" && category.selectable && !category.itemSelectable
            && category.row.reason == nil && (category.row.includedSettings?.isEmpty ?? true))
    }
    private var header: some View {
        CaptureRowColumns(title: title, status: status)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // Checkbox and disclosure are independent native controls.
                if category.selectable {
                    NativeSelectionCheckbox("", state: model.selectionState(category), accessibilityTitle: "Select " + category.title) {
                        model.selectCategory(category.id, included: $0)
                    }.frame(width: 28, height: 28).padding(.leading, hierarchyIndent)
                } else { Color.clear.frame(width: 28, height: 28).padding(.leading, hierarchyIndent).accessibilityHidden(true) }
                if Self.hasDisclosure(category) {
                    DisclosureGroup(isExpanded: expansion ?? $expanded) { EmptyView() } label: { header }
                        .disclosureGroupStyle(SelectionCategoryDisclosureStyle())
                } else { header.padding(.trailing, 26).frame(minHeight: 48) }
            }
            if Self.hasDisclosure(category) && (expansion?.wrappedValue ?? expanded) {
                CaptureNoticeDetails(items: category.reviewNeedsAttention(model.selection) ? category.selectionNotices : [])
                    .padding(.leading, hierarchyIndent)
                ForEach(category.selectionItems) { item in
                    if item.status == .attention {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body)
                            CaptureNoticeDetails(items: [item], leadingInset: 0)
                        }.padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep + 28)
                    } else {
                        CaptureItemSelectionRow(title: item.title, included: Binding(
                            get: { model.selectedItems[category.id]?.contains(item.id) == true },
                            set: { model.selectItem(category.id, item: item.id, included: $0) }))
                            .padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep)
                    }
                }
                if !category.itemSelectable {
                    if CaptureReviewDiagnostics.repeatedNoticeIDs(category).isDisjoint(with: category.selectionNotices.map(\.id)) {
                        CaptureNoticeDetails(items: category.display.items).padding(.leading, hierarchyIndent)
                    }
                    if let settings = category.row.includedSettings, !settings.isEmpty {
                        IncludedSettingsText(settings: settings).padding(.leading, hierarchyIndent + CaptureReviewPresentation.hierarchyStep)
                    }
                }
            }
        }.padding(.leading, 16 + leadingInset).padding(.trailing, 16)
    }
    private var title: some View {
        let definitionCoverage = category.shellObservation?.onlyDefinitionLimitations == true && !category.reviewNeedsAttention(model.selection)
        var notes = category.informationalShellCoverage || (category.id == "shell-zsh" && definitionCoverage) ? [category.coverageMessage(includeRuntimeLimit: false)] : []
        if category.id == "shell-zsh", model.declarationItems.isEmpty {
            notes += model.environmentNotes
        }
        return SelectionCategoryTitle(id: category.id, title: displayTitle ?? category.title, symbol: category.symbol, flow: .capture,
            toggle: Self.hasDisclosure(category) ? { (expansion ?? $expanded).wrappedValue.toggle() } : nil,
            information: notes.isEmpty ? nil : notes.joined(separator: "\n"), wholeFileShell: category.id == "shell-zsh" && category.row.selectionMode == "category")
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 3) {
            if category.id == "shell-zsh", category.itemSelectable, model.shellObservation?.notice != nil && category.reviewNeedsAttention(model.selection) {
                CaptureStatusText(title: model.shellObservation?.title ?? "Functions excluded", state: .attention)
            } else if category.scanNeedsAttention {
                CaptureStatusText(title: "Needs Attention", state: .attention)
            } else if !category.selectable {
                CaptureStatusText(title: category.headerSummary, state: category.row.status == "observation_error" ? .attention : .skipped)
            } else if model.selectionState(category) != .none && category.reviewNeedsAttention(model.selection) { CaptureStatusText(title: "Needs Attention", state: .attention) }
            else if category.itemSelectable && model.selectionState(category) != .none {
                CaptureStatusText(title: CaptureReviewPresentation.selectionLabel(category, model: model))
            } else { Color.clear.frame(height: 1).accessibilityHidden(true) }
            if category.itemSelectable && model.selectionState(category) != .none && category.reviewNeedsAttention(model.selection) {
                Text(CaptureReviewPresentation.selectionLabel(category, model: model))
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, CaptureStatusText.textInset)
            }
        }.frame(width: TaskRowLayout.statusWidth, alignment: .leading)
    }
}

// Keep AppKit's checkbox and accessibility contract; SwiftUI wraps long labels.
struct CaptureItemSelectionRow: View {
    let title: String
    @Binding var included: Bool
    var provenance: String? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            NativeSelectionCheckbox("", isOn: $included, accessibilityTitle: title, helpText: provenance).frame(width: 20, height: 28)
            Text(title).font(.body).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture { included.toggle() }.distinctHelp(provenance, label: title).accessibilityHidden(true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
    }
}

// The category placeholder and warning are two projections of one row.reason.
// Only that known presentation duplicate is suppressed; records/items remain intact.
enum CaptureReviewDiagnostics {
    static func repeatedNoticeIDs(_ category: CaptureCategory) -> Set<String> {
        guard !category.itemSelectable, let reason = category.row.reason,
              category.display.items.contains(where: { $0.id == "category-state:" + category.id && $0.reason == reason }) else { return [] }
        return Set(category.notices.filter { $0.id == "category-warning:" + category.id && $0.reason == reason }.map(\.id))
    }
}

struct CaptureNoticeDetails: View {
    let items: [DisplayItem]
    var leadingInset: CGFloat = 40
    var body: some View {
        ForEach(items) { item in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if item.status == .attention {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                }
                Text(item.action).fixedSize(horizontal: false, vertical: true)
            }.font(item.status == .attention ? .callout : .caption)
                .foregroundStyle(item.status == .attention ? Color.primary : Color.secondary)
                .padding(.leading, leadingInset).padding(.vertical, 4)
        }
    }
}

struct CaptureSecureTransferView: View {
    var inventory: CoreCaptureSecureInventory = .unavailable
    var selected: Set<String> = []
    var editable = false
    var select: (String, Bool) -> Void = { _, _ in }
    var selectAll: (Bool) -> Void = { _ in }
    var expansion: Binding<Bool>? = nil
    var addIdentity: (() -> Void)? = nil
    var removeIdentity: (String) -> Void = { _ in }
    var manualIDs: Set<String> = []
    var checkingIdentity = false
    var identityError: String? = nil
    var cancelIdentity: () -> Void = {}
    @CapturePresentationState<Bool> private var expanded = false
    private var selectedCount: Int { inventory.items.filter { selected.contains($0.id) }.count }
    var selectionState: SelectionState {
        selectedCount == 0 ? .none : selectedCount == inventory.items.count ? .all : .mixed
    }
    var selectionStatus: String {
        if inventory.status == "observation_error" || identityError != nil { return "Needs Attention" }
        if inventory.items.isEmpty { return addIdentity == nil ? "Unavailable" : "" }
        switch selectionState {
        case .none: return "Off"
        case .mixed: return "\(selectedCount) of \(inventory.items.count) selected"
        case .all: return "All Selected"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                master.frame(width: 28, height: 28).padding(.leading, CaptureReviewPresentation.hierarchyStep)
                DisclosureGroup(isExpanded: expansion ?? $expanded) { EmptyView() } label: {
                    CaptureRowColumns(
                        title: SelectionCategoryTitle(id: CaptureHierarchy.secureTransferID, title: "SSH Keys", symbol: "lock.shield", flow: .capture,
                            toggle: { (expansion ?? $expanded).wrappedValue.toggle() }),
                        status: CaptureGroupStatus(summary: selectionStatus))
                }.disclosureGroupStyle(SelectionCategoryDisclosureStyle())
                    .accessibilityIdentifier("capture.disclosure.SSH Keys")
            }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
            if expansion?.wrappedValue ?? expanded {
                VStack(alignment: .leading, spacing: 0) {
                    Text(inventory.status == "observation_error" ? "SSH identity candidates could not be read. Scan again before selecting identities."
                        : inventory.items.isEmpty ? "No eligible SSH identity pairs found. Add an identity to include it."
                        : "Select SSH identities to encrypt separately.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, CaptureReviewPresentation.hierarchyStep * 2).padding(.bottom, 8)
                    if let addIdentity {
                        HStack {
                            Button("Add SSH Identity…", action: addIdentity).disabled(!editable)
                                .accessibilityIdentifier("capture.addSSHIdentity")
                            if checkingIdentity {
                                Text("Checking…").font(.caption).foregroundStyle(.secondary)
                                Button("Cancel", action: cancelIdentity)
                            }
                        }.padding(.leading, CaptureReviewPresentation.hierarchyStep * 2).padding(.bottom, 8)
                    }
                    if let identityError {
                        Text(identityError).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, CaptureReviewPresentation.hierarchyStep * 2).padding(.bottom, 8)
                    }
                    if !manualIDs.isEmpty {
                        Text("Default destination: ~/.ssh. Rebuild supports custom destinations and explicitly approved IdentityFile corrections.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, CaptureReviewPresentation.hierarchyStep * 2).padding(.bottom, 8)
                    }
                    ForEach(inventory.items) { identity in
                        HStack(alignment: .top, spacing: 8) {
                            NativeSelectionCheckbox("", state: selected.contains(identity.id) ? .all : .none,
                                accessibilityTitle: "Include SSH identity " + identity.label) { select(identity.id, $0) }
                                .frame(width: 20, height: 28)
                                .disabled(!editable)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(identity.label).font(.callout.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                Text(identity.keyType + (manualIDs.contains(identity.id) ? " · Manually Added" : "")).font(.caption).foregroundStyle(.secondary)
                                Text(identity.fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if manualIDs.contains(identity.id) {
                                Button("Remove") { removeIdentity(identity.id) }.buttonStyle(.link).disabled(!editable)
                                    .accessibilityLabel("Remove manually added SSH identity " + identity.label)
                            }
                        }.padding(.leading, CaptureReviewPresentation.hierarchyStep * 2).padding(.vertical, 2)
                    }
                }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
            }
        }
    }
    @ViewBuilder private var master: some View {
        if !inventory.items.isEmpty {
            NativeSelectionCheckbox("", state: selectionState, accessibilityTitle: "Select SSH Keys", setIncluded: selectAll)
                .disabled(!editable)
        } else { Color.clear.frame(width: 28, height: 28).accessibilityHidden(true) }
    }
}

extension SelectionState {
    var captureTitle: String {
        switch self {
        case .all: "Selected"
        case .mixed: "Partially Selected"
        case .none: "Not Selected"
        }
    }
}

// Review ordering only; the macOS row retains its six independent Core domains.
struct CaptureReviewRow: Identifiable {
    let id: String
    let categories: [CaptureCategory]
    var needsAttention: Bool {
        categories.contains { $0.row.status == "observation_error" || !$0.notices.isEmpty }
    }
    static func project(_ categories: [CaptureCategory]) -> [Self] {
        let order = WorkspacePresentationTaxonomy.Group.allCases.flatMap { group in
            group == .macOSSettings ? ["macos-settings"] : group.domains
        }
        let known = Set(order + CaptureMacOSSettingsGroup.domainIDs)
        var rows = order.compactMap { id -> Self? in
            let members = categories.filter { id == "macos-settings" ? CaptureMacOSSettingsGroup.domainIDs.contains($0.id) : $0.id == id }
            return members.isEmpty ? nil : Self(id: id, categories: members)
        }
        rows += categories.filter { !known.contains($0.id) }.map { Self(id: $0.id, categories: [$0]) }
        return rows
    }
    static func attentionMessage(_ rows: [Self]) -> String? {
        let count = rows.filter(\.needsAttention).count
        guard count > 0 else { return nil }
        return count == 1 ? "1 category needs attention" : "\(count) categories need attention"
    }
}

// Capture retains its metric meanings and attention tones on the shared Status geometry.
struct CaptureMetricCard: View {
    let title: String
    let count: Int
    let symbol: String
    var attention = false
    enum Tone { case blue, amber, neutral }
    static func tone(attention: Bool, count: Int) -> Tone {
        attention ? (count > 0 ? .amber : .neutral) : .blue
    }
    var body: some View {
        let tone = Self.tone(attention: attention, count: count)
        WorkspaceMetricCard(title: title, value: String(count), symbol: symbol,
            tint: tone == .blue ? .blue : tone == .amber ? .orange : .secondary)
    }
}

struct CaptureReviewMetrics: View {
    let summary: CaptureSummaryPresentation
    var body: some View {
        if summary.domainCount > 0 || summary.attentionCount > 0 || summary.secureIdentityCount > 0 {
            WorkspaceThreeMetrics { cards }
        }
    }
    @ViewBuilder private var cards: some View {
        if summary.domainCount > 0 {
            WorkspaceMetricCard(title: "\(summary.domainCount) Selected Domains", value: nil, symbol: "square.stack", tint: .blue,
                explanation: "\(summary.itemCount) Selected Items")
        }
        if summary.secureIdentityCount > 0 {
            WorkspaceMetricCard(title: "\(summary.secureIdentityCount) Selected SSH \(summary.secureIdentityCount == 1 ? "Identity" : "Identities")",
                value: nil, symbol: "lock.shield", tint: .blue, explanation: "Encrypted during saving")
        }
        if summary.attentionCount > 0 {
            CaptureMetricCard(title: "Needs Attention", count: summary.attentionCount, symbol: "exclamationmark.triangle", attention: true)
        }
    }
}

// Presentation partition only; neither selection nor prepared evidence is modified.
struct CaptureConfirmationContents {
    let ordinary: [TaskItemPresentation]
    let itemProblems: [TaskItemPresentation]
    let categoryProblems: [TaskItemPresentation]
    let explanations: [TaskItemPresentation]
    var problems: [TaskItemPresentation] { itemProblems + categoryProblems }
    init(_ items: [TaskItemPresentation]) {
        func needsAttention(_ item: TaskItemPresentation) -> Bool {
            ![.planned, .completed].contains(item.state) || item.item.requiresAttention || item.item.reason != nil || item.diagnostic != nil
        }
        ordinary = items.filter { $0.captureRole != .wholeCategory && !needsAttention($0) }
        explanations = items.filter { ($0.captureRole == .wholeCategory || $0.captureRole == .configuration) && !needsAttention($0) }
        var seen = Set<String>()
        let candidates = items.filter(needsAttention)
        // Prefer the item representation only when both carry the same structured fact identity.
        let ordered = candidates.filter { $0.captureRole != .categoryWarning }
            + candidates.filter { $0.captureRole == .categoryWarning }
        let unique = ordered.filter { item in
            guard !item.item.id.isEmpty else { return true }
            let identity = [item.item.id, item.item.title, item.item.action, item.item.reason ?? "",
                            item.item.status.rawValue, item.state.rawValue,
                            item.diagnostic?.technicalDescription ?? ""].joined(separator: "\u{0}")
            return seen.insert(identity).inserted
        }
        itemProblems = unique.filter { $0.captureRole != .categoryWarning }
        categoryProblems = unique.filter { $0.captureRole == .categoryWarning }
    }
}

struct CaptureCompactLabel: View {
    let title: String
    var body: some View {
        Text(title).font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
    }
}

@MainActor final class ScriptPathHover: ObservableObject {
    @Published private(set) var visible = false
    private var pending: Task<Void, Never>?
    func setHovered(_ hovering: Bool) {
        pending?.cancel(); pending = nil; visible = false
        guard hovering else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.visible = true
        }
    }
    deinit { pending?.cancel() }
}

// Local help for compact Script chips only; no system tooltip preference changes.
private struct ScriptPathHelp: ViewModifier {
    let path: String?
    let label: String
    @StateObject private var hover = ScriptPathHover()
    func body(content: Content) -> some View {
        if let path, !path.isEmpty, path != label {
            content.accessibilityHint(path)
                .onHover(perform: hover.setHovered)
                .onDisappear { hover.setHovered(false) }
                .overlay(alignment: .topLeading) {
                    if hover.visible {
                        Text(path).font(.caption).foregroundStyle(.primary)
                            .padding(6).frame(maxWidth: 420, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                            .shadow(radius: 3, y: 1)
                            .alignmentGuide(.top) { $0[.bottom] + 6 }
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.zIndex(hover.visible ? 1 : 0)
        } else { content }
    }
}

struct CaptureIncludedSettingsList: View {
    let labels: [String]
    var helpLabels: [String: String] = [:]
    var body: some View {
        SettingsFlowLayout {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                CaptureCompactLabel(title: label).modifier(ScriptPathHelp(path: helpLabels[label], label: label))
            }
        }.padding(.leading, 36).padding(.vertical, 8)
    }
}

struct CaptureConfirmationItems: View {
    let domain: TaskDomainPresentation
    var body: some View {
        let contents = CaptureConfirmationContents(domain.items)
        VStack(alignment: .leading, spacing: 10) {
            SettingsFlowLayout {
                ForEach(contents.ordinary) { item in
                    CaptureCompactLabel(title: item.item.title).modifier(ScriptPathHelp(path: item.item.pathHelp, label: item.item.title))
                }
            }
            ForEach(contents.explanations) { item in
                Text(item.item.action).font(.callout).foregroundStyle(.secondary)
            }
            if !contents.problems.isEmpty {
                ForEach(contents.problems) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        if item.captureRole != .categoryWarning && item.captureRole != .wholeCategory {
                            Text(item.item.title).font(.callout.weight(.medium))
                        }
                        if !item.item.action.isEmpty {
                            Text(item.item.action).font(.callout).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 3)
                }
            }
        }.padding(.leading, 36).padding(.vertical, 8)
    }
}

// Publication is validated by CaptureModel before this presentation is available.
// Retain distinct structured issues; repeated event evidence is not another issue.
struct CaptureResultPresentation {
    let destination: URL
    let scope: String
    let attention: [DisplayCategory]
    private let shellObservation: CoreCaptureShellObservation?
    private let savedAliasCount: Int
    private let savedDefinitionCount: Int
    private let definitionCoverage: Bool
    var affectedCount: Int { attention.count }
    var attentionSummary: String { "\(affectedCount) affected \(affectedCount == 1 ? "category" : "categories")" }
    var resultHierarchy: (roots: [TaskDomainPresentation], children: [String: [TaskDomainPresentation]], explanations: [String: String]) {
        var children: [String: [TaskDomainPresentation]] = [:]
        var explanations: [String: String] = [:]
        func domain(_ category: DisplayCategory) -> TaskDomainPresentation {
            let items = category.items.map { item in
                let id = category.id + ":" + item.id + ":" + item.status.rawValue + ":" + (item.reason ?? "")
                explanations[id] = category.id == "shell-zsh" && savedDefinitionCount > 0 && item.reason == "source_partial" && item.status != .unverified
                    ? shellObservation?.coverageMessage(aliasCount: savedAliasCount, saved: true) ?? Self.explanation(item, domain: category.id)
                    : Self.explanation(item, domain: category.id)
                let title: String
                if item.reason == "source_partial" {
                    title = category.id == "shell-zsh" ? ShellCommandPresentation.coverageTitle : "Category coverage"
                } else if item.status == .unverified { title = "Capture evidence" }
                else if item.title == "Needs Attention" {
                    title = item.reason == "observation_failed" ? "Category observation" : item.reason == "tool_unavailable" ? "Required tool" : "Capture details"
                } else { title = item.title }
                return TaskItemPresentation(id: id,
                    item: DisplayItem(id: item.id, title: title, status: item.status, action: "", reason: item.reason),
                    state: .attention, captureRole: .categoryWarning, resultLabels: ["Needs Attention"],
                    sourceDomain: category.id, sourceItemID: id)
            }
            return TaskDomainPresentation(id: category.id, title: category.title, symbol: category.symbol, items: items)
        }
        func parent(_ id: String, _ title: String, _ symbol: String, _ rows: [TaskDomainPresentation]) -> TaskDomainPresentation {
            children[id] = rows
            return TaskDomainPresentation(id: id, title: title, symbol: symbol, items: rows.flatMap(\.items))
        }
        let roots = EnvironmentStatusSection.project(attention).flatMap(\.entries).map { entry in
            guard !entry.children.isEmpty else { return domain(entry.category) }
            // Broad Shell evidence belongs at the Shell header unless the warning concerns saved definitions.
            if entry.id == DeveloperSelectionGroup.shell.id, let shell = entry.children.first,
               !definitionCoverage || !shell.items.allSatisfy({ $0.reason == "source_partial" }) {
                return TaskDomainPresentation(id: entry.id, title: entry.category.title, symbol: entry.category.symbol,
                    items: domain(shell).items)
            }
            let rows = entry.children.map { category -> TaskDomainPresentation in
                let leaf = domain(category)
                guard category.id == "shell-zsh" else { return leaf }
                return parent(ShellCommandPresentation.commandsID, "Custom Commands", "terminal", [leaf])
            }
            return parent(entry.id, entry.category.title, entry.category.symbol, rows)
        }
        return (roots, children, explanations)
    }
    init(publication: CoreCapturePublication, notices: [DisplayCategory], secureIdentityCount: Int = 0,
         shellObservation: CoreCaptureShellObservation? = nil, savedAliasCount: Int = 0) {
        self.shellObservation = shellObservation
        self.savedAliasCount = savedAliasCount
        let groups = publication.bundle.shellFunctionalCounts
        savedDefinitionCount = groups?["aliases_functions"] ?? savedAliasCount
        definitionCoverage = savedDefinitionCount > 0 && (shellObservation?.onlyDefinitionLimitations == true ||
            savedDefinitionCount == publication.bundle.selectedItemCounts["shell-zsh"])
        destination = URL(fileURLWithPath: publication.destination)
        let domains = publication.bundle.functionalDomainCount
        let items = publication.bundle.capturedItemCount
        scope = "\(domains) \(domains == 1 ? "domain" : "domains") · \(items) \(items == 1 ? "item" : "items") saved"
            + (publication.bundle.secureComponent ? " · \(secureIdentityCount) SSH \(secureIdentityCount == 1 ? "identity" : "identities") encrypted" : "")
        var grouped: [DisplayCategory] = []
        for notice in notices where publication.bundle.capturedDomains.contains(notice.id) {
            let index = grouped.firstIndex { $0.id == notice.id }
            var issues = index.map { grouped[$0].items } ?? []
            for item in notice.items where item.requiresAttention && !issues.contains(where: {
                $0.id == item.id && $0.status == item.status && $0.reason == item.reason
            }) { issues.append(item) }
            guard !issues.isEmpty else { continue }
            let category = DisplayCategory(id: notice.id, title: CaptureCategory.title(for: notice.id), symbol: notice.symbol, items: issues)
            if let index { grouped[index] = category } else { grouped.append(category) }
        }
        attention = grouped
    }
    static func explanation(_ item: DisplayItem, domain: String? = nil) -> String {
        // Event reasons stay in the log; never expose raw diagnostic content.
        if item.status == .unverified { return "The selected category's capture details could not be confirmed." }
        return switch item.reason {
        case "source_partial": domain == "shell-zsh"
            ? "Shell coverage is incomplete. Supported state was saved; some Shell configuration or dependencies remain outside the saved scope."
            : "Saved supported state may be incomplete in this category."
        case "tool_unavailable": "A required tool was unavailable for part of this category."
        case "observation_failed": "Some selected state could not be read."
        default: "Some selected state may be unavailable in this saved category."
        }
    }
}

struct CaptureOutcomeCard: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    var body: some View {
        HStack(spacing: 12) {
            WorkspaceCircleIcon(symbol: symbol, tint: tint, size: 44)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
    }
}

struct CaptureResultOutcomes: View {
    let result: CaptureResultPresentation
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { cards.frame(minWidth: 280) }
            VStack(spacing: 12) { cards }
        }
    }
    @ViewBuilder private var cards: some View {
        CaptureOutcomeCard(title: "Save Complete", detail: result.scope, symbol: "checkmark", tint: .green)
            .accessibilityIdentifier("capture.result.completion")
        if !result.attention.isEmpty {
            CaptureOutcomeCard(title: "Needs Attention", detail: result.attentionSummary,
                symbol: "exclamationmark.triangle", tint: .orange)
                .accessibilityIdentifier("capture.result.attention")
        }
    }
}

struct CaptureResultContent: View {
    let result: CaptureResultPresentation
    var expansion: Binding<Set<String>>? = nil
    @CapturePresentationState private var expanded: Set<String> = []
    private var treeExpansion: Binding<Set<String>> { expansion ?? $expanded }
    var body: some View {
        let hierarchy = result.resultHierarchy
        WorkflowList {
            CaptureResultOutcomes(result: result)
            CaptureBundleLocationView(destination: result.destination, showsReveal: true)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            if !hierarchy.roots.isEmpty {
                VStack(spacing: 0) {
                    ForEach(hierarchy.roots) { domain in
                        RestoreFinalDomain(domain: domain, expansion: WorkflowExpansion.binding(domain.id, in: treeExpansion),
                            treeExpansion: treeExpansion, childrenByID: hierarchy.children, itemExplanations: hierarchy.explanations,
                            hierarchyStep: CaptureReviewPresentation.hierarchyStep)
                        if domain.id != hierarchy.roots.last?.id { Divider() }
                    }
                }.modifier(WorkspaceCardSurface())
                    .environment(\.restoreTrailingSamples, RestoreTrailingSample.result(hierarchy.roots + hierarchy.children.values.flatMap { $0 }, appStore: nil))
                    .accessibilityIdentifier("capture.result.affected-categories")
            }
        }
    }
}

// Wording only; the failure, stale-plan guards and publication evidence remain Model-owned.
extension CaptureFailure {
    var isOutdatedPreparation: Bool {
        self == .runtime(.coreFailure("stale_prepared_capture"))
    }
    var presentationTitle: String {
        isOutdatedPreparation ? "A New Scan Is Required" : "Needs Attention"
    }
    var presentationMessage: String { message }
}

extension CapturePublicationEvidence {
    var outcomeMessage: String {
        switch self {
        case .notOccurred: "Your environment was not saved."
        case .occurred: "Your environment was saved. Check the file before using it or saving again."
        case .unknown: "Macseed could not confirm whether your environment was saved. Check the destination before saving again."
        }
    }
    var requiresInspection: Bool { self != .notOccurred }
}

struct CaptureSettingsSubcategoryView: View {
    @ObservedObject var model: CaptureModel
    let category: CaptureCategory
    var editable = true
    var expansion: Binding<Bool>? = nil
    @CapturePresentationState<Bool> private var expanded = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if editable && category.selectable {
                NativeSelectionCheckbox("", state: model.selectionState(category), accessibilityTitle: "Select " + category.title) {
                    model.selectCategory(category.id, included: $0)
                }.frame(width: 28, height: 48).padding(.leading, CaptureReviewPresentation.hierarchyStep)
            } else if editable {
                Color.clear.frame(width: 28, height: 48).padding(.leading, CaptureReviewPresentation.hierarchyStep).accessibilityHidden(true)
            }
            if editable { disclosure.disclosureGroupStyle(SelectionCategoryDisclosureStyle()) }
            else { disclosure.disclosureGroupStyle(TaskDisclosureStyle()) }
        }
    }
    private var disclosure: some View {
        DisclosureGroup(isExpanded: expansion ?? $expanded) {
                VStack(alignment: .leading, spacing: 0) {
                    if !category.selectable {
                        CaptureNoticeDetails(items: category.display.items)
                    } else if let labels = CaptureSettingsPresentation.labels([category.row])[category.id], !labels.isEmpty {
                        CaptureIncludedSettingsList(labels: labels)
                    }
                    CaptureNoticeDetails(items: category.notices)
                }
            } label: {
                CaptureRowColumns(title: title, status: status)
        }
    }
    @ViewBuilder private var title: some View {
        if editable {
            SelectionCategoryTitle(id: category.id, title: category.title, symbol: category.symbol, flow: .capture,
                toggle: { (expansion ?? $expanded).wrappedValue.toggle() })
        } else { WorkspaceCategoryTitle(id: category.id, title: category.title, fallbackSymbol: category.symbol) }
    }
    private var status: some View {
        Group {
            if !category.selectable {
                CaptureStatusText(title: category.headerSummary, state: category.row.status == "observation_error" ? .attention : .skipped)
            } else if model.selectionState(category) != .none && !category.notices.isEmpty { CaptureStatusText(title: "Needs Attention", state: .attention) }
            else if !editable || (category.itemSelectable && model.selectionState(category) != .none) {
                CaptureStatusText(title: CaptureReviewPresentation.selectionLabel(category, model: model))
            } else { Color.clear.frame(height: 1).accessibilityHidden(true) }
        }.frame(width: TaskRowLayout.statusWidth, alignment: .leading)
    }
}

// Presentation partition uses existing domain-prefixed Capture item IDs unchanged.
enum CaptureSettingsPresentation {
    static func children(_ domains: [TaskDomainPresentation]) -> [TaskDomainPresentation] {
        let items = domains.first { $0.id == "macos-settings" }?.items ?? []
        return CaptureMacOSSettingsGroup.domainIDs.compactMap { id in
            let members = items.filter { $0.id.hasPrefix(id + ":") }
            return members.isEmpty ? nil : TaskDomainPresentation(id: id, title: CaptureCategory.title(for: id),
                symbol: WorkspaceCategoryStyle.symbol(id), items: members)
        }
    }
    static func labels(_ inventory: [CoreCaptureInventoryRow]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: inventory.filter { CaptureMacOSSettingsGroup.domainIDs.contains($0.domain) }
            .map { ($0.domain, ($0.includedSettings ?? []).map(\.label)) })
    }
}
