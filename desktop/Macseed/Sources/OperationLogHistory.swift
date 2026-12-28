import AppKit
import SwiftUI

// Width can change the panel's size. Only the toolbar changes its visibility.
struct LogHistoryLayout: Equatable {
    static func sidebarWidth(_ width: CGFloat) -> CGFloat { min(252, max(224, width * 0.255)) }
    private(set) var hidden = false
    var button: String { hidden ? "Show History" : "Hide History" }
    mutating func toggle() { hidden.toggle() }
}

// A visit stores only UI choices. No records, result pages, indexes or reports
// live here. A fresh reader must validate the source before applying a visit.
struct LogVisit {
    struct Source {
        let device: dev_t
        let inode: ino_t
        let offset: Int64
        let time: Date?
        let operation: CoreOperation?
        let finished: Bool
        let digest: String?

        init(_ cursor: OperationLogCursor, _ report: OperationLogReport) {
            device = cursor.device; inode = cursor.inode; offset = cursor.offset
            time = report.activity.header?.time; operation = report.activity.header?.operation
            finished = cursor.finishSeen; digest = report.checkedFinish?.integritySHA256
        }
        func accepts(_ other: Source) -> Bool {
            device == other.device && inode == other.inode && time == other.time && operation == other.operation &&
                (finished ? other.finished && offset == other.offset && digest == other.digest : offset <= other.offset)
        }
    }

    struct Summary {
        var open = Set<String>()
        var changes = false
        var details = false
        var timeline = false
        var shellChecks = false
        var anchor: String?
    }
    struct Events {
        var query = LogEventQuery()
        var number: Int? = 0
        var target: LogPosition?
        struct Anchor: Equatable {
            let ordinal: Int
            let inset: CGFloat
        }
        var anchor: Anchor?
        // The current 64-match page bounds the disclosure map.
        var details: [Int: Int] = [:]
        mutating func move(_ page: Int?) {
            target = nil; number = page; anchor = nil; details.removeAll()
        }
        init(active: Bool, target: LogPosition? = nil, filter: LogEventQuery.Focus = .all) {
            self.target = target
            query.focus = filter
            number = target.map { $0.ordinal / LogEventIndex.pageSize } ?? (active ? nil : 0)
            if let target { details[target.ordinal] = 0 }
        }
    }
    var summary = Summary()
    var all = false
    var events = Events(active: false)
    var returnTo = "all"
    var source: Source?
}

// Each selection gets a new observable owner. Delayed writes from an old
// view cannot change the saved value or the next visit to the same UUID.
final class LogReadingState: ObservableObject {
    @Published var visit = LogVisit()
    private(set) var navigation = UUID()

    func open(_ events: LogVisit.Events) {
        navigation = UUID()
        visit.events = events
        visit.all = true
    }

    func show(_ point: LogPosition?, from key: String, active: Bool, omissions: Bool = false) {
        visit.returnTo = key
        open(LogVisit.Events(active: active, target: point, filter: omissions ? .gaps : .all))
    }
}

// History filters only classify the operation kind. The authoritative process
// outcome is the same one used by the viewer, independent of evidence counts.
enum LogHistoryKind: String, CaseIterable {
    case all = "All Operations", capture = "Capture", rebuild = "Rebuild", check = "Check"

    func includes(_ operation: CoreOperation?) -> Bool {
        if self == .all { return true }
        switch operation {
        case .capturePrepare, .captureExecute, .captureIdentityInspect, .captureScriptInspect: return self == .capture
        case .bundleInspect, .restorePrepare, .restoreExecute, .secureRestoreCompare,
             .secureRestoreInventory, .sshRestoreReview: return self == .rebuild
        case .environmentCompare, .secureCheckInventory, .secureCheckCompare: return self == .check
        case .capabilities, nil: return false
        }
    }
}

struct LogHistoryFilter: Equatable {
    var kind: LogHistoryKind = .all
    var failedOnly = false
    var title: String {
        [kind == .all ? nil : kind.rawValue, failedOnly ? "Failed Only" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum LogDay: Hashable {
    case date(Date), unknown

    init(_ date: Date, calendar: Calendar) {
        self = date.timeIntervalSinceReferenceDate.isFinite ? .date(calendar.startOfDay(for: date)) : .unknown
    }

    func title(now: Date, calendar: Calendar, compact: Bool = false) -> String {
        guard case let .date(date) = self else { return "Unknown date" }
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        let thisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        if thisYear, let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        var style = Date.FormatStyle.dateTime.month(compact ? .abbreviated : .wide).day().locale(LogLabels.locale)
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        if !thisYear { style = style.year() }
        return date.formatted(style)
    }
}

struct LogDayGroup: Identifiable {
    let id: LogDay
    let title: String
    let shortTitle: String
    var rows: [OperationLogHistory] = []
    var failures = 0
    var pending = 0

    func label(containsSelection: Bool) -> String {
        var text = "\(title), \(rows.count) \(rows.count == 1 ? "operation" : "operations"), \(failures) failed"
        if pending > 0 { text += ", \(pending) results pending" }
        if containsSelection { text += ", contains current operation" }
        return text
    }
}

enum LogHistoryAnchor: Hashable {
    case day(LogDay), row(UUID)
}

// The browser retains filters, disclosure and scroll position while History is
// hidden. It groups header metadata only. The journal stays with the viewer.
@MainActor final class LogHistoryBrowser: ObservableObject {
    private struct Place {
        var expanded: Set<LogDay>
        var anchor: LogHistoryAnchor?
        var selected: UUID?
    }
    @Published private(set) var days: [LogDayGroup] = []
    @Published private(set) var expanded = Set<LogDay>()
    @Published private(set) var filter = LogHistoryFilter()
    @Published private(set) var scrollRequest = UUID()
    private(set) var centerSelection = false
    private(set) var scrollTarget: LogHistoryAnchor?
    private(set) var anchor: LogHistoryAnchor?
    private(set) var frames: [LogHistoryAnchor: CGRect] = [:]
    private(set) var observedScrollRequest: UUID?

    func observe(_ measurements: [LogHistoryAnchor: CGRect], for request: UUID, height: CGFloat = .infinity) {
        guard request == scrollRequest else { return }
        // A later clip change can move a previously visible target outside
        // the viewport. This observation is independent of scroll ownership.
        observedScrollRequest = nil
        let values = visibleFrames(measurements)
        guard !values.isEmpty else { return }
        frames = values
        // Ignore a subpoint sliver of the preceding row at a rounded clip origin.
        if let first = values.filter({ $0.value.maxY > 1 && $0.value.minY < height })
            .min(by: { $0.value.minY < $1.value.minY }) {
            anchor = first.key
        }
        if let target = scrollTarget {
            guard let frame = values[target], !frame.isEmpty, frame.minY >= 0,
                  frame.maxY <= height else { return }
        }
        observedScrollRequest = request
    }

    private func visibleFrames(_ values: [LogHistoryAnchor: CGRect]) -> [LogHistoryAnchor: CGRect] {
        let headers = Set(days.map(\.id))
        let rows = Set(visible)
        return values.filter { key, _ in
            switch key {
            case .day(let id): return headers.contains(id)
            case .row(let id): return rows.contains(id)
            }
        }
    }

    private var original: Place?
    private var initialDay = true
    private var calendar = Calendar.current
    private var now = Date()
    private var activeID: UUID?
    private var entries: [OperationLogHistory] = []
    private(set) var pending: [OperationLogHistory] = []
    private(set) var timeLabels: [UUID: String] = [:]
    var count: Int { days.reduce(0) { $0 + $1.rows.count } }
    var partial: Bool { filter.failedOnly && !pending.isEmpty }
    var countText: String {
        if filter == LogHistoryFilter() {
            return entries.count == 1 ? "1 operation" : "\(entries.count) operations"
        }
        return partial ? "\(count) of \(entries.count - pending.count) loaded" : "\(count) of \(entries.count)"
    }
    var visible: [UUID] {
        days.filter { expanded.contains($0.id) }.flatMap { $0.rows.map(\.id) }
    }
    func day(of id: UUID?) -> LogDay? {
        days.first { group in group.rows.contains { $0.id == id } }?.id
    }
    func hidden(_ id: UUID?) -> Bool {
        filter != LogHistoryFilter() && entries.contains { $0.id == id } && day(of: id) == nil
    }
    private func key(_ entry: OperationLogHistory) -> LogDay { LogDay(entry.header.time, calendar: calendar) }
    private func failed(_ entry: OperationLogHistory) -> Bool {
        entry.id != activeID && !entry.needsInspection && OperationLogPresentation.outcome(entry.finish) == "Failed"
    }

    func update(_ sorted: [OperationLogHistory], selected: UUID?, active: UUID?, refresh: Bool = false) {
        entries = sorted
        activeID = active
        if refresh {
            timeLabels = OperationLogHistoryList.timeLabels(entries, calendar: calendar)
            let available = Set(entries.map(key))
            expanded.formIntersection(available)
            original?.expanded.formIntersection(available)
            if entries.isEmpty { initialDay = true; original = nil; anchor = nil }
        }
        rebuild(selected: selected)
        if refresh || validAnchor(anchor) != anchor || validAnchor(scrollTarget) != scrollTarget { restore(anchor) }
        else { frames = visibleFrames(frames) }
    }

    func changeCalendar(_ next: Calendar, now: Date, selected: UUID?) {
        func convert(_ days: Set<LogDay>) -> Set<LogDay> {
            Set(entries.filter { days.contains(key($0)) }.map { LogDay($0.header.time, calendar: next) })
        }
        func convertAnchor(_ anchor: LogHistoryAnchor?) -> LogHistoryAnchor? {
            guard case let .day(old) = anchor, let item = entries.first(where: { key($0) == old }) else { return anchor }
            return .day(LogDay(item.header.time, calendar: next))
        }
        expanded = convert(expanded)
        anchor = convertAnchor(anchor)
        if var saved = original {
            saved.expanded = convert(saved.expanded)
            saved.anchor = convertAnchor(saved.anchor)
            original = saved
        }
        calendar = next
        self.now = now
        timeLabels = OperationLogHistoryList.timeLabels(entries, calendar: calendar)
        rebuild(selected: selected)
        restore(anchor)
    }

    private func rebuild(selected: UUID?) {
        var groups: [LogDayGroup] = []
        pending = []
        for entry in entries where filter.kind.includes(entry.header.operation) {
            let checking = entry.needsInspection && entry.id != activeID
            if checking { pending.append(entry) }
            let failure = failed(entry)
            guard !filter.failedOnly || failure else { continue }
            let day = key(entry)
            if groups.last?.id != day {
                groups.append(LogDayGroup(id: day, title: day.title(now: now, calendar: calendar),
                    shortTitle: day.title(now: now, calendar: calendar, compact: true)))
            }
            let index = groups.count - 1
            groups[index].rows.append(entry)
            if failure { groups[index].failures += 1 }
            if checking { groups[index].pending += 1 }
        }
        days = groups
        if initialDay, let first = days.first {
            let preferred = day(of: selected)
            expanded = [preferred ?? first.id]
            initialDay = false
            if let selected, preferred != nil { restore(.row(selected)) }
            else { restore(.day(first.id)) }
        }
    }

    func setFilter(_ value: LogHistoryFilter, selected: UUID?) {
        guard filter != value else { return }
        if filter == LogHistoryFilter() {
            original = Place(expanded: expanded, anchor: anchor, selected: selected)
        }
        filter = value
        initialDay = value != LogHistoryFilter() || original == nil
        expanded = []
        anchor = nil
        rebuild(selected: selected)
        if value == LogHistoryFilter(), let saved = original {
            original = nil
            expanded = saved.expanded
            if let selected, selected != saved.selected, let group = day(of: selected) {
                expanded.insert(group)
                restore(.row(selected))
            } else { restore(saved.anchor) }
        } else if days.isEmpty {
            restore(nil)
        }
    }

    func reveal(_ id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        var value = filter
        if !value.kind.includes(entry.header.operation) { value.kind = .all }
        if value.failedOnly && !failed(entry) { value.failedOnly = false }
        setFilter(value, selected: id)
        expanded.insert(key(entry))
        restore(.row(id))
    }

    func toggle(_ day: LogDay, open: Bool? = nil) {
        initialDay = false
        if open ?? !expanded.contains(day) { expanded.insert(day) }
        else { expanded.remove(day) }
        restore(.day(day))
    }

    func setAll(_ open: Bool) {
        initialDay = false
        let current = Set(days.map(\.id))
        if open { expanded.formUnion(current) } else { expanded.subtract(current) }
        restore(anchor)
    }

    private func validAnchor(_ target: LogHistoryAnchor?) -> LogHistoryAnchor? {
        switch target {
        case .row(let id):
            guard let group = day(of: id) else { return nil }
            return expanded.contains(group) ? target : .day(group)
        case .day(let id):
            return days.contains(where: { $0.id == id }) ? target : nil
        case nil:
            return nil
        }
    }

    func moveSelection(to id: UUID) {
        restore(.row(id), center: true)
    }

    private func restore(_ target: LogHistoryAnchor?, center: Bool = false) {
        centerSelection = center
        anchor = validAnchor(target)
        scrollTarget = anchor
        frames = visibleFrames(frames)
        scrollRequest = UUID()
    }
}

private struct LogHistoryRow: View, Hashable {
    let operation: CoreOperation?
    let time: String
    let start: Date
    let end: Date?
    let status: String
    let incomplete: Bool
    let legacy: Bool
    let matches: String?

    init(_ entry: OperationLogHistory, time: String, active: Bool, matches: String?) {
        operation = entry.header.operation
        self.time = time
        start = entry.header.time
        end = entry.finish?.time
        status = active ? "Running" : entry.needsInspection ? "Checking log…" : OperationLogPresentation.outcome(entry.finish)
        incomplete = !active && !entry.needsInspection && entry.incomplete
        legacy = !active && !entry.needsInspection && entry.header.schema == 1
        self.matches = matches
    }

    private var symbol: (String, Color) {
        switch status {
        case "Completed": return ("checkmark.circle", .green)
        case "Failed", "Failed Before Launch": return ("xmark.circle", .red)
        case "Stopped": return ("stop.circle", .secondary)
        case "Running": return ("clock", .secondary)
        case "Checking log…": return ("ellipsis.circle", .secondary)
        default: return ("questionmark.circle", .secondary)
        }
    }
    private var integrity: (symbol: String, text: String)? {
        if incomplete { return ("info.circle", "Incomplete log") }
        return legacy ? ("questionmark.circle", "Legacy log · Integrity unknown") : nil
    }
    private var timing: String {
        [time, LogLabels.duration(start, end)].compactMap { $0 }.joined(separator: " · ")
    }
    private var compactTime: String {
        guard let end else { return time }
        let seconds = end.timeIntervalSince(start)
        guard seconds >= 1, LogLabels.duration(start, end) != nil else { return timing }
        let short = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .narrow).locale(LogLabels.locale))
        return "\(time) · \(short)"
    }
    private var parts: [String] {
        OperationLogPresentation.operation(operation)
            .replacingOccurrences(of: " / ", with: " · ").components(separatedBy: " · ")
    }
    private var mode: String {
        (Array(parts.dropFirst()) + [matches].compactMap { $0 }).joined(separator: " · ")
    }
    var body: some View {
        let description = [parts.first, mode, status, timing, integrity?.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol.0).foregroundStyle(symbol.1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(parts[0]).font(.body.weight(.semibold)).foregroundStyle(.primary).layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(status).foregroundStyle(status == "Failed" ? Color.red : Color.secondary)
                        .multilineTextAlignment(.trailing)
                }
                if !mode.isEmpty { Text(mode) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        Text(timing).fixedSize()
                        Text(compactTime).fixedSize(horizontal: false, vertical: true)
                    }.monospacedDigit()
                    if let integrity {
                        Spacer(minLength: 0)
                        Image(systemName: integrity.symbol).help(integrity.text).accessibilityLabel(integrity.text)
                    }
                }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle()).help(description)
        .accessibilityElement(children: .ignore).accessibilityLabel(description)
    }
}

private struct LogHistoryMenu: NSViewRepresentable {
    let browser: LogHistoryBrowser
    let model: OperationLogViewerModel
    let clear: () -> Void

    @MainActor final class Coordinator: NSObject {
        var actions: LogHistoryMenu
        init(_ actions: LogHistoryMenu) { self.actions = actions }
        @objc func filter(_ item: NSMenuItem) {
            let browser = actions.browser
            var value = browser.filter
            if let kind = LogHistoryKind(rawValue: item.title) { value.kind = kind }
            else { value.failedOnly.toggle() }
            browser.setFilter(value, selected: actions.model.selectedID)
        }
        @objc func expand() { actions.browser.setAll(true) }
        @objc func collapse() { actions.browser.setAll(false) }
        @objc func refresh() { actions.model.requestHistory() }
        @objc func clear() { actions.clear() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.isBordered = false
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.setAccessibilityLabel("History actions")
        button.toolTip = "History actions"
        let menu = NSMenu(title: "History actions")
        menu.autoenablesItems = false
        let image = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        image.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "History actions")
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = context.coordinator
        }
        for kind in LogHistoryKind.allCases { add(kind.rawValue, #selector(Coordinator.filter(_:))) }
        menu.addItem(.separator())
        add("Failed Only", #selector(Coordinator.filter(_:)))
        menu.addItem(.separator())
        add("Expand All", #selector(Coordinator.expand))
        add("Collapse All", #selector(Coordinator.collapse))
        menu.addItem(.separator())
        add("Refresh History", #selector(Coordinator.refresh))
        menu.addItem(.separator())
        add("Clear Logs", #selector(Coordinator.clear))
        button.menu = menu
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.actions = self
        guard let menu = button.menu else { return }
        for kind in LogHistoryKind.allCases {
            menu.item(withTitle: kind.rawValue)?.state = browser.filter.kind == kind ? .on : .off
        }
        menu.item(withTitle: "Failed Only")?.state = browser.filter.failedOnly ? .on : .off
        menu.item(withTitle: "Expand All")?.isEnabled = !browser.days.isEmpty
        menu.item(withTitle: "Collapse All")?.isEnabled = !browser.days.isEmpty
        menu.item(withTitle: "Refresh History")?.isEnabled = !model.clearing
        menu.item(withTitle: "Clear Logs")?.isEnabled = !model.history.isEmpty && !model.clearing
    }
}

// Native clip-view scrolling does not always update scrollPosition on macOS.
// Measure only mounted rows, using stable record IDs instead of list indexes.
struct LogRowFrames<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: CGRect] { [:] }
    static func reduce(value: inout [ID: CGRect], nextValue: () -> [ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
    static func first(in frames: [ID: CGRect]) -> ID? {
        frames.filter { $0.value.maxY > 0 }.min { $0.value.minY < $1.value.minY }?.key
    }
}

// Keep each frame with the layout that measured it. SwiftUI can deliver
// preferences from children that have not left the old layout yet.
struct LogLayoutFrames<ID: Hashable>: PreferenceKey {
    static var defaultValue: [UUID: [ID: CGRect]] { [:] }
    static func reduce(value: inout [UUID: [ID: CGRect]], nextValue: () -> [UUID: [ID: CGRect]]) {
        for (request, frames) in nextValue() {
            value[request, default: [:]].merge(frames, uniquingKeysWith: { _, new in new })
        }
    }
}

extension View {
    func logRow<ID: Hashable>(_ id: ID, in space: String) -> some View {
        self.background {
            GeometryReader { proxy in
                Color.clear.preference(key: LogRowFrames<ID>.self, value: [id: proxy.frame(in: .named(space))])
            }
        }.id(id)
    }

    func logRow<ID: Hashable>(_ id: ID, in space: String, revision: UUID) -> some View {
        self.background {
            GeometryReader { proxy in
                Color.clear.preference(key: LogLayoutFrames<ID>.self,
                    value: [revision: [id: proxy.frame(in: .named(space))]])
            }
        }.id(id)
    }
}

struct OperationLogHistoryList: View {
    @ObservedObject var model: OperationLogViewerModel
    @ObservedObject private var browser: LogHistoryBrowser
    let activeID: UUID?
    @FocusState private var resetFocus: Bool
    @State private var confirm = false

    init(model: OperationLogViewerModel, activeID: UUID?) {
        self.model = model
        browser = model.historyBrowser
        self.activeID = activeID
    }

    static func sorted(_ entries: [OperationLogHistory]) -> [OperationLogHistory] {
        var seen = Set<UUID>()
        return entries.sorted {
            let lhs = $0.header.time.timeIntervalSinceReferenceDate
            let rhs = $1.header.time.timeIntervalSinceReferenceDate
            if lhs.isFinite != rhs.isFinite { return lhs.isFinite }
            if lhs.isFinite && lhs != rhs { return lhs > rhs }
            return $0.id.uuidString < $1.id.uuidString
        }.filter { seen.insert($0.id).inserted }
    }
    static func timeLabels(_ entries: [OperationLogHistory], calendar: Calendar = .current) -> [UUID: String] {
        var format = Date.FormatStyle.dateTime.hour().minute().second().locale(LogLabels.locale)
        format.timeZone = calendar.timeZone
        format.calendar = calendar
        let groups = Dictionary(grouping: entries) { entry in
            "\(entry.header.operation?.rawValue ?? "")/\(floor(entry.header.time.timeIntervalSince1970))"
        }
        var times: [UUID: String] = [:]
        for group in groups.values {
            let style = group.count > 1 ? format.secondFraction(.fractional(3)) : format
            let labels = Dictionary(grouping: group) {
                $0.header.time.timeIntervalSinceReferenceDate.isFinite ? $0.header.time.formatted(style) : "Unknown time"
            }
            for (label, peers) in labels {
                for (index, entry) in peers.enumerated() {
                    times[entry.id] = peers.count == 1 ? label : "\(label) (\(index + 1) of \(peers.count))"
                }
            }
        }
        return times
    }

    private var background: some View {
        Color(nsColor: .controlBackgroundColor).overlay(Color.primary.opacity(0.035))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("History").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if model.historyLoaded && !model.historyFailed && !model.historyLoading {
                    Text(browser.countText).font(.callout).foregroundStyle(.secondary)
                }
                LogHistoryMenu(browser: browser, model: model, clear: { confirm = true })
                    .frame(width: 24, height: 22)
            }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 6)
            if browser.filter != LogHistoryFilter() {
                HStack {
                    Text(browser.filter.title).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Button { browser.setFilter(LogHistoryFilter(), selected: model.selectedID) } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).focused($resetFocus).accessibilityLabel("Reset history filters").help("Reset history filters")
                }.padding(.horizontal, 16).padding(.vertical, 4)
                if browser.hidden(model.selectedID) {
                    note("Current operation hidden by filter")
                }
            }
            if model.historyFailed {
                note("Couldn’t read or update history. Refresh to try again.")
            } else if model.history.isEmpty {
                if model.historyLoading || !model.historyLoaded {
                    ProgressView("Reading history…").controlSize(.small).padding(14)
                } else { note("No saved operation logs.") }
            } else if browser.days.isEmpty && !browser.partial {
                note("No matching operations")
            }
            if browser.partial {
                Button("Check more results (\(browser.pending.count) pending)") {
                    for entry in browser.pending.prefix(4) { model.scheduleInspection(entry) }
                }.buttonStyle(.link).font(.callout).padding(.horizontal, 16).padding(.vertical, 5)
            }
            list
        }
        .background(background)
        .alert("Clear Operation Logs?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) { }
            Button("Clear Logs", role: .destructive) { Task { await model.clear() } }
        } message: { Text("Delete all saved inactive operation logs, including those hidden by filters. Active logs will be kept.") }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.vertical, 5)
    }

    private var list: some View {
        var items: [HistoryItem] = []
        for group in browser.days {
            let open = browser.expanded.contains(group.id)
            let inside = !open && group.rows.contains { $0.id == model.selectedID }
            items.append(.day(group.id, HistoryHeader(title: group.title, shortTitle: group.shortTitle,
                count: group.rows.count, failures: group.failures, pending: group.pending,
                failedOnly: browser.filter.failedOnly, open: open, inside: inside,
                label: group.label(containsSelection: inside))))
            if open {
                for entry in group.rows {
                    items.append(.operation(entry.id, LogHistoryRow(entry, time: browser.timeLabels[entry.id] ?? "",
                        active: entry.id == activeID, matches: model.matches(entry))))
                }
            }
        }
        return HistoryTable(model: model, items: items, request: browser.scrollRequest,
                            reset: { resetFocus = true })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryHeader: Hashable {
    let title, shortTitle: String
    let count, failures, pending: Int
    let failedOnly, open, inside: Bool
    let label: String

    @MainActor func content(focused: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption).frame(width: 11)
            ViewThatFits(in: .horizontal) {
                Text(title).fixedSize()
                Text(shortTitle).fixedSize(horizontal: false, vertical: true)
            }.fontWeight(.semibold)
            Spacer(minLength: 0)
            if !failedOnly { Text("\(count)").monospacedDigit() }
            if failures > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle")
                    Text("\(failures)").monospacedDigit()
                }.foregroundStyle(.red).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.red.opacity(0.09), in: Capsule())
            }
            if pending > 0 {
                Image(systemName: "ellipsis").help("\(pending) results pending")
            }
        }
        .font(.callout.weight(.medium)).foregroundStyle(inside ? Color.accentColor : Color.secondary)
        .padding(.horizontal, 8).frame(minHeight: 34)
        .overlay(alignment: .top) { Color(nsColor: .separatorColor).frame(height: 1).padding(.horizontal, 7) }
        .overlay(alignment: .leading) { if inside { Capsule().fill(Color.accentColor).frame(width: 2, height: 18) } }
        .overlay { if focused { RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 2) } }
        .contentShape(Rectangle())
    }
}

private enum HistoryItem: Hashable {
    case day(LogDay, HistoryHeader), operation(UUID, LogHistoryRow)

    var id: LogHistoryAnchor {
        switch self {
        case .day(let day, _): return .day(day)
        case .operation(let id, _): return .row(id)
        }
    }
}

private struct HistoryButton: View {
    let item: HistoryItem
    let selected: Bool
    let focused: Bool
    let press: () -> Void

    @ViewBuilder var body: some View {
        switch item {
        case .day(_, let header):
            Button(action: press) { header.content(focused: focused) }
                .buttonStyle(.plain).focusable(false)
                .accessibilityLabel(header.label).accessibilityValue(header.open ? "Expanded" : "Collapsed")
                .accessibilityAddTraits(.isHeader).help(header.label)
        case .operation(let id, let row):
            Button(action: press) {
                row.background(selected ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { if focused { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2) } }
            }
            .buttonStyle(.plain).focusable(false)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(id.uuidString)
        }
    }
}

// The table owns the document and its row rects. SwiftUI draws the same buttons
// in reusable cells, without publishing geometry back through preferences.
private struct HistoryTable: NSViewRepresentable {
    let model: OperationLogViewerModel
    let items: [HistoryItem]
    let request: UUID
    let reset: () -> Void
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.font) var font

    func makeNSView(context: Context) -> Scroll {
        let scroll = Scroll()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let table = scroll.table
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.addTableColumn(NSTableColumn(identifier: .init("history")))
        table.delegate = table
        table.dataSource = table
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(scroll, selector: #selector(Scroll.scrolled),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: Scroll, context: Context) {
        scroll.input = self
        scroll.needsLayout = true
    }

    static func dismantleNSView(_ scroll: Scroll, coordinator: ()) { scroll.detach() }

    final class Table: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
        var input: HistoryTable?
        var heights: [CGFloat] = []
        var dayFocus: LogDay?
        private var hasFocus = false
        var updating = false
        private var items: [HistoryItem] { input?.items ?? [] }

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            heights[row] + (row == heights.count - 1 ? 12 : 0)
        }

        func content(_ item: HistoryItem) -> AnyView {
            let selected = item.id == input?.model.selectedID.map(LogHistoryAnchor.row)
            let focused = hasFocus && (dayFocus.map(LogHistoryAnchor.day) == item.id ||
                (dayFocus == nil && selected))
            return AnyView(HistoryButton(item: item, selected: selected, focused: focused) { [weak self] in
                self?.press(item.id)
            }.padding(.horizontal, 9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.dynamicTypeSize, input?.typeSize ?? .large).environment(\.font, input?.font))
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("historyButton")
            let button = content(items[row])
            if let cell = makeView(withIdentifier: identifier, owner: self) as? NSHostingView<AnyView> {
                cell.rootView = button
                return cell
            }
            let cell = NSHostingView(rootView: button)
            cell.sizingOptions = []
            cell.identifier = identifier
            return cell
        }

        func updateButtons() {
            enumerateAvailableRowViews { _, row in
                guard self.items.indices.contains(row),
                      let cell = self.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSHostingView<AnyView> else { return }
                cell.rootView = self.content(self.items[row])
            }
        }

        private func press(_ anchor: LogHistoryAnchor) {
            guard let model = input?.model, items.contains(where: { $0.id == anchor }) else { return }
            window?.makeFirstResponder(self)
            switch anchor {
            case .day(let day):
                dayFocus = day
                model.historyBrowser.toggle(day)
            case .row(let id):
                dayFocus = nil
                model.pick(id)
            }
            updateButtons()
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .operation = items[row] { return true }
            return false
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, items.indices.contains(selectedRow) else { return }
            press(items[selectedRow].id)
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            hasFocus = true
            updateButtons()
            return true
        }
        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            hasFocus = false
            dayFocus = nil
            updateButtons()
            return true
        }

        // A collapsed group stays keyboard reachable even when there are
        // no operation rows to select. Moving focus leaves the journal open.
        private func moveDayFocus(_ delta: Int) -> Bool {
            guard let days = input?.model.historyBrowser.days else { return false }
            let current = days.firstIndex { $0.id == dayFocus } ?? (delta > 0 ? -1 : days.count)
            let next = current + delta
            guard days.indices.contains(next),
                  let row = items.firstIndex(where: { $0.id == .day(days[next].id) }) else { return false }
            dayFocus = days[next].id
            scrollRowToVisible(row)
            updateButtons()
            return true
        }

        override func keyDown(with event: NSEvent) {
            guard let model = input?.model else { return super.keyDown(with: event) }
            let browser = model.historyBrowser
            switch event.keyCode {
            case 48:
                if !moveDayFocus(event.modifierFlags.contains(.shift) ? -1 : 1) { super.keyDown(with: event) }
            case 123, 124:
                if let day = dayFocus ?? browser.day(of: model.selectedID) ?? browser.days.first?.id {
                    dayFocus = day
                    browser.toggle(day, open: event.keyCode == 124)
                }
            case 36, 49:
                if let dayFocus { press(.day(dayFocus)) }
                else if let id = model.selectedID { press(.row(id)) }
            case 125, 126:
                let ids = browser.visible
                let delta = event.keyCode == 125 ? 1 : -1
                guard !ids.isEmpty else {
                    _ = moveDayFocus(delta)
                    return
                }
                let index = ids.firstIndex { $0 == model.selectedID } ?? (delta > 0 ? -1 : ids.count)
                let next = ids[min(ids.count - 1, max(0, index + delta))]
                press(.row(next))
                browser.moveSelection(to: next)
            default: super.keyDown(with: event)
            }
        }
    }

    final class Scroll: NSScrollView {
        let table = Table()
        var input: HistoryTable?
        private let sizing = NSHostingController(rootView: AnyView(EmptyView()))
        private var cache: [CGFloat: [HistoryItem: CGFloat]] = [:]
        private var cachedWidth: CGFloat = 0
        private var frames: [LogHistoryAnchor: CGRect] = [:]
        private var epoch: UUID?
        private var inspecting = Set<UUID>()

        private func loadRows(_ items: [HistoryItem], width: CGFloat) {
            table.tableColumns[0].width = width
            table.setFrameSize(NSSize(width: width, height: table.frame.height))
            // Measure the exact button at the column width. Selection and
            // focus are overlays, so neither invalidates a cached height.
            table.heights = items.map { item in
                if let height = cache[width]?[item] { return height }
                sizing.rootView = AnyView(table.content(item).fixedSize(horizontal: false, vertical: true))
                let height = ceil(sizing.sizeThatFits(in: CGSize(width: width, height: 0)).height)
                cache[width, default: [:]][item] = height
                return height
            }
            table.reloadData()
            table.layoutSubtreeIfNeeded()
            tile()
        }

        override func layout() {
            super.layout()
            guard !table.updating, let input, !contentView.bounds.isEmpty else { return }
            let browser = input.model.historyBrowser
            guard input.request == browser.scrollRequest else { return }
            let old = table.input
            let width = contentView.bounds.width
            let metricsChanged = cachedWidth != bounds.width || old?.typeSize != input.typeSize || old?.font != input.font
            let reload = metricsChanged || table.tableColumns[0].width != width || old?.items != input.items
            let requested = old?.request != input.request
            let target = old == nil || !requested ? browser.anchor : browser.scrollTarget
            table.updating = true
            table.input = input
            if reload {
                if metricsChanged || epoch != input.model.historyEpoch {
                    cachedWidth = bounds.width
                    cache.removeAll()
                }
                loadRows(input.items, width: width)
                // A legacy scroller occupies space only when the document
                // overflows. Resolve that width before positioning any row.
                if contentView.bounds.width != width {
                    loadRows(input.items, width: contentView.bounds.width)
                }
                frames.removeAll(keepingCapacity: true)
                for (index, item) in input.items.enumerated() {
                    var rect = table.rect(ofRow: index).insetBy(dx: 9, dy: 0)
                    rect.size.height = table.heights[index]
                    frames[item.id] = rect
                }
            }
            let selectedID = input.model.selectedID.map(LogHistoryAnchor.row)
            let selection = input.items.firstIndex { $0.id == selectedID }
            if table.selectedRow != (selection ?? -1) {
                table.selectRowIndexes(selection.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
                table.updateButtons()
            }
            if let day = table.dayFocus, frames[.day(day)] == nil { table.dayFocus = nil }
            if window?.firstResponder === table, selection == nil, table.dayFocus == nil {
                table.dayFocus = browser.day(of: input.model.selectedID) ?? browser.days.first?.id
                table.updateButtons()
                if table.dayFocus == nil && browser.filter != LogHistoryFilter() { input.reset() }
            }
            if (requested || reload), let target, let row = frames[target] {
                let viewport = contentView.bounds
                var y = row.minY
                if requested && old != nil && browser.centerSelection {
                    y = viewport.contains(row) ? viewport.minY : row.midY - viewport.height / 2
                } else if requested && old != nil, case .day = target, browser.frames[target] != nil {
                    y = min(row.minY, max(viewport.minY, row.maxY - viewport.height))
                } else if !requested, let previous = browser.frames[target] {
                    y -= previous.minY
                }
                var destination = viewport
                destination.origin.y = y
                contentView.scroll(to: contentView.constrainBoundsRect(destination).origin)
                reflectScrolledClipView(contentView)
            }
            table.updating = false
            scrolled()
        }

        @objc func scrolled() {
            guard !table.updating, let input = table.input else { return }
            let model = input.model
            let browser = model.historyBrowser
            guard input.request == browser.scrollRequest else { return }
            let viewport = contentView.bounds
            guard table.tableColumns[0].width == viewport.width else {
                needsLayout = true
                return
            }
            browser.observe(frames.mapValues { $0.offsetBy(dx: -viewport.minX, dy: -viewport.minY) },
                            for: input.request, height: viewport.height)
            if epoch != model.historyEpoch {
                inspecting.removeAll()
                epoch = model.historyEpoch
            }
            let pending = browser.pending.filter { frames[.row($0.id)]?.intersects(viewport) == true }
            let visible = Set(pending.map(\.id))
            if !browser.filter.failedOnly {
                for id in inspecting.subtracting(visible) { model.cancelInspection(id) }
            }
            for entry in pending where !inspecting.contains(entry.id) { model.scheduleInspection(entry) }
            inspecting = visible
        }

        func detach() {
            if let model = input?.model, !model.historyBrowser.filter.failedOnly {
                for id in inspecting { model.cancelInspection(id) }
            }
            input = nil
            table.input = nil
        }
    }
}
