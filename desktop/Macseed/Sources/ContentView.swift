import SwiftUI
import AppKit

// Approved Desktop taxonomy, adopted by Capture. Restore/Status still use
// WorkspaceCategoryStyle below until their selection/lifecycle slices are ready.
// Classify original Core domain rows before workflow-specific macOS aggregation.
// These display groups own no eligibility, selection, counts or protocol fields.
enum WorkspacePresentationTaxonomy {
    enum Section: String, CaseIterable, Identifiable {
        case applicationsTools, macOSSettings, applicationExtras, advanced, otherFindings
        var id: String { "presentation.section." + rawValue }
        var title: String {
            switch self {
            case .applicationsTools: "Applications & Tools"
            case .macOSSettings: "macOS Settings"
            case .applicationExtras: "Application Extras"
            case .advanced: "For Experienced Users"
            case .otherFindings: "Other Findings"
            }
        }
    }
    enum Group: String, CaseIterable, Identifiable {
        case applicationsTools, macOSSettings, vscode, advanced, otherFindings
        var id: String { "presentation.group." + rawValue }
        var section: Section {
            switch self {
            case .applicationsTools: .applicationsTools
            case .macOSSettings: .macOSSettings
            case .vscode: .applicationExtras
            case .advanced: .advanced
            case .otherFindings: .otherFindings
            }
        }
        var title: String { self == .vscode ? "VS Code" : section.title }
        var domains: [String] {
            switch self {
            case .applicationsTools: ["app-store", "homebrew-casks", "homebrew-packages"]
            case .macOSSettings: CaptureMacOSSettingsGroup.domainIDs
            case .vscode: ["vscode-extensions", "vscode-settings"]
            case .advanced: ["git-configuration", "git-repositories", "workspace-folders",
                             "ssh-configuration", "shell-zsh", "vscode-workspaces"]
            case .otherFindings: []
            }
        }
    }
    struct Projection<Row> {
        let group: Group
        let rows: [Row]
    }
    static func group(for domain: String) -> Group {
        Group.allCases.first { $0.domains.contains(domain) } ?? .otherFindings
    }
    static func project<Row: Identifiable>(_ domains: [Row]) -> [Projection<Row>] where Row.ID == String {
        Group.allCases.compactMap { group in
            let members = group == .otherFindings
                ? domains.filter { Self.group(for: $0.id) == .otherFindings }
                : group.domains.flatMap { id in domains.filter { $0.id == id } }
            // Keep the original rows, including unknown/unavailable evidence.
            // Parent sections carry no copies of these requirements.
            return members.isEmpty ? nil : Projection(group: group, rows: members)
        }
    }
}

// Visual vocabulary copied from the approved Environment Status presentation.
// Domain identity, selection and execution order remain with their existing owners.
enum WorkspaceCategoryStyle {
    static let groups: [(String, [String])] = [
        ("Applications & Tools", ["homebrew-casks", "app-store", "homebrew-packages", "vscode-extensions"]),
        ("Settings", ["macos-settings", "macOS Settings", "macos-finder", "macos-dock", "macos-windows", "macos-keyboard", "macos-trackpad", "macos-screenshots", "vscode-settings"]),
        ("Git", ["git-configuration"]), ("SSH Configuration", ["ssh-configuration"]),
        ("Workspace", ["workspace-folders", "git-repositories", "vscode-workspaces"]), ("Shell", ["shell-zsh"])]
    static func tint(_ id: String?, scheme: ColorScheme) -> Color {
        id.flatMap(DeveloperSelectionGroup.categoryGroup(for:)) == nil ? .blue : DeveloperSelectionGroup.accent(scheme)
    }
    static func symbol(_ id: String, fallback: String = "folder") -> String {
        let symbols = ["homebrew-casks": "app", "app-store": "app", "homebrew-packages": "shippingbox",
            "vscode-extensions": "puzzlepiece.extension", "vscode-settings": "slider.horizontal.3",
            "git-configuration": "gearshape", "ssh-configuration": "key", "workspace-folders": "folder",
            "git-repositories": "folder", "vscode-workspaces": "folder", "shell-zsh": "terminal", "macos-settings": "slider.horizontal.3", "macOS Settings": "slider.horizontal.3",
            "macos-finder": "finder", "macos-dock": "dock.rectangle", "macos-windows": "macwindow",
            "macos-keyboard": "keyboard", "macos-trackpad": "hand.draw", "macos-screenshots": "camera"]
        return symbols[id] ?? fallback
    }
    static func sections<T: Identifiable>(_ rows: [T]) -> [(title: String, rows: [T])] where T.ID == String {
        let known = Set(groups.flatMap { $0.1 })
        var result = groups.compactMap { title, ids -> (title: String, rows: [T])? in
            let members = ids.compactMap { id in rows.first { $0.id == id } }
            return members.isEmpty ? nil : (title, members)
        }
        let other = rows.filter { !known.contains($0.id) }
        if !other.isEmpty { result.append(("Other Findings", other)) }
        return result
    }
}

struct WorkspaceSectionHeader: View {
    let title: String
    var prominent = false
    static func row<Heading: View>(controls: AnyView?, @ViewBuilder heading: () -> Heading) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            heading()
            if let controls { controls.padding(.trailing, 42) }
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: prominent ? 15 : 13, weight: .semibold)).foregroundStyle(Color(nsColor: .labelColor))
                .layoutPriority(prominent ? 1 : 0)
            Rectangle().fill(Color.primary.opacity(0.22)).frame(height: 1.5)
        }.padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }
}

struct WorkspaceCategoryIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let symbol: String
    var domainID: String? = nil
    var body: some View {
        Image(systemName: symbol).fontWeight(.semibold)
            .foregroundStyle(WorkspaceCategoryStyle.tint(domainID, scheme: colorScheme))
            .frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true)
    }
}

struct WorkspaceCategoryTitle: View {
    let id: String
    let title: String
    let fallbackSymbol: String
    var developerGroup: DeveloperSelectionGroup? = nil
    var usesProvidedTitle = false
    var body: some View {
        HStack(spacing: 12) {
            WorkspaceCategoryIcon(symbol: WorkspaceCategoryStyle.symbol(id, fallback: fallbackSymbol), domainID: id)
            Text(usesProvidedTitle ? title : DeveloperSelectionGroup.label(id, fallback: title, parent: developerGroup)).font(.body.weight(.medium))
        }
    }
}

struct WorkspaceMetricCard: View {
    let title: String
    let value: String?
    let symbol: String
    let tint: Color
    var explanation: String? = nil
    var body: some View {
        HStack(spacing: 12) {
            WorkspaceCircleIcon(symbol: symbol, tint: tint, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                if let value { Text(value).font(.title2.weight(.semibold)).monospacedDigit() }
                Text(title).font(.callout.weight(.semibold))
                if let explanation {
                    Text(explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value ?? explanation ?? "")
    }
}

struct WorkspaceThreeMetrics<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { content().frame(minWidth: 220).frame(height: 80) }
            VStack(spacing: 10) { content().frame(height: 80) }
        }
    }
}

struct WorkspaceFooterPadding: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, WorkspaceGeometry.margin).padding(.vertical, 12)
    }
}

// Select the standard property wrapper explicitly: the current CLT SDK also
// exports a State macro whose plugin is available only with full Xcode.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct InsetSidebarSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(10)
    }
}

struct WorkspaceHeader: View {
    let title: String
    let subtitle: String
    var symbol: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let symbol {
                Label { Text(title) } icon: {
                    Image(systemName: symbol).foregroundStyle(ProductTask.allCases.first(where: { $0.symbol == symbol }).map(WorkspaceIdentity.tint) ?? .secondary)
                }.font(.largeTitle.weight(.semibold))
            } else {
                Text(title).font(.largeTitle.weight(.semibold))
            }
            Text(subtitle).font(.title3).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

struct ContentView: View {
    @ObservedObject var runtime = CoreRuntime.shared
    #if DEBUG
    @StateObject private var session = DemoSession()
    private let designPreview = CommandLine.arguments.contains("--design-preview")
    @ViewBuilder var body: some View {
        if designPreview { DemoWorkspace(session: session) }
        else { ProductionWorkspace(runtime: runtime) }
    }
    #else
    var body: some View { ProductionWorkspace(runtime: runtime) }
    #endif
}

// One geometry policy for every production workspace; widths come from the window.
enum WorkspaceGeometry {
    static let margin: CGFloat = 28
    static let cardBreakpoint: CGFloat = 900
}

struct WorkspaceContentGeometry: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(WorkspaceGeometry.margin).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkspaceCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
    }
}

// Explicit single/three-column modes, independent of intrinsic text measurements.
struct WorkspaceActionLayout: Layout {
    static func columns(_ width: CGFloat) -> Int { width >= 660 ? 3 : 1 }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? WorkspaceGeometry.cardBreakpoint
        let columns = Self.columns(width)
        let itemWidth = (width - CGFloat(columns - 1) * 16) / CGFloat(columns)
        let height = subviews.map { $0.sizeThatFits(.init(width: itemWidth, height: nil)).height }.max() ?? 0
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: CGFloat(rows) * height + CGFloat(max(0, rows - 1)) * 16)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.columns(bounds.width)
        let width = (bounds.width - CGFloat(columns - 1) * 16) / CGFloat(columns)
        let height = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }.max() ?? 0
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index % columns) * (width + 16), y: bounds.minY + CGFloat(index / columns) * (height + 16)),
                       anchor: .topLeading, proposal: .init(width: width, height: height))
        }
    }
}

struct TaskHome: View {
    let select: (ProductTask) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            MacseedHomeHero()
            WorkspaceActionLayout {
                ForEach(ProductTask.allCases) { task in
                    Button { select(task) } label: {
                        WorkspaceActionCard(task: task, vertical: true)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(task.title + ". " + task.subtitle)
                }
            }
        }.frame(maxWidth: 1080).frame(maxWidth: .infinity, alignment: .center)
    }
}

// Native tinted icon and action-card primitives; Capture/Restore opt in separately.
struct WorkspaceCircleIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 52
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(tint).frame(width: size, height: size)
            .background(tint.opacity(0.12), in: Circle()).accessibilityHidden(true)
    }
}

enum WorkspaceIdentity {
    static func tint(_ task: ProductTask) -> Color {
        switch task { case .capture: .blue; case .restore: .green; case .status: .purple }
    }
}

struct WorkspacePrimaryActionCard<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let message: String
    let notice: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            WorkspaceCircleIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary)
                Text(notice).font(.callout).foregroundStyle(.secondary)
                content
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).modifier(WorkspaceCardSurface())
    }
}

struct WorkspaceActionCard: View {
    let task: ProductTask
    let vertical: Bool
    private var tint: Color { WorkspaceIdentity.tint(task) }
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: task.symbol).font(.system(size: 46, weight: .medium))
                .foregroundStyle(tint).frame(width: 90, height: 90)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .accessibilityHidden(true)
            Text(task.title).font(.title3.weight(.semibold))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 42, alignment: .top)
            description.multilineTextAlignment(.center).frame(minHeight: 56, alignment: .top)
            Spacer(minLength: 0)
            affordance
        }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    private var description: some View {
        Text(task.subtitle).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .center)
    }
    private var affordance: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.blue)
            .frame(width: 26, height: 26).background(Color.blue.opacity(0.06), in: Circle()).accessibilityHidden(true)
    }
}

struct WorkspaceResultHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    @ViewBuilder var actions: Actions
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { heading; Spacer(); actions }
            VStack(alignment: .leading, spacing: 12) { heading; actions }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
    }
    private var heading: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct StatusLabel: View {
    let status: DisplayStatus
    var body: some View {
        Label(status.rawValue, systemImage: status.symbol)
            .font(.callout)
            .foregroundStyle([DisplayStatus.attention, .missing, .different, .unverified, .unresolved].contains(status) ? Color.orange : Color.secondary)
    }
}

struct ItemDetails: View {
    let items: [DisplayItem]
    var compactAttention = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(items) { item in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                        Text(item.action).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if compactAttention && item.status == .attention && !item.action.isEmpty {
                        StatusLabel(status: item.status).labelStyle(.iconOnly)
                    } else { StatusLabel(status: item.status) }
                }
            }
        }.padding(.vertical, 8)
    }
}

// A real AppKit checkbox supplies native mixed state and one non-overlapping
// hit target including its label. It never owns the disclosure gesture.
struct NativeSelectionCheckbox: NSViewRepresentable {
    let title: String
    let state: SelectionState
    let accessibilityTitle: String
    let helpText: String?
    let mixedSelectsAll: Bool
    let setIncluded: (Bool) -> Void

    init(_ title: String, state: SelectionState, accessibilityTitle: String? = nil, helpText: String? = nil, mixedSelectsAll: Bool = true, setIncluded: @escaping (Bool) -> Void) {
        self.title = title
        self.state = state
        self.accessibilityTitle = accessibilityTitle ?? title
        self.helpText = helpText
        self.mixedSelectsAll = mixedSelectsAll
        self.setIncluded = setIncluded
    }
    init(_ title: String, isOn: Binding<Bool>, accessibilityTitle: String? = nil, helpText: String? = nil) {
        self.init(title, state: isOn.wrappedValue ? .all : .none, accessibilityTitle: accessibilityTitle, helpText: helpText,
                  setIncluded: { isOn.wrappedValue = $0 })
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSButton {
        makeButton(coordinator: context.coordinator)
    }
    func makeButton(coordinator: Coordinator) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: coordinator,
                              action: #selector(Coordinator.toggle(_:)))
        button.allowsMixedState = true
        button.state = state == .mixed ? .mixed : (state == .all ? .on : .off)
        button.setAccessibilityLabel(accessibilityTitle)
        button.toolTip = helpText
        button.setAccessibilityHelp(helpText)
        button.alignment = .left
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.control = self
        button.title = title
        button.state = state == .mixed ? .mixed : (state == .all ? .on : .off)
        button.setAccessibilityLabel(accessibilityTitle)
        button.toolTip = helpText
        button.setAccessibilityHelp(helpText)
    }
    final class Coordinator: NSObject {
        var control: NativeSelectionCheckbox
        init(_ control: NativeSelectionCheckbox) { self.control = control }
        @objc func toggle(_ sender: NSButton) {
            // Consent-bearing parents can clear a mixed selection in one click.
            // Use the model state, independently of AppKit's three-state cycle.
            control.setIncluded(control.state == .none || (control.state == .mixed && control.mixedSelectsAll))
        }
    }
}

struct HeaderDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    configuration.label
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content.padding(.leading, 20) }
        }
    }
}

// Shared horizontal grid for selectable Capture children and their read-only text.
enum CaptureChildRowGrid {
    static let leadingInset: CGFloat = 24
    static let titleInset: CGFloat = 20
}

struct CategoryRow: View {
    let category: DisplayCategory
    var selected: Binding<Bool>?
    var captureState: SelectionState? = nil
    var selectCategory: ((Bool) -> Void)? = nil
    var itemSelected: ((String) -> Bool)? = nil
    var selectItem: ((String, Bool) -> Void)? = nil
    var headerSummary: String? = nil
    var categoryDetails: [DisplayItem] = []
    @ViewState<Bool> private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if let captureState, let selectCategory {
                    NativeSelectionCheckbox("", state: captureState, accessibilityTitle: "Select " + category.title, setIncluded: selectCategory)
                        .frame(width: 28, height: 28)
                        .accessibilityLabel("Select " + category.title)
                } else if let selected {
                    NativeSelectionCheckbox("", isOn: selected, accessibilityTitle: "Select " + category.title)
                        .frame(width: 28, height: 28)
                        .accessibilityLabel("Select " + category.title)
                }
                DisclosureGroup(isExpanded: $expanded) { EmptyView() } label: {
                    HStack {
                        WorkspaceCategoryTitle(id: category.id, title: category.title, fallbackSymbol: category.symbol)
                        Spacer()
                        Text(headerSummary ?? "\(category.items.count) \(category.items.count == 1 ? "item" : "items")")
                            .font(.callout).foregroundStyle(.secondary)
                        if category.hasAttention || categoryDetails.contains(where: \.requiresAttention) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Needs Attention")
                                .help("Needs Attention")
                        }
                    }
                }
                .disclosureGroupStyle(HeaderDisclosureStyle())
            }
            if expanded {
                if let itemSelected, let selectItem {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(category.items) { item in
                            NativeSelectionCheckbox(item.title, isOn: Binding(
                                get: { itemSelected(item.id) },
                                set: { selectItem(item.id, $0) }))
                                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        }
                    }
                    .padding(.leading, CaptureChildRowGrid.leadingInset).padding(.vertical, 8)
                } else { ItemDetails(items: category.items).padding(.leading, 24) }
                if !categoryDetails.isEmpty { ItemDetails(items: categoryDetails).padding(.leading, 24) }
            }
        }
        .padding(.vertical, 7)
    }
}

struct ResultSummary: View {
    let result: DisplayResult
    @ViewState<Bool> private var detailsExpanded: Bool
    init(result: DisplayResult) {
        self.result = result
        _detailsExpanded = ViewState(initialValue: result.detailsInitiallyExpanded)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(result.title).font(.title2.weight(.semibold))
            Text(result.message).foregroundStyle(.secondary)
            if let ready = result.readyCount { Text("\(ready) items are ready.") }
            if let attention = result.attentionCount, attention > 0 {
                Label("\(attention) \(attention == 1 ? "item needs" : "items need") attention.", systemImage: "exclamationmark.triangle")
            }
            if !result.attentionDetails.isEmpty {
                ItemDetails(items: result.attentionDetails)
            }
            DisclosureGroup("View Details", isExpanded: $detailsExpanded) {
                ItemDetails(items: result.details)
            }.disclosureGroupStyle(HeaderDisclosureStyle())
        }
    }
}

#if DEBUG
struct DemoWorkspace: View {
    @ObservedObject var session: DemoSession
    @ViewState<Bool> private var stopConfirmation = false
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: Binding<String?>(
                    get: { session.task?.rawValue ?? "All Tasks" },
                    set: { selection in
                        guard let selection else { return }
                        if selection == "All Tasks" { session.navigate(nil) }
                        else if let task = ProductTask(rawValue: selection) { session.navigate(task) }
                    })) {
                    MacseedSidebarBrand()
                    Label { Text("Home") } icon: { Image(systemName: "house").foregroundStyle(.blue) }.tag("All Tasks")
                    ForEach(ProductTask.allCases) { task in
                        MacseedTaskLabel(task: task).tag(task.rawValue)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Spacer(minLength: 0)
                Divider().padding(.horizontal, 12)
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(16)
            }
            .modifier(InsetSidebarSurface())
            .disabled(session.busy)
            .modifier(MainSidebarLayout())
        } detail: {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let task = session.task {
                            WorkspaceHeader(title: task.title, subtitle: task.subtitle, symbol: task.symbol)
                            switch task {
                            case .capture: CaptureDemoView(session: session)
                            case .restore: RestoreDemoView(session: session, stop: { stopConfirmation = true })
                            case .status: StatusDemoView(session: session)
                            }
                        } else { TaskHome(select: { session.navigate($0) }) }
                    }
                    .padding(28)
                    .frame(maxWidth: 800, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    Label("Design preview · Sample data only", systemImage: "eye")
                    Spacer()
                    Text("No changes to your Mac")
                }
                .font(.caption).foregroundStyle(.secondary).padding(12)
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button { session.goBack() } label: {
                        Label("Back", systemImage: "chevron.backward")
                    }
                    .disabled(!session.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back")
                }
                ToolbarItem {
                    Menu {
                        ForEach(DemoPreset.allCases) { preset in
                            Button(preset.title) { session.load(preset) }
                        }
                    } label: { Label("Demo States", systemImage: "slider.horizontal.3") }
                    .disabled(session.busy)
                    .help("DEBUG-only deterministic design states")
                }
            }
        }
        .sheet(isPresented: $session.secureSheet) {
            SecureDemoSheet {
                session.completeSecureDemo()
            } cancel: {
                session.secureSheet = false
            }
        }
        .alert("Stop rebuilding?", isPresented: $stopConfirmation) {
            Button("Keep Working", role: .cancel) { }
            Button("Stop Rebuild", role: .destructive) { session.stop() }
        } message: {
            Text("Completed changes will remain. Macseed will inspect the current state before you rebuild again.")
        }
    }
}

struct CaptureDemoView: View {
    @ObservedObject var session: DemoSession
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch session.captureState {
            case .idle, .cancelled:
                if session.captureState == .cancelled { Text("Scan cancelled. No target changes occurred.") }
                Text("Choose which supported settings and tools to carry to another Mac.")
                Button("Scan this Mac") { session.scan() }.buttonStyle(.borderedProminent)
            case .scanning:
                ProgressView("Scanning supported environment…")
                Text("Checking applications, settings and workspace.").foregroundStyle(.secondary)
                HStack {
                    Button("Show Sample Scan Results") { session.finishScan() }
                    Button("Cancel", role: .cancel) { session.cancelCapture() }
                }
            case .review:
                HStack {
                    Text("Review and select").font(.title2)
                    Spacer()
                    Button(session.captureBulkState.bulkActionTitle) { session.toggleAllCapture() }
                }
                Text("Ordinary settings are private but unencrypted. Only supported reproducible state is included.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(session.captureCategories) { category in
                    CategoryRow(category: category,
                                captureState: session.captureSelectionState(category),
                                selectCategory: { session.selectCapture(category.id, included: $0) },
                                itemSelected: { session.captureItemSelection.contains($0) },
                                selectItem: { session.selectCaptureItem($0, included: $1) })
                }
                Text("\(session.captureSelection.count) categories · \(session.selectedCaptureItemCount) items selected")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                HStack {
                    Label("SSH Keys", systemImage: "lock.shield").font(.headline)
                    Spacer()
                    Button(session.secureBulkState.bulkActionTitle) { session.toggleAllIdentities() }
                }
                HStack { Text("SSH identities"); Spacer(); Text("\(session.secureIdentityNames.count) available").foregroundStyle(.secondary) }
                Text("Encrypted separately · Optional").font(.callout).foregroundStyle(.secondary)
                ForEach(session.secureIdentityNames, id: \.self) { name in
                    NativeSelectionCheckbox(name, isOn: Binding(
                        get: { session.identitySelection.contains(name) },
                        set: { session.selectIdentity(name, included: $0) }))
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                }
                HStack {
                    Button("Create Bundle") { session.createCapture() }
                        .buttonStyle(.borderedProminent).disabled(!session.canCreate)
                    Button("Cancel") { session.cancelCapture() }
                }
                if !session.canCreate { Text("Choose supported state to capture.").foregroundStyle(.secondary) }
            case .result:
                Label("Bundle Created", systemImage: "checkmark.circle").font(.title2)
                Text("\(session.captureSelection.count) categories, \(session.selectedCaptureItemCount) items and \(session.identitySelection.count) SSH identities selected.")
                Text("Sample result only. No .mbt file was created.").foregroundStyle(.secondary)
                Button("Capture Again") { session.scan() }
            }
        }
    }
}

struct RestoreDemoView: View {
    @ObservedObject var session: DemoSession
    let stop: () -> Void
    @ViewState<Bool> private var instructions = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let previous = session.previousStoppedBundle {
                Label("A previous rebuild of Bundle \(previous) was stopped. This attempt uses a fresh Preview of current state.",
                      systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
            if session.restoreState != .rebuilding {
                HStack {
                    Text("Sample Bundle").font(.headline)
                    Button("Choose Bundle A") { session.chooseBundle("A") }
                    Button("Choose Bundle B") { session.chooseBundle("B") }
                }
            }
            switch session.restoreState {
            case .choose:
                Text("Choose a sample Bundle to review its supported environment. No file is opened or parsed.")
                    .foregroundStyle(.secondary)
            case .review:
                Text("Bundle \(session.bundle ?? "") · Review + Preview").font(.title2)
                HStack {
                    Text("\(session.restoreSelection.count) groups selected").foregroundStyle(.secondary)
                    Spacer()
                    Button(session.restoreBulkState.bulkActionTitle) { session.toggleAllRestore() }
                }
                Text("Choose groups for this rebuild. Expand a group to see changes and already matching items.")
                    .foregroundStyle(.secondary)
                if session.needsHomebrew {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(session.prerequisite.title, systemImage: "exclamationmark.triangle")
                        HStack {
                            Button("How to Resolve") { instructions.toggle() }
                            Button("Check Again") { session.checkAgain() }
                        }
                        if instructions {
                            Text(session.prerequisite.instructions).font(.callout)
                        }
                    }.padding(.vertical, 8)
                }
                ForEach(session.restoreCategories) { category in
                    CategoryRow(category: category, selected: Binding(
                        get: { session.restoreSelection.contains(category.id) },
                        set: { session.selectRestore(category.id, included: $0) }))
                }
                Text("Matching groups need no changes. Conflicts stay visible and are not overwritten.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Rebuild") { session.rebuild() }.buttonStyle(.borderedProminent).disabled(!session.canRebuild)
                    Button("Cancel") { session.cancelRestore() }
                }
                Text("Rebuild confirms this selection and Preview. Nothing is changed in this design preview.")
                    .font(.caption).foregroundStyle(.secondary)
            case .rebuilding:
                ProgressView(session.progress.phase)
                Text(session.progress.subject).font(.headline)
                Text("\(session.progress.processed) sample changes processed").foregroundStyle(.secondary)
                ItemDetails(items: session.progress.categories)
                HStack {
                    Button("Next Sample Event") { session.nextEvent() }
                    Button("Stop Rebuild", role: .destructive, action: stop)
                }
            case .result, .stopped:
                if let result = session.result { ResultSummary(result: result).id(session.revision) }
                Text("Sample result for selected supported state.").font(.caption).foregroundStyle(.secondary)
                Button("Refresh Preview") { session.chooseBundle(session.bundle ?? "A") }
            }
        }
    }
}

struct StatusDemoView: View {
    @ObservedObject var session: DemoSession
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Reference: Sample saved configuration", systemImage: "folder")
            Text("Generated Configuration · No Blueprint · Read-only check").font(.callout).foregroundStyle(.secondary)
            if session.statusState == .choose {
                Text("Check this Mac against the sample saved configuration. This demo uses sample data only.")
                Button("Check This Mac") { session.compare() }.buttonStyle(.borderedProminent)
            } else {
                Text("Needs Attention").font(.title2)
                Text("1 matching · 1 different · 1 unverified")
                Text("The unverified item is not supported.")
                    .foregroundStyle(.secondary)
                ForEach(session.statusCategories) { category in CategoryRow(category: category) }
                Button("Check Again") { session.compare() }
            }
        }
    }
}

struct SecureDemoSheet: View {
    let complete: () -> Void
    let cancel: () -> Void
    @ViewState<String> private var passphrase = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Encrypt SSH identities", systemImage: "lock.shield").font(.title2)
            Text("Design preview: use any sample text, not a real password. No encryption is performed.")
                .foregroundStyle(.secondary)
            SecureField("Sample Bundle passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Sample Bundle encryption passphrase")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { passphrase = ""; cancel() }.keyboardShortcut(.cancelAction)
                Button("Continue") { passphrase = ""; complete() }
                    .buttonStyle(.borderedProminent).disabled(passphrase.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440)
        .onDisappear { passphrase = "" }
    }
}
#endif

// Equal-width semantic cards, with stable two/four-column modes.
struct WorkspaceMetricLayout: Layout {
    static func columns(_ width: CGFloat) -> Int { width >= WorkspaceGeometry.cardBreakpoint ? 4 : 2 }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? WorkspaceGeometry.cardBreakpoint
        let columns = Self.columns(width)
        let itemWidth = (width - CGFloat(columns - 1) * 10) / CGFloat(columns)
        let height = subviews.map { $0.sizeThatFits(.init(width: itemWidth, height: nil)).height }.max() ?? 0
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: CGFloat(rows) * height + CGFloat(max(0, rows - 1)) * 10)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.columns(bounds.width)
        let width = (bounds.width - CGFloat(columns - 1) * 10) / CGFloat(columns)
        let height = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }.max() ?? 0
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index % columns) * (width + 10), y: bounds.minY + CGFloat(index / columns) * (height + 10)),
                       anchor: .topLeading, proposal: .init(width: width, height: height))
        }
    }
}

// Exact presentation labels used by Status's Core-provided setting_labels metadata.
// This is a display-only lookup; unsupported/unknown identities keep their existing title.
enum WorkspaceSettingLabels {
    static let names: [String: String] = [
        "macos-finder:NSGlobalDomain/AppleShowAllExtensions": "Show extensions",
        "macos-finder:com.apple.finder/ShowPathbar": "Show path bar",
        "macos-finder:com.apple.finder/ShowStatusBar": "Show status bar",
        "macos-finder:com.apple.finder/FXPreferredViewStyle": "Default view",
        "macos-finder:com.apple.finder/FXDefaultSearchScope": "Search scope",
        "macos-finder:com.apple.finder/_FXSortFoldersFirst": "Folders first",
        "macos-finder:com.apple.finder/FXRemoveOldTrashItems": "Remove old Trash items",
        "macos-finder:com.apple.finder/AppleShowAllFiles": "Show hidden files",
        "macos-finder:com.apple.finder/NewWindowTarget": "New window location",
        "macos-finder:com.apple.finder/ShowHardDrivesOnDesktop": "Desktop hard drives",
        "macos-finder:com.apple.finder/ShowExternalHardDrivesOnDesktop": "Desktop external drives",
        "macos-finder:com.apple.finder/ShowMountedServersOnDesktop": "Desktop servers",
        "macos-finder:com.apple.finder/FXEnableExtensionChangeWarning": "Extension change warning",
        "macos-dock:com.apple.dock/autohide": "Auto-hide",
        "macos-dock:com.apple.dock/show-recents": "Recent applications",
        "macos-dock:com.apple.dock/tilesize": "Icon size",
        "macos-dock:com.apple.dock/magnification": "Magnification",
        "macos-dock:com.apple.dock/largesize": "Magnified icon size",
        "macos-dock:com.apple.dock/orientation": "Position",
        "macos-dock:com.apple.dock/mineffect": "Minimize effect",
        "macos-dock:com.apple.dock/minimize-to-application": "Minimize into application",
        "macos-dock:com.apple.dock/show-process-indicators": "Running indicators",
        "macos-dock:com.apple.dock/launchanim": "Launch animation",
        "macos-dock:com.apple.dock/mru-spaces": "Reorder Spaces",
        "macos-windows:NSGlobalDomain/AppleActionOnDoubleClick": "Title bar double-click",
        "macos-windows:NSGlobalDomain/AppleWindowTabbingMode": "Window tabbing",
        "macos-windows:NSGlobalDomain/NSCloseAlwaysConfirmsChanges": "Confirm unsaved changes",
        "macos-windows:NSGlobalDomain/NSQuitAlwaysKeepsWindows": "Restore windows on launch",
        "macos-windows:com.apple.WindowManager/HideDesktop": "Hide Desktop items",
        "macos-windows:com.apple.WindowManager/EnableStandardClickToShowDesktop": "Click wallpaper to reveal Desktop",
        "macos-windows:com.apple.WindowManager/EnableTilingByEdgeDrag": "Tile windows by dragging to edges",
        "macos-windows:com.apple.WindowManager/EnableTopTilingByEdgeDrag": "Fill window by dragging to top",
        "macos-windows:com.apple.WindowManager/EnableTiledWindowMargins": "Tiled window margins",
        "macos-keyboard:NSGlobalDomain/KeyRepeat": "Key repeat",
        "macos-keyboard:NSGlobalDomain/InitialKeyRepeat": "Repeat delay",
        "macos-keyboard:NSGlobalDomain/ApplePressAndHoldEnabled": "Press and hold",
        "macos-keyboard:NSGlobalDomain/AppleKeyboardUIMode": "Keyboard navigation",
        "macos-keyboard:NSGlobalDomain/NSAutomaticCapitalizationEnabled": "Automatic capitalization",
        "macos-keyboard:NSGlobalDomain/NSAutomaticSpellingCorrectionEnabled": "Spelling correction",
        "macos-keyboard:NSGlobalDomain/NSAutomaticPeriodSubstitutionEnabled": "Period substitution",
        "macos-keyboard:NSGlobalDomain/NSAutomaticQuoteSubstitutionEnabled": "Smart quotes",
        "macos-keyboard:NSGlobalDomain/NSAutomaticDashSubstitutionEnabled": "Smart dashes",
        "macos-trackpad:com.apple.AppleMultitouchTrackpad/Clicking": "Tap to click",
        "macos-trackpad:com.apple.AppleMultitouchTrackpad/TrackpadRightClick": "Secondary click",
        "macos-screenshots:com.apple.screencapture/location": "Save location",
        "macos-screenshots:com.apple.screencapture/disable-shadow": "Window shadow",
        "macos-screenshots:com.apple.screencapture/show-thumbnail": "Floating thumbnail"
    ]
    static func title(domain: String, identity: String) -> String? { names[domain + ":" + identity] }
}
