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
        check(success.contains("Process Result: Completed") && success.contains("Log completeness: Unknown (legacy writer reported complete)"))
        check(success.contains("Report schema: 2") && success.contains("Journal integrity: Unavailable for legacy schema 1"))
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
        check(captured.contains("legacy writer reported complete") && captured.contains("not_run is expected") && captured.contains("publication_occurred: true"))
        check(captured.contains("source_partial") && captured.contains("no_supported_items") && !captured.contains("PRIVATE_BUNDLE"))
        var lost = captureEvents[1]; lost.omitted = true
        check(makeReport([header(id, operation: .captureExecute), lost, finish(verification: "not_run")], id: id).text.contains("Log completeness: Incomplete"))
        let historical = makeReport([header(id), finish(verification: "not_run", details: "not_run")], id: id).text
        check(historical.contains("Verification status: Unknown") && historical.contains("Verification details completeness: Unknown"))
        check(!historical.contains("Verification status: not_run"))
        let explicit = event(2, "result", OperationLogFacts(codes: ["section": "verification", "status": "not_run"]))
        let notRun = makeReport([header(id, operation: .bundleInspect), explicit, finish(verification: "not_run", details: nil)], id: id).text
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
    @MainActor static func causalProjectionChecks() async throws {
        // Use the production importer and operation projectors. These functions
        // consume synthetic data only. No importer, Bootstrap or external tool runs.
        let root = URL(fileURLWithPath: "/private/tmp/macseed-cause-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let operation = UUID().uuidString
        let child = Process(), pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = ["-I", "-B", "-c", #"""
        import json, os, sys
        sys.path.insert(0, os.path.realpath('../../modules/core/application-interface'))
        import reporting, secure
        def emit(seq, event_type, **data):
            data.update(stderr="PRIVATE_STDERR", path="/Users/PRIVATE_NAME", fingerprint="PRIVATE_DIGEST")
            print(json.dumps(dict(protocol_version=1, operation_id=sys.argv[1], sequence=seq, type=event_type, data=data)))
        emit(1, 'started')
        emit(3, 'secure_challenge_waiting', kind='bundle_unlock', attempt=1, **{'challenge':'PRIVATE_KEY'})
        emit(4, 'secure_retry_required', kind='bundle_unlock', attempt=2, response='PRIVATE_RESPONSE')
        receipt=b'E\t1\tPRIVATE_BINDING\tvalidated\t1\tsuccess\tmatch\nI\tPRIVATE_KEY\tverified\t2026-01-01T00:00:00Z\tmatch\tobservation\nEND\n'
        for seq, (kind, row) in enumerate(secure.import_records(receipt), 5):
            emit(seq, kind + '_record', **row)
        def record(seq, *fields):
            row = reporting.project(fields)
            kind = row.pop('kind')
            if kind == 'operation':
                row.update(reporting.operation_evidence(row))
            emit(seq, kind + '_record', **row)
        record(8, 'operation', 'o:0', 'shell-zsh', 'PRIVATE_FUNCTION', 'restore', 'failure', 'shell_preflight_target_changed')
        record(9, 'diagnostic', 'o:0', 'operation_failed', 'error', 'apply')
        record(10, 'operation', 'o:5', 'shell-zsh', 'PRIVATE_OTHER', 'restore', 'failure', 'shell_preflight_target_changed')
        record(11, 'operation', 'o:10', 'vscode-settings', 'settings.json', 'replace_with_backup', 'failure',
               'vscode_settings_staging_metadata_copy_mismatch', '', 'directory_created backup_attempt backup_published target_attempt')
        record(12, 'operation', 'o:15', 'macos-dock', 'Dock', 'restart_process', 'failure', 'restart_failed')
        record(13, 'verification', 'v:0', 'shell-zsh', 'PRIVATE_OTHER', 'variable_declaration', 'verified', 'supported', '2026-01-01T00:00:00Z')
        record(14, 'coverage', 'c:0', 'shell-zsh', 'PRIVATE_OTHER', 'resolved', 'observed_present')
        record(15, 'operation', 'o:20', 'shell-zsh', 'PRIVATE_NEW', 'restore', 'noop', 'shell_completion_transition_verified')
        record(16, 'operation', 'o:25', 'ssh-configuration', 'config', 'create', 'failure', 'ssh_publication_uncertain')
        emit(17, 'ssh_identity_dependencies', findings=['unresolved'], reasons=['unsupported_identity'])
        emit(18, 'failed', code='bootstrap_failed', secure_restore_status='completed', publication_occurred=True,
             external_lifecycle_cause='git_clone_deadline', technical_log_unavailable=True, unknown_consequences=True,
             observation_diagnostics=[dict(tool='git', probe='repository', reason='external_observation_native', native_exit_code=128,
                 quiescent=True, phase='observation', duration_ms=1, unknown_consequences=False)],
             verification=dict(status='unavailable', verdict='incomplete', reason='verification_summary_invalid', details=dict(status='partial')))
        """#, operation]
        child.standardOutput = pipe
        try child.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        check(child.terminationStatus == 0)
        var stream = CoreEventStream(operationID: operation)
        let store = OperationLogStore(directory: root.appendingPathComponent("journal"))
        let session = store.begin(CoreRequest(.restoreExecute(path: "/PRIVATE_BUNDLE", disabledGroups: [], includeSecure: true,
            preparedID: String(repeating: "1", count: 64)), operationID: operation), coreVersion: "3.4.0")
        try stream.append(bytes) { session.receive($0) }
        let terminal = try stream.finish(exitCode: 2, signalled: false)
        let outcome = CoreProcessOutcome(terminal: terminal, exitCode: 2, signalled: false, error: nil,
                                         stderr: CoreStderrDiagnostics(), cancellationRequested: false)
        let status = await session.finish(outcome, error: .coreFailure("bootstrap_failed"))
        check(status == .complete)
        let reopened = OperationLogStore(directory: store.directory)
        let log = try await reopened.read(session.id)
        check(!log.incomplete && log.records.filter { $0.kind == .event }.count == 17)
        let persisted = try Data(contentsOf: store.directory.appendingPathComponent(session.id.uuidString + ".jsonl"))
        check(!String(decoding: persisted, as: UTF8.self).contains("PRIVATE_"))
        let model = DiagnosticReportModel(id: session.id, store: reopened, environment: environment)
        await model.refresh()
        let snapshot = model.snapshot!
        let report = snapshot.text
        check(!report.contains("PRIVATE_") && !report.contains("anon-") && !report.contains("o:secure:0"))
        for token in ["Reason: bootstrap_failed", "secure_challenge_waiting", "secure_retry_required", "challenge_kind=bundle_unlock",
                      "external_lifecycle_cause=git_clone_deadline", "secure_restore_status=completed", "technical_log_unavailable: true",
                      "dependency_reason=unsupported_identity", "effect_scope=secure_import", "effect_status=not_committed",
                      "reason=vscode_settings_staging_metadata_copy_mismatch", "backup_published=true", "directory_created=true",
                      "effect_scope=restart", "reason=restart_failed", "reason=ssh_publication_uncertain", "effect_status=unknown",
                      "delta_class=operation_induced", "delta_class=unclassified", "predicate=variable_declaration",
                      "reason=verification_summary_invalid", "native_exit_code=128", "quiescent=true"] {
            check(report.contains(token))
        }
        check(report.contains("unknown_consequences: true") && !report.contains("quiescent:") && !report.contains("backup_published:"))
        check(!report.contains("target_published=true") && !report.contains("target_published=false"))
        let parts = report.components(separatedBy: "Chronology (")
        check(parts.count == 2 && parts[0].contains("Log completeness: Complete"))
        check(parts[1].contains("owner=1; ") && parts[1].components(separatedBy: "owner=4; ").count == 3)
        check(parts[1].contains("owner=5; ") && parts[1].components(separatedBy: "reason=shell_preflight_target_changed").count == 3)
        check(parts[0].components(separatedBy: "reason=shell_preflight_target_changed").count == 3)
        check(!parts[0].contains("code=operation_failed") && parts[0].contains("reason=restart_failed"))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        check(model.copy(to: board) && board.data(forType: .string) == snapshot.utf8)
        let destination = root.appendingPathComponent("saved.txt")
        await model.save(to: destination)
        check(try Data(contentsOf: destination) == snapshot.utf8)
        print("PASS: live producer projections retain multiple causes, secure ownership, scoped effects and distinct outcomes through V1, reopened journal, immutable report, copy and save")
    }

    static func reliabilityChecks() throws {
        let expected = String(repeating: "1", count: 64)
        let before = String(repeating: "b", count: 64), after = String(repeating: "a", count: 64)
        let request = CoreRequest(.restoreExecute(path: "/fixture", disabledGroups: [], includeSecure: false,
            preparedID: expected), operationID: "preview", expectedPlanComponents: ["bundle": before, "plan": before,
                "ssh_observation": before, "PRIVATE_COMPONENT": before])
        let wire = try request.wire()
        check(!String(decoding: wire.request, as: UTF8.self).contains(before) && wire.manifest == nil)
        var projection = OperationLogSanitizer(request: request)
        func stale(_ id: String, _ plan: String) throws -> OperationLogFacts {
            let comparison: CoreJSON = .object(["check": .string("prepared_plan_id"), "expected_id": .string(plan),
                "components": .object(["bundle": .string(before), "plan": .string(after),
                    "ssh_observation": .string("PRIVATE_DIGEST"), "PRIVATE_COMPONENT": .string(after)])])
            let event = try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
                "operation_id": .string(id), "sequence": .integer(1), "type": .string("failed"),
                "data": .object(["code": .string("stale_plan"), "plan_validation": comparison])])))
            let row = projection.event(event, at: time)
            let raw = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
            check(OperationLogSanitizer.valid(row) && !raw.contains(before) && !raw.contains(after) && !raw.contains("PRIVATE"))
            return DiagnosticReportPrivacy.facts(row.evidence!.first!)
        }
        check(try stale("preview", expected).flags == ["changed_bundle": false, "changed_plan": true])
        check(try stale("unrelated", expected).flags.isEmpty)
        check(try stale("preview", after).flags.isEmpty)
        var scripts = OperationLogSanitizer()
        let rows = CoreShellScriptInspection.reasons.sorted().map { reason in
            CoreJSON.object(["id": .string("PRIVATE_SCRIPT"), "observation_id": .string("PRIVATE_DIGEST"),
                             "status": .string("unsupported"), "reason": .string(reason)])
        }
        let result = try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
            "operation_id": .string("fixture"), "sequence": .integer(1), "type": .string("result"),
            "data": .object(["scripts": .array(rows)])])))
        let scriptEvidence = scripts.event(result, at: time)
        check(scriptEvidence.omitted == false && OperationLogSanitizer.valid(scriptEvidence))
        let reasons = scriptEvidence.evidence?.compactMap { DiagnosticReportPrivacy.facts($0).codes["reason"] }
        check(reasons == CoreShellScriptInspection.reasons.sorted())
        check(!String(decoding: try JSONEncoder().encode(scriptEvidence), as: UTF8.self).contains("PRIVATE_"))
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

    // Synthetic inputs at production decision boundaries. No installed tools,
    // user files, credentials or historical operation IDs enter these examples.
    @MainActor static func incidentReports() async throws {
        let parent = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp",
            isDirectory: true).appendingPathComponent("diagnostic-reports-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let privatePath = "/Users/PRIVATE_NAME/PRIVATE_KEY"
        let expected = String(repeating: "a", count: 64)
        let restore = CoreCommand.restoreExecute(path: privatePath, disabledGroups: [], includeSecure: false, preparedID: expected)
        let capture = CoreCommand.captureExecute(selection: .init(categories: [], items: [:], secureIdentities: []),
            destination: privatePath, preparedID: expected)
        let prepare = CoreCommand.restorePrepare(path: privatePath, disabledGroups: [], includeSecure: false)
        let fixtures: [(String, CoreCommand, String?, [String])] = [
            ("capture-freshness", capture, "stale_prepared_capture",
                ["discrepancy=selected_source", "domain=git-repositories", "publication_occurred: false", "Prepare Capture again"]),
            ("shell-freshness", restore, "bootstrap_failed",
                ["reason=shell_preflight_target_changed", "delta_class=unclassified", "review a fresh Preview"]),
            ("shell-installed-completion", restore, nil,
                ["reason=shell_completion_transition_verified", "delta_class=operation_induced", "outcome=noop",
                 "Execution executed_count: 1", "Verification verified_count: 2", "Homebrew completion change"]),
            ("settings-staging", restore, "bootstrap_failed",
                ["vscode_settings_staging_metadata_copy_mismatch", "effect_status=not_committed", "effect_scope=target", "backup_published=true"]),
            ("settings-recovery", prepare, nil,
                ["vscode_settings_recovery_pending", "disposition=blocked", "ready: false", "Preserve the pending VS Code Settings files"]),
            ("independent-failures", restore, "bootstrap_failed",
                ["reason=shell_preflight_target_changed", "vscode_settings_staging_metadata_copy_mismatch", "Verification status: complete",
                 "Execution failed_count: 2", "Verification mismatch_count: 2", "publication_occurred: true",
                 "end of independent work", "summarizes the failure"]),
            ("mixed-success", restore, nil,
                ["Process Result: Completed", "Verification verdict: selected_requirements_verified", "Verification verified_count: 2",
                 "Verification unresolved_count: 0", "Execution executed_count: 2", "target_published=true", "directory_created=true"]),
            ("mixed-restore-success", restore, nil,
                ["Process Result: Completed", "Verification verdict: selected_requirements_verified",
                 "Execution executed_count: 2", "target_published=true", "directory_created=true"]),
            ("mixed-restore-d", restore, "bootstrap_failed",
                ["Process Result: Failed", "reason=shell_preflight_target_changed", "vscode_settings_staging_metadata_copy_mismatch",
                 "publication_occurred: true", "Execution failed_count: 2", "Verification verified_count: 1",
                 "Verification mismatch_count: 1", "backup_published=true", "effect_scope=target", "effect_status=not_committed",
                 "eligible_at_inspection=false", "recovery_reason=operation_active", "Preserve recovery evidence"]),
            ("mixed-restore-late", restore, "bootstrap_failed",
                ["reason=shell_preflight_target_changed", "vscode_settings_staging_metadata_copy_mismatch",
                 "Verification verified_count: 90", "Execution failed_count: 91", "Log completeness: Incomplete",
                 "backup_published=true", "eligible_at_inspection=false"]),
            ("mixed-restore-unknown", restore, "bootstrap_failed",
                ["Process Result: Failed", "Verification status: unavailable", "unknown_consequences: true"])
        ]
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for (scenario, command, error, expectedFacts) in fixtures {
            let request = CoreRequest(command)
            let root = parent.appendingPathComponent(scenario)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let child = Process(), pipe = Pipe()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            child.arguments = ["-I", "-B", "-c", #"""
            import json, os, sys
            from pathlib import Path
            operation, scenario, root = sys.argv[1:]
            root = Path(root).resolve()
            os.umask(0o077)
            os.environ.update(HOME=str(root), TMPDIR=str(root), MACSEED_CAPTURE_DIAGNOSTICS='1')
            modules = Path('../../modules').resolve()
            sys.path.insert(0, str(modules / 'core/application-interface'))
            import reporting, execution, capture
            seq = 0
            def emit(kind, **data):
                global seq
                seq += 2
                data.update(path='/Users/PRIVATE_NAME', remote='https://PRIVATE_CREDENTIAL@example.invalid/repo',
                    fingerprint='PRIVATE_FINGERPRINT', stderr='PRIVATE_STDERR', content='PRIVATE_CONFIG')
                print(json.dumps(dict(protocol_version=1, operation_id=operation, sequence=seq, type=kind, data=data)))
            emit('started')
            mixed = scenario in ('mixed-restore-d', 'mixed-restore-late')
            if scenario == 'mixed-restore-unknown':
                emit('failed', code='bootstrap_failed', unknown_consequences=True,
                     verification=dict(status='unavailable', details=dict(status='partial')))
                sys.exit(0)
            if scenario == 'capture-freshness':
                key = 'generated/' + capture.bundle.SELECTABLE_ITEMS['git-repositories']
                expected = 'a' * 64
                binding = dict(inputs={key:'before'}, selection=dict(categories=['git-repositories'], items={}),
                    secure={}, inventory=[dict(domain='git-repositories')])
                (root / capture.CAPTURE_EVIDENCE).write_text(json.dumps(dict(prepared_id=expected,
                    parts=capture.binding_evidence(binding, expected))))
                binding['inputs'][key] = 'after'
                error = capture.binding_mismatch(binding, expected)
                assert error.facts['discrepancy'] == 'selected_source'
                emit('failed', code=error.code, publication_occurred=False, **error.facts)
                sys.exit(0)
            sys.path.insert(0, str(modules / 'vscode'))
            import settings
            if scenario == 'settings-recovery':
                pending = root.joinpath(*settings.PARTS, '.macseed-shell-pending-fixture')
                pending.mkdir(parents=True)
                (pending/'observed').write_bytes(b'PRIVATE_SETTINGS')
                try:
                    settings.observe(str(root), b'PRIVATE_NEW')
                    raise AssertionError('missing refusal')
                except settings.Invalid as exc:
                    reason = settings.diagnostic(exc)
                    assert reason == 'vscode_settings_recovery_pending'
                assert (pending/'observed').read_bytes() == b'PRIVATE_SETTINGS'
                emit('result', plan=[dict(domain='vscode-settings', item_id='settings.json',
                    action='replace_with_backup', disposition='blocked', reason=reason)], readiness=dict(ready=False),
                    error_count=1, warning_count=0)
                emit('completed')
                sys.exit(0)
            details = dict(status='complete', operation_records=[], verification_records=[], diagnostics=[], coverage_records=[])
            final_observations = []
            def project(kind, *fields):
                row = reporting.project([kind, *fields])
                row.pop('kind')
                if kind == 'operation':
                    row.update(reporting.operation_evidence(row))
                details['diagnostics' if kind == 'diagnostic' else kind + '_records'].append(row)
                if scenario.startswith('mixed-restore-') and kind in ('coverage', 'verification'):
                    final_observations.append((kind, row))
                else:
                    emit(kind+'_record', **row)
            def requirement(domain, action, outcome, reason, predicate, steps=''):
                n = len(details['operation_records'])
                ref, item = 'o:'+str(n*5), 'PRIVATE_ITEM'+str(n)
                if mixed and domain == 'vscode-settings':
                    item = 'settings.json'
                project('operation', ref, domain, item, action, outcome, reason, '', steps)
                if outcome == 'failure':
                    project('diagnostic', ref, 'operation_failed', 'error', 'apply')
                matches = outcome != 'failure' or (mixed and domain == 'shell-zsh')
                project('verification', 'v:'+str(n*6), domain, item, predicate,
                        'verified' if matches else 'mismatch', 'supported', '2026-01-01T00:00:00Z')
                project('coverage', 'c:'+str(n*4), domain, item, 'resolved', 'observed_present')
            if mixed or scenario in ('shell-freshness', 'independent-failures', 'shell-installed-completion'):
                # Exercise the production delta check and same-operation ledger with
                # already matching synthetic provider inputs, without running a shell.
                functions = capture.bundle.shell_functions_contract()
                plan = functions.Plan.__new__(functions.Plan)
                site = str(root / 'share/zsh/site-functions')
                provider = {'completion_entries': ['_brew'], site+'/_brew': [], site:[1, 2]}
                plan.provider_evidence = {'homebrew-environment': provider}
                plan._matching_inputs = {}
                plan.evidence = 'a'*64
                observed = plan.completion_observation(['example'])
                name = 'example' if scenario == 'shell-installed-completion' else 'unrelated'
                provider['completion_entries'].append('_'+name)
                provider[site+'/_'+name] = [1,2,3,'../../../Cellar/'+name+'/1/share/zsh/site-functions/_'+name]
                (root/'item-identities.json').write_text('{"formula:example":"formula:example"}')
                (root/'failed-items.json').write_text('[]')
                try:
                    plan.check_matching_completions(observed, plan.evidence, str(root))
                except ValueError as exc:
                    reason = functions.base.failure_diagnostic(exc)
                    assert name == 'unrelated' and reason == 'shell_preflight_target_changed'
                    requirement('shell-zsh','restore','failure',reason,'setting_declaration')
                else:
                    assert name == 'example'
                    requirement('homebrew-packages','install','success','','installed')
                    requirement('shell-zsh','restore','noop','shell_completion_transition_verified','setting_declaration')
            if scenario == 'mixed-restore-late':
                for _ in range(89):
                    requirement('shell-zsh','restore','failure','shell_preflight_target_changed','setting_declaration')
            if mixed or scenario in ('settings-staging', 'independent-failures'):
                failure = settings.fs.base.PublicationUncertain('publication_uncertain')
                failure.phase = 'staging'
                failure.__cause__ = settings.Invalid('metadata_copy_mismatch')
                reason = settings.diagnostic(failure)
                assert reason == 'vscode_settings_staging_metadata_copy_mismatch'
                requirement('vscode-settings','replace_with_backup','failure',reason,'file_content',
                            'backup_attempt backup_published target_attempt')
            if scenario in ('mixed-success', 'mixed-restore-success'):
                requirement('workspace-folders','create_directory','success','','directory')
                requirement('vscode-settings','replace_with_backup','success','','file_content','target_attempt target_published')
            for kind, row in final_observations:
                emit(kind+'_record', **row)
            selected = len(details['verification_records'])
            failed = len(details['diagnostics'])
            verdict = 'differences_detected' if failed else 'selected_requirements_verified'
            mismatches = sum(r['conformity']=='mismatch' for r in details['verification_records'])
            counts = [selected, selected-mismatches, mismatches, 0, 0, 0, failed, 0, failed]
            frame = ('v1\tcomplete\t'+verdict+'\t'+'\t'.join(map(str,counts))+'\n').encode()
            summary = execution.verified_summary(frame, details, set())
            assert summary and selected
            data = dict(warning_count=summary.pop('bootstrap_warning_count'), error_count=summary.pop('bootstrap_error_count'),
                        publication_started=True, publication_occurred=True, target_mutation_may_have_started=True,
                        unknown_consequences=False, independent_work_completed=True, effect_scope='configuration',
                        effect_status='committed', verification=dict(summary, details=details))
            if mixed:
                data.update(readiness=dict(operation_recovery=dict(eligible=False, reason='operation_active')))
            if mixed or scenario == 'mixed-restore-success':
                data['prepared_plan_id'] = 'a' * 64
            if failed:
                emit('failed', code='bootstrap_failed', execution_status='failed_after_mutation_may_have_started', **data)
            else:
                emit('result', execution_status='completed', **data)
                emit('completed')
            """#, request.operationID, scenario, root.path]
            child.standardOutput = pipe
            try child.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            child.waitUntilExit()
            check(child.terminationStatus == 0)
            if scenario.hasPrefix("mixed-restore-") {
                try await mixedRestore(request, root: root, wire: bytes, scenario: scenario, expected: expectedFacts)
                continue
            }
            var stream = CoreEventStream(operationID: request.operationID, operation: command.operation)
            let store = OperationLogStore(directory: root.appendingPathComponent("journal"))
            let session = store.begin(request, coreVersion: "3.4.0")
            try stream.append(bytes) { session.receive($0) }
            let exit: Int32 = error == nil ? 0 : 2
            let terminal = try stream.finish(exitCode: exit, signalled: false)
            let outcome = CoreProcessOutcome(terminal: terminal, exitCode: exit, signalled: false, error: nil,
                stderr: CoreStderrDiagnostics(), cancellationRequested: false, processLaunched: true)
            let status = await session.finish(outcome, error: error.map(CoreRuntimeError.coreFailure))
            check(status == .complete)
            let reopened = OperationLogStore(directory: store.directory)
            let model = DiagnosticReportModel(id: session.id, store: reopened, environment: environment)
            await model.refresh()
            let snapshot = model.snapshot!
            let lead = snapshot.text.components(separatedBy: "Chronology (")[0]
            check(lead.contains("Journal schema: 2") && lead.contains("Log completeness: Complete"))
            for value in expectedFacts { check(lead.contains(value)) }
            if scenario == "shell-installed-completion" {
                check(snapshot.text.contains("domain=homebrew-packages; predicate=installed"))
                check(snapshot.text.contains("domain=shell-zsh; predicate=setting_declaration"))
                check(!lead.contains("Safe continuation"))
            }
            if scenario == "mixed-success" { check(!lead.contains("Safe continuation")) }
            for token in ["PRIVATE_", "https://", "anon-", "/Users/", expected] { check(!snapshot.text.contains(token)) }
            check(model.copy(to: board) && board.data(forType: .string) == snapshot.utf8)
            let saved = root.appendingPathComponent("saved.txt")
            await model.save(to: saved)
            check(try Data(contentsOf: saved) == snapshot.utf8)
            if let path = ProcessInfo.processInfo.environment["MACSEED_DIAGNOSTIC_EXAMPLES"] {
                let destination = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(scenario + ".txt")
                try snapshot.utf8.write(to: destination, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            }
            model.close()
            print("PASS: sanitized report \(scenario)")
        }
    }

    // Exercise the same V1 input through storage, both views and a new export
    // model. Keep checking the other incidents when one invariant fails.
    @MainActor static func reopenedEvidenceChecks() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp",
                       isDirectory: true).appendingPathComponent("evidence-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var failures: [String] = []
        func expect(_ value: Bool, _ label: String, line: UInt = #line) {
            if !value { failures.append("\(label) at \(line)") }
        }
        let restore = CoreCommand.restoreExecute(path: "/PRIVATE_PATH", disabledGroups: [], includeSecure: false,
                                                 preparedID: String(repeating: "a", count: 64))
        let capture = CoreCommand.captureExecute(selection: .init(categories: [], items: [:], secureIdentities: []),
            destination: "/PRIVATE_PATH", preparedID: String(repeating: "a", count: 64))
        let verified: [String: Any] = ["status": "complete", "verdict": "selected_requirements_verified",
            "selected_count": 1, "verified_count": 1, "mismatch_count": 0, "unverified_count": 0,
            "unresolved_count": 0, "unsupported_count": 0, "details": ["status": "complete"]]
        let store = OperationLogStore(directory: root)
        let viewer = OperationLogViewerModel(store: OperationLogStore(directory: root), target: nil)
        defer { viewer.close() }
        // Replay the production V1 envelopes from the disposable Core peers.
        // Restore's shared fixture uses a fixed operation ID. Bind it to this request.
        func fixture(_ scenario: String, _ id: String) throws -> (Data, Int32) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.environment = ["HOME": root.path, "TMPDIR": root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            process.arguments = ["-I", "-B", "-c", """
                import json, runpy, sys
                if sys.argv[2] == 'bundle':
                    fixture = runpy.run_path('../../scripts/test-capture-api.py')['capture_terminal_fixture']
                    sys.exit(fixture(sys.argv[1]))
                case = runpy.run_path('../../scripts/test-secure-restore.py')['SecureRestoreTests']()
                try:
                    case.setUp()
                    result, events = case.verification_worker(contradiction=sys.argv[2] == 'coverageConflict')
                    for event in events:
                        assert event['operation_id'] == 'execute-1'
                        print(json.dumps(dict(event, operation_id=sys.argv[1])))
                    sys.exit(result.returncode)
                finally:
                    assert case.doCleanups()
                """, id, scenario]
            process.standardOutput = pipe
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            check(process.terminationReason == .exit)
            return (output, process.terminationStatus)
        }
        for scenario in ["valid", "legacy", "coverageConflict", "interrupted", "interruptedTail", "skipped",
                         "oldInterrupted", "packageOnly", "cleanCut", "partial", "restoreConflict", "checkConflict",
                         "legacyConflict", "tail", "tamper", "middle", "torn", "invalidStream", "legacyPublication",
                         "bundle", "noPublication", "reversed", "receiptConflict", "unreported", "backup", "target",
                         "belowGap", "boundaryGap", "largeGap", "validAgain"] {
            let command: CoreCommand = scenario == "checkConflict" ? .environmentCompareBundle(path: "/PRIVATE_PATH") :
                (["bundle", "noPublication", "receiptConflict"].contains(scenario) ? capture : restore)
            let request = CoreRequest(command)
            var stream = CoreEventStream(operationID: request.operationID, operation: command.operation)
            let log = store.begin(request, coreVersion: "3.4.0")
            func send(_ n: Int, _ type: String, _ facts: [String: Any] = [:]) throws {
                let wire = try JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": request.operationID,
                    "sequence": n, "type": type, "data": facts]) + Data([10])
                try stream.append(wire) { log.receive($0) }
            }
            if !["bundle", "interrupted", "interruptedTail", "coverageConflict"].contains(scenario) {
                try send(1, "started")
            }
            var error: CoreRuntimeError?
            var rc: Int32 = 0
            switch scenario {
            case "oldInterrupted", "packageOnly":
                let package = scenario == "packageOnly"
                try send(2, "verification_record", ["record_id": package ? "v:secure:0" : "v:0",
                    "domain": package ? "secure-ssh-identities" : "workspace-folders", "conformity": "verified",
                    "predicate": package ? "identity_set_matches_package" : "directory"])
                try send(4, "failed", ["code": "bootstrap_failed", "verification": [
                    "status": "not_run", "verdict": "incomplete", "details": ["status": "partial"]]])
                rc = 2
            case "skipped":
                try send(4, "failed", ["code": "cancelled", "verification": [
                    "status": "not_run", "verdict": "incomplete", "details": ["status": "not_run"]]])
                rc = 130
            case "reversed":
                try send(2, "result", ["publication_occurred": false])
                try send(5, "execution_event", ["publication_occurred": true])
                try send(8, "completed")
            case "receiptConflict":
                try send(2, "failed", ["code": "publication_cleanup_failed", "effect_scope": "bundle",
                    "effect_status": "committed", "cleanup_failed": true, "publication_occurred": false])
                rc = 2
            case "restoreConflict", "legacyConflict":
                try send(4, "result", ["verification": ["status": "complete", "verdict": "selected_requirements_verified",
                    "selected_count": 5, "verified_count": 1, "mismatch_count": 2, "unverified_count": 0],
                    "warning_count": 3, "publication_occurred": true])
                try send(8, "completed")
            case "checkConflict":
                try send(4, "result", ["comparison": ["status": "complete", "verdict": "no_differences_detected",
                    "counts": ["matching": 0, "missing": 1, "differing": 0, "unverified": 0, "unresolved": 0, "extra": 0]],
                    "verification": ["status": "complete", "verdict": "differences_detected",
                        "selected_count": 1, "mismatch_count": 1, "verified_count": 0, "unverified_count": 0]])
                try send(8, "completed")
            case "partial":
                try send(4, "result", ["verification": ["status": "complete", "details": ["status": "partial"],
                    "verified_count": 1]])
                try send(8, "completed")
            case "invalidStream", "legacyPublication":
                try send(2, "execution_event", ["publication_occurred": true])
                try send(5, "result", ["publication_occurred": false])
                if scenario == "invalidStream" {
                    do { try send(6, "result", ["publication_occurred": true]); check(false) }
                    catch CoreRuntimeError.invalidLifecycle { error = .invalidLifecycle }
                } else { try send(8, "completed") }
            case "bundle", "coverageConflict", "interrupted", "interruptedTail":
                let (output, status) = try fixture(scenario, request.operationID)
                rc = status
                check(rc == (scenario == "coverageConflict" ? 0 : 2))
                do { try stream.append(output) { log.receive($0) } }
                catch CoreRuntimeError.invalidLifecycle { failures.append("V1 lifecycle " + scenario); error = .invalidLifecycle }
            case "noPublication":
                try send(5, "failed", ["code": "capture_failed", "effect_scope": "bundle",
                    "effect_status": "not_committed", "publication_occurred": false])
                rc = 2
            case "backup", "target", "unreported":
                if scenario != "unreported" {
                    try send(2, "operation_record", ["effect_scope": scenario, "effect_status": "committed", "publication_occurred": true,
                        "domain": "vscode-settings", scenario + "_published": true])
                }
                try send(5, "failed", ["code": "bootstrap_failed"])
                rc = 2
            case "belowGap", "boundaryGap", "largeGap":
                let number = scenario == "belowGap" ? 999_999_999 : scenario == "boundaryGap" ? 1_000_000_000 : 1_000_000_001
                try send(number, "failed", ["code": "bootstrap_failed", "publication_occurred": true,
                    "unknown_consequences": true])
                rc = 2
            default:
                try send(4, "result", ["verification": verified])
                try send(8, "completed")
            }
            let terminal = error == nil ? try stream.finish(exitCode: rc, signalled: false) : nil
            let outcome = CoreProcessOutcome(terminal: terminal, exitCode: rc, signalled: false, error: error,
                stderr: CoreStderrDiagnostics(), cancellationRequested: false, processLaunched: true)
            _ = await log.finish(outcome, error: error)
            let url = root.appendingPathComponent(log.id.uuidString + ".jsonl")
            var bytes = try Data(contentsOf: url)
            switch scenario {
            case "legacy", "legacyConflict", "legacyPublication":
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .millisecondsSince1970
                bytes = Data()
                for var row in try await store.read(log.id).records {
                    row.schema = 1; row.retainedRecords = nil; row.integritySHA256 = nil; row.losses = nil
                    bytes += try encoder.encode(row); bytes.append(10)
                }
            case "tail", "interruptedTail": bytes.append(123)
            case "torn": bytes.removeLast(10)
            case "cleanCut":
                bytes = bytes.split(separator: 10).dropLast().reduce(into: Data()) { $0.append($1); $0.append(10) }
            case "middle":
                var lines = bytes.split(separator: 10)
                check(lines.count == 5)
                lines.remove(at: 2)
                bytes = lines.reduce(into: Data()) { $0.append($1); $0.append(10) }
            case "tamper":
                let target = Data("\"verified_count\":1".utf8)
                guard let range = bytes.range(of: target) else { throw CocoaError(.fileReadCorruptFile) }
                bytes.replaceSubrange(range, with: Data("\"verified_count\":9".utf8))
            default: break
            }
            if bytes != (try Data(contentsOf: url)) { try bytes.write(to: url) }
            let reopened = OperationLogStore(directory: root)
            guard let history = try await reopened.history().first(where: { $0.id == log.id }) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            viewer.select(log.id, fromBeginning: true)
            await viewer.load()
            await viewer.waitForReport()
            check(viewer.selectedID == log.id && !viewer.unavailable)
            let model = DiagnosticReportModel(id: log.id, store: reopened, environment: environment)
            await model.refresh()
            let snapshot = model.snapshot!
            let text = snapshot.text
            check(!text.contains("PRIVATE_") && text.contains(request.operationID))
            let lead = text.components(separatedBy: "Chronology (")[0]
            switch scenario {
            case "valid", "validAgain", "legacy":
                check(history.finish?.terminalValid == true && viewer.report.checkedFinish?.verificationStatus == "complete")
                check(viewer.finish?.eventType == "completed" && lead.contains("Process Result: Completed"))
                check(lead.contains("Verification verified_count: 1"))
                check(lead.contains(scenario == "legacy" ? "Unavailable for legacy schema 1" : "Log completeness: Complete"))
            case "coverageConflict":
                check(lead.contains("Process Result: Completed") && lead.contains("Verification status: unavailable"))
                check(lead.contains("publication_occurred: true") && !text.contains("selected_requirements_verified"))
                check(!lead.contains("Verification verified_count:") && history.finish?.verificationStatus == "unavailable")
            case "interrupted", "skipped", "oldInterrupted", "packageOnly":
                let status = scenario == "interrupted" ? "incomplete" : scenario == "oldInterrupted" ? "unavailable" : "not_run"
                check(lead.contains("Verification status: " + status) && !lead.contains("Verification verified_count:"))
                check(history.finish?.verificationStatus == status && viewer.report.checkedFinish?.verificationStatus == status)
                if scenario == "oldInterrupted" { check(history.incomplete && viewer.incomplete && !text.contains("not_run")) }
            case "partial":
                check(lead.contains("Verification status: complete") && lead.contains("Verification details completeness: partial"))
                check(!lead.contains("Verification selected_count:") && !lead.contains("Verification mismatch_count:"))
            case "checkConflict":
                check(viewer.report.incomplete && OperationLogPresentation.totals(viewer.report.summaries).comparison == nil)
                expect(!lead.contains("Comparison verdict:") && !lead.contains("Comparison missing:") &&
                    lead.contains("Conflicting") && lead.contains("Verification mismatch_count: 1"), "R3 Check")
            case "restoreConflict", "legacyConflict":
                let totals = OperationLogPresentation.totals(viewer.report.summaries)
                check(viewer.report.incomplete && totals.verdict == nil && totals.counts["verification"] == nil)
                expect(!lead.contains("Verification verdict:") && !lead.contains("Verification verified_count:") &&
                    lead.contains("Conflicting") && lead.contains("Execution warning_count: 3") &&
                    lead.contains("publication_occurred: true"), "R3 " + scenario)
            case "cleanCut", "tail", "tamper", "middle", "torn", "interruptedTail":
                check(viewer.report.damaged == (scenario != "cleanCut") && viewer.incomplete && history.incomplete)
                check(viewer.report.summaries.isEmpty)
                expect(history.finish == nil && viewer.finish == nil && viewer.report.checkedFinish == nil &&
                    !viewer.rows.contains { $0.record.kind == .finish }, "R4 history / All " + scenario)
                expect(lead.contains("Process Result: Unknown") && lead.contains("Log completeness: Incomplete") &&
                    !lead.contains("Terminal validity: Valid") && lead.contains("Verification status: Unknown") &&
                    !lead.contains("Verification verdict:") && !lead.contains("Verification verified_count:"), "R4 report " + scenario)
            case "legacyPublication", "invalidStream", "reversed", "receiptConflict":
                expect(lead.contains("publication_occurred: true") && !text.contains("publication_occurred=false") &&
                    !lead.contains("publication_occurred: false") && lead.contains("Conflicting"), "R6 " + scenario)
            case "bundle", "noPublication":
                let committed = scenario == "bundle"
                expect(lead.contains("publication_occurred: " + String(committed)) && lead.contains("effect_scope=bundle"), "R6 Bundle")
                if committed {
                    expect(lead.contains("cleanup_failed=true") && lead.contains("effect_status=committed") &&
                        lead.contains("Reason: publication_cleanup_failed") && lead.contains("Terminal validity: Valid") &&
                        lead.contains("Process Result: Failed"), "R5 → R6 cleanup")
                }
            case "belowGap", "boundaryGap", "largeGap":
                expect(lead.contains("publication_occurred: true") && lead.contains("unknown_consequences: true"), "R6 legal gap")
            default:
                check(!lead.contains("publication_occurred:"))
                if scenario != "unreported" { check(lead.contains(scenario + "_published=true")) }
            }
            check(model.copy(to: board) && board.data(forType: .string) == snapshot.utf8)
            let saved = root.appendingPathComponent(scenario + ".txt")
            await model.save(to: saved)
            check(try Data(contentsOf: saved) == snapshot.utf8 && model.snapshot?.utf8 == snapshot.utf8)
            check(try Data(contentsOf: url) == bytes)
            model.close()
        }
        if !failures.isEmpty {
            print("FAIL: " + failures.joined(separator: ", "))
            throw CocoaError(.fileReadCorruptFile)
        }
        print("PASS: reopened Verification, damage, conflict and scoped publication through History, Important, All, Copy and Save")
    }

    @MainActor static func integrityChecks() async throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp",
            isDirectory: true).appendingPathComponent("diagnostic-integrity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OperationLogStore(directory: root)
        let request = CoreRequest(.restoreExecute(path: "/PRIVATE_PATH", disabledGroups: [], includeSecure: false,
                                                 preparedID: String(repeating: "a", count: 64)))
        let log = store.begin(request, coreVersion: "3.4.0")
        func send(_ sequence: Int, _ type: String, _ data: [String: CoreJSON] = [:]) throws -> CoreEvent {
            let event = try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1),
                "operation_id": .string(request.operationID), "sequence": .integer(sequence), "type": .string(type), "data": .object(data)])))
            log.receive(event)
            return event
        }
        _ = try send(1, "started")
        _ = try send(5, "phase_started", ["phase": .string("bootstrap")])
        let model = DiagnosticReportModel(id: log.id, store: store, environment: environment)
        let url = root.appendingPathComponent(log.id.uuidString + ".jsonl")
        _ = try await store.read(log.id)
        let handle = try FileHandle(forWritingTo: url)
        let offset = try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"unfinished\"".utf8))
        await model.refresh()
        check(model.snapshot!.text.contains("Active snapshot") && model.snapshot!.text.contains("No finish record"))
        try handle.truncate(atOffset: offset); try handle.close()
        let row: CoreJSON = .object(["domain": .string("shell-zsh"), "conformity": .string("verified"),
            "predicate": .string("setting_declaration"), "item_id": .string("PRIVATE_MARKER"), "support": .string("supported")])
        _ = try send(10, "result", ["verification": .object(["status": .string("complete"),
            "verified_count": .integer(1500), "selected_count": .integer(1500), "details": .object(["status": .string("complete"),
                "verification_records": .array(Array(repeating: row, count: 1500))])])])
        let end = try send(21, "completed")
        let outcome = CoreProcessOutcome(terminal: end, exitCode: 0, signalled: false, error: nil,
            stderr: CoreStderrDiagnostics(), cancellationRequested: false, processLaunched: true)
        check(await log.finish(outcome, error: nil) == .incomplete)
        let page = try await store.page(log.id)
        var important = OperationLogReport()
        for record in page.records { important.receive(record) }
        check(page.atEnd && !page.damaged && important.truncated && important.incomplete)
        check(OperationLogPresentation.verificationValue(important.checkedFinish) == "Complete")
        check(OperationLogPresentation.verificationValue(page.records.last) == "Complete")
        await model.refresh()
        let saved = model.snapshot!.text
        for value in ["Process Result: Completed", "Verification status: complete", "Verification verified_count: 1500",
                      "Log truncation: Truncated", "Log completeness: Incomplete", "Retained records checked"] {
            check(saved.contains(value))
        }
        check(!saved.contains("not_run") && !saved.contains("PRIVATE_MARKER"))
        var lines = try Data(contentsOf: url).split(separator: 10).map { Data($0) }
        check(String(decoding: lines[2], as: UTF8.self).contains("phase_started"))
        lines.remove(at: 2)
        try lines.reduce(into: Data()) { $0.append($1); $0.append(10) }.write(to: url)
        await model.refresh()
        let damaged = model.snapshot!.text
        check(damaged.contains("Log damage: Detected") && damaged.contains("Process Result: Unknown"))
        check(!damaged.contains("Log completeness: Complete") && !damaged.contains("Journal integrity: Retained"))
        model.close()
        print("PASS: active partial line, oversized terminal evidence in Important, All and report, deleted middle record invalidates proof")
    }

    static func summaryScopeChecks() {
        let id = UUID()
        var result = event(4, "result")
        result.evidence = [OperationLogFacts(codes: ["section": "summary"], counts: ["selected_domains": 3,
                                    "selected_items": 82, "secure_identity_count": 1])]
        let prepare = makeReport([header(id, operation: .capturePrepare), result, finish(verification: "not_applicable")], id: id).text
        check(prepare.contains("Selection selected_items: 82") && !prepare.contains("Execution selected"))
        var comparison = event(14, "result")
        comparison.evidence = [
            OperationLogFacts(codes: ["section": "comparison", "verdict": "differences_detected"], counts: ["matching": 5, "differing": 2]),
            OperationLogFacts(codes: ["section": "verification", "status": "complete"], counts: ["selected_count": 3, "verified_count": 2, "mismatch_count": 1])]
        let checkReport = makeReport([header(id, operation: .environmentCompare), comparison, finish()], id: id).text
        check(checkReport.contains("Comparison matching: 5") && checkReport.contains("Verification selected_count: 3"))
        check(!checkReport.contains("Execution matching") && !checkReport.contains("Verification matching"))
        for facts in [
            OperationLogFacts(codes: ["section": "comparison", "verdict": "no_differences_detected"],
                              counts: ["matching": 1], flags: ["also_incomplete": true]),
            OperationLogFacts(codes: ["section": "comparison", "verdict": "incomplete"],
                              counts: ["unverified": 1, "unsupported": 1, "unknown_difference": 1])
        ] {
            let report = makeReport([header(id, operation: .environmentCompare), event(1, "result", facts), finish()], id: id).text
            check(report.contains("Conflicting comparison evidence") && !report.contains("Comparison verdict:"))
        }
        let conflict = makeReport([header(id), result, comparison, finish()], id: id).text
        check(conflict.contains("Conflicting result evidence") && conflict.contains("Terminal validity: Invalid"))
        check(!conflict.contains("Selection selected_items:") && !conflict.contains("Verification selected_count:"))
        var plan = event(1, "result", OperationLogFacts(counts: ["error_count": 2]))
        plan.evidence = [OperationLogFacts(codes: ["section": "plan"], counts: ["planned_count": 7, "manual_count": 4, "auxiliary_count": 2])]
        let planned = makeReport([header(id, operation: .restorePrepare), plan, finish(verification: "not_applicable")], id: id).text
        check(planned.contains("Planned work planned_count: 7") && planned.contains("Manual installation manual_count: 4"))
        check(planned.contains("Auxiliary actions auxiliary_count: 2") && planned.contains("Planned work error_count: 2"))
        check(!planned.contains("Execution error_count"))
        var cancellation = finish("failed", verification: "not_applicable")
        cancellation.exitCode = 130; cancellation.runtimeError = "cancelled"
        let stopped = makeReport([header(id, operation: .restorePrepare), plan,
            event(5, "failed", OperationLogFacts(codes: ["code": "cancelled"])), cancellation], id: id).text
        check(stopped.contains("Process Result: Cancelled") && !stopped.contains("Conflicting result evidence"))
        check(!stopped.contains("Planned work planned_count:") && !stopped.contains("Manual installation manual_count:"))
        var flood = DiagnosticReportBuilder(id: id, environment: environment, date: time)
        flood.receive(header(id))
        for index in 1...1500 {
            flood.receive(event(index, "operation_record", OperationLogFacts(codes: ["domain": "shell-zsh", "action": "restore",
                "outcome": "failure", "reason": "shell_preflight_target_changed"])))
        }
        flood.receive(event(1502, "operation_record", OperationLogFacts(codes: ["domain": "vscode-settings", "outcome": "failure",
            "reason": "vscode_settings_staging_metadata_copy_failed", "effect_scope": "target", "effect_status": "not_committed"])))
        var failed = event(1504, "failed", OperationLogFacts(codes: ["code": "bootstrap_failed"],
                    counts: ["error_count": 3], flags: ["publication_occurred": true]))
        failed.evidence = [OperationLogFacts(codes: ["section": "verification", "status": "incomplete"], counts: ["error_count": 1]),
                           OperationLogFacts(codes: ["section": "operation_records"], counts: ["manual_count": 2, "failed_count": 3])]
        flood.receive(failed)
        var end = finish("failed", verification: "incomplete", details: "truncated")
        end.droppedEvents = 37
        flood.receive(end)
        let capped = flood.snapshot()
        let lead = capped.text.components(separatedBy: "Chronology (")[0]
        for token in ["Report chronology capped:", "Evidence summary capped:", "Log dropped: 37", "Log completeness: Incomplete",
                      "reason=vscode_settings_staging_metadata_copy_failed", "effect_status=not_committed",
                      "Verification status: incomplete", "Verification details completeness: truncated", "Execution error_count: 3",
                      "Verification error_count: 1", "Manual installation manual_count: 2", "publication_occurred: true"] {
            check(lead.contains(token))
        }
        check(capped.utf8.count <= DiagnosticReportBuilder.maximumBytes && !lead.contains("Verification selected_count:"))
        print("PASS: schema 2 report retains late independent causes, losses and separate counter units before chronology")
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
        try write([header(id, operation: .environmentCompare), event(1, "started"),
                   event(4, "result"), event(8, "completed"), finish()], to: url)
        try await Task.sleep(for: .milliseconds(50))
        check(model.snapshot!.utf8 == original.utf8)
        await model.refresh()
        check(model.snapshot!.utf8 != original.utf8 && model.snapshot!.text.contains("Process Result: Completed"))
        check(model.snapshot!.text.contains("Journal integrity: Unavailable for legacy schema 1"))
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
    typealias Payload = [String: Any]
    struct Reopened {
        let history: OperationLogHistory
        let important: [String]
        let all: [String]
        let report: String
        let records: [OperationLogRecord]
        var lead: String { report.components(separatedBy: "Chronology (")[0] }
    }

    // The scenario owns its private files. Each reader opens the same operation
    // afresh. Preserve the exact bytes selected for preview, Copy and Save.
    @MainActor static func replay(_ request: CoreRequest, _ rows: [(String, Payload)], exit: Int32 = 0,
                                  limits: OperationLogLimits = .init(), paced: Bool = false,
                                  saveExample: String? = nil, wireData: Data? = nil) async throws -> Reopened {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("reopen-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let store = OperationLogStore(directory: root, limits: limits)
        let log = store.begin(request, coreVersion: "3.4.0")
        var stream = CoreEventStream(operationID: request.operationID, operation: request.command.operation)
        if let wireData { try stream.append(wireData) { log.receive($0) } }
        for (index, row) in rows.enumerated() {
            if row.0 == "stop" { log.client(.gracefulStopDelivered); continue }
            let wire = try JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": request.operationID,
                "sequence": index + 1, "type": row.0, "data": row.1]) + Data([10])
            try stream.append(wire) { log.receive($0) }
            if paced { _ = try await store.read(log.id) }
        }
        let end = try stream.finish(exitCode: exit, signalled: false)
        let outcome = CoreProcessOutcome(terminal: end, exitCode: exit, signalled: false, error: nil,
            stderr: CoreStderrDiagnostics(), cancellationRequested: false, processLaunched: true)
        let status = await log.finish(outcome, error: end.code.map(CoreRuntimeError.coreFailure))
        return try await reopen(request, id: log.id, root: root, terminal: end.type, status: status, limits: limits, saveExample: saveExample)
    }

    @MainActor static func reopen(_ request: CoreRequest, id: UUID, root: URL, terminal: String, status: OperationLogStatus,
                                  limits: OperationLogLimits, saveExample: String?) async throws -> Reopened {
        let fm = FileManager.default
        let file = root.appendingPathComponent(id.uuidString + ".jsonl")
        let bytes = try Data(contentsOf: file)
        check(bytes.count <= limits.fileBytes && !String(decoding: bytes, as: UTF8.self).contains("PRIVATE_"))
        let reader = OperationLogStore(directory: root, limits: limits)
        guard let history = try await reader.history().first(where: { $0.id == id }) else { throw CocoaError(.fileReadUnknown) }
        let saved = try await reader.read(id)
        check(!saved.damaged && saved.checkedFinish?.terminalValid == true && status != .unavailable)
        let viewer = OperationLogViewerModel(store: reader, target: nil)
        defer { viewer.close() }
        viewer.select(id, fromBeginning: true)
        await viewer.load()
        for _ in 0..<4 where viewer.hasMore { await viewer.load() }
        await viewer.waitForReport()
        check(viewer.selectedID == id && !viewer.unavailable && viewer.finish?.eventType == terminal)
        let model = DiagnosticReportModel(id: id, store: reader, environment: environment)
        defer { model.close() }
        await model.refresh()
        let snapshot = model.snapshot!
        check(snapshot.text.contains(request.operationID) && !snapshot.text.contains("PRIVATE_"))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        check(model.copy(to: board) && board.data(forType: .string) == snapshot.utf8)
        let output = root.appendingPathComponent("saved.txt")
        await model.save(to: output)
        check(try Data(contentsOf: output) == snapshot.utf8 && model.snapshot?.utf8 == snapshot.utf8)
        if let name = saveExample, let folder = ProcessInfo.processInfo.environment["MACSEED_DIAGNOSTIC_EXAMPLES"] {
            let path = URL(fileURLWithPath: folder).appendingPathComponent(name + ".txt")
            try snapshot.utf8.write(to: path, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        }
        return Reopened(history: history, important: OperationLogPresentation.importantIssues(viewer.report),
            all: viewer.rows.flatMap { OperationLogPresentation.details($0.record) },
            report: snapshot.text, records: saved.records)
    }

    // Transport fixture as in CoreRuntimeTests. The child replays the generated
    // V1 bytes once. Result, storage and the viewer all follow this one request.
    @MainActor static func mixedRestore(_ request: CoreRequest, root: URL, wire: Data,
                                         scenario: String, expected: [String]) async throws {
        let success = scenario == "mixed-restore-success", unknown = scenario == "mixed-restore-unknown"
        let late = scenario == "mixed-restore-late"
        let forbidden = ["PRIVATE_", "https://", "anon-", "/Users/", planID, "safe to retry", "safe to delete",
                         "retry now", "run Rebuild again", "cleanup allowed"] +
            (success ? ["Safe continuation"] : ["target_published=true", "Process Result: Completed", "selected_requirements_verified"]) +
            (unknown ? ["Execution executed_count:", "Verification verified_count:", "publication_occurred:",
                        "backup_published=", "eligible_at_inspection=", "Verification status: not_run"] : [])
        let core = root.appendingPathComponent("fixture")
        for path in ["modules/core/application-interface", "config"] {
            try FileManager.default.createDirectory(at: core.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for name in ["modules/core/application-interface/core.py", "config/toolkit.conf", "bootstrap.sh"] {
            try Data().write(to: core.appendingPathComponent(name))
        }
        try wire.write(to: core.appendingPathComponent("events"))
        let script = "#!/bin/bash\n/bin/cat >/dev/null\n/bin/cat events\nexit \(success ? 0 : 2)\n"
        try script.write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        let location = CoreLocation(root: core, python: URL(fileURLWithPath: "/usr/bin/python3"), home: root, temporaryBase: root)
        let directory = root.appendingPathComponent("journal")
        let runtime = CoreRuntime(operationLogs: OperationLogStore(directory: directory))
        runtime.start(request, location: location)
        await runtime.waitForCompletion()
        guard let reference = runtime.operationLogReferences[.restoreExecute],
              let terminal = runtime.termination?.terminal else { throw CocoaError(.fileReadUnknown) }
        let payload = runtime.latestResult?.data ?? terminal.data
        let result = RestoreExecutionPresentation(runtime: runtime, payload: payload, expectedID: planID)
        let summary = RestoreVerificationSummary(payload: payload)
        let trace = try await reopen(request, id: reference.id, root: directory, terminal: terminal.type,
            status: runtime.operationLogStatus, limits: .init(), saveExample: scenario == "mixed-restore-d" ? scenario : nil)
        check(reference.operationID == request.operationID && result.operationID == reference.operationID &&
            trace.history.header.operationID?.uuidString == result.operationID)
        check(trace.history.finish?.exitCode == (success ? 0 : 2) && trace.history.incomplete == late)
        for value in expected where !trace.lead.contains(value) {
            print("FAIL: \(scenario) missing \(value)")
            throw CocoaError(.fileReadCorruptFile)
        }
        check(forbidden.allSatisfy { !trace.report.localizedCaseInsensitiveContains($0) })
        if success {
            check(result.outcome == .clean && summary.selectionVerified && summary.verified == 2 && trace.important.isEmpty)
        } else if unknown {
            check(result.outcome == .interrupted && !summary.selectionVerified && summary.verified == nil)
        } else {
            check(result.outcome == .failedAfterMutation && summary.status == "complete" && !summary.executionConsistent)
            check(summary.verified == (late ? 90 : 1) && summary.mismatch == 1)
            for cause in ["shell_preflight_target_changed", "vscode_settings_staging_metadata_copy_mismatch"] {
                check(result.details.contains { $0.reason == cause } && trace.important.contains { $0.contains(cause) })
                check(trace.all.contains("reason: " + cause))
            }
            let rows = trace.records.compactMap(\.facts)
            check(trace.records.lastIndex { $0.eventType == "operation_record" }! <
                trace.records.firstIndex { $0.eventType == "verification_record" }!)
            check(trace.lead.contains("This snapshot does not authorize recovery, cleanup or execution."))
            let shell = rows.first { $0.codes["reason"] == "shell_preflight_target_changed" }
            let owner = shell?.references["item_id"]
            check(owner != nil && shell?.codes["outcome"] == "failure")
            check(rows.contains { $0.references["item_id"] == owner && $0.codes["predicate"] == "setting_declaration" &&
                $0.codes["conformity"] == "verified" })
            check(trace.report.contains("conformity=verified; domain=shell-zsh; predicate=setting_declaration"))
            check(trace.important.contains { $0.contains("backup_published") && $0.contains("target=not_committed") })
        }
        print("PASS: sanitized report \(scenario), same Runtime, Result, History, Important, All, Copy and Save")
    }

    @MainActor static func sshReviewHistory() async throws {
        let selection = CoreRestoreSelection(categories: ["ssh-configuration"], items: [:])
        let review = CoreCommand.sshRestoreReview(path: "/PRIVATE_BUNDLE", selection: selection, includeSecure: true)
        let compare = CoreCommand.secureRestoreCompare(path: "/PRIVATE_BUNDLE", preparedID: String(repeating: "b", count: 64), selection: selection)
        var failures: [String] = []
        for (command, value) in [(review, "reviewed"), (review, "PRIVATE_FOREIGN"), (compare, "reviewed")] {
            let trace = try await replay(CoreRequest(command), [("started", [:]), ("result", ["status": value]), ("completed", [:])])
            let expected = command.operation == .sshRestoreReview && value == "reviewed"
            if trace.history.incomplete == expected || trace.report.contains("status=reviewed") != expected ||
                trace.all.contains("status: reviewed") != expected { failures.append("SSH review \(command.operation), expected \(expected)") }
        }
        for (decision, disposition) in [("conflict", nil), ("conflict", "conflict"), ("import_required", nil), ("all_match", nil)] {
            var data: Payload = ["decision": decision, "source_fingerprint": "PRIVATE_VALUE", "include_secure": true]
            data["disposition"] = disposition
            let trace = try await replay(CoreRequest(compare), [("started", [:]),
                ("result", data),
                ("completed", ["status": "success"])])
            let issues = trace.important.filter { $0.contains("conflict") }
            check(trace.all.contains("decision: " + decision) && trace.report.contains("decision=" + decision))
            if issues.count != (decision == "conflict" ? 1 : 0) { failures.append("decision \(decision), Important \(issues.count)") }
        }
        if !failures.isEmpty { print("FAIL: " + failures.joined(separator: ", ")); throw CocoaError(.fileReadCorruptFile) }
        print("PASS: D SSH reviewed scoped to review, one conflict in Important, All and export")
    }

    static let planID = String(repeating: "a", count: 64)
    static func restoreRequest(secure: Bool = false) -> CoreRequest {
        CoreRequest(.restoreExecute(path: "/PRIVATE_INPUT", disabledGroups: [], includeSecure: secure, preparedID: planID))
    }

    // Only repository fixtures. Never inherit a user's home, scratch capability or preferences.
    static func fixtureData(_ script: String, arguments: [String] = []) throws -> Data {
        let process = Process(), pipe = Pipe()
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp")
            .appendingPathComponent("producers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", "-c", "import json, os, runpy, sys\nos.umask(0o077)\n" + script]
        process.arguments?.append(contentsOf: arguments)
        process.environment = ["HOME": root.path, "TMPDIR": root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
        return data
    }

    @MainActor static func actionUnits() async throws {
        let source = try fixtureData(#"""
        sys.path.insert(0, os.path.realpath('../../modules/core/application-interface'))
        import secure, reporting
        raw = b'E\t1\tPRIVATE_BINDING\tvalidated\t1\tsuccess\tmatch\nI\tPRIVATE_KEY\tverified\t2026-01-01T00:00:00Z\tmatch\tobservation\nEND\n'
        package = dict(secure.import_records(raw))
        ordinary = reporting.project(['operation','o:0','ssh-identities','secure-selection','import','success','match','',''])
        ordinary['domain'] = 'secure-ssh-identities'
        print(json.dumps([package['operation'], ordinary, package['verification']]))
        """#)
        let projected = try JSONSerialization.jsonObject(with: source) as! [Payload]
        let pair = Array(projected.prefix(2))
        var conflicts = pair
        conflicts[1]["outcome"] = "failure"
        let actions = (1...2).map { ["record_id": "o:\($0)", "domain": "workspace-folders", "action": "create_directory",
                                      "outcome": "success", "item_id": "PRIVATE_\($0)"] as Payload }
        var failed: [String] = []
        for (name, rows, status, count) in [("import", pair, "complete", 1), ("reversed", Array(pair.reversed()), "complete", 1),
                                            ("distinct", actions, "complete", 2),
                                            ("partial", [pair[0]], "partial", -1), ("contradiction", conflicts, "complete", -1)] {
            var details: Payload = ["status": status, "operation_records": rows]
            var verification: Payload = ["status": "incomplete"]
            if name == "import" {
                var identity = projected[2]
                identity["record_id"] = "v:0"; identity["item_id"] = "PRIVATE_PAIR"
                identity["predicate"] = "identity_pair_matches_package"
                details["verification_records"] = [projected[2], identity]
                verification = ["status": "complete", "verdict": "selected_requirements_verified",
                                "selected_count": 1, "verified_count": 1, "mismatch_count": 0, "unverified_count": 0,
                                "unresolved_count": 0, "warning_count": 0, "error_count": 0]
            }
            verification["details"] = details
            let data: Payload = ["verification": verification]
            let trace = try await replay(restoreRequest(secure: true), [("started", [:]), ("result", data), ("completed", [:])])
            let evidence = trace.records.first { $0.eventType == "result" }?.evidence ?? []
            check(evidence.filter { $0.codes["action"] != nil }.count == rows.count)
            let totals = evidence.first { $0.counts["executed_count"] != nil }?.counts
            if count >= 0 {
                check(totals?["operation_record_count"] == rows.count && trace.lead.contains("Execution operation_record_count: 2"))
            }
            if (totals?["executed_count"] ?? -1) != count ||
                (count >= 0 && !trace.report.contains("Execution executed_count: \(count)")) ||
                (count < 0 && trace.report.contains("Execution executed_count:")) { failed.append("\(name) \(totals ?? [:])") }
            if name == "import" {
                check(trace.report.contains("action=validate_and_import") && trace.report.contains("action=import"))
                check(trace.lead.contains("Verification verified_count: 1") && trace.lead.contains("Verification selected_count: 1"))
                check(trace.report.contains("predicate=identity_pair_matches_package") && trace.report.contains("predicate=identity_set_matches_package"))
                let payload = try JSONDecoder().decode([String: CoreJSON].self, from: JSONSerialization.data(withJSONObject: data))
                check(RestoreVerificationSummary(payload: payload).selectionVerified)
            } else { check(!trace.lead.contains("Verification verified_count:")) }
        }
        if !failed.isEmpty { print("FAIL: action units " + failed.joined(separator: ", ")); throw CocoaError(.fileReadCorruptFile) }
        print("PASS: D import receipts, two independent owners, partial and contradictory evidence")
    }

    @MainActor static func effectReceipts() async throws {
        let data = try fixtureData(#"""
        helpers = runpy.run_path('../../scripts/test-restore-prepare.py')
        rows = {m: [helpers['settings_publication_fixture'](m)] for m in ['backup', 'target', 'success']}
        for m in ['success', 'verify-fail', 'restart-fail', 'reread-fail']:
            rows['mac-' + m] = helpers['preference_effect_fixture'](m)
        for m in ['success', 'verify-fail', 'mkdir-fail']:
            rows['directory-' + m] = helpers['workspace_effect_fixture'](m)
        print(json.dumps(rows))
        """#)
        let scenarios = try JSONSerialization.jsonObject(with: data) as! [String: [Payload]]
        for (name, rows) in scenarios {
            let success = name.hasSuffix("success")
            let details: Payload = ["status": "complete", "operation_records": rows]
            var result: Payload = ["publication_occurred": true, "effect_scope": "configuration", "effect_status": "committed",
                                   "verification": ["status": "incomplete", "details": details] as Payload]
            if !success { result["code"] = "bootstrap_failed" }
            let trace = try await replay(restoreRequest(), [("started", [:])] + rows.map { ("operation_record", $0) } +
                (success ? [("result", result), ("completed", [:])] : [("failed", result)]), exit: success ? 0 : 2)
            let live = trace.records.filter { $0.eventType == "operation_record" }.compactMap(\.facts)
            let saved = trace.records.flatMap { $0.evidence ?? [] }.filter { $0.codes["action"] != nil }
            check(live.count == rows.count && saved.count == rows.count)
            for (row, facts) in zip(rows, live) {
                guard let owner = facts.references["record_id"],
                      let copy = saved.first(where: { $0.references["record_id"] == owner }) else { throw CocoaError(.fileReadCorruptFile) }
                check(facts.references["item_id"] != nil && facts.references == copy.references)
                for key in ["domain", "action", "outcome", "effect_scope", "effect_status", "reason"] {
                    if let value = row[key] as? String {
                        check(facts.codes[key] == value && copy.codes[key] == value && trace.report.contains(key + "=" + value))
                    }
                }
                for key in ["backup_published", "target_published", "postcheck_failed", "directory_created"] {
                    let flag = row[key] as? Bool
                    check(facts.flags[key] == flag && copy.flags[key] == flag)
                    if flag == true { check(trace.report.contains(key + "=true")) }
                }
            }
            check(trace.lead.contains("publication_occurred: true"))
            if name == "backup" { check(!trace.report.contains("target_published=true")) }
            if name == "mac-success" { check(trace.lead.contains("Execution executed_count: 1") && trace.lead.contains("Auxiliary actions auxiliary_count: 1")) }
        }
        print("PASS: D scoped Settings, preference, restart and ordinary folder evidence retained by owner")
    }

    @MainActor static func lateCauses() async throws {
        for next in [1_000_000_000, 999_999_999] {
            let request = restoreRequest()
            var stream = CoreEventStream(operationID: request.operationID, operation: .restoreExecute)
            func feed(_ number: Int, _ type: String) throws {
                let wire = try JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": request.operationID,
                    "sequence": number, "type": type, "data": [:]]) + Data([10])
                try stream.append(wire) { _ in }
            }
            try feed(1, "started")
            try feed(1_000_000_000, "execution_event")
            do { try feed(next, "execution_event"); check(false) } catch CoreRuntimeError.sequenceOrder {}
        }
        let shell = "shell_preflight_target_changed", settings = "vscode_settings_staging_metadata_copy_mismatch"
        let other = "shell_preflight_observation_failed"
        var failures: [String] = []
        for mode in ["disk", "reverse", "aggregate", "summary", "same-domain", "queue", "report", "nested", "effects"] {
            var limits = OperationLogLimits()
            if mode == "queue" { limits.pendingRecords = 1 }
            else if !["report", "nested", "effects"].contains(mode) {
                limits.recordBytes = 1024
                if mode == "aggregate" { limits.totalBytes = 8192 } else { limits.fileBytes = 8192 }
            }
            func fault(_ i: Int, _ reason: String) -> Payload {
                ["record_id": "o:\(i)", "item_id": "PRIVATE_ITEM_\(i)", "outcome": "failure", "reason": reason,
                 "action": reason == settings ? "replace_with_backup" : "restore",
                 "domain": reason == settings ? "vscode-settings" : "shell-zsh"]
            }
            let reverse = mode == "reverse"
            let same = ["same-domain", "report", "nested"].contains(mode)
            let first = reverse ? settings : shell, last = reverse ? shell : same ? other : settings
            var events: [(String, Payload)] = [("started", [:])]
            for i in 1...89 {
                var row = fault(i, first)
                if mode == "effects" { row["effect_status"] = "unknown" }
                events.append(("operation_record", row))
            }
            events.append(("operation_record", fault(90, last)))
            if same {
                var changed = fault(91, shell)
                changed["unknown_consequences"] = true
                events.append(("operation_record", changed))
            }
            events.append(("stop", [:]))
            var terminal: Payload = ["code": "bootstrap_failed", "publication_occurred": true]
            if mode == "summary" { terminal["operation_failures"] = [fault(1, first), fault(90, last)] }
            if mode == "nested" {
                terminal["operation_failures"] = events.filter { $0.0 == "operation_record" }.map(\.1)
                events = [("started", [:]), ("stop", [:])]
            }
            events.append(("failed", terminal))
            let trace = try await replay(restoreRequest(), events, exit: 2, limits: limits, paced: mode != "queue")
            let rows = mode == "nested" ? trace.records.flatMap { $0.evidence ?? [] } :
                trace.records.filter { $0.eventType == "operation_record" }.compactMap(\.facts)
            let losses = trace.history.finish?.losses ?? [:]
            if !trace.lead.contains("publication_occurred: true") || !trace.lead.contains("Stop evidence: gracefulStopDelivered") ||
                !trace.lead.contains("Process Result: Failed") { failures.append(mode + " control") }
            for reason in [first, last] where !rows.contains(where: { $0.codes["reason"] == reason }) ||
                !trace.lead.contains(reason) || !trace.all.contains("reason: " + reason) {
                failures.append("\(mode) \(reason) losses=\(losses)")
            }
            if same && !trace.lead.contains("unknown_consequences=true") { failures.append(mode + " consequence") }
            if !trace.important.contains(where: { $0.contains(last) }) { failures.append(mode + " Important") }
            if mode == "report" || mode == "effects" { check(trace.lead.contains("Evidence summary capped") && losses.isEmpty) }
            else if mode == "nested" { check(rows.count <= 20 && (losses["truncated"] ?? 0) > 0) }
            else if mode != "queue" {
                check(trace.history.incomplete && (losses["truncated"] ?? 0) >= (same ? 91 : 90) - rows.count)
            }
        }
        if !failures.isEmpty { print("FAIL: " + failures.joined(separator: ", ")); throw CocoaError(.fileReadCorruptFile) }
        print("PASS: D independent late causes and consequences, disk, aggregate, queue, report, controls and sequence order")
    }

    @MainActor static func comparisonInventory() async throws {
        let request = CoreRequest(.environmentCompare(generatedDirectory: "/PRIVATE_SOURCE", blueprintPath: nil))
        let wire = try fixtureData(#"""
        case = runpy.run_path('../../scripts/test-environment-compare.py')['CompareTests']()
        try:
            case.setUp()
            result, events = case.inventory_observation('damaged', sys.argv[1])
            sys.stdout.buffer.write(result.stdout)
        finally:
            case.doCleanups()
        """#, arguments: [request.operationID])
        let trace = try await replay(request, [], wireData: wire)
        let cause = "external_observation_native"
        guard String(decoding: wire, as: UTF8.self).contains(cause), trace.lead.contains(cause),
              trace.important.contains(where: { $0.contains(cause) }) else {
            print("FAIL: inventory child cause absent from Core or report")
            throw CocoaError(.fileReadCorruptFile)
        }
        check(trace.history.incomplete && trace.lead.contains("Process Result: Completed"))
        for fact in ["tool=homebrew", "probe=inventory", "native_exit_code=17", "observation_damaged=true",
                     "domain=homebrew-packages", "Comparison unverified: 1", "Verification unverified_count: 1"] {
            if !trace.report.contains(fact) { print("FAIL: missing inventory fact " + fact); throw CocoaError(.fileReadCorruptFile) }
        }
        check(!trace.report.contains("external_observation_deadline"))
        print("PASS: D Compare child observation through original V1, fresh History, Important and export")
    }

    @MainActor static func freshnessPairs() async throws {
        let keys = ["shell_observation", "settings_observation", "git_observation", "operation_predecessor",
                    "cask_predecessor", "ssh_approvals", "secure_destinations", "ssh_identity_dependencies"]
        let original = String(repeating: "1", count: 64), changed = String(repeating: "2", count: 64)
        let before = Dictionary(uniqueKeysWithValues: keys.map { ($0, original) })
        var failures: [String] = []
        for mode in keys + ["unchanged", "missing", "malformed", "foreign", "unmeasured"] {
            let request = CoreRequest(restoreRequest().command, expectedPlanComponents: mode == "missing" ? nil : before)
            let after = before.mapValues { mode == "malformed" ? "PRIVATE_DIGEST" : $0 }
            var components = mode == "unmeasured" ? [:] : after
            if keys.contains(mode) { components[mode] = changed }
            let checkPair = !["missing", "malformed", "foreign", "unmeasured"].contains(mode)
            let validation: Payload = ["check": "prepared_plan_id", "expected_id": mode == "foreign" ? changed : planID,
                                       "recomputed_id": changed, "components": components]
            let data: Payload = ["code": "stale_plan", "failure_class": "freshness", "freshness_check": "prepared_plan_id",
                                 "evidence_status": "unavailable", "delta_class": "unclassified", "plan_validation": validation]
            let trace = try await replay(request, [("started", [:]), ("failed", data)], exit: 2)
            let facts = trace.records.flatMap { $0.evidence ?? [] }.first { $0.codes["section"] == "plan_validation" }
            let flags = Dictionary(uniqueKeysWithValues: keys.map { ("changed_" + $0, mode == $0) })
            if facts?.flags != (checkPair ? flags : [:]) ||
                flags.contains(where: { trace.report.contains($0.key + "=" + String($0.value)) != checkPair }) {
                failures.append(mode)
            }
            check(!trace.report.contains(original) && !trace.report.contains(changed) && !trace.report.contains(planID))
            let bytes = String(decoding: try JSONEncoder().encode(trace.records), as: UTF8.self)
            check(!bytes.contains(original) && !bytes.contains(changed) && !bytes.contains(planID))
            check(trace.report.contains("delta_class=unclassified") && trace.report.contains("evidence_status=unavailable"))
            check(!trace.report.contains("operation_induced"))
        }
        if !failures.isEmpty { print("FAIL: missing comparison flags " + failures.joined(separator: ", ")); throw CocoaError(.fileReadCorruptFile) }
        for (checkName, domain) in [("shell_observation", "shell-zsh"), ("recovery", "orchestration"),
                                    ("recovery", "homebrew-casks"), ("secure_selection", "ssh-configuration"),
                                    ("secure_selection", "secure-ssh-identities")] {
            let data: Payload = ["code": checkName == "secure_selection" ? "stale_plan" : "preview_failed",
                                 "failure_class": "freshness", "freshness_check": checkName, "domain": domain,
                                 "delta_class": "changed", "evidence_status": "available"]
            let trace = try await replay(restoreRequest(), [("started", [:]), ("failed", data)], exit: 2)
            check(!trace.history.incomplete && trace.lead.contains("freshness_check=" + checkName) &&
                trace.lead.contains("domain=" + domain) && !trace.report.contains("operation_induced"))
        }
        print("PASS: D individual freshness pairs, absent, malformed and foreign baselines, no digests")
    }

    @MainActor static func main() {
        setbuf(stdout, nil)
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                if CommandLine.arguments.contains("--integrity-only") { try await integrityChecks(); exit(0) }
                try await lateCauses()
                try await freshnessPairs()
                try await comparisonInventory()
                try await effectReceipts()
                try await actionUnits()
                try await sshReviewHistory()
                contractChecks(); privacyChecks(); try reliabilityChecks(); try await causalProjectionChecks()
                summaryScopeChecks(); try await incidentReports(); try await integrityChecks()
                try await reopenedEvidenceChecks()
                if CommandLine.arguments.contains("--diagnostic-reliability-only") { exit(0) }
                try await storeAndSnapshotChecks(); try await performanceAndLifecycleChecks()
                print("PASS: DiagnosticReportTests"); exit(0)
            } catch { print("FAIL: DiagnosticReportTests: \(type(of: error))"); exit(1) }
        }
        app.run()
    }
}
