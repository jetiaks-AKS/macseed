import Foundation
import AppKit
import SwiftUI

private actor ReportReadGate {
    var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    func pause() async { started = true; await withCheckedContinuation { continuation = $0 } }
    func release() { continuation?.resume(); continuation = nil }
}

@main struct DiagnosticReportTests {
    static func check(_ value: Bool, file: StaticString = #file, line: UInt = #line) { precondition(value, file: file, line: line) }
    static func checkBackground() { check(!Thread.isMainThread) }
    static let environment = DiagnosticReportEnvironment(version: "3.4.0", build: "16", macOS: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1), architecture: "arm64")
    static let time = Date(timeIntervalSince1970: 1_700_000_000)
    static func header(_ id: UUID, operation: CoreOperation = .restoreExecute) -> OperationLogRecord {
        var record = OperationLogRecord(.header, time: time)
        record.storageID = id; record.operationID = UUID(); record.operation = operation
        record.desktopVersion = "3.4.0"; record.desktopBuild = "16"; record.coreVersion = "3.4.0"
        return record
    }
    static func event(_ sequence: Int, _ type: String = "execution_event", _ facts: OperationLogFacts = OperationLogFacts()) -> OperationLogRecord {
        var record = OperationLogRecord(.event, time: time.addingTimeInterval(Double(sequence)))
        record.sequence = sequence; record.eventType = type; record.facts = facts; return record
    }
    static func finish(_ type: String = "completed", verification: String? = "complete", details: String? = "complete") -> OperationLogRecord {
        var record = OperationLogRecord(.finish, time: time.addingTimeInterval(5000))
        record.eventType = type; record.terminalValid = true; record.incomplete = false
        record.exitCode = type == "failed" ? 2 : 0; record.signalled = false
        record.verificationStatus = verification; record.detailStatus = details; return record
    }
    static func makeReport(_ records: [OperationLogRecord], id: UUID, active: Bool = false) -> DiagnosticReportSnapshot {
        var builder = DiagnosticReportBuilder(id: id, environment: environment, date: time)
        builder.active = active; records.forEach { builder.receive($0) }; return builder.snapshot()
    }
    static func contractChecks() {
        let id = UUID()
        let verification = event(2, "result", OperationLogFacts(codes: ["section": "verification", "status": "complete", "verdict": "selected_requirements_not_verified"], counts: ["verified_count": 4, "mismatch_count": 1, "warning_count": 0]))
        var failure = finish("failed"); failure.runtimeError = "bootstrap_failed"; failure.incomplete = true
        let publication = event(1, "operation_record", OperationLogFacts(codes: ["state": "failed", "reason": "privileged_lifecycle_unknown"], flags: ["publication_occurred": true, "target_mutation_may_have_started": true, "unknown_consequences": true]))
        let failed = makeReport([header(id), publication, verification, failure], id: id).text
        check(failed.contains("Operation: Rebuild / Execute") && failed.contains("Process Result: Failed"))
        check(failed.contains("Exit code: 2") && failed.contains("Reason: bootstrap_failed"))
        check(failed.contains("Verification status: complete") && failed.contains("Log completeness: Incomplete"))
        check(failed.contains("Verification verdict: selected_requirements_not_verified") && failed.contains("Verification mismatch_count: 1"))
        check(failed.contains("unknown_consequences: true") && failed.contains("publication_occurred: true"))
        let success = makeReport([header(id, operation: .captureExecute), finish()], id: id).text
        check(success.contains("Process Result: Completed") && success.contains("Log completeness: Complete"))
        var sanitizer = OperationLogSanitizer()
        let captureEvents: [OperationLogRecord] = [("started", [:]),
            ("capture_category", ["domain": CoreJSON.string("shell-zsh"), "status": .string("present"), "reason": .string("source_partial")]),
            ("capture_category", ["domain": .string("vscode-workspaces"), "status": .string("unavailable"), "reason": .string("no_supported_items")]),
            ("result", ["publication_occurred": .bool(true), "destination": .string("/Users/private/PRIVATE_BUNDLE"), "verification": .object(["status": .string("not_run")])]),
            ("completed", [:])].enumerated().map { index, value in
                let event = try! CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1), "operation_id": .string("fixture"),
                    "sequence": .integer(index + 1), "type": .string(value.0), "data": .object(value.1)])))
                return sanitizer.event(event, at: time)
            }
        check(captureEvents.allSatisfy { $0.omitted != true })
        let captured = makeReport([header(id, operation: .captureExecute)] + captureEvents + [finish(verification: "not_run", details: "not_run")], id: id).text
        check(captured.contains("Log completeness: Complete") && captured.contains("not_run is expected") && captured.contains("publication_occurred: true"))
        check(captured.contains("source_partial") && captured.contains("no_supported_items") && !captured.contains("PRIVATE_BUNDLE"))
        var lost = captureEvents[1]; lost.omitted = true
        check(makeReport([header(id, operation: .captureExecute), lost, finish(verification: "not_run")], id: id).text.contains("Log completeness: Incomplete"))
        let notRun = makeReport([header(id, operation: .bundleInspect), finish(verification: "not_run", details: nil)], id: id).text
        check(notRun.contains("Verification status: not_run") && notRun.contains("Verification details completeness: Unknown"))
        check(!notRun.contains("verified_count:") && !notRun.contains("Execution error_count:"))
        var marker = OperationLogRecord(.client, time: time); marker.client = .truncated
        let partial = makeReport([header(id), marker, finish(verification: "partial", details: "truncated")], id: id).text
        check(partial.contains("Process Result: Completed") && partial.contains("Verification status: partial"))
        check(partial.contains("Log truncation: Truncated") && partial.contains("Log completeness: Incomplete"))
        let missing = makeReport([header(id)], id: id).text
        check(missing.contains("Process Result: Unknown") && missing.contains("No finish record"))
        check(makeReport([header(id)], id: id, active: true).text.contains("Process Result: Running"))
        for client in [OperationLogClient.gracefulStopDelivered, .gracefulStopDeliveryFailed, .forceStopRequested] {
            var record = OperationLogRecord(.client, time: time); record.client = client
            let report = makeReport([header(id), record], id: id).text
            check(report.contains("client " + client.rawValue) && !report.contains("Core #"))
        }
        var invalid = finish(); invalid.terminalValid = false
        check(makeReport([header(id), invalid], id: id).text.contains("Process Result: Unknown"))
        invalid.runtimeError = "incomplete_stream"
        let transport = makeReport([header(id), invalid], id: id).text
        check(transport.contains("Reason: incomplete_stream") && transport.contains("Verification status: complete") && transport.contains("Log completeness: Incomplete"))
        var terminal = event(3, "failed", OperationLogFacts(codes: ["reason": "bootstrap_failed"]))
        terminal.evidence = [OperationLogFacts(codes: ["section": "verification", "reason": "confirmed_mismatch"])]
        let processReason = makeReport([header(id), terminal, finish("failed")], id: id).text
        check(processReason.contains("Reason: bootstrap_failed") && !processReason.contains("Reason: confirmed_mismatch"))
        print("PASS: success / Failed Restore, independent process / Verification / log state, absent counters, partial/truncated, stop evidence and invalid terminal")
    }
    static func privacyChecks() {
        for code in ["invalid_workspace_selection", "workspace_dependency_missing", "workspace_path_conflict", "capture_source_unavailable"] {
            let id = UUID()
            var sanitizer = OperationLogSanitizer()
            let core = try! CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
                "operation_id": .string("fixture"), "sequence": .integer(1), "type": .string("failed"),
                "data": .object(["code": .string(code), "publication_occurred": .bool(false),
                    "path": .string("/Users/private/worktree"), "remote": .string("https://example.invalid/private-repo")])])))
            var failed = finish("failed", verification: nil, details: nil)
            failed.runtimeError = OperationLogSanitizer.runtimeCode(.coreFailure(code))
            let report = makeReport([header(id, operation: .capturePrepare), sanitizer.event(core, at: time), failed], id: id).text
            check(report.contains("Operation: Capture / Prepare") && report.contains("Reason: " + code))
            check(report.contains("publication_occurred: false"))
            check(!report.contains("/Users/private") && !report.contains("private-repo") && !report.contains("redacted"))
        }
        for reason in ["network_reset", "unknown"] {
            let secret = "https://marketplace.invalid/private?token=PRIVATE_VSCODE_SECRET"
            var sanitizer = OperationLogSanitizer()
            let core = try! CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
                "operation_id": .string("fixture"), "sequence": .integer(1), "type": .string("operation_record"),
                "data": .object(["domain": .string("vscode-extensions"), "reason": .string(reason),
                    "outcome": .string("failure"), "stdout": .string(secret), "stderr": .string(secret),
                    "profile": .string("/Users/private/Code"), "exit_code": .integer(42)])])))
            let record = sanitizer.event(core, at: time)
            let id = UUID()
            let report = makeReport([header(id), record, finish("failed")], id: id).text
            check(report.contains("reason=" + reason) && report.contains("outcome=failure"))
            check(!report.contains(secret) && !report.contains("/Users/private") && !report.contains("exit_code"))
        }
        for reason in ["provider_conflict", "manual_installation_required", "launcher_destination_conflict", "launcher_inspection_failed", "launcher_install_failed", "launcher_verification_failed"] {
            let id = UUID()
            let report = makeReport([header(id), event(1, "operation_record", OperationLogFacts(codes: ["reason": reason])), finish()], id: id)
            check(report.text.contains(reason))
        }
        let id = UUID(), secret = "PRIVATE_TOKEN_abc123", path = "/Users/private-person/private-repo/key.pem"
        var h = header(id); h.desktopVersion = secret; h.desktopBuild = path; h.coreVersion = "version " + secret
        var record = event(1, "diagnostic_record", OperationLogFacts(codes: ["severity": "warning", "code": "observation_failed", "phase": path, "stdout": secret, "user": "private-person", "reason": "token_shaped_private_value"], counts: ["verified_count": 2, "error_count": -1, "warning_count": 1_000_000_001, "secret": 1337], flags: ["publication_occurred": true, "environment": true], references: ["item_id": "anon-012345678901234567890123", "token": secret]))
        record.evidence = [OperationLogFacts(codes: ["section": "verification", "verdict": secret, "message": path, "support": "unsupported"], counts: ["unsupported_count": 3], references: ["record_id": secret])]
        var f = finish(); f.runtimeError = secret; f.verificationStatus = path; f.detailStatus = secret
        let hostile = DiagnosticReportEnvironment(version: secret, build: path, macOS: environment.macOS, architecture: secret)
        var builder = DiagnosticReportBuilder(id: id, environment: hostile, date: time)
        [h, record, event(2, secret), f].forEach { builder.receive($0) }
        let text = builder.snapshot().text
        for privateValue in [secret, path, "private-person", "private-repo", "token_shaped_private_value", "anon-012345678901234567890123", "1337"] { check(!text.contains(privateValue)) }
        check(text.contains("code=observation_failed") && text.contains("support=unsupported") && text.contains("unsupported_count=3"))
        check(!text.contains("error_count=-1") && !text.contains("warning_count=1000000001"))
        check(text.contains("Privacy projection:") && text.contains("App version (report host): Unknown"))
        print("PASS: independent allowlist rejects private top-level/nested fields, aliases, arbitrary codes, secrets, paths, invalid counts and versions")
    }
    static func reliabilityChecks() throws {
        // Both independently reviewed allowlists must retain the safe production vocabulary.
        for reason in OperationLogSanitizer.reasons {
            check(DiagnosticReportPrivacy.code(reason, key: "reason") == reason)
        }
        for (key, values) in OperationLogSanitizer.vocabularies {
            for value in values { check(DiagnosticReportPrivacy.code(value, key: key) == value) }
        }
        let failures = ["shell_preflight_observation_failed", "shell_preflight_script_consent_required",
            "shell_preflight_target_changed", "shell_preflight_completion_install_unverified",
            "vscode_settings_staging_metadata_copy_mismatch", "vscode_settings_recovery_pending", "preview_observation_failed",
            "shell_staging_metadata_copy_mismatch", "shell_exchange_publication_uncertain", "shell_verification_publication_uncertain",
            "shell_publication_uncertain", "shell_tool_missing_prerequisite", "shell_tool_observation_prerequisite",
            "shell_dependency_missing_prerequisite", "shell_dependency_observation_prerequisite",
            "shell_directory_missing_prerequisite", "shell_directory_observation_prerequisite",
            "shell_operand_unsupported_prerequisite", "shell_selection_prerequisite",
            "invalid_script_consent", "script_transfer_unsupported", "external_identity_changed",
            "reference_invalid", "comparison_failed", "comparison_reporting_incomplete"]
        for code in failures {
            let id = UUID()
            var sanitizer = OperationLogSanitizer()
            let source = try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
                "operation_id": .string("fixture"), "sequence": .integer(1), "type": .string("failed"),
                "data": .object(["code": .string(code), "phase": .string("apply"), "outcome": .string("failure"),
                    "execution_status": .string("failed_after_mutation_may_have_started"),
                    "publication_occurred": .bool(true), "target_mutation_may_have_started": .bool(true),
                    "unknown_consequences": .bool(false), "path": .string("/Users/private/shell.zsh"),
                    "definition": .string("helper() { PRIVATE_SHELL_SECRET; }"), "stderr": .string("PRIVATE_STDERR")])
            ])))
            let persisted = sanitizer.event(source, at: time)
            var terminal = finish("failed"); terminal.runtimeError = OperationLogSanitizer.runtimeCode(.coreFailure(code))
            let report = makeReport([header(id), persisted, terminal], id: id).text
            check(report.contains("Reason: " + code) && report.contains("code=" + code))
            check(report.contains("phase=apply") && report.contains("outcome=failure"))
            check(report.contains("execution_status=failed_after_mutation_may_have_started"))
            check(report.contains("target_mutation_may_have_started: true") && report.contains("unknown_consequences: false"))
            check(!report.contains("PRIVATE_") && !report.contains("/Users/private") && !report.contains("helper()"))
        }
        let id = UUID()
        var bad = event(1, "diagnostic_record", OperationLogFacts(codes: ["code": "shell_staging_token_shaped_secret", "domain": "private-domain"]))
        bad.evidence = [OperationLogFacts(codes: ["reason": "shell_preflight_unknown_reason"], references: ["record_id": "anon-012345678901234567890123"])]
        let rejected = makeReport([header(id), bad, finish()], id: id).text
        check(!rejected.contains("token_shaped_secret") && !rejected.contains("unknown_reason") && !rejected.contains("private-domain") && !rejected.contains("anon-"))
        print("PASS: independent allowlists retain production Shell/Check codes and statuses, reject unknown codes and exclude private source data")
    }

    static func write(_ records: [OperationLogRecord], to url: URL) throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        var bytes = Data()
        for record in records { bytes.append(try encoder.encode(record)); bytes.append(10) }
        try bytes.write(to: url); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    @MainActor static func storeAndSnapshotChecks() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/macseed-report-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), url = root.appendingPathComponent(id.uuidString + ".jsonl")
        var sanitizer = OperationLogSanitizer()
        let core = try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
            "operation_id": .string("fixture"), "sequence": .integer(2), "type": .string("result"), "data": .object([
                "verification": .object(["status": .string("complete"), "unverified_count": .integer(1)]),
                "records": .object(["status": .string("complete"), "verification_records": .array((0..<40).map { index in
                    .object(["record_id": .string("v:\(index)"), "domain": .string(index == 39 ? "shell-zsh" : "workspace-folders"),
                        "item_id": .string("/Users/private/script-\(index)"), "predicate": .string(index == 39 ? "script_file" : "directory"),
                        "conformity": .string(index == 39 ? "unverified" : "verified")])
                }), "diagnostics": .array([.object(["record_id": .string("v:39"), "code": .string("shell_dependency_missing_prerequisite"),
                    "severity": .string("warning"), "phase": .string("observation")])])])
            ])])))
        let important = sanitizer.event(core, at: time)
        try write([header(id, operation: .environmentCompare), event(1, "started"), important], to: url)
        let store = OperationLogStore(directory: root)
        let model = DiagnosticReportModel(id: id, store: store, environment: environment)
        await model.refresh()
        let original = model.snapshot!
        check(original.operationID == id && original.text.contains("Log completeness: Incomplete"))
        check(original.text.contains("code=shell_dependency_missing_prerequisite") && original.text.contains("domain=shell-zsh"))
        check(original.text.contains("predicate=script_file") && original.text.contains("Saved diagnostics include omissions"))
        check(!original.text.contains("anon-") && !original.text.contains("/Users/private") && !original.text.contains("v:39"))
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        check(model.copy(to: pasteboard) && pasteboard.data(forType: .string) == original.utf8)
        check(Data(original.text.utf8) == original.utf8)
        let exported = root.appendingPathComponent("report.txt")
        await model.save(to: exported)
        check(try Data(contentsOf: exported) == original.utf8 && !model.saveFailed)
        await model.save(to: nil)
        check(try Data(contentsOf: exported) == original.utf8)
        await model.save(to: root.appendingPathComponent("missing-parent/report.txt"))
        check(model.saveFailed && model.snapshot!.utf8 == original.utf8)
        try write([header(id, operation: .environmentCompare), event(1, "started"), event(2, "completed"), finish()], to: url)
        try await Task.sleep(for: .milliseconds(50))
        check(model.snapshot!.utf8 == original.utf8)
        await model.refresh()
        check(model.snapshot!.utf8 != original.utf8 && model.snapshot!.text.contains("Process Result: Completed"))
        check(model.snapshot!.operationID == id)
        await model.save(to: exported); check(try Data(contentsOf: exported) == model.snapshot!.utf8)
        // Valid prefix + torn final record, no accidental successful finish.
        try write([header(id), event(1, "started")], to: url)
        let handle = try FileHandle(forWritingTo: url); try handle.seekToEnd(); try handle.write(contentsOf: Data("{broken".utf8)); try handle.close()
        await model.refresh()
        check(model.snapshot!.text.contains("Log damage: Detected") && model.snapshot!.text.contains("Process Result: Unknown"))
        let unavailable = DiagnosticReportModel(id: UUID(), store: store, environment: environment)
        await unavailable.refresh()
        check(unavailable.snapshot!.text.contains("Log availability: Unavailable"))
        let absentStore = DiagnosticReportModel(id: UUID(), store: nil, environment: environment)
        await absentStore.refresh(); check(absentStore.snapshot!.text.contains("Log availability: Unavailable"))
        model.close(); unavailable.close(); absentStore.close()
        print("PASS: existing paged store, immutable snapshot until explicit refresh, exact preview/copy/save bytes, cancelled save, write failure, crash tail and unavailable store")
    }
    @MainActor static func performanceAndLifecycleChecks() async throws {
        let id = UUID(), gate = ReportReadGate()
        var cursor = OperationLogCursor(); cursor.offset = 100
        let page = OperationLogPage(header: nil, records: [header(id), finish()], cursor: cursor, atEnd: true, damaged: false, active: false, bytesRead: 100)
        let delayed = DiagnosticReportModel(id: id, store: nil, environment: environment, read: { _, _ in
            checkBackground()
            await gate.pause(); return page
        })
        let open = Task { await delayed.refresh() }
        while !(await gate.started) { await Task.yield() }
        check(delayed.loading && delayed.snapshot == nil)
        delayed.close(); await gate.release(); await open.value
        check(delayed.snapshot == nil && !delayed.loading)
        // Bounded full-log streaming, even after the exported chronology fills.
        let count = 6000
        let model = DiagnosticReportModel(id: id, store: nil, environment: environment, read: { _, previous in
            checkBackground()
            let start = Int(previous?.offset ?? 0), end = min(count, start + 128)
            var records: [OperationLogRecord] = start == 0 ? [header(id)] : []
            for sequence in (start + 1)...end {
                records.append(event(sequence, "operation_record", OperationLogFacts(codes: ["phase": "comparison", "state": "completed"], counts: ["selected_count": 1])))
            }
            if end == count { records.append(finish()) }
            var next = OperationLogCursor(); next.offset = Int64(end)
            return OperationLogPage(header: nil, records: records, cursor: next, atEnd: end == count, damaged: false, active: false, bytesRead: 64 * 1024)
        })
        var heartbeats = 0
        let loading = Task { await model.refresh() }
        while model.snapshot == nil { heartbeats += 1; try await Task.sleep(for: .milliseconds(1)) }
        await loading.value
        check(heartbeats > 1 && model.snapshot!.utf8.count <= DiagnosticReportBuilder.maximumBytes)
        check(model.snapshot!.text.contains("Report chronology capped:") && model.snapshot!.text.contains("Process Result: Completed"))
        // Render actual TextKit preview with the capped large report.
        let host = NSHostingView(rootView: DiagnosticReportText(utf8: model.snapshot!.utf8))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close(); model.close() }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
        func findText(_ view: NSView) -> NSTextView? { (view as? NSTextView) ?? view.subviews.compactMap { findText($0) }.first }
        let text = findText(host)!
        check(Data(text.string.utf8) == model.snapshot!.utf8 && !text.isEditable && text.isSelectable)
        text.scrollRangeToVisible(NSRange(location: (text.string as NSString).length - 1, length: 0))
        check(text.font?.fontName.contains("Mono") == true || text.font?.isFixedPitch == true)
        print("PASS: off-MainActor paged generation, responsive MainActor heartbeats, bounded 6000-record report, terminal summary retained, native TextKit preview and close-during-load cancellation")
    }
    @MainActor static func main() {
        setbuf(stdout, nil)
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                if CommandLine.arguments.contains("--diagnostic-reliability-only") { try reliabilityChecks(); exit(0) }
                contractChecks(); privacyChecks(); try reliabilityChecks(); try await storeAndSnapshotChecks(); try await performanceAndLifecycleChecks()
                print("PASS: DiagnosticReportTests"); exit(0)
            } catch { print("FAIL: DiagnosticReportTests: \(type(of: error))"); exit(1) }
        }
        app.run()
    }
}
