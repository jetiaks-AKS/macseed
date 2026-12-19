import Foundation

struct LogEventQuery: Hashable, Sendable {
    enum Focus: String, CaseIterable, Sendable {
        case all = "All events", issues = "Problems", changes = "Changes", gaps = "Omissions"
    }
    var text = ""
    var domain = ""
    var type = ""
    var focus = Focus.all

    static func kind(_ record: OperationLogRecord) -> String {
        if record.kind == .client { return "Client" }
        if record.kind == .finish { return "Process result" }
        if record.kind == .header { return "Header" }
        if record.eventType == "failed" { return "Core failure" }
        return LogLabels.words(record.eventType ?? "event")
    }

    static func title(_ record: OperationLogRecord, operation: CoreOperation? = nil) -> String {
        guard OperationLogSanitizer.valid(record) else { return "Unavailable event" }
        let codes = record.facts?.codes ?? [:]
        if record.eventType == "failed", LogActivity.publicationEvidence(record, operation: operation).yes {
            let effect = operation == .captureExecute ? "Bundle published" : "Configuration published"
            let stopped = ["cancelled", "secure_cancelled"].contains(codes["code"] ?? "")
            return effect + " · " + LogLabels.name(operation) + (stopped ? " cancelled" : " failed")
        }
        let area = codes["domain"].map(LogLabels.area)
        let phase = OperationLogPresentation.phase(codes["phase"])
        let action = (codes["predicate"] ?? codes["action"] ?? codes["condition"] ?? codes["code"]).map(LogLabels.words)
        let status = codes["conformity"] ?? codes["outcome"] ?? codes["disposition"] ?? codes["state"]
        let outcome = (status ?? codes["support"] ?? codes["severity"] ?? codes["status"]).map(LogLabels.words)
        let base = OperationLogPresentation.title(record)
        var parts = [area ?? phase].compactMap { $0 }
        switch record.eventType {
        case "operation_record": parts.append(action ?? "Action")
        case "verification_record": parts.append(action ?? "Verification")
        case "coverage_record":
            parts.append("Scope coverage")
            if let action { parts.append(action) }
            if let scope = codes["scope"] { parts.append(LogLabels.words(scope)) }
            if let support = codes["support"], status != nil { parts.append(LogLabels.words(support)) }
        case "diagnostic_record": parts.append(action ?? "Diagnostic")
        case "execution_event": parts.append(action ?? (outcome == nil ? base : "Execution"))
        default: parts.append(base)
        }
        if codes["outcome"] == "noop" {
            if codes["action"] == "noop" { parts.removeLast() }
            parts.append("No change")
        } else if let outcome { parts.append(outcome == "Failure" ? "Failed" : outcome) }
        if codes["reason"] == "manual_installation_required" { parts.append("Manual installation required") }
        return parts.joined(separator: " · ")
    }

    func matches(_ record: OperationLogRecord, operation: CoreOperation?) -> Bool {
        guard OperationLogSanitizer.valid(record), type.isEmpty || type == Self.kind(record) else { return false }
        let facts = [record.facts].compactMap { $0 } + (record.evidence ?? [])
        guard domain.isEmpty || facts.contains(where: { $0.codes["domain"] == domain }) else { return false }
        switch focus {
        case .all: break
        case .issues:
            guard !OperationLogPresentation.issues(record).isEmpty ||
                record.kind == .finish && record.terminalValid != true else { return false }
        case .changes:
            guard LogActivity.publicationEvidence(record, operation: operation).yes ||
                facts.contains(where: {
                    LogActivity.receipt($0, event: record.eventType, operation: operation) != nil
                }) else { return false }
        case .gaps:
            guard record.client == .eventSkipped || record.client == .truncated || record.omitted == true ||
                    (record.droppedEvents ?? 0) > 0 || record.losses?.isEmpty == false ||
                    (record.eventType == "verification_record" && record.facts?.codes["predicate"] == nil)
            else { return false }
        }
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return true }
        if term.hasPrefix("#") { return record.sequence.map { term == "#\($0)" } ?? false }
        let labels = facts.compactMap { $0.codes["domain"].map(LogLabels.area) }
        let fields = [Self.kind(record), Self.title(record, operation: operation), record.eventType ?? "", record.client?.rawValue ?? "",
                      OperationLogPresentation.title(record)] + labels + OperationLogPresentation.details(record)
        return fields.contains { $0.localizedCaseInsensitiveContains(term) }
    }
}

// One cursor per result page, never a copy of every matching event. A cursor
// includes the store's prefix proof and file identity. Growth resumes at the
// last complete newline. A new search or selection starts with no cursors.
struct LogEventIndex: Sendable {
    static let pageSize = 64
    struct Bookmark: Sendable {
        let cursor: OperationLogCursor?
        let ordinal: Int
        let first: Int
    }
    let id: UUID
    let generation: UUID
    let query: LogEventQuery
    private(set) var count = 0
    private(set) var read = 0
    private(set) var damaged = false
    private var cursor: OperationLogCursor?
    private var tailSkip = 0
    private var pages: [Bookmark] = []
    var last: Int { max(0, pages.count - 1) }

    init(id: UUID, generation: UUID, query: LogEventQuery) {
        self.id = id
        self.generation = generation
        self.query = query
    }

    typealias Reader = @Sendable (UUID, OperationLogCursor?) async throws -> OperationLogPage

    mutating func extend(through report: OperationLogReport, readPage: Reader) async throws {
        while read < report.activity.count && !damaged {
            try Task.checkCancellation()
            let page = try await readPage(id, cursor)
            try report.checkSource(page.cursor)
            let start = read - tailSkip
            let previous = read
            for record in page.records.prefix(report.activity.count - start).dropFirst(tailSkip) {
                try Task.checkCancellation()
                let position = read
                read += 1
                if record.kind == .finish && report.checkedFinish == nil { continue }
                if query.matches(record, operation: report.activity.header?.operation) {
                    if count % Self.pageSize == 0 {
                        pages.append(Bookmark(cursor: cursor, ordinal: start, first: position))
                    }
                    count += 1
                }
            }
            damaged = page.damaged
            // The writer grew during this scan. Resume the partially consumed
            // page at the next snapshot, never skip its new suffix.
            if read - start < page.records.count {
                tailSkip = read - start
                break
            }
            tailSkip = 0
            if read == previous && !damaged { throw OperationLogError.invalidRecord }
            cursor = page.cursor
        }
    }

    func page(_ number: Int, report: OperationLogReport, readPage: Reader) async throws -> [OperationLogRow] {
        guard pages.indices.contains(number) else { return [] }
        let bookmark = pages[number]
        var cursor = bookmark.cursor, ordinal = bookmark.ordinal
        let limit = min(Self.pageSize, count - number * Self.pageSize)
        var rows: [OperationLogRow] = []
        while rows.count < limit && ordinal < read {
            try Task.checkCancellation()
            let page = try await readPage(id, cursor)
            try report.checkSource(page.cursor)
            guard !page.records.isEmpty, page.cursor.device == self.cursor?.device || self.cursor == nil,
                  page.cursor.inode == self.cursor?.inode || self.cursor == nil else { throw OperationLogError.invalidRecord }
            for record in page.records {
                defer { ordinal += 1 }
                guard ordinal >= bookmark.first, ordinal < read else { continue }
                if record.kind == .finish && (report.checkedFinish == nil || page.damaged) { continue }
                if query.matches(record, operation: report.activity.header?.operation) {
                    let key = OperationLogRow.ID(operation: id, revision: generation, ordinal: ordinal)
                    rows.append(OperationLogRow(id: key, record: record))
                    if rows.count == limit { break }
                }
            }
            cursor = page.cursor
            if page.atEnd || page.damaged { break }
        }
        guard rows.count == limit else { throw OperationLogError.invalidRecord }
        return rows
    }
}

struct LogEventRequest: Equatable, Sendable {
    let generation: UUID
    let query: LogEventQuery
    let number: Int? // nil follows the latest page
    let count: Int
    let damaged: Bool
    let target: LogPosition?

    // New input cancels a search. New records extend it after the current
    // snapshot finishes, so a busy operation cannot starve the first page.
    var input: Self {
        Self(generation: generation, query: query, number: number, count: 0, damaged: damaged, target: target)
    }
}

@MainActor final class LogEventBrowser: ObservableObject {
    struct Result {
        let index: LogEventIndex
        let number: Int
        let rows: [OperationLogRow]
        let missing: Bool
    }
    @Published private(set) var result: Result?
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private var epoch = UUID()
    private var worker: Task<Result, Error>?

    func stop() {
        epoch = UUID()
        worker?.cancel()
        worker = nil
        loading = false
    }

    func load(_ request: LogEventRequest, id: UUID, report: OperationLogReport,
              readPage: @escaping LogEventIndex.Reader) async {
        guard !Task.isCancelled else { return }
        stop()
        let token = epoch
        let cache = result?.index
        let reuse = cache?.id == id && cache?.generation == request.generation && cache?.query == request.query &&
            cache?.damaged == false && !request.damaged && (cache?.read ?? 0) <= request.count
        if !reuse || result?.number != request.number && request.number != nil { result = nil }
        failed = false
        loading = true
        let task = Task.detached(priority: .userInitiated) { () throws -> Result in
            var index: LogEventIndex
            if reuse, let cache { index = cache }
            else { index = LogEventIndex(id: id, generation: request.generation, query: request.query) }
            if !reuse && !request.query.text.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
            try await index.extend(through: report, readPage: readPage)
            let number = min(index.last, max(0, request.number ?? index.last))
            let rows = try await index.page(number, report: report, readPage: readPage)
            let missing = request.target.map { target in
                !rows.contains { LogPosition($0.record, $0.id.ordinal) == target }
            } ?? false
            return Result(index: index, number: number, rows: rows, missing: missing)
        }
        worker = task
        defer { if token == epoch { loading = false; worker = nil } }
        do {
            let value = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard token == epoch, !Task.isCancelled else { return }
            result = value
        } catch {
            if token == epoch && !Task.isCancelled { failed = true; result = nil }
        }
    }
}
