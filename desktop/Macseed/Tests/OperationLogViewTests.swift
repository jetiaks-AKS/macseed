import Foundation
import AppKit
import SwiftUI

private actor DelayedLogPage {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var waiting = false
    private var released = false
    func pause() async {
        guard !released else { return }
        waiting = true
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}

// Deterministic legacy journals, independent of the clock and operator history.
enum LogUXFixture {
    static func records(failure: Bool) -> [OperationLogRecord] {
        let start = Date(timeIntervalSince1970: failure ? 1_800_000_000 : 1_800_086_400)
        let id = UUID(uuidString: failure ? "50000000-0000-4000-8000-000000000001" : "50000000-0000-4000-8000-000000000002")!
        var header = OperationLogRecord(.header, time: start)
        header.storageID = id; header.operationID = id; header.operation = .restoreExecute
        var rows = [header]
        let end = failure ? 472 : 459
        for n in 1...end {
            let time = start.addingTimeInterval(Double(n) / 2)
            if n == 3 || n == 4 {
                var skip = OperationLogRecord(.client, time: time)
                skip.client = .eventSkipped; skip.omitted = true; rows.append(skip); continue
            }
            var row = OperationLogRecord(.event, time: time)
            row.sequence = n
            row.eventType = "execution_event"
            func fact(_ domain: String, _ codes: [String: String], owner: Int? = nil) -> OperationLogFacts {
                var value = OperationLogFacts(codes: codes)
                value.codes["domain"] = domain
                value.references["record_id"] = "anon-" + String(format: "%024x", owner ?? n)
                return value
            }
            switch n {
            case 1: row.eventType = "started"
            case 2, 5:
                row.eventType = n == 2 ? "phase_started" : "phase_completed"
                row.facts = .init(codes: ["phase": "secure_import"])
            case 53...63 where failure, 53:
                let actions = [("homebrew-packages", "install"), ("homebrew-casks", "reinstall"),
                    ("vscode-extensions", "install"), ("git-repositories", "clone"), ("workspace-folders", "create_directory")]
                let action = actions[n < 57 ? 0 : n < 59 ? 1 : n < 62 ? 2 : n - 59]
                row.eventType = "operation_record"; row.facts = fact(action.0, ["action": action.1, "outcome": "success"])
            case 74: row.facts = fact("homebrew-packages", ["state": "changed"])
            case 103 where failure:
                row.eventType = "operation_record"
                row.facts = fact("app-store", ["action": "install", "outcome": "skipped", "reason": "manual_installation_required"])
            case 116 where failure: row.facts = fact("app-store", ["state": "warning"])
            case 137 where !failure: row.facts = fact("vscode-settings", ["state": "changed"])
            case 147 where failure:
                row.eventType = "operation_record"
                row.facts = fact("vscode-settings", ["action": "restore", "outcome": "failure"])
            case 149...151 where failure:
                row.eventType = n == 149 ? "operation_record" : n == 150 ? "diagnostic_record" : "execution_event"
                row.facts = n == 149 ? fact("shell-zsh", ["action": "restore", "outcome": "failure"]) :
                    n == 150 ? fact("shell-zsh", ["code": "operation_failed", "severity": "error"], owner: 149) :
                    fact("shell-zsh", ["state": "failed"])
            case 154...155 where failure:
                row.eventType = n == 154 ? "operation_record" : "diagnostic_record"
                row.facts = fact("orchestration", n == 154 ? ["action": "execute", "outcome": "failure"] :
                    ["code": "operation_failed", "severity": "error"], owner: 154)
            case 288, 390:
                row.eventType = "diagnostic_record"
                row.facts = fact(n == 288 ? "app-store" : "vscode-settings", ["severity": failure ? "warning" : "info"], owner: n - 1)
            case 339:
                row.eventType = "diagnostic_record"
                row.facts = fact("shell-zsh", ["severity": "info", "code": "shell_activation_unknown"])
            case 237...395:
                row.eventType = "verification_record"
                let domain = n == 237 ? "secure-ssh-identities" : n == 287 ? "app-store" :
                    (300...318).contains(n) ? "shell-zsh" : n == (failure ? 389 : 375) ? "vscode-settings" : "macos-finder"
                let predicate = n == 237 ? "identity_set_matches_package" : domain == "vscode-settings" ? "file_content" : "setting_declaration"
                var codes = ["conformity": failure && [287,389].contains(n) ? "mismatch" : "verified"]
                if (300...303).contains(n) { row.omitted = true } else { codes["predicate"] = predicate }
                row.facts = fact(domain, codes)
            case end where !failure: row.eventType = "completed"
            case end where failure, end - 1 where !failure:
                row.eventType = failure ? "failed" : "result"
                row.facts = .init(codes: failure ? ["code": "bootstrap_failed"] : [:],
                    counts: ["error_count": failure ? 2 : 0, "warning_count": failure ? 1 : 0],
                    flags: ["publication_occurred": true])
                row.evidence = [.init(codes: ["section": "verification", "status": "complete",
                    "verdict": failure ? "differences_detected" : "selected_requirements_verified"],
                    counts: ["verified_count": failure ? 153 : 155, "selected_count": 155, "mismatch_count": failure ? 2 : 0,
                        "unverified_count": 0, "unresolved_count": 0, "error_count": failure ? 2 : 0, "warning_count": failure ? 2 : 0]),
                    .init(codes: ["section": "verification_details", "status": "complete"])]
            default: row.facts = .init(codes: ["state": "running"])
            }
            rows.append(row)
        }
        var finish = OperationLogRecord(.finish, time: start.addingTimeInterval(Double(end + 1) / 2))
        finish.eventType = failure ? "failed" : "completed"; finish.exitCode = failure ? 2 : 0
        finish.terminalValid = true; finish.incomplete = true; finish.droppedEvents = 0
        finish.verificationStatus = "complete"; finish.detailStatus = "complete"
        rows.append(finish)
        return rows
    }

    static func capture() -> [OperationLogRecord] {
        let start = Date(timeIntervalSince1970: 1_799_913_600.125)
        let id = UUID(uuidString: "50000000-0000-4000-8000-000000000003")!
        var header = OperationLogRecord(.header, time: start)
        header.operation = .captureExecute; header.storageID = id; header.operationID = id
        var rows = [header]
        for n in 1...22 {
            var row = OperationLogRecord(.event, time: start.addingTimeInterval(Double(n) / 3))
            row.sequence = n
            switch n {
            case 1: row.eventType = "started"
            case 2, 20, 21:
                row.eventType = n == 20 ? "phase_completed" : "phase_started"
                row.facts = .init(codes: ["phase": n == 21 ? "validation" : "discovery"])
            case 18, 19:
                row.eventType = "capture_category"
                row.facts = .init(codes: ["domain": n == 18 ? "vscode-workspaces" : "shell-zsh",
                    "code": n == 18 ? "no_supported_items" : "source_partial", "severity": "info"])
            case 22:
                row.eventType = "failed"
                row.facts = .init(codes: ["code": "stale_prepared_capture"], flags: ["publication_occurred": false])
            default: row.eventType = "capture_category"
            }
            rows.append(row)
        }
        var finish = OperationLogRecord(.finish, time: start.addingTimeInterval(8))
        finish.eventType = "failed"; finish.exitCode = 2; finish.terminalValid = true
        finish.incomplete = false; finish.droppedEvents = 0
        rows.append(finish)
        return rows
    }

    // Same typed owners recur in the terminal evidence. A display link to
    // that record is sufficient, but all 134 safe fields must remain reachable.
    static func rebuild(_ failure: Bool) -> [OperationLogRecord] {
        var rows = records(failure: failure)
        guard failure else { return rows }
        let actions = [55, 61, 73, 76, 84, 90, 125, 141, 143, 32, 40]
        let originals = rows
        for n in 53...63 {
            rows[n].eventType = "execution_event"
            rows[n].facts = .init(codes: ["state": "running"])
        }
        for (i, n) in actions.enumerated() {
            rows[n].eventType = "operation_record"
            rows[n].facts = originals[53 + i].facts
        }
        rows[74].facts = .init(codes: ["state": "running"])
        for (n, domain) in [(21, "git-repositories"), (30, "workspace-folders"), (42, "workspace"),
                            (79, "homebrew-packages"), (98, "homebrew-casks"), (145, "vscode-extensions")] {
            rows[n].facts = .init(codes: ["domain": domain, "state": "changed"])
        }
        for n in [103, 116, 147, 149, 150, 151, 154, 155, 287, 288, 389, 390] {
            var fact = rows[n].facts!
            fact.codes["phase"] = n >= 287 ? "verification" : "bootstrap"
            fact.references["item_id"] = "anon-" + String(format: "%024x", n + 1000)
            rows[n].facts = fact
            switch rows[n].eventType {
            case "diagnostic_record": fact.codes["section"] = "diagnostics"
            case "execution_event": fact.codes["section"] = "module_outcomes"
            case "verification_record": fact.codes["section"] = "verification_records"
            default: fact.codes["section"] = "operation_records"
            }
            rows[472].evidence?.append(fact)
        }
        for n in 240...245 {
            var fact = rows[n].facts!
            fact.references["item_id"] = "anon-" + String(format: "%024x", n + 1000)
            fact.codes["section"] = "verification_records"
            rows[472].evidence?.append(fact)
        }
        return rows
    }

    static func write(_ rows: [OperationLogRecord], to directory: URL) throws -> UUID {
        let id = rows[0].storageID!
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        var bytes = Data()
        for row in rows {
            precondition(OperationLogSanitizer.valid(row), "Invalid fixture at \(row.sequence ?? -1)")
            bytes.append(try encoder.encode(row)); bytes.append(10)
        }
        let url = directory.appendingPathComponent(id.uuidString + ".jsonl")
        try bytes.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return id
    }
}

@main struct OperationLogViewTests {
    static func check(_ value: Bool, file: StaticString = #file, line: UInt = #line) { precondition(value, file: file, line: line) }
    static func event(_ sequence: Int, _ type: String, id: String, data: [String: CoreJSON] = [:]) throws -> CoreEvent {
        try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1), "operation_id": .string(id),
            "sequence": .integer(sequence), "type": .string(type), "data": .object(data)])))
    }
    static func outcome(_ terminal: CoreEvent) -> CoreProcessOutcome {
        CoreProcessOutcome(terminal: terminal, exitCode: 0, signalled: false, error: nil, stderr: CoreStderrDiagnostics(), cancellationRequested: false)
    }
    @MainActor static func storeChecks() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/macseed-log-view-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root.appendingPathComponent("logs"))
        let request = CoreRequest(.capturePrepare(selection: nil))
        let session = store.begin(request, coreVersion: "3.4.0")
        session.receive(try event(1, "started", id: request.operationID))
        let model = OperationLogViewerModel(store: store, target: session.id)
        await model.refreshHistory(); await model.load()
        check(model.rows.contains { $0.record.sequence == 1 })
        let first = try await store.page(session.id)
        let unchanged = try await store.page(session.id, after: first.cursor)
        check(unchanged.bytesRead == 0 && unchanged.records.isEmpty && unchanged.cursor.offset == first.cursor.offset)
        // Simulate an interrupted append while the exclusive writer is live.
        // Restore this fixture's exact prefix before resuming the writer.
        let append = try FileHandle(forWritingTo: store.directory.appendingPathComponent(session.id.uuidString + ".jsonl"))
        let offset = try append.seekToEnd()
        try append.write(contentsOf: Data("{\"partial\"".utf8))
        let pausedPage = try await store.page(session.id, after: first.cursor)
        check(pausedPage.active && pausedPage.atEnd && !pausedPage.damaged && pausedPage.records.isEmpty)
        check(pausedPage.cursor.offset == first.cursor.offset && pausedPage.bytesRead > 0)
        await model.poll(); await model.waitForReport()
        check(!model.hasMore && !model.report.damaged && !model.report.unavailable)
        try append.truncate(atOffset: offset); try append.close()
        session.receive(try event(2, "diagnostic_record", id: request.operationID,
            data: ["code": .string("observation_failed"), "severity": .string("warning"), "item_id": .string("private-user-folder")]))
        await model.load()
        await model.waitForReport()
        check(model.report.issues.contains { $0.code == "observation_failed" })
        check(model.rows.filter { $0.record.sequence == 2 }.count == 1)
        let incremental = try await store.page(session.id, after: first.cursor)
        check(incremental.records.count == 1 && incremental.records[0].sequence == 2 && incremental.bytesRead <= 64 * 1024)
        for batch in 0..<6 {
            for index in 0..<150 {
                let sequence = 3 + batch * 150 + index
                session.receive(try event(sequence, "execution_event", id: request.operationID, data: ["state": .string("started")]))
            }
            await model.load()
        }
        check(model.rows.count <= 512 && model.earlierEvents)
        let terminal = try event(904, "completed", id: request.operationID)
        session.receive(try event(903, "result", id: request.operationID, data: ["verification": .object(["status": .string("partial")])]))
        session.receive(terminal)
        _ = await session.finish(outcome(terminal), error: nil)
        await model.refreshHistory(); await model.load()
        check(model.finish?.terminalValid == true && model.rows.last?.record.kind == .finish)
        check(OperationLogPresentation.verification(model.finish) == "Verification incomplete")
        check(!model.rows.flatMap { OperationLogPresentation.details($0.record) }.joined().contains("private-user-folder"))
        model.select(session.id, fromBeginning: true); await model.load()
        check(model.rows.first?.record.kind == .header && model.hasMore)
        let paused = model.rows.count
        await model.poll(); check(model.rows.count == paused)
        print("PASS: byte-cursor live updates without duplicate/full rereads, bounded pages/window, final events and manual earlier-page browsing")

        // Model an application restart: finish/cancel the old reader before a
        // new Store takes the directory lock. Production shares one Store.
        model.close(); await model.waitForReport()
        let fresh = CoreRuntime(operationLogs: OperationLogStore(directory: store.directory))
        let reopened = OperationLogViewerModel(store: fresh.operationLogStore, target: nil)
        await reopened.refreshHistory(); await reopened.load()
        check(reopened.history.contains { $0.id == session.id } && fresh.state == .idle)
        reopened.close(); await reopened.waitForReport()
        let resumedStore = fresh.operationLogStore!
        let activeRequest = CoreRequest(.environmentCompareBundle(path: "/private/fixture"))
        let active = resumedStore.begin(activeRequest, coreVersion: nil)
        active.receive(try event(1, "started", id: activeRequest.operationID))
        _ = try await resumedStore.page(active.id)
        let foreign = store.directory.appendingPathComponent("foreign.txt")
        try Data("keep".utf8).write(to: foreign)
        await reopened.clear()
        check(reopened.history.map(\.id) == [active.id])
        check(FileManager.default.fileExists(atPath: foreign.path))
        check(try await resumedStore.page(active.id).active)
        active.receive(try event(2, "result", id: activeRequest.operationID))
        let stop = try event(3, "completed", id: activeRequest.operationID)
        active.receive(stop); _ = await active.finish(outcome(stop), error: nil)
        print("PASS: history after a new Runtime, confirmed-store clearing, active lock protection and preservation of foreign files")

        var limits = OperationLogLimits(); limits.fileBytes = 8192; limits.recordBytes = 1024
        let capped = OperationLogStore(directory: root.appendingPathComponent("capped"), limits: limits)
        let cappedRequest = CoreRequest(.restorePrepare(path: "/private/input", disabledGroups: [], includeSecure: false))
        let cappedSession = capped.begin(cappedRequest, coreVersion: nil)
        cappedSession.receive(try event(1, "started", id: cappedRequest.operationID))
        for sequence in 2...101 { cappedSession.receive(try event(sequence, "execution_event", id: cappedRequest.operationID, data: ["state": .string("started")])) }
        cappedSession.receive(try event(103, "result", id: cappedRequest.operationID))
        let completed = try event(106, "completed", id: cappedRequest.operationID)
        cappedSession.receive(completed)
        _ = await cappedSession.finish(outcome(completed), error: nil)
        let truncated = OperationLogViewerModel(store: capped, target: cappedSession.id)
        await truncated.refreshHistory(); await truncated.load(); await truncated.waitForReport()
        check(truncated.truncated && truncated.incomplete && truncated.report.truncated)
        check(OperationLogPresentation.timeline(truncated.rows, mode: .all).flatMap(\.rows).count == truncated.rows.count)
        check(truncated.rows.filter { $0.record.kind == .event }.count < 100)
        truncated.close()
        let unavailable = OperationLogViewerModel(store: nil, target: UUID())
        await unavailable.refreshHistory(); check(unavailable.unavailable && unavailable.report.unavailable && !unavailable.report.loading)
        let abandonedRequest = CoreRequest(.capturePrepare(selection: nil))
        var abandoned: OperationLogSession? = store.begin(abandonedRequest, coreVersion: nil)
        let abandonedID = abandoned!.id
        abandoned!.receive(try event(1, "started", id: abandonedRequest.operationID)); _ = try await store.page(abandonedID)
        abandoned = nil
        let file = try FileHandle(forWritingTo: store.directory.appendingPathComponent(abandonedID.uuidString + ".jsonl"))
        try file.seekToEnd(); try file.write(contentsOf: Data("{unfinished".utf8)); try file.close()
        let damaged = try await store.page(abandonedID)
        check(damaged.damaged)
        let crashViewer = OperationLogViewerModel(store: store, target: abandonedID)
        await crashViewer.refreshHistory(); await crashViewer.load(); await crashViewer.waitForReport()
        check(crashViewer.report.damaged && crashViewer.finish == nil)
        crashViewer.close()
        print("PASS: truncated/incomplete/unavailable states and inactive crash-tail detection")
        try await runtimeChecks(root, store: store)
    }
    @MainActor static func runtimeChecks(_ root: URL, store: OperationLogStore) async throws {
        let core = root.appendingPathComponent("core")
        try FileManager.default.createDirectory(at: core.appendingPathComponent("modules/core/application-interface"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("config"), withIntermediateDirectories: true)
        for name in ["bootstrap.sh", "config/toolkit.conf", "modules/core/application-interface/core.py"] { try Data().write(to: core.appendingPathComponent(name)) }
        let python = core.appendingPathComponent("python3"); try Data("#!/bin/sh\nexit 0\n".utf8).write(to: python)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)
        let runtime = CoreRuntime(operationLogs: store)
        let location = CoreLocation(root: core, python: python, home: root, temporaryBase: root)
        func encoded(_ value: CoreEvent) -> String { String(data: try! JSONEncoder().encode(CoreJSON.object(value.fields)), encoding: .utf8)! }
        let commands: [CoreCommand] = [.capturePrepare(selection: nil),
            .restoreExecute(path: "/private/input", disabledGroups: [], includeSecure: false, preparedID: String(repeating: "a", count: 64)),
            .environmentCompareBundle(path: "/private/input")]
        for command in commands {
            let request = CoreRequest(command)
            let events = [try event(1, "started", id: request.operationID),
                try event(2, "result", id: request.operationID, data: ["read_only": .bool(true)]), try event(3, "completed", id: request.operationID)]
            let release = root.appendingPathComponent("release-" + request.operationID)
            let body = "#!/bin/bash\n/bin/cat >/dev/null\nfor attempt in {1..500}; do [[ -f '" + release.path + "' ]] && break; /bin/sleep 0.01; done\n[[ -f '" + release.path + "' ]] || exit 2\n/bin/cat <<'EVENTS'\n" + events.map(encoded).joined(separator: "\n") + "\nEVENTS\n"
            try body.write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
            runtime.start(request, location: location)
            let viewer = OperationLogViewerModel(store: runtime.operationLogStore, target: runtime.operationLogReference(matching: request.operationID)!.id)
            await viewer.refreshHistory(); await viewer.load()
            check(runtime.isActive)
            viewer.close()
            try Data().write(to: release)
            await runtime.waitForCompletion()
            check(runtime.state == .completed)
            if command.operation == .restoreExecute {
                let result = RestoreExecutionPresentation(runtime: runtime, payload: nil, expectedID: String(repeating: "a", count: 64))
                check(result.operationID == request.operationID)
            }
            let baseline = CoreRuntime(operationLogs: nil)
            baseline.start(request, location: location); await baseline.waitForCompletion()
            check(runtime.state == baseline.state && runtime.latestResult == baseline.latestResult && runtime.termination?.exitCode == baseline.termination?.exitCode)
        }
        // Failure before the first Protocol event still has a persistent request reference.
        try "#!/bin/bash\n/bin/cat >/dev/null\nexit 2\n".write(
            to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        let earlyFailure = CoreRequest(commands[1])
        runtime.start(earlyFailure, location: location)
        await runtime.waitForCompletion()
        let failedResult = RestoreExecutionPresentation(runtime: runtime, payload: nil, expectedID: String(repeating: "a", count: 64))
        check(failedResult.diagnosticEvents.isEmpty && failedResult.operationID == earlyFailure.operationID)
        let failedReference = runtime.operationLogReference(matching: failedResult.operationID)
        check(OperationLogVisibility.restore(.result, active: runtime.isActive, reference: failedReference, terminal: runtime.termination != nil))
        let caps = CoreRequest(.capabilities)
        let capEvents = [try event(1, "started", id: caps.operationID), try event(2, "result", id: caps.operationID,
            data: ["protocol_version": .integer(1), "product_version": .string("3.4.0"), "operations": .array([.string("restore_execute")]),
                   "features": .object(["homebrew_graceful_stop": .object(["version": .integer(1)])])]), try event(3, "completed", id: caps.operationID)]
        try ("#!/bin/bash\n/bin/cat >/dev/null\n/bin/cat <<'EVENTS'\n" + capEvents.map(encoded).joined(separator: "\n") + "\nEVENTS\n")
            .write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        runtime.start(caps, location: location); await runtime.waitForCompletion()
        let graceful = CoreRequest(commands[1])
        let gracefulEvents = [try event(1, "started", id: graceful.operationID),
            try event(2, "execution_event", id: graceful.operationID, data: ["state": .string("graceful_stop_accepted")]),
            try event(3, "failed", id: graceful.operationID, data: ["code": .string("cancelled")])]
        let gracefulBody = "#!/bin/bash\n/bin/cat >/dev/null\nprintf '%s\\n' '" + encoded(gracefulEvents[0]) +
            "'\nIFS= read -r -n 1 control <&3\n[[ $control == S ]] || exit 2\nprintf '%s\\n' '" + encoded(gracefulEvents[1]) + "' '" + encoded(gracefulEvents[2]) + "'\nexit 130\n"
        try gracefulBody.write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        runtime.start(graceful, location: location)
        while runtime.events.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let gracefulViewer = OperationLogViewerModel(store: store, target: runtime.operationLogReference(matching: graceful.operationID)!.id)
        await gracefulViewer.refreshHistory(); await gracefulViewer.load()
        OperationLogStopRequest(operationID: graceful.operationID, mode: .graceful).perform(on: runtime)
        await runtime.waitForCompletion(); await gracefulViewer.load()
        check(runtime.state == .cancelled && runtime.termination?.exitCode == 130 && gracefulViewer.finish?.terminalValid == true)
        check(OperationLogVisibility.restore(.result, active: runtime.isActive,
            reference: runtime.operationLogReference(matching: graceful.operationID), terminal: runtime.termination != nil))
        print("PASS: Capture/Restore/Status outcomes unchanged and viewer Graceful Stop uses the existing control channel")
        let request = CoreRequest(.capturePrepare(selection: nil))
        let start = try event(1, "started", id: request.operationID)
        let text = String(data: try JSONEncoder().encode(CoreJSON.object(start.fields)), encoding: .utf8)!
        let body = "#!/bin/bash\n/bin/cat >/dev/null\ntrap '' TERM\nprintf '%s\\n' '" + text + "'\nwhile true; do /bin/sleep 0.05; done\n"
        try body.write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        runtime.start(request, location: location)
        let deadline = Date().addingTimeInterval(5)
        while runtime.events.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        check(runtime.state == .running)
        let reference = runtime.operationLogReference(matching: request.operationID)!
        let coordinator = OperationLogWindowController(); coordinator.open(runtime: runtime, target: reference.id)
        let nativeWindow = coordinator.window!
        check(nativeWindow.sheetParent == nil && nativeWindow.styleMask.contains(.resizable))
        check(nativeWindow.styleMask.contains(.closable) && nativeWindow.styleMask.contains(.miniaturizable))
        check(nativeWindow.contentMinSize == NSSize(width: 800, height: 480))
        let restored = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 520),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        restored.isReleasedWhenClosed = false
        OperationLogWindowController.enforceMinimumSize(restored)
        let repaired = restored.contentRect(forFrameRect: restored.frame)
        check(repaired.width >= 800 && repaired.height == 520)
        restored.setContentSize(NSSize(width: 940, height: 560))
        OperationLogWindowController.enforceMinimumSize(restored)
        check(restored.contentRect(forFrameRect: restored.frame).size == NSSize(width: 940, height: 560))
        restored.setContentSize(NSSize(width: 720, height: 420))
        OperationLogWindowController.enforceMinimumSize(restored)
        check(restored.contentMinSize == NSSize(width: 800, height: 480))
        check(restored.contentRect(forFrameRect: restored.frame).size == restored.contentMinSize)
        restored.close()
        nativeWindow.setContentSize(NSSize(width: 940, height: 720))
        check(nativeWindow.contentLayoutRect.width >= 940)
        coordinator.open(runtime: runtime, target: UUID())
        check(coordinator.window === nativeWindow)
        coordinator.open(runtime: runtime, target: nil)
        check(coordinator.window === nativeWindow)
        coordinator.open(runtime: runtime, target: reference.id)
        check(coordinator.window === nativeWindow && coordinator.selectedOperationID == reference.id)
        coordinator.close()
        let viewer = OperationLogViewerModel(store: runtime.operationLogStore, target: reference.id)
        await viewer.refreshHistory(); await viewer.load()
        OperationLogStopRequest(operationID: "stale", mode: .force).perform(on: runtime)
        check(!runtime.stopping)
        await viewer.clear(); check(runtime.isActive && !runtime.stopping)
        OperationLogStopRequest(operationID: request.operationID, mode: .force).perform(on: runtime)
        await runtime.waitForCompletion(); await viewer.load()
        check(runtime.error == .interrupted && runtime.termination?.signalled == true)
        check(OperationLogVisibility.capture(.failed, active: runtime.isActive,
            reference: runtime.operationLogReference(matching: request.operationID), terminal: runtime.termination != nil))
        check(coordinator.selectedOperationID == reference.id)
        check(viewer.finish?.terminalValid == false && viewer.incomplete)
        print("PASS: View Log reads/clear leave active Core unchanged; stale Stop rejected and owned Force escalation retained")
    }
    @MainActor static func main() {
        setbuf(stdout, nil)
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runChecks(); exit(0) }
            catch { print("FAIL: OperationLogViewTests: \(error)"); exit(1) }
        }
        // Exercise SwiftUI within AppKit's actual event loop. dispatchMain from
        // async main is not an equivalent host for native table transactions.
        application.run()
    }
    @MainActor static func diagnosticReportIntegrationChecks() {
        causalIdentityChecks()
        supportChecks()
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let viewer = try! String(contentsOf: sources.appendingPathComponent("OperationLogView.swift"))
        // Exercise selection independently of the action's spelling and AppKit hosting.
        let selected = UUID()
        let model = OperationLogViewerModel(store: nil, target: nil)
        model.openReport()
        check(model.diagnosticRequest == nil)
        model.select(selected)
        model.openReport()
        model.select(UUID())
        check(model.diagnosticRequest?.id == selected)
        model.close()
        check(viewer.contains("DiagnosticReportView(id: request.id, store: runtime.operationLogStore)"))
        let report = try! String(contentsOf: sources.appendingPathComponent("DiagnosticReport.swift"))
        check(report.contains("DiagnosticReportText(utf8: snapshot.utf8)"))
        check(!report.contains("CoreRuntime.shared") && !report.contains("operationLogStore.history"))
        print("PASS: selected operation captured for Diagnostic Report, shared store, immutable UTF-8 preview and no reader/runtime substitution")
    }
    static func causalIdentityChecks() {
        let id = UUID().uuidString
        let base: [String: CoreJSON] = ["domain": .string("shell-zsh"), "item_id": .string("PRIVATE_FUNCTION"),
            "outcome": .string("failure"), "action": .string("restore"), "reason": .string("shell_staging_metadata_copy_mismatch")]
        let first = base.merging(["record_id": .string("o:0")]) { _, new in new }
        let second = first.merging(["record_id": .string("o:5"), "item_id": .string("PRIVATE_SECOND")]) { _, new in new }
        let other = first.merging(["item_id": .string("PRIVATE_THIRD")]) { _, new in new }
        check(restoreDiagnosticOwners([first, first, second])["o:0"] == first)
        check(restoreDiagnosticOwners([first, other, first])["o:0"] == nil)
        var sanitizer = OperationLogSanitizer(), report = OperationLogReport()
        let terminal = try! event(4, "failed", id: id, data: ["code": .string("bootstrap_failed"),
            "operation_failures": .array([.object(first), .object(second)]),
            "verification": .object(["details": .object(["operation_records": .array([.object(first), .object(second)])])])])
        report.receive(sanitizer.event(try! event(1, "operation_record", id: id, data: first), at: Date()))
        report.receive(sanitizer.event(terminal, at: Date()))
        let issues = OperationLogPresentation.importantIssues(report)
        check(issues.filter { $0.contains("shell_staging_metadata_copy_mismatch") }.count == 2)
        check(!issues.joined().contains("PRIVATE_") && !issues.joined().contains("anon-"))
        var secure: [String: CoreJSON] = ["record_id": .string("v:secure:0"), "domain": .string("secure-ssh-identities"),
            "item_id": .string("encrypted_identity_set"), "predicate": .string("identity_set_matches_package"),
            "conformity": .string("verified"), "support": .string("supported")]
        let ordinary = secure.merging(["record_id": .string("v:0"), "domain": .string("ssh-identities"),
            "item_id": .string("PRIVATE_KEY"), "predicate": .string("identity_pair_matches_package")]) { _, new in new }
        func summary() -> RestoreVerificationSummary {
            RestoreVerificationSummary(payload: ["verification": .object(["status": .string("complete"),
                "selected_count": .integer(1), "verified_count": .integer(1), "mismatch_count": .integer(0),
                "unverified_count": .integer(0), "unresolved_count": .integer(0), "warning_count": .integer(0),
                "error_count": .integer(0), "verdict": .string("selected_requirements_verified"),
                "details": .object(["status": .string("complete"),
                    "verification_records": .array([.object(secure), .object(ordinary)])])])])
        }
        check(summary().selectionVerified && summary().selected == 1)
        secure["record_id"] = .string("v:0")
        check(!summary().selectionVerified)
        print("PASS: distinct same-domain failures, replay deduplication and one counted key alongside a uniquely owned package")
    }
    static func supportChecks() {
        let id = UUID().uuidString
        var sanitizer = OperationLogSanitizer()
        func row(_ n: Int, _ type: String, _ codes: [String: CoreJSON]) -> OperationLogRecord {
            sanitizer.event(try! event(n, type, id: id, data: codes), at: Date())
        }
        func issues(_ events: [OperationLogRecord]) -> [String] {
            var report = OperationLogReport()
            events.forEach { report.receive($0) }
            return OperationLogPresentation.importantIssues(report)
        }
        for code in ["secure_cancelled", "cancelled"] {
            let cancelled = row(2, "failed", ["code": .string(code)])
            check(issues([cancelled]).isEmpty && OperationLogPresentation.tone(cancelled) == .neutral)
            check(OperationLogPresentation.title(cancelled) == "Core Reported Cancellation")
        }
        let info = row(3, "diagnostic_record", ["severity": .string("info"), "code": .string("shell_activation_unknown"),
                                                   "phase": .string("scope")])
        let normal = row(5, "operation_record", ["outcome": .string("success"), "effect_scope": .string("target"),
            "effect_status": .string("committed"), "domain": .string("vscode-settings")])
        check(issues([info, normal]).isEmpty && OperationLogPresentation.tone(info) == .neutral)
        let unknown = row(6, "verification_record", ["domain": .string("shell-zsh"), "conformity": .string("unverified"),
            "predicate": .string("variable_declaration"), "item_id": .string("PRIVATE_SCRIPT")])
        check(OperationLogPresentation.tone(unknown) == .warning)
        let blocked = row(7, "result", [
            "plan": .array([.object(["domain": .string("vscode-settings"), "item_id": .string("PRIVATE_PATH"),
                "action": .string("replace_with_backup"), "disposition": .string("blocked"),
                "reason": .string("vscode_settings_recovery_pending")])]),
            "comparison_records": .array([.object(["domain": .string("git-configuration"), "comparison_kind": .string("differing")])])])
        let material = issues([unknown, blocked]).joined()
        for code in ["unverified", "variable_declaration", "vscode_settings_recovery_pending", "differing", "git-configuration"] {
            check(material.contains(code))
        }
        check(material.contains("Preserve") && !material.contains("PRIVATE_") && !material.contains("anon-"))
        let interrupted = row(8, "failed", ["code": .string("privileged_lifecycle_unknown"),
            "unknown_consequences": .bool(true), "recovery_reason": .string("operation_active")])
        let partial = issues([normal, interrupted]).joined()
        check(partial.contains("target=committed") && partial.contains("operation_active") &&
              partial.contains("unknown_consequences") && partial.contains("Preserve"))

        var saturated = OperationLogReport()
        for n in 1...80 {
            saturated.receive(row(n, "operation_record", ["domain": .string("shell-zsh"),
                "outcome": .string("failure"), "reason": .string("shell_preflight_target_changed"),
                "record_id": .string("o:\(n)")]))
        }
        let late = row(100, "operation_record", ["domain": .string("vscode-settings"), "outcome": .string("failure"),
            "reason": .string("vscode_settings_staging_metadata_copy_failed"), "failure_class": .string("publication"),
            "backup_published": .bool(true), "effect_scope": .string("target"), "effect_status": .string("not_committed")])
        saturated.receive(late)
        let saved = OperationLogPresentation.importantIssues(saturated)
        check(saturated.issues.count == 64 && saturated.overflow == 17)
        check(saved.filter { $0.contains("shell_preflight_target_changed") }.count == 63)
        check(saved.contains { $0.contains("vscode_settings_staging_metadata_copy_failed") })
        check(saved.contains { $0.contains("backup_published") && $0.contains("target=not_committed") })
        print("PASS: cancellation, informational limits, primary domains under pressure, independent failures and scoped recovery guidance")
    }

    @MainActor static func runChecks() async throws {
        if CommandLine.arguments.contains("--history-days-only") {
            try await historyDaysChecks()
            return
        }
        if CommandLine.arguments.contains("--one-window-only") {
            try await oneWindowChecks()
            return
        }
        if CommandLine.arguments.contains("--minimal-v21-only") {
            try await revisionChecks()
            return
        }
        if CommandLine.arguments.contains("--minimal-ux-only") {
            try await minimalChecks()
            try await largeDetailsChecks()
            return
        }
        if CommandLine.arguments.contains("--diagnostic-report-only") {
            diagnosticReportIntegrationChecks(); presentationUXChecks(); closeUXChecks()
            try await fullHistoryReportChecks(); try await storeChecks()
            return
        }
        diagnosticReportIntegrationChecks()
        if CommandLine.arguments.contains("--summary-only") { summaryPolishChecks(); return }
        if CommandLine.arguments.contains("--ux-close-only") {
            presentationUXChecks(); closeUXChecks()
            try await fullHistoryReportChecks()
            try await storeChecks()
            return
        }
        if CommandLine.arguments.contains("--switching-only") { try await switchingChecks(); return }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--saved-log-copies" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2])
            let checkedDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
            let temporaryRoot = URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().standardizedFileURL
            precondition(checkedDirectory.path.hasPrefix(temporaryRoot.path + "/"), "Only disposable private copies may be passed to this test")
            let store = OperationLogStore(directory: directory)
            let history = try await store.history()
            check(!history.isEmpty)
            for entry in history {
                let saved = try await store.read(entry.id)
                let revision = UUID()
                let rows = saved.records.enumerated().map { OperationLogRow(id: .init(operation: entry.id, revision: revision, ordinal: $0.offset), record: $0.element) }
                let visible = Array(rows.suffix(OperationLogViewerModel.visibleLimit))
                for mode in [OperationLogTimelineMode.all] {
                    check(OperationLogPresentation.timeline(rows, mode: mode).flatMap(\.rows).map(\.id) == visible.map(\.id))
                }
                let viewer = OperationLogViewerModel(store: store, target: entry.id)
                await viewer.refreshHistory(); viewer.select(entry.id, fromBeginning: true); await viewer.load(); await viewer.waitForReport()
                check(!viewer.report.loading && !viewer.report.unavailable)
                let summary = OperationLogPresentation.summary(viewer.report.summaries)
                if let finish = entry.finish { check(viewer.report.summaries.contains { $0.kind == .finish && $0.eventType == finish.eventType }) }
                viewer.close()
                if entry.header.operation == .restoreExecute && entry.finish?.runtimeError == "bootstrap_failed" {
                    check(summary.contains("Reason: bootstrap_failed"))
                    check(summary.contains { $0.contains("Verified:") })
                    check(OperationLogPresentation.outcome(entry.finish) == "Failed")
                    check(OperationLogPresentation.verification(entry.finish).hasPrefix("Verification complete"))
                    print("PASS: saved failed Restore keeps bootstrap_failed and completed Verification independent; summary uses persisted counts only")
                }
            }
            try await nativeViewerChecks(store: store, ids: history.map(\.id))
            print("PASS: native viewer on private read-only copies of saved logs")
            return
        }
        try await fullHistoryReportChecks()
        try await minimalChecks()
        try await revisionChecks()
        try await oneWindowChecks()
        try await historyDaysChecks()
        presentationUXChecks(); closeUXChecks(); summaryPolishChecks()
        try await switchingChecks()
        try await largeDetailsChecks()
        var complete = OperationLogRecord(.finish)
        complete.eventType = "completed"; complete.exitCode = 0; complete.terminalValid = true; complete.incomplete = false
        complete.verificationStatus = "partial"; complete.detailStatus = "partial"
        precondition(OperationLogPresentation.outcome(complete) == "Completed")
        precondition(OperationLogPresentation.verification(complete) == "Verification incomplete")
        complete.terminalValid = false; complete.incomplete = true
        precondition(OperationLogPresentation.outcome(complete) == "Interrupted or Unknown")
        precondition(OperationLogPresentation.outcome(nil, active: false) == "Interrupted or Unknown")
        precondition(OperationLogPresentation.outcome(nil, active: true) == "Running")
        complete.terminalValid = true; complete.eventType = "failed"; complete.exitCode = 130; complete.incomplete = false
        precondition(OperationLogPresentation.outcome(complete) == "Stopped")
        complete.exitCode = 2; complete.runtimeError = "privileged_lifecycle_unknown"; complete.verificationStatus = "complete"; complete.detailStatus = "complete"
        precondition(OperationLogPresentation.outcome(complete) == "Failed" && OperationLogPresentation.verification(complete) == "Verification complete")
        print("PASS: independent terminal result and Verification completeness, incomplete/unknown and handled cancellation")

        let secret = "fixture-private-repository-secret"
        var invalid = OperationLogRecord(.event)
        invalid.sequence = 1; invalid.eventType = "diagnostic_record"
        invalid.facts = OperationLogFacts(codes: ["reason": secret])
        precondition(!OperationLogPresentation.details(invalid).joined().contains(secret))
        precondition(OperationLogPresentation.title(invalid) == "Unavailable Event")
        var warning = OperationLogRecord(.event)
        warning.sequence = 2; warning.eventType = "diagnostic_record"
        warning.facts = OperationLogFacts(codes: ["code": "observation_failed", "severity": "warning", "phase": "observation"])
        precondition(OperationLogPresentation.details(warning).contains("code: observation_failed"))
        precondition(OperationLogPresentation.phase("observation") == "Observation")
        var omitted = OperationLogRecord(.client); omitted.client = .truncated; omitted.omitted = true
        precondition(OperationLogPresentation.title(omitted) == "Log Limit Reached")
        precondition(OperationLogPresentation.details(omitted).contains("Some fields or evidence were omitted."))
        print("PASS: validated-only presentation, readable phase/diagnostic codes and explicit truncation")

        let older = UUID(), newer = UUID()
        var oldHeader = OperationLogRecord(.header, time: Date(timeIntervalSince1970: 1))
        oldHeader.storageID = older; oldHeader.operation = .capturePrepare
        var newHeader = OperationLogRecord(.header, time: Date(timeIntervalSince1970: 2))
        newHeader.storageID = newer; newHeader.operation = .restoreExecute
        let history = [OperationLogHistory(id: older, header: oldHeader, finish: nil, incomplete: true),
                       OperationLogHistory(id: newer, header: newHeader, finish: complete, incomplete: false)]
        precondition(OperationLogHistoryList.sorted(history).map(\.id) == [newer, older])
        precondition(OperationLogPresentation.operation(.environmentCompare) == "Check")
        print("PASS: compact operation labels and newest-first history")
        try await storeChecks()
    }

    static func overviewChecks() {
        func overview(_ operation: CoreOperation, _ evidence: [OperationLogFacts], active: Bool = false,
                      status: String? = nil, damaged: Bool = false) -> LogOverview {
            var header = OperationLogRecord(.header)
            header.storageID = UUID(); header.operation = operation
            var report = OperationLogReport()
            report.receive(header)
            for (index, fact) in evidence.enumerated() {
                var event = OperationLogRecord(.event)
                event.eventType = "operation_record"; event.sequence = index + 1; event.facts = fact
                report.receive(event)
            }
            if !active {
                var finish = OperationLogRecord(.finish)
                finish.eventType = "completed"; finish.exitCode = 0; finish.incomplete = false
                finish.terminalValid = true; finish.verificationStatus = status
                report.receive(finish)
            }
            report.loading = false
            report.damaged = damaged
            return LogOverview(report: report, active: active)
        }
        let possible = OperationLogFacts(flags: ["target_mutation_may_have_started": true])
        let unknown = OperationLogFacts(flags: ["unknown_consequences": true])
        let partial = overview(.restoreExecute, [possible, unknown], status: "partial")
        check(!partial.consequence.contains("applied") && partial.consequence.contains("may have started"))
        check(partial.consequence.contains("unknown") && partial.matched == nil && partial.warnings.contains("Verification: Partial."))
        let conflict = overview(.secureRestoreCompare, [.init(codes: ["decision": "conflict"])])
        check(conflict.areas.count == 1 && conflict.areas[0].summary.contains("conflict"))
        let changed = OperationLogFacts(codes: ["state": "changed"])
        for operation in [CoreOperation.restorePrepare, .environmentCompare, .secureRestoreCompare, .capturePrepare] {
            let item = overview(operation, [possible, changed], active: true)
            check(item.headline.contains("in progress") && item.consequence.isEmpty && item.matched == nil)
        }
        let published = OperationLogFacts(codes: ["effect_scope": "bundle", "effect_status": "committed"])
        let capture = overview(.captureExecute, [published])
        check(capture.consequence == "Bundle published." && capture.operation == .captureExecute)
        let damaged = overview(.captureExecute, [published], damaged: true)
        check(damaged.finish == nil && !damaged.consequence.contains("published") && damaged.invalid)
        let warning = overview(.environmentCompare, [.init(codes: ["severity": "warning"])])
        check(warning.headline.contains("completed with issues") && warning.areas.first?.id == "")
        check(!warning.limited && warning.limitations == ["This legacy format has no integrity check. This alone does not indicate data loss."])
        var first = OperationLogFacts(codes: ["domain": "shell-zsh", "outcome": "failure", "action": "restore"])
        first.references["record_id"] = "anon-" + String(repeating: "1", count: 24)
        var second = first
        second.references["record_id"] = "anon-" + String(repeating: "2", count: 24)
        var other = first
        other.references["item_id"] = "anon-" + String(repeating: "3", count: 24)
        var orphan = first
        orphan.references = [:]
        let independent = overview(.restoreExecute, [first, first, second, other, orphan, orphan])
        check(independent.areas.count == 1 && independent.areas[0].issues.count == 5)
        check(independent.areas[0].issues.first?.locations.compactMap(\.sequence) == [1, 2])
        let inspect = overview(.restoreExecute, [.init(codes: ["domain": "shell-zsh", "action": "inspect", "outcome": "failure"])])
        check(inspect.areas.first?.summary == "An action failed.")
        for outcome in ["noop", "skipped", "not_run"] {
            let item = OperationLogFacts(codes: ["action": "install", "outcome": outcome], flags: ["changed": true])
            check(overview(.restoreExecute, [item]).activity.receipts.isEmpty)
        }
        let verified = OperationLogFacts(codes: ["action": "verify", "effect_status": "verified"], flags: ["changed": true])
        check(overview(.restoreExecute, [verified]).activity.receipts.isEmpty)
        var coverage = OperationLogRecord(.event)
        coverage.eventType = "coverage_record"; coverage.sequence = 4
        coverage.facts = .init(codes: ["domain": "shell-zsh", "scope": "item", "support": "supported"])
        let title = LogEventQuery.title(coverage)
        check(title == "Shell (Zsh) · Scope coverage · Item · Supported")
        coverage.facts?.codes["scope"] = "operation"
        check(LogEventQuery.title(coverage) != title && LogEventQuery(text: "Supported").matches(coverage, operation: .restoreExecute))
        let backup = OperationLogFacts(codes: ["domain": "vscode-settings", "effect_scope": "target",
            "effect_status": "not_committed"], flags: ["backup_published": true])
        let change = overview(.restoreExecute, [backup])
        check(!change.activity.published && change.activity.receipts.first?.text == "Backup saved · Target not replaced")
        check(LogLabels.duration(Date(timeIntervalSince1970: 2), Date(timeIntervalSince1970: 1)) == nil)
        print("PASS: typed consequences, distinct owners, missing evidence, active operations, warnings, SSH conflict and damage")
    }

    @MainActor static func minimalChecks() async throws {
        overviewChecks()
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("log-ux-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root)
        let failure = try LogUXFixture.write(LogUXFixture.records(failure: true), to: root)
        let success = try LogUXFixture.write(LogUXFixture.records(failure: false), to: root)
        let model = OperationLogViewerModel(store: store, target: failure)
        defer { model.close() }
        await model.refreshHistory()
        check(model.selectedID == failure && model.history.first?.id == success)
        check(model.history.allSatisfy { $0.needsInspection && $0.finish == nil })
        await model.inspectHistory(model.history[0])
        check(model.history[0].finish?.exitCode == 0 && model.selectedID == failure)
        // Exercise keyboard routing before the last preview closes and AppKit relinquishes focus.
        try await renderChecks(store, failure: failure, success: success)
        for id in [failure, success] {
            let failed = id == failure
            model.select(id)
            await model.waitForReport()
            let overview = LogOverview(report: model.report, active: false)
            let source = try await store.read(id)
            check(!source.damaged && overview.activity.count == (failed ? 474 : 461))
            check(source.records.filter { $0.eventType == "verification_record" }.count == 156)
            check(overview.matched == (failed ? "153 of 155 requirements matched. Two mismatches." : "155 of 155 requirements matched."))
            check(overview.limited && overview.activity.missingPredicates == 4 && overview.activity.skipped == 2)
            check(overview.limitations.contains("Dropped events: 0") && !overview.report.truncated)
            check(overview.consequence == (failed ? "Configuration published. Some changes were applied." :
                "Configuration published. Changes confirmed in Homebrew and VS Code Settings."))
            check(overview.finish?.exitCode == (failed ? 2 : 0) && overview.finish?.terminalValid == true)
            check(overview.totals.counts["verification"]?["warning_count"] == (failed ? 2 : 0))
            check(overview.totals.counts["execution"]?["warning_count"] == (failed ? 1 : 0))
            check(overview.totals.counts["execution"]?["error_count"] == (failed ? 2 : 0))
            if failed {
                check(overview.headline == "Rebuild failed")
                check(overview.areas.map(\.title) == ["VS Code Settings", "Shell (Zsh)", "App Store"])
                check(overview.areas.map(\.summary) == ["Restore failed. File contents differ.",
                    "Apply failed. All 19 checks passed.", "One app requires manual installation."])
                check(LogEventQuery.title(source.records.first { $0.sequence == 147 }!) == "VS Code Settings · Restore · Failed")
                let links = overview.areas.flatMap(\.issues).flatMap(\.locations).compactMap(\.sequence)
                check(Set(links) == [103,116,147,149,150,151,287,288,389,390])
                check(Set(overview.overall.flatMap(\.locations).compactMap(\.sequence)) == [154,155,472])
                check(overview.activity.receipts.filter { !$0.module }.count == 11)
            } else {
                check(overview.areas.isEmpty && overview.headline == "Rebuild completed")
                check(overview.activity.receipts.compactMap { $0.position.sequence } == [53,74,137])
                check(overview.activity.receipts.filter { !$0.module }.count == 1)
                check(overview.activity.settingsCheck?.sequence == 375)
            }
            let export = DiagnosticReportModel(id: id, store: store)
            await export.refresh()
            let snapshot = export.snapshot!
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var index = LogEventIndex(id: id, generation: model.generation, query: LogEventQuery())
            try await index.extend(through: model.report, readPage: model.eventReader)
            var seen = 0
            for number in 0...index.last {
                let rows = try await index.page(number, report: model.report, readPage: model.eventReader)
                check(rows.count <= LogEventIndex.pageSize)
                for row in rows {
                    let before = source.records[seen]
                    check(row.id.ordinal == seen && row.id.operation == id)
                    check(try encoder.encode(row.record) == encoder.encode(before))
                    check(OperationLogPresentation.details(row.record) == OperationLogPresentation.details(before))
                    seen += 1
                }
            }
            check(seen == source.records.count && index.count == seen)
            let queries = [LogEventQuery(text: "#53"), LogEventQuery(text: "VS Code Settings", type: "Verification record"),
                LogEventQuery(text: "file_content"), LogEventQuery(text: "nonexistent"), LogEventQuery(focus: .gaps),
                LogEventQuery(domain: "shell-zsh", focus: .issues), LogEventQuery(focus: .changes)]
            for (query, expected) in zip(queries, [1, 1, 1, 0, 6, failed ? 3 : 0, failed ? 13 : 4]) {
                var filtered = LogEventIndex(id: id, generation: model.generation, query: query)
                try await filtered.extend(through: model.report, readPage: model.eventReader)
                precondition(filtered.count == expected, "\(query) got \(filtered.count), expected \(expected)")
            }
            model.openReport()
            check(model.diagnosticRequest?.id == id)
            model.diagnosticRequest = nil
            model.select(id == failure ? success : failure)
            await model.waitForReport()
            try await snapshotChecks(export, snapshot: snapshot, id: id, root: root)
        }
        print("PASS: both legacy histories, exact saved order, detail fields, issue links, change evidence, filter counts and immutable report bytes")
        try await longSearch(store, other: success)
    }

    @MainActor static func longSearch(_ store: OperationLogStore, other: UUID) async throws {
        let request = CoreRequest(.environmentCompareBundle(path: "/private/fixture"))
        let session = store.begin(request, coreVersion: nil)
        let model = OperationLogViewerModel(store: store, target: session.id)
        defer { model.close() }
        let browser = LogEventBrowser()
        let gate = DelayedLogPage()
        let read = model.eventReader
        session.receive(try event(1, "started", id: request.operationID))
        for i in 2...850 {
            let problem = i == 7 || i == 843
            session.receive(try event(i, problem ? "diagnostic_record" : "verification_record", id: request.operationID,
                data: problem ? ["severity": .string("error"), "code": .string(i == 7 ? "observation_failed" : "internal_error")] :
                    ["conformity": .string("verified")]))
            if i % 40 == 0 { _ = try await store.page(session.id) }
        }
        await model.waitForReport()
        func search(_ query: LogEventQuery, _ target: LogPosition? = nil) -> LogEventRequest {
            LogEventRequest(generation: model.generation, query: query, number: target.map { $0.ordinal / LogEventIndex.pageSize },
                count: model.report.activity.count, damaged: false, target: target)
        }
        let early = model.report.issues.first!.locations[0]
        check(early.sequence == 7 && model.report.issues.last?.locations.first?.sequence == 843)
        let original = search(LogEventQuery(text: "observation_failed"))
        let oldReport = model.report
        let stale = Task { await browser.load(original, id: session.id, report: oldReport) { id, cursor in
            await gate.pause()
            return try await read(id, cursor)
        } }
        while !(await gate.waiting) { await Task.yield() }
        model.select(other); model.select(session.id)
        await model.waitForReport()
        await browser.load(search(LogEventQuery(), early), id: session.id, report: model.report, readPage: read)
        await gate.release(); await stale.value
        check(browser.result?.index.generation == model.generation && model.generation != original.generation)
        check(browser.result?.rows.contains { $0.record.sequence == 7 } == true && browser.result?.missing == false)
        let query = LogEventQuery(text: "observation_failed")
        await browser.load(search(query), id: session.id, report: model.report, readPage: read)
        check(browser.result?.index.count == 1 && browser.result?.rows.first?.record.sequence == 7)
        session.receive(try event(851, "diagnostic_record", id: request.operationID,
            data: ["severity": .string("error"), "code": .string("observation_failed")]))
        session.receive(try event(852, "result", id: request.operationID))
        let terminal = try event(853, "completed", id: request.operationID)
        session.receive(terminal)
        _ = await session.finish(outcome(terminal), error: nil)
        await model.waitForReport()
        await browser.load(search(query), id: session.id, report: model.report, readPage: read)
        check(browser.result?.rows.compactMap { $0.record.sequence } == [7,851] && !browser.failed)
        check(model.report.checkedFinish?.schema == 2)
        check(LogOverview(report: model.report, active: false).limitations.isEmpty)
        let missing = OperationLogViewerModel(store: store, target: UUID())
        await missing.refreshHistory(); await missing.waitForReport()
        check(missing.report.unavailable && missing.selectedID != other)
        missing.close()
        print("PASS: bounded search across 850+ events, isolated A-B-A, early link, active growth, schema 2 finish, missing history")
    }

    @MainActor static func snapshotChecks(_ export: DiagnosticReportModel, snapshot: DiagnosticReportSnapshot,
                                           id: UUID, root: URL) async throws {
        // The preview, clipboard and file must all use these same bytes after
        // the list was filtered and a different operation became current.
        let preview = NSHostingView(rootView: DiagnosticReportText(utf8: snapshot.utf8))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = preview
        window.orderFront(nil)
        defer { window.close() }
        func textView(_ view: NSView) -> NSTextView? {
            (view as? NSTextView) ?? view.subviews.lazy.compactMap(textView).first
        }
        preview.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        guard let text = textView(preview) else { preconditionFailure("Missing report preview") }
        check(!text.isEditable && text.isSelectable && Data(text.string.utf8) == snapshot.utf8)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        check(export.copy(to: board) && board.data(forType: .string) == snapshot.utf8)
        let destination = root.appendingPathComponent("report-\(id).txt")
        await export.save(to: nil)
        check(!FileManager.default.fileExists(atPath: destination.path))
        await export.save(to: root.appendingPathComponent("missing/report.txt"))
        check(export.saveFailed && export.snapshot?.utf8 == snapshot.utf8)
        await export.save(to: destination)
        check(!export.saveFailed)
        check(try Data(contentsOf: destination) == snapshot.utf8)
        check(export.snapshot?.utf8 == snapshot.utf8 && export.snapshot?.operationID == id)
        export.close()
    }

    static func historyEntry(_ operation: CoreOperation, _ start: Date, _ outcome: String = "completed",
                             incomplete: Bool = false, duration: TimeInterval = 25) -> OperationLogHistory {
        var header = OperationLogRecord(.header, time: start)
        let id = UUID()
        header.operation = operation
        header.storageID = id
        var end = OperationLogRecord(.finish, time: start.addingTimeInterval(duration))
        end.eventType = outcome
        end.exitCode = outcome == "failed" ? 2 : outcome == "cancelled" ? 130 : 0
        end.terminalValid = true
        end.incomplete = incomplete
        return OperationLogHistory(id: id, header: header, finish: end, incomplete: incomplete)
    }

    @MainActor static func dayModelChecks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let now = date(2026, 3, 9)
        let start = date(2026, 3, 8, 23, 59)
        let values = [historyEntry(.restoreExecute, start, "failed", duration: 200),
            historyEntry(.captureExecute, start, "failed"),
            historyEntry(.restorePrepare, start, incomplete: true),
            historyEntry(.secureCheckCompare, start, "cancelled"),
            historyEntry(.capturePrepare, start),
            historyEntry(.secureCheckInventory, start)]
        let selected = values[0].id, live = values[4].id
        let browser = LogHistoryBrowser()
        browser.changeCalendar(calendar, now: now, selected: selected)
        let rows = OperationLogHistoryList.sorted(values + [values[0]])
        browser.update(rows, selected: selected, active: live, refresh: true)
        check(browser.days.count == 1 && browser.days[0].title == "Yesterday")
        check(browser.days[0].rows.count == 6 && browser.days[0].failures == 2)
        check(rows.map(\.id) == values.map(\.id).sorted { $0.uuidString < $1.uuidString })
        check(rows.allSatisfy { $0.header.operationID == nil })
        check(LogDay(date(2026, 3, 8), calendar: calendar).title(now: now, calendar: calendar) == "Yesterday")
        check(LogDay(now, calendar: calendar).title(now: now, calendar: calendar) == "Today")
        check(LogDay.unknown.title(now: now, calendar: calendar) == "Unknown date")
        let current = LogDay(date(2026, 1, 1), calendar: calendar)
        let previous = LogDay(date(2025, 1, 1), calendar: calendar)
        check(current != previous && previous.title(now: now, calendar: calendar).contains("2025"))
        check(LogDay(date(2025, 12, 31), calendar: calendar).title(now: date(2026, 1, 1), calendar: calendar).contains("2025"))
        let day = browser.days[0].id
        browser.toggle(day)
        check(browser.expanded.isEmpty && browser.day(of: selected) == day)
        browser.update(rows, selected: selected, active: live, refresh: true)
        check(browser.expanded.isEmpty)
        browser.setFilter(.init(failedOnly: true), selected: selected)
        check(browser.count == 2 && browser.expanded == [day])
        browser.setFilter(.init(kind: .rebuild, failedOnly: true), selected: selected)
        check(browser.countText == "1 of 6" && browser.visible == [selected])
        browser.setFilter(.init(kind: .check, failedOnly: true), selected: selected)
        check(browser.days.isEmpty && browser.hidden(selected))
        browser.setFilter(.init(kind: .check), selected: selected)
        check(browser.count == 2 && browser.days.first?.failures == 0)
        browser.setFilter(.init(kind: .capture), selected: selected)
        check(browser.count == 2 && browser.days.first?.failures == 1)
        browser.setFilter(.init(), selected: selected)
        check(browser.expanded.isEmpty)
        browser.setFilter(.init(kind: .capture), selected: selected)
        browser.setFilter(.init(), selected: values[1].id)
        check(browser.expanded == [day] && browser.anchor == .row(values[1].id))
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        browser.changeCalendar(utc, now: now, selected: selected)
        check(browser.days[0].title == "Today" && browser.expanded == [browser.days[0].id])
        browser.changeCalendar(utc, now: now.addingTimeInterval(24 * 3600), selected: selected)
        check(browser.days[0].title == "Yesterday")
        let midnight = historyEntry(.captureExecute, now)
        browser.changeCalendar(calendar, now: now, selected: selected)
        browser.update([midnight] + rows, selected: selected, active: live, refresh: true)
        check(browser.days.map(\.title) == ["Today", "Yesterday"] && browser.day(of: selected) == day)
        let kinds: [LogHistoryKind: Set<CoreOperation>] = [
            .capture: [.capturePrepare, .captureExecute, .captureScriptInspect, .captureIdentityInspect],
            .rebuild: [.bundleInspect, .restorePrepare, .restoreExecute, .secureRestoreCompare, .secureRestoreInventory, .sshRestoreReview],
            .check: [.environmentCompare, .secureCheckInventory, .secureCheckCompare],
            .all: Set(CoreOperation.allCases)]
        for (kind, expected) in kinds {
            check(Set(CoreOperation.allCases.filter { kind.includes($0) }) == expected)
        }
        var interrupted = values[0].finish!
        interrupted.exitCode = 130
        let stopped = OperationLogHistory(id: selected, header: values[0].header, finish: interrupted, incomplete: true)
        browser.update([stopped], selected: selected, active: nil, refresh: true)
        check(browser.days.first?.failures == 0)
        browser.setFilter(.init(failedOnly: true), selected: selected)
        browser.update([values[0]], selected: selected, active: selected, refresh: true)
        check(browser.count == 0)
        browser.update([values[0]], selected: selected, active: nil, refresh: true)
        check(browser.visible == [selected])
        browser.update([values[0]], selected: selected, active: selected)
        precondition(browser.anchor == nil && browser.scrollTarget == nil,
                     "An inspection update must clear an anchor removed by the failures filter")
        print("PASS: storage IDs, operation matrix, six outcomes, calendar rollover, DST, time zone and live completion")
    }

    @MainActor static func historyGeometryChecks() {
        let time = Date(timeIntervalSince1970: 1_800_100_000)
        let rebuild = historyEntry(.restoreExecute, time)
        let capture = historyEntry(.captureExecute, time)
        let otherCapture = historyEntry(.capturePrepare, time)
        let previous = historyEntry(.environmentCompare, time.addingTimeInterval(-86_400))
        let browser = LogHistoryBrowser()
        let entries = OperationLogHistoryList.sorted([rebuild, capture, otherCapture, previous])
        browser.update(entries, selected: rebuild.id, active: nil, refresh: true)
        let day = LogHistoryAnchor.day(browser.day(of: rebuild.id)!)
        let otherDay = LogHistoryAnchor.day(browser.day(of: previous.id)!)
        let header = CGRect(x: 0, y: 0, width: 200, height: 34)
        let row = CGRect(x: 0, y: -8, width: 200, height: 70)
        let staleRows = [day: header.offsetBy(dx: 0, dy: -42), LogHistoryAnchor.row(rebuild.id): row]
        let expanded = browser.scrollRequest
        browser.observe(staleRows, for: expanded)
        check(browser.anchor == .row(rebuild.id))

        browser.setAll(false)
        let collapsed = browser.scrollRequest
        browser.observe(staleRows, for: expanded)
        precondition(browser.anchor == day && browser.observedScrollRequest != collapsed,
                     "A delayed expanded layout replaced the collapsed day anchor")
        browser.observe([day: header, .row(rebuild.id): row], for: collapsed)
        precondition(browser.anchor == day && browser.frames == [day: header],
                     "A row in a collapsed day must be ignored even in current measurements")

        browser.setFilter(.init(kind: .capture), selected: rebuild.id)
        let filtered = browser.scrollRequest
        browser.observe([.row(capture.id): row, .row(rebuild.id): row, otherDay: header], for: filtered)
        precondition(browser.anchor == .row(capture.id) && browser.frames == [.row(capture.id): row],
                     "Filtered rows and headers must be excluded from the observed layout")
        browser.observe([.row(otherCapture.id): row], for: expanded)
        precondition(browser.anchor == .row(capture.id), "An old layout must be ignored even when its row ID is still visible")

        browser.update(entries, selected: rebuild.id, active: nil, refresh: true)
        browser.observe([.row(otherCapture.id): row], for: filtered)
        precondition(browser.anchor == .row(capture.id), "The previous layout must not move the anchor after refresh")
        let refreshed = browser.scrollRequest
        browser.toggle(browser.day(of: capture.id)!, open: false)
        browser.observe([day: header, .row(capture.id): row], for: refreshed)
        check(browser.anchor == day && browser.expanded.isEmpty)
        browser.setFilter(.init(kind: .rebuild, failedOnly: true), selected: rebuild.id)
        browser.observe(staleRows, for: expanded)
        check(browser.days.isEmpty && browser.anchor == nil && browser.scrollTarget == nil && browser.frames.isEmpty)
        print("PASS: stale History measurements rejected across Collapse All, day collapse and filter changes")
    }

    @MainActor static func historyDaysChecks() async throws {
        dayModelChecks()
        historyGeometryChecks()
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("log-days-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let calendar = Calendar.current
        let a = LogUXFixture.rebuild(true)
        let liveTime = calendar.date(byAdding: .day, value: -6, to: a[0].time)!
        let store = OperationLogStore(directory: root, now: { liveTime })
        let selected = try LogUXFixture.write(a, to: root)
        let success = try LogUXFixture.write(LogUXFixture.rebuild(false), to: root)
        let capture = try LogUXFixture.write(LogUXFixture.capture(), to: root)
        let start = a[0].time
        func write(_ item: OperationLogHistory) throws {
            let finish = item.finish!
            let types = finish.eventType == "failed" ? ["started", "failed"] : ["started", "result", "completed"]
            let events = types.enumerated().map { index, type in
                var event = OperationLogRecord(.event, time: item.header.time)
                event.sequence = index + 1
                event.eventType = type
                return event
            }
            _ = try LogUXFixture.write([item.header] + events + [finish], to: root)
        }
        try write(historyEntry(.secureRestoreCompare, start.addingTimeInterval(350), incomplete: true, duration: 50))
        try write(historyEntry(.restorePrepare, start.addingTimeInterval(314), incomplete: true, duration: 37))
        try write(historyEntry(.secureCheckInventory, start.addingTimeInterval(-1110), duration: 0.7))
        try write(historyEntry(.environmentCompare, start.addingTimeInterval(-1170)))
        for (day, count) in [(1, 11), (-1, 12), (-2, 10), (-3, 10), (-4, 11), (-5, 17), (-6, 21)] {
            let time = calendar.date(byAdding: .day, value: day, to: start)!
            for n in 0..<count {
                let operation: CoreOperation = [.capturePrepare, .environmentCompare, .bundleInspect, .secureCheckCompare][n % 4]
                let failed = (n == 0 && [-1, -3, -5].contains(day)) || (n == 2 && day == -3)
                try write(historyEntry(operation, time.addingTimeInterval(Double(n) + 60), failed ? "failed" : "completed"))
            }
        }
        let request = CoreRequest(.capturePrepare(selection: nil))
        let active = store.begin(request, coreVersion: nil)
        active.receive(try event(1, "started", id: request.operationID))
        check(try await store.page(active.id).active)
        let all = try await store.history(previewsOnly: true)
        check(all.count == 100 && Set(all.map(\.id)).count == 100)
        try await renderChecks(store, failure: selected, success: success, capture: capture, oneWindow: true, activeFixture: active)
        let terminal = try event(2, "failed", id: request.operationID, data: ["code": .string("cancelled")])
        active.receive(terminal)
        _ = await active.finish(outcome(terminal), error: nil)

        let single = root.appendingPathComponent("single")
        try FileManager.default.createDirectory(at: single, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let singleStore = OperationLogStore(directory: single)
        for n in 0..<100 {
            let item = historyEntry(.restoreExecute, start.addingTimeInterval(Double(n / 2)), n == 0 ? "failed" : "completed")
            _ = try LogUXFixture.write([item.header, item.finish!], to: single)
        }
        let reader = OperationLogViewerModel(store: singleStore, target: nil)
        await reader.refreshHistory(); await reader.waitForReport()
        let browser = reader.historyBrowser
        check(browser.days.count == 1 && browser.visible.count == 100 && browser.days[0].failures == 1)
        check(Set(browser.timeLabels.values).count == 100)
        let last = reader.history.last!.id
        browser.setAll(false)
        check(browser.visible.isEmpty && browser.count == 100)
        browser.setAll(true)
        reader.pick(last); await reader.waitForReport()
        check(reader.canReport && reader.report.activity.header?.storageID == last)
        try await historyBoundaryChecks(reader, store: singleStore)

        // Deferred results arrive through the real bounded inspection queue.
        // No matches in the first batch must not hide the rest of the history.
        let sorted = OperationLogHistoryList.sorted(try await singleStore.history())
        try await visibleInspectionChecks(sorted, store: singleStore)
        let delayed = sorted.filter { $0.finish?.eventType == "completed" }.prefix(4)
            + sorted.filter { $0.finish?.eventType == "failed" }
        let headers = delayed.map { OperationLogHistory(id: $0.id, header: $0.header, finish: nil, incomplete: true, needsInspection: true) }
        let pending = OperationLogViewerModel(store: singleStore, target: headers.first!.id, readHistory: { headers })
        defer { pending.close() }
        await pending.refreshHistory()
        let filtered = pending.historyBrowser
        filtered.setFilter(.init(failedOnly: true), selected: pending.selectedID)
        check(filtered.partial && filtered.count == 0 && filtered.pending.count == 5 && filtered.countText.contains("loaded"))
        for entry in filtered.pending.prefix(4) { pending.scheduleInspection(entry) }
        for _ in 0..<60 where filtered.pending.count > 1 { try await Task.sleep(for: .milliseconds(30)) }
        check(filtered.pending.count == 1 && filtered.partial && filtered.days.isEmpty)
        pending.scheduleInspection(filtered.pending[0])
        for _ in 0..<60 where filtered.partial { try await Task.sleep(for: .milliseconds(30)) }
        check(!filtered.partial && filtered.countText == "1 of 5" && filtered.visible == [delayed.last!.id])
        print("PASS: one-day 100 entries, distinct tied timestamps, empty first result batch and later match")
        for days in [1, 5] { try await capacityChecks(root, days: days) }
    }

    @MainActor static func capacityChecks(_ root: URL, days: Int) async throws {
        let suite = "macseed.history.capacity." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let folder = root.appendingPathComponent("capacity-\(days)")
        let calendar = Calendar.current
        let noon = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)).addingTimeInterval(43200)
        let store = OperationLogStore(directory: folder, historyPreferences: preferences, now: { noon })
        let request = CoreRequest(.restoreExecute(path: "/private/fixture", disabledGroups: [], includeSecure: false, preparedID: "fixture"))
        let oldest = store.begin(request, coreVersion: nil)
        oldest.receive(try event(1, "started", id: request.operationID))
        oldest.receive(try event(2, "result", id: request.operationID))
        let end = try event(3, "completed", id: request.operationID)
        oldest.receive(end)
        check(await oldest.finish(outcome(end), error: nil) == .complete)
        var failed: UUID?
        for n in 1..<500 {
            let day = calendar.date(byAdding: .day, value: n * days / 500, to: noon)!
            var header = historyEntry(.restoreExecute, day.addingTimeInterval(Double(n))).header
            if (1...5).contains(n) {
                var large = LogUXFixture.rebuild(n == 1)
                large[0] = header
                let id = try LogUXFixture.write(large, to: folder)
                if n == 1 { failed = id }
            } else {
                header.schema = 2
                _ = try LogUXFixture.write([header], to: folder)
            }
        }
        let model = OperationLogViewerModel(store: store, target: oldest.id)
        defer { model.close() }
        await model.refreshHistory(); await model.waitForReport()
        let browser = model.historyBrowser
        check(browser.countText == "500 operations" && browser.days.count == days)
        browser.setAll(true)
        check(browser.visible.count == 500 && browser.visible.last == oldest.id)
        check(model.canReport && model.report.checkedFinish?.terminalValid == true)
        browser.setFilter(.init(failedOnly: true), selected: oldest.id)
        check(browser.count == 0 && browser.pending.count == 5 && browser.pending.last?.id == failed)
        for entry in browser.pending.prefix(4) { model.scheduleInspection(entry) }
        for _ in 0..<100 where browser.pending.count > 1 { try await Task.sleep(for: .milliseconds(30)) }
        check(browser.partial && browser.pending.count == 1 && browser.countText == "0 of 499 loaded")
        model.scheduleInspection(browser.pending[0])
        for _ in 0..<100 where browser.partial { try await Task.sleep(for: .milliseconds(30)) }
        check(browser.countText == "1 of 500" && browser.day(of: failed) != nil)
        check(browser.hidden(oldest.id) && model.canReport)
        browser.setFilter(.init(), selected: oldest.id)
        try await historyBoundaryChecks(model, store: store)
        // The native host closes its reader on disappearance. Reopen with
        // a fresh reader and exercise a real removal while Report is open.
        let selected = OperationLogViewerModel(store: store, target: oldest.id)
        defer { selected.close() }
        await selected.refreshHistory(); await selected.waitForReport()
        selected.openReport()
        check(selected.canReport && selected.diagnosticRequest?.id == oldest.id)
        check(try await store.setHistoryLimit(250) == .needsConfirmation)
        check(try await store.setHistoryLimit(250, confirmed: true) == .saved)
        check(try await store.read(oldest.id).checkedFinish != nil)
        await selected.refreshHistory()
        check(selected.history.count == 250 && selected.selectedID == oldest.id && selected.report.unavailable)
        check(!selected.canReport && selected.diagnosticRequest == nil && selected.report.activity.header == nil)
        check(!selected.history.contains { $0.id == oldest.id })
        print("PASS: 500 operations across \(days) day(s), oldest accessible, deferred 4+1, rotation invalidates selected Report")
    }

    @MainActor static func visibleInspectionChecks(_ entries: [OperationLogHistory], store: OperationLogStore) async throws {
        let headers = entries.map { OperationLogHistory(id: $0.id, header: $0.header, finish: nil,
                                                       incomplete: true, needsInspection: true) }
        let model = OperationLogViewerModel(store: store, target: headers[0].id, readHistory: { headers })
        defer { model.close() }
        await model.refreshHistory()
        await model.waitForReport()
        let host = NSHostingView(rootView: OperationLogHistoryList(model: model, activeID: nil))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 224, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let browser = model.historyBrowser
        // Finished rows can grow when durations appear. Record which rows
        // intersected the clip before each result changed the layout.
        func historyScroll(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap(historyScroll).first
        }
        var visible = Set<UUID>()
        let observation = model.$history.sink { _ in
            guard let scroll = historyScroll(host) else { return }
            let viewport = CGRect(origin: .zero, size: scroll.contentView.bounds.size)
            for entry in headers where browser.frames[.row(entry.id)]?.intersects(viewport) == true {
                visible.insert(entry.id)
            }
        }
        defer { observation.cancel() }
        try await waitForLayout(in: host) { !model.history[1].needsInspection }
        precondition(!model.history[1].needsInspection, "Visible rows must check pending results")
        // The queue is serial. Once this explicit last entry completes, any
        // earlier reads scheduled by measuring the table have also finished.
        model.scheduleInspection(headers.last!)
        try await waitForLayout(in: host) { !model.history.last!.needsInspection }
        precondition(!model.history.last!.needsInspection && browser.visible.count == headers.count)
        let inspected = Set(model.history.dropLast().filter { !$0.needsInspection }.map(\.id))
        precondition(visible.contains(headers[1].id) && !visible.contains(headers.last!.id)
                     && inspected.isSubset(of: visible), "Sizing an expanded day must leave offscreen journals unread")
        print("PASS: expanded History measures metadata and reads only visible or explicitly requested journals")
    }

    // AppKit table rows and cells expose their children through AXChildren.
    @MainActor static func axChildren(_ view: AnyObject) -> [Any] {
        view.accessibilityChildren?() ?? (view.accessibilityAttributeValue?(.children) as? [Any]) ?? []
    }

    @MainActor static func historyBoundaryChecks(_ model: OperationLogViewerModel, store: OperationLogStore) async throws {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let prior = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(prior, forAttribute: enhanced) }
        let runtime = CoreRuntime(operationLogs: store)
        let host = NSHostingView(rootView: OperationLogSheet(runtime: runtime, target: model.selectedID, model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host; window.isReleasedWhenClosed = false; window.orderFront(nil)
        defer { window.close() }
        func scrolls(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrolls)
        }
        let browser = model.historyBrowser
        func currentLayout() -> Bool { browser.observedScrollRequest == browser.scrollRequest }
        try await waitForLayout(in: host) { !model.historyLoading && currentLayout() && !scrolls(host).isEmpty }
        guard currentLayout(), let first = model.history.first?.id, let last = model.history.last?.id,
              let history = scrolls(host).min(by: { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }) else {
            preconditionFailure("History must lay out its initial list before testing boundary rows")
        }
        func button(_ view: AnyObject, for id: String, depth: Int = 0) -> AnyObject? {
            guard depth < 40 else { return nil }
            if view.accessibilityIdentifier?() == id && view.accessibilityRole?() == .button { return view }
            let rows = (view as? NSTableView)?.accessibilityAttributeValue(.visibleRows) as? [Any]
            let children = rows ?? axChildren(view)
            return children.lazy.compactMap {
                button($0 as AnyObject, for: id, depth: depth + 1)
            }.first
        }
        guard let table = history.documentView as? NSTableView else {
            preconditionFailure("Missing native History table")
        }
        if model.history.count == 500 && browser.days.count == 1 { history.scrollerStyle = .legacy }
        let clip = history.contentView
        func accessible(_ id: UUID, selected: Bool = false) -> AnyObject? {
            guard !model.historyLoading, let item = button(host, for: id.uuidString),
                  item.isAccessibilityEnabled?() == true, let frame = item.accessibilityFrame?(), !frame.isEmpty else { return nil }
            let viewport = window.convertToScreen(clip.convert(clip.bounds, to: nil))
            guard viewport.insetBy(dx: -1, dy: -1).contains(frame) else { return nil }
            let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            let row = table.row(at: table.convert(point, from: nil))
            guard row >= 0, let measured = browser.frames[.row(id)], !measured.isEmpty,
                  measured.minY >= -1, measured.maxY <= clip.bounds.height + 1 else { return nil }
            if selected {
                guard row == table.selectedRow, model.selectedID == id,
                      let rows = table.accessibilityAttributeValue(.selectedRows) as? [AnyObject], rows.count == 1,
                      button(rows[0], for: id.uuidString) != nil else { return nil }
            }
            return item
        }
        func visible(_ anchor: LogHistoryAnchor) -> Bool {
            guard !model.historyLoading, currentLayout(), let frame = browser.frames[anchor] else { return false }
            return frame.intersects(CGRect(origin: .zero, size: history.contentView.bounds.size))
        }
        func layoutDetails(for anchor: LogHistoryAnchor) -> String {
            "frame \(String(describing: browser.frames[anchor])), viewport \(history.contentView.bounds), "
                + "requested anchor \(String(describing: browser.scrollTarget)), observed anchor \(String(describing: browser.anchor)), "
                + "scroll request \(browser.scrollRequest), observed request \(String(describing: browser.observedScrollRequest))"
        }
        func revealAndSelect(_ id: UUID) async throws {
            let anchor = LogHistoryAnchor.row(id)
            browser.setAll(false)
            func collapsed() -> Bool {
                currentLayout() && browser.expanded.isEmpty && browser.frames[anchor] == nil
                    && table.numberOfRows == browser.days.count && button(host, for: id.uuidString) == nil
            }
            try await waitForLayout(in: host, until: collapsed)
            precondition(collapsed(), "Collapse All must remove the operation rows")
            browser.reveal(id)
            // The first expanded table layout must already contain the target.
            // SwiftUI can deliver the changed model on a later event-loop turn.
            try await waitForLayout(in: host) { table.numberOfRows > browser.days.count }
            precondition(currentLayout() && visible(anchor), "Reveal did not scroll during layout. \(layoutDetails(for: anchor))")
            try await waitForLayout(in: host) { accessible(id) != nil }
            guard let item = accessible(id) else {
                preconditionFailure("History must reveal the entire operation row \(id). \(layoutDetails(for: anchor))")
            }
            precondition(item.accessibilityPerformPress?() == true && model.selectedID == id,
                         "Revealed operation \(id) must be selectable")
            await model.waitForReport()
            try await waitForLayout(in: host) { accessible(id, selected: true) != nil }
            precondition(accessible(id, selected: true) != nil && model.canReport && model.report.activity.header?.storageID == id,
                         "Selection, AX button and readable journal must agree for \(id)")
        }
        try await revealAndSelect(first)
        try await revealAndSelect(last)
        precondition(history.contentView.bounds.minY > 0 && model.canReport, "The last operation must be reachable and readable")

        let middle = model.history[model.history.count / 2].id
        let middleRow = LogHistoryAnchor.row(middle)
        browser.reveal(middle)
        func middleAvailable() -> Bool { currentLayout() && accessible(middle) != nil }
        try await waitForLayout(in: host, until: middleAvailable)
        precondition(middleAvailable(), "History must show the accessible middle operation \(middle). \(layoutDetails(for: middleRow))")
        for size in [NSSize(width: 1080, height: 640), NSSize(width: 800, height: 500)] {
            window.setContentSize(size)
            try await waitForLayout(in: host) { host.bounds.size == size && middleAvailable() }
            precondition(host.bounds.size == size && middleAvailable() && model.selectedID == last && model.canReport,
                         "Resize lost the middle row or selected Report. \(layoutDetails(for: middleRow))")
        }
        guard let position = browser.anchor, visible(position) else {
            preconditionFailure("History must observe a visible anchor before filtering. \(layoutDetails(for: browser.anchor ?? middleRow))")
        }
        let expanded = browser.expanded
        browser.setFilter(.init(kind: .check), selected: last)
        func emptyLayout() -> Bool {
            browser.frames.isEmpty && (history.documentView?.bounds.height ?? 0) <= history.contentView.bounds.height + 1
        }
        try await waitForLayout(in: host, until: emptyLayout)
        precondition(emptyLayout(), "The empty Check filter must remove the scrollable History rows before reset")
        check(browser.count == 0 && browser.hidden(last) && model.canReport)
        browser.setFilter(.init(), selected: last)
        func restoredPosition() -> Bool {
            browser.scrollTarget == position && browser.anchor == position && visible(position) && middleAvailable()
        }
        try await waitForLayout(in: host, until: restoredPosition)
        precondition(restoredPosition(), "History must restore the observed anchor \(position). \(layoutDetails(for: position))")
        precondition(browser.expanded == expanded && model.selectedID == last && model.canReport,
                     "Filter reset must restore the expanded days and retain operation \(last) with its Report")
        guard let item = accessible(middle), item.accessibilityPerformPress?() == true else {
            preconditionFailure("The restored middle operation must remain accessible and selectable")
        }
        await model.waitForReport()
        try await waitForLayout(in: host) { accessible(middle, selected: true) != nil }
        precondition(accessible(middle, selected: true) != nil && model.canReport, "Middle selection lost after reset")
        model.openReport()
        check(model.diagnosticRequest?.id == middle)
        model.diagnosticRequest = nil
        print("PASS: first, last and middle History AX selections, Collapse All, resize, filter restoration and Report")
    }

    @MainActor static func oneWindowChecks() async throws {
        var layout = LogHistoryLayout()
        check(!layout.hidden && layout.button == "Hide History")
        layout.toggle()
        check(layout.hidden && layout.button == "Show History")
        layout.toggle()
        check(!layout.hidden && layout.button == "Hide History")
        check(LogHistoryLayout.sidebarWidth(800) > 0 && LogHistoryLayout.sidebarWidth(940) > 0)
        print("PASS: explicit History visibility and persistent sidebar")
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("log-single-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root)
        let ids = try [LogUXFixture.capture(), LogUXFixture.rebuild(true), LogUXFixture.rebuild(false)].map {
            try LogUXFixture.write($0, to: root)
        }
        try await renderChecks(store, failure: ids[1], success: ids[2], capture: ids[0], oneWindow: true)
        try await historyLifecycleChecks(ids, store: store, root: root)
    }

    @MainActor static func waitForLayout(in host: NSView, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            try await Task.sleep(for: .milliseconds(25))
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            if ready() { return }
        } while ContinuousClock.now < deadline
    }

    @MainActor static func historyLifecycleChecks(_ ids: [UUID], store: OperationLogStore, root: URL) async throws {
        let a = ids[1], b = ids[2]
        let runtime = CoreRuntime(operationLogs: store)
        let controller = OperationLogWindowController()
        controller.open(runtime: runtime, target: a)
        guard let window = controller.window as? OperationLogWindow, let viewer = window.viewer, let windowContent = window.contentView else {
            preconditionFailure("Missing shared log window")
        }
        await viewer.refreshHistory(); await viewer.waitForReport()
        check(viewer.selectedID == a && viewer.report.activity.count == 474)
        viewer.reading.visit.summary.details = true
        let first = viewer.generation
        let sidebar = viewer.historyBrowser
        sidebar.setFilter(.init(kind: .capture), selected: a)
        let capture = LogHistoryAnchor.row(ids[0])
        try await waitForLayout(in: windowContent) {
            sidebar.observedScrollRequest == sidebar.scrollRequest && sidebar.frames[capture] != nil
        }
        precondition(sidebar.observedScrollRequest == sidebar.scrollRequest && sidebar.frames[capture] != nil,
                     "Capture filter must lay out its expanded row before Collapse All")
        let position = LogHistoryAnchor.day(sidebar.day(of: ids[0])!)
        sidebar.setAll(false)
        func collapsedLayout() -> Bool {
            sidebar.observedScrollRequest == sidebar.scrollRequest && sidebar.frames[position] != nil && sidebar.frames[capture] == nil
        }
        try await waitForLayout(in: windowContent, until: collapsedLayout)
        precondition(collapsedLayout() && sidebar.anchor == position, "Collapse All must anchor the Capture day header")
        let epoch = viewer.historyEpoch
        for minimize in [false, true] {
            if minimize {
                window.miniaturize(nil)
                for _ in 0..<30 where !window.isMiniaturized { try await Task.sleep(for: .milliseconds(30)) }
                check(window.isMiniaturized)
            }
            controller.open(runtime: runtime, target: nil)
            try await waitForLayout(in: windowContent) { window.isVisible && !window.isMiniaturized && collapsedLayout() }
            check(controller.window === window && window.isVisible && !window.isMiniaturized)
            check(viewer.selectedID == a && viewer.generation == first && viewer.historyEpoch == epoch)
            check(viewer.reading.visit.summary.details && viewer.canReport && sidebar.filter.kind == .capture)
            precondition(sidebar.expanded.isEmpty, "Reopening Settings logs must keep all History days collapsed")
            precondition(sidebar.anchor == position && collapsedLayout(),
                         "Reopening Settings logs must keep the collapsed header as the measured History anchor")
        }
        print("PASS: visible and minimized Settings re-entry preserves window, hidden selection, disclosures, filter and anchor")
        let point = LogPosition(LogUXFixture.rebuild(true)[472], 472)
        controller.open(runtime: runtime, target: a, events: .init(active: false, target: point))
        check(viewer.reading.visit.events.number == 7 && viewer.reading.visit.events.target == point)
        controller.open(runtime: runtime, target: b)
        check(viewer.report.loading && !viewer.canReport && viewer.report.activity.count == 0)
        check(viewer.rows.isEmpty && !viewer.reading.visit.all && !viewer.reading.visit.summary.details)
        await viewer.waitForReport()
        check(viewer.canReport && viewer.report.activity.count == 461)
        viewer.openReport()
        controller.open(runtime: runtime, target: a, events: .init(active: false, filter: .issues))
        check(viewer.diagnosticRequest?.id == b)
        viewer.diagnosticRequest = nil
        await viewer.waitForReport()
        check(viewer.reading.visit.all && viewer.reading.visit.events.query.focus == .issues)
        check(viewer.reading.visit.events.target == nil && viewer.reading.visit.summary.details)
        let missing = UUID()
        controller.open(runtime: runtime, target: missing)
        await viewer.refreshHistory(); await viewer.waitForReport()
        check(viewer.selectedID == missing && viewer.report.unavailable && !viewer.canReport && viewer.rows.isEmpty)
        check(viewer.report.activity.header == nil && viewer.report.issues.isEmpty)
        controller.open(runtime: runtime, target: ids[0])
        await viewer.waitForReport()
        check(viewer.report.activity.header?.storageID == ids[0] && controller.window === window)
        check(!viewer.layout.hidden)
        viewer.toggleHistory()
        window.setContentSize(NSSize(width: 940, height: 720))
        controller.open(runtime: runtime, target: nil)
        check(viewer.layout.hidden && controller.window === window)
        window.close()
        check(!viewer.canReport && runtime.state == .idle)
        // Simulate the old saved frame on this closed window, without using autosave.
        window.contentMinSize = NSSize(width: 680, height: 480)
        window.setContentSize(NSSize(width: 680, height: 520))
        check(window.contentRect(forFrameRect: window.frame).width == 680)
        controller.open(runtime: runtime, target: a)
        let repaired = window.contentRect(forFrameRect: window.frame)
        check(window.contentMinSize == NSSize(width: 800, height: 480) && repaired.width >= 800 && repaired.height >= 520)
        guard let reopened = window.viewer else { preconditionFailure("Missing reopened viewer") }
        await reopened.refreshHistory(); await reopened.waitForReport()
        check(controller.window === window && reopened.layout.hidden && reopened.selectedID == a && reopened.canReport)
        window.setContentSize(NSSize(width: 800, height: 480))
        check(reopened.layout.hidden && reopened.layout.button == "Show History")
        reopened.toggleHistory()
        check(!reopened.layout.hidden && reopened.layout.button == "Hide History" && reopened.selectedID == a)
        window.close()
        print("PASS: Hide History, resize, Settings, close, direct reopen and Show History")
        print("PASS: Settings, View Log, explicit event and filter priority, missing ID, reuse and Report binding")

        let gate = DelayedLogPage()
        let staleHistory = try await store.history(previewsOnly: true)
        var firstRead = true
        let model = OperationLogViewerModel(store: store, target: a, readHistory: {
            if firstRead { firstRead = false; await gate.pause(); return staleHistory }
            return try await store.history(previewsOnly: true)
        })
        defer { model.close() }
        let delayed = Task { await model.refreshHistory() }
        while !(await gate.waiting) { await Task.yield() }
        func client(_ time: Date) throws -> UUID {
            var header = OperationLogRecord(.header, time: time)
            header.storageID = UUID(); header.operation = .captureScriptInspect
            var end = OperationLogRecord(.finish, time: time.addingTimeInterval(0.1))
            end.runtimeError = "request_too_large"; end.terminalValid = false
            end.verificationStatus = "not_run"; end.detailStatus = "not_run"
            end.processLaunched = false; end.incomplete = true
            return try LogUXFixture.write([header, end], to: root)
        }
        let day = Date(timeIntervalSince1970: 1_800_100_000)
        let left = try client(day), right = try client(day)
        for n in 1...42 { _ = try client(day.addingTimeInterval(Double(n))) }
        await model.refreshHistory()
        await gate.release(); await delayed.value
        await model.waitForReport()
        check(model.history.count == 47 && model.history.last?.id == ids[0] && model.selectedID == a)
        let same = model.history.filter { $0.header.time == day }
        check(same.map(\.id) == [left, right].sorted { $0.uuidString < $1.uuidString })
        check(same.allSatisfy { $0.header.operationID == nil })
        let labels = OperationLogHistoryList.timeLabels(same)
        check(labels.count == 2 && labels[left] != labels[right])
        model.pick(left); await model.waitForReport()
        model.reading.visit.summary.timeline = true
        model.pick(right); await model.waitForReport()
        check(!model.reading.visit.summary.timeline && model.report.activity.header?.storageID == right)
        model.pick(left); await model.waitForReport()
        check(model.reading.visit.summary.timeline && model.report.activity.header?.storageID == left)
        model.pick(a); await model.waitForReport()
        let stale = model.reading
        stale.visit.summary.changes = true
        let oldGeneration = model.generation
        let readGate = DelayedLogPage()
        let browser = LogEventBrowser()
        let oldReport = model.report
        let oldInput = LogEventRequest(generation: oldGeneration, query: LogEventQuery(text: "#147"),
            number: 0, count: 474, damaged: false, target: nil)
        let early = Task {
            await browser.load(oldInput, id: a, report: oldReport, readPage: { id, cursor in
                let page = try await store.page(id, after: cursor)
                await readGate.pause()
                return page
            })
        }
        while !(await readGate.waiting) { await Task.yield() }
        model.pick(b); await model.waitForReport(); model.pick(a); await model.waitForReport()
        stale.visit.summary.changes = false
        check(model.generation != oldGeneration && model.reading.visit.summary.changes)
        let latest = LogEventRequest(generation: model.generation, query: LogEventQuery(text: "#472"),
            number: 0, count: 474, damaged: false, target: nil)
        await browser.load(latest, id: a, report: model.report, readPage: model.eventReader)
        await readGate.release(); await early.value
        check(browser.result?.rows.map(\.id.ordinal) == [472] && browser.result?.index.generation == model.generation)
        print("PASS: delayed history, same timestamp without Core IDs, stale disclosure, reverse A-B-A page and search")

        let reportGate = DelayedLogPage()
        let export = DiagnosticReportModel(id: a, store: store, read: { id, cursor in
            let page = try await store.page(id, after: cursor)
            await reportGate.pause()
            return page
        })
        let pending = Task { await export.refresh() }
        while !(await reportGate.waiting) { await Task.yield() }
        export.close()
        model.pick(b); await model.waitForReport()
        let environment = DiagnosticReportEnvironment(version: "3.4.0", build: "1",
            macOS: .init(majorVersion: 14, minorVersion: 4, patchVersion: 0), architecture: "arm64")
        let current = DiagnosticReportModel(id: b, store: store, environment: environment)
        await current.refresh()
        await reportGate.release(); await pending.value
        check(export.snapshot == nil && current.snapshot?.operationID == b)
        let snapshot = current.snapshot!
        var fixed = DiagnosticReportBuilder(id: b, environment: environment, date: snapshot.generatedAt)
        for row in try await store.read(b).records { fixed.receive(row) }
        check(fixed.snapshot().utf8 == snapshot.utf8)
        try await snapshotChecks(current, snapshot: snapshot, id: b, root: root)
        print("PASS: stale Report rejected, fixed environment and timestamp, full snapshot Preview, Copy, Save")

        // The window owns its reader through onDisappear. A later test must
        // never reopen it while AppKit is still tearing down the host.
        let longReader = OperationLogViewerModel(store: store, target: b)
        await longReader.refreshHistory(); await longReader.waitForReport()
        try await longHistoryChecks(longReader, runtime: runtime, oldest: ids[0], add: { _ = try client(day.addingTimeInterval(120)) })
        let target = root.appendingPathComponent(a.uuidString + ".jsonl")
        model.select(a); await model.waitForReport()
        model.reading.visit.summary.details = true
        let sameBytes = try Data(contentsOf: target)
        let before = try await store.page(a).cursor
        check(model.canReport && model.report.activity.count == 474 && before.inode == model.report.source?.inode)
        try sameBytes.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let after = try await store.page(a).cursor
        check(before.inode != after.inode)
        await model.refreshHistory(); await model.waitForReport()
        check(model.report.unavailable && !model.canReport && model.report.activity.header == nil)
        model.pick(a); await model.waitForReport()
        check(!model.reading.visit.summary.details && model.report.activity.count == 474)
        let broken = try FileHandle(forWritingTo: target)
        try broken.seekToEnd()
        try broken.write(contentsOf: Data("broken\n".utf8))
        try broken.close()
        await model.refreshHistory(); await model.waitForReport()
        check(model.report.damaged)
        try sameBytes.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        await model.refreshHistory(); await model.waitForReport()
        check(model.report.unavailable && !model.canReport && model.report.activity.header == nil)
        model.pick(a); await model.waitForReport()
        check(!model.report.damaged && model.canReport)
        try FileManager.default.removeItem(at: target)
        await model.refreshHistory()
        check(model.selectedID == a && model.report.unavailable && !model.canReport)
        check(model.rows.isEmpty && model.report.activity.header == nil && model.report.issues.isEmpty)
        model.pick(b); await model.waitForReport()
        check(model.canReport)
        await model.clear()
        check(model.selectedID == nil && model.history.isEmpty && !model.canReport && model.reading.visit.summary.open.isEmpty)
        let empty = OperationLogViewerModel(store: store, target: nil)
        await empty.refreshHistory()
        check(empty.historyLoaded && !empty.historyFailed && empty.history.isEmpty && !empty.canReport)
        let host = NSHostingView(rootView: OperationLogSheet(runtime: runtime, target: nil, model: empty))
        let emptyWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 480),
            styleMask: [.titled], backing: .buffered, defer: false)
        emptyWindow.isReleasedWhenClosed = false
        emptyWindow.contentView = host; emptyWindow.orderFront(nil)
        defer { emptyWindow.close() }
        try await Task.sleep(for: .milliseconds(260))
        func menu(_ view: NSView) -> NSMenu? {
            if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == "History actions" { return popup.menu }
            return view.subviews.lazy.compactMap(menu).first
        }
        let actions = menu(host)
        check(actions?.item(withTitle: "Refresh History")?.isEnabled == true)
        check(actions?.item(withTitle: "Clear Logs")?.isEnabled == false)
        check(empty.layout.button == "Hide History")
        empty.toggleHistory()
        check(empty.layout.button == "Show History" && empty.selectedID == nil)
        empty.toggleHistory()
        check(!empty.layout.hidden && !empty.canReport)
        let denied = OperationLogViewerModel(store: nil, target: nil)
        await denied.refreshHistory()
        check(denied.historyFailed && !denied.canReport && denied.unavailable)
        empty.close(); denied.close()
        print("PASS: replacement, disappearance, successful isolated clear, empty and unavailable history")
    }

    @MainActor static func longHistoryChecks(_ model: OperationLogViewerModel, runtime: CoreRuntime,
                                             oldest: UUID, add: () throws -> Void) async throws {
        let host = NSHostingView(rootView: OperationLogSheet(runtime: runtime, target: model.selectedID, model: model)
            .environment(\.dynamicTypeSize, .accessibility2).environment(\.font, .system(size: 18)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host; window.isReleasedWhenClosed = false; window.orderFront(nil)
        defer { window.close() }
        func scrolls(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrolls)
        }
        let browser = model.historyBrowser
        try await waitForLayout(in: host) { scrolls(host).count == 2 && !browser.frames.isEmpty }
        precondition(!browser.frames.isEmpty, "History must publish its initial geometry")
        browser.setAll(true)
        browser.reveal(oldest)
        model.pick(oldest); await model.waitForReport()
        model.reading.visit.summary.details = true
        func panesInOrder() -> [NSScrollView] {
            scrolls(host).sorted { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }
        }
        try await waitForLayout(in: host) { panesInOrder().count == 2 && browser.frames[.row(oldest)] != nil }
        let panes = panesInOrder()
        precondition(panes.count == 2, "History and the selected report must have separate scroll views")
        let history = panes[0], detail = panes[1]
        func visible(_ row: LogHistoryAnchor) -> Bool {
            guard let frame = browser.frames[row] else { return false }
            return frame.maxY > 0 && frame.minY < history.contentView.bounds.height
        }
        try await waitForLayout(in: host) { history.contentView.bounds.minY > 0 && visible(.row(oldest)) }
        precondition(history.contentView.bounds.minY > 0 && visible(.row(oldest)), "Revealing the oldest operation must scroll it into view")
        check(!history.convert(history.bounds, to: host).intersects(detail.convert(detail.bounds, to: host)))
        let top = history.contentView.bounds.minY
        detail.contentView.scroll(to: NSPoint(x: 0, y: 88))
        detail.reflectScrolledClipView(detail.contentView)
        let offset = detail.contentView.bounds.minY
        check(offset > 0 && abs(history.contentView.bounds.minY - top) <= 1)
        let framesAtOldest = browser.frames
        history.contentView.scroll(to: NSPoint(x: 0, y: top * 0.5))
        history.reflectScrolledClipView(history.contentView)
        try await waitForLayout(in: host) {
            guard case .row(let id) = browser.anchor else { return false }
            return id != oldest && browser.frames != framesAtOldest && visible(.row(id))
        }
        guard case .row(let id) = browser.anchor else { preconditionFailure("Expected a visible History row before refresh") }
        let anchor = LogHistoryAnchor.row(id)
        precondition(id != oldest && browser.frames != framesAtOldest && visible(anchor),
                     "History must observe the scrolled row before refresh")
        precondition(abs(detail.contentView.bounds.minY - offset) <= 1, "Scrolling History moved the selected report")
        let previousFrames = browser.frames
        let previousOffset = history.contentView.bounds.minY
        try add()
        await model.refreshHistory()
        precondition(model.history.count == 48, "Refresh must load 48 operations, found \(model.history.count)")
        precondition(model.selectedID == oldest, "Refresh must retain \(oldest), found \(String(describing: model.selectedID))")
        // The restored anchor must be backed by the refreshed table and clip geometry.
        func restoredGeometry() -> Bool {
            browser.observedScrollRequest == browser.scrollRequest && browser.frames != previousFrames
                && abs(history.contentView.bounds.minY - previousOffset) > 1 && visible(anchor)
        }
        try await waitForLayout(in: host) { browser.anchor == anchor && restoredGeometry() }
        precondition(browser.anchor == anchor, "Refresh must restore \(anchor), found \(String(describing: browser.anchor))")
        precondition(restoredGeometry(), "Restored History row must be visible in the refreshed layout")
        precondition(abs(detail.contentView.bounds.minY - offset) <= 1, "Refreshing History moved the selected report from \(offset) to \(detail.contentView.bounds.minY)")
        check(model.reading.visit.summary.details && model.report.activity.count == 24)
        if let destination = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"] {
            let surface = host.superview ?? host
            let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: destination).appendingPathComponent("Minimal-Large.png"), options: .atomic)
        }
        print("PASS: long History, oldest row, larger text, independent scroll views, refresh preserves visible anchor")
    }

    @MainActor static func revisionChecks() async throws {
        func project(_ records: [OperationLogRecord], active: Bool = false) -> LogOverview {
            var report = OperationLogReport()
            records.forEach { report.receive($0) }
            report.loading = false
            check(!report.damaged)
            return LogOverview(report: report, active: active)
        }
        let capture = LogUXFixture.capture()
        let stale = project(capture)
        check(stale.headline == "Capture failed" && stale.resultText == "The previous scan was out of date.")
        check(stale.denialConfirmed && stale.nextStep == "Scan again and review your selection.")
        check(stale.executionLinks.compactMap(\.sequence) == [22] && stale.executionReason == "stale_prepared_capture")
        check(!stale.limited && stale.areas.isEmpty && stale.verificationLabel == "Unknown")
        check(stale.stoppedPhase?.value == "Validation" && stale.captureDifference == nil && stale.activity.savedMarkers == 0)
        var alternate = capture
        alternate[22].facts?.flags.removeValue(forKey: "publication_occurred")
        check(!project(alternate).denialConfirmed && project(alternate).consequence == "Publication not confirmed.")
        alternate[22].facts?.flags["publication_occurred"] = true
        alternate[22].facts?.codes["code"] = "publication_cleanup_failed"
        check(project(alternate).consequence == "Bundle published." && project(alternate).headline == "Capture failed")
        alternate[22].facts?.codes["effect_scope"] = "bundle"
        alternate[22].facts?.codes["effect_status"] = "not_committed"
        let conflict = project(alternate)
        check(conflict.activity.published && !conflict.denialConfirmed && conflict.invalid && !conflict.warnings.isEmpty)
        alternate = capture
        alternate[22].facts?.codes["capture_check"] = "source_recheck"
        alternate[22].facts?.codes["domain"] = "shell-zsh"
        alternate[22].facts?.codes["discrepancy"] = "shell_observation"
        check(project(alternate).captureDifference == "Shell (Zsh) · The source could not be confirmed on recheck.")
        alternate[22].facts?.codes["capture_check"] = "prepared_capture_id"
        check(project(alternate).captureDifference?.contains("Shell observation differed") == true)
        alternate = capture
        alternate.remove(at: 21)
        check(project(alternate).stoppedPhase?.label == "Last recorded phase")
        alternate.removeAll { $0.facts?.codes["phase"] != nil }
        check(project(alternate).stoppedPhase == nil)
        alternate[alternate.count - 1].droppedEvents = 3
        check(project(alternate).limited && project(alternate).activity.savedMarkers == 0)
        let active = project(Array(capture.prefix(21)), active: true)
        check(active.headline == "Capture in progress" && active.nextStep == nil && active.stoppedPhase == nil)
        var cancelled = capture
        cancelled[22].facts?.codes["code"] = "cancelled"
        cancelled[23].exitCode = 130
        check(project(cancelled).headline == "Capture cancelled" && project(cancelled).stoppedPhase?.value == "Validation")

        let success = LogUXFixture.rebuild(false)
        let clean = project(success)
        check(clean.limited && clean.nextStep == nil && clean.activity.savedMarkers == 2)
        check(clean.executionLinks.compactMap(\.sequence) == [458])
        check(clean.changes.map(\.text) == ["1 package installed", "Change reported. File contents matched."])
        check(clean.changes[0].sources.compactMap(\.sequence) == [53] && clean.changes[0].moduleSources.compactMap(\.sequence) == [74])
        check(clean.changes[1].moduleSources.compactMap(\.sequence) == [137] && clean.changes[1].verification?.sequence == 375)
        var altered = success
        altered[458].evidence?[0].counts["verified_count"] = 156
        check(project(altered).invalid && project(altered).matched == nil)
        altered = success
        altered[458].evidence?[0].codes["status"] = "incomplete"
        altered[458].evidence?[0].codes["verdict"] = nil
        altered[460].verificationStatus = "incomplete"
        check(project(altered).matched == nil && project(altered).warnings.contains("Verification was interrupted or incomplete."))
        let failure = LogUXFixture.rebuild(true)
        let mixed = project(failure)
        check(mixed.areas.count == 3 && mixed.nextStep == "Review the two mismatches and run Check again.")
        check(mixed.changes.map(\.text) == ["4 packages installed", "2 apps reinstalled", "3 extensions installed",
            "1 repository cloned", "1 folder created"])
        check(mixed.executionLinks.compactMap(\.sequence) == [154, 155, 472])
        check(mixed.workspaceSummary.compactMap(\.sequence) == [42])
        let targets = mixed.areas.flatMap(\.explanations).flatMap(\.locations).compactMap(\.sequence)
        check(targets.sorted() == [103,116,147,149,150,151,287,288,389,390])
        let storeLinks = mixed.areas.first { $0.id == "app-store" }!.explanations
        check(storeLinks.count == 4 && storeLinks.allSatisfy { !$0.text.isEmpty && $0.locations.count == 1 })
        check(storeLinks.flatMap(\.locations).compactMap(\.sequence).sorted() == [103,116,287,288])
        let record = failure[472]
        check(LogEventQuery.title(record, operation: .restoreExecute) == "Configuration published · Rebuild failed")
        check(LogEventQuery.title(failure[103]).contains("Skipped · Manual installation required"))
        var noop = failure[55]
        noop.facts?.codes["outcome"] = "noop"
        check(LogEventQuery.title(noop).contains("No change"))
        var possible = record
        possible.facts?.flags = ["target_mutation_may_have_started": true]
        check(!LogEventQuery(focus: .changes).matches(possible, operation: .restoreExecute))
        check(project([failure[0], possible, failure[473]]).consequence.contains("Changes may have started."))
        var foreign = possible
        foreign.facts?.codes["effect_scope"] = "backup"
        foreign.facts?.flags = ["publication_occurred": true]
        check(!LogEventQuery(focus: .changes).matches(foreign, operation: .restoreExecute))
        let details = OperationLogPresentation.details(record)
        check(details.count == 134)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for (page, range) in [0..<40,40..<80,80..<120,120..<134].enumerated() {
            check(OperationLogDetailPage.range(count: details.count, page: page) == range)
            OperationLogDetailPage.copy(details, to: board)
            check(board.string(forType: .string) == details.joined(separator: "\n"))
        }

        var other = failure[147]
        other.sequence = 3005
        other.facts?.codes["domain"] = "shell-zsh"
        var second = other
        second.sequence = 3019
        second.facts?.codes["reason"] = "shell_preflight_target_changed"
        let independent = project([failure[0], other, second, failure[147]])
        check(independent.areas.count == 2 && independent.areas.first?.issues.count == 2)
        check(independent.areas.first?.explanations.count == 2)
        let only = project([failure[0], record, failure[473]])
        check(only.areas.count == 3 && only.areas.allSatisfy { $0.explanations.flatMap(\.locations).contains { $0.sequence == 472 } })
        var client = OperationLogRecord(.client, time: capture[0].time)
        client.client = .eventSkipped
        let same = project([capture[0], client, client])
        check(same.activity.timeline[1] != same.activity.timeline[2] && same.activity.timeline[1].label == "Client")
        let h1 = OperationLogHistory(id: UUID(), header: capture[0], finish: nil, incomplete: true)
        var header = OperationLogRecord(.header, time: capture[0].time.addingTimeInterval(0.125))
        header.storageID = UUID(); header.operation = .captureExecute
        let h2 = OperationLogHistory(id: UUID(), header: header, finish: nil, incomplete: true)
        let times = OperationLogHistoryList.timeLabels([h1,h2])
        check(times[h1.id] != times[h2.id] && OperationLogHistoryList.timeLabels([h1])[h1.id] != times[h1.id])

        for op in CoreOperation.allCases where op != .capabilities && op != .restoreExecute && op != .captureExecute {
            var header = capture[0]
            header.operation = op
            var result = success[458]
            result.sequence = 407; result.evidence = nil; result.facts = .init(flags: ["publication_occurred": false])
            var finish = success[460]
            finish.verificationStatus = nil; finish.detailStatus = nil
            func read() -> LogOverview { project([header, result, success[459], finish]) }
            check(read().changes.isEmpty && read().consequence.isEmpty && read().matched == nil && !read().headline.contains("Rebuild completed"))
            switch op {
            case .secureCheckCompare, .secureRestoreCompare:
                check(read().resultText == "The comparison result is unavailable in this log.")
                result.facts?.codes["decision"] = "all_match"
                check(read().resultText == "The compared SSH keys matched.")
                result.facts?.codes["decision"] = "conflict"
                check(read().areas.first?.summary.contains("conflict") == true)
            case .capturePrepare, .bundleInspect:
                result.evidence = [.init(codes: ["section": "summary"], counts: ["selected_items": 37])]
                check(read().resultText == "37 selected items")
                if op == .capturePrepare {
                    let limited = project([header, capture[19], result, success[459], finish])
                    check(limited.nextStep != nil && limited.resultText?.contains("Partial scan") == true)
                }
            case .restorePrepare:
                result.evidence = [.init(codes: ["section": "plan"], counts: ["planned_count": 8, "manual_count": 2]),
                    .init(codes: ["section": "readiness"], flags: ["ready": false])]
                check(read().resultText == "8 planned actions · 2 manual installations · Prerequisites were not met.")
            case .environmentCompare:
                result.evidence = [.init(codes: ["section": "comparison", "verdict": "differences_detected"],
                    counts: ["missing": 4, "unverified": 3, "differing": 1])]
                check(read().warnings.joined().contains("3 unverified") && read().warnings.joined().contains("4 missing"))
            default: check(read().headline.contains("completed"))
            }
        }
        print("PASS: v2.1 capture diagnosis, phase, publication controls, distinct owners, scope, grouped actions, 134 fields and operation matrix")
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("log-revision-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root)
        let ids = try [capture, failure, success].map { try LogUXFixture.write($0, to: root) }
        let model = OperationLogViewerModel(store: store, target: ids[1])
        defer { model.close() }
        await model.waitForReport()
        func find(_ query: LogEventQuery, _ expected: [Int]) async throws {
            var index = LogEventIndex(id: ids[1], generation: model.generation, query: query)
            try await index.extend(through: model.report, readPage: model.eventReader)
            let rows = try await index.page(0, report: model.report, readPage: model.eventReader)
            check(index.count == expected.count && rows.compactMap(\.record.sequence) == expected)
        }
        try await find(LogEventQuery(focus: .issues), [103,116,147,149,150,151,154,155,287,288,389,390,472])
        try await find(LogEventQuery(focus: .changes), [21,30,32,40,42,55,61,73,76,79,84,90,98,125,141,143,145,472])
        try await find(LogEventQuery(type: "Core failure"), [472])
        try await find(LogEventQuery(text: "#472", domain: "shell-zsh", type: "Core failure", focus: .changes), [472])
        try await find(LogEventQuery(text: "#472", domain: "macos-dock", type: "Core failure", focus: .changes), [])
        try await find(LogEventQuery(text: "bootstrap_failed", focus: .issues), [472])
        print("PASS: 474/461 events, 13 Problems, 18 Changes, single Core failure and intersecting filters")
        // Exercise keyboard routing before the last preview closes and AppKit relinquishes focus.
        try await renderChecks(store, failure: ids[1], success: ids[2], capture: ids[0])
        for (i, id) in ids.enumerated() {
            model.select(id)
            await model.waitForReport()
            let export = DiagnosticReportModel(id: id, store: store)
            await export.refresh()
            guard let snapshot = export.snapshot else { preconditionFailure("Missing report") }
            model.select(ids[(i + 1) % ids.count])
            await model.waitForReport()
            try await snapshotChecks(export, snapshot: snapshot, id: id, root: root)
        }
        print("PASS: preview, copy and save preserve all three report snapshots across operation changes")
    }

    @MainActor static func renderChecks(_ store: OperationLogStore, failure: UUID, success: UUID, capture: UUID? = nil, oneWindow: Bool = false, activeFixture: OperationLogSession? = nil) async throws {
        let daysOnly = activeFixture != nil
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        let model = OperationLogViewerModel(store: store, target: failure)
        let runtime = CoreRuntime(operationLogs: store)
        let window = OperationLogWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Operation Logs"; window.isReleasedWhenClosed = false
        let actions = OperationLogToolbar(window: window, model: model)
        let host = NSHostingView(rootView: OperationLogSheet(runtime: runtime, target: failure, model: model))
        window.contentView = host
        OperationLogWindowController.enforceMinimumSize(window)
        window.makeKeyAndOrderFront(nil)
        defer { withExtendedLifetime(actions) {}; model.close(); window.close() }

        func elements(_ view: AnyObject, depth: Int = 0) -> [AnyObject] {
            guard depth < 40 else { return [] }
            return [view] + axChildren(view).flatMap { elements($0 as AnyObject, depth: depth + 1) }
        }
        func buttons() -> [AnyObject] {
            elements(window.contentView!).filter { $0.accessibilityRole?() == .button || $0.accessibilityRole?() == .link }
        }
        func named(_ prefix: String) -> AnyObject? {
            buttons().first { ($0.accessibilityLabel?() ?? "").hasPrefix(prefix) }
        }
        func settle() async throws {
            try await Task.sleep(for: .milliseconds(90))
            window.contentView?.layoutSubtreeIfNeeded(); window.contentView?.displayIfNeeded()
        }
        func press(_ prefix: String) async throws {
            guard let button = named(prefix) else { preconditionFailure("Missing control: \(prefix)") }
            check(button.accessibilityPerformPress?() == true)
            try await settle()
        }
        func wait(_ prefix: String) async throws {
            for _ in 0..<40 {
                if named(prefix) != nil { return }
                try await settle()
            }
            preconditionFailure("Timed out waiting for \(prefix)")
        }
        func visible(_ labels: [String]) {
            let content = window.contentView!
            let frame = window.convertToScreen(content.convert(content.bounds, to: nil)).insetBy(dx: -1, dy: -1)
            let nodes = elements(content)
            for label in labels {
                let found = nodes.contains { element in
                    // SwiftUI AccessibilityNode and AppKit's selectable text have
                    // the same ObjC AX getter but different protocol conformances.
                    let selector = NSSelectorFromString("accessibilityValue")
                    let object = element as? NSObject
                    let raw = object?.responds(to: selector) == true ? object?.perform(selector)?.takeUnretainedValue() : nil
                    let value = (raw as? String) ?? (raw as? NSAttributedString)?.string ?? ""
                    let text = element.accessibilityLabel?() ?? ""
                    guard value.contains(label) || text.contains(label),
                          let rect = element.accessibilityFrame?() else { return false }
                    return rect.width > 0 && rect.height > 0 && frame.contains(rect)
                }
                if !found {
                    print("Missing visible field", label, frame)
                    try? render("Absent")
                }
                check(found)
            }
        }
        func render(_ name: String, surface: NSView? = nil) throws {
            guard let destination = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"] else { return }
            let view = surface ?? window.contentView!.superview ?? window.contentView!
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = URL(fileURLWithPath: destination).appendingPathComponent("Minimal-\(name).png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: url, options: .atomic)
        }
        func scrollers(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrollers)
        }
        func technicalScroll(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, let text = scroll.documentView as? NSTextView,
               text.accessibilityLabel() == "Operation event details" { return scroll }
            return view.subviews.lazy.compactMap(technicalScroll).first
        }
        func detailScroller() -> NSScrollView? {
            scrollers(host).max { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }
        }
        func chooseHistory(_ id: UUID) async throws {
            if let day = model.historyBrowser.day(of: id), !model.historyBrowser.expanded.contains(day) {
                let title = model.historyBrowser.days.first { $0.id == day }!.title
                try await press(title + ",")
            }
            guard let row = buttons().first(where: { $0.accessibilityIdentifier?() == id.uuidString }) else {
                preconditionFailure("Missing history row")
            }
            check(row.accessibilityPerformPress?() == true)
            check(model.selectedID == id)
            await model.waitForReport()
            try await settle()
        }
        await model.waitForReport()
        try await settle()
        let controls = window.toolbar!.items.compactMap { $0.view as? NSButton }
        check(controls.count == 2 && controls[0].title.isEmpty && controls[0].imagePosition == .imageOnly)
        check(controls[0].accessibilityLabel() == "Hide History" && controls[0].image != nil)
        check(window.title == "Operation Logs" && controls[1].title == "Report")
        let requestedSizes = [NSSize(width: 800, height: 480), NSSize(width: 800, height: 500),
                              NSSize(width: 940, height: 720)]
        let summarySizes = requestedSizes + [NSSize(width: 820, height: 720), NSSize(width: 885, height: 878),
                                            NSSize(width: 1170, height: 760)]
        check(controls.last?.accessibilityLabel() == "Diagnostic Report")
        func historyMenu() async throws {
            func historyButton(_ view: NSView) -> NSPopUpButton? {
                if let button = view as? NSPopUpButton, button.accessibilityLabel() == "History actions" { return button }
                return view.subviews.lazy.compactMap(historyButton).first
            }
            guard let button = historyButton(host), let menu = button.menu else {
                preconditionFailure("Missing History actions")
            }
            check(menu.items.map(\.title) == ["", "All Operations", "Capture", "Rebuild", "Check", "",
                "Failed Only", "", "Expand All", "Collapse All", "", "Refresh History", "", "Clear Logs"])
            let refresh = menu.indexOfItem(withTitle: "Refresh History")
            let clear = menu.indexOfItem(withTitle: "Clear Logs")
            check(menu.items[refresh].isEnabled && menu.items[clear].isEnabled && button.isEnabled)
            // Only inspect windows owned by this test process.
            var captured = false
            let captureMenu: @MainActor @Sendable () -> Void = {
                if let destination = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"],
                   let panel = NSApp.windows.first(where: { $0 !== window && $0.isVisible &&
                       String(describing: type(of: $0)).contains("Menu") }), let frame = panel.contentView?.superview,
                   let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds),
                   let context = NSGraphicsContext(bitmapImageRep: bitmap) {
                    // Material-backed menu windows draw their background in a
                    // separate layer. Render the live menu on an opaque surface.
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    NSColor.windowBackgroundColor.setFill()
                    frame.bounds.fill()
                    frame.displayIgnoringOpacity(frame.bounds, in: context)
                    NSGraphicsContext.restoreGraphicsState()
                    let out = URL(fileURLWithPath: destination).appendingPathComponent("Minimal-Menu-Native.png")
                    if let data = bitmap.representation(using: .png, properties: [:]) {
                        do { try data.write(to: out, options: .atomic); captured = true }
                        catch { print("Menu capture failed") }
                    }
                }
                menu.cancelTracking()
            }
            let capture = Timer(timeInterval: 0.35, repeats: false) { _ in
                MainActor.assumeIsolated { captureMenu() }
            }
            RunLoop.main.add(capture, forMode: .common)
            print("Checking native History menu")
            button.performClick(nil)
            try await Task.sleep(for: .milliseconds(500))
            if ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"] != nil { print("Menu window captured", captured) }
            let generation = model.generation
            let previousCount = model.history.count
            let previousFilter = model.historyBrowser.filter
            menu.performActionForItem(at: refresh)
            try await settle()
            check(model.generation == generation)
            menu.performActionForItem(at: clear)
            try await Task.sleep(for: .milliseconds(350))
            guard let alert = window.attachedSheet else { preconditionFailure("Missing clear confirmation") }
            alert.cancelOperation(nil)
            try await Task.sleep(for: .milliseconds(450))
            check(window.attachedSheet == nil && model.generation == generation && model.history.count == previousCount)
            check(model.historyBrowser.filter == previousFilter && previousCount == (daysOnly ? 100 : 3))
            check(model.selectedID == model.report.activity.header?.storageID)
            if let active = activeFixture {
                check(previousFilter == LogHistoryFilter(kind: .capture, failedOnly: true))
                check(try await store.page(active.id).active)
                menu.performActionForItem(at: clear)
                try await Task.sleep(for: .milliseconds(350))
                guard let confirmation = window.attachedSheet?.contentView,
                      let action = elements(confirmation).first(where: {
                          $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() ?? "") == "Clear Logs"
                      }) else { preconditionFailure("Missing destructive history action") }
                // AppKit alert buttons can be accessibility proxies. Dispatch the
                // click only to this fixture's sheet, at the confirmed AX frame.
                guard let sheet = confirmation.window, sheet === window.attachedSheet else {
                    preconditionFailure("Missing confirmation sheet")
                }
                // A background click may only activate the fixture. Make its sheet
                // key before measuring the button, as for the keyboard checks.
                if !sheet.isKeyWindow {
                    NSApp.activate(ignoringOtherApps: true)
                    sheet.makeKeyAndOrderFront(nil)
                }
                for _ in 0..<20 where !sheet.isKeyWindow || action.isAccessibilityEnabled?() != true {
                    try await settle()
                }
                check(window.attachedSheet === sheet)
                check(sheet.isKeyWindow)
                check(action.isAccessibilityEnabled?() == true)
                guard let frame = action.accessibilityFrame?(), !frame.isEmpty else {
                    preconditionFailure("Missing confirmation frame")
                }
                let rect = sheet.convertFromScreen(frame)
                let point = NSPoint(x: rect.midX, y: rect.midY)
                check(confirmation.bounds.contains(confirmation.convert(point, from: nil)))
                func click(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: sheet.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                NSApp.postEvent(click(.leftMouseUp), atStart: true)
                sheet.sendEvent(click(.leftMouseDown))
                for _ in 0..<50 where window.attachedSheet != nil || model.clearing || model.history.count > 1 {
                    try await settle()
                }
                check(window.attachedSheet == nil && !model.historyFailed && !model.clearing)
                check(model.history.map(\.id) == [active.id] && model.selectedID == nil && !model.canReport)
                check(try await store.page(active.id).active)
                print("PASS: filtered cancellation and confirmed inactive clearing preserve the active lock")
            }
        }
        if oneWindow, let capture {
            func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) async throws {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
                if flags.contains(.command) {
                    if !window.isKeyWindow {
                        NSApp.activate(ignoringOtherApps: true)
                        window.makeKeyAndOrderFront(nil)
                    }
                    for _ in 0..<20 where !window.isKeyWindow { try await settle() }
                    check(window.isKeyWindow && window.performKeyEquivalent(with: event))
                } else {
                    window.sendEvent(event)
                }
                try await settle()
            }
            if !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                for _ in 0..<20 where !window.isKeyWindow { try await settle() }
            }
            precondition(window.isKeyWindow, "Native keyboard checks require an active AppKit window")
            check(controls[0].accessibilityLabel() == "Hide History")
            func resize(_ width: CGFloat, _ height: CGFloat = 500) async throws {
                let hidden = model.layout.hidden
                window.setContentSize(NSSize(width: width, height: height))
                try await settle()
                check(model.layout.hidden == hidden)
                check(controls[0].accessibilityLabel() == (hidden ? "Show History" : "Hide History"))
                check(window.contentLayoutRect.width == width && window.attachedSheet == nil)
            }
            let original = model.generation
            if daysOnly {
                let browser = model.historyBrowser
                func menuButton(_ view: NSView) -> NSPopUpButton? {
                    if let button = view as? NSPopUpButton, button.accessibilityLabel() == "History actions" { return button }
                    return view.subviews.lazy.compactMap(menuButton).first
                }
                var menu: NSMenu { menuButton(host)!.menu! }
                func command(_ title: String) async throws {
                    let index = menu.indexOfItem(withTitle: title)
                    check(index >= 0 && menu.items[index].isEnabled)
                    menu.performActionForItem(at: index)
                    try await settle()
                }
                for _ in 0..<20 where model.history.first(where: { $0.id == failure })?.needsInspection == true {
                    try await settle()
                }
                let selectedDay = browser.day(of: failure)!
                let group = browser.days.first { $0.id == selectedDay }!
                let title = group.title + ","
                check(browser.expanded == [selectedDay] && browser.countText == "100 operations")
                check(browser.days.map { $0.rows.count } == [12, 5, 13, 10, 10, 11, 17, 22])
                check(group.failures == 1 && group.rows.count == 5 && group.pending == 0)
                check(menu.item(withTitle: "All Operations")?.state == .on && menu.item(withTitle: "Failed Only")?.state == .off)
                check(named("Reset history filters") == nil)
                try await resize(1024, 632)
                try render("Days")
                check(buttons().contains { ($0.accessibilityLabel?() ?? "").contains("SSH Key Selection") })
                check(buttons().contains { ($0.accessibilityLabel?() ?? "").contains("Integrity unknown") })
                check(buttons().contains { ($0.accessibilityLabel?() ?? "").contains("Incomplete log") })
                window.appearance = NSAppearance(named: .darkAqua)
                try await resize(800)
                try render("Days-Dark")
                window.appearance = NSAppearance(named: .aqua)
                // The selected row can scroll its day header out of view. Bring
                // the header into the viewport before clicking it for keyboard focus.
                let dayAnchor = LogHistoryAnchor.day(selectedDay)
                guard let history = scrollers(host).min(by: { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }),
                      let dayFrame = browser.frames[dayAnchor] else {
                    preconditionFailure("Missing selected day before History keyboard navigation")
                }
                let clip = history.contentView
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, clip.bounds.minY + dayFrame.minY)))
                history.reflectScrolledClipView(clip)
                func visibleHeader() -> Bool {
                    guard let header = browser.frames[dayAnchor] else { return false }
                    return header.minY >= -1 && header.maxY <= clip.bounds.height + 1
                }
                try await waitForLayout(in: host, until: visibleHeader)
                guard visibleHeader(), let frame = named(title)?.accessibilityFrame?(), !frame.isEmpty else {
                    preconditionFailure("The day header must be visible before testing its keyboard actions")
                }
                let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
                precondition(clip.bounds.contains(clip.convert(point, from: nil)), "Click must land in the History viewport")
                for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                    window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!)
                }
                try await settle()
                check(browser.expanded.isEmpty && model.generation == original && model.canReport)
                check((named(title)?.accessibilityLabel?() ?? "").contains("contains current operation"))
                try await key(124, "\u{f703}")
                precondition(browser.expanded == [selectedDay], "Right Arrow must expand the focused day; header \(String(describing: browser.frames[dayAnchor])), viewport \(clip.bounds), responder \(String(describing: window.firstResponder.map { type(of: $0) }))")
                try await key(123, "\u{f702}")
                check(browser.expanded.isEmpty)
                try await key(36, "\r")
                check(browser.expanded == [selectedDay])
                try await key(49, " ")
                check(browser.expanded.isEmpty)
                let nextDay = browser.days[browser.days.firstIndex { $0.id == selectedDay }! + 1].id
                try await key(125, "\u{f701}")
                try await key(124, "\u{f703}")
                check(browser.expanded == [nextDay] && model.generation == original && model.canReport)
                try await key(123, "\u{f702}")
                check(browser.expanded.isEmpty)
                try await command("Expand All")
                check(browser.visible.count == 100)
                try await command("Collapse All")
                check(browser.visible.isEmpty && browser.count == 100)
                await model.refreshHistory(); try await settle()
                check(browser.expanded.isEmpty && model.generation == original)
                try await press(title)
                try await resize(885, 878)
                try await press("All events")
                try await wait("#1,")
                model.reading.visit.events.query.focus = .issues
                try await wait("#472,")
                try await press("#472,")
                for _ in 0..<3 { try await press("Next detail page") }
                visible(["Details 121–134 of 134", "1–13 of 13 events"])
                guard let right = detailScroller(), let document = right.documentView else {
                    preconditionFailure("Missing Problems scroll view")
                }
                let bottom = document.bounds.height - right.contentView.bounds.height
                check(bottom > 0)
                let beforeScroll = model.reading.visit.events.anchor
                right.contentView.scroll(to: NSPoint(x: 0, y: bottom))
                right.reflectScrolledClipView(right.contentView)
                try await waitForLayout(in: host) {
                    model.reading.visit.events.anchor != beforeScroll && abs(right.contentView.bounds.minY - bottom) <= 1
                }
                let offset = right.contentView.bounds.minY
                guard let eventAnchor = model.reading.visit.events.anchor, eventAnchor != beforeScroll else {
                    preconditionFailure("No fresh Problems anchor after scrolling to \(bottom), actual offset \(offset)")
                }
                precondition(offset > 0 && abs(offset - bottom) <= 1, "Expected Problems bottom \(bottom), got \(offset)")
                func checkRestoration(_ position: LogVisit.Events.Anchor, offset: CGFloat) async throws {
                    try await waitForLayout(in: host) {
                        guard let clip = detailScroller()?.contentView else { return false }
                        return model.report.activity.header?.storageID == failure
                            && model.reading.visit.events.anchor == position && abs(clip.bounds.minY - offset) <= 1
                    }
                    let operationID = model.report.activity.header?.storageID
                    let actual = model.reading.visit.events.anchor
                    let actualOffset = detailScroller()?.contentView.bounds.minY
                    precondition(operationID == failure, "Expected Problems for \(failure), got \(String(describing: operationID))")
                    precondition(actual == position, "Problems anchor for \(failure) expected ordinal \(position.ordinal), inset \(position.inset), got \(String(describing: actual)); offset \(String(describing: actualOffset)) expected \(offset)")
                    precondition(actualOffset.map { abs($0 - offset) <= 1 } == true,
                                 "Problems offset for \(failure), ordinal \(position.ordinal), inset \(position.inset): expected \(offset), got \(String(describing: actualOffset))")
                }
                check(LogOverview(report: model.report, active: false).matched == "153 of 155 requirements matched. Two mismatches.")
                try await press(title)
                try await command("Capture")
                check(browser.hidden(failure) && menu.item(withTitle: "Capture")?.state == .on)
                try await command("Failed Only")
                check(menu.item(withTitle: "Failed Only")?.state == .on)
                check(browser.days.allSatisfy { $0.rows.count == $0.failures })
                check(browser.visible.allSatisfy { $0 != failure })
                visible(["Current operation hidden by filter", "Details 121–134 of 134"])
                check(abs(right.contentView.bounds.minY - offset) <= 1 && model.generation == original)
                try render("Hidden-Selection")
                controls[1].performClick(nil)
                try await settle()
                check(model.diagnosticRequest?.id == failure)
                model.diagnosticRequest = nil
                try await Task.sleep(for: .milliseconds(430))
                try await command("Check")
                visible(["No matching operations", "Current operation hidden by filter"])
                try await command("All Operations")
                check(browser.filter.failedOnly && browser.filter.kind == .all)
                if browser.partial {
                    try await press("Check more results")
                    for _ in 0..<30 where browser.partial { try await settle() }
                }
                check(!browser.partial && browser.count == 6)
                try await command("Rebuild")
                check(browser.countText == "2 of 100" && browser.day(of: failure) != nil)
                try render("Failed-Only")
                try await press("Reset history filters")
                check(browser.expanded.isEmpty && model.selectedID == failure)
                try await chooseHistory(success)
                check(model.report.activity.count == 461 && model.reading.visit.events.query == LogEventQuery())
                check(LogOverview(report: model.report, active: false).matched == "155 of 155 requirements matched.")
                try await chooseHistory(failure)
                try await wait("#472,")
                try await checkRestoration(eventAnchor, offset: offset)
                guard let list = detailScroller() else { preconditionFailure("Missing restored Problems list") }
                list.contentView.scroll(to: NSPoint(x: 0, y: offset / 2))
                list.reflectScrolledClipView(list.contentView)
                try await waitForLayout(in: host) {
                    model.reading.visit.events.anchor != eventAnchor && abs(list.contentView.bounds.minY - offset / 2) <= 1
                }
                let middle = list.contentView.bounds.minY
                check(middle > 0 && middle < offset)
                guard let middleAnchor = model.reading.visit.events.anchor, middleAnchor != eventAnchor, middleAnchor.inset > 0 else {
                    preconditionFailure("Expected fresh intra-row anchor for Problems at \(middle), got \(String(describing: model.reading.visit.events.anchor))")
                }
                try await chooseHistory(success)
                try await chooseHistory(failure)
                try await wait("#472,")
                try await checkRestoration(middleAnchor, offset: middle)
                print("PASS: restored Problems position at the bottom and within a row after A-B-A")
                visible(["Details 121–134 of 134", "1–13 of 13 events"])
                check(model.reading.visit.events.details[472] == 3 && model.reading.visit.events.query.focus == .issues)
                let board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                let lines = OperationLogPresentation.details(try await store.read(failure).records[472])
                OperationLogDetailPage.copy(lines, to: board)
                check(lines.count == 134 && board.string(forType: .string) == lines.joined(separator: "\n"))
                model.reading.visit.events.query.text = "bootstrap_failed"
                try await settle()
                try await wait("#472,")
                visible(["1 event"])
                check(model.reading.visit.events.details.isEmpty)
                try await press("#472,")
                for _ in 0..<3 { try await press("Next detail page") }
                try await command("Rebuild")
                let expanded = browser.expanded
                let before = model.generation
                controls[0].performClick(nil)
                try await settle()
                try await resize(800, 480)
                try await resize(940, 720)
                check(model.layout.hidden && browser.expanded == expanded && browser.filter.kind == .rebuild)
                controls[0].performClick(nil)
                try await resize(800, 480)
                check(!model.layout.hidden && browser.filter.kind == .rebuild)
                try await press(title)
                check(!browser.expanded.contains(selectedDay) && model.selectedID == failure && model.canReport)
                try render("Days-Minimum")
                check(model.generation == before && model.reading.visit.events.details[472] == 3)
                try await resize(885, 878)
                try await chooseHistory(success)
                try await chooseHistory(failure)
                try await wait("#472,")
                visible(["Details 121–134 of 134", "1 event"])
                check(model.reading.visit.events.query.text == "bootstrap_failed")
                try await command("Capture")
                check(browser.filter.kind == .capture && browser.hidden(success))
                model.route(success)
                await model.waitForReport(); try await settle()
                check(browser.filter == LogHistoryFilter() && browser.visible.contains(success))
                check(model.selectedID == success && model.report.activity.count == 461)
                try await command("Capture")
                try await command("Failed Only")
                try await historyMenu()
                print("PASS: native calendar headers, filters, keyboard, 100 operations, View Log and #472 with Report and Copy Details")
                return
            }
            for size in requestedSizes + requestedSizes.reversed() {
                try await resize(size.width, size.height)
                check(model.generation == original && scrollers(host).count == 2 && !model.layout.hidden)
            }
            try await key(48, "\t")
            try await key(48, "\t", .shift)
            check(model.generation == original)
            model.historyBrowser.setAll(true)
            try await settle()
            try await chooseHistory(failure)
            check(model.generation == original)
            try await key(126, "\u{f700}")
            check(model.selectedID == success)
            await model.waitForReport()
            try await key(125, "\u{f701}")
            check(model.selectedID == failure)
            await model.waitForReport()
            try await resize(800, 480)
            try render("Minimum")
            try await key(125, "\u{f701}")
            check(model.selectedID == capture && !model.layout.hidden)
            await model.waitForReport()
            try await key(36, "\r")
            check(model.selectedID == capture && !model.layout.hidden)
            try await settle()
            visible(["Capture failed", "Scan again and review your selection."])
            try await key(3, "f", .command)
            try await wait("Back to Summary")
            guard let editor = window.firstResponder as? NSTextView else { preconditionFailure("Missing Capture search") }
            editor.insertText("#22", replacementRange: NSRange(location: 0, length: 0))
            try await wait("#22,")
            try await key(123, "\u{f702}")
            check(model.selectedID == capture && named("#21,") == nil)
            let longQuery = String(repeating: "stale_prepared_capture", count: 16)
            editor.insertText(longQuery, replacementRange: NSRange(location: 0, length: 3))
            try await settle()
            check(model.reading.visit.events.query.text == longQuery && controls[1].isEnabled)
            visible(["Search all saved events", "Back to Summary", "Reset"])
            try await key(53, "\u{1b}")
            check(model.selectedID == capture && model.reading.visit.events.query.text.isEmpty && !model.layout.hidden)
            try await press("Back to Summary")
            try await resize(885, 878)
            check(!model.layout.hidden && controls[1].isEnabled)
            try await chooseHistory(failure)
            try await press("VS Code Settings")
            try await press("Details")
            try await press("Timeline")
            try await press("What changed")
            try await chooseHistory(success)
            visible(["Rebuild completed", "155 of 155 requirements matched."])
            check(!model.reading.visit.all && model.reading.visit.summary.open.isEmpty)
            check(named("Show event #147 ") == nil && named("Show event #53 ") == nil)
            try await chooseHistory(failure)
            check(named("Show event #147 ") != nil && model.reading.visit.summary.timeline)
            check(model.reading.visit.summary.details && model.reading.visit.summary.changes)
            try await press("Timeline")
            try await press("Show event #472 ")
            try await wait("#472,")
            for _ in 0..<3 { try await press("Next detail page") }
            visible(["Details 121–134 of 134"])
            let position = model.reading.visit.events
            check(position.number == 7 && position.details[472] == 3 && position.target?.sequence == 472)
            try await chooseHistory(success)
            check(model.report.activity.count == 461 && named("Copy Details") == nil)
            controls[1].performClick(nil)
            try await settle()
            check(model.diagnosticRequest?.id == success)
            model.diagnosticRequest = nil
            try await Task.sleep(for: .milliseconds(450))
            try await chooseHistory(failure)
            try await wait("#472,")
            try await settle()
            check(model.reading.visit.events.number == 7 && model.reading.visit.events.details[472] == 3)
            visible(["Details 121–134 of 134", "Configuration published · Rebuild failed", "449–474 of 474 events"])
            check(named("Copy Details") != nil)
            try render("Returned-472")
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let records = try await store.read(failure).records
            let lines = OperationLogPresentation.details(records[472])
            OperationLogDetailPage.copy(lines, to: board)
            check(lines.count == 134 && board.string(forType: .string) == lines.joined(separator: "\n"))
            let serial = model.generation
            controls[0].performClick(nil)
            try await settle()
            visible(["Details 121–134 of 134"])
            check(serial == model.generation && model.layout.hidden)
            try render("Hidden")
            try await resize(800, 480)
            try await resize(940, 720)
            check(model.layout.hidden && model.reading.visit.events.details[472] == 3)
            controls[0].performClick(nil)
            try await resize(800)
            try await press("Back to Summary")
            check(named("Show event #147 ") != nil)
            try await press("All events")
            try await wait("#1,")
            model.reading.visit.events.query.focus = .issues
            try await settle()
            try await wait("#147,")
            visible(["1–13 of 13 events"])
            model.reading.visit.events.query.text = "bootstrap_failed"
            model.reading.visit.events.query.type = "Core failure"
            model.reading.visit.events.query.domain = "shell-zsh"
            await model.refreshHistory()
            try await wait("#472,")
            try await press("#472,")
            let query = model.reading.visit.events.query
            try await chooseHistory(success)
            check(model.reading.visit.events.query == LogEventQuery() && !model.reading.visit.all)
            try await chooseHistory(failure)
            try await wait("#472,")
            check(model.reading.visit.events.query == query && query.focus == .issues)
            check(named("Copy Details") != nil && named("#147,") == nil)
            visible(["1 event", "Details 1–40 of 134"])
            try render("Problems")
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for size in requestedSizes {
                    try await resize(size.width, size.height)
                    check(model.selectedID == failure && model.reading.visit.events.query == query)
                    check(!model.layout.hidden && controls.allSatisfy { $0.isEnabled && !$0.isHidden })
                    visible(["Back to Summary", "All events", "Search all saved events", "Area", "Kind", "Filter",
                             "Reset", "1 event", "Previous detail page", "Next detail page", "Copy Details"])
                    check(model.reading.visit.events.details[472] == 0)
                    guard let scroll = technicalScroll(host), let text = scroll.documentView as? NSTextView else {
                        preconditionFailure("Missing technical details text view")
                    }
                    check(!text.isEditable && text.isSelectable && !scroll.hasHorizontalScroller)
                    check(text.bounds.width > 0 && text.bounds.width <= scroll.contentView.bounds.width + 1)
                    if size.height == 480 { try render(dark ? "Problems-Minimum-Dark" : "Problems-Minimum") }
                }
            }
            window.appearance = NSAppearance(named: .aqua)
            try await press("Back to Summary")
            print("PASS: A-B-A, filters, selected Report and keyboard navigation")
            try await chooseHistory(capture)
            check(!model.reading.visit.all && model.report.activity.count == 24)
            try await resize(885, 730)
            try await historyMenu()
            print("PASS: native History keys, dual scrolling, minimum width, Escape, Return, #22, restored #472 with page 121–134, report isolation and all filters")
            return
        }
        if let capture {
            model.select(capture)
            await model.waitForReport()
            try await settle()
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for size in summarySizes {
                    window.setContentSize(size)
                    try await settle()
                    if size.width == 800 { try render(dark ? "Capture-Dark" : "Capture") }
                    visible(["Capture failed", "The previous scan was out of date.", "Stopped during", "Validation",
                             "Bundle", "Not published", "Next step", "Scan again and review your selection.",
                             "Legacy log · Integrity unknown", "Details", "All events"])
                    check(named("Other findings") == nil && named("What changed") == nil && named("Show event #22 ") == nil)
                    check(scrollers(host).count == 2 && !model.layout.hidden && controls[1].isEnabled)
                }
            }
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(NSSize(width: 820, height: 720))
            try await press("Details")
            try render("Details")
            visible(["stale_prepared_capture", "Unknown", "The specific difference was not recorded."])
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for size in requestedSizes {
                    window.setContentSize(size)
                    try await settle()
                    check(model.reading.visit.summary.details && !model.layout.hidden && controls[1].isEnabled)
                    check(named("Show event #22 ") != nil && model.report.activity.published == false)
                    visible(["Capture failed", "All events"])
                }
            }
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(NSSize(width: 820, height: 720))
            try await settle()
            try await press("Show event #22 ")
            try await wait("#22,")
            try await settle()
            check(named("Copy Details") != nil)
            try render("Capture-Event")
            try await press("Back to Summary")
            check(named("Show event #22 ") != nil && model.selectedID == capture)
            model.select(failure)
            await model.waitForReport()
            try await settle()
        }
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for size in summarySizes {
                window.setContentSize(size)
                try await settle()
                let labels = ["VS Code Settings", "Shell (Zsh)", "App Store", "What changed", "Details", "All events"]
                let frames = labels.compactMap { named($0)?.accessibilityFrame?() }
                if frames.count != labels.count {
                    print("Missing controls", labels.filter { named($0) == nil }, buttons().map { $0.accessibilityLabel?() ?? "-" })
                    try render("Check")
                }
                check(frames.count == labels.count && frames.allSatisfy { $0.width > 0 && $0.height > 0 })
                let bounds = window.convertToScreen(host.convert(host.bounds, to: nil))
                for (i, frame) in frames.enumerated() {
                    check(bounds.insetBy(dx: -1, dy: -1).contains(frame))
                    check(!frames.prefix(i).contains { $0.intersects(frame) })
                }
                check(scrollers(host).count == 2 && !model.layout.hidden && controls[1].isEnabled)
                if size.width == 885 { try render(dark ? "Tall-Dark" : "Tall") }
                if size.width == 1170 && !dark { try render("Wide") }
                if size.width == 800 {
                    try render(dark ? "Failure-Dark" : "Failure")
                    visible(["Rebuild failed", "Configuration published. Some changes were applied.",
                             "153 of 155 requirements matched. Two mismatches.", "Review the two mismatches and run Check again.",
                             "VS Code Settings", "Shell (Zsh)", "App Store", "Incomplete log"])
                }
            }
        }
        window.setContentSize(NSSize(width: 820, height: 720))
        let size = window.frame.size
        try await press("VS Code Settings")
        try await press("Show event #147 ")
        try await wait("#147,")
        check(named("Back to Summary") != nil && named("Copy Details") != nil)
        try await press("Back to Summary")
        check(named("Show event #147 ") != nil && window.frame.size == size)
        try await press("Details")
        if capture != nil {
            try await press("Shell (Zsh)")
            try await press("App Store")
            try await press("What changed")
            check(buttons().filter { ($0.accessibilityLabel?() ?? "").hasPrefix("Show event #472 ") }.count == 1)
            check(named("Show event #42 ") != nil && named("Show event #154 ") != nil && named("Show event #155 ") != nil)
            try render("Expanded")
            guard let scroll = detailScroller(), let document = scroll.documentView else {
                preconditionFailure("Missing Summary scroll view")
            }
            let distance = document.bounds.height - scroll.contentView.bounds.height
            check(distance > 0)
            func move(_ fraction: CGFloat) async throws {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: distance * fraction))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await settle()
            }
            try await move(0.5)
            try render("Actions")
            try await move(1)
            try render("Execution")
            let offset = scroll.contentView.bounds.minY
            check(offset > 0)
            try await press("Show event #472 ")
            try await wait("#472,")
            check(named("Copy Details") != nil)
            try await press("Back to Summary")
            check(named("Show event #147 ") != nil && named("Show event #42 ") != nil)
            check(detailScroller() === scroll && abs(scroll.contentView.bounds.minY - offset) <= 1)
            try await move(0)
        }
        try await press("Timeline")
        check(named("Show event #472 ") != nil)
        let find = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "f", charactersIgnoringModifiers: "f",
            isARepeat: false, keyCode: 3)!
        // Plain activate() is cooperative and can leave a standalone test
        // process inactive. The shortcut intentionally requires a real key window.
        func prepareFindWindow() async throws {
            try await waitForLayout(in: host) { window.attachedSheet == nil && model.diagnosticRequest == nil }
            if !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            try await waitForLayout(in: host) { window.isKeyWindow && window.attachedSheet == nil }
            precondition(window.isKeyWindow && window.attachedSheet == nil && window.viewer === model && model.diagnosticRequest == nil,
                         "Find requires the key log window after the Report sheet has closed")
        }
        try await prepareFindWindow()
        check(window.performKeyEquivalent(with: find))
        try await wait("Back to Summary")
        try await settle()
        guard let editor = window.firstResponder as? NSTextView else { preconditionFailure("Find did not focus Search") }
        editor.insertText("#389", replacementRange: NSRange(location: 0, length: 0))
        try await wait("#389,")
        try await press("#389,")
        try await waitForLayout(in: host) { named("Copy Details") != nil && named("#147,") == nil }
        check(named("Copy Details") != nil && named("#147,") == nil)
        try render("Filtered")
        try await press("Back to Summary")
        check(named("Show event #147 ") != nil)
        controls[1].performClick(nil)
        try await settle()
        check(model.diagnosticRequest?.id == failure)
        model.diagnosticRequest = nil
        try await Task.sleep(for: .milliseconds(400))
        let originalSize = window.frame.size
        let generation = model.generation
        check(controls[0].accessibilityLabel() == "Hide History")
        controls[0].performClick(nil)
        try await settle()
        check(model.layout.hidden && model.selectedID == failure && named("Show event #147 ") != nil)
        check(window.frame.size == originalSize && model.generation == generation && scrollers(host).count == 1)
        check(controls[0].accessibilityLabel() == "Show History")
        window.setContentSize(NSSize(width: 800, height: 480))
        try await settle()
        check(controls[0].accessibilityLabel() == "Show History" && model.layout.hidden)
        controls[0].performClick(nil)
        try await settle()
        check(!model.layout.hidden && model.selectedID == failure && window.attachedSheet == nil)
        check(controls[0].accessibilityLabel() == "Hide History" && controls[1].isEnabled)
        check(named("Show event #147 ") != nil)
        try render("History")
        let oldFind = model.findRequest
        try await prepareFindWindow()
        check(window.performKeyEquivalent(with: find))
        try await wait("Back to Summary")
        check(model.findRequest != oldFind && !model.layout.hidden && controls[1].isEnabled)
        try await press("Back to Summary")
        controls[0].performClick(nil)
        try await settle()
        check(model.layout.hidden && model.generation == generation && named("Show event #147 ") != nil)
        window.setContentSize(NSSize(width: 820, height: 720))
        try await settle()
        check(model.layout.hidden && scrollers(host).count == 1)
        controls[0].performClick(nil)
        try await settle()
        check(!model.layout.hidden && scrollers(host).count == 2 && model.generation == generation)
        try await chooseHistory(success)
        await model.waitForReport()
        try await Task.sleep(for: .milliseconds(400))
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: 800, height: 500))
        try await settle()
        check(named("Show event #147 ") == nil && named("VS Code Settings") == nil && named("All events") != nil)
        visible(["Rebuild completed", "Changes confirmed in Homebrew and VS Code Settings.",
                 "155 of 155 requirements matched.", "Incomplete log"])
        try render("Success-Summary")
        try await press("What changed")
        try render("Success")
        check(named("Show event #53 ") != nil && named("Show event #137 ") != nil)
        if capture != nil {
            model.select(failure)
            await model.waitForReport()
            try await settle()
            try await press("All events")
            try await wait("#1,")
            try await press("Latest")
            try await wait("#472,")
            try await press("#472,")
            check(named("Copy Details") != nil)
            try await press("First")
            try await wait("#1,")
            check(named("#472,") == nil)
            try await press("Back to Summary")
            check(named("Show event #147 ") != nil)
            // Exercise the same list, with its filter set without menu tracking.
            model.reading.visit.events = LogVisit.Events(active: false, filter: .changes)
            model.reading.visit.all = true
            try await settle()
            model.findRequest = UUID()
            window.setContentSize(NSSize(width: 820, height: 720))
            try await wait("#472,")
            try await settle()
            check(named("#147,") == nil && named("#32,") != nil)
            guard let field = window.firstResponder as? NSTextView else { preconditionFailure("Missing search field") }
            field.insertText("#472", replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(350))
            try await wait("#472,")
            try await press("#472,")
            check(named("#32,") == nil && named("Copy Details") != nil)
            visible(["Configuration published · Rebuild failed", "Details 1–40 of 134"])
            try render("Changes-472")
            for range in ["41–80", "81–120", "121–134"] {
                try await press("Next detail page")
                visible(["Details " + range + " of 134"])
                check(named("Copy Details") != nil)
            }
            for _ in 0..<3 { try await press("Previous detail page") }
            visible(["Details 1–40 of 134"])
            print("PASS: early and latest page, Summary return, Changes #472 and all detail pages in AppKit")

            // A separate replay keeps the original event, report and detail-page fixtures intact.
            var replay = summaryModuleRows()
            let replayID = UUID()
            replay[0].storageID = replayID
            replay[0].operationID = replayID
            check(try LogUXFixture.write(replay, to: store.directory) == replayID)
            await model.refreshHistory()
            model.route(replayID)
            await model.waitForReport()
            try await settle()
            window.setContentSize(NSSize(width: 940, height: 720))
            try await settle()
            check(model.canReport && model.report.activity.header?.storageID == replayID)
            for title in ["Shell (Zsh)", "App Store", "VS Code Settings"] { try await press(title) }
            let areas = LogOverview(report: model.report, active: false).areas
            check(areas.count == 3 && buttons().filter {
                ($0.accessibilityLabel?() ?? "").hasPrefix("Show event #472 ")
            }.count == 3)
            var visited: [Int] = []
            for area in areas {
                for (index, line) in area.explanations.enumerated() {
                    for point in line.locations {
                        let number = point.sequence!
                        let key = "log-issue-\(area.id)-\(index)-\(point.ordinal)"
                        let matches = buttons().filter { $0.accessibilityIdentifier?() == key }
                        check(matches.count == 1 && matches[0].accessibilityLabel?() == "Show event #\(number) in All events")
                        check(matches[0].accessibilityPerformPress?() == true)
                        try await wait("#\(number),")
                        check(model.selectedID == replayID && model.reading.visit.events.target == point)
                        check(model.reading.visit.returnTo == key && named("Copy Details") != nil)
                        try await press("Back to Summary")
                        check(model.reading.visit.summary.open.contains(area.id))
                        visited.append(number)
                    }
                }
            }
            check(visited.sorted() == [103,116,147,149,150,151,287,288,389,390,472,472,472])
            print("PASS: all 13 Summary links, including three independently reachable #472 module replays")

            var conflict = LogUXFixture.capture()
            let conflictID = UUID()
            conflict[0].storageID = conflictID
            conflict[0].operationID = conflictID
            conflict[22].facts?.flags["publication_occurred"] = true
            conflict[22].facts?.codes["effect_scope"] = "bundle"
            conflict[22].facts?.codes["effect_status"] = "not_committed"
            check(try LogUXFixture.write(conflict, to: store.directory) == conflictID)
            await model.refreshHistory()
            model.route(conflictID)
            await model.waitForReport()
            try await settle()
            check(model.selectedID == conflictID && model.report.activity.published && model.report.activity.denied)
            visible(["Bundle", "Publication not confirmed", "Publication evidence conflicts. Check the destination."])
            print("PASS: conflicting Capture evidence leaves Bundle publication unconfirmed in Summary")
        }
        print("PASS: native toolbar, AX actions, summary, disclosure return, Cmd-F, selected report, history and light/dark geometry at six sizes")
    }

    @MainActor static func fullHistoryReportChecks() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/macseed-report-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root)
        let request = CoreRequest(.environmentCompareBundle(path: "/private/fixture"))
        let session = store.begin(request, coreVersion: nil)
        for sequence in 1...1600 {
            let type = sequence == 1 ? "started" : sequence == 700 ? "diagnostic_record" : "verification_record"
            session.receive(try event(sequence, type, id: request.operationID, data: sequence == 700 ?
                ["severity": .string("warning"), "code": .string("observation_failed")] : ["conformity": .string("verified")]))
            if sequence % 50 == 0 { _ = try await store.page(session.id) }
        }
        let terminal = try event(1601, "failed", id: request.operationID, data: ["code": .string("bootstrap_failed"),
            "verification": .object(["status": .string("complete"), "verified_count": .integer(127), "mismatch_count": .integer(1), "details": .object(["status": .string("complete")])])])
        session.receive(terminal)
        _ = await session.finish(CoreProcessOutcome(terminal: terminal, exitCode: 2, signalled: false, error: nil,
            stderr: CoreStderrDiagnostics(), cancellationRequested: false), error: .coreFailure("bootstrap_failed"))
        let model = OperationLogViewerModel(store: store, target: session.id)
        await model.refreshHistory(); model.select(session.id, fromBeginning: true); await model.load(); await model.waitForReport()
        check(!model.report.loading && !model.report.unavailable)
        check(!model.rows.contains { $0.record.sequence == 1601 })
        check(model.report.keys.contains { $0.eventType == "failed" })
        check(model.report.keys.contains { $0.kind == .finish })
        check(model.report.issues.contains { $0.code == "observation_failed" })
        check(OperationLogPresentation.summary(model.report.summaries).contains { $0.contains("Verified: 127") && $0.contains("Mismatches: 1") })
        check(model.report.verificationIssues.values.contains("Verification: 1 item did not match"))
        var seen: [Int] = []
        repeat {
            let all = OperationLogPresentation.timeline(model.rows, mode: .all).flatMap(\.rows)
            for sequence in all.compactMap({ $0.record.sequence }) where !seen.contains(sequence) { seen.append(sequence) }
            check(model.rows.count <= OperationLogViewerModel.visibleLimit)
            if !model.hasMore { break }
            await model.load()
        } while true
        check(seen == Array(1...1601))
        model.select(session.id, fromBeginning: true)
        check(!model.report.loading && model.report.keys.contains { $0.eventType == "failed" })
        check(model.report.issues.contains { $0.code == "observation_failed" })
        await model.load()
        check(model.rows.first?.record.kind == .header && model.rows.contains { $0.record.sequence == 1 })
        model.close()
        print("PASS: All reaches every sequence across 1600+ records and reopens earliest events; Important finds middle warning and terminal failure/Verification independently of the All cursor")
    }

    @MainActor static func presentationUXChecks() {
        let id = UUID(), revision = UUID()
        func row(_ sequence: Int, _ type: String, _ codes: [String: String] = [:]) -> OperationLogRow {
            var record = OperationLogRecord(.event)
            record.sequence = sequence; record.eventType = type
            record.facts = OperationLogFacts(codes: codes)
            return OperationLogRow(id: .init(operation: id, revision: revision, ordinal: sequence), record: record)
        }
        let rows = [row(1, "started"), row(2, "verification_record", ["conformity": "verified"]),
            row(3, "verification_record", ["conformity": "verified"]),
            row(4, "verification_record", ["conformity": "unsupported"]),
            row(5, "diagnostic_record", ["severity": "warning", "code": "observation_failed"]),
            row(6, "operation_record", ["outcome": "noop"]), row(7, "operation_record", ["outcome": "success"]),
            row(8, "failed", ["code": "bootstrap_failed"])]
        let important = OperationLogPresentation.timeline(rows, mode: .important)
        check(important.flatMap(\.rows).map { $0.record.sequence } == [8])
        let all = OperationLogPresentation.timeline(rows, mode: .all)
        check(all.flatMap(\.rows).map(\.id) == rows.map(\.id))
        check(all.contains { $0.rows.count == 2 && $0.rows.first?.record.sequence == 2 })
        check(all.contains { $0.rows.count == 1 && $0.rows[0].record.sequence == 4 })
        check(all.contains { $0.rows.count == 1 && $0.rows[0].record.sequence == 5 })
        var report = OperationLogReport()
        rows.forEach { report.receive($0.record) }
        check(report.issues.count >= 3)
        var result = row(9, "result").record
        result.evidence = [OperationLogFacts(codes: ["section": "verification"], counts: ["verified_count": 4, "unsupported_count": 1])]
        var failed = row(10, "failed", ["code": "bootstrap_failed"]).record
        failed.evidence = [OperationLogFacts(codes: ["section": "verification"], counts: ["verified_count": 127, "mismatch_count": 1])]
        let failedSummary = OperationLogPresentation.summary([failed])
        check(failedSummary.contains("Reason: bootstrap_failed"))
        check(failedSummary.contains { $0.contains("Verified: 127") && $0.contains("Mismatches: 1") })
        let summary = OperationLogPresentation.summary(rows.dropLast().map(\.record) + [result])
        check(summary.contains { $0.contains("Verified: 4") && $0.contains("Unsupported: 1") })
        let conflicting = OperationLogPresentation.summary(rows.map(\.record) + [result])
        check(conflicting.contains("Reason: bootstrap_failed") && !conflicting.contains { $0.contains("Verified: 4") })
        check(!summary.joined().contains("Changed") && !summary.joined().contains("Tailscale"))
        check(OperationLogPresentation.summary([]).isEmpty)
        let details = (0..<123).map { "safe detail \($0)" }
        let pasteboard = NSPasteboard.withUniqueName()
        OperationLogDetailPage.copy(details, to: pasteboard)
        check(pasteboard.string(forType: .string) == details.joined(separator: "\n"))
        pasteboard.releaseGlobally()
        check(OperationLogDetailPage.height(["short"]) < 60)
        check(OperationLogDetailPage.height(details) == 220)
        check(OperationLogDetailPage.height([String(repeating: "x", count: 1000)]) == 220)
        var sanitizer = OperationLogSanitizer()
        let owner = try! event(11, "operation_record", id: id.uuidString, data: ["record_id": .string("o:0"),
            "domain": .string("shell-zsh"), "outcome": .string("failure"), "reason": .string("shell_staging_metadata_copy_mismatch")])
        let diagnostic = try! event(12, "diagnostic_record", id: id.uuidString, data: ["record_id": .string("o:0"),
            "code": .string("operation_failed"), "severity": .string("error"), "phase": .string("apply")])
        let safeRecords = [sanitizer.event(owner, at: Date()), sanitizer.event(diagnostic, at: Date())]
        var shellReport = OperationLogReport()
        safeRecords.forEach { shellReport.receive($0) }
        check(shellReport.issues.contains { $0.domain == "shell-zsh" && $0.code == "shell_staging_metadata_copy_mismatch" })
        check(shellReport.issues.contains { $0.domain == "shell-zsh" && $0.code == "operation_failed" })
        let primary = OperationLogPresentation.importantIssues(shellReport)
        check(primary.contains { $0.contains("shell_staging_metadata_copy_mismatch") } && !primary.contains { $0.contains("operation_failed") })
        let shellRows = safeRecords.enumerated().map { OperationLogRow(id: .init(operation: id, revision: revision, ordinal: $0.offset + 11), record: $0.element) }
        check(OperationLogPresentation.timeline(shellRows, mode: .all).flatMap(\.rows).map(\.id) == shellRows.map(\.id))
        check(OperationLogPresentation.timeline(shellRows, mode: .important).isEmpty) // Findings stay in the existing issues summary.
        let shellDetails = safeRecords.flatMap { OperationLogPresentation.details($0) }
        check(shellDetails.joined().contains("shell_staging_metadata_copy_mismatch") && shellDetails.joined().contains("shell-zsh"))
        print("PASS: Important is a short issues/key-event report; All groups ordinary evidence and exposes every event; safe source counts/reasons, compact bounded details and complete event copy")
    }

    @MainActor static func closeUXChecks() {
        var failed = OperationLogRecord(.event)
        failed.sequence = 1; failed.eventType = "failed"
        failed.facts = OperationLogFacts(codes: ["code": "bootstrap_failed"])
        failed.evidence = [OperationLogFacts(codes: ["section": "verification"], counts: ["verified_count": 127, "mismatch_count": 1, "error_count": 1, "warning_count": 1])]
        var finish = OperationLogRecord(.finish)
        finish.eventType = "failed"; finish.exitCode = 2; finish.terminalValid = true; finish.incomplete = false
        finish.runtimeError = "bootstrap_failed"; finish.verificationStatus = "complete"; finish.detailStatus = "complete"
        var report = OperationLogReport(); report.receive(failed); report.receive(finish)
        let owner = ["record_id": "anon-" + String(repeating: "1", count: 24)]
        let reason = "cask_execution_requirements_unsupported"
        var item = OperationLogRecord(.event)
        item.eventType = "operation_record"; item.sequence = 2
        item.facts = .init(codes: ["domain": "homebrew-casks", "severity": "error", "outcome": "failure", "reason": reason], references: owner)
        report.receive(item); report.receive(item)
        item.facts?.codes["severity"] = "warning"; report.receive(item)
        item.eventType = "verification_record"; item.sequence = 3
        item.facts = .init(codes: ["domain": "homebrew-casks", "support": "unsupported", "reason": reason])
        report.receive(item)
        item.eventType = "diagnostic_record"; item.sequence = 4
        item.facts = .init(codes: ["domain": "workspace", "severity": "warning", "code": "observation_failed"])
        report.receive(item)
        let original = report.issues
        let issues = OperationLogPresentation.importantIssues(report)
        check(issues.contains("Verification: 1 item did not match"))
        check(!issues.contains { $0.contains("bootstrap_failed") || $0 == "Process · Failed" })
        check(issues.filter { $0.hasPrefix("Execution · homebrew-casks") }.count == 1)
        check(issues.contains { $0.hasPrefix("Verification · homebrew-casks") })
        check(issues.contains { $0.contains("observation_failed") })
        check(report.issues == original) // All/source projection has not been modified.
        let counters = OperationLogPresentation.counterGroups([failed, finish])
        check(counters.first { $0.id == "verification" }?.counters.first { $0.id == "verified_count" }?.value == 127)
        check(!counters.flatMap(\.counters).contains { $0.id == "selected_count" })
        check(OperationLogPresentation.outcome(finish) == "Failed")
        check(OperationLogPresentation.verification(finish) == "Verification complete")
        check(OperationLogPresentation.verificationValue(finish) == "Complete")
        check(OperationLogPresentation.verificationValue(nil) == "Not established")
        finish.eventType = "completed"; finish.exitCode = 0; finish.runtimeError = nil; finish.incomplete = true
        check(OperationLogPresentation.outcome(finish) == "Completed" && OperationLogPresentation.tone(finish) == .neutral)
        check(OperationLogPresentation.diagnosticStatus(incomplete: true, truncated: false, unavailable: false, recording: false) == "Log incomplete")
        var truncated = OperationLogRecord(.client); truncated.client = .truncated; truncated.omitted = true
        check(OperationLogPresentation.tone(truncated) == .neutral)
        var warning = OperationLogRecord(.event); warning.eventType = "diagnostic_record"; warning.sequence = 2
        warning.facts = OperationLogFacts(codes: ["severity": "warning", "code": "observation_failed"])
        check(OperationLogPresentation.tone(warning) == .warning)
        check(OperationLogDetailPage.height(["short"]) == 22)
        check(OperationLogDetailPage.height(["one", "two"]) == 36)
        check(OperationLogDetailPage.height(Array(repeating: "long", count: 40)) == 220)
        // Exercise the new single-row event layout and its complete selectable
        // details in minimalChecks and largeDetailsChecks.
        check(LogEventQuery.title(warning).contains("Observation failed"))
        print("PASS: Important deduplicates causes without merging domains/sources; compact source-scoped counters; successful incomplete logs stay neutral; short Details height 22/36 with bounded TextKit and complete copy")
    }

    static func summaryModuleRows() -> [OperationLogRecord] {
        // Exercise both the native scoped owners and a replay without record_id,
        // preserving the legacy fixture and its independent detail-page checks.
        var rows = LogUXFixture.rebuild(true)
        for index in [116, 147, 151] {
            var value = rows[index].facts!
            let slot = rows[472].evidence!.firstIndex { $0.references == value.references }!
            value.codes = ["domain": value.codes["domain"]!, "action": "restore",
                           "state": index == 116 ? "warning" : "failed",
                           "reason": index == 116 ? "module_warning" : "module_failed"]
            if index == 116 { value.references["record_id"] = nil }
            value.flags["changed"] = false
            rows[index].eventType = "execution_event"
            rows[index].facts = value
            value.codes["section"] = "module_outcomes"
            rows[472].evidence?[slot] = value
        }
        rows[472].facts?.flags["target_mutation_may_have_started"] = true
        return rows
    }

    static func summaryLinkChecks() {
        typealias Link = OperationLogSummaryLinks
        let fact = OperationLogFacts(codes: ["domain": "shell-zsh", "action": "restore",
                                            "state": "failed", "reason": "module_failed"])
        let direct = Link.Fact(sequence: 151, eventType: "execution_event", value: fact)
        var copy = fact
        copy.codes["section"] = "module_outcomes"
        let rollup = Link.Fact(sequence: 472, eventType: "failed", value: copy)
        check(Link.groups([direct, rollup]) == [[0, 1]])
        check(Link.groups([rollup, direct]) == [[1, 0]])
        check(Link.groups([direct, rollup, rollup]) == [[0], [1], [2]])
        check(Link.groups([direct, direct, rollup]) == [[0], [1], [2]])
        for field in ["domain", "reason", "action", "state", "section", "owner", "status"] {
            var other = copy
            if field == "owner" { other.references["item_id"] = "fixture" }
            else { other.codes[field] = "different" }
            check(Link.groups([direct, .init(sequence: 472, eventType: "failed", value: other)]) == [[0], [1]])
        }
        check(Link.effectSentences(["publication_occurred": false], operation: .captureExecute).isEmpty)
        check(Link.effectSentences([:], operation: nil).isEmpty)
        check(Link.effectSentences(["publication_occurred": true, "target_mutation_may_have_started": true],
                                   operation: .restoreExecute) == ["Configuration published.", "Changes may have started."])
        for key in ["record_id", "count", "flag"] {
            var changed = copy
            if key == "record_id" { changed.references[key] = "other" }
            if key == "count" { changed.counts["error_count"] = 1 }
            if key == "flag" { changed.flags["changed"] = false }
            check(Link.groups([direct, .init(sequence: 472, eventType: "failed", value: changed)]) == [[0], [1]])
        }
        check(Link.groups([direct, .init(sequence: 150, eventType: "failed", value: copy)]) == [[0], [1]])
        check(Link.groups([direct, .init(sequence: 472, eventType: "operation_record", value: copy)]) == [[0], [1]])
        check(Link.effectSentences(["publication_occurred": true], operation: nil) == ["Publication completed."])

        func project(_ records: [OperationLogRecord]) -> LogOverview {
            var report = OperationLogReport()
            for row in records { report.receive(row) }
            report.loading = false
            check(!report.damaged)
            return LogOverview(report: report, active: false)
        }

        let rows = summaryModuleRows()
        let overview = project(rows)
        check(overview.recordedEffects.first == "Configuration published. Changes may have started.")
        check(overview.recordedEffects.allSatisfy { !$0.contains("_") })
        check(overview.areas.first { $0.id == "shell-zsh" }?.summary == "Apply failed. All 19 checks passed.")
        for (domain, message, source, remaining) in [
            ("shell-zsh", "Module failed", 151, [149, 150]),
            ("app-store", "Module warning", 116, [103, 287, 288]),
            ("vscode-settings", "Module failed", 147, [389, 390])
        ] {
            let lines = overview.areas.first { $0.id == domain }!.explanations
            let pair = lines.filter { $0.text == message }
            check(pair.count == 1 && pair[0].locations.compactMap(\.sequence) == [source, 472])
            let other = lines.filter { $0.text != message }
            check(other.allSatisfy { !$0.text.isEmpty && $0.locations.count == 1 })
            check(other.flatMap(\.locations).compactMap(\.sequence).sorted() == remaining)
            for link in lines.flatMap(\.locations) { check(link == LogPosition(rows[link.ordinal], link.ordinal)) }
        }

        let terminal = rows[472]
        let module = terminal.evidence!.first { $0.references == rows[151].facts!.references }!
        var ambiguous = terminal
        ambiguous.evidence = [module, module]
        let split = project([rows[0], rows[151], ambiguous]).areas.first!.explanations
        check(split.map { $0.locations.compactMap(\.sequence) } == [[151], [472], [472]])
        for field in ["record_id", "item_id"] {
            var other = module
            other.references[field] = rows[147].facts!.references[field]
            ambiguous.evidence = [other]
            let independent = project([rows[0], rows[151], ambiguous]).areas.first!.explanations
            check(independent.map { $0.locations.compactMap(\.sequence) } == [[151], [472]])
        }
        var capture = LogUXFixture.capture()
        check(project(capture).recordedEffects.isEmpty && project(capture).denialConfirmed)
        capture[22].facts?.flags["publication_occurred"] = true
        check(project(capture).recordedEffects == ["Bundle published."])
        capture[22].facts?.codes["effect_scope"] = "bundle"
        capture[22].facts?.codes["effect_status"] = "not_committed"
        let conflict = project(capture)
        check(!conflict.consequence.contains("Bundle published.") && !conflict.recordedEffects.contains("Bundle published."))
        check(conflict.warnings.contains("Publication evidence conflicts. Check the destination."))
        var receipt = terminal
        receipt.evidence = nil
        receipt.facts = .init(codes: ["effect_scope": "target", "effect_status": "not_committed"],
                              flags: ["backup_published": true, "publication_occurred": true, "unknown_consequences": true])
        let scoped = project([rows[0], receipt])
        check(!scoped.activity.published && scoped.recordedEffects == ["The effects are unknown.", "Backup saved. Target · Not committed."])
        print("PASS: typed module causes, distinct source links, owner and replay ambiguity, scoped Recorded effect")
    }

    @MainActor static func summaryPolishChecks() {
        summaryLinkChecks()
        evidenceSummaryChecks()
        var failure = OperationLogRecord(.event)
        failure.sequence = 1; failure.eventType = "failed"
        failure.facts = OperationLogFacts(codes: ["code": "bootstrap_failed"], counts: ["error_count": 1, "warning_count": 0])
        failure.evidence = [OperationLogFacts(codes: ["section": "verification"],
            counts: ["verified_count": 127, "unverified_count": 0, "mismatch_count": 1, "unresolved_count": 0, "warning_count": 1, "selected_count": 128, "error_count": 9])]
        var finish = OperationLogRecord(.finish)
        finish.eventType = "failed"; finish.terminalValid = true; finish.incomplete = false; finish.exitCode = 2
        finish.runtimeError = "bootstrap_failed"; finish.verificationStatus = "complete"; finish.detailStatus = "complete"
        let rows = OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [failure, finish])
        check(rows.map(\.id) == ["process", "verification", "execution", "counters", "reason"])
        check(rows[0].value == "Failed" && rows[1].value == "Complete")
        check(rows[2].value == "Errors: 1 · Warnings: 0") // Never substitutes Verification Errors: 9.
        check(rows[3].value == "Verified: 127 · Unverified: 0 · Mismatches: 1 · Unresolved: 0 · Warnings: 1 · Errors: 9 · Selected: 128")
        check(rows[4].value == "bootstrap_failed")
        finish.eventType = "completed"; finish.exitCode = 0; finish.runtimeError = nil; finish.incomplete = true
        let success = OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [])
        check(success.map(\.id) == ["process", "verification"] && success[0].value == "Completed")
        check(OperationLogPresentation.diagnosticStatus(incomplete: true, truncated: false, unavailable: false, recording: false) == "Log incomplete")
        finish.verificationStatus = "not_run"
        let preview = OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [])
        check(preview.count == 2 && preview[1].value == "Not Run")
        // Geometry now belongs to the window-level AX checks, including the
        // fixed footer, minimum width and short/long disclosure labels.
        var compact = OperationLogReport()
        compact.receive(finish); compact.loading = false
        let overview = LogOverview(report: compact, active: false)
        check(overview.limited && overview.symbol == "checkmark.circle" && overview.areas.isEmpty)
        let running = OperationLogSummaryPresentation.rows(finish: nil, active: true, records: [])
        check(running.count == 2 && running[0].value == "Running" && running[1].value == "Unknown")
        finish.verificationStatus = "partial"; finish.detailStatus = "partial"
        check(OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [])[1].value == "Incomplete")
        finish.eventType = "cancelled"; finish.exitCode = 130
        check(OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [])[0].value == "Cancelled")
        check(OperationLogPresentation.outcome(finish) == "Stopped") // Global presentation contract is unchanged.
        finish.terminalValid = false
        check(OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [])[0].value == "Interrupted or Unknown")
        print("PASS: compact aligned Summary; Failed Restore with Complete Verification; source-separated known counters, success, Not Run, Unknown/Running, confirmed Cancelled and empty-counter Inspect/Preview")
    }

    static func evidenceSummaryChecks() {
        var finish = OperationLogRecord(.finish)
        finish.terminalValid = true; finish.incomplete = false; finish.eventType = "completed"; finish.exitCode = 0
        let states: [(String?, String)] = [(nil, "Unknown"), ("not_applicable", "Not applicable"), ("not_run", "Not Run"),
            ("invalid", "Invalid"), ("unavailable", "Unavailable"), ("incomplete", "Incomplete"), ("complete", "Complete")]
        for (status, expected) in states {
            finish.verificationStatus = status; finish.detailStatus = status
            let rows = OperationLogSummaryPresentation.rows(finish: finish, active: false, records: [finish])
            check(rows.first { $0.id == "verification" }?.value == expected)
        }
        finish.detailStatus = "truncated"
        check(OperationLogPresentation.verificationValue(finish) == "Complete · Details truncated")
        var header = OperationLogRecord(.header)
        header.storageID = UUID(); header.operation = .capturePrepare
        var result = OperationLogRecord(.event)
        result.eventType = "result"; result.sequence = 9
        result.evidence = [.init(codes: ["section": "summary"], counts: ["selected_items": 223, "selected_domains": 4])]
        let capture = OperationLogPresentation.counterGroups([header, result])
        check(capture.map(\.id) == ["selection"] && capture[0].counters.map(\.value).sorted() == [4, 223])
        let rows = OperationLogSummaryPresentation.rows(finish: nil, active: true, records: [header, result])
        check(rows.map(\.id) == ["process", "verification", "selection"])
        header.operation = .restorePrepare
        result.facts = .init(counts: ["warning_count": 1])
        result.evidence = [.init(codes: ["section": "plan"], counts: ["planned_count": 4, "manual_count": 1, "auxiliary_count": 2])]
        let preview = OperationLogPresentation.counterGroups([header, result])
        check(preview.map(\.id) == ["plan", "manual", "auxiliary"])
        var stopped = OperationLogRecord(.event)
        stopped.sequence = 11; stopped.eventType = "failed"; stopped.facts = .init(codes: ["code": "cancelled"])
        let refresh = OperationLogPresentation.totals([header, result, stopped])
        check(!refresh.conflict && refresh.counts.isEmpty)
        stopped.facts = .init(codes: ["code": "bootstrap_failed"])
        check(OperationLogPresentation.totals([header, result, stopped]).conflict)
        header.operation = .restoreExecute
        result.evidence = [.init(codes: ["section": "operation_records"], counts: ["executed_count": 3, "manual_count": 1]),
                           .init(codes: ["section": "verification"], counts: ["selected_count": 11, "verified_count": 9])]
        let execute = OperationLogPresentation.counterGroups([header, result])
        check(execute.map(\.id) == ["execution", "verification", "manual"])
        check(execute[0].counters.map(\.value).sorted() == [1, 3] && execute[1].counters.map(\.value).sorted() == [9, 11])
        var repeated = result; repeated.sequence = 11
        check(OperationLogPresentation.counterGroups([header, result, repeated]).isEmpty)
        header.operation = .environmentCompare
        result.facts = nil
        result.evidence = [.init(codes: ["section": "comparison"], counts: ["matching": 77]),
                           .init(codes: ["section": "verification"], counts: ["selected_count": 11])]
        var failure = OperationLogRecord(.event)
        failure.sequence = 21; failure.eventType = "failed"; failure.facts = .init(codes: ["code": "reference_changed"])
        let partial = OperationLogPresentation.counterGroups([header, result, failure])
        check(partial.map(\.id) == ["comparison", "verification"])
        check(partial[0].counters.map(\.value) == [77] && partial[1].counters.map(\.value) == [11])
        failure.evidence = [.init(codes: ["section": "comparison"], counts: ["missing": 2])]
        let replacement = OperationLogPresentation.counterGroups([header, result, failure])
        check(replacement.map(\.id) == ["comparison"] && replacement[0].counters.map(\.value) == [2])
        print("PASS: unknown versus explicit verification states, scoped totals, result conflicts and independent Check units")
    }

    @MainActor static func largeDetailsChecks() async throws {
        var sanitizer = OperationLogSanitizer()
        let rows = (0..<1100).map { index in CoreJSON.object([
            "domain": .string("git-configuration"), "status": .string("complete"),
            "item_id": .string("private-repository-\(index)"), "matching": .integer(1)]) }
        let raw = try event(2, "result", id: UUID().uuidString, data: ["comparison_records": .array(rows)])
        let safe = sanitizer.event(raw, at: Date())
        check(safe.omitted == true && safe.evidence?.count == 20)
        check(OperationLogPresentation.tone(safe) == .neutral)
        check(!OperationLogPresentation.details(safe).joined().contains("private-repository"))
        let root = URL(fileURLWithPath: "/private/tmp/macseed-comparison-details-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root.appendingPathComponent("logs"))
        let request = CoreRequest(.environmentCompareBundle(path: "/private/fixture"))
        let session = store.begin(request, coreVersion: nil)
        session.receive(try event(1, "started", id: request.operationID))
        session.receive(try event(2, "result", id: request.operationID, data: ["comparison_records": .array(rows)]))
        let terminal = try event(3, "completed", id: request.operationID)
        session.receive(terminal)
        check(await session.finish(outcome(terminal), error: nil) == .incomplete)
        let history = try await store.history()
        check(history.first?.finish?.terminalValid == true && history.first?.incomplete == true)
        check(OperationLogPresentation.outcome(history.first?.finish) == "Completed")
        let saved = try await store.read(session.id)
        check(saved.records.first { $0.sequence == 2 }?.evidence?.count == 20)
        var dense = safe
        // Exercise the largest permitted typed evidence, not unvalidated JSON.
        dense.evidence = (0..<20).map { _ in OperationLogFacts(
            codes: ["section": "comparison_records", "status": "complete"],
            counts: Dictionary(uniqueKeysWithValues: OperationLogSanitizer.countKeys.map { ($0, 1) })) }
        let details = OperationLogPresentation.details(dense)
        check(details.count > 400 && OperationLogSanitizer.valid(dense))
        var covered: [Int] = []
        for page in 0...details.count / OperationLogDetailPage.pageSize {
            let range = OperationLogDetailPage.range(count: details.count, page: page)
            check(range.count <= 40)
            if covered.last != range.last { covered += range }
        }
        check(covered == Array(details.indices))
        check(OperationLogDetailPage.range(count: 0, page: 0).isEmpty)

        func content(_ count: Int) -> some View {
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(0..<count, id: \.self) { _ in OperationLogEventRow(record: dense, initiallyExpanded: true) }
                }
            }.frame(width: 760, height: 480)
        }
        let host = NSHostingView(rootView: content(24))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        func scrollView(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.compactMap { scrollView($0) }.max {
                $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX
            }
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        guard let scroll = scrollView(host) else { preconditionFailure("Native scroll fixture is missing") }
        var distance: CGFloat = 0
        for tick in 0..<1200 {
            // Keep Details open while event arrivals invalidate the outer list.
            if tick % 30 == 0 { host.rootView = content(24 + tick / 30) }
            let height = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            let fraction = CGFloat(tick % 60) / 59
            let previous = scroll.contentView.bounds.origin.y
            scroll.contentView.scroll(to: NSPoint(x: 0, y: height * fraction))
            distance += abs(scroll.contentView.bounds.origin.y - previous)
            scroll.reflectScrolledClipView(scroll.contentView)
            host.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        check(distance > 10_000)
        print("PASS: 1100 comparison records, truthful incomplete/completed log, bounded 40-line pages, open native Details with 1200 scroll/update frames over at least 30 seconds")
    }

    @MainActor static func switchingChecks() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/macseed-log-switch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root.appendingPathComponent("logs"))
        var ids: [UUID] = []
        for count in [300, 1, 20] {
            let request = CoreRequest(.environmentCompareBundle(path: "/private/fixture"))
            let session = store.begin(request, coreVersion: nil); ids.append(session.id)
            session.receive(try event(1, "started", id: request.operationID))
            for index in 0..<count {
                session.receive(try event(index + 2, "diagnostic_record", id: request.operationID,
                    data: ["code": .string("observation_failed"), "severity": .string(count == 1 ? "error" : "warning")]))
                if index % 50 == 0 { _ = try await store.page(session.id) }
            }
            if count != 1 { session.receive(try event(count + 2, "result", id: request.operationID)) }
            let terminal = try event(count + 3, count == 1 ? "failed" : "completed", id: request.operationID,
                                     data: count == 1 ? ["code": .string("observation_failed")] : [:])
            session.receive(terminal)
            _ = await session.finish(CoreProcessOutcome(terminal: terminal, exitCode: count == 1 ? 2 : 0,
                signalled: false, error: nil, stderr: CoreStderrDiagnostics(), cancellationRequested: false), error: nil)
        }
        let gate = DelayedLogPage()
        let model = OperationLogViewerModel(store: store, target: ids[0], readPage: { id, cursor, tail in
            let page = try await store.page(id, after: cursor, tail: tail)
            if id == ids[0] { await gate.pause() }
            return page
        })
        await model.refreshHistory()
        let stale = Task { await model.load() }
        while !(await gate.waiting) { await Task.yield() }
        var publications = 0
        let observer = model.objectWillChange.sink { publications += 1 }
        model.select(ids[1], fromBeginning: true)
        check(publications == 1)
        check(model.rows.isEmpty && model.selectedID == ids[1] && model.finish?.exitCode == 2)
        await model.load()
        check(model.rows.first?.record.storageID == ids[1] && model.finish?.exitCode == 2)
        check(model.rows.allSatisfy { $0.id.operation == ids[1] && $0.id.revision == model.generation })
        await model.waitForReport()
        publications = 0; await model.load(); await model.waitForReport(); check(publications == 0)
        observer.cancel()
        await gate.release(); await stale.value
        check(model.rows.first?.record.storageID == ids[1])
        for index in 0..<150 { model.choose(ids[index % ids.count], fromBeginning: true); await Task.yield() }
        model.select(ids[2], fromBeginning: true); await model.load()
        check(model.selectedID == ids[2] && model.rows.first?.record.storageID == ids[2] && model.finish?.exitCode == 0)

        let closeGate = DelayedLogPage()
        let closing = OperationLogViewerModel(store: store, target: ids[0], readPage: { id, cursor, tail in
            let page = try await store.page(id, after: cursor, tail: tail); await closeGate.pause(); return page
        })
        let inflight = Task { await closing.load() }
        while !(await closeGate.waiting) { await Task.yield() }
        closing.close(); await closeGate.release(); await inflight.value
        check(closing.rows.isEmpty)
        try await nativeViewerChecks(store: store, ids: ids)
        print("PASS: latest selection wins over delayed loads, 150 rapid switches, different outcomes/lengths and close during load")
    }

    @MainActor static func nativeViewerChecks(store: OperationLogStore, ids: [UUID]) async throws {
        let runtime = CoreRuntime(operationLogs: store)
        var model = OperationLogViewerModel(store: store, target: ids[0])
        await model.refreshHistory(); model.select(ids[0], fromBeginning: true); await model.load()
        func content(_ expanded: Bool) -> some View {
            OperationLogSheet(runtime: runtime, target: ids[0], model: model, initiallyExpandedDetails: expanded, initiallyAllEvents: true)
                .id(expanded)
        }
        let host = NSHostingView(rootView: content(true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { model.close(); window.close() }
        var expanded = true
        var textChecks = 0
        func scrollView(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.compactMap { scrollView($0) }.first
        }
        func textViews(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { textViews($0) }
        }
        for tick in 0..<300 {
            if tick % 25 == 0 {
                let id = ids[(tick / 25) % ids.count]
                model.choose(id, fromBeginning: true)
                for _ in 0..<100 {
                    if model.rows.first?.record.storageID == id { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                check(model.selectedID == id && model.rows.first?.record.storageID == id)
                check(model.rows.allSatisfy { $0.id.operation == id && $0.id.revision == model.generation })
                await model.waitForReport()
                if let entry = model.history.first(where: { $0.id == id }) { await model.inspectHistory(entry) }
                check(model.finish?.eventType == model.history.first { $0.id == id }?.finish?.eventType)
            }
            // Recreate the full sheet in expanded/collapsed state; exercise its
            // actual lifecycle and selected store data, not a row-only preview.
            if tick % 50 == 0 && expanded != (tick % 100 == 0) {
                let id = model.selectedID!
                model.close()
                model = OperationLogViewerModel(store: store, target: id)
                await model.refreshHistory(); model.select(id, fromBeginning: true); await model.load()
                expanded = tick % 100 == 0
                host.rootView = content(expanded)
            }
            try await Task.sleep(for: .milliseconds(15))
            guard let scroll = scrollView(host) else { preconditionFailure("Full viewer native scroll view missing") }
            let height = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: height * CGFloat(tick % 20) / 19))
            scroll.reflectScrolledClipView(scroll.contentView)
            for text in textViews(host) where text.accessibilityLabel() == "Operation event details" {
                check(!text.isEditable && text.isSelectable && !text.isRichText)
                check(text.string.split(separator: "\n").count <= 40)
                text.setSelectedRange(NSRange(location: 0, length: min(20, (text.string as NSString).length)))
                text.scrollRangeToVisible(NSRange(location: max(0, (text.string as NSString).length - 1), length: 0))
                textChecks += 1
            }
            host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(25))
        }
        check(textChecks > 0)
        print("PASS: full native sheet, exact selected IDs and timeline/summary, 12 history-model selections, expanded/collapsed Details and scrolling (no manual mouse test)")
    }
}
