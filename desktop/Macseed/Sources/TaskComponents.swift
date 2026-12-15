import SwiftUI

private typealias TaskViewState<Value> = SwiftUI.State<Value>

private struct WorkflowListViewportKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var workflowListViewport: Bool {
        get { self[WorkflowListViewportKey.self] }
        set { self[WorkflowListViewportKey.self] = newValue }
    }
}

extension View {
    @ViewBuilder func distinctHelp(_ help: String?, label: String) -> some View {
        if let help, !help.isEmpty, help != label { self.help(help).accessibilityHint(help) }
        else { self }
    }
}

// The workspace supplies a bounded height. Standalone presentation renders keep
// their intrinsic size; only the list scrolls in a workflow window.
struct WorkflowList<Content: View>: View {
    @Environment(\.workflowListViewport) private var bounded
    var spacing: CGFloat = 20
    @ViewBuilder let content: () -> Content
    var body: some View {
        if bounded {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 1)
            }.frame(minHeight: 96, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: spacing, content: content)
        }
    }
}

enum WorkflowExpansion {
    static func allExpanded(_ expanded: Set<String>, available: Set<String>) -> Bool {
        !available.isEmpty && available.isSubset(of: expanded)
    }
    static func toggled(_ expanded: Set<String>, available: Set<String>) -> Set<String> {
        allExpanded(expanded, available: available) ? [] : available
    }
    static func binding(_ id: String, in tree: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { tree.wrappedValue.contains(id) }, set: { value in
            if value { tree.wrappedValue.insert(id) } else { tree.wrappedValue.remove(id) }
        })
    }
}

// Retain the accepted Restore pill's dimensions, including a single-digit oval.
struct WorkflowCountPill: View {
    let count: Int
    let label: String
    let tint: Color
    var body: some View {
        Text(String(count)).font(.caption2.weight(.semibold)).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 6).frame(minWidth: 32, minHeight: 23).fixedSize()
            .foregroundStyle(tint).background(tint.opacity(0.12), in: Capsule())
            .help(label).accessibilityLabel(label).accessibilityValue(String(count))
    }
}

// At most four measuring pills, independent of inventory size. Monospaced digits
// let the largest value in each visible position reserve that position's width.
struct WorkflowCountRailReference: View {
    let groups: [[Int]]
    private var values: [Int] {
        groups.reduce(into: [Int]()) { values, group in
            for (index, count) in group.enumerated() {
                if index == values.count { values.append(count) }
                else { values[index] = max(values[index], count) }
            }
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, count in
                WorkflowCountPill(count: count, label: "", tint: .clear)
            }
        }.hidden().accessibilityHidden(true)
    }
}

// The existing outer layouts still own the status origin. This layout changes
// only the count rail and chevron, using the widest count group in this tree.
// If the rail cannot fit beside a status, counts wrap below without moving it.
struct WorkflowTrailingLayout: Layout {
    var showsCounts: Bool
    var showsChevron: Bool
    var statusWidth: CGFloat? = nil
    private func geometry(_ proposal: ProposedViewSize, _ views: Subviews) -> (width: CGFloat, status: CGSize, counts: CGSize, countX: CGFloat, stacked: Bool) {
        let idealStatus = views[0].sizeThatFits(.unspecified)
        let counts = views[1].sizeThatFits(.unspecified)
        let rail = max(counts.width, views[3].sizeThatFits(.unspecified).width)
        let arrow: CGFloat = showsChevron ? 20 : 0
        let ideal = (statusWidth ?? idealStatus.width) + (showsCounts ? 8 + counts.width : 0) + arrow
        let width = max(0, proposal.width ?? ideal)
        let countX = max(0, width - arrow - rail)
        let stacked = showsCounts && countX < (statusWidth ?? idealStatus.width) + 8
        let status = views[0].sizeThatFits(.init(width: stacked || !showsCounts ? max(0, width - arrow) : max(0, countX - 8), height: nil))
        return (width, status, counts, countX, stacked)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let g = geometry(proposal, subviews)
        let height = g.stacked ? g.status.height + 4 + g.counts.height : max(g.status.height, showsCounts ? g.counts.height : 0)
        return CGSize(width: g.width, height: max(height, showsChevron ? 12 : 0))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let g = geometry(.init(width: bounds.width, height: nil), subviews)
        let rowHeight = g.stacked ? g.status.height : bounds.height
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + (rowHeight - g.status.height) / 2),
            anchor: .topLeading, proposal: .init(g.status))
        if showsCounts {
            subviews[1].place(at: CGPoint(x: bounds.minX + g.countX,
                y: bounds.minY + (g.stacked ? g.status.height + 4 : (rowHeight - g.counts.height) / 2)),
                anchor: .topLeading, proposal: .init(g.counts))
        }
        if showsChevron {
            subviews[2].place(at: CGPoint(x: bounds.maxX - 12, y: bounds.minY + rowHeight / 2),
                anchor: .leading, proposal: .init(width: 12, height: nil))
        }
        // Fourth child measures the rail only; it is never placed or accessible.
    }
}

struct RestoreTrailingControls<Status: View>: View {
    let status: Status
    let counts: [(String, Int)]
    var expanded: Bool? = nil
    var statusWidth: CGFloat? = nil
    @Environment(\.restoreTrailingSamples) private var samples
    var body: some View {
        WorkflowTrailingLayout(showsCounts: counts.contains { $0.1 > 0 }, showsChevron: expanded != nil, statusWidth: statusWidth) {
            status.fixedSize(horizontal: false, vertical: true)
            RestoreCountBadges(counts: counts)
            if let expanded { RestoreDisclosureIndicator(expanded: expanded) }
            else { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            WorkflowCountRailReference(groups: counts.isEmpty ? [] : [counts.map(\.1)] + samples.map { $0.counts.filter { $0.1 > 0 }.map(\.1) })
        }
    }
}

extension TaskRowState {
    var tone: RestoreStatusTone {
        switch self {
        case .completed, .matching: .success
        case .partial, .attention, .unverified: .warning
        case .failed: .error
        default: .neutral
        }
    }
}

enum TaskRowLayout {
    static let statusWidth: CGFloat = 200
    static let iconWidth: CGFloat = 22
    static let columnSpacing: CGFloat = 12
    // Disclosure content ends at the header label's trailing edge. Reserve
    // the same status column and gap when wrapping Capture Result chips.
    static let contentStatusInset = statusWidth + columnSpacing
}

// Two bounded columns keep each status beside its own title at every row height.
struct TaskTextStatusLayout: Layout {
    static func widths(_ width: CGFloat) -> (text: CGFloat, status: CGFloat) {
        let available = max(0, width - 12)
        let status = min(TaskRowLayout.statusWidth, available * 0.42)
        return (available - status, status)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 520
        let columns = Self.widths(width)
        let text = subviews[0].sizeThatFits(.init(width: columns.text, height: nil))
        let status = subviews[1].sizeThatFits(.init(width: columns.status, height: nil))
        return CGSize(width: width, height: max(text.height, status.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.widths(bounds.width)
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: .init(width: columns.text, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.maxX - columns.status, y: bounds.minY), anchor: .topLeading,
                          proposal: .init(width: columns.status, height: nil))
    }
}

// A native Button owns the whole disclosure header, including its empty space.
struct TaskDisclosureStyle: DisclosureGroupStyle {
    var minimumHeight: CGFloat = 48
    var includesIndicator = true
    var contentTrailingInset: CGFloat = 26
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 14) {
                    configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                    if includesIndicator { Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12).accessibilityHidden(true) }
                }.frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content.padding(.trailing, contentTrailingInset) }
        }
    }
}

// Preserve the existing Environment Status leaf appearance across workflows.
struct MatchedLeafIndicator: View {
    var body: some View {
        Image(systemName: "checkmark").foregroundStyle(RestoreStatusTone.success.color)
            .accessibilityLabel("Already Matches")
    }
}

struct TaskStatusLabel: View {
    let state: TaskRowState
    var title: String? = nil
    var tint: Color? = nil
    var showsTitle = true
    var body: some View {
        if state == .matching && !showsTitle {
            MatchedLeafIndicator().frame(width: TaskRowLayout.iconWidth)
        } else {
            HStack(spacing: 7) {
                if state == .working { ProgressView().controlSize(.small).frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true) }
                else { Image(systemName: state.symbol).frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true) }
                if showsTitle { Text(title ?? state.rawValue) }
            }.font(.callout).foregroundStyle(tint ?? (state == .planned ? Color.primary : state.tone.color))
                .accessibilityElement(children: .ignore).accessibilityLabel(title ?? state.rawValue)
        }
    }
}

struct OperationMetric: Identifiable {
    let title: String
    let count: Int
    let symbol: String
    let tone: RestoreStatusTone
    var id: String { title }
}

// Decisions depend only on the proposed width, never on content fitting feedback.
struct OperationSummaryLayout: Layout {
    let metricCount: Int
    static func metricWidth(_ count: Int) -> CGFloat { CGFloat(count) * 112 + CGFloat(max(0, count - 1)) * 10 }
    static func horizontal(width: CGFloat, count: Int) -> Bool { count == 0 || width >= 300 + 28 + metricWidth(count) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300 + 28 + Self.metricWidth(metricCount)
        let horizontal = Self.horizontal(width: width, count: metricCount)
        let metricsWidth = horizontal ? Self.metricWidth(metricCount) : width
        let headingWidth = horizontal && metricCount > 0 ? width - metricsWidth - 28 : width
        let heading = subviews[0].sizeThatFits(ProposedViewSize(width: headingWidth, height: nil))
        let metrics = subviews[1].sizeThatFits(ProposedViewSize(width: metricsWidth, height: nil))
        return CGSize(width: width, height: horizontal ? max(heading.height, metrics.height) : heading.height + 20 + metrics.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let horizontal = Self.horizontal(width: bounds.width, count: metricCount)
        let metricsWidth = horizontal ? Self.metricWidth(metricCount) : bounds.width
        let headingWidth = horizontal && metricCount > 0 ? bounds.width - metricsWidth - 28 : bounds.width
        let headingSize = subviews[0].sizeThatFits(ProposedViewSize(width: headingWidth, height: nil))
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: headingWidth, height: nil))
        subviews[1].place(at: CGPoint(x: horizontal ? bounds.maxX - metricsWidth : bounds.minX,
                                     y: horizontal ? bounds.minY : bounds.minY + headingSize.height + 20),
                          anchor: .topLeading, proposal: ProposedViewSize(width: metricsWidth, height: nil))
    }
}

struct OperationMetricsLayout: Layout {
    static func columns(width: CGFloat, count: Int) -> Int { max(1, min(count, Int((max(0, width) + 10) / 122))) }
    private func geometry(width: CGFloat, subviews: Subviews) -> (Int, CGFloat) {
        let columns = Self.columns(width: width, count: subviews.count)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: 112, height: nil)).height }.max() ?? 0
        return (columns, height)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? OperationSummaryLayout.metricWidth(subviews.count)
        let (columns, height) = geometry(width: width, subviews: subviews)
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: CGFloat(rows) * height + CGFloat(rows - 1) * 10)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (columns, height) = geometry(width: bounds.width, subviews: subviews)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index % columns) * 122, y: bounds.minY + CGFloat(index / columns) * (height + 10)),
                       anchor: .topLeading, proposal: ProposedViewSize(width: 112, height: height))
        }
    }
}

struct OperationSummaryHeader: View {
    let title: String
    let message: String
    let state: TaskRowState
    let counters: [(state: TaskRowState, count: Int)]
    var startedAt: Date? = nil
    var finishedAt: Date? = nil
    var suppliedMetrics: [OperationMetric]? = nil
    var scopeSummary: String? = nil
    private var metricValues: [OperationMetric] {
        suppliedMetrics ?? counters.map { OperationMetric(title: $0.state.rawValue, count: $0.count, symbol: $0.state.symbol, tone: $0.state.tone) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OperationSummaryLayout(metricCount: metricValues.count) {
                heading
                OperationMetricsLayout { ForEach(metricValues) { value in metric(value) } }
            }
            Text(scopeSummary ?? "\(counters.reduce(0) { $0 + $1.count }) selected domains")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
    private var heading: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if state == .working { ProgressView().controlSize(.regular).frame(width: 30, height: 30) }
                else { Image(systemName: state.symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(state.tone.color) }
            }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let startedAt {
                    if let finishedAt {
                        Text("Elapsed: \(Self.elapsed(startedAt, finishedAt)) · Finished: \(finishedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        TimelineView(.periodic(from: startedAt, by: 1)) { timeline in
                            Text("Elapsed: \(Self.elapsed(startedAt, timeline.date))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func metric(_ value: OperationMetric) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: value.symbol).foregroundStyle(value.tone.color).accessibilityHidden(true)
                Text(String(value.count)).font(.title2.weight(.bold)).monospacedDigit()
            }
            Text(value.title).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(10)
            .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(value.title).accessibilityValue(String(value.count))
    }
    static func elapsed(_ start: Date, _ end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return "\(seconds / 60)m \(seconds % 60)s"
    }
}

// Presentation parents over the effective automatic plan. Original domain/item
// identities and evidence remain intact; these groups never enter Core requests.
enum RestorePreviewVisibility {
    static func isMatching(_ item: TaskItemPresentation) -> Bool {
        item.state == .matching && !item.item.requiresAttention && item.previewProblem == nil && item.diagnostic == nil
    }
    static func items(_ items: [TaskItemPresentation]) -> [TaskItemPresentation] {
        items.filter { !isMatching($0) }
    }
    static func includes(_ domain: TaskDomainPresentation) -> Bool {
        // Key advisories remain evidence, but do not turn matching configuration into work.
        !items(domain.previewItems).isEmpty || domain.resultCategoryIssue || domain.resultCategoryMessage != nil
            || domain.activityState.map { $0 != .matching } == true
    }
}

enum RestorePreviewHierarchy {
    static func sections(_ domains: [TaskDomainPresentation]) -> [WorkspacePresentationTaxonomy.Projection<TaskDomainPresentation>] {
        CaptureHierarchy.project(WorkspacePresentationTaxonomy.project(domains.filter { $0.id != CoreRestorePreparation.secureDomain }).flatMap(\.rows))
    }
    static func disclosureIDs(_ rows: [TaskDomainPresentation], settings: [TaskDomainPresentation],
                              plannedShellScripts: [CoreShellScript] = [], scope: CaptureSelectionScope? = nil) -> Set<String> {
        let domains = rows.filter { row in
            switch scope {
            case .ordinary: CaptureHierarchy.ordinaryGroups.contains(CaptureHierarchy.group(for: row.id))
            case .advanced: DeveloperSelectionGroup.group(for: row.id) != nil
            case nil: true
            }
        }
        var ids = TaskDomainList.disclosureIDs(domains, settings: settings)
        // The aggregate macOS row renders as the section header itself.
        ids.remove("macOS Settings")
        if let shell = domains.first(where: { $0.id == "shell-zsh" }) {
            let visible = RestorePreviewVisibility.items(shell.items)
            let settings = visible.filter { CoreCaptureInventoryRow.Item.isSettingID($0.sourceItemID ?? "") }
            let itemIDs = visible.compactMap(\.sourceItemID)
            if itemIDs.contains(where: { ShellDefinitionPresentation.kind($0) != nil }) {
                ids.formUnion([ShellCommandPresentation.commandsID, ShellCommandPresentation.aliasesID])
            }
            if itemIDs.contains(where: { $0.hasPrefix("shell-script:") }) || !plannedShellScripts.isEmpty {
                ids.formUnion([ShellCommandPresentation.commandsID, ShellCommandPresentation.scriptsID])
            }
            // Typed Shell rows use their own disclosures. Legacy whole-domain
            // rows keep the original Shell disclosure.
            if shell.items.contains(where: {
                guard let id = $0.sourceItemID else { return false }
                return ShellDefinitionPresentation.kind(id) != nil || id.hasPrefix("shell-script:") || CoreCaptureInventoryRow.Item.isEnvironmentID(id)
            }) { ids.remove(shell.id) }
            if !settings.isEmpty {
                ids.insert(DeveloperSelectionGroup.settingsID)
                ids.formUnion(ShellSettingGroup.sections(settings, by: \.item.shellSettingGroup).map { $0.group.disclosureID })
            }
            if itemIDs.contains(where: CoreCaptureInventoryRow.Item.isIntegrationID) {
                ids.insert(DeveloperSelectionGroup.integrationsID)
                ids.formUnion(itemIDs.compactMap { ShellIntegration.provider($0)?.id })
            }
            if itemIDs.contains(where: { CoreCaptureInventoryRow.Item.isEnvironmentID($0) && !CoreCaptureInventoryRow.Item.isSettingID($0) && !CoreCaptureInventoryRow.Item.isIntegrationID($0) }) {
                ids.insert(DeveloperSelectionGroup.environmentID)
            }
        }
        ids.formUnion(DeveloperSelectionGroup.allCases.filter { group in domains.contains { DeveloperSelectionGroup.group(for: $0.id) == group } }.map(\.id))
        for section in sections(domains) where section.group != .otherFindings && section.group != .advanced {
            ids.insert(CaptureHierarchy.sectionID(section.group))
            if section.group == .vscode { ids.insert(section.group.id) }
        }
        return ids
    }
    static func summary(_ group: CaptureHierarchy.Group, rows: [TaskDomainPresentation]) -> TaskDomainPresentation {
        TaskDomainPresentation(id: CaptureHierarchy.sectionID(group), title: CaptureHierarchy.sectionTitle(group),
            symbol: CaptureHierarchy.symbol(group), items: rows.flatMap(\.previewItems), previewOnly: true)
    }
    static func summary(_ group: DeveloperSelectionGroup, rows: [TaskDomainPresentation]) -> TaskDomainPresentation {
        TaskDomainPresentation(id: group.id, title: group.title, symbol: group.symbol,
            items: rows.flatMap(\.previewItems), previewOnly: true)
    }
    static func memberCounts(_ domain: TaskDomainPresentation) -> [(String, Int)] {
        // VS Code members sit below Application Extras / VS Code (level 3).
        // Other domain headers are level 2, or standalone level 1 findings.
        CaptureHierarchy.group(for: domain.id) == .vscode ? [] : RestorePreviewMetrics.badges(domain)
    }
    static func titleInset(_ id: String) -> CGFloat {
        if id == CoreRestorePreparation.secureDomain { return CaptureChildRowGrid.leadingInset + 12 }
        let shellSubgroup = [ShellCommandPresentation.aliasesID, ShellCommandPresentation.scriptsID].contains(id) || ShellIntegration.allCases.contains(where: { $0.id == id }) || ShellSettingGroup.allCases.contains { $0.disclosureID == id }
        let shellCategory = shellSubgroup || [ShellCommandPresentation.commandsID, DeveloperSelectionGroup.environmentID, DeveloperSelectionGroup.settingsID, DeveloperSelectionGroup.integrationsID].contains(id)
        let group = CaptureHierarchy.group(for: shellCategory ? "shell-zsh" : id)
        guard group != .otherFindings else { return 0 }
        return CaptureChildRowGrid.leadingInset + 12 * (group == .vscode || shellSubgroup ? 2 : 1)
    }
}

struct TaskDomainList: View {
    let domains: [TaskDomainPresentation]
    var stateTitles: [TaskRowState: String] = [:]
    var selectionStates: [String: SelectionState] = [:]
    var selectDomain: ((String, Bool) -> Void)? = nil
    var compactReadyItems = false
    var title = "Tasks"
    var leadingContent: AnyView? = nil
    var restoreSettingsPreview = false
    var restorePreviewHierarchy = false
    var captureResultLayout = false
    var captureHierarchy = false
    var settingsCategories: [TaskDomainPresentation] = []
    var settingLabels: [String: [String]] = [:]
    var itemTitles: [String: String] = [:]
    var expansion: Binding<Set<String>>? = nil
    var settingsExpansion: Binding<Bool>? = nil
    var prerequisiteReasons: [String: Set<String>] = [:]
    var captureShellScripts: [CoreShellScript] = []
    var captureShellScriptInspections: [String: CoreShellScriptInspection] = [:]
    var plannedShellScripts: [CoreShellScript] = []
    @TaskViewState<Set<String>> private var expanded = []
    @Environment(\.colorScheme) private var colorScheme
    static func disclosureIDs(_ domains: [TaskDomainPresentation], settings: [TaskDomainPresentation]) -> Set<String> {
        Set(domains.map(\.id) + (domains.contains { ["macos-settings", "macOS Settings"].contains($0.id) } ? settings.map(\.id) : []))
    }
    private func previewControls(_ scope: CaptureSelectionScope, title: String) -> AnyView {
        AnyView(CaptureExpandButton(ids: RestorePreviewHierarchy.disclosureIDs(domains, settings: settingsCategories,
            plannedShellScripts: plannedShellScripts, scope: scope), title: title, expanded: treeExpansion))
    }
    private var treeExpansion: Binding<Set<String>> { Binding(get: { expandedIDs }, set: setExpanded) }
    private var expandedIDs: Set<String> { expansion?.wrappedValue ?? expanded }
    private func setExpanded(_ ids: Set<String>) {
        if let expansion { expansion.wrappedValue = ids } else { expanded = ids }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if captureHierarchy {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            } else if !restorePreviewHierarchy {
                HStack {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    expandAllButton
                }
            }
            if !domains.isEmpty || leadingContent != nil {
                WorkflowList(spacing: restorePreviewHierarchy ? 12 : 20) {
                    if let leadingContent { leadingContent }
                    if restoreSettingsPreview && (restorePreviewHierarchy
                        ? RestorePreviewHierarchy.sections(domains).contains { CaptureHierarchy.ordinaryGroups.contains($0.group) }
                        : !domains.isEmpty) {
                        WorkspaceSectionHeader.row(controls: restorePreviewHierarchy
                            ? previewControls(.ordinary, title: "Automatic Rebuild Tasks") : nil) {
                            WorkspaceSectionHeader(title: "Automatic Rebuild Tasks", prominent: true)
                        }
                    }
                    if restorePreviewHierarchy {
                        previewGroups
                    } else if captureHierarchy {
                        CaptureGroupedContent(rows: domains.filter { $0.id != CaptureHierarchy.secureTransferID }, expanded: treeExpansion,
                            ordinaryTitle: "Standard Setup",
                            ordinaryControls: AnyView(CaptureExpandButton(ids: captureDisclosureIDs(in: .ordinary),
                                title: "Standard Setup", expanded: treeExpansion)),
                            advancedControls: AnyView(CaptureExpandButton(ids: captureDisclosureIDs(in: .advanced),
                                title: "For Experienced Users", expanded: treeExpansion)),
                            secureTransferGroup: captureSecureTransferGroup,
                            shellCustomCommands: domains.contains { $0.id == "shell-zsh" && $0.items.contains { ($0.id.hasPrefix("shell-zsh:shell-alias:") || $0.id.hasPrefix("shell-zsh:shell-function:")) || $0.id.hasPrefix("shell-zsh:shell-script:") } },
                            environmentStatus: captureEnvironmentDomain.map { AnyView(domainStatus($0)) },
                            environmentItems: captureEnvironmentDomain.map { AnyView(domainContents($0).padding(.leading, CaptureChildRowGrid.leadingInset)) },
                            settingsStatus: captureSettingsDomain.map(captureParentStatus),
                            settingsItems: captureSettingsDomain.map { AnyView(captureShellSettings($0)) },
                            integrationsStatus: captureIntegrations.map(captureParentStatus),
                            integrationsItems: captureIntegrations.map { parent in AnyView(ForEach(captureProviders(parent), id: \.id) { captureProviderRow($0).padding(.leading, CaptureChildRowGrid.leadingInset + CaptureReviewPresentation.hierarchyStep) }) },
                            shellScripts: captureShellScripts.isEmpty ? nil : AnyView(captureScripts(captureShellScripts)),
                            summary: { rows in
                                if rows.contains(where: { [TaskRowState.attention, .unverified, .failed, .partial].contains($0.state) }) { return "Needs Attention" }
                                return rows.isEmpty && captureSecureTransferGroup == nil ? "Not Included" : captureResultLayout ? "Saved" : "Ready to Save"
                            },
                            attention: { $0.contains { [TaskRowState.attention, .unverified, .failed, .partial].contains($0.state) } ? "Needs Attention" : nil }) { domain in
                            if domain.id == "macos-settings", !settingsCategories.isEmpty {
                                captureSettings(domain)
                            } else {
                                let members = captureMembers(of: domain)
                                if captureResultLayout, domain.id == "shell-zsh", !members.isEmpty,
                                   members.allSatisfy({ $0.captureRole == .categoryWarning }) {
                                    // A physical Shell issue can survive without any saved definitions.
                                    domainContents(TaskDomainPresentation(id: domain.id, title: domain.title, symbol: domain.symbol, items: members))
                                } else if domain.id != "shell-zsh" || members.contains(where: {
                                    $0.id.hasPrefix("shell-zsh:shell-alias:") || $0.id.hasPrefix("shell-zsh:shell-function:") ||
                                    (!captureResultLayout && $0.captureRole == .categoryWarning)
                                }) || (captureShellScripts.isEmpty && !members.isEmpty) {
                                    domainRow(TaskDomainPresentation(id: domain.id, title: domain.title, symbol: domain.symbol,
                                        items: members, activityState: domain.activityState, scopeInformation: domain.scopeInformation))
                                        .padding(.leading, CaptureChildRowGrid.leadingInset + (domain.id == "shell-zsh" && members.contains { ($0.id.hasPrefix("shell-zsh:shell-alias:") || $0.id.hasPrefix("shell-zsh:shell-function:")) } ? CaptureReviewPresentation.hierarchyStep : 0))
                                }
                            }
                        }
                    } else {
                        ForEach(WorkspaceCategoryStyle.sections(domains), id: \.title) { section in
                            WorkspaceSectionHeader(title: section.title)
                            VStack(spacing: 0) {
                                ForEach(section.rows) { domain in
                                    if let selectDomain, let selection = selectionStates[domain.id] {
                                        HStack(alignment: .top, spacing: 0) {
                                            NativeSelectionCheckbox("", state: selection, accessibilityTitle: "Select " + domain.title) {
                                                selectDomain(domain.id, $0)
                                            }.frame(width: 28, height: 48).padding(.leading, 12)
                                            domainRow(domain)
                                        }
                                    } else { domainRow(domain) }
                                    if domain.id != section.rows.last?.id { Divider() }
                                }
                            }.modifier(WorkspaceCardSurface())
                        }
                    }
                }
            }
        }.transformEnvironment(\.restoreTrailingSamples) { samples in
            if restoreSettingsPreview {
                let rows = domains + settingsCategories
                let headers = rows.map {
                    RestoreTrailingSample(title: RestorePreviewCategoryStatus.title($0, stateTitles: stateTitles),
                        counts: RestorePreviewMetrics.badges($0))
                }
                let items = rows.flatMap(\.previewItems).map { RestoreTrailingSample(title: $0.assistedAppStore?.status.rawValue ?? stateTitles[$0.state] ?? $0.state.rawValue, disclosure: false) }
                // Every visible row uses this hidden width reference. Retaining one
                // copy per item made expansion build a quadratic number of views.
                // Equal status, badge counts and disclosure measure identically.
                var seen = Set<String>()
                samples += (headers + items).filter {
                    let key = ($0.disclosure ? "header:" : "item:") + $0.title
                        + $0.counts.map { "|\($0.0):\($0.1)" }.joined()
                    return seen.insert(key).inserted
                }
            }
        }
    }

    @ViewBuilder private var previewGroups: some View {
        let sections = RestorePreviewHierarchy.sections(domains)
        let ordinary = sections.filter { CaptureHierarchy.ordinaryGroups.contains($0.group) }
        if !ordinary.isEmpty {
            VStack(spacing: 0) {
                ForEach(ordinary, id: \.group.id) { section in
                    previewAccordion(section.group, rows: section.rows)
                    if section.group != ordinary.last?.group { Divider().padding(.horizontal, 16) }
                }
            }.modifier(WorkspaceCardSurface()).accessibilityIdentifier("restore.preview.ordinary")
        }
        let developerGroups = DeveloperSelectionGroup.allCases.filter { group in domains.contains { DeveloperSelectionGroup.group(for: $0.id) == group } }
        if !developerGroups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WorkspaceSectionHeader.row(controls: previewControls(.advanced, title: "For Experienced Users")) {
                    WorkspaceSectionHeader(title: "For Experienced Users")
                }
                VStack(spacing: 0) {
                    ForEach(developerGroups) { group in
                        let rows = domains.filter { DeveloperSelectionGroup.group(for: $0.id) == group }
                        let summary = RestorePreviewHierarchy.summary(group, rows: rows)
                        previewGroupHeader(summary: summary, developer: true)
                        if expandedIDs.contains(group.id) {
                            let declarations = rows.flatMap(\.items).filter { CoreCaptureInventoryRow.Item.isEnvironmentID($0.sourceItemID ?? "") }
                            let settings = declarations.filter { CoreCaptureInventoryRow.Item.isSettingID($0.sourceItemID ?? "") }
                            let integrations = declarations.filter { CoreCaptureInventoryRow.Item.isIntegrationID($0.sourceItemID ?? "") }
                            let environment = declarations.filter { !CoreCaptureInventoryRow.Item.isSettingID($0.sourceItemID ?? "") && !CoreCaptureInventoryRow.Item.isIntegrationID($0.sourceItemID ?? "") }
                            if group == .shell, let shell = rows.first(where: { $0.id == "shell-zsh" }) {
                                previewCommands(shell, parentState: summary.state)
                            } else {
                                previewMembers(rows.filter { !$0.items.isEmpty }, parentState: summary.state)
                            }
                            if !RestorePreviewVisibility.items(environment).isEmpty {
                                domainRow(TaskDomainPresentation(id: DeveloperSelectionGroup.environmentID, title: "Variables & PATH",
                                    symbol: "list.bullet.rectangle", items: environment, previewOnly: true), previewParentState: summary.state)
                            }
                            let visibleSettings = RestorePreviewVisibility.items(settings)
                            if !visibleSettings.isEmpty {
                                let parent = TaskDomainPresentation(id: DeveloperSelectionGroup.settingsID, title: DeveloperSelectionGroup.settingsTitle,
                                    symbol: "slider.horizontal.3", items: visibleSettings, previewOnly: true)
                                let groups = ShellSettingGroup.sections(visibleSettings, by: \.item.shellSettingGroup)
                                let remaining = visibleSettings.filter { $0.item.shellSettingGroup == nil }
                                domainRow(parent, previewParentState: summary.state, containsCategories: !groups.isEmpty && remaining.isEmpty) {
                                    ForEach(groups, id: \.group) { group, items in
                                        let child = TaskDomainPresentation(id: group.disclosureID, title: group.title, symbol: "list.bullet",
                                            items: items.sorted { $0.item.title < $1.item.title }, previewOnly: true)
                                        domainRow(child, previewParentState: parent.state, nested: true) { domainContents(child) }
                                    }
                                    if !remaining.isEmpty {
                                        domainContents(TaskDomainPresentation(id: parent.id, title: parent.title, symbol: parent.symbol,
                                            items: remaining, previewOnly: true))
                                    }
                                }
                            }
                            if !RestorePreviewVisibility.items(integrations).isEmpty {
                                let parent = TaskDomainPresentation(id: DeveloperSelectionGroup.integrationsID, title: DeveloperSelectionGroup.integrationsTitle,
                                    symbol: "terminal", items: integrations, previewOnly: true)
                                domainRow(parent, previewParentState: summary.state, containsCategories: true) {
                                    ForEach(ShellIntegration.allCases, id: \.self) { provider in
                                        let items = integrations.filter { ShellIntegration.provider($0.sourceItemID ?? "") == provider }
                                        if !RestorePreviewVisibility.items(items).isEmpty {
                                            let child = TaskDomainPresentation(id: provider.id, title: provider.rawValue, symbol: "terminal", items: items, previewOnly: true)
                                            domainRow(child, previewParentState: parent.state, nested: true) { domainContents(child) }
                                        }
                                    }
                                }
                            }
                        }
                        if group != developerGroups.last { Divider().padding(.horizontal, 16) }
                    }
                }
                .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                .modifier(WorkspaceCardSurface()).accessibilityIdentifier("restore.preview.advanced")
            }
        }
        if let other = sections.first(where: { $0.group == .otherFindings }) {
            WorkspaceSectionHeader(title: other.group.title)
            previewMembers(other.rows).modifier(WorkspaceCardSurface())
        }
    }
    @ViewBuilder private func previewCommands(_ shell: TaskDomainPresentation, parentState: TaskRowState) -> some View {
        let definitions = shell.items.filter { ShellDefinitionPresentation.kind($0.sourceItemID ?? "") != nil }
        let fileItems = shell.items.filter { $0.sourceItemID?.hasPrefix("shell-script:") == true }
        let fileIDs = Set(fileItems.compactMap(\.sourceItemID))
        let dependencyFiles = plannedShellScripts.filter { !fileIDs.contains("shell-script:" + $0.id) }
        let members = definitions + fileItems
        if !RestorePreviewVisibility.items(members).isEmpty || !dependencyFiles.isEmpty {
            let parent = TaskDomainPresentation(id: ShellCommandPresentation.commandsID, title: "Custom Commands",
                symbol: "terminal", items: members, previewOnly: true)
            domainRow(parent, previewParentState: parentState, containsCategories: true) {
                if !RestorePreviewVisibility.items(definitions).isEmpty {
                    let child = TaskDomainPresentation(id: ShellCommandPresentation.aliasesID, title: "Aliases & Functions",
                        symbol: "terminal", items: definitions, scopeInformation: shell.scopeInformation, previewOnly: true)
                    domainRow(child, previewParentState: parent.state, nested: true) { domainContents(child) }
                }
                if !RestorePreviewVisibility.items(fileItems).isEmpty || !dependencyFiles.isEmpty {
                    let fileDomain = TaskDomainPresentation(id: ShellCommandPresentation.scriptsID, title: "Scripts", symbol: "applescript", items: fileItems, previewOnly: true)
                    DisclosureGroup(isExpanded: WorkflowExpansion.binding(ShellCommandPresentation.scriptsID, in: treeExpansion)) {
                        TaskDomainItems(domain: fileDomain, stateTitles: stateTitles, restorePreview: true,
                            previewTitleInset: 36 + RestorePreviewHierarchy.titleInset(ShellCommandPresentation.scriptsID), hideMatchingPreviewItems: true)
                        CaptureIncludedSettingsList(labels: dependencyFiles.map { ShellScriptPresentation.title($0.path, paths: plannedShellScripts.map(\.path)) },
                            helpLabels: Dictionary(uniqueKeysWithValues: dependencyFiles.map { (ShellScriptPresentation.title($0.path, paths: plannedShellScripts.map(\.path)), "~/" + $0.path) }))
                            .padding(.leading, 36 + RestorePreviewHierarchy.titleInset(ShellCommandPresentation.scriptsID))
                            .padding(.vertical, 8)
                    } label: {
                        RestorePreviewRow(title: WorkspaceCategoryTitle(id: ShellCommandPresentation.scriptsID,
                            title: "Scripts", fallbackSymbol: "applescript", developerGroup: .shell),
                            status: Group {
                                if !fileDomain.items.isEmpty {
                                    RestorePreviewCategoryStatus(domain: fileDomain, stateTitles: stateTitles,
                                        parentState: parent.state, expanded: expandedIDs.contains(ShellCommandPresentation.scriptsID))
                                }
                            }, counts: RestorePreviewMetrics.badges(fileDomain), titleInset: RestorePreviewHierarchy.titleInset(ShellCommandPresentation.scriptsID),
                            expanded: expandedIDs.contains(ShellCommandPresentation.scriptsID)).padding(.vertical, 6)
                    }.disclosureGroupStyle(TaskDisclosureStyle(includesIndicator: false, contentTrailingInset: 0))
                        .accessibilityIdentifier("restore.preview.shell-scripts")
                }
            }
        }
        let commandIDs = Set(members.map(\.id))
        let remaining = shell.items.filter { !commandIDs.contains($0.id) && !CoreCaptureInventoryRow.Item.isEnvironmentID($0.sourceItemID ?? "") }
        if remaining.count == shell.items.count {
            if RestorePreviewVisibility.includes(shell) { domainRow(shell, previewParentState: parentState) }
        } else if !RestorePreviewVisibility.items(remaining).isEmpty {
            // Independent Shell findings stay visible outside the four typed groups.
            domainContents(TaskDomainPresentation(id: shell.id, title: shell.title, symbol: shell.symbol,
                items: remaining, previewOnly: true)).padding(.horizontal, 16)
        }
    }

    private func previewAccordion(_ group: CaptureHierarchy.Group, rows: [TaskDomainPresentation]) -> some View {
        let parentState = RestorePreviewHierarchy.summary(group, rows: rows).state
        return VStack(spacing: 0) {
            previewGroupHeader(group, rows: rows)
            if expandedIDs.contains(CaptureHierarchy.sectionID(group)) {
                if group == .vscode {
                    previewGroupHeader(group, rows: rows, subgroup: true)
                    if expandedIDs.contains(group.id) { previewMembers(rows, parentState: parentState) }
                } else { previewMembers(rows, parentState: parentState) }
            }
        }
    }
    private func previewGroupHeader(_ group: CaptureHierarchy.Group, rows: [TaskDomainPresentation], subgroup: Bool = false) -> some View {
        let summary = RestorePreviewHierarchy.summary(group, rows: rows)
        return previewGroupHeader(summary: summary, developer: false, subgroupID: subgroup ? group.id : nil)
    }
    private func previewGroupHeader(summary: TaskDomainPresentation, developer: Bool, subgroupID: String? = nil) -> some View {
        let subgroup = subgroupID != nil
        let id = subgroupID ?? summary.id
        let tint = DeveloperSelectionGroup.accent(colorScheme)
        return DisclosureGroup(isExpanded: WorkflowExpansion.binding(id, in: treeExpansion)) {
            EmptyView()
        } label: {
            // Keep the existing Preview status/count reference, also used by
            // Manual Installation. Parent labels add no extra count totals.
            RestorePreviewRow(title: HStack(spacing: 12) {
                Image(systemName: subgroup ? "curlybraces" : summary.symbol)
                    .foregroundStyle(developer ? tint : .blue)
                    .frame(width: TaskRowLayout.iconWidth).accessibilityHidden(true)
                Text(subgroup ? "VS Code" : summary.title)
                    .font(subgroup ? .body.weight(.medium) : .headline)
                    .foregroundStyle(developer ? tint : .primary)
            }, status: RestorePreviewCategoryStatus(domain: summary, stateTitles: stateTitles,
                parentState: subgroup || summary.state == .attention ? summary.state : nil,
                expanded: expandedIDs.contains(id), containsCategories: true),
                counts: RestorePreviewMetrics.badges(summary),
                // Preserve the former leading indicator's 12pt slot + 12pt gap.
                titleInset: 24 + (subgroup ? CaptureReviewPresentation.hierarchyStep : 0),
                expanded: expandedIDs.contains(id),
                statusWidth: nil).padding(.vertical, 6)
        }.disclosureGroupStyle(TaskDisclosureStyle(includesIndicator: false, contentTrailingInset: 0)).padding(.horizontal, 16)
            .accessibilityIdentifier("restore.preview.disclosure." + id)
    }
    private func previewMembers(_ rows: [TaskDomainPresentation], parentState: TaskRowState? = nil) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { domain in
                if ["macos-settings", "macOS Settings"].contains(domain.id) {
                    domainContents(domain, previewParentState: parentState).padding(.horizontal, 16)
                } else { domainRow(domain, previewParentState: parentState) }
                if domain.id != rows.last?.id { Divider().padding(.horizontal, 16) }
            }
        }
    }

    private var captureSecureTransferGroup: AnyView? {
        guard let domain = domains.first(where: { $0.id == CaptureHierarchy.secureTransferID }) else { return nil }
        if !captureResultLayout {
            return AnyView(domainRow(domain).padding(.leading, CaptureChildRowGrid.leadingInset))
        }
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            CaptureGroupHeader(title: CaptureHierarchy.title(domain.id, fallback: domain.title), summary: captureResultLayout ? "Saved" : "Ready to Save", symbol: domain.symbol, tint: DeveloperSelectionGroup.accent(colorScheme),
                expanded: WorkflowExpansion.binding(domain.id, in: treeExpansion))
            if expandedIDs.contains(domain.id) {
                domainContents(domain).padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
            }
        })
    }

    private func captureSettings(_ domain: TaskDomainPresentation) -> some View {
        VStack(spacing: 0) {
            ForEach(settingsCategories) { child in
                TaskSettingsCategoryDetails(domain: child, stateTitles: stateTitles, compactReadyItems: compactReadyItems,
                    settingLabels: settingLabels[child.id] ?? [], itemTitles: itemTitles,
                    expansion: WorkflowExpansion.binding(child.id, in: treeExpansion), captureResultLayout: captureResultLayout)
            }
            let known = Set(settingsCategories.flatMap(\.items).map(\.id))
            let remaining = domain.items.filter { !known.contains($0.id) }
            if !remaining.isEmpty {
                TaskDomainItems(domain: TaskDomainPresentation(id: domain.id, title: domain.title, symbol: domain.symbol, items: remaining),
                    stateTitles: stateTitles, compactReadyItems: compactReadyItems, itemTitles: itemTitles, captureResultLayout: captureResultLayout)
            }
        }.padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16)
    }

    @ViewBuilder private var expandAllButton: some View {
        let availableIDs = Self.disclosureIDs(domains, settings: settingsCategories)
        if !availableIDs.isEmpty {
            Button(WorkflowExpansion.allExpanded(expandedIDs, available: availableIDs) ? "Collapse All" : "Expand All") {
                setExpanded(WorkflowExpansion.toggled(expandedIDs, available: availableIDs))
            }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }
    private func isEnvironmentItem(_ item: TaskItemPresentation) -> Bool {
        guard item.id.hasPrefix("shell-zsh:") else { return false }
        return CoreCaptureInventoryRow.Item.isEnvironmentID(String(item.id.dropFirst("shell-zsh:".count)))
    }

    private func captureMembers(of domain: TaskDomainPresentation) -> [TaskItemPresentation] {
        domain.items.filter { !$0.id.hasPrefix("shell-zsh:shell-script:") && !isEnvironmentItem($0) }
    }

    private var captureIntegrations: TaskDomainPresentation? {
        guard let shell = domains.first(where: { $0.id == "shell-zsh" }) else { return nil }
        let items = shell.items.filter { ShellIntegration.provider($0.id) != nil }
        guard !items.isEmpty else { return nil }
        return TaskDomainPresentation(id: DeveloperSelectionGroup.integrationsID, title: DeveloperSelectionGroup.integrationsTitle, symbol: "terminal", items: items)
    }
    private func captureProviders(_ domain: TaskDomainPresentation) -> [TaskDomainPresentation] {
        ShellIntegration.allCases.compactMap { provider in
            let members = domain.items.filter { ShellIntegration.provider($0.id) == provider }
            return members.isEmpty ? nil : TaskDomainPresentation(id: provider.id, title: provider.rawValue, symbol: "terminal", items: members)
        }
    }
    @ViewBuilder private func captureProviderRow(_ domain: TaskDomainPresentation) -> some View {
        if captureResultLayout {
            domainRow(domain)
        } else {
            let expanded = WorkflowExpansion.binding(domain.id, in: treeExpansion)
            let toggle = { expanded.wrappedValue.toggle() }
            VStack(alignment: .leading, spacing: 0) {
                SelectionCategoryDisclosureStyle.header(expanded: expanded.wrappedValue, toggle: toggle) {
                    CaptureRowColumns(title: HStack(spacing: 8) {
                        Button(action: toggle) {
                            WorkspaceCategoryTitle(id: domain.id, title: domain.title, fallbackSymbol: domain.symbol)
                        }.buttonStyle(.plain)
                        if domain.id == ShellIntegration.starship.id {
                            ContextualHelpButton(id: "capture.scope." + domain.id, title: domain.title,
                                description: ShellCommandPresentation.starshipCaptureInfo, hint: "Shows the saved scope without changing selection.")
                        }
                    }, status: domainStatus(domain))
                }
                if expanded.wrappedValue { domainContents(domain).padding(.trailing, 26) }
            }.padding(.horizontal, 16)
        }
    }
    private var captureEnvironmentDomain: TaskDomainPresentation? { captureDeclarations(settings: false) }
    private var captureSettingsDomain: TaskDomainPresentation? { captureDeclarations(settings: true) }

    private func captureDeclarations(settings: Bool) -> TaskDomainPresentation? {
        guard let shell = domains.first(where: { $0.id == "shell-zsh" }) else { return nil }
        let items = shell.items.filter { isEnvironmentItem($0) && ShellIntegration.provider($0.id) == nil && $0.id.hasPrefix("shell-zsh:shell-setting:") == settings }
        guard !items.isEmpty else { return nil }
        return TaskDomainPresentation(id: settings ? DeveloperSelectionGroup.settingsID : DeveloperSelectionGroup.environmentID,
            title: settings ? DeveloperSelectionGroup.settingsTitle : "Variables & PATH", symbol: settings ? "slider.horizontal.3" : "list.bullet.rectangle",
            items: items, activityState: captureResultLayout ? nil : shell.activityState)
    }

    private func captureSettingGroups(_ settings: TaskDomainPresentation) -> [TaskDomainPresentation] {
        ShellSettingGroup.sections(settings.items, by: \.item.shellSettingGroup).map { group, items in
            TaskDomainPresentation(id: group.disclosureID, title: group.title, symbol: "list.bullet", items: items)
        }
    }

    @ViewBuilder private func captureShellSettings(_ settings: TaskDomainPresentation) -> some View {
        let groups = captureSettingGroups(settings)
        if groups.isEmpty {
            domainContents(settings).padding(.leading, CaptureChildRowGrid.leadingInset)
        } else {
            ForEach(groups) { group in
                domainRow(group).padding(.leading, CaptureChildRowGrid.leadingInset + CaptureReviewPresentation.hierarchyStep)
            }
            let remaining = settings.items.filter { $0.item.shellSettingGroup == nil }
            if !remaining.isEmpty {
                CaptureConfirmationItems(domain: TaskDomainPresentation(id: settings.id, title: settings.title,
                    symbol: settings.symbol, items: remaining)).padding(.leading, CaptureChildRowGrid.leadingInset)
            }
        }
    }

    func captureDisclosureIDs(in scope: CaptureSelectionScope) -> Set<String> {
        let shell = domains.contains { $0.id == "shell-zsh" && $0.items.contains { $0.id.hasPrefix("shell-zsh:shell-alias:") || $0.id.hasPrefix("shell-zsh:shell-function:") || $0.id.hasPrefix("shell-zsh:shell-script:") } }
        let settingIDs = captureSettingsDomain.map { [$0.id] + captureSettingGroups($0).map(\.id) } ?? []
        var ids = CaptureHierarchy.disclosureIDs(domains.map(\.id) + settingsCategories.map(\.id)
            + (shell ? [ShellCommandPresentation.commandsID] : [])
            + settingIDs
            + (captureIntegrations.map { [$0.id] + captureProviders($0).map(\.id) } ?? [])
            + (captureEnvironmentDomain == nil ? [] : [DeveloperSelectionGroup.environmentID])
            + (captureShellScripts.isEmpty ? [] : [ShellCommandPresentation.scriptsID]), scope: scope)
        if captureResultLayout, let domain = domains.first(where: { $0.id == "shell-zsh" }),
           captureMembers(of: domain).allSatisfy({ $0.captureRole == .categoryWarning }) {
            ids.remove(domain.id)
        }
        return ids
    }

    private func captureScripts(_ scripts: [CoreShellScript]) -> some View {
        // Confirmation already binds these selected files to preparation. Keep
        // their exact-file qualification independent of alias coverage warnings.
        let ready = captureResultLayout || scripts.allSatisfy { script in
            guard let inspection = captureShellScriptInspections[script.id] else { return false }
            return inspection.status == "qualified" && inspection.observationID == script.observationID
        }
        return DisclosureGroup(isExpanded: WorkflowExpansion.binding(ShellCommandPresentation.scriptsID, in: treeExpansion)) {
            VStack(alignment: .leading, spacing: 6) {
                CaptureIncludedSettingsList(labels: scripts.map { ShellScriptPresentation.title($0.path, paths: scripts.map(\.path)) },
                    helpLabels: Dictionary(uniqueKeysWithValues: scripts.map { (ShellScriptPresentation.title($0.path, paths: scripts.map(\.path)), "~/" + $0.path) }))
                Text(captureResultLayout ? "Selected script files were saved unencrypted." : "Selected script files will be saved unencrypted.")
                    .font(.callout).foregroundStyle(.secondary)
            }.padding(.vertical, 6)
        } label: {
            CaptureRowColumns(title: WorkspaceCategoryTitle(id: ShellCommandPresentation.scriptsID,
                title: "Scripts", fallbackSymbol: "applescript", developerGroup: .shell),
                status: VStack(alignment: .leading, spacing: 3) {
                    TaskStatusLabel(state: ready ? (captureResultLayout ? .completed : .planned) : .attention,
                        title: ready ? (captureResultLayout ? "Saved" : "Ready to Save") : nil)
                    Text("\(scripts.count) \(scripts.count == 1 ? "item" : "items") included")
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, CaptureStatusText.textInset)
                })
        }.disclosureGroupStyle(TaskDisclosureStyle())
            .padding(.leading, 16 + CaptureChildRowGrid.leadingInset + CaptureReviewPresentation.hierarchyStep)
            .padding(.trailing, 16)
    }

    private func domainRow(_ domain: TaskDomainPresentation, previewParentState: TaskRowState? = nil) -> some View {
        domainRow(domain, previewParentState: previewParentState) { domainContents(domain) }
    }
    private func domainRow<Content: View>(_ domain: TaskDomainPresentation, previewParentState: TaskRowState?,
        containsCategories: Bool = false, nested: Bool = false, @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup(isExpanded: WorkflowExpansion.binding(domain.id, in: treeExpansion), content: content) {
            if restoreSettingsPreview {
                RestorePreviewRow(title: domainTitle(domain),
                    status: RestorePreviewCategoryStatus(domain: domain, stateTitles: stateTitles,
                        parentState: previewParentState, expanded: expandedIDs.contains(domain.id), containsCategories: containsCategories),
                    counts: restorePreviewHierarchy ? RestorePreviewHierarchy.memberCounts(domain) : RestorePreviewMetrics.badges(domain),
                    titleInset: restorePreviewHierarchy ? RestorePreviewHierarchy.titleInset(domain.id) : 0,
                    expanded: expandedIDs.contains(domain.id),
                    statusWidth: restorePreviewHierarchy && domain.id == CoreRestorePreparation.secureDomain ? nil : TaskRowLayout.statusWidth).padding(.vertical, 6)
            } else if captureHierarchy && !captureResultLayout {
                CaptureRowColumns(title: domainTitle(domain), status: domainStatus(domain))
            } else { ViewThatFits(in: .horizontal) {
                HStack(spacing: TaskRowLayout.columnSpacing) { domainTitle(domain); Spacer(); domainStatus(domain) }
                VStack(alignment: .leading, spacing: 8) { domainTitle(domain); domainStatus(domain).frame(maxWidth: .infinity, alignment: restoreSettingsPreview || captureResultLayout ? .trailing : .leading) }
            }.padding(.vertical, 6) }
        }.disclosureGroupStyle(TaskDisclosureStyle(includesIndicator: !restoreSettingsPreview, contentTrailingInset: restoreSettingsPreview ? 0 : 26)).padding(.horizontal, nested ? 0 : 16)
    }
    @ViewBuilder private func domainContents(_ domain: TaskDomainPresentation, previewParentState: TaskRowState? = nil) -> some View {
            if ["macos-settings", "macOS Settings"].contains(domain.id), !settingsCategories.isEmpty {
                VStack(spacing: 0) {
                    ForEach(settingsCategories) { child in
                        TaskSettingsCategoryDetails(domain: child, stateTitles: stateTitles, compactReadyItems: compactReadyItems,
                            settingLabels: settingLabels[child.id] ?? [], itemTitles: itemTitles,
                            expansion: settingsExpansion ?? WorkflowExpansion.binding(child.id, in: treeExpansion),
                            restorePreview: restoreSettingsPreview, captureResultLayout: captureResultLayout,
                            hideMatchingPreviewItems: restorePreviewHierarchy, previewParentState: previewParentState)
                    }
                    let known = Set(settingsCategories.flatMap(\.items).map(\.id))
                    let remaining = domain.items.filter { !known.contains($0.id) && (!restorePreviewHierarchy || !RestorePreviewVisibility.isMatching($0)) }
                    if !remaining.isEmpty {
                        TaskDomainItems(domain: TaskDomainPresentation(id: domain.id, title: domain.title, symbol: domain.symbol, items: remaining),
                            stateTitles: stateTitles, compactReadyItems: compactReadyItems, itemTitles: itemTitles, restorePreview: restoreSettingsPreview,
                            captureResultLayout: captureResultLayout, hideMatchingPreviewItems: restorePreviewHierarchy)
                    }
                }.padding(.leading, restoreSettingsPreview ? 0 : 36).padding(.trailing, restoreSettingsPreview ? 0 : -26).padding(.vertical, 4)
            } else {
                TaskDomainItems(domain: domain, stateTitles: stateTitles, compactReadyItems: compactReadyItems, itemTitles: itemTitles, restorePreview: restoreSettingsPreview,
                    captureResultLayout: captureResultLayout,
                    previewTitleInset: 36 + (restorePreviewHierarchy ? RestorePreviewHierarchy.titleInset(domain.id) : 0),
                    commonFailureInPrerequisites: prerequisiteReasons[domain.id]?.contains(domain.sharedObservationReason ?? "") == true,
                    hideMatchingPreviewItems: restorePreviewHierarchy)
            }
    }
    private func domainSummary(_ domain: TaskDomainPresentation) -> String {
        if compactReadyItems {
            if domain.id == CaptureHierarchy.secureTransferID {
                return "\(domain.items.count) SSH \(domain.items.count == 1 ? "identity" : "identities")"
            }
            let savedSubdomains = domain.items.filter { $0.captureRole == .selectedSubdomain && $0.state == .completed }.count
            if savedSubdomains > 0 { return "\(savedSubdomains) \(savedSubdomains == 1 ? "domain" : "domains") saved" }
            if domain.items.contains(where: { $0.captureRole == .configuration && $0.state == .completed }) { return "JSON configuration saved" }
            if domain.items.contains(where: { $0.captureRole == .wholeCategory && $0.state == .unverified }) { return "Item contents not reported" }
            if domain.items.contains(where: { $0.captureRole == .wholeCategory && $0.state == .completed }) { return "Supported configuration saved" }
            let count = domain.items.filter { [.planned, .completed].contains($0.state) }.count
            return "\(count) \(count == 1 ? "item" : "items") included"
        }
        guard !stateTitles.isEmpty else { return domain.summary }
        let counts = Dictionary(grouping: domain.items, by: \.state)
        return TaskRowState.allCases.compactMap { state in
            counts[state].map { "\($0.count) \((stateTitles[state] ?? state.rawValue).lowercased())" }
        }.joined(separator: " · ")
    }
    private func domainTitle(_ domain: TaskDomainPresentation) -> some View {
        HStack(spacing: 8) {
            WorkspaceCategoryTitle(id: domain.id, title: captureHierarchy || restorePreviewHierarchy ? CaptureHierarchy.title(domain.id, fallback: domain.title) : domain.title,
            fallbackSymbol: domain.symbol, developerGroup: !domain.previewItemDetails.isEmpty ? nil
                : captureHierarchy || restorePreviewHierarchy ? DeveloperSelectionGroup.group(for: domain.id) : nil)
            if let information = domain.scopeInformation {
                ContextualHelpButton(id: "capture.scope." + domain.id, title: domain.title,
                    description: information, hint: "Shows the saved scope without changing selection.")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func captureParentStatus(_ domain: TaskDomainPresentation) -> AnyView {
        if captureResultLayout { return AnyView(domainStatus(domain)) }
        return AnyView(CaptureGroupStatus(summary: "Ready to Save",
            attention: [.attention, .unverified, .failed, .partial].contains(domain.state) ? "Needs Attention" : nil))
    }

    private func domainStatus(_ domain: TaskDomainPresentation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            TaskStatusLabel(state: domain.state, title: stateTitles[domain.state])
            Text(domainSummary(domain)).font(.caption).foregroundStyle(.secondary)
                .padding(.leading, captureHierarchy && !captureResultLayout ? CaptureStatusText.textInset : 0)
        }.frame(width: TaskRowLayout.statusWidth, alignment: .leading)
    }
}

// Preview category labels retain attention priority; leaf statuses remain precise.
struct RestorePreviewCategoryStatus: View {
    let domain: TaskDomainPresentation
    let stateTitles: [TaskRowState: String]
    var parentState: TaskRowState? = nil
    var expanded = false
    var containsCategories = false
    var isRedundant: Bool {
        let visible = RestorePreviewVisibility.items(domain.previewItems)
        guard expanded, !visible.isEmpty, domain.activityState == nil,
              !domain.resultCategoryIssue, domain.resultCategoryMessage == nil else { return false }
        return containsCategories
    }
    static func title(_ domain: TaskDomainPresentation, stateTitles: [TaskRowState: String]) -> String {
        guard !domain.items.isEmpty else { return "No Requirements" }
        return stateTitles[domain.state] ?? (domain.state == .unverified ? "Needs Attention" : domain.state.rawValue)
    }
    var body: some View {
        // Expanded containers move aggregate status to child categories. Functional
        // categories keep their status when individual items become visible.
        if !isRedundant {
            TaskStatusLabel(state: domain.items.isEmpty ? .notRun : domain.state,
                title: Self.title(domain, stateTitles: stateTitles),
                tint: !domain.items.isEmpty && domain.state == .planned ? .blue : nil)
        } else {
            // Preserve the status slot required by WorkflowTrailingLayout.
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

// Same parent-provided measurement reference for Preview categories and leaves.
// Only title contents receive indentation; every row retains the full container width.
struct RestorePreviewRow<Title: View, Status: View>: View {
    let title: Title
    let status: Status
    var counts: [(String, Int)] = []
    var titleInset: CGFloat = 0
    var expanded: Bool? = nil
    // Group badges can use the space after their status text while the shared
    // reference below keeps every status at its existing horizontal origin.
    var statusWidth: CGFloat? = TaskRowLayout.statusWidth
    var body: some View {
        RestoreResultColumns {
            title.padding(.leading, titleInset).fixedSize(horizontal: false, vertical: true)
            RestoreTrailingControls(status: status, counts: counts, expanded: expanded, statusWidth: statusWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
            RestoreTrailingReference(statusWidth: TaskRowLayout.statusWidth)
        }
    }
}

struct TaskDomainItems: View {
    let domain: TaskDomainPresentation
    var stateTitles: [TaskRowState: String] = [:]
    var compactReadyItems = false
    var itemTitles: [String: String] = [:]
    var restorePreview = false
    var captureResultLayout = false
    var previewTitleInset: CGFloat = 36
    var commonFailureInPrerequisites = false
    var hideMatchingPreviewItems = false
    var body: some View {
        let sharedIDs = domain.sharedObservationItemIDs
        if compactReadyItems {
            CaptureConfirmationItems(domain: domain)
                .padding(.trailing, captureResultLayout ? TaskRowLayout.contentStatusInset : 0)
        } else {
            VStack(spacing: 0) {
                if let advisory = domain.sshKeyAdvisory {
                    Label(advisory, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, restorePreview ? previewTitleInset : 0).padding(.vertical, 6)
                }
                if !commonFailureInPrerequisites, let message = domain.sharedObservationMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
                ForEach(hideMatchingPreviewItems ? RestorePreviewVisibility.items(domain.previewItems) : domain.previewItems) { item in
                    if restorePreview {
                        let statusTitle = item.assistedAppStore?.status.rawValue ?? stateTitles[item.state] ?? item.state.rawValue
                        RestorePreviewRow(title: details(item, suppressExplanation: sharedIDs.contains(item.id)),
                            status: TaskStatusLabel(state: item.state, title: item.assistedAppStore?.status.rawValue ?? stateTitles[item.state],
                                showsTitle: item.state != .matching && statusTitle != "Changes Planned" && !(statusTitle == "Needs Attention"
                                    && !sharedIDs.contains(item.id) && !item.item.action.isEmpty)),
                            titleInset: previewTitleInset).padding(.vertical, 7)
                    } else { TaskTextStatusLayout {
                        details(item, suppressExplanation: sharedIDs.contains(item.id)).fixedSize(horizontal: false, vertical: true)
                        TaskStatusLabel(state: item.state, title: item.assistedAppStore?.status.rawValue ?? stateTitles[item.state])
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 7) }
                }
            }.padding(.leading, restorePreview ? 0 : 36).padding(.vertical, 4)
        }
    }
    private func details(_ item: TaskItemPresentation, suppressExplanation: Bool) -> some View {
        let title = itemTitles[item.id] ?? item.item.title
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).distinctHelp(item.item.pathHelp ?? item.item.title, label: title)
            if !suppressExplanation, !item.item.action.isEmpty, item.state != .matching || (restorePreview && item.sourceDomain == CoreRestorePreparation.secureDomain) {
                Text(item.assistedAppStore?.message ?? item.item.action).font(.caption).foregroundStyle(.secondary)
            }
            if let url = item.assistedAppStore?.productURL { AppStoreProductButton(url: url) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PendingOperationLogButton: View {
    var body: some View {
        Text("Log unavailable").font(.caption).foregroundStyle(.secondary)
    }
}

// A read-only nested category over existing task items; no selection or lifecycle logic.
struct TaskSettingsCategoryDetails: View {
    let domain: TaskDomainPresentation
    let stateTitles: [TaskRowState: String]
    let compactReadyItems: Bool
    var settingLabels: [String] = []
    var itemTitles: [String: String] = [:]
    var expansion: Binding<Bool>? = nil
    var restorePreview = false
    var showsPreviewCounts = true
    var captureResultLayout = false
    var hideMatchingPreviewItems = false
    var previewParentState: TaskRowState? = nil
    @TaskViewState<Bool> private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: expansion ?? $expanded) {
            if restorePreview {
                VStack(spacing: 0) {
                    ForEach(hideMatchingPreviewItems ? RestorePreviewVisibility.items(domain.items) : domain.items) { item in
                        RestoreSettingPreviewLeaf(item: item, title: itemTitles[item.id] ?? item.item.title, stateTitles: stateTitles)
                    }
                }.padding(.vertical, 4)
            } else if settingLabels.isEmpty || domain.items.contains(where: {
                $0.captureRole != .selectedSubdomain || ![.planned, .completed].contains($0.state)
                    || $0.item.reason != nil || $0.diagnostic != nil
            }) {
                TaskDomainItems(domain: domain, stateTitles: stateTitles, compactReadyItems: compactReadyItems, itemTitles: itemTitles,
                    captureResultLayout: captureResultLayout)
            }
            if !settingLabels.isEmpty {
                if compactReadyItems {
                    CaptureIncludedSettingsList(labels: settingLabels)
                        .padding(.trailing, captureResultLayout ? TaskRowLayout.contentStatusInset : 0)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(settingLabels.enumerated()), id: \.offset) { _, label in
                            Text(label).padding(.vertical, 7)
                        }
                    }.padding(.leading, 36).padding(.vertical, 4)
                }
            }
        } label: {
            if restorePreview {
                RestorePreviewRow(title: title, status: RestorePreviewCategoryStatus(domain: domain, stateTitles: stateTitles,
                    parentState: previewParentState, expanded: expansion?.wrappedValue ?? expanded),
                    counts: showsPreviewCounts ? RestorePreviewMetrics.badges(domain) : [],
                    titleInset: 36, expanded: expansion?.wrappedValue ?? expanded).padding(.vertical, 6)
            } else { ViewThatFits(in: .horizontal) {
                HStack(spacing: TaskRowLayout.columnSpacing) { title; Spacer(); status }
                VStack(alignment: .leading, spacing: 8) { title; status.frame(maxWidth: .infinity, alignment: .trailing) }
            }.padding(.vertical, 6) }
        }.disclosureGroupStyle(TaskDisclosureStyle(includesIndicator: !restorePreview,
            contentTrailingInset: restorePreview ? 0 : 26))
    }
    private var title: some View { WorkspaceCategoryTitle(id: domain.id, title: domain.title, fallbackSymbol: domain.symbol) }
    private var status: some View {
        TaskStatusLabel(state: domain.state, title: stateTitles[domain.state])
            .frame(width: TaskRowLayout.statusWidth, alignment: .leading)
    }
}

// Restore-only compact leaves retain typed task diagnostics and nonmatching statuses.
struct RestoreSettingPreviewLeaf: View {
    let item: TaskItemPresentation
    let title: String
    var stateTitles: [TaskRowState: String] = [:]
    var compactMatch: Bool {
        item.state == .matching && item.item.status == .matching && item.item.reason == nil && item.diagnostic == nil
    }
    var body: some View {
        RestorePreviewRow(title: details, status: status, titleInset: 72)
            .padding(.vertical, 7).frame(minHeight: 28)
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            if !compactMatch && !item.item.action.isEmpty {
                Text(item.item.action).font(.caption).foregroundStyle(.secondary)
            }

        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var status: some View {
        TaskStatusLabel(state: item.state, title: stateTitles[item.state], showsTitle: item.state != .matching
            && (stateTitles[item.state] ?? item.state.rawValue) != "Changes Planned"
            && !((stateTitles[item.state] ?? item.state.rawValue) == "Needs Attention" && !item.item.action.isEmpty))
    }
}

// Fixed Apple product URLs come only from validated numeric Core identities.
// NSWorkspace opens the page; it cannot confirm installation or modify the plan.
struct AppStoreProductButton: View {
    let url: URL
    @TaskViewState<Bool> private var failed = false
    static func open(_ url: URL, using opener: (URL) -> Bool = NSWorkspace.shared.open) -> Bool {
        guard url.scheme == "macappstore", url.host == "apps.apple.com",
              url.query == nil, url.fragment == nil,
              url.path.hasPrefix("/app/id"),
              AssistedAppStoreItem.productURL(String(url.path.dropFirst(7))) == url else { return false }
        return opener(url)
    }
    var body: some View {
        Button("Open in App Store") { failed = !Self.open(url) }.buttonStyle(.bordered).controlSize(.small)
        if failed { Text("Could not open App Store. Try again.").font(.caption).foregroundStyle(.secondary) }
    }
}
