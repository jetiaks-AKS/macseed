import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias ReferenceViewState<Value> = SwiftUI.State<Value>

struct EnvironmentStatusView: View {
    @ObservedObject var model: EnvironmentStatusModel
    @ObservedObject var runtime: CoreRuntime
    var showsActions = true
    private var busy: Bool { runtime.isActive || model.state == .running }

    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            switch model.state {
            case .choose:
                WorkspacePrimaryActionCard(title: "Choose Saved Environment", symbol: ProductTask.status.symbol, tint: WorkspaceIdentity.tint(.status),
                    message: "Select a Macseed Saved Environment (.mbt) to check against this Mac.", notice: "Read-only check. Nothing will be installed, removed or changed.") {
                    if showsActions { EnvironmentStatusActions(model: model, runtime: runtime) }
                    referenceDetails
                }

            case .running:
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 16) {
                        ProgressView().controlSize(.large).frame(width: 40, height: 40).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Checking Your Mac").font(.title2.weight(.bold))
                            Text(runtime.stopping ? "Stopping check…" : (model.secureBusy ? "Checking saved SSH keys…" : runtime.currentPhase == "bundle_validation" ? "Validating the saved environment…" : "Checking supported requirements…"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    Label("Read-only check. Nothing will be installed, removed or changed.", systemImage: "checkmark.shield")
                        .font(.callout).foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                if showsActions { EnvironmentStatusActions(model: model, runtime: runtime) }
            case .result:
                referenceDetails
                if let result = model.presentation {
                    Text(result.headline).font(.title2.weight(.semibold))
                    EnvironmentComparisonView(result: result,
                        secureActions: model.showsSecureRecovery ? AnyView(EnvironmentSecureCheckStatus(
                            message: model.secureCoverageMessage ?? "SSH keys have not been checked.",
                            busy: model.secureBusy, available: model.canRetrySSHKeys,
                            customizable: model.canRetrySSHKeys, customize: model.customizeSSHKeys,
                            check: model.checkSSHKeys, cancel: model.cancel)) : nil).id(model.operationID)
                }
                if showsActions { EnvironmentStatusActions(model: model, runtime: runtime) }
            case .failed, .cancelled:
                OperationSummaryHeader(title: model.state == .cancelled ? "Check Cancelled" : "Needs Attention",
                    message: model.failure?.message ?? "No complete check is available.",
                    state: model.state == .cancelled ? .skipped : .attention, counters: [], suppliedMetrics: [], scopeSummary: "Read-only check")
                if showsActions { EnvironmentStatusActions(model: model, runtime: runtime) }
                referenceDetails
            }
        }.modifier(OperationLogPresenter(runtime: runtime))
            .sheet(item: Binding(get: { model.secureBusy ? model.secureChallenge : nil }, set: { _ in })) { challenge in
                CaptureSecureInputView(runtime: runtime, challenge: challenge, checking: true, checkResponse: model.respondToSecureCheck)
            }
            .sheet(isPresented: Binding(get: { model.showsSecureSelection }, set: { if !$0 { model.cancelSecureSelection() } })) {
                EnvironmentSecureSelectionView(model: model)
            }
    }

    @ViewBuilder private var referenceDetails: some View {
        if let bundle = model.reference?.bundle { Label(bundle.lastPathComponent, systemImage: "shippingbox").font(.headline) }
    }
}

struct EnvironmentStatusActions: View {
    @ObservedObject var model: EnvironmentStatusModel
    @ObservedObject var runtime: CoreRuntime
    var reviewInRestore: (() -> Void)? = nil
    var handoffBlocked = false
    private var busy: Bool { runtime.isActive || model.state == .running }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { actions(horizontal: true) }
            VStack(alignment: .leading, spacing: 8) { actions(horizontal: false) }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func actions(horizontal: Bool) -> some View {
        if let reference = runtime.operationLogReference(matching: model.operationID),
           OperationLogVisibility.status(model.state, active: runtime.isActive, reference: reference, terminal: !runtime.isActive) {
            OperationLogButton(runtime: runtime, reference: reference).fixedSize()
        } else if [.result, .failed, .cancelled].contains(model.state), !runtime.isActive {
            Text("Log unavailable").font(.caption).foregroundStyle(.secondary)
        }
        if model.state == .running {
            Button("Cancel") { model.cancel() }.disabled(runtime.stopping).fixedSize()
            if horizontal { Spacer() }
        } else {
            Button(model.reference == nil ? "Choose Saved Environment…" : "Choose a Different Environment…", action: chooseReference).disabled(busy).fixedSize()
            if model.state != .choose && horizontal { Spacer() }
            if model.restoreReviewBundle != nil, let reviewInRestore {
                Button("Review in Rebuild", action: reviewInRestore).buttonStyle(.bordered)
                    .disabled(busy || handoffBlocked).fixedSize()
            }
            if model.reference != nil {
                Button(model.state == .choose ? "Check This Mac" : "Check Again") { model.compare() }
                    .buttonStyle(.borderedProminent).disabled(busy).fixedSize()
            }
        }
    }
    private func chooseReference() {
        let panel = NSOpenPanel()
        panel.title = "Choose Saved Environment"
        panel.prompt = "Choose Saved Environment"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType(filenameExtension: "mbt") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        let selected: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { model.selectBundle(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: selected) }
        else { panel.begin(completionHandler: selected) }
    }
}

// Comparison retains its own truthful status vocabulary, using shared surfaces/disclosures.
struct EnvironmentComparisonView: View {
    let result: EnvironmentStatusPresentation
    var secureActions: AnyView? = nil
    var categoryExpansion: Binding<Set<String>>? = nil
    var settingsExpansion: Binding<Bool>? = nil
    var technicalExpansion: Binding<Bool>? = nil
    @ReferenceViewState<Set<String>> private var expandedCategories = []
    private var expandedIDs: Set<String> { categoryExpansion?.wrappedValue ?? expandedCategories }
    static func disclosureIDs(_ result: EnvironmentStatusPresentation) -> Set<String> {
        Set(visibleSections(result).flatMap(disclosureIDs(in:)))
    }
    static func disclosureIDs(in section: EnvironmentStatusSection) -> Set<String> {
        Set(section.entries.flatMap { entry in
            [entry.id] + entry.children.flatMap { [$0.id] + EnvironmentComparisonDomain.shellChildren($0).map(\.id) }
        })
    }
    private var treeExpansion: Binding<Set<String>> {
        Binding(get: { expandedIDs }, set: { ids in
            if let categoryExpansion { categoryExpansion.wrappedValue = ids } else { expandedCategories = ids }
        })
    }
    private var categoryCounts: [String: [ComparisonOutcome: Int]] {
        Dictionary(uniqueKeysWithValues: result.categories.map { category in
            (category.id, Dictionary(uniqueKeysWithValues: ComparisonOutcome.allCases.map {
                ($0, result.categoryCount($0, category: category))
            }))
        })
    }
    // Extras and explicit no-requirement coverage remain in the result/metrics.
    // They must not recreate absent Bundle domains in the comparison tree.
    static func visibleCategory(_ category: DisplayCategory) -> DisplayCategory {
        DisplayCategory(id: category.id, title: category.title, symbol: category.symbol,
            items: category.items.filter { ![.extra, .excluded, .noRequirement].contains($0.status) && !$0.id.hasPrefix("extra-availability:") })
    }
    static func visibleSections(_ result: EnvironmentStatusPresentation) -> [EnvironmentStatusSection] {
        result.sections.compactMap { section in
            let entries = section.entries.compactMap { entry -> EnvironmentStatusSection.Entry? in
                let category = visibleCategory(entry.category)
                guard !category.items.isEmpty else { return nil }
                return .init(category: category, children: entry.children.map(visibleCategory).filter { !$0.items.isEmpty })
            }
            return entries.isEmpty ? nil : .init(id: section.id, entries: entries)
        }
    }
    static func summaryOutcomes(_ result: EnvironmentStatusPresentation) -> [ComparisonSummaryOutcome] {
        ComparisonSummaryOutcome.allCases.filter { $0 == .needsAttention ? result.needsAttention : ($0.count(result) ?? 0) > 0 }
    }
    @Environment(\.workflowListViewport) private var pinnedList
    var body: some View {
        VStack(alignment: .leading, spacing: pinnedList ? 12 : 20) {
            EnvironmentComparisonMetricsLayout {
                ForEach(Self.summaryOutcomes(result)) { outcome in
                    ComparisonMetricCard(outcome: outcome, count: outcome.count(result), explanation: outcome.explanation(result))
                }
            }
            if !result.message.isEmpty && (result.needsAttention || result.counts["extra", default: 0] > 0 || result.counts["unverified", default: 0] > 0 || result.counts["unresolved", default: 0] > 0) {
                Text(result.message).font(.callout).foregroundStyle(.secondary)
            }
            Text("Details by Category").font(.headline).accessibilityAddTraits(.isHeader)
            let sections = Self.visibleSections(result)
            WorkflowList(spacing: 12) {
                ForEach(sections) { section in
                    WorkspaceSectionHeader.row(controls: AnyView(CaptureExpandButton(
                        ids: Self.disclosureIDs(in: section), title: section.id, expanded: treeExpansion))) {
                        WorkspaceSectionHeader(title: section.id)
                    }
                    VStack(spacing: 0) {
                        ForEach(section.entries) { entry in
                            EnvironmentComparisonDomain(category: entry.category, children: entry.children, technicalFacts: result.technicalFacts, coverageHelp: result.coverageHelp, counts: Dictionary(uniqueKeysWithValues: ComparisonOutcome.allCases.map { ($0, result.categoryCount($0, category: entry.category, children: entry.children)) }), expansion: WorkflowExpansion.binding(entry.id, in: treeExpansion), childExpansion: settingsExpansion, treeExpansion: treeExpansion,
                                categoryCounts: categoryCounts, technicalExpansion: technicalExpansion, secureActions: secureActions)
                            if entry.id != section.entries.last?.id { Divider() }
                        }
                    }.modifier(WorkspaceCardSurface())
                }
            }
            .contentMargins(.trailing, pinnedList ? 18 : 0, for: .scrollContent)
            .padding(.trailing, pinnedList ? -18 : 0)
        }
        .environment(\.comparisonCountSamples, Self.visibleSections(result).flatMap(\.entries).flatMap { entry in
            [Dictionary(uniqueKeysWithValues: ComparisonOutcome.allCases.map { ($0, result.categoryCount($0, category: entry.category, children: entry.children)) })]
                + entry.children.map { categoryCounts[$0.id] ?? [:] }
        })
    }
}

// Every depth receives the same row width. Only the title content carries indentation.
struct EnvironmentComparisonRowLayout: Layout {
    var depth = 0
    var itemIndent = false
    var spansStatusColumn = false
    static let statusLabelWidth: CGFloat = 152

    static func widths(_ width: CGFloat, minimumStatusWidth: CGFloat = 0) -> (text: CGFloat, status: CGFloat) {
        let available = max(0, width - 12)
        let status = min(available, max(minimumStatusWidth, min(240, max(160, available * 0.46))))
        return (available - status, status)
    }
    private func measuredColumns(_ width: CGFloat, subviews: Subviews) -> (text: CGFloat, status: CGFloat) {
        // The optional third child measures the same widest badge rail as the
        // trailing renderer. It is never placed. Keep the old width until that
        // rail needs more space; sibling headers and items use the same samples.
        let rail = subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified).width : 0
        let minimum = rail > 0 ? ceil(Self.statusLabelWidth + 8 + rail) : 0
        // The caller already reserves 16 pt at each edge and 14 + 12 pt for
        // disclosure (items reserve the same 26 pt). Do not count these twice.
        return Self.widths(width, minimumStatusWidth: minimum)
    }
    static func leadingInset(_ width: CGFloat, depth: Int, item: Bool) -> CGFloat {
        let step: CGFloat = widths(width).text < 180 ? 8 : 24
        return CGFloat(depth) * step + (item && depth > 0 ? 34 : 0)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? 520
        let width = proposed.isFinite ? max(0, proposed) : 520
        let rowWidth = spansStatusColumn ? max(0, width - 26) : width
        let columns = measuredColumns(rowWidth, subviews: subviews)
        let inset = Self.leadingInset(rowWidth, depth: depth, item: itemIndent)
        let text = subviews[0].sizeThatFits(.init(width: max(0, (spansStatusColumn ? width : columns.text) - inset), height: nil))
        if spansStatusColumn { return CGSize(width: width, height: text.height) }
        let status = subviews[1].sizeThatFits(.init(width: columns.status, height: nil))
        return CGSize(width: width, height: max(text.height, status.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rowWidth = spansStatusColumn ? max(0, bounds.width - 26) : bounds.width
        let columns = measuredColumns(rowWidth, subviews: subviews)
        let inset = Self.leadingInset(rowWidth, depth: depth, item: itemIndent)
        subviews[0].place(at: CGPoint(x: bounds.minX + inset, y: bounds.minY), anchor: .topLeading,
            proposal: .init(width: max(0, (spansStatusColumn ? bounds.width : columns.text) - inset), height: nil))
        if spansStatusColumn { return }
        subviews[1].place(at: CGPoint(x: bounds.maxX - columns.status, y: bounds.minY), anchor: .topLeading,
            proposal: .init(width: columns.status, height: nil))
    }
}

struct EnvironmentComparisonDomain: View {
    let category: DisplayCategory
    var children: [DisplayCategory] = []
    var technicalFacts: [String: [ComparisonTechnicalFact]] = [:]
    var coverageHelp: [String: String] = [:]
    var counts: [ComparisonOutcome: Int]? = nil
    var expansion: Binding<Bool>? = nil
    var childExpansion: Binding<Bool>? = nil
    var treeExpansion: Binding<Set<String>>? = nil
    var categoryCounts: [String: [ComparisonOutcome: Int]] = [:]
    var technicalExpansion: Binding<Bool>? = nil
    var depth = 0
    var secureActions: AnyView? = nil
    @ReferenceViewState<Bool> private var expanded = false
    private static func isSettings(_ category: DisplayCategory) -> Bool {
        category.id == DeveloperSelectionGroup.settingsID || (category.id == "shell-zsh" && category.title == DeveloperSelectionGroup.settingsTitle)
    }
    static func shellChildren(_ category: DisplayCategory) -> [DisplayCategory] {
        if category.id == DeveloperSelectionGroup.integrationsID {
            return ShellIntegration.allCases.compactMap { provider in
                let items = category.items.filter { ShellIntegration.provider($0.id) == provider }
                return items.isEmpty ? nil : DisplayCategory(id: provider.id, title: provider.rawValue, symbol: "terminal", items: items)
            }
        }
        if isSettings(category) {
            return ShellSettingGroup.sections(category.items, by: \.shellSettingGroup).map { group, items in
                DisplayCategory(id: group.disclosureID, title: group.title, symbol: "list.bullet",
                    items: items.sorted { $0.title < $1.title })
            }
        }
        guard ["shell-zsh", ShellCommandPresentation.commandsID].contains(category.id), category.items.contains(where: {
            $0.id.hasPrefix("shell-zsh:shell-alias:") || $0.id.hasPrefix("shell-zsh:shell-function:") || $0.id.hasPrefix("shell-zsh:shell-script:")
        }) else { return [] }
        let scripts = category.items.filter { $0.id.hasPrefix("shell-zsh:shell-script:") }
        let environment = category.items.filter { CoreCaptureInventoryRow.Item.isEnvironmentID(String($0.id.dropFirst("shell-zsh:".count))) }
        let environmentIDs = Set(environment.map(\.id))
        let aliases = category.items.filter { !$0.id.hasPrefix("shell-zsh:shell-script:") && !environmentIDs.contains($0.id) }
        return [(ShellCommandPresentation.aliasesID, "Aliases & Functions", "terminal", aliases),
                (ShellCommandPresentation.scriptsID, "Scripts", "applescript", scripts),
                (DeveloperSelectionGroup.environmentID, "Variables & PATH", "list.bullet.rectangle", environment.filter { !$0.id.hasPrefix("shell-zsh:shell-setting:") && ShellIntegration.provider($0.id) == nil }),
                (DeveloperSelectionGroup.settingsID, DeveloperSelectionGroup.settingsTitle, "slider.horizontal.3", environment.filter { $0.id.hasPrefix("shell-zsh:shell-setting:") }),
                (DeveloperSelectionGroup.integrationsID, DeveloperSelectionGroup.integrationsTitle, "terminal", environment.filter { ShellIntegration.provider($0.id) != nil })].compactMap { id, title, symbol, items in
            items.isEmpty ? nil : DisplayCategory(id: id, title: title, symbol: symbol, items: items)
        }
    }
    private var childCategories: [DisplayCategory] { children.isEmpty ? Self.shellChildren(category) : children }
    var body: some View {
        let disclosure = expansion ?? $expanded
        Group {
            if let help = coverageHelp[category.id] {
                VStack(alignment: .leading, spacing: 0) {
                    SelectionCategoryDisclosureStyle.header(expanded: disclosure.wrappedValue, toggle: { disclosure.wrappedValue.toggle() }) {
                        header {
                            HStack(spacing: 8) {
                                Button { disclosure.wrappedValue.toggle() } label: { title }.buttonStyle(.plain)
                                    .accessibilityValue(disclosure.wrappedValue ? "Expanded" : "Collapsed")
                                ContextualHelpButton(id: "check.help." + category.id, title: category.title,
                                    description: help, hint: "Explains what Check verified.")
                            }
                        }
                    }
                    if disclosure.wrappedValue { content }
                }
            } else {
                DisclosureGroup(isExpanded: disclosure) { content } label: { header { title } }
                    .disclosureGroupStyle(TaskDisclosureStyle(contentTrailingInset: 0))
            }
        }.padding(.horizontal, depth == 0 ? 16 : 0)
    }
    private func header<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        EnvironmentComparisonRowLayout(depth: depth) {
            label()
            domainStatus
            countRail
        }.padding(.vertical, 6)
    }
    private var content: some View {
        let groups = sharedObservationGroups
        let sharedIDs = Set(groups.filter(\.suppressLeafExplanation).flatMap(\.ids))
        return VStack(alignment: .leading, spacing: 0) {
            if !childCategories.isEmpty {
                ForEach(childCategories) { child in
                    EnvironmentComparisonDomain(category: child, technicalFacts: technicalFacts, coverageHelp: coverageHelp,
                        counts: categoryCounts[child.id] ?? Dictionary(uniqueKeysWithValues: ComparisonOutcome.allCases.map { outcome in
                            (outcome, child.items.filter { item in
                                switch outcome {
                                case .match: item.status == .matching
                                case .missing: item.status == .missing
                                case .different: item.status == .different
                                case .needsAttention: [.attention, .unresolved, .unverified, .unsupported].contains(item.status)
                                case .notApplicable: item.status == .noRequirement
                                }
                            }.count)
                        }),
                        expansion: childExpansion ?? treeExpansion.map { WorkflowExpansion.binding(child.id, in: $0) },
                        treeExpansion: treeExpansion, categoryCounts: categoryCounts,
                        technicalExpansion: technicalExpansion, depth: depth + 1, secureActions: secureActions)
                }
            }
            if childCategories.isEmpty || Self.isSettings(category) {
                if category.id == "secure-ssh-identities", let secureActions {
                    secureActions.padding(.leading, CGFloat(depth + 1) * 24 + 34).padding(.vertical, 8)
                }
                ForEach(groups, id: \.message) { group in
                    Text(group.message)
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
                }
                let items = EnvironmentComparisonView.visibleCategory(category).items
                // Keep rows without optional Check metadata visible directly under Settings.
                ForEach(childCategories.isEmpty ? items : items.filter { $0.shellSettingGroup == nil }) { item in
                    EnvironmentComparisonItem(item: item, facts: technicalFacts[item.id] ?? [],
                        depth: depth + 1, technicalExpansion: technicalExpansion, suppressExplanation: sharedIDs.contains(item.id),
                        coverageHelp: coverageHelp[item.id])
                }
            }
        }.padding(.vertical, 4)
    }
    private var showsStatus: Bool {
        Self.showsAggregateStatus(category, children: childCategories, expanded: expansion?.wrappedValue ?? expanded)
    }
    static func showsAggregateStatus(_ category: DisplayCategory, children: [DisplayCategory] = [], expanded: Bool) -> Bool {
        guard expanded, !children.isEmpty else { return true }
        let visible = EnvironmentComparisonView.visibleCategory(category)
        let descendants = children.map(EnvironmentComparisonView.visibleCategory)
        let items = descendants.flatMap(\.items)
        guard Set(visible.items.map(\.id)) == Set(items.map(\.id)),
              visible.items.allSatisfy({ item in items.contains { $0.id == item.id && $0.status == item.status } }) else { return true }
        return !descendants.contains { $0.comparisonStatusText == visible.comparisonStatusText }
    }
    private var title: some View {
        HStack(spacing: 12) {
            WorkspaceCategoryIcon(symbol: category.symbol, domainID: category.id)
            Text(category.id == "shell-zsh" ? category.title : category.id == "ssh-configuration" ? "SSH Configuration" : DeveloperSelectionGroup.label(category.id, fallback: category.title)).font(.body.weight(.medium))
        }.accessibilityElement(children: .combine)
            .accessibilityValue(showsStatus ? "" : EnvironmentComparisonView.visibleCategory(category).comparisonStatusText)
    }
    var sharedObservationFailure: Bool { !sharedObservationItemIDs.isEmpty }
    var sharedObservationItemIDs: Set<String> { Set(sharedObservationGroups.flatMap(\.ids)) }
    private var sharedObservationGroups: [(message: String, ids: [String], suppressLeafExplanation: Bool)] {
        guard childCategories.isEmpty else { return [] }
        let items = EnvironmentComparisonView.visibleCategory(category).items
        var cli: [String] = [], observation: [String] = []
        var observationPredicate: String?
        for item in items {
            guard let facts = technicalFacts[item.id], facts.count == 1,
                  let fact = facts.first, let predicate = fact.predicate else { continue }
            if category.id == "vscode-extensions", fact.vscodeCLIUnavailable {
                cli.append(item.id)
            } else if item.status == .unverified, fact.result == "unverified", fact.reason == "observation_failed",
                      fact.phase == "observation", fact.support == "supported", fact.codes == ["observation_failed"] {
                if observationPredicate == nil { observationPredicate = predicate }
                if observationPredicate == predicate { observation.append(item.id) }
            }
        }
        return [(ComparisonTechnicalFact.vscodeCLIMessage, cli, false),
                (category.id.hasPrefix("homebrew-") ? "Couldn’t read Homebrew state." : "Couldn’t read the current state of this category.", observation, true)]
            .filter { $0.1.count > 1 }
    }
    static func visibleOutcomes(_ counts: [ComparisonOutcome: Int]) -> [ComparisonOutcome] {
        ComparisonOutcome.allCases.filter { counts[$0, default: 0] > 0 }
    }
    static func badgeCounts(_ counts: [ComparisonOutcome: Int]) -> [(String, Int, Color)] {
        [("Match", counts[.match, default: 0], ComparisonOutcome.match.tint),
         ("Differences Found", counts[.different, default: 0] + counts[.missing, default: 0], ComparisonOutcome.different.tint),
         ("Not Applicable", counts[.notApplicable, default: 0], ComparisonOutcome.notApplicable.tint),
         ("Needs Attention", counts[.needsAttention, default: 0], ComparisonOutcome.needsAttention.tint)]
            .filter { $0.1 > 0 }
    }
    static func summaryStatus(_ category: DisplayCategory) -> DisplayStatus {
        return EnvironmentComparisonView.visibleCategory(category).comparisonStatus
    }
    private var status: DisplayStatus { Self.summaryStatus(category) }
    @Environment(\.comparisonCountSamples) private var countSamples
    private var countRail: some View {
        WorkflowCountRailReference(groups: ([counts ?? [:]] + countSamples).map { Self.badgeCounts($0).map(\.1) })
    }
    @ViewBuilder private var domainStatus: some View {
        if let counts {
            WorkflowTrailingLayout(showsCounts: !Self.badgeCounts(counts).isEmpty, showsChevron: false, statusWidth: EnvironmentComparisonRowLayout.statusLabelWidth) {
                statusLabel
                badges(counts)
                Color.clear.frame(width: 0, height: 0)
                countRail
            }
        } else { statusLabel }
    }
    private func badges(_ counts: [ComparisonOutcome: Int]) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.badgeCounts(counts), id: \.0) { label, count, tint in
                WorkflowCountPill(count: count, label: label, tint: tint)
            }
        }
    }
    private var statusLabel: some View {
        EnvironmentComparisonStatusLabel(status: status,
            title: EnvironmentComparisonView.visibleCategory(category).comparisonStatusText)
            .opacity(showsStatus ? 1 : 0).accessibilityHidden(!showsStatus)
    }
}

private struct ComparisonCountSamplesKey: EnvironmentKey {
    static let defaultValue: [[ComparisonOutcome: Int]] = []
}
extension EnvironmentValues {
    var comparisonCountSamples: [[ComparisonOutcome: Int]] {
        get { self[ComparisonCountSamplesKey.self] }
        set { self[ComparisonCountSamplesKey.self] = newValue }
    }
}

struct EnvironmentComparisonItem: View {
    let item: DisplayItem
    var facts: [ComparisonTechnicalFact] = []
    var depth = 0
    var technicalExpansion: Binding<Bool>? = nil
    var suppressExplanation = false
    var coverageHelp: String? = nil
    @Environment(\.comparisonCountSamples) private var countSamples
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            EnvironmentComparisonRowLayout(depth: depth, itemIndent: true) {
                VStack(alignment: .leading, spacing: 4) {
                    if let coverageHelp {
                        HStack(spacing: 8) {
                            Text(item.title)
                            ContextualHelpButton(id: "check.help." + item.id, title: item.title, description: coverageHelp,
                                hint: "Shows coverage details without changing this Mac.")
                        }
                    } else { Text(item.title).distinctHelp(item.pathHelp, label: item.title) }
                    if !suppressExplanation, let explanation = item.comparisonExplanation {
                        Text(explanation).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if item.isNormalComparisonMatch {
                    MatchedLeafIndicator()
                } else { EnvironmentComparisonStatusLabel(status: item.status, title: item.id.hasPrefix("secure-check:unchecked") ? "Not checked" : nil,
                    showsTitle: !(item.status == .attention && !suppressExplanation && item.comparisonExplanation != nil)) }
                WorkflowCountRailReference(groups: countSamples.map { EnvironmentComparisonDomain.badgeCounts($0).map(\.1) })
            }.padding(.trailing, 26)
        }.padding(.vertical, 7).frame(minHeight: 28)
    }
}

// Status owns one palette for summary, category, leaf and badge presentation.
enum EnvironmentComparisonPalette {
    static func color(for status: DisplayStatus) -> Color {
        switch status {
        case .matching, .verified: RestoreStatusTone.success.color
        case .missing, .different: .red
        case .unverified, .unresolved, .attention, .unsupported: .orange
        default: .secondary
        }
    }
}

private struct EnvironmentComparisonStatusLabel: View {
    let status: DisplayStatus
    var title: String? = nil
    var showsTitle = true
    var body: some View {
        Group {
            if showsTitle { Label(title ?? status.rawValue, systemImage: status.symbol) }
            else {
                Label(title ?? status.rawValue, systemImage: status.symbol).labelStyle(.iconOnly)
                    .accessibilityElement(children: .ignore).accessibilityLabel(title ?? status.rawValue)
            }
        }.font(.callout).foregroundStyle(EnvironmentComparisonPalette.color(for: status))
    }
}

enum ComparisonOutcome: String, CaseIterable, Identifiable {
    case match, different, missing, notApplicable, needsAttention
    var id: String { rawValue }
    var title: String {
        switch self { case .match: "Match"; case .different: "Different"; case .missing: "Missing"; case .notApplicable: "Not Applicable"; case .needsAttention: "Needs Attention" }
    }
    var status: DisplayStatus {
        switch self { case .match: .matching; case .different: .different; case .missing: .missing; case .notApplicable: .noRequirement; case .needsAttention: .attention }
    }
    var tint: Color {
        EnvironmentComparisonPalette.color(for: status)
    }
    var symbol: String {
        switch self { case .match: "checkmark.circle.fill"; case .different: "exclamationmark.triangle.fill"; case .missing: "xmark.circle.fill"; case .notApplicable: "minus.circle.fill"; case .needsAttention: "questionmark.circle.fill" }
    }
    var explanation: String {
        switch self { case .match: ""; case .different: "Checks differ"; case .missing: "Not found on this Mac"; case .notApplicable: "No requirement in selected scope"; case .needsAttention: "Unsupported or incomplete checks" }
    }
    func count(_ result: EnvironmentStatusPresentation) -> Int {
        switch self {
        case .match: result.counts["matching"] ?? 0
        case .different: result.counts["differing"] ?? 0
        case .missing: result.counts["missing"] ?? 0
        case .notApplicable: result.categories.flatMap(\.items).filter { $0.status == .noRequirement }.count
        case .needsAttention: result.attentionCount ?? 0
        }
    }
}

// Summary aggregation does not change the separate category/leaf outcomes above.
enum ComparisonSummaryOutcome: String, CaseIterable, Identifiable {
    case match, differences, notApplicable, needsAttention
    var id: String { rawValue }
    private var outcome: ComparisonOutcome {
        switch self {
        case .match: .match
        case .differences: .different
        case .notApplicable: .notApplicable
        case .needsAttention: .needsAttention
        }
    }
    var title: String { self == .differences ? "Differences Found" : outcome.title }
    var tint: Color { outcome.tint }
    var symbol: String { outcome.symbol }
    func count(_ result: EnvironmentStatusPresentation) -> Int? {
        switch self {
        case .differences: ComparisonOutcome.different.count(result) + ComparisonOutcome.missing.count(result)
        case .needsAttention: result.attentionCount
        default: outcome.count(result)
        }
    }
    func explanation(_ result: EnvironmentStatusPresentation) -> String {
        if self == .needsAttention, let breakdown = result.attentionBreakdown { return breakdown }
        guard self == .differences else { return outcome.explanation }
        return [ComparisonOutcome.different, .missing].compactMap { kind in
            let count = kind.count(result)
            return count > 0 ? "\(count) \(kind.title)" : nil
        }.joined(separator: " · ")
    }
}

struct ComparisonMetricCard: View {
    let outcome: ComparisonSummaryOutcome
    let count: Int?
    let explanation: String
    var body: some View {
        WorkspaceMetricCard(title: outcome.title, value: count.map(String.init), symbol: outcome.symbol,
            tint: outcome.tint, explanation: explanation.isEmpty ? nil : explanation)
            .accessibilityLabel(outcome.title + (explanation.isEmpty ? "" : ". " + explanation))
            .accessibilityAddTraits(.isStaticText)
    }
}

// Status owns this layout: only applicable metrics, with no empty placeholder slots.
struct EnvironmentComparisonMetricsLayout: Layout {
    static func columns(_ width: CGFloat, count: Int) -> Int {
        guard width.isFinite else { return max(1, count) }
        return Int(max(1, min(CGFloat(count), (width + 10) / 190)))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let proposed = proposal.width ?? 785
        let width = proposed.isFinite ? max(0, proposed) : CGFloat(subviews.count) * 190 - 10
        let columns = Self.columns(width, count: subviews.count)
        let itemWidth = max(0, (width - CGFloat(columns - 1) * 10) / CGFloat(columns))
        let height = subviews.map { $0.sizeThatFits(.init(width: itemWidth, height: nil)).height }.max() ?? 0
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: CGFloat(rows) * height + CGFloat(rows - 1) * 10)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.columns(bounds.width, count: subviews.count)
        let width = (bounds.width - CGFloat(columns - 1) * 10) / CGFloat(columns)
        let height = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }.max() ?? 0
        for (index, view) in subviews.enumerated() {
            let rowStart = (index / columns) * columns
            let rowColumns = min(columns, subviews.count - rowStart)
            let rowWidth = (bounds.width - CGFloat(rowColumns - 1) * 10) / CGFloat(rowColumns)
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index % columns) * (rowWidth + 10), y: bounds.minY + CGFloat(index / columns) * (height + 10)),
                anchor: .topLeading, proposal: .init(width: rowWidth, height: height))
        }
    }
}
