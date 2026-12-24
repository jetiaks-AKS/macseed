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

struct LogHistoryRow: View {
    let entry: OperationLogHistory
    let time: String
    let active: Bool
    let selected: Bool
    let focused: Bool
    let matches: String?

    private var status: String {
        if active { return "Running" }
        if entry.needsInspection { return "Checking log…" }
        return OperationLogPresentation.outcome(entry.finish)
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
        guard !active, !entry.needsInspection else { return nil }
        if entry.incomplete { return ("info.circle", "Incomplete log") }
        return entry.header.schema == 1 ? ("questionmark.circle", "Legacy log · Integrity unknown") : nil
    }
    private var timing: String {
        [time, LogLabels.duration(entry.header.time, entry.finish?.time)].compactMap { $0 }.joined(separator: " · ")
    }
    private var compactTime: String {
        guard let end = entry.finish?.time else { return time }
        let seconds = end.timeIntervalSince(entry.header.time)
        guard seconds >= 1, LogLabels.duration(entry.header.time, end) != nil else { return timing }
        let short = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .narrow).locale(LogLabels.locale))
        return "\(time) · \(short)"
    }
    private var parts: [String] {
        OperationLogPresentation.operation(entry.header.operation)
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
        .background(selected ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if focused { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2) } }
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
    @FocusState private var listFocus: Bool
    @FocusState private var dayFocus: LogDay?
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

    private func pick(_ id: UUID) {
        dayFocus = nil
        listFocus = true
        model.pick(id)
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        let visible = browser.visible
        guard !visible.isEmpty else { return .ignored }
        let index = visible.firstIndex { $0 == model.selectedID } ?? (delta > 0 ? -1 : visible.count)
        let next = visible[min(visible.count - 1, max(0, index + delta))]
        model.pick(next)
        browser.moveSelection(to: next)
        return .handled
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

    private func header(_ group: LogDayGroup) -> some View {
        let open = browser.expanded.contains(group.id)
        let inside = !open && group.rows.contains { $0.id == model.selectedID }
        let label = group.label(containsSelection: inside)
        return Button {
            dayFocus = group.id
            browser.toggle(group.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption).frame(width: 11)
                ViewThatFits(in: .horizontal) {
                    Text(group.title).fixedSize()
                    Text(group.shortTitle).fixedSize(horizontal: false, vertical: true)
                }.fontWeight(.semibold)
                Spacer(minLength: 0)
                if !browser.filter.failedOnly { Text("\(group.rows.count)").monospacedDigit() }
                if group.failures > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark.circle")
                        Text("\(group.failures)").monospacedDigit()
                    }.foregroundStyle(.red).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.red.opacity(0.09), in: Capsule())
                }
                if group.pending > 0 {
                    Image(systemName: "ellipsis").help("\(group.pending) results pending")
                }
            }
            .font(.callout.weight(.medium)).foregroundStyle(inside ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 8).frame(minHeight: 34)
            .overlay(alignment: .top) { Color(nsColor: .separatorColor).frame(height: 1).padding(.horizontal, 7) }
            .overlay(alignment: .leading) { if inside { Capsule().fill(Color.accentColor).frame(width: 2, height: 18) } }
            .overlay { if dayFocus == group.id { RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable().focused($dayFocus, equals: group.id).focusEffectDisabled()
        .onKeyPress(.leftArrow) { browser.toggle(group.id, open: false); return .handled }
        .onKeyPress(.rightArrow) { browser.toggle(group.id, open: true); return .handled }
        .onKeyPress(.return) { browser.toggle(group.id); return .handled }
        .onKeyPress(.space) { browser.toggle(group.id); return .handled }
        .accessibilityLabel(label).accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader).help(label)
        .background(background)
    }

    private func row(_ entry: OperationLogHistory) -> some View {
        let selected = entry.id == model.selectedID
        return Button { pick(entry.id) } label: {
            LogHistoryRow(entry: entry, time: browser.timeLabels[entry.id] ?? "", active: entry.id == activeID,
                selected: selected, focused: listFocus && dayFocus == nil && selected,
                matches: model.matches(entry))
        }
        .buttonStyle(.plain).focusable(false)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(entry.id.uuidString)
    }

    private enum Item: Identifiable {
        case day(LogDayGroup), operation(OperationLogHistory)

        var id: LogHistoryAnchor {
            switch self {
            case .day(let group): return .day(group.id)
            case .operation(let entry): return .row(entry.id)
            }
        }
    }

    private var items: [Item] {
        var result: [Item] = []
        for group in browser.days {
            result.append(.day(group))
            if browser.expanded.contains(group.id) {
                result.append(contentsOf: group.rows.lazy.map(Item.operation))
            }
        }
        return result
    }

    @ViewBuilder private func content(_ item: Item) -> some View {
        switch item {
        case .day(let group): header(group)
        case .operation(let entry): row(entry)
        }
    }

    private var list: some View {
        let request = browser.scrollRequest
        let rows = items
        return ScrollView {
            // Lay out only bounded metadata. An eager row's appearance says
            // nothing about whether its journal should be read.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { item in
                    content(item).logRow(item.id, in: "history-document", revision: request)
                }
            }
            .coordinateSpace(name: "history-document")
            .backgroundPreferenceValue(LogLayoutFrames<LogHistoryAnchor>.self) { layouts in
                HistoryViewport(model: model, activeID: activeID, request: request,
                    count: rows.count, frames: layouts[request] ?? [:])
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.horizontal, 9).padding(.bottom, 12)
        }
        .focusable().focused($listFocus).focusEffectDisabled()
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.return) {
            guard let id = model.selectedID, browser.visible.contains(id) else { return .ignored }
            pick(id)
            return .handled
        }
        .onChange(of: browser.visible) { _, ids in
            guard listFocus, let id = model.selectedID, !ids.contains(id) else { return }
            dayFocus = browser.day(of: id) ?? browser.days.first?.id
            if dayFocus == nil && browser.filter != LogHistoryFilter() { resetFocus = true }
        }
    }
}

// One document-relative frame map per layout. Only the native clip origin
// changes during a user scroll, so no row needs to remeasure or issue a scroll.
private struct HistoryViewport: NSViewRepresentable {
    let model: OperationLogViewerModel
    let activeID: UUID?
    let request: UUID
    let count: Int
    let frames: [LogHistoryAnchor: CGRect]

    final class Document: NSView {
        override var isFlipped: Bool { true }
        var layoutInfo: HistoryViewport?
        private var applied: UUID?
        private var scheduled = false
        private var epoch: UUID?
        private var inspecting = Set<UUID>()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            if window != nil, let clip = enclosingScrollView?.contentView {
                NotificationCenter.default.addObserver(self, selector: #selector(clipChanged(_:)),
                    name: NSView.boundsDidChangeNotification, object: clip)
                schedule()
            }
        }

        override func layout() { super.layout(); schedule() }

        @objc private func clipChanged(_ notification: Notification) { schedule() }

        func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.measure()
            }
        }

        private func measure() {
            guard window != nil, let scroll = enclosingScrollView else { return }
            scroll.layoutSubtreeIfNeeded()
            guard let info = layoutInfo else { return }
            let browser = info.model.historyBrowser
            let clip = scroll.contentView
            guard info.request == browser.scrollRequest, info.frames.count == info.count,
                  !clip.bounds.isEmpty else { return }
            let viewport = convert(clip.bounds, from: clip)
            if applied != info.request {
                let reopening = applied == nil
                let target = reopening ? browser.anchor : browser.scrollTarget
                // SwiftUI preferences can arrive before AppKit has resized
                // the document. Consume the request only for a complete layout.
                if let bottom = info.frames.values.map(\.maxY).max() {
                    guard abs(bottom - bounds.height) <= 1 else { return }
                }
                if let target {
                    guard let row = info.frames[target], !row.isEmpty else { return }
                    var y = floor(row.minY)
                    if !reopening && browser.centerSelection {
                        y = viewport.contains(row) ? viewport.minY : row.midY - viewport.height / 2
                    } else if !reopening, case .day = target, browser.frames[target] != nil {
                        y = min(row.minY, max(viewport.minY, row.maxY - viewport.height))
                    }
                    var destination = clip.bounds
                    destination.origin.y += (y - viewport.minY) * (clip.isFlipped ? 1 : -1)
                    let origin = clip.constrainBoundsRect(destination).origin
                    applied = info.request
                    if origin != clip.bounds.origin {
                        clip.scroll(to: origin)
                        scroll.reflectScrolledClipView(clip)
                        // Publish only the resulting clip geometry. Later
                        // bounds changes never reapply this request.
                        schedule()
                        return
                    }
                } else { applied = info.request }
            }
            let frames = info.frames.mapValues { $0.offsetBy(dx: -viewport.minX, dy: -viewport.minY) }
            browser.observe(frames, for: info.request, height: viewport.height)
            updateInspections(info, viewport: viewport)
        }

        private func updateInspections(_ info: HistoryViewport, viewport: CGRect) {
            let model = info.model
            if epoch != model.historyEpoch {
                inspecting.removeAll()
                epoch = model.historyEpoch
            }
            let pending = model.historyBrowser.pending.filter {
                $0.id != info.activeID && info.frames[.row($0.id)]?.intersects(viewport) == true
            }
            let visible = Set(pending.map(\.id))
            if !model.historyBrowser.filter.failedOnly {
                for id in inspecting.subtracting(visible) { model.cancelInspection(id) }
            }
            for entry in pending where !inspecting.contains(entry.id) { model.scheduleInspection(entry) }
            inspecting = visible
        }

        func detach() {
            if let model = layoutInfo?.model, !model.historyBrowser.filter.failedOnly {
                for id in inspecting { model.cancelInspection(id) }
            }
            layoutInfo = nil
        }
    }

    func makeNSView(context: Context) -> Document { Document() }

    func updateNSView(_ view: Document, context: Context) {
        view.layoutInfo = self
        view.schedule()
    }

    static func dismantleNSView(_ view: Document, coordinator: ()) { view.detach() }
}
