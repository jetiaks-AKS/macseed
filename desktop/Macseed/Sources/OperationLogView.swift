import AppKit
import Combine
import SwiftUI

private typealias LogViewState<Value> = SwiftUI.State<Value>
struct OperationLogRow: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let operation: UUID
        let revision: UUID
        let ordinal: Int
    }
    let id: ID
    let record: OperationLogRecord
}
private struct OperationLogOpenKey: EnvironmentKey {
    static let defaultValue: ((UUID?) -> Void)? = nil
}
extension EnvironmentValues {
    var openOperationLog: ((UUID?) -> Void)? {
        get { self[OperationLogOpenKey.self] }
        set { self[OperationLogOpenKey.self] = newValue }
    }
}
// One standard native window shared by all entry points. Closing it cancels
// only its reader; CoreRuntime remains owned by the application.
@MainActor final class OperationLogWindowController: NSWindowController, NSWindowDelegate {
    static let shared = OperationLogWindowController()
    static let minimumContentSize = NSSize(width: 800, height: 480)
    private var model: OperationLogViewerModel?
    private var runtime: CoreRuntime?
    private var toolbarActions: OperationLogToolbar?
    // Remember the explicit sidebar choice across opens, without retaining a reader
    // or using the last selection to route a new window.
    private var savedLayout = LogHistoryLayout()
    private var closedSelectionID: UUID?
    var selectedOperationID: UUID? { model?.selectedID ?? closedSelectionID }
    init() { super.init(window: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // Apply once after restoring the frame and installing the toolbar and host.
    // Keep the top left corner where possible, including on secondary screens.
    static func enforceMinimumSize(_ window: NSWindow) {
        let frame = window.frame
        let screen = window.screen
        window.contentMinSize = minimumContentSize
        var content = window.contentRect(forFrameRect: frame)
        content.size.width = max(content.width, minimumContentSize.width)
        content.size.height = max(content.height, minimumContentSize.height)
        var expanded = window.frameRect(forContentRect: content)
        expanded.origin = NSPoint(x: frame.minX, y: frame.maxY - expanded.height)
        if let visible = screen?.visibleFrame {
            expanded.origin.x = max(visible.minX, min(expanded.minX, visible.maxX - expanded.width))
            expanded.origin.y = min(visible.maxY - expanded.height, max(expanded.minY, visible.minY))
        }
        let constrained = window.constrainFrameRect(expanded, to: screen)
        if constrained != window.frame { window.setFrame(constrained, display: false) }
    }

    func open(runtime: CoreRuntime, target: UUID?, events: LogVisit.Events? = nil) {
        if let window, self.runtime === runtime, let model {
            // Settings only brings an existing viewer forward. Re-routing would
            // restart inspections and disturb the current history position.
            if target != nil || events != nil || (!window.isVisible && !window.isMiniaturized) {
                model.route(target, events: events)
            }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        model?.close()
        let reader = OperationLogViewerModel(store: runtime.operationLogStore, target: target,
                                             layout: model?.layout ?? savedLayout)
        closedSelectionID = nil
        model = reader; self.runtime = runtime
        if let events { reader.openEvents(events) }
        if window == nil {
            let native = OperationLogWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            native.title = "Operation Logs"
            native.isReleasedWhenClosed = false
            native.contentMinSize = Self.minimumContentSize
            native.center()
            #if !MACSEED_TESTS
            native.setFrameAutosaveName("MacseedOperationLogs")
            #endif
            native.delegate = self
            window = native
        }
        if let window {
            toolbarActions = OperationLogToolbar(window: window, model: reader)
            window.contentView = NSHostingView(rootView: OperationLogSheet(runtime: runtime, target: target, model: reader))
            Self.enforceMinimumSize(window)
            window.makeKeyAndOrderFront(nil)
        }
    }
    func windowWillClose(_ notification: Notification) {
        closedSelectionID = model?.selectedID
        if let model { savedLayout = model.layout }
        model?.close()
        // Detach hosting content so SwiftUI cancels its polling task as well.
        window?.contentView = nil
        model = nil; runtime = nil; toolbarActions = nil
    }
}

// Window-local shortcuts never replace Find in the app or in a report sheet.
@MainActor final class OperationLogWindow: NSWindow {
    weak var viewer: OperationLogViewerModel?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow, attachedSheet == nil, event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "f", let viewer, viewer.selectedID != nil,
           viewer.diagnosticRequest == nil {
            viewer.findRequest = UUID()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor final class OperationLogToolbar: NSObject, NSToolbarDelegate {
    private weak var model: OperationLogViewerModel?
    private let history = NSToolbarItem.Identifier("LogHistory")
    private let title = NSToolbarItem.Identifier("LogTitle")
    private let report = NSToolbarItem.Identifier("LogReport")
    private weak var historyButton: NSButton?
    private weak var reportButton: NSButton?
    private var observation: AnyCancellable?

    init(window: NSWindow, model: OperationLogViewerModel) {
        self.model = model
        super.init()
        let toolbar = NSToolbar(identifier: "OperationLogs")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        window.toolbar = toolbar
        (window as? OperationLogWindow)?.viewer = model
        observation = model.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.updateButtons() }
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [history, title, .flexibleSpace, report]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == title {
            let item = NSToolbarItem(itemIdentifier: id)
            let label = NSTextField(labelWithString: "Operation Logs")
            label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            item.label = label.stringValue
            item.view = label
            return item
        }
        guard id == history || id == report else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = id == history ? "History" : "Report"
        let button = NSButton(title: id == history ? "" : item.label, target: self,
                              action: id == history ? #selector(showHistory) : #selector(showReport))
        button.image = NSImage(systemSymbolName: id == history ? "sidebar.left" : "doc.text", accessibilityDescription: nil)
        button.imagePosition = id == history ? .imageOnly : .imageLeading
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.toolTip = id == history ? model?.layout.button : "Diagnostic Report"
        button.setAccessibilityLabel(button.toolTip)
        if id == report { reportButton = button } else { historyButton = button }
        updateButtons()
        item.view = button
        item.autovalidates = false
        return item
    }
    private func updateButtons() {
        guard let model else { return }
        if let button = historyButton {
            button.toolTip = model.layout.button
            button.setAccessibilityLabel(model.layout.button)
        }
        reportButton?.isEnabled = model.canReport
    }
    @objc private func showHistory() { model?.toggleHistory() }
    @objc private func showReport() {
        guard let model, model.canReport else { return }
        model.openReport()
    }
}

struct OperationLogPresenter: ViewModifier {
    @ObservedObject var runtime: CoreRuntime
    @Environment(\.openOperationLog) private var parentOpen
    func body(content: Content) -> some View {
        content.environment(\.openOperationLog, parentOpen ?? { OperationLogWindowController.shared.open(runtime: runtime, target: $0) })
    }
}

enum OperationLogVisibility {
    static func capture(_ state: CaptureFlowState, active: Bool, reference: OperationLogReference?, failure: CaptureFailure? = nil, terminal: Bool = false) -> Bool {
        // A local destination failure did not launch a new Core operation.
        if !terminal || failure == .invalidDestination { return false }
        return final([.result, .failed, .cancelled].contains(state), active: active, reference: reference,
              allowed: [.capturePrepare, .captureExecute])
    }
    static func status(_ state: EnvironmentStatusState, active: Bool, reference: OperationLogReference?, terminal: Bool = false) -> Bool {
        guard terminal else { return false }
        return visible(final: state == .result || state == .failed || state == .cancelled, active: active, reference: reference, operation: .environmentCompare)
    }
    static func restore(_ state: RestoreFlowState, active: Bool, reference: OperationLogReference?, terminal: Bool = false, failedOperation: Bool = false) -> Bool {
        guard terminal else { return false }
        if state == .result { return visible(final: true, active: active, reference: reference, operation: .restoreExecute) }
        let allowed: Set<CoreOperation> = [.review, .failed, .cancelled].contains(state)
            ? [.bundleInspect, .restorePrepare, .secureRestoreCompare] : [.restorePrepare, .secureRestoreCompare]
        let failure = [.failed, .cancelled].contains(state)
            || (failedOperation && [.review, .preview, .confirming].contains(state))
        return final(failure,
            active: active, reference: reference, allowed: allowed)
    }
    private static func final(_ terminal: Bool, active: Bool, reference: OperationLogReference?, allowed: Set<CoreOperation>) -> Bool {
        terminal && !active && reference.map { allowed.contains($0.operation) } == true
    }
    static func visible(final: Bool, active: Bool, reference: OperationLogReference?, operation: CoreOperation) -> Bool {
        final && !active && reference?.operation == operation
    }
}

struct OperationLogReport: Sendable {
    var activity = LogActivity()
    var source: OperationLogCursor?
    func checkSource(_ cursor: OperationLogCursor) throws {
        if let source, source.device != cursor.device || source.inode != cursor.inode {
            throw OperationLogError.unsafeStorage
        }
    }
    var loading = true
    var unavailable = false
    var damaged = false {
        didSet {
            if damaged { withholdSummary() }
        }
    }
    mutating func withholdSummary() {
        incomplete = true
        summaries.removeAll()
        keys.removeAll { $0.kind == .finish }
    }
    var incomplete = false
    var truncated = false
    var keys: [OperationLogRecord] = []
    var summaries: [OperationLogRecord] = []
    // Keep identities local. Only the closed label is rendered.
    struct Issue: Sendable, Equatable {
        var domain: String?
        var owner: String?
        var identity: String
        var code: String?
        var label: String
        var priority: Int
        var guidance: String?
        var facts = OperationLogFacts()
        var locations: [LogPosition] = []
    }
    private(set) var issues: [Issue] = []
    private(set) var effects: Set<String> = []
    private(set) var conflictingResult = false
    var checkedFinish: OperationLogRecord? {
        guard !damaged, !conflictingResult else { return nil }
        return summaries.last { $0.kind == .finish }
    }
    var overflow = 0
    var keyOverflow = 0
    var verificationIssues: [String: String] {
        guard !conflictingResult else { return [:] }
        let totals = OperationLogPresentation.totals(summaries)
        guard !totals.conflict, let counts = totals.counts["verification"] else { return [:] }
        var result: [String: String] = [:]
        for (key, label) in ["mismatch_count": "item did not match", "unsupported_count": "unsupported requirement",
                             "unresolved_count": "unresolved requirement", "unverified_count": "unverified requirement",
                             "warning_count": "warning", "error_count": "error"] {
            guard let count = counts[key], count > 0 else { continue }
            result[key] = key == "mismatch_count" ? "Verification: \(count) \(count == 1 ? "item" : "items") did not match" :
                "Verification: \(count) \(label)\(count == 1 ? "" : "s")"
        }
        return result
    }
    private mutating func retain(_ issue: Issue) {
        if issue.owner != nil, let index = issues.firstIndex(where: { $0.identity == issue.identity }) {
            if let link = issue.locations.first, !issues[index].locations.contains(link) {
                if issues[index].locations.count < 8 { issues[index].locations.append(link) }
                else { overflow += 1 }
            }
            return
        }
        if issues.count == 64 {
            overflow += 1
            // Later primary causes must survive a flood of repeated summaries
            // or secondary warnings. Prefer a new domain over another example.
            guard let lowest = issues.map(\.priority).min(), issue.priority >= lowest else { return }
            let domains = Dictionary(grouping: issues, by: \.domain)
            let byLabel = Dictionary(grouping: issues, by: \.label)
            let repeatIndex = issues.lastIndex { $0.priority == lowest && (byLabel[$0.label]?.count ?? 0) > 1 }
            let duplicate = repeatIndex ?? issues.lastIndex { $0.priority == lowest && (domains[$0.domain]?.count ?? 0) > 1 }
            guard issue.priority > lowest || (byLabel[issue.label] == nil && repeatIndex != nil) || (domains[issue.domain] == nil && duplicate != nil),
                  let victim = duplicate ?? issues.lastIndex(where: { $0.priority == lowest }) else { return }
            issues.remove(at: victim)
        }
        issues.append(issue)
    }
    mutating func receive(_ record: OperationLogRecord) {
        guard OperationLogSanitizer.valid(record) else { damaged = true; return }
        let position = LogPosition(record, activity.count)
        activity.receive(record)
        incomplete = incomplete || record.omitted == true || record.incomplete == true
        truncated = truncated || record.client == .truncated || (record.losses?["truncated"] ?? 0) > 0
        if record.kind == .header || record.kind == .finish || ["result", "completed", "failed", "cancelled"].contains(record.eventType ?? "") {
            if summaries.count < 32 { summaries.append(record) }
            let totals = OperationLogPresentation.totals(summaries)
            if !totals.invalidScopes.isEmpty { incomplete = true }
            if totals.conflict {
                conflictingResult = true
                incomplete = true
            }
        }
        for facts in [record.facts].compactMap({ $0 }) + (record.evidence ?? []) {
            let effect = OperationLogPresentation.effects(facts)
            if !effect.isEmpty && !effects.contains(effect) {
                if effects.count < 32 { effects.insert(effect) }
                else { overflow += 1 }
            }
        }
        for var issue in OperationLogPresentation.issues(record) {
            issue.locations = [position]
            retain(issue)
        }
        if LogActivity.milestone(record) {
            if keys.count >= 32 { keys.remove(at: keys.first?.kind == .header ? 1 : 0); keyOverflow += 1 }
            keys.append(record)
        }
    }
}
private struct OperationLogReportBatch: Sendable {
    var report: OperationLogReport
    var cursor: OperationLogCursor?
    var changed: Bool
}

private struct OperationLogSelection {
    var report = OperationLogReport()
    var reading = LogReadingState()
    var requestedEvents: LogVisit.Events?
    var selectedID: UUID?
    var generation = UUID()
    var rows: [OperationLogRow] = []
    var finish: OperationLogRecord?
    var pendingTailID: OperationLogRow.ID?
    var unavailable = false
    var incomplete = true
    var truncated = false
    var hasMore = false
    var earlierEvents = false
    var following = true
}

@MainActor final class OperationLogViewerModel: ObservableObject {
    nonisolated static let visibleLimit = 512
    @Published var findRequest = UUID()
    @Published private(set) var layout: LogHistoryLayout
    @Published private(set) var historyLoading = false
    @Published private(set) var historyLoaded = false
    let historyBrowser = LogHistoryBrowser()
    private var activeHistoryID: UUID?
    private var requestedRow: UUID?

    func updateActiveHistory(_ id: UUID?) {
        activeHistoryID = id
        historyBrowser.update(history, selected: selectedID, active: id)
    }
    private var visits: [UUID: LogVisit] = [:]
    private var fractions: [UUID: String] = [:]
    var reading: LogReadingState { selection.reading }
    var canReport: Bool {
        !closed && !clearing && selectedID != nil && !report.loading && !report.unavailable &&
            report.activity.header?.storageID == selectedID
    }
    func toggleHistory() {
        layout.toggle()
    }
    func pick(_ id: UUID) {
        guard history.contains(where: { $0.id == id }) else { return }
        requestedRow = nil
        if !historyBrowser.visible.contains(id) { historyBrowser.reveal(id) }
        select(id)
    }
    func openEvents(_ events: LogVisit.Events) {
        guard selectedID != nil, !report.unavailable else { return }
        if report.loading { selection.requestedEvents = events }
        else { reading.open(events) }
    }
    func route(_ target: UUID?, events: LogVisit.Events? = nil) {
        if let target {
            requestedRow = history.contains { $0.id == target } ? nil : target
            historyBrowser.reveal(target)
            select(target)
        }
        if let events { openEvents(events) }
        requestHistory()
    }

    nonisolated private static func fraction(_ report: OperationLogReport) -> String? {
        guard report.activity.header?.operation == .restoreExecute else { return nil }
        let overview = LogOverview(report: report, active: false)
        guard overview.matched != nil, let counts = overview.totals.counts["verification"],
              let verified = counts["verified_count"], let total = counts["selected_count"] else { return nil }
        return "\(verified)/\(total)"
    }
    func matches(_ entry: OperationLogHistory) -> String? {
        guard entry.header.operation == .restoreExecute else { return nil }
        if entry.id == selectedID { return Self.fraction(report) }
        return fractions[entry.id]
    }

    // Visible rows and explicit batches of pending filter results share the
    // same serial queue and paged finish proof.
    private var pendingInspections: [OperationLogHistory] = []
    private var inspector: Task<Void, Never>?
    private var historyRequest = UUID()
    private func stopInspections() {
        pendingInspections.removeAll()
        inspector?.cancel(); inspector = nil
    }
    func cancelInspection(_ id: UUID) { pendingInspections.removeAll { $0.id == id } }
    func scheduleInspection(_ entry: OperationLogHistory) {
        guard !closed, entry.needsInspection, entry.id != activeHistoryID,
              entry.id != selectedID || reportTask == nil,
              !pendingInspections.contains(where: { $0.id == entry.id }) else { return }
        pendingInspections.append(entry)
        guard inspector == nil else { return }
        inspector = Task {
            defer { if !Task.isCancelled { inspector = nil } }
            while !Task.isCancelled && !pendingInspections.isEmpty {
                let item = pendingInspections.removeFirst()
                if history.contains(where: { $0.id == item.id && $0.needsInspection }) { await inspectHistory(item) }
            }
        }
    }
    @Published var diagnosticRequest: DiagnosticReportRequest?
    @Published private(set) var historyFailed = false
    @Published private(set) var history: [OperationLogHistory] = []
    @Published private var selection = OperationLogSelection()
    @Published private(set) var clearing = false
    var report: OperationLogReport { selection.report }
    private var reportCursor: OperationLogCursor?
    private var reportTask: Task<Void, Never>?
    private var reportWorker: Task<OperationLogReportBatch, Error>?
    private(set) var selectedID: UUID? {
        get { selection.selectedID }
        set { selection.selectedID = newValue }
    }
    private(set) var generation: UUID {
        get { selection.generation }
        set { selection.generation = newValue }
    }
    private(set) var rows: [OperationLogRow] {
        get { selection.rows }
        set { selection.rows = newValue }
    }
    private(set) var finish: OperationLogRecord? {
        get { selection.finish }
        set { selection.finish = newValue }
    }
    private(set) var unavailable: Bool {
        get { selection.unavailable }
        set { selection.unavailable = newValue }
    }
    private(set) var incomplete: Bool {
        get { selection.incomplete }
        set { selection.incomplete = newValue }
    }
    private(set) var truncated: Bool {
        get { selection.truncated }
        set { selection.truncated = newValue }
    }
    private(set) var hasMore: Bool {
        get { selection.hasMore }
        set { selection.hasMore = newValue }
    }
    private(set) var earlierEvents: Bool {
        get { selection.earlierEvents }
        set { selection.earlierEvents = newValue }
    }
    private(set) var following: Bool {
        get { selection.following }
        set { selection.following = newValue }
    }
    private let store: OperationLogStore?
    var eventReader: LogEventIndex.Reader {
        let store = store
        return { id, cursor in
            guard let store else { throw OperationLogError.storageUnavailable }
            return try await store.page(id, after: cursor)
        }
    }
    func openReport() {
        guard let selectedID else { return }
        diagnosticRequest = DiagnosticReportRequest(id: selectedID)
    }
    func inspectHistory(_ entry: OperationLogHistory) async {
        guard entry.needsInspection, let store else { return }
        let epoch = historyEpoch
        let worker = Task.detached(priority: .utility) { () throws -> (OperationLogRecord?, String?) in
            var cursor: OperationLogCursor?
            var inspected = OperationLogReport()
            while true {
                try Task.checkCancellation()
                let page = try await store.page(entry.id, after: cursor)
                if cursor == nil && (page.header?.time != entry.header.time || page.header?.operation != entry.header.operation) {
                    throw OperationLogError.invalidRecord
                }
                if entry.header.operation == .restoreExecute {
                    for record in page.records { inspected.receive(record) }
                }
                if page.atEnd || page.damaged {
                    let finish = !page.damaged && page.records.last?.kind == .finish ? page.records.last : nil
                    inspected.loading = false
                    return (finish, page.damaged ? nil : Self.fraction(inspected))
                }
                guard page.cursor.offset > (cursor?.offset ?? 0) else { return (nil, nil) }
                cursor = page.cursor
            }
        }
        do {
            let (finish, matches) = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                          onCancel: { worker.cancel() })
            guard !closed, !Task.isCancelled, epoch == historyEpoch,
                  let index = history.firstIndex(where: { $0.id == entry.id }) else { return }
            fractions[entry.id] = matches
            history[index] = OperationLogHistory(id: entry.id, header: entry.header, finish: finish,
                incomplete: finish?.incomplete != false || finish?.terminalValid != true)
            historyBrowser.update(history, selected: selectedID, active: activeHistoryID)
        } catch { if !closed && !Task.isCancelled && epoch == historyEpoch { historyFailed = true } }
    }
    // The selected reader already validates the entire stream. Reuse its
    // finish only after the current cursor and identity have been checked.
    private func resolveSelectedHistory(_ id: UUID, report: OperationLogReport) {
        guard id != activeHistoryID, let header = report.activity.header, header.storageID == id,
              let index = history.firstIndex(where: { $0.id == id && $0.needsInspection }),
              history[index].header.time == header.time, history[index].header.operation == header.operation else { return }
        let finish = report.checkedFinish
        fractions[id] = Self.fraction(report)
        history[index] = OperationLogHistory(id: id, header: header, finish: finish,
            incomplete: finish?.incomplete != false || finish?.terminalValid != true)
        historyBrowser.update(history, selected: selectedID, active: activeHistoryID)
    }
    private(set) var historyEpoch = UUID()
    private let readHistory: () async throws -> [OperationLogHistory]
    private let readPage: (UUID, OperationLogCursor?, Bool) async throws -> OperationLogPage
    private var cursor: OperationLogCursor?
    private var readEpoch = UUID()
    private var loading: UUID?
    private var readerTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var closed = false
    private var ordinal = 0
    private var tail = true
    private var damaged = false
    private var omissions = false
    init(store: OperationLogStore?, target: UUID?, layout: LogHistoryLayout = LogHistoryLayout(),
         readHistory: (() async throws -> [OperationLogHistory])? = nil,
         readPage: ((UUID, OperationLogCursor?, Bool) async throws -> OperationLogPage)? = nil) {
        self.store = store
        self.layout = layout
        self.readHistory = readHistory ?? {
            guard let store else { throw OperationLogError.storageUnavailable }
            return try await store.history(previewsOnly: true)
        }
        self.readPage = readPage ?? { id, cursor, tail in
            guard let store else { throw OperationLogError.storageUnavailable }
            return try await store.page(id, after: cursor, tail: tail)
        }
        selectedID = target
    }

    private func replaceHistory(_ saved: [OperationLogHistory], afterClear: Bool = false) {
        stopInspections()
        let sorted = OperationLogHistoryList.sorted(saved)
        let retained = Set(sorted.map(\.id))
        visits = visits.filter { retained.contains($0.key) }
        if let request = diagnosticRequest, !retained.contains(request.id) { diagnosticRequest = nil }
        fractions.removeAll()
        historyFailed = false
        history = sorted
        historyEpoch = UUID()
        historyLoaded = true
        if let id = selectedID, !retained.contains(id) {
            discardSelection(id, afterClear: afterClear)
        } else if selectedID == nil, let first = history.first, !afterClear {
            select(first.id)
        } else if let item = history.first(where: { $0.id == selectedID }), cursor?.finishSeen != true && report.checkedFinish == nil {
            finish = item.finish; incomplete = item.incomplete || damaged || omissions
        }
        historyBrowser.update(history, selected: selectedID, active: activeHistoryID, refresh: true)
        if let target = requestedRow {
            requestedRow = nil
            if target == selectedID { historyBrowser.reveal(target) }
        }
    }

    func refreshHistory() async {
        guard !closed, !Task.isCancelled, !clearing else { return }
        let request = UUID(), selectionAtStart = generation
        historyRequest = request
        historyLoading = true
        defer { if historyRequest == request { historyLoading = false } }
        do {
            let saved = try await readHistory()
            guard request == historyRequest, !closed, !Task.isCancelled else { return }
            if generation != selectionAtStart, let selectedID, !saved.contains(where: { $0.id == selectedID }) {
                requestHistory()
                return
            }
            replaceHistory(saved)
            if let id = selectedID, report.unavailable, history.contains(where: { $0.id == id }) {
                select(id)
            } else if reportCursor != nil {
                // Check the existing inode and offset without restarting the reader.
                requestReport(validateSource: true)
            }
        } catch {
            guard request == historyRequest, !closed, !Task.isCancelled else { return }
            historyFailed = true
            if selectedID == nil { unavailable = true }
            else { requestReport(validateSource: true) }
        }
    }
    private func discardSelection(_ id: UUID, afterClear: Bool = false) {
        if diagnosticRequest?.id == id { diagnosticRequest = nil }
        readerTask?.cancel(); reportTask?.cancel(); reportWorker?.cancel()
        reportTask = nil; reportWorker = nil; reportCursor = nil; cursor = nil
        visits.removeValue(forKey: id); fractions.removeValue(forKey: id)
        var next = OperationLogSelection(selectedID: afterClear ? nil : id)
        next.unavailable = true
        next.report.loading = false; next.report.unavailable = true
        readEpoch = next.generation
        selection = next
    }
    func select(_ id: UUID, fromBeginning: Bool = false) {
        if selectedID == id && !fromBeginning && !report.unavailable {
            if report.loading { requestReport() }
            return
        }
        if let previous = selectedID, previous != id, !report.unavailable, !report.loading,
           reading.visit.source != nil, history.contains(where: { $0.id == previous }) {
            visits[previous] = reading.visit
        }
        let sameReport = fromBeginning && selectedID == id && !selection.report.unavailable && !selection.report.damaged
        let savedReport = sameReport ? selection.report : OperationLogReport()
        let savedReportCursor = sameReport ? reportCursor : nil
        readerTask?.cancel(); reportTask?.cancel(); reportWorker?.cancel(); reportTask = nil; reportCursor = savedReportCursor
        cursor = nil; ordinal = 0; damaged = false; omissions = false; tail = !fromBeginning
        // A single publication changes identity, summary and timeline together.
        var next = OperationLogSelection(selectedID: id, finish: history.first { $0.id == id }?.finish,
            earlierEvents: !fromBeginning, following: !fromBeginning)
        next.report = savedReport
        if sameReport { next.reading = reading }
        readEpoch = next.generation; selection = next
        requestReport()
    }
    func choose(_ id: UUID, fromBeginning: Bool = false) {
        select(id, fromBeginning: fromBeginning); requestLoad()
    }
    func requestLoad() {
        readerTask?.cancel()
        readerTask = Task { await load() }
    }
    func requestHistory() {
        historyTask?.cancel()
        historyTask = Task { await refreshHistory(); requestReport() }
    }
    func open() { closed = false }
    func close() {
        closed = true; readEpoch = UUID(); historyRequest = UUID(); historyEpoch = UUID()
        stopInspections(); visits.removeAll(); fractions.removeAll()
        readerTask?.cancel(); historyTask?.cancel(); reportTask?.cancel(); reportWorker?.cancel()
    }
    func poll() async { if following { await load() }; requestReport() }
    func requestReport(validateSource: Bool = false) {
        guard !closed, !selection.report.unavailable, reportTask == nil, let id = selectedID,
              !selection.report.damaged || validateSource else { return }
        guard let store else { discardSelection(id); return }
        let token = readEpoch, previous = selection.report, cursor = reportCursor
        let worker = Task.detached(priority: .utility) { () throws -> OperationLogReportBatch in
            var report = previous, cursor = cursor, changed = previous.loading
            while true {
                try Task.checkCancellation()
                let page = try await store.page(id, after: cursor)
                // A refresh must also detect replacement of a damaged file.
                // Never append beyond the last trusted prefix.
                if previous.damaged { break }
                let advanced = page.cursor.offset > (cursor?.offset ?? 0)
                for record in page.records { report.receive(record) }
                changed = changed || !page.records.isEmpty || page.damaged
                cursor = page.cursor
                report.source = page.cursor
                report.damaged = report.damaged || page.damaged
                if page.atEnd && !page.active && report.checkedFinish == nil && !report.conflictingResult {
                    // A cleanly cut schema 2 file can lack its entire proof.
                    if report.summaries.first?.schema == 2 { report.withholdSummary(); changed = true }
                }
                if page.atEnd || page.damaged { break }
                // An active writer can expose just a prefix of the next line.
                if !advanced {
                    if !page.active { report.damaged = true; changed = true }
                    break
                }
            }
            report.loading = false
            return OperationLogReportBatch(report: report, cursor: cursor, changed: changed)
        }
        reportWorker = worker
        reportTask = Task {
            defer { if readEpoch == token { reportTask = nil; reportWorker = nil } }
            do {
                let batch = try await worker.value
                guard !closed, !Task.isCancelled, readEpoch == token, selectedID == id else { return }
                reportCursor = batch.cursor
                if batch.changed, let source = batch.cursor {
                    let identity = LogVisit.Source(source, batch.report)
                    if let saved = visits.removeValue(forKey: id), saved.source?.accepts(identity) == true, !batch.report.damaged {
                        reading.visit = saved
                    }
                    reading.visit.source = identity
                    var next = selection
                    if let requested = next.requestedEvents {
                        next.reading.open(requested)
                        next.requestedEvents = nil
                    }
                    next.report = batch.report
                    next.truncated = next.truncated || batch.report.truncated
                    if batch.report.damaged || batch.report.conflictingResult {
                        next.finish = nil; next.incomplete = true
                        next.rows.removeAll { $0.record.kind == .finish }
                        next.pendingTailID = nil
                    } else if let confirmed = batch.report.checkedFinish {
                        next.finish = confirmed
                        next.incomplete = batch.report.incomplete || damaged || omissions || confirmed.terminalValid != true
                        if let rowID = next.pendingTailID {
                            next.pendingTailID = nil
                            next.rows.append(OperationLogRow(id: rowID, record: confirmed))
                            if next.rows.count > Self.visibleLimit { next.rows.removeFirst(); next.earlierEvents = true }
                        }
                    }
                    selection = next
                }
                resolveSelectedHistory(id, report: batch.report)
            } catch {
                if !closed, !Task.isCancelled, readEpoch == token {
                    discardSelection(id)
                }
            }
        }
    }
    func waitForReport() async { requestReport(); await reportTask?.value }
    func load() async {
        let token = readEpoch
        guard !closed, !Task.isCancelled, loading != token, !damaged, store != nil, let id = selectedID else { return }
        requestReport()
        loading = token; defer { if loading == token { loading = nil } }
        do {
            // Two bounded pages per tick; large files cannot monopolize MainActor.
            for _ in 0..<2 {
                let initial = cursor == nil
                let page = try await readPage(id, cursor, tail)
                guard !closed, !Task.isCancelled, readEpoch == token, selectedID == id else { return }
                if !page.damaged && (page.records.isEmpty || page.cursor.offset <= (cursor?.offset ?? 0)) {
                    cursor = page.cursor
                    if unavailable { unavailable = false }
                    if !page.atEnd && !page.active { damaged = true; incomplete = true }
                    if hasMore { hasMore = false }
                    break // Idle polling must not invalidate disclosure layouts.
                }
                var next = selection
                if initial { next.earlierEvents = page.records.first?.kind != .header }
                cursor = page.cursor; next.unavailable = false; damaged = page.damaged; next.hasMore = !page.atEnd && !page.damaged
                for var record in page.records {
                    let rowID = OperationLogRow.ID(operation: id, revision: next.generation, ordinal: ordinal)
                    ordinal += 1
                    if page.cursor.tailOnly && record.kind == .finish {
                        guard let confirmed = next.report.checkedFinish else { next.pendingTailID = rowID; continue }
                        record = confirmed
                    }
                    next.rows.append(OperationLogRow(id: rowID, record: record))
                    if record.kind == .finish { next.finish = record }
                    if record.client == .truncated || (record.losses?["truncated"] ?? 0) > 0 { next.truncated = true }
                    if record.omitted == true { omissions = true }
                }
                if next.rows.count > Self.visibleLimit { next.rows.removeFirst(next.rows.count - Self.visibleLimit); next.earlierEvents = true }
                if damaged || next.report.damaged || next.report.conflictingResult {
                    next.finish = nil
                    next.rows.removeAll { $0.record.kind == .finish }
                    next.pendingTailID = nil
                }
                next.incomplete = damaged || omissions || next.report.incomplete || next.finish == nil ||
                    next.finish?.incomplete == true || next.finish?.terminalValid != true
                selection = next
                if page.atEnd || page.damaged { break }
            }
        } catch { if !closed && !Task.isCancelled && readEpoch == token { unavailable = true; incomplete = true } }
    }
    func clear() async {
        guard !clearing, let store else { return }
        clearing = true; defer { clearing = false }
        do {
            _ = try await store.clearInactive()
            historyRequest = UUID(); historyLoading = false
            let surviving = try await readHistory()
            replaceHistory(surviving, afterClear: true)
            if selectedID != nil { requestReport() }
        } catch {
            historyFailed = true
            if let id = selectedID { discardSelection(id) }
        }
    }
}

struct OperationLogButton: View {
    @ObservedObject var runtime: CoreRuntime
    let reference: OperationLogReference?
    var historyOnly = false
    @Environment(\.openOperationLog) private var open
    var body: some View {
        Button { open?(reference?.id) } label: { Label(historyOnly ? "Operation Logs" : "View Log", systemImage: historyOnly ? "clock" : "doc.text") }
            .disabled(open == nil || runtime.operationLogStore == nil || (!historyOnly && reference == nil))
    }
}

struct OperationLogSheet: View {
    @ObservedObject var runtime: CoreRuntime
    @StateObject private var model: OperationLogViewerModel
    private let initiallyExpandedDetails: Bool
    private let initiallyAllEvents: Bool
    init(runtime: CoreRuntime, target: UUID?, model: OperationLogViewerModel? = nil, initiallyExpandedDetails: Bool = false, initiallyAllEvents: Bool = false) {
        self.initiallyAllEvents = initiallyAllEvents
        self.runtime = runtime
        self.initiallyExpandedDetails = initiallyExpandedDetails
        _model = StateObject(wrappedValue: model ?? OperationLogViewerModel(store: runtime.operationLogStore, target: target))
    }
    private var activeID: UUID? { runtime.isActive ? runtime.operationLogReference(matching: runtime.operationID)?.id : nil }
    var body: some View {
        OperationLogView(runtime: runtime, model: model, activeID: activeID,
                         initiallyExpandedDetails: initiallyExpandedDetails, initiallyAllEvents: initiallyAllEvents)
        .task {
            model.open()
            if !model.historyLoaded { model.requestHistory() }
            while !Task.isCancelled {
                model.requestReport()
                do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
            }
        }
        .onDisappear { model.close() }
        .onChange(of: activeID, initial: true) { previous, current in
            model.updateActiveHistory(current)
            if previous != current { model.requestHistory() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
            model.historyBrowser.changeCalendar(.current, now: Date(), selected: model.selectedID)
        }
        .onChange(of: runtime.operationLogStatus) { _, _ in
            model.requestHistory()
        }
    }
}

enum OperationLogTimelineMode: Hashable { case important, all }
struct OperationLogTimelineGroup: Identifiable {
    var rows: [OperationLogRow]
    var id: OperationLogRow.ID { rows[0].id }
}

struct OperationLogCounterGroup: Identifiable {
    struct Counter: Identifiable { let id: String; let title: String; let value: Int }
    let id: String
    let title: String
    let counters: [Counter]
}

// Presentation consumes only validated persistent records, never CoreEvent payloads.
enum OperationLogPresentation {
    static func repetitive(_ record: OperationLogRecord) -> Bool {
        guard OperationLogSanitizer.valid(record), tone(record) == .neutral, record.omitted != true,
              ["verification_record", "coverage_record", "operation_record", "execution_event"].contains(record.eventType ?? "") else { return false }
        let facts = [record.facts].compactMap { $0 } + (record.evidence ?? [])
        return !facts.contains { facts in
            facts.codes["code"] != nil || facts.codes["reason"] != nil ||
            (facts.counts["warning_count"] ?? 0) > 0 || (facts.counts["error_count"] ?? 0) > 0 ||
            (facts.counts["unsupported_count"] ?? 0) > 0 || (facts.counts["mismatch_count"] ?? 0) > 0 ||
            !problems(in: facts).isEmpty
        }
    }
    fileprivate static func effects(_ facts: OperationLogFacts) -> String {
        var labels = ["directory_created", "backup_published", "target_published", "postcheck_failed", "cleanup_failed"]
            .filter { facts.flags[$0] == true }
        if let scope = facts.codes["effect_scope"], let status = facts.codes["effect_status"],
           ["committed", "unknown", "not_committed", "failed"].contains(status) {
            labels.append(scope + "=" + status)
        }
        if facts.flags["publication_occurred"] == true && facts.codes["effect_scope"] == nil {
            labels.append("publication_occurred")
        }
        if facts.flags["target_mutation_may_have_started"] == true { labels.append("target_mutation_may_have_started") }
        if facts.flags["unknown_consequences"] == true { labels.append("unknown_consequences") }
        if facts.flags["changed"] == true { labels.append("changed") }
        guard !labels.isEmpty else { return "" }
        return ([facts.codes["domain"]].compactMap { $0 } + labels).joined(separator: " · ")
    }

    private static func cancellation(_ record: OperationLogRecord) -> Bool {
        record.eventType == "cancelled" ||
            (record.eventType == "failed" && ["cancelled", "secure_cancelled"].contains(record.facts?.codes["code"] ?? ""))
    }

    private static let problemFields = ["severity", "state", "status", "outcome", "conformity", "support", "disposition",
                                        "comparison_kind", "dependency_status", "script_status", "decision"]
    private static let problemValues: Set<String> = ["warning", "error", "failed", "failure", "blocked", "conflict", "unsupported",
        "unresolved", "mismatch", "unverified", "skipped", "missing", "differing", "unknown_difference",
        "observation_error", "external_action_required", "incompatible", "unsafe_target"]
    private static func problems(in facts: OperationLogFacts) -> [String] {
        let codes = facts.codes
        if codes["disposition"] == "information" || (codes["severity"] == "info" && codes["code"] == "shell_activation_unknown") { return [] }
        return problemFields.compactMap { codes[$0] }.filter { problemValues.contains($0) }
    }
    static func issues(_ record: OperationLogRecord) -> [OperationLogReport.Issue] {
        if record.client == .gracefulStopDeliveryFailed {
            return [.init(domain: nil, owner: nil, identity: "client", code: nil, label: title(record), priority: 2, guidance: nil)]
        }
        guard record.kind == .event else { return [] }
        var result: [OperationLogReport.Issue] = []
        let rows = [record.facts ?? OperationLogFacts()] + (record.evidence ?? [])
        for (index, facts) in rows.enumerated() {
            let codes = facts.codes, section = codes["section"]
            let problem = problems(in: facts)
            let reason = codes["code"] ?? codes["reason"]
            let failed = index == 0 && record.eventType == "failed" && !cancellation(record)
            let blocked = facts.flags["eligible_at_inspection"] == false ||
                ["unknown", "active", "foreign", "incomplete"].contains(codes["resource_state"] ?? "") ||
                facts.flags["unknown_consequences"] == true || codes["effect_status"] == "unknown"
            guard !problem.isEmpty || failed || blocked || codes["failure_class"] != nil ||
                  (section == "diagnostic" && reason != nil && codes["severity"] != "info") ||
                  section == "observation_diagnostics" else { continue }
            let source: String
            switch section ?? record.eventType {
            case "verification_record", "verification_records", "verification": source = "Verification"
            case "coverage_record", "coverage_records": source = "Scope"
            case "diagnostic_record", "diagnostic", "diagnostics", "observation_diagnostics": source = "Diagnostic"
            case "comparison", "comparison_records": source = "Comparison"
            case "plan", "conditions": source = "Preview"
            default: source = "Execution"
            }
            let domain = codes["domain"]
            let owner = facts.references["record_id"]
            // Only a scoped owner and the same typed observation prove replay.
            // Live and terminal copies have different container names.
            var identityFields = codes
            identityFields["section"] = nil
            if codes["outcome"] == "failure" { identityFields["severity"] = nil }
            let attributes = identityFields.keys.sorted().map { $0 + "=" + identityFields[$0]! }
            let flags = facts.flags.keys.sorted().map { $0 + "=" + String(facts.flags[$0]!) }
            let counts = facts.counts.keys.sorted().map { $0 + "=" + String(facts.counts[$0]!) }
            let context = [owner ?? "", source, facts.references["item_id"] ?? ""]
            let identity = (context + attributes + flags + counts).joined(separator: "/")
            let generic = reason == "operation_failed" || reason == "module_failed" ||
                reason == "bootstrap_failed" || domain == "orchestration" && codes["action"] == "execute"
            let serious = blocked || failed || codes["failure_class"] != nil ||
                problem.contains { ["failure", "failed", "error", "blocked", "conflict"].contains($0) }
            let priority = generic ? 0 : serious ? 3 : problem.contains("skipped") ? 1 : 2
            let evidence = ["stage", "action", "predicate", "comparison_kind", "condition", "freshness_check",
                            "delta_class", "recovery_reason", "external_lifecycle_cause"].compactMap { codes[$0] }
            var parts = [source]
            if let domain { parts.append(domain) }
            if let reason { parts.append(reason) }
            if reason == nil {
                parts += Set(problem).sorted()
                if problem.isEmpty { parts.append(blocked ? "Needs Attention" : "Failed") }
            }
            for value in evidence where value != "none" && !parts.contains(value) { parts.append(value) }
            result.append(.init(domain: domain, owner: owner, identity: identity, code: reason,
                                label: parts.joined(separator: " · "), priority: priority,
                                guidance: DiagnosticSupport.continuation(facts), facts: facts))
        }
        return result
    }
    static func timeline(_ rows: [OperationLogRow], mode: OperationLogTimelineMode) -> [OperationLogTimelineGroup] {
        var result: [OperationLogTimelineGroup] = []
        for row in rows.suffix(OperationLogViewerModel.visibleLimit) {
            if mode == .important {
                guard row.record.kind == .header || row.record.kind == .finish ||
                    ["phase_started", "phase_completed", "completed", "failed", "cancelled"].contains(row.record.eventType ?? "") else { continue }
            }
            if mode == .all, repetitive(row.record), let last = result.last,
               last.rows.last.map({ repetitive($0.record) }) == true,
               last.rows.last?.record.eventType == row.record.eventType,
               last.rows.last?.record.evidence?.map(\.codes) == row.record.evidence?.map(\.codes),
               last.rows.last?.record.evidence?.map(\.counts) == row.record.evidence?.map(\.counts),
               last.rows.last?.record.evidence?.map(\.flags) == row.record.evidence?.map(\.flags),
               last.rows.last?.record.facts?.codes == row.record.facts?.codes,
               last.rows.last?.record.facts?.counts == row.record.facts?.counts,
               last.rows.last?.record.facts?.flags == row.record.facts?.flags {
                result[result.count - 1].rows.append(row)
            } else { result.append(OperationLogTimelineGroup(rows: [row])) }
        }
        return result
    }
    static func counterLabel(_ key: String) -> String {
        ["selected_count": "Selected", "selected_domains": "Selected areas", "selected_items": "Selected items", "verified_count": "Verified",
         "mismatch_count": "Mismatches", "error_count": "Errors", "warning_count": "Warnings", "unverified_count": "Unverified",
         "unsupported_count": "Unsupported", "unresolved_count": "Unresolved", "secure_identity_count": "SSH Keys",
         "executed_count": "Successful", "failed_count": "Failed", "planned_count": "Planned",
         "manual_count": "Manual", "auxiliary_count": "Auxiliary"][key] ?? key.replacingOccurrences(of: "_", with: " ").capitalized
    }
    static func totals(_ records: [OperationLogRecord]) -> DiagnosticSupport.Totals {
        let safe = records.filter { OperationLogSanitizer.valid($0) }
        let operation = safe.first { $0.kind == .header }?.operation
        var totals = DiagnosticSupport.Totals()
        var resultSeen = false, terminalSeen = false
        for record in safe {
            if record.runtimeError == "invalid_lifecycle" { totals.conflict = true; break }
            guard record.kind == .event, let type = record.eventType,
                  ["result", "completed", "failed", "cancelled"].contains(type) else { continue }
            if terminalSeen || (resultSeen && !(operation?.acceptsResult(before: type, cancelled: cancellation(record)) ?? (type == "completed"))) {
                totals.conflict = true; break
            }
            terminalSeen = type != "result"
            if type == "completed" { continue }
            var current = DiagnosticSupport.Totals()
            if let root = record.facts { current.receive(root, operation: operation) }
            for facts in record.evidence ?? [] where facts.codes["section"] != nil {
                current.receive(facts, operation: operation)
            }
            // A cancelled read-only refresh invalidates its provisional Preview.
            current.reconcile()
            if !resultSeen || operation == .restorePrepare || current.verification != nil ||
                !current.counts.isEmpty || !current.invalidScopes.isEmpty { totals = current }
            if current.conflict { break }
            if type == "result" { resultSeen = true }
        }
        return totals
    }
    static func counterGroups(_ records: [OperationLogRecord]) -> [OperationLogCounterGroup] {
        let snapshot = totals(records)
        guard !snapshot.conflict else { return [] }
        let counts = snapshot.counts
        let titles = ["selection": "Selection", "plan": "Preview", "execution": "Execution", "comparison": "Comparison",
                      "verification": "Verification", "manual": "Manual installation", "auxiliary": "Auxiliary actions"]
        return ["selection", "plan", "execution", "comparison", "verification", "manual", "auxiliary"].compactMap { scope in
            guard let group = counts[scope], !group.isEmpty, let title = titles[scope] else { return nil }
            let counters = group.keys.sorted().map { key in
                OperationLogCounterGroup.Counter(id: key, title: counterLabel(key), value: group[key]!)
            }
            return OperationLogCounterGroup(id: scope, title: title, counters: counters)
        }
    }
    static func summary(_ records: [OperationLogRecord]) -> [String] {
        let safe = records.filter { OperationLogSanitizer.valid($0) }
        var lines = counterGroups(records).map { group in
            group.title + ": " + group.counters.map { "\($0.title): \($0.value)" }.joined(separator: " · ")
        }
        if let failure = safe.last(where: { $0.eventType == "failed" }),
           let reason = failure.runtimeError ?? failure.facts?.codes["code"] ?? failure.facts?.codes["reason"] {
            lines.append("Reason: " + reason)
        }
        if let finish = safe.last(where: { $0.kind == .finish }), let reason = finish.runtimeError,
           !lines.contains("Reason: " + reason) { lines.append("Reason: " + reason) }
        return lines
    }
    static func importantIssues(_ report: OperationLogReport) -> [String] {
        let reasons = Set(summary(report.summaries).filter { $0.hasPrefix("Reason: ") }.map { String($0.dropFirst(8)) })
        let finish = report.summaries.last { $0.kind == .finish }
        let partial = report.damaged || finish?.terminalValid == false || report.summaries.contains {
            $0.kind == .event && ["failed", "cancelled"].contains($0.eventType ?? "")
        }
        let primary = report.issues.filter { $0.priority > 0 }
        var lines: [String] = []
        var guidance = Set<String>()
        for issue in report.issues.sorted(by: { $0.priority > $1.priority }) {
            if let action = issue.guidance { guidance.insert(action) }
            if issue.code == "operation_failed", let owner = issue.owner,
               primary.contains(where: { $0.owner == owner && $0.domain == issue.domain }) { continue }
            if issue.domain == nil, let code = issue.code, reasons.contains(code),
               issue.label == "Execution · " + code { continue }
            // The run-level failure already appears in the summary. Keep an
            // unrelated module failure if no owner can tie it to a specific cause.
            if issue.domain == "orchestration", issue.priority == 0, reasons.contains("bootstrap_failed") { continue }
            lines.append(issue.label)
        }
        let verificationIssues = report.verificationIssues
        for key in verificationIssues.keys.sorted() {
            if ["error_count", "warning_count"].contains(key), verificationIssues.keys.contains(where: {
                ["mismatch_count", "unsupported_count", "unresolved_count", "unverified_count"].contains($0)
            }) { continue }
            lines.append(verificationIssues[key]!)
        }
        if partial || !lines.isEmpty { lines.append(contentsOf: report.effects.sorted()) }
        lines.append(contentsOf: guidance.sorted())
        return lines
    }
    static func diagnosticStatus(incomplete: Bool, truncated: Bool, unavailable: Bool, recording: Bool) -> String {
        unavailable ? "Log unavailable" : truncated ? "Log truncated · Incomplete" : recording ? "Log recording" : incomplete ? "Log incomplete" : "Log complete"
    }
    static func operation(_ value: CoreOperation?) -> String {
        switch value {
        case .captureIdentityInspect: "Capture · Inspect SSH Identity"
        case .captureScriptInspect: "Capture · Inspect Script Eligibility"
        case .capturePrepare: "Capture · Scan and Prepare"
        case .captureExecute: "Capture · Save Environment"
        case .bundleInspect: "Rebuild · Inspect Environment"
        case .restorePrepare: "Rebuild · Preview"
        case .secureCheckInventory: "Check / SSH Key Selection"
        case .secureCheckCompare: "Check / SSH Keys"
        case .sshRestoreReview: "Rebuild / SSH References"
        case .secureRestoreInventory: "Rebuild · Secure Destinations"
        case .secureRestoreCompare: "Rebuild · Secure Comparison"
        case .restoreExecute: "Rebuild · Execute"
        case .environmentCompare: ProductTask.status.title
        default: "Operation"
        }
    }
    static func outcome(_ finish: OperationLogRecord?, active: Bool = false) -> String {
        guard let finish, OperationLogSanitizer.valid(finish), finish.kind == .finish else {
            return active ? "Running" : "Interrupted or Unknown"
        }
        if finish.failedBeforeLaunch { return "Failed Before Launch" }
        guard finish.terminalValid == true else { return "Interrupted or Unknown" }
        switch finish.eventType {
        case "completed": return "Completed"
        case "cancelled": return "Stopped"
        case "failed": return ["cancelled", "secure_cancelled"].contains(finish.runtimeError ?? "") || finish.exitCode == 130 ? "Stopped" : "Failed"
        default: return "Unknown"
        }
    }
    static func verification(_ finish: OperationLogRecord?) -> String {
        guard let finish, OperationLogSanitizer.valid(finish), finish.runtimeError != "invalid_lifecycle" else {
            return "Verification not established"
        }
        return verification(status: finish.verificationStatus, details: finish.detailStatus)
    }
    private static func verification(status: String?, details: String?) -> String {
        switch status {
        case "complete":
            switch details {
            case "complete": return "Verification complete"
            case "truncated": return "Verification complete · Details truncated"
            case "invalid": return "Verification complete · Details invalid"
            case nil: return "Verification complete · Details unknown"
            default: return "Verification complete · Details incomplete"
            }
        case "partial", "incomplete": return "Verification incomplete"
        case "truncated": return "Verification truncated"
        case "invalid": return "Verification invalid"
        case "not_run": return "Verification not run"
        case "not_applicable": return "Verification not applicable"
        case "unavailable": return "Verification unavailable"
        default: return "Verification not established"
        }
    }
    static func verificationValue(_ finish: OperationLogRecord?, totals: DiagnosticSupport.Totals? = nil) -> String {
        if totals?.invalidScopes.contains("verification") == true { return "Not established" }
        let full: String
        if let totals, !totals.conflict, finish?.verificationStatus == nil, totals.verification != nil {
            full = verification(status: totals.verification, details: totals.details)
        } else { full = verification(finish) }
        let prefix = "Verification "
        guard full.hasPrefix(prefix) else { return full }
        let value = String(full.dropFirst(prefix.count))
        return value.prefix(1).uppercased() + value.dropFirst()
    }
    static func phase(_ code: String?) -> String? {
        guard let code, OperationLogSanitizer.vocabularies["phase"]?.contains(code) == true else { return nil }
        let names = ["bundle_creation": "Saving Environment", "bundle_validation": "Validating Environment", "bootstrap": "Rebuild",
                     "post_apply": "Checking Changes", "secure_import": "Secure Import", "secure_export": "Secure Export"]
        return names[code] ?? code.replacingOccurrences(of: "_", with: " ").capitalized
    }
    private static func finding(_ record: OperationLogRecord) -> String {
        let values = ([record.facts].compactMap { $0 } + (record.evidence ?? [])).flatMap { $0.codes.values }
        let findings = ["failed", "failure", "warning", "mismatch", "unsupported", "unresolved", "unverified", "skipped", "blocked"].filter { values.contains($0) }
        return findings.isEmpty ? "" : " · " + findings.map { $0.capitalized }.joined(separator: ", ")
    }
    static func title(_ record: OperationLogRecord) -> String {
        guard OperationLogSanitizer.valid(record) else { return "Unavailable Event" }
        if record.kind == .header { return "Operation Started" }
        if record.kind == .finish { return "Process Result · " + outcome(record) }
        if let client = record.client {
            switch client {
            case .gracefulStopDelivered: return "Graceful Stop Request Delivered"
            case .gracefulStopDeliveryFailed: return "Graceful Stop Request Unavailable"
            case .forceStopRequested: return "Force Stop Requested"
            case .eventSkipped: return "Some Diagnostic Evidence Was Omitted"
            case .truncated: return "Log Limit Reached"
            }
        }
        switch record.eventType {
        case "started": return "Core Operation Started"
        case "phase_started": return "Phase Started"
        case "phase_completed": return "Phase Finished"
        case "capture_category": return "Capture Category Checked"
        case "verification_record": return "Verification Evidence" + finding(record)
        case "coverage_record": return "Scope Coverage" + finding(record)
        case "diagnostic_record": return "Diagnostic Finding"
        case "operation_record": return "Operation Evidence" + finding(record)
        case "execution_event":
            switch record.facts?.codes["state"] {
            case "graceful_stop_accepted": return "Core Accepted Graceful Stop"
            case "graceful_stop_unavailable": return "Core Could Not Accept Graceful Stop"
            case "failed": return "Step Failed"
            case "warning": return "Step Needs Attention"
            case "changed": return "Step Changed State"
            case "already_satisfied": return "Step Already Matches"
            default: return "Execution Progress"
            }
        case "result": return "Core Result Evidence"
        case "completed": return "Core Reported Completion"
        case "cancelled": return "Core Reported Cancellation"
        case "failed": return cancellation(record) ? "Core Reported Cancellation" : "Core Reported Failure"
        case "secret_required", "secure_challenge_waiting", "secure_retry_required": return "Secure Input Requested"
        case "secret_accepted": return "Secure Input Accepted"
        case "secure_packaging": return "Secure Packaging Status"
        case "secure_publication_started": return "Secure Publication Started"
        default: return "Structured Event"
        }
    }
    static func tone(_ record: OperationLogRecord) -> RestoreStatusTone {
        guard OperationLogSanitizer.valid(record) else { return .warning }
        let facts = [record.facts].compactMap { $0 } + (record.evidence ?? [])
        if facts.contains(where: { $0.codes["severity"] == "error" || $0.codes["outcome"] == "failure" || $0.codes["state"] == "failed" }) { return .error }
        if record.client == .gracefulStopDeliveryFailed ||
            facts.contains(where: { !problems(in: $0).isEmpty || $0.flags["unknown_consequences"] == true }) { return .warning }
        if record.kind == .finish && ["Stopped", "Completed"].contains(outcome(record)) { return .neutral }
        if record.eventType == "failed", !cancellation(record) { return .error }
        return .neutral
    }
    static func details(_ record: OperationLogRecord) -> [String] {
        guard OperationLogSanitizer.valid(record) else { return ["Diagnostic evidence is unavailable."] }
        var details: [String] = []
        if record.kind == .event, let sequence = record.sequence { details.append("Core sequence: \(sequence)") }
        for facts in [record.facts].compactMap({ $0 }) + (record.evidence ?? []) {
            details += facts.codes.keys.sorted().compactMap { key in facts.codes[key].map { key + ": " + $0 } }
            details += facts.counts.keys.sorted().compactMap { key in facts.counts[key].map { key + ": " + String($0) } }
            details += facts.flags.keys.sorted().compactMap { key in facts.flags[key].map { key + ": " + String($0) } }
            details += facts.references.keys.sorted().compactMap { key in facts.references[key].map { key + ": " + $0 } }
        }
        if let code = record.runtimeError { details.append("Transport/Core reason: " + code) }
        if let exit = record.exitCode { details.append("Process exit: \(exit)") }
        if let signal = record.signalNumber { details.append("Process signal: \(signal)") }
        if let valid = record.terminalValid { details.append("Validated terminal: \(valid)") }
        if let count = record.droppedEvents, count > 0 { details.append("Omitted events: \(count)") }
        if let losses = record.losses {
            for key in losses.keys.sorted() where (losses[key] ?? 0) > 0 {
                details.append("\(key): \(losses[key]!)")
            }
        }
        if record.kind == .finish {
            details.append(verification(record))
            if let status = record.detailStatus { details.append("Verification details: " + status) }
        }
        if record.omitted == true { details.append("Some fields or evidence were omitted.") }
        return details
    }
    static func hasDetails(_ record: OperationLogRecord) -> Bool {
        if !OperationLogSanitizer.valid(record) { return true }
        if record.kind == .event && record.sequence != nil { return true }
        let facts = [record.facts].compactMap { $0 } + (record.evidence ?? [])
        return facts.contains { !$0.codes.isEmpty || !$0.counts.isEmpty || !$0.flags.isEmpty || !$0.references.isEmpty } ||
            record.runtimeError != nil || record.exitCode != nil || record.signalNumber != nil || record.terminalValid != nil ||
            (record.droppedEvents ?? 0) > 0 || record.omitted == true
    }
}

// Summary-only formatting; the source projection and Important/All stay intact.
enum OperationLogSummaryPresentation {
    struct Row: Identifiable { let id: String; let title: String; let value: String }
    static func rows(finish: OperationLogRecord?, active: Bool, records: [OperationLogRecord]) -> [Row] {
        let totals = OperationLogPresentation.totals(records)
        let process = OperationLogPresentation.outcome(totals.conflict ? nil : finish, active: active)
        var rows = [Row(id: "process", title: "Process Result", value: process == "Stopped" ? "Cancelled" : process)]
        let verification = OperationLogPresentation.verificationValue(totals.conflict ? nil : finish, totals: totals)
        let status: String
        switch verification {
        case "Not run": status = "Not Run"
        case "Not established": status = "Unknown"
        default: status = verification
        }
        rows.append(Row(id: "verification", title: "Verification", value: status))
        let groups = OperationLogPresentation.counterGroups(records)
        let order = ["error_count", "warning_count", "executed_count", "failed_count"]
        let verificationOrder = ["verified_count", "unverified_count", "mismatch_count", "unresolved_count",
                                 "unsupported_count", "warning_count", "error_count", "selected_count"]
        for group in groups {
            let keys = group.id == "verification" ? verificationOrder : order
            let values = group.counters.sorted {
                (keys.firstIndex(of: $0.id) ?? keys.count, $0.id) < (keys.firstIndex(of: $1.id) ?? keys.count, $1.id)
            }
            rows.append(Row(id: group.id == "verification" ? "counters" : group.id,
                            title: group.id == "verification" ? "Verification counters" : group.title,
                            value: values.map { "\($0.title): \($0.value.formatted())" }.joined(separator: " · ")))
        }
        let reasons = OperationLogPresentation.summary(records).filter { $0.hasPrefix("Reason: ") }.map { String($0.dropFirst(8)) }
        if !reasons.isEmpty { rows.append(Row(id: "reason", title: "Reason", value: reasons.joined(separator: " · "))) }
        return rows
    }
}

struct OperationLogStopRequest {
    enum Mode { case graceful, force, cancel }
    let operationID: String
    let mode: Mode
    @MainActor func perform(on runtime: CoreRuntime) {
        guard runtime.isActive, runtime.operationID == operationID, !runtime.stopping else { return }
        if mode == .graceful {
            guard runtime.operation == .restoreExecute else { return }
            runtime.requestGracefulStop()
        } else { runtime.cancel() }
    }
}

// Native sheets block the parent's footer. These invoke the same Runtime control
// paths, with confirmation bound to the operation that was active when requested.
struct OperationLogStopControls: View {
    @ObservedObject var runtime: CoreRuntime
    @LogViewState private var pending: OperationLogStopRequest?
    var body: some View {
        HStack(spacing: 12) {
            if runtime.isActive, let id = runtime.operationID {
                if runtime.operation == .restoreExecute {
                    Button("Stop Rebuild") { pending = OperationLogStopRequest(operationID: id, mode: .graceful) }
                        .disabled(runtime.stopping || runtime.gracefulStopRequested)
                    Button("Force Stop", role: .destructive) { pending = OperationLogStopRequest(operationID: id, mode: .force) }
                        .tint(.red).foregroundStyle(.red).disabled(runtime.stopping)
                } else if runtime.operation != .capabilities {
                    Button("Cancel Operation", role: .cancel) { pending = OperationLogStopRequest(operationID: id, mode: .cancel) }
                        .disabled(runtime.stopping)
                }
                if runtime.stopping { ProgressView().controlSize(.small); Text("Stopping…").foregroundStyle(.secondary) }
                else if runtime.gracefulStopRequested { Text("Waiting for the current item…").foregroundStyle(.secondary) }
            }
        }.font(.callout)
        .sheet(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            VStack(alignment: .leading, spacing: 16) {
                let force = pending?.mode == .force
                Text(force ? "Force Stop Rebuild?" : pending?.mode == .graceful ? "Stop rebuilding?" : "Cancel operation?")
                    .font(.title2).accessibilityAddTraits(.isHeader)
                Text(force ? "Force Stop will interrupt the current operation. This may leave some changes incomplete and require additional steps before rebuilding again." : pending?.mode == .graceful ? "Rebuild is still in progress. Stopping it may leave some changes already applied to this Mac. A fresh Rebuild Preview will be required before another Rebuild." : runtime.operation == .captureExecute ? "Once saving begins, stopping does not promise that a published file will be removed." : "Cancel the current inspection? You can start a fresh operation afterward.")
                HStack {
                    Button("Continue Operation") { pending = nil }.keyboardShortcut(.defaultAction)
                    Button(force ? "Force Stop" : pending?.mode == .graceful ? "Stop Rebuild" : "Cancel Operation", role: force ? .destructive : nil) {
                        let request = pending; pending = nil; request?.perform(on: runtime)
                    }.tint(force ? .red : .accentColor)
                }
            }.padding(24).frame(width: 420).interactiveDismissDisabled().onExitCommand { pending = nil }
        }
    }
}

struct DiagnosticReportRequest: Identifiable {
    let id: UUID
}

struct OperationLogView: View {
    @ObservedObject var runtime: CoreRuntime
    @ObservedObject var model: OperationLogViewerModel
    let activeID: UUID?
    let initiallyExpandedDetails: Bool
    let initiallyAllEvents: Bool

    var body: some View {
        GeometryReader { space in
            let sidebar = model.layout.hidden ? 0 : LogHistoryLayout.sidebarWidth(space.size.width)
            HStack(spacing: 0) {
                if !model.layout.hidden {
                    OperationLogHistoryList(model: model, activeID: activeID)
                        .frame(width: sidebar)
                    Divider()
                }
                let width = max(0, space.size.width - sidebar - (model.layout.hidden ? 0 : 1))
                content(width: width)
                    .frame(width: width, height: space.size.height)
            }
        }
        .frame(minWidth: OperationLogWindowController.minimumContentSize.width,
               minHeight: OperationLogWindowController.minimumContentSize.height)
        .environment(\.locale, LogLabels.locale)
        .sheet(item: $model.diagnosticRequest) { request in
            DiagnosticReportView(id: request.id, store: runtime.operationLogStore)
        }
    }

    private func content(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if runtime.isActive, let activeID, model.selectedID == activeID {
                VStack(spacing: 6) {
                    OperationLogStopControls(runtime: runtime)
                    if let message = runtime.gracefulStopMessage { Text(message).font(.callout).foregroundStyle(.secondary) }
                }.padding(.vertical, 10)
                Divider()
            }
            if let id = model.selectedID {
                if model.report.loading {
                    ProgressView("Reading operation log…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SelectedLogView(model: model, id: id, active: activeID == id, expanded: initiallyExpandedDetails,
                                    all: initiallyAllEvents, width: width).id(model.generation)
                }
            } else {
                Text(model.historyFailed ? "Operation logs are unavailable." :
                     model.unavailable ? "The selected log is no longer available." : "Select an operation in History.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct SelectedLogView: View {
    @ObservedObject var model: OperationLogViewerModel
    let id: UUID
    let active: Bool
    let expanded: Bool
    let width: CGFloat
    let initiallyAll: Bool
    @ObservedObject private var reading: LogReadingState
    @LogViewState private var showingLoss = false
    @LogViewState private var find = false
    @LogViewState private var summaryAnchor: String?
    private var all: Bool { reading.visit.all }
    private var small: Bool { width < 615 }
    @FocusState private var focus: String?
    @AccessibilityFocusState private var voiceFocus: String?

    init(model: OperationLogViewerModel, id: UUID, active: Bool, expanded: Bool, all: Bool, width: CGFloat) {
        self.model = model; self.id = id; self.active = active; self.expanded = expanded
        self.width = width; initiallyAll = all; reading = model.reading
        _summaryAnchor = LogViewState(initialValue: model.reading.visit.summary.anchor)
    }

    private func show(_ point: LogPosition?, from key: String, omissions: Bool = false) {
        showingLoss = false
        reading.show(point, from: key, active: active, omissions: omissions)
    }

    private func back() {
        reading.visit.all = false; find = false
        Task { @MainActor in
            await Task.yield()
            guard reading === model.reading, !all else { return }
            focus = reading.visit.returnTo; voiceFocus = reading.visit.returnTo
        }
    }

    var body: some View {
        let overview = LogOverview(report: model.report, active: active)
        // Keep the summary mounted. Its scroll clip, disclosures and originating
        // control belong to this selection, even on a trip to an early page.
        ZStack {
            VStack(spacing: 0) {
                ScrollView {
                    LogSummaryContent(overview: overview, focus: $focus, voiceFocus: $voiceFocus,
                                      summary: $reading.visit.summary, width: width,
                                      show: { show($0, from: $1) })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, small ? 19 : width < 740 ? 23 : 30).padding(.vertical, small ? 14 : 21)
                }
                .scrollPosition(id: $summaryAnchor, anchor: .top)
                .coordinateSpace(name: "summary-scroll")
                .onPreferenceChange(LogRowFrames<String>.self) { frames in
                    if let first = LogRowFrames<String>.first(in: frames), !all, reading.visit.summary.anchor != first {
                        reading.visit.summary.anchor = first
                    }
                }
                Divider()
                HStack(spacing: 14) {
                    if overview.limited || overview.activity.header?.schema == 1 || model.report.unavailable {
                        Button { showingLoss.toggle() } label: {
                            Label(model.report.unavailable ? "Log unavailable" : overview.limited ? "Incomplete log" :
                                "Legacy log · Integrity unknown", systemImage: "info.circle")
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .focused($focus, equals: "loss").accessibilityFocused($voiceFocus, equals: "loss")
                        .accessibilityHint("Show log completeness and saved omissions")
                        .popover(isPresented: $showingLoss) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(overview.limited ? "Log incomplete" : "Log integrity").font(.headline)
                                ForEach(overview.limitations, id: \.self) { Text($0) }
                                if !model.report.unavailable && overview.activity.savedMarkers > 0 {
                                    Button("Show saved omissions") { show(nil, from: "loss", omissions: true) }
                                }
                            }.padding(16).frame(width: 340).onExitCommand { showingLoss = false }
                        }
                    } else if active { Text("Recording").foregroundStyle(.secondary) }
                    if model.report.unavailable {
                        Button("Reload") { model.select(id) }
                    }
                    Spacer()
                    Button { show(nil, from: "all") } label: {
                        HStack(spacing: 8) { Text("All events"); Image(systemName: "arrow.right") }
                    }.buttonStyle(.link).fontWeight(.semibold)
                        .accessibilityLabel("All events")
                        .accessibilityIdentifier("log-all")
                        .focused($focus, equals: "all").accessibilityFocused($voiceFocus, equals: "all")
                        .disabled(model.report.loading || model.report.unavailable)
                }.padding(.horizontal, small ? 19 : 30).frame(minHeight: small ? 46 : 54)
            }
            .opacity(all ? 0 : 1).disabled(all).allowsHitTesting(!all).accessibilityHidden(all)
            if all {
                LogEventsView(model: model, id: id, active: active, expanded: expanded, small: small, events: $reading.visit.events,
                              find: find, back: back).id(reading.navigation)
            }
        }
        .onAppear { if initiallyAll && !model.report.unavailable { show(nil, from: "all") } }
        .onChange(of: model.findRequest) { _, _ in
            if !all { find = true; show(nil, from: "all") }
        }
    }
}

private struct LogSummaryContent: View {
    let overview: LogOverview
    let focus: FocusState<String?>.Binding
    let voiceFocus: AccessibilityFocusState<String?>.Binding
    @Binding var summary: LogVisit.Summary
    let width: CGFloat
    let show: (LogPosition, String) -> Void
    private var small: Bool { width < 615 }
    private var column: CGFloat { small ? 123 : width < 740 ? 135 : 158 }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: overview.symbol)
                .foregroundStyle(overview.symbol == "xmark.circle" ? Color.red :
                    overview.symbol == "checkmark.circle" ? Color.green : Color.secondary)
                .accessibilityHidden(true)
            Text(overview.headline).fontWeight(.bold).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("log-headline")
        }.font(.system(.title, design: .default)).fixedSize(horizontal: false, vertical: true)
    }

    private var date: some View {
        Group {
            if let time = overview.activity.header?.time {
                Text(time, format: .dateTime.year().month(.wide).day().hour().minute().locale(LogLabels.locale))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title.fixedSize(); Spacer(minLength: 16); date.fixedSize() }
                VStack(alignment: .leading, spacing: 5) { title; date }
            }.padding(.bottom, small ? 9 : 12).logRow("top", in: "summary-scroll")
            if overview.report.loading { ProgressView().controlSize(.small) }
            else if overview.report.unavailable { Text("The saved operation could not be read. Reload it or choose another log in History.") }
            else {
                VStack(alignment: .leading, spacing: 5) {
                    if let reason = overview.resultText { Text(reason).accessibilityIdentifier("log-result") }
                    if let difference = overview.captureDifference { Text(difference).foregroundStyle(.secondary) }
                    if let phase = overview.stoppedPhase { fact(phase.label, phase.value, width: column - 4) }
                    if overview.operation == .captureExecute && !overview.report.damaged {
                        if !overview.active && overview.finish?.failedBeforeLaunch != true || overview.publicationConfirmed {
                            fact("Bundle", overview.publicationConfirmed ? "Published" :
                                overview.denialConfirmed ? "Not published" : "Publication not confirmed", width: column - 4)
                        }
                        if overview.activity.unknown { Text("Some consequences are unknown.") }
                    } else if !overview.consequence.isEmpty { Text(overview.consequence) }
                    if let matched = overview.matched { Text(matched).foregroundStyle(.secondary) }
                    ForEach(overview.warnings, id: \.self) { Text($0) }
                }.font(.system(size: small ? 14 : 15)).fixedSize(horizontal: false, vertical: true).logRow("result", in: "summary-scroll")
                if !overview.areas.isEmpty {
                    Divider().padding(.top, small ? 12 : 16)
                    ForEach(overview.areas) { area in
                        areaRow(area).logRow("area-" + area.id, in: "summary-scroll")
                        Divider()
                    }
                }
                if let advice = overview.nextStep {
                    HStack(alignment: .firstTextBaseline, spacing: small ? 9 : 12) {
                        Text("Next step").fontWeight(.semibold).frame(width: column, alignment: .leading)
                        Text(advice).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, small ? 11 : 16).accessibilityIdentifier("log-next").logRow("next", in: "summary-scroll")
                }
                if !overview.changes.isEmpty {
                    toggle("What changed", isOpen: $summary.changes).padding(.top, small ? 11 : 16).logRow("changes", in: "summary-scroll")
                    if summary.changes { changeList.padding(.vertical, 8).logRow("actions", in: "summary-scroll") }
                }
                toggle("Details", isOpen: $summary.details).padding(.top, small ? 10 : 14).logRow("details", in: "summary-scroll")
                if summary.details { detailList.padding(.top, 8).logRow("execution", in: "summary-scroll") }
            }
        }.scrollTargetLayout()
    }

    private func fact(_ label: String, _ value: String, code: Bool = false, width: CGFloat = 166) -> some View {
        let name = Text(label).foregroundStyle(.secondary)
        let text = Text(value).fontDesign(code ? .monospaced : .default).textSelection(.enabled)
        return ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16) {
                GridRow(alignment: .firstTextBaseline) {
                    name.frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    text.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                name
                text.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func toggle(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button { isOpen.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: isOpen.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.medium)).frame(width: 12).foregroundStyle(.secondary)
                Text(title)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
            .accessibilityValue(isOpen.wrappedValue ? "Expanded" : "Collapsed")
    }

    private func link(_ point: LogPosition, key: String) -> some View {
        let accessible = point.sequence == nil ? "Client, \(LogLabels.timestamp(point.time))" : point.label
        return Button(point.label) { show(point, key) }
            .buttonStyle(.link).monospacedDigit()
            .accessibilityLabel("Show event \(accessible) in All events")
            .accessibilityIdentifier(key)
            .focused(focus, equals: key).accessibilityFocused(voiceFocus, equals: key)
    }

    private func areaRow(_ area: LogOverview.Area) -> some View {
        let expanded = summary.open.contains(area.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if expanded { summary.open.remove(area.id) } else { summary.open.insert(area.id) }
            } label: {
                HStack(alignment: .center, spacing: small ? 9 : 12) {
                    Text(area.title).fontWeight(.semibold).frame(width: column, alignment: .leading)
                    Text(area.summary).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").foregroundStyle(.secondary).font(.callout)
                }.font(.system(size: small ? 13 : 14)).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, small ? 6 : 9).frame(minHeight: small ? 39 : 45).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(area.title + ". " + area.summary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed").accessibilityIdentifier("log-area-" + area.id)
            if expanded { findings(area).padding(.bottom, 14) }
        }
    }

    private func sources(_ positions: [LogPosition], prefix: String, label: String = "Sources", reason: String? = nil) -> some View {
        // Keep the reason and every independently focusable link in one wrapping row.
        // Explanations already order direct evidence before its aggregate.
        let ordered = reason == nil ? positions.sorted { $0.ordinal < $1.ordinal } : positions
        var seen = Set<LogPosition>()
        let points = ordered.filter { seen.insert($0).inserted }
        return SettingsFlowLayout {
            if let reason {
                Text(reason).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(label).foregroundStyle(.secondary)
            }
            ForEach(Array(points.enumerated()), id: \.element) { index, point in
                HStack(spacing: 0) {
                    if reason != nil && index == 0 { Text("· ").foregroundStyle(.secondary) }
                    link(point, key: "\(prefix)-\(point.ordinal)")
                    if reason != nil && index + 1 < points.count { Text(",") }
                }
            }
        }.font(.callout)
    }

    private func findings(_ area: LogOverview.Area) -> some View {
        let lines = area.explanations
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(lines.indices, id: \.self) { i in
                let line = lines[i]
                sources(line.locations, prefix: "log-issue-\(area.id)-\(i)", reason: line.text)
            }
            if area.id == "shell-zsh", !overview.activity.shellEvidence.isEmpty {
                toggle("Passed checks", isOpen: $summary.shellChecks)
                if summary.shellChecks {
                    sources(overview.activity.shellEvidence, prefix: "log-shell-checks")
                    if overview.activity.shellEvidence.count < overview.activity.shellChecks {
                        Text("More checks are available in All events.").foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(area.guidance.filter { $0 != overview.nextStep }, id: \.self) { advice in
                Text(advice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.callout).textSelection(.enabled)
    }

    private var changeList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Based on saved events. Other changes may not be recorded.").foregroundStyle(.secondary)
            ForEach(overview.changes) { row in
                VStack(alignment: .leading, spacing: 4) {
                    fact(LogLabels.area(row.id), row.text, width: 204)
                    if !row.sources.isEmpty { sources(row.sources, prefix: "log-action-\(row.id)") }
                    if !row.moduleSources.isEmpty {
                        sources(row.moduleSources, prefix: "log-module-\(row.id)", label: "Module")
                    }
                    if let check = row.verification { sources([check], prefix: "log-verified-\(row.id)", label: "Verification") }
                }
            }
            if !overview.workspaceSummary.isEmpty {
                sources(overview.workspaceSummary, prefix: "log-workspace", label: "Workspace summary")
            }
            if overview.activity.moreReceipts { Text("See Changes in All events for more saved evidence.") }
        }
    }

    private var detailList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Execution").font(.headline).accessibilityAddTraits(.isHeader)
            execution
            Text("Verification").font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 6)
            verification
            toggle("Timeline", isOpen: $summary.timeline).padding(.top, 6)
            if summary.timeline {
                ForEach(Array(overview.report.keys.enumerated()), id: \.offset) { i, record in
                    HStack(alignment: .firstTextBaseline) {
                        Text(record.time, format: .dateTime.hour().minute().second()).monospacedDigit()
                        Text(OperationLogPresentation.title(record))
                        if let phase = OperationLogPresentation.phase(record.facts?.codes["phase"]) { Text(phase) }
                        if overview.activity.timeline.indices.contains(i) {
                            link(overview.activity.timeline[i], key: "log-timeline-\(i)")
                        }
                    }.font(.callout)
                }
                if overview.report.keyOverflow > 0 { Text("Earlier phases are available in All events.") }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var execution: some View {
        let finish = overview.finish
        let rows = OperationLogSummaryPresentation.rows(finish: finish, active: overview.active, records: overview.report.summaries)
        return VStack(alignment: .leading, spacing: 7) {
            fact("Operation", OperationLogPresentation.operation(overview.operation))
            if let header = overview.activity.header {
                fact("Started", LogLabels.timestamp(header.time))
                if let finish { fact("Ended", LogLabels.timestamp(finish.time)) }
                if let duration = LogLabels.duration(header.time, finish?.time) { fact("Duration", duration) }
            }
            ForEach(rows.filter { !["verification", "counters", "reason"].contains($0.id) }) { row in
                fact(row.id == "execution" ? "Counters" : row.title, row.value)
            }
            if let exit = finish?.exitCode { fact("Exit code", String(exit)) }
            if let signal = finish?.signalNumber { fact("Signal", String(signal)) }
            fact("Terminal", finish?.terminalValid.map { $0 ? "Valid" : "Invalid" } ?? "Unknown")
            if let count = overview.totals.operationRecords { fact("Operation records", String(count)) }
            if let comparison = overview.totals.comparison { fact("Comparison", LogLabels.words(comparison)) }
            if let reason = overview.executionReason { fact("Reason", reason, code: true) }
            if overview.primary?.code == "stale_prepared_capture" && overview.captureDifference == nil {
                fact("Source", "The specific difference was not recorded.")
            }
            if !overview.executionLinks.isEmpty { sources(overview.executionLinks, prefix: "log-execution", label: "Core events") }
            ForEach(overview.recordedEffects, id: \.self) { effect in
                fact("Recorded effect", effect)
            }
        }
    }

    private var verification: some View {
        VStack(alignment: .leading, spacing: 7) {
            fact("Status", overview.verificationLabel)
            if let verdict = overview.totals.verdict { fact("Verdict", LogLabels.words(verdict)) }
            if let detail = overview.finish?.detailStatus ?? overview.totals.details {
                fact("Evidence completeness", LogLabels.words(detail))
            }
            if let group = OperationLogPresentation.counterGroups(overview.report.summaries).first(where: { $0.id == "verification" }) {
                ForEach(group.counters) { counter in
                    fact(counter.title, String(counter.value))
                }
            }
        }
    }
}

// The top row can be partly outside the viewport. ScrollViewReader only aligns
// whole rows, so measure the restored row in its own clip view once after layout.
private struct LogEventAnchorView: NSViewRepresentable {
    final class Location {
        weak var row: NSView?

        @MainActor func restore(inset: CGFloat) -> Bool {
            guard let window = row?.window else { return false }
            window.contentView?.layoutSubtreeIfNeeded()
            guard let row, row.window === window, let scroll = row.enclosingScrollView, scroll.window === window,
                  let document = scroll.documentView, row.isDescendant(of: document), !row.bounds.isEmpty else { return false }
            let clip = scroll.contentView
            let frame = row.convert(row.bounds, to: document)
            guard !clip.bounds.isEmpty, !frame.isEmpty, frame.minY >= document.bounds.minY - 1,
                  frame.maxY <= document.bounds.maxY + 1 else { return false }
            let clipped = min(inset, max(0, frame.height - 1))
            var bounds = clip.bounds
            bounds.origin.y = document.isFlipped ? frame.minY + clipped : frame.maxY - clipped - bounds.height
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
            return true
        }
    }

    let location: Location
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { location.row = view }
}

struct LogEventsView: View {
    @ObservedObject var model: OperationLogViewerModel
    let id: UUID
    let active: Bool
    let expanded: Bool
    let small: Bool
    let find: Bool
    let back: () -> Void
    @StateObject private var browser = LogEventBrowser()
    @Binding var events: LogVisit.Events
    @LogViewState private var restoreAnchor: LogVisit.Events.Anchor?
    @LogViewState private var location = LogEventAnchorView.Location()
    @LogViewState private var layoutRevision = UUID()
    private var query: LogEventQuery { events.query }
    private var number: Int? { events.number }
    private var target: LogPosition? { events.target }
    @FocusState private var search: Bool
    @FocusState private var eventFocus: Int?
    @AccessibilityFocusState private var eventVoice: Int?

    init(model: OperationLogViewerModel, id: UUID, active: Bool, expanded: Bool, small: Bool,
         events: Binding<LogVisit.Events>, find: Bool, back: @escaping () -> Void) {
        self.model = model; self.id = id; self.active = active; self.expanded = expanded
        self.small = small
        self.find = find; self.back = back
        _events = events
        _restoreAnchor = LogViewState(initialValue: events.wrappedValue.anchor)
    }

    private var request: LogEventRequest {
        LogEventRequest(generation: model.generation, query: query, number: number, count: model.report.activity.count,
            damaged: model.report.damaged || model.report.unavailable || model.report.conflictingResult, target: target)
    }

    private func move(_ page: Int?) { restoreAnchor = nil; layoutRevision = UUID(); events.move(page) }
    private func reset() { events.query = LogEventQuery(); move(0) }

    private var searchHeader: some View {
        let layout = small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            HStack(spacing: 16) {
                Button(action: back) { Label("Summary", systemImage: "chevron.left") }
                    .buttonStyle(.link).accessibilityLabel("Back to Summary").accessibilityIdentifier("log-back")
                Text("All events").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            TextField("Search events or #number", text: $events.query.text)
                .textFieldStyle(.roundedBorder).focused($search).frame(minWidth: 220, maxWidth: small ? .infinity : 300)
                .accessibilityLabel("Search all saved events").accessibilityIdentifier("log-search")
        }
    }

    private var filters: some View {
        SettingsFlowLayout {
            Picker("Area", selection: $events.query.domain) {
                Text("All areas").tag("")
                ForEach(model.report.activity.domains.sorted(), id: \.self) { Text(LogLabels.area($0)).tag($0) }
            }.accessibilityLabel("Area")
            Picker("Kind", selection: $events.query.type) {
                Text("All kinds").tag("")
                ForEach(model.report.activity.types.sorted(), id: \.self) { Text($0).tag($0) }
            }.accessibilityLabel("Kind")
            Picker("Filter", selection: $events.query.focus) {
                ForEach(LogEventQuery.Focus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.accessibilityLabel("Filter")
            Button("Reset", action: reset).disabled(query == LogEventQuery() && target == nil)
        }.labelsHidden()
    }

    var body: some View {
        let current = request
        VStack(alignment: .leading, spacing: 10) {
            searchHeader
            filters
            if browser.failed || model.report.unavailable {
                Text("Couldn’t read this operation. Return to Summary and reload the log.")
            } else if model.report.loading || browser.loading {
                ProgressView("Reading saved events…").controlSize(.small)
            } else if let result = browser.result {
                if result.missing { Text("The linked event is no longer available in the saved log.") }
                if result.index.damaged || model.report.damaged {
                    Text("Damaged log. Only the readable prefix is shown.")
                } else if model.report.incomplete || model.report.truncated {
                    Text("Incomplete log. Results cover saved events only.").foregroundStyle(.secondary)
                }
                if result.index.count == 0 {
                    Text(active ? "No matches so far. Recording continues." : "No matching saved events.")
                }
            }
            Divider()
            if let result = browser.result, result.index.query == query, result.index.id == id,
               result.index.generation == model.generation, !model.report.unavailable {
                eventList(result)
                Divider()
                HStack(spacing: 12) {
                    let start = result.number * LogEventIndex.pageSize
                    if result.index.count > 0 {
                        Text(result.index.count == 1 ? "1 event" :
                            "\(start + 1)–\(start + result.rows.count) of \(result.index.count) events")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if active && number == nil { Text("Following").foregroundStyle(.secondary) }
                    Spacer()
                    Button("First") { move(0) }.disabled(result.number == 0 && number != nil)
                    Button("Previous") { move(result.number - 1) }.disabled(result.number == 0)
                    Button("Next") { move(result.number + 1) }.disabled(result.number == result.index.last)
                    Button("Latest") { move(nil) }.disabled(number == nil)
                }.controlSize(.small)
            } else { Spacer() }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .onAppear { if find { search = true } }
        .onChange(of: model.findRequest) { _, _ in search = true }
        .onChange(of: query) { _, _ in move(0) }
        .onExitCommand {
            if search && !query.text.isEmpty { events.query.text = "" }
            else if search { search = false }
            else if query != LogEventQuery() { reset() }
            else { back() }
        }
        .task(id: current.input) {
            var consumed: Int?
            while !Task.isCancelled && model.generation == current.generation && model.selectedID == id {
                let report = model.report
                if report.unavailable { return }
                if !report.loading && consumed != report.activity.count {
                    let snapshot = LogEventRequest(generation: current.generation, query: current.query,
                        number: current.number, count: report.activity.count, damaged: current.damaged, target: current.target)
                    await browser.load(snapshot, id: id, report: report, readPage: model.eventReader)
                    consumed = snapshot.count
                    if report.damaged || report.checkedFinish != nil || browser.failed { return }
                }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
        }
        .onDisappear { browser.stop() }
    }

    private func eventList(_ result: LogEventBrowser.Result) -> some View {
        let revision = layoutRevision
        let input = request.input
        func isCurrent() -> Bool {
            model.selectedID == id && result.index.generation == model.generation && request.input == input
                && browser.result?.number == result.number && browser.result?.rows.last?.id == result.rows.last?.id
        }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(result.rows) { row in
                        let selected = !result.missing && target?.ordinal == row.id.ordinal
                        OperationLogEventRow(record: row.record, initiallyExpanded: expanded, highlighted: selected,
                                             operation: model.report.activity.header?.operation,
                                             savedPage: $events.details[row.id.ordinal])
                            .focused($eventFocus, equals: row.id.ordinal)
                            .accessibilityFocused($eventVoice, equals: row.id.ordinal)
                            .background {
                                if let restored = restoreAnchor, restored.ordinal == row.id.ordinal {
                                    LogEventAnchorView(location: location).allowsHitTesting(false)
                                }
                            }
                            .logRow(row.id.ordinal, in: "events-scroll", revision: revision)
                        Divider()
                    }
                }
            }
            .coordinateSpace(name: "events-scroll")
            .onPreferenceChange(LogLayoutFrames<Int>.self) { layouts in
                guard restoreAnchor == nil, isCurrent(), let frames = layouts[layoutRevision],
                      let first = LogRowFrames<Int>.first(in: frames), let frame = frames[first] else { return }
                let position = LogVisit.Events.Anchor(ordinal: first, inset: max(0, -frame.minY))
                if position != events.anchor { events.anchor = position }
            }
            .task(id: result.rows.last?.id) {
                let restored = restoreAnchor
                await Task.yield()
                guard !Task.isCancelled, isCurrent() else { return }
                let visible = Set(result.rows.map(\.id.ordinal))
                if !events.details.keys.allSatisfy(visible.contains) {
                    events.details = events.details.filter { visible.contains($0.key) }
                }
                if let restored, let nearest = result.rows.min(by: {
                    abs($0.id.ordinal - restored.ordinal) < abs($1.id.ordinal - restored.ordinal)
                }), number != nil || !active {
                    if nearest.id.ordinal == restored.ordinal {
                        // The row and its clip view can be installed after the
                        // event page is published. Preserve the saved position
                        // until the native layout can apply it.
                        let deadline = ContinuousClock.now + .seconds(2)
                        var applied = location.restore(inset: restored.inset)
                        while !applied && ContinuousClock.now < deadline {
                            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                            guard !Task.isCancelled, isCurrent(), restoreAnchor == restored else { return }
                            applied = location.restore(inset: restored.inset)
                        }
                        if !applied { proxy.scrollTo(nearest.id.ordinal, anchor: .top) }
                    } else {
                        proxy.scrollTo(nearest.id.ordinal, anchor: .top)
                    }
                } else if let target, !result.missing {
                    proxy.scrollTo(target.ordinal, anchor: .top)
                    eventFocus = target.ordinal; eventVoice = target.ordinal
                } else if number == nil, let last = result.rows.last { proxy.scrollTo(last.id.ordinal, anchor: .bottom) }
                else if let first = result.rows.first { proxy.scrollTo(first.id.ordinal, anchor: .top) }
                if restored != nil {
                    // Pending preference deliveries belong to the viewport
                    // before restoration, even if they contain the same rows.
                    layoutRevision = UUID()
                    restoreAnchor = nil
                }
            }
        }
    }
}

struct OperationLogEventRow: View {
    let record: OperationLogRecord
    let highlighted: Bool
    let operation: CoreOperation?
    private let savedPage: Binding<Int?>?
    @LogViewState private var localPage: Int?
    private var page: Int? {
        get { if let savedPage { return savedPage.wrappedValue }; return localPage }
        nonmutating set { if let savedPage { savedPage.wrappedValue = newValue } else { localPage = newValue } }
    }
    private var expanded: Bool { page != nil }
    init(record: OperationLogRecord, initiallyExpanded: Bool = false, highlighted: Bool = false,
         operation: CoreOperation? = nil, savedPage: Binding<Int?>? = nil) {
        self.record = record; self.highlighted = highlighted; self.operation = operation
        self.savedPage = initiallyExpanded ? nil : savedPage
        _localPage = LogViewState(initialValue: initiallyExpanded ? 0 : nil)
    }
    var body: some View {
        let number = record.sequence.map { "#\($0)" } ?? "Client"
        let label = LogEventQuery.title(record, operation: operation)
        let hasDetails = OperationLogPresentation.hasDetails(record)
        let line = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(record.time, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
            Text(number).monospacedDigit().fontWeight(.medium)
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if hasDetails {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        VStack(alignment: .leading, spacing: 6) {
            if hasDetails {
                Button { page = expanded ? nil : 0 } label: { line }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(number), \(record.time.formatted(date: .omitted, time: .standard)), \(label), Technical Details")
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .accessibilityAddTraits(highlighted ? .isSelected : [])
                    .accessibilityIdentifier("log-event-" + number)
            } else {
                line.accessibilityElement(children: .combine)
                    .accessibilityAddTraits(highlighted ? .isSelected : [])
            }
            if hasDetails && expanded {
                Text("Technical Details").font(.callout.weight(.medium))
                let lines = OperationLogPresentation.details(record)
                if lines.isEmpty { Text("No additional saved fields.").foregroundStyle(.secondary) }
                else { OperationLogDetailPage(details: lines, page: Binding(get: { page ?? 0 }, set: { page = $0 })) }
            }
        }.padding(.vertical, 9).padding(.horizontal, 8)
            .background(highlighted ? Color.accentColor.opacity(0.10) : .clear)
            .overlay(alignment: .leading) { if highlighted { Rectangle().fill(Color.accentColor).frame(width: 3) } }
    }
}

// One expanded row must not create hundreds of selectable Text layouts inside
// the timeline. Pages replace their contents instead of accumulating.
struct OperationLogDetailPage: View {
    static let pageSize = 40
    static func height(_ lines: [String]) -> CGFloat {
        // Arithmetic only: no TextKit measurement/layout feedback into SwiftUI.
        let wrappedLines = lines.reduce(0) { $0 + max(1, ($1.count + 69) / 70) }
        return CGFloat(min(220, max(22, wrappedLines * (wrappedLines <= 8 ? 14 : 16) + 8)))
    }
    @MainActor static func copy(_ details: [String], to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(details.joined(separator: "\n"), forType: .string)
    }
    let details: [String]
    @Binding var page: Int
    static func range(count: Int, page: Int) -> Range<Int> {
        let start = min(max(0, page), max(0, count - 1) / pageSize) * pageSize
        return start..<min(count, start + pageSize)
    }
    var body: some View {
        let range = Self.range(count: details.count, page: page)
        VStack(alignment: .leading, spacing: 4) {
            if details.count > Self.pageSize {
                HStack {
                    Text("Details \(range.lowerBound + 1)–\(range.upperBound) of \(details.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Previous") { page = max(0, page - 1) }.disabled(range.lowerBound == 0)
                        .accessibilityLabel("Previous detail page")
                    Button("Next") { page += 1 }.disabled(range.upperBound == details.count)
                        .accessibilityLabel("Next detail page")
                }.font(.caption)
            }
            Button("Copy Details") { Self.copy(details) }.font(.caption)
                .help("Copy all sanitized details of this event, including every page.")
            OperationLogDetailText(text: details[range].joined(separator: "\n"))
                .frame(height: Self.height(Array(details[range])))
        }
    }
}

// TextKit owns selection and internal scrolling. A bounded viewport keeps changes
// to text/pagination out of SwiftUI's row measurement graph.
private struct OperationLogDetailText: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 220))
        view.isEditable = false; view.isSelectable = true; view.isRichText = false
        view.setAccessibilityLabel("Operation event details")
        view.drawsBackground = false; view.textColor = .labelColor
        view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.minSize = .zero; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 700, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 4, height: 4)
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: 0, length: 0))
            scroll.contentView.scroll(to: .zero)
        }
    }
}
