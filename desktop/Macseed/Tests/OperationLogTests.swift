import Foundation
import Darwin

@main struct OperationLogTests {
    static func check(_ condition: Bool, file: StaticString = #file, line: UInt = #line) {
        precondition(condition, file: file, line: line)
    }
    static func event(_ sequence: Int, _ type: String, _ data: [String: CoreJSON] = [:], id: String = "fixture") throws -> CoreEvent {
        try CoreEvent(line: JSONEncoder().encode(CoreJSON.object(["protocol_version": .integer(1), "operation_id": .string(id),
            "sequence": .integer(sequence), "type": .string(type), "data": .object(data)])))
    }
    static func outcome(_ terminal: CoreEvent? = nil, exit: Int32? = 0, error: CoreRuntimeError? = nil) -> CoreProcessOutcome {
        CoreProcessOutcome(terminal: terminal, exitCode: exit, signalled: false, error: error, stderr: CoreStderrDiagnostics(), cancellationRequested: false)
    }
    static func terminal() throws -> CoreEvent { try event(3, "completed") }
    static func logPath(_ directory: URL, _ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".jsonl") }
    static func newStore(_ root: URL, _ name: String, limits: OperationLogLimits = OperationLogLimits()) -> OperationLogStore {
        OperationLogStore(directory: root.appendingPathComponent(name), limits: limits)
    }
    static func request(_ operation: CoreCommand = .capturePrepare(selection: nil)) -> CoreRequest { CoreRequest(operation, operationID: "fixture") }
    static func raw(_ record: OperationLogRecord) throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        var data = try encoder.encode(record); data.append(10); return data
    }
    static func append(_ data: Data, to url: URL) throws {
        let file = try FileHandle(forWritingTo: url); defer { try? file.close() }
        try file.seekToEnd(); try file.write(contentsOf: data)
    }
    static func expectFailure(_ work: () async throws -> Void) async {
        do { try await work(); preconditionFailure("Unsafe storage accepted") } catch { }
    }

    static func sanitizerTests() throws {
        var sanitizer = OperationLogSanitizer()
        for (domain, status, reason) in [("shell-zsh", "present", "source_partial"), ("vscode-workspaces", "unavailable", "no_supported_items")] {
            let record = sanitizer.event(try event(1, "capture_category", ["domain": .string(domain), "status": .string(status), "reason": .string(reason),
                "source": .string("PRIVATE_SHELL_CONTENT"), "path": .string("/Users/private/file")]), at: Date())
            check(record.omitted == false && record.facts?.codes["reason"] == reason)
            let text = String(decoding: try raw(record), as: UTF8.self)
            check(!text.contains("PRIVATE_SHELL_CONTENT") && !text.contains("/Users/private"))
        }
        for code in ["invalid_workspace_selection", "workspace_dependency_missing", "workspace_path_conflict", "capture_source_unavailable"] {
            check(OperationLogSanitizer.runtimeCode(.coreFailure(code)) == code)
            let record = sanitizer.event(try event(1, "failed", ["code": .string(code),
                "publication_occurred": .bool(false), "path": .string("/Users/private/worktree"),
                "remote": .string("https://example.invalid/private-repo"), "selection": .string("private-selection")]), at: Date())
            check(record.facts?.codes["code"] == code && record.facts?.flags["publication_occurred"] == false)
            let text = String(decoding: try raw(record), as: UTF8.self)
            check(!text.contains("/Users/private") && !text.contains("private-repo") && !text.contains("private-selection"))
        }
        for reason in ["network_reset", "unknown"] {
            let secret = "https://marketplace.invalid/private?token=PRIVATE_VSCODE_SECRET"
            let record = sanitizer.event(try event(1, "operation_record", ["domain": .string("vscode-extensions"),
                "reason": .string(reason), "outcome": .string("failure"), "stderr": .string(secret),
                "stdout": .string(secret), "profile": .string("/Users/private/Code"), "exit_code": .integer(42)]), at: Date())
            check(record.facts?.codes["reason"] == reason && record.facts?.codes["outcome"] == "failure")
            let text = String(decoding: try raw(record), as: UTF8.self)
            check(!text.contains(secret) && !text.contains("/Users/private") && !text.contains("exit_code"))
        }
        for reason in ["provider_conflict", "manual_installation_required", "launcher_destination_conflict", "launcher_inspection_failed", "launcher_install_failed", "launcher_verification_failed"] {
            let record = sanitizer.event(try event(1, "operation_record", ["domain": .string("launcher"), "reason": .string(reason)]), at: Date())
            check(record.facts?.codes["reason"] == reason)
        }
        let secret = "fixture-secret-token-user-repository"
        let data: [String: CoreJSON] = ["phase": .string("verification"), "domain": .string("git-repositories"),
            "item_id": .string("/Users/" + secret), "record_id": .string(secret), "code": .string("observation_failed"),
            "reason": .string(secret), "outcome": .string("failure"), "username": .string(secret),
            "stdout": .string(secret), "environment": .object(["TOKEN": .string(secret)]), "unknown": .object(["nested": .string(secret)]),
            "verification": .object(["status": .string("partial"), "verdict": .string("incomplete"), "verified_count": .integer(4),
                "unverified_count": .integer(2), "warning_count": .integer(-1), "details": .object(["status": .string("truncated"),
                    "verification_records": .array([.object(["item_id": .string(secret), "conformity": .string("unverified"),
                        "support": .string("unsupported"), "predicate": .string("identity_pair_matches_package"), "secret": .string(secret)])])])])]
        let projected = sanitizer.event(try event(1, "result", data), at: Date())
        let bytes = try raw(projected)
        let text = String(decoding: bytes, as: UTF8.self)
        check(!text.contains(secret) && !text.contains("/Users/") && !text.contains("TOKEN"))
        check(projected.facts?.codes["code"] == "observation_failed" && projected.facts?.codes["reason"] == nil)
        check(projected.evidence?.contains { $0.counts["verified_count"] == 4 && $0.counts["unverified_count"] == 2 } == true)
        check(projected.omitted == true && sanitizer.verificationStatus == "partial" && sanitizer.detailStatus == "truncated")
        let again = sanitizer.event(try event(2, "result", data), at: Date())
        var other = OperationLogSanitizer()
        let separate = other.event(try event(1, "result", data), at: Date())
        check(projected.facts?.references == again.facts?.references && projected.facts?.references != separate.facts?.references)
        check(sanitizer.event(try event(3, secret, data), at: Date()).client == .eventSkipped)
        let malformed = sanitizer.event(try event(4, "diagnostic_record", ["code": .array([.string(secret)]), "error_count": .string(secret), "ready": .integer(1)]), at: Date())
        check(malformed.omitted == true && malformed.facts?.codes.isEmpty == true && malformed.facts?.counts.isEmpty == true)
        let oversized = sanitizer.event(try event(5, "execution_event", ["item_id": .string(String(repeating: "x", count: 2048))]), at: Date())
        check(oversized.facts?.references.isEmpty == true && oversized.omitted == true)
        let many = sanitizer.event(try event(6, "result", ["verification_records": .array((0..<100).map { _ in .object(["code": .string("operation_failed")]) })]), at: Date())
        check(many.evidence?.count == 20 && many.omitted == true)
        var comparison = OperationLogSanitizer()
        _ = comparison.event(try event(7, "result", ["verification": .object(["status": .string("complete")]), "records": .object(["status": .string("partial")])]), at: Date())
        check(comparison.verificationStatus == "complete" && comparison.detailStatus == "partial")
        print("PASS: closed sanitizer, nested secrets, private aliases, invalid types/values, counts/reasons and bounded evidence")
    }

    static func producerFactsTests() throws {
        var sanitizer = OperationLogSanitizer()
        let marker = "PRIVATE_AUTH_TOKEN"
        // Core producer contracts from verification_result, secure._run_secure,
        // restore_resolution, homebrew_cask, prepared_restore and reporting.
        let predicates = ["workspace-folders": "directory", "git-repositories": "worktree",
            "vscode-workspaces": "folder_relationships", "vscode-extensions": "installed",
            "vscode-settings": "file_content", "homebrew-packages": "installed", "homebrew-casks": "installed",
            "app-store": "installed", "git-configuration": "direct_global_value", "ssh-configuration": "identity_references_qualified",
            "ssh-identities": "identity_pair_matches_package", "secure-ssh-identities": "identity_set_matches_package",
            "macos-dock": "stored_preference", "macos-finder": "stored_preference", "macos-trackpad": "stored_preference",
            "macos-windows": "stored_preference", "macos-keyboard": "stored_preference", "macos-screenshots": "stored_preference"]
        let shell = ["variable_declaration", "path_operation", "setting_declaration", "starship_configuration",
                     "initializer_declaration", "script_file", "function_definition", "alias_definition"]
        for (domain, predicate) in (predicates.map { ($0.key, $0.value) } + shell.map { ("shell-zsh", $0) }) {
            let item = try event(1, "verification_record", ["domain": .string(domain), "predicate": .string(predicate),
                "item_id": .string(marker), "support": .string("supported"), "conformity": .string("verified")])
            let record = sanitizer.event(item, at: Date())
            check(record.omitted == false && record.facts?.codes["predicate"] == predicate)
            check(record.facts?.codes["domain"] == domain && OperationLogSanitizer.valid(record))
        }
        let challenge: [String: CoreJSON] = ["kind": .string("ssh_key_unlock"), "attempt": .integer(2),
            "identity": .string(marker), "response": .string(marker), "challenge": .string(marker),
            "record_id": .string(marker), "code": .string("operation_failed")]
        for type in ["secure_challenge_waiting", "secure_retry_required"] {
            let record = sanitizer.event(try event(2, type, challenge), at: Date())
            check(record.kind == .event && record.omitted == false && record.eventType == type)
            check(record.facts == OperationLogFacts(codes: ["challenge_kind": "ssh_key_unlock"], counts: ["attempt": 2]))
            check(!String(decoding: try raw(record), as: UTF8.self).contains(marker))
        }
        let rejected = sanitizer.event(try event(3, "secure_retry_required",
            ["kind": .string(marker), "attempt": .integer(912345)]), at: Date())
        check(rejected.omitted == true && rejected.facts == OperationLogFacts())
        let old = sanitizer.event(try event(4, "secret_required"), at: Date())
        check(old.schema == 1 && OperationLogSanitizer.valid(old) && old.facts?.counts["attempt"] == nil)

        let observation: CoreJSON = .object(["tool": .string("git"), "probe": .string("repository"),
            "domain": .string("git-repositories"), "native_exit_code": .integer(128), "phase": .string("observation"),
            "reason": .string("external_observation_native"), "duration_ms": .integer(30), "quiescent": .bool(true)])
        let missing = sanitizer.event(try event(5, "failed", ["observation_status": .string("unavailable")]), at: Date())
        check(missing.omitted == true && missing.evidence == nil)
        let damaged = sanitizer.event(try event(6, "result", [
            "observation_diagnostics": .array([observation, .string(marker)] + Array(repeating: observation, count: 8))]), at: Date())
        check(damaged.omitted == true && damaged.facts?.flags["observation_damaged"] == true)
        check(damaged.facts?.flags["observation_truncated"] == true && damaged.evidence?.count == 8)
        check(damaged.evidence?.first?.counts["native_exit_code"] == 128 && OperationLogSanitizer.valid(damaged))

        let package = sanitizer.event(try event(7, "failed", ["code": .string("pkg_preparation_failed"),
            "diagnostic": .object(["stage": .string("payload_validation"), "reason": .string("requirements_unproven"),
                                     "predicate": .string("receipt_identity_mismatch"), "receipt": .string(marker)])]), at: Date())
        check(package.omitted == false && package.facts?.codes["code"] == "pkg_preparation_failed")
        check(package.evidence?.first?.codes == ["section": "diagnostic", "stage": "payload_validation",
            "reason": "requirements_unproven", "predicate": "receipt_identity_mismatch"])
        let recovery = sanitizer.event(try event(8, "result", ["readiness": .object([
            "operation_recovery": .object(["reason": .string("operation_collected"), "eligible": .bool(false)]),
            "cask_resource_reconciliation": .object(["state": .string("incomplete"),
                "reason": .string("native_failed_resources_released"), "owner": .string(marker)])])]), at: Date())
        check(recovery.omitted == false && recovery.evidence?.count == 3)
        check(recovery.evidence?.contains { $0.codes["recovery_reason"] == "operation_collected" && $0.flags["eligible_at_inspection"] == false } == true)
        check(recovery.evidence?.contains { $0.codes["resource_state"] == "incomplete" && $0.codes["recovery_reason"] == "native_failed_resources_released" } == true)
        let stale = sanitizer.event(try event(9, "failed", ["code": .string("stale_plan"), "plan_validation": .object([
            "check": .string("input_recheck"), "stage_changed_after_prepare": .bool(true), "expected_id": .string(marker),
            "components": .object(["bundle": .string(marker)])])]), at: Date())
        check(stale.evidence?.first?.codes["freshness_check"] == "input_recheck")
        check(stale.evidence?.first?.flags == ["stage_changed_after_prepare": true])
        let unknown = sanitizer.event(try event(10, "failed", ["external_lifecycle_cause": .string(marker),
            "effect_scope": .string(marker), "diagnostic": .object(["stage": .string(marker), "predicate": .string(marker)])]), at: Date())
        check(unknown.omitted == true && unknown.facts?.codes.isEmpty == true && unknown.evidence == nil)
        for record in [damaged, recovery, stale, package, unknown] {
            let bytes = try raw(record)
            check(OperationLogSanitizer.valid(record) && !String(decoding: bytes, as: UTF8.self).contains(marker))
        }
        print("PASS: domain predicates, bounded secure progress, partial observations, scoped PKG, recovery and freshness evidence")
    }

    static func diagnosticReliabilityTests() throws {
        try producerFactsTests()
        var sanitizer = OperationLogSanitizer()
        let blocked: CoreJSON = .object(["domain": .string("vscode-settings"), "disposition": .string("blocked"),
            "reason": .string("vscode_settings_recovery_pending")])
        let preview = sanitizer.event(try event(1, "result", ["plan": .array(Array(repeating: .object(
            ["disposition": .string("satisfied")]), count: 139) + [blocked])]), at: Date())
        check(preview.evidence?.first?.codes["reason"] == "vscode_settings_recovery_pending" && OperationLogSanitizer.valid(preview))
        for reason in ["vscode_settings_staging_metadata_copy_mismatch", "vscode_settings_staging_target_changed",
                       "vscode_settings_verification_uncertain", "vscode_settings_unsafe_backup_permissions"] {
            let failure = sanitizer.event(try event(2, "operation_record", ["domain": .string("vscode-settings"),
                "action": .string("replace_with_backup"), "outcome": .string("failure"), "reason": .string(reason)]), at: Date())
            check(failure.facts?.codes["reason"] == reason && OperationLogSanitizer.valid(failure))
        }
        let failures = ["shell_preflight_observation_failed", "shell_preflight_script_consent_required",
            "shell_preflight_target_changed", "shell_preflight_completion_install_unverified", "shell_function_restore_blocked",
            "shell_staging_metadata_copy_failed", "shell_staging_metadata_copy_mismatch", "shell_staging_target_changed",
            "shell_exchange_publication_uncertain", "shell_verification_publication_uncertain", "shell_verification_verification_failed",
            "shell_publication_uncertain", "shell_managed_source_prerequisite", "shell_dependency_prerequisite",
            "shell_source_prerequisite", "shell_startup_prerequisite", "source_absent", "source_excluded",
            "comparison_reporting_incomplete", "reference_invalid", "comparison_failed"]
        for reason in failures {
            let record = sanitizer.event(try event(1, "operation_record", ["reason": .string(reason),
                "domain": .string("shell-zsh"), "phase": .string("apply"), "outcome": .string("failure")]), at: Date())
            check(record.facts?.codes["reason"] == reason && record.facts?.codes["phase"] == "apply")
            check(record.facts?.codes["outcome"] == "failure" && OperationLogSanitizer.valid(record))
            check(OperationLogSanitizer.runtimeCode(.coreFailure(reason)) == reason)
        }
        for (status, mutation) in [("failed_before_mutation", false), ("failed_after_mutation_may_have_started", true)] {
            let record = sanitizer.event(try event(2, "failed", ["code": .string("bootstrap_failed"),
                "execution_status": .string(status), "target_mutation_may_have_started": .bool(mutation),
                "publication_occurred": .bool(true), "unknown_consequences": .bool(false)]), at: Date())
            check(record.facts?.codes["execution_status"] == status)
            check(record.facts?.flags["target_mutation_may_have_started"] == mutation)
            check(record.facts?.flags["publication_occurred"] == true && record.facts?.flags["unknown_consequences"] == false)
        }
        let privateValue = "shell_staging_PRIVATE_DEFINITION"
        let rejected = sanitizer.event(try event(3, "diagnostic_record", ["code": .string(privateValue),
            "domain": .string("private-domain"), "phase": .string("private-phase"),
            "reason": .string("shell_preflight_token_shaped_secret"), "stderr": .string(privateValue)]), at: Date())
        check(rejected.omitted == true && rejected.facts?.codes.isEmpty == true)
        check(!String(decoding: try raw(rejected), as: UTF8.self).contains(privateValue))

        let ordinary: [CoreJSON] = (0..<40).map { index in .object([
            "record_id": .string("v:\(index)"), "domain": .string(index == 39 ? "shell-zsh" : "workspace-folders"),
            "item_id": .string("/Users/private/\(index)"), "predicate": .string("alias_recovery"),
            "conformity": .string("verified"), "support": .string("supported")]) }
        let result = try event(4, "result", [
            "plan": .array((0..<40).map { _ in .object(["domain": .string("shell-zsh"), "action": .string("none"),
                "disposition": .string("satisfied"), "reason": .string("match")]) } + [
                .object(["domain": .string("shell-zsh"), "action": .string("none"), "disposition": .string("blocked"),
                         "reason": .string("shell_startup_prerequisite")])]),
            "verification": .object(["status": .string("complete"), "verified_count": .integer(40)]),
            "records": .object(["status": .string("complete"), "verification_records": .array(ordinary),
                "diagnostics": .array([.object(["record_id": .string("v:39"), "code": .string("observation_failed"),
                    "severity": .string("error"), "phase": .string("observation")])])])])
        let projected = sanitizer.event(result, at: Date())
        check(projected.omitted == true && projected.evidence?.count == 20 && OperationLogSanitizer.valid(projected))
        let diagnostic = projected.evidence!.first { $0.codes["section"] == "diagnostics" }!
        check(diagnostic.codes["domain"] == "shell-zsh" && diagnostic.codes["code"] == "observation_failed")
        check(projected.evidence!.contains { $0.codes["disposition"] == "blocked" && $0.codes["action"] == "none" })
        check(projected.evidence!.contains { $0.counts["verified_count"] == 40 })
        let firstOrdinary = projected.evidence!.firstIndex { $0.codes["disposition"] == "satisfied" || $0.codes["conformity"] == "verified" }!
        check(projected.evidence!.firstIndex(of: diagnostic)! < firstOrdinary)
        check(!projected.evidence!.contains { $0.codes["section"] == "verification_records" && $0.references["record_id"] == diagnostic.references["record_id"] })
        check(sanitizer.event(result, at: Date()).evidence == projected.evidence)
        check(!String(decoding: try raw(projected), as: UTF8.self).contains("/Users/private"))

        let owner = try event(5, "operation_record", ["record_id": .string("o:0"), "domain": .string("shell-zsh"),
            "outcome": .string("failure"), "reason": .string("shell_staging_metadata_copy_mismatch")])
        let finding = try event(6, "diagnostic_record", ["record_id": .string("o:0"),
            "code": .string("operation_failed"), "severity": .string("error"), "phase": .string("apply")])
        _ = sanitizer.event(owner, at: Date())
        check(sanitizer.event(finding, at: Date()).facts?.codes["domain"] == "shell-zsh")
        _ = sanitizer.event(try event(7, "operation_record", ["record_id": .string("o:0"), "domain": .string("workspace-folders")]), at: Date())
        check(sanitizer.event(finding, at: Date()).facts?.codes["domain"] == nil) // Conflicting owner is not guessed.
        var separate = OperationLogSanitizer()
        check(separate.event(finding, at: Date()).facts?.codes["domain"] == nil) // No cross-operation map.
        let saturated = separate.event(try event(8, "result", ["coverage_records": .array((0...8192).map { index in
            .object(["record_id": .string("c:\(index)"), "domain": .string("shell-zsh"), "disposition": .string("resolved")])
        })]), at: Date())
        check(saturated.omitted == true && saturated.evidence?.count == 20)
        let overflow = separate.event(try event(9, "diagnostic_record", ["record_id": .string("c:8192"), "code": .string("observation_failed")]), at: Date())
        check(overflow.facts?.codes["domain"] == nil)
        print("PASS: Shell/Check failure codes, distinct mutation outcomes, bounded priority evidence and unambiguous operation-local diagnostic domains")
    }

    static func storageTests(_ root: URL) async throws {
        let store = newStore(root, "private")
        let session = store.begin(request(), coreVersion: "3.4.0")
        session.receive(try event(1, "started"))
        session.receive(try event(2, "result", ["verification": .object(["status": .string("complete"), "details": .object(["status": .string("complete")])])]))
        session.receive(try terminal())
        let status = await session.finish(outcome(try terminal()), error: nil)
        check(status == .complete)
        let value = try await store.read(session.id)
        check(value.records.count == 5 && !value.incomplete)
        check(value.records.last?.terminalValid == true && value.records.last?.verificationStatus == "complete")
        let directoryPermissions = try FileManager.default.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as! NSNumber
        let filePermissions = try FileManager.default.attributesOfItem(atPath: logPath(store.directory, session.id).path)[.posixPermissions] as! NSNumber
        check(directoryPermissions.intValue == 0o700 && filePermissions.intValue == 0o600)
        let bytes = try Data(contentsOf: logPath(store.directory, session.id))
        check(bytes.split(separator: 10).allSatisfy { $0.count + 1 <= 16 * 1024 })
        check(!String(decoding: bytes, as: UTF8.self).contains("fixture")) // Arbitrary request IDs are not persisted.

        let invalid = UUID()
        try FileManager.default.createSymbolicLink(at: logPath(store.directory, invalid), withDestinationURL: logPath(store.directory, session.id))
        await expectFailure { _ = try await store.read(invalid) }
        try FileManager.default.removeItem(at: logPath(store.directory, invalid))
        let hardlink = UUID()
        check(link(logPath(store.directory, session.id).path, logPath(store.directory, hardlink).path) == 0)
        await expectFailure { _ = try await store.read(hardlink) }
        try FileManager.default.removeItem(at: logPath(store.directory, hardlink))
        check(chmod(logPath(store.directory, session.id).path, 0o644) == 0)
        await expectFailure { _ = try await store.read(session.id) }
        check(chmod(logPath(store.directory, session.id).path, 0o600) == 0)
        check(chmod(store.directory.path, 0o755) == 0)
        await expectFailure { _ = try await store.read(session.id) }
        check(chmod(store.directory.path, 0o700) == 0)

        let linkedDirectory = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: linkedDirectory, withDestinationURL: store.directory)
        let unsafe = OperationLogStore(directory: linkedDirectory).begin(request(), coreVersion: nil)
        check(await unsafe.finish(outcome(try terminal()), error: nil) == .unavailable)
        let publicDirectory = root.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: publicDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        check(chmod(publicDirectory.path, 0o755) == 0) // Independent of the runner's umask.
        let publicSession = OperationLogStore(directory: publicDirectory).begin(request(), coreVersion: nil)
        check(await publicSession.finish(outcome(try terminal()), error: nil) == .unavailable)
        let device = open("/dev/null", O_RDONLY); defer { Darwin.close(device) }
        do { try store.checkFile(device); preconditionFailure("Device accepted") } catch { }
        let rootOwned = open("/etc/hosts", O_RDONLY); defer { Darwin.close(rootOwned) }
        do { try store.checkFile(rootOwned); preconditionFailure("Foreign owner accepted") } catch { }
        print("PASS: 0700/0600, symlink/hardlink, foreign owner, non-regular file and public-directory protection")

        let interrupted = store.begin(request(), coreVersion: nil)
        interrupted.receive(try event(1, "started"))
        check(await interrupted.finish(outcome(nil, exit: 9, error: .interrupted), error: .interrupted) == .incomplete)
        let failed = try await store.read(interrupted.id)
        check(failed.records.last?.terminalValid == false && failed.records.last?.runtimeError == "interrupted")
        let writeFailure = store.begin(request(), coreVersion: nil)
        writeFailure.receive(try event(1, "started"))
        _ = try await store.read(writeFailure.id)
        check(chmod(logPath(store.directory, writeFailure.id).path, 0o400) == 0)
        check(await writeFailure.finish(outcome(try terminal()), error: nil) == .unavailable)
        check(chmod(logPath(store.directory, writeFailure.id).path, 0o600) == 0)
        check(try await store.read(writeFailure.id).incomplete)
        print("PASS: missing terminal/transport failure never produces a complete log")
    }

    static func reviewContextInTail(_ root: URL) async throws {
        let store = newStore(root, "review-tail")
        let session = store.begin(request(), coreVersion: nil)
        session.receive(try event(1, "started"))
        check(try await store.read(session.id).records.last?.eventType == "started")
        var wire = try Data(contentsOf: logPath(store.directory, session.id))
        _ = await session.finish(nil, error: .missingTerminal)
        var row = OperationLogRecord(.event, time: Date())
        row.schema = 2; row.eventType = "execution_event"
        for i in 2...400 { row.sequence = i; wire += try raw(row) }
        row.eventType = "result"; row.sequence = 401; row.facts = .init(codes: ["status": "reviewed"])
        wire += try raw(row)
        check(wire.count > 32 * 1024)
        try wire.write(to: logPath(store.directory, session.id))
        check(try await store.read(session.id).damaged)
        var page = try await store.page(session.id, tail: true)
        while !page.damaged && !page.atEnd { page = try await store.page(session.id, after: page.cursor) }
        guard page.damaged && !page.records.contains(where: { $0.facts?.codes["status"] == "reviewed" }) else {
            print("FAIL: foreign SSH status admitted by tail reader")
            throw CocoaError(.fileReadCorruptFile)
        }
        print("PASS: reviewed refused in a foreign operation even across tail pages")
    }

    static func parentIdentityTests(_ root: URL) async throws {
        let fm = FileManager.default
        for mode in ["stable", "replaced", "link"] {
            let store = newStore(root, "parent-" + mode)
            let session = store.begin(request(), coreVersion: nil)
            session.receive(try event(1, "started"))
            let initial = try await store.read(session.id)
            check(initial.records.last?.eventType == "started")
            let path = store.directory
            let original = mode == "stable" ? path : root.appendingPathComponent("original-" + mode)
            let file = logPath(original, session.id)
            var foreignHeader = initial.records[0]
            foreignHeader.storageID = UUID()
            let foreign = try raw(foreignHeader)
            var before = stat(), after = stat()
            check(lstat(path.path, &before) == 0)
            if mode != "stable" {
                try fm.moveItem(at: path, to: original)
                if mode == "link" {
                    try fm.createSymbolicLink(at: path, withDestinationURL: original)
                } else {
                    try fm.createDirectory(at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    try Data("foreign".utf8).write(to: path.appendingPathComponent("keep"))
                    let replacement = logPath(path, session.id)
                    try foreign.write(to: replacement, options: .withoutOverwriting)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: replacement.path)
                }
            }
            check(lstat(path.path, &after) == 0)
            check((before.st_dev == after.st_dev && before.st_ino == after.st_ino) == (mode == "stable"))
            let prefix = try Data(contentsOf: file)
            session.receive(try event(2, "result"))
            let end = try terminal()
            session.receive(end)
            let process = outcome(end)
            let status = await session.finish(process, error: nil)
            check(process.terminal?.type == "completed" && process.exitCode == 0)
            let reader = OperationLogStore(directory: path)
            if mode == "stable" {
                check(status == .complete)
                check(try await reader.history().map(\.id) == [session.id])
                check(try await reader.read(session.id).checkedFinish?.terminalValid == true)
            } else {
                if mode == "replaced" {
                    check(try await reader.history().isEmpty)
                    check(try Data(contentsOf: path.appendingPathComponent("keep")) == Data("foreign".utf8))
                    check(try Data(contentsOf: logPath(path, session.id)) == foreign)
                    await expectFailure { _ = try await reader.page(session.id) }
                } else { await expectFailure { _ = try await reader.history() } }
                await expectFailure { _ = try await reader.read(session.id) }
                print("Parent identity \(mode), process completed, log \(status), new reader cannot reopen")
                check(status == .unavailable)
                await expectFailure { _ = try await store.history() }
                await expectFailure { _ = try await store.read(session.id) }
                await expectFailure { _ = try await store.clearInactive() }
                check(try Data(contentsOf: file) == prefix)
            }
        }
        print("PASS: parent identity, stable reopen, detached and symlinked paths, independent operation")
    }

    static func integrityTests(_ root: URL) async throws {
        let store = newStore(root, "proof")
        let command = CoreCommand.restoreExecute(path: "/private/fixture", disabledGroups: [], includeSecure: false, preparedID: "fixture")
        let session = store.begin(request(command), coreVersion: "3.4.0")
        session.receive(try event(1, "started"))
        session.receive(try event(8, "execution_event", ["state": .string("started")]))
        session.receive(try event(21, "result", ["verification": .object(["status": .string("not_run"),
            "details": .object(["status": .string("not_run")])])]))
        let end = try event(31, "completed")
        session.receive(end)
        check(await session.finish(outcome(end), error: nil) == .complete)
        let url = logPath(store.directory, session.id)
        let bytes = try Data(contentsOf: url)
        var lines = bytes.split(separator: 10).map { Data($0) }
        let retained = try await store.read(session.id)
        check(!retained.incomplete && retained.records.allSatisfy { $0.schema == 2 })
        precondition(retained.records.last?.retainedRecords == 5, "Expected the header and four retained events, got \(retained.records.last?.retainedRecords ?? -1)")
        precondition(retained.records.last?.verificationStatus == "not_run", "Expected explicit not_run, got \(retained.records.last?.verificationStatus ?? "missing")")
        check(try await store.page(session.id).damaged == false)
        func replace(_ values: [Data]) throws {
            var data = Data()
            for value in values { data.append(value); data.append(10) }
            try data.write(to: url)
        }
        let original = lines
        for index in [1, 2, 3, 4] {
            lines = original; lines.remove(at: index)
            try replace(lines)
            let read = try await store.read(session.id)
            check(read.damaged && read.incomplete && read.records.first?.kind == .header && read.records.last?.kind != .finish)
            check(try await store.page(session.id).damaged)
            check(try await store.history().first?.incomplete == true)
        }
        try replace([original.first!, original.last!])
        check(try await store.read(session.id).damaged)
        try replace(Array(original.dropLast()))
        check(try await store.read(session.id).incomplete)
        // Keep the frame syntactically valid and the status code in range.
        for pair in [("\"exitCode\":0", "\"exitCode\":2"), ("\"terminalValid\":true", "\"terminalValid\":false"),
                     ("\"completed\"", "\"failed\""), ("\"signalled\":false", "\"signalled\":true,\"signalNumber\":9"),
                     ("\"retainedRecords\":5", "\"retainedRecords\":3"), ("\"droppedEvents\":0", "\"droppedEvents\":4")] {
            let damaged = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: pair.0, with: pair.1)
            check(Data(damaged.utf8) != bytes)
            try Data(damaged.utf8).write(to: url)
            check(try await store.read(session.id).damaged)
        }
        // Literal legacy history has no integrity declaration. A later reader
        // must never turn a historical synthesized fallback into evidence.
        var old = retained.records
        for index in old.indices { old[index].schema = 1 }
        old[5].retainedRecords = nil; old[5].integritySHA256 = nil; old[5].losses = nil
        try replace(try old.map { Data(try raw($0).dropLast()) })
        let legacy = try await store.read(session.id)
        check(!legacy.incomplete && legacy.records.last?.verificationStatus == "not_run")
        let resultIndex = old.firstIndex { $0.eventType == "result" }!
        check(old[resultIndex].evidence?.first?.codes["status"] == "not_run")
        old[resultIndex].evidence = nil
        try replace(try old.map { Data(try raw($0).dropLast()) })
        check(try await store.read(session.id).records.last?.verificationStatus == nil)
        let legacyBytes = try Data(contentsOf: url)
        var impossible = old
        var rejected = OperationLogRecord(.finish)
        rejected.processLaunched = false; rejected.terminalValid = false; rejected.runtimeError = "request_too_large"
        rejected.verificationStatus = "not_run"; rejected.detailStatus = "not_run"; rejected.incomplete = true
        impossible[5] = rejected
        try replace(try impossible.map { Data(try raw($0).dropLast()) })
        check(try await store.read(session.id).damaged)
        try legacyBytes.write(to: url)
        let later = OperationLogStore(directory: store.directory, now: { Date().addingTimeInterval(91 * 86400) })
        check(try await later.history().count == 1)
        check(try Data(contentsOf: url) == legacyBytes)
        old[1].schema = 3
        try replace(try old.map { Data(try raw($0).dropLast()) })
        check(try await store.read(session.id).damaged)
        old[0].schema = 3
        try replace(try old.map { Data(try raw($0).dropLast()) })
        await expectFailure { _ = try await store.read(session.id) }
        check(try await store.clearInactive() == 0 && FileManager.default.fileExists(atPath: url.path))
        print("PASS: schema 2 retained bytes, terminal, count and finish integrity, gapped V1, strict legacy and future rejection")

        let open = store.begin(request(command), coreVersion: nil)
        let first = try await store.page(open.id)
        check(first.active && first.atEnd)
        let partial = logPath(store.directory, open.id)
        try append(Data("{\"schema\":2".utf8), to: partial)
        let pending = try await store.page(open.id, after: first.cursor)
        check(pending.active && pending.atEnd && !pending.damaged && pending.records.isEmpty)
        check(pending.cursor.offset == first.cursor.offset)
        try append(Data("}\n".utf8), to: partial)
        check(try await store.page(open.id, after: pending.cursor).damaged)
        print("PASS: active partial line yields without spinning and completed malformed line is rejected")

        let failing = OperationLogStore(directory: root.appendingPathComponent("finish-sync"), syncFinishBody: { _ in -1 })
        let writer = failing.begin(request(command), coreVersion: nil)
        writer.receive(try event(1, "started"))
        writer.receive(try event(2, "result"))
        let completed = try terminal()
        writer.receive(completed)
        check(await writer.finish(outcome(completed), error: nil) == .unavailable)
        let partialFinish = try Data(contentsOf: logPath(failing.directory, writer.id))
        check(partialFinish.last != 10 && String(decoding: partialFinish, as: UTF8.self).contains("integritySHA256"))
        let prefix = try await failing.read(writer.id)
        check(prefix.damaged && prefix.incomplete && prefix.records.last?.eventType == "completed")
        check(try await failing.page(writer.id).damaged)
        print("PASS: failed finish synchronization preserves a safe prefix without a readable finish")
    }

    static func priorityTests(_ root: URL) async throws {
        let command = CoreCommand.restoreExecute(path: "/private/fixture", disabledGroups: [], includeSecure: false, preparedID: "fixture")
        for (index, status) in [nil, "not_run", "incomplete", "unavailable", "invalid", "not_applicable", "bad", "nonobject"].enumerated() {
            let store = newStore(root, "states\(index)")
            let session = store.begin(request(command), coreVersion: nil)
            session.receive(try event(1, "started"))
            session.receive(try event(2, "verification_record", ["conformity": .string("verified")]))
            var body: [String: CoreJSON] = [:]
            if let status {
                body["verification"] = .object(["status": .string(status), "details": .object(["status": .string("truncated")])])
            }
            if status == "nonobject" { body["verification"] = .array([]) }
            session.receive(try event(4, "result", body))
            let end = try event(7, "completed")
            session.receive(end)
            _ = await session.finish(outcome(end), error: nil)
            let saved = try await store.read(session.id)
            let invalid = status == "bad" || status == "nonobject" || status == "invalid"
            check(!saved.damaged && saved.records.last?.verificationStatus == (invalid ? "invalid" : status))
            if invalid { check(saved.records.last?.losses?["malformed"] == 1) }
            check(saved.records.last?.detailStatus == (status == nil || status == "nonobject" ? "partial" : "truncated"))
        }
        let marker = "PRIVATE_LOG_MARKER"
        let primary: [String: CoreJSON] = ["domain": .string("shell-zsh"), "action": .string("restore"), "outcome": .string("failure"),
            "record_id": .string("o:5"), "reason": .string("shell_preflight_target_changed"), "item_id": .string(marker)]
        var other = primary
        other["domain"] = .string("vscode-settings"); other["record_id"] = .string("o:10")
        other["reason"] = .string("vscode_settings_staging_uncertain")
        let many: [CoreJSON] = (0..<1500).map { i in
            .object(["domain": .string("shell-zsh"), "record_id": .string("v:\(i)"), "item_id": .string(marker),
                     "conformity": .string("verified"), "predicate": .string("alias_definition")])
        }
        var nested = CoreJSON.string(marker)
        for _ in 0..<12 { nested = .array([nested]) }
        for kind in ["queue", "disk", "aggregate", "bytes", "nodes", "depth", "dense"] {
            var limits = OperationLogLimits()
            if kind == "queue" { limits.pendingRecords = 1 }
            if kind == "bytes" { limits.pendingBytes = 512 }
            if kind == "disk" { limits.fileBytes = 8192; limits.recordBytes = 1024 }
            if kind == "aggregate" { limits.totalBytes = 8192; limits.recordBytes = 1024 }
            if kind == "dense" { limits.recordBytes = 1024 }
            let store = newStore(root, kind, limits: limits)
            if kind == "aggregate" {
                let previous = store.begin(request(command), coreVersion: nil)
                _ = await previous.finish(nil, error: .launchFailed(1), processLaunched: false)
                var legacy = try await store.read(previous.id).records
                legacy[0].schema = 1; legacy[1].schema = 1
                legacy[1].retainedRecords = nil; legacy[1].integritySHA256 = nil; legacy[1].losses = nil
                try (raw(legacy[0]) + raw(legacy[1])).write(to: logPath(store.directory, previous.id))
            }
            let session = store.begin(request(command), coreVersion: nil)
            session.receive(try event(1, "started"))
            for sequence in 2..<65 {
                session.receive(try event(sequence, "execution_event", ["state": .string("started")]))
                if kind == "disk" || kind == "aggregate" { _ = try await store.read(session.id) }
            }
            session.receive(try event(71, "operation_record", primary))
            session.receive(try event(73, "operation_record", other))
            session.client(.gracefulStopDelivered)
            if kind == "aggregate" {
                for sequence in 74..<90 { session.receive(try event(sequence, "operation_record", primary)) }
            }
            var body: [String: CoreJSON] = ["code": .string("bootstrap_failed"), "publication_occurred": .bool(true),
                "unknown_consequences": .bool(true),
                "verification": .object(["status": .string("complete"), "selected_count": .integer(1500),
                    "verified_count": .integer(1500), "details": .object(["status": .string("complete"),
                        "verification_records": .array(kind == "nodes" || kind == "disk" ? many : [])])])]
            if kind == "depth" { body["extra_private"] = nested }
            if kind == "dense" {
                for key in OperationLogSanitizer.flagKeys { body[key] = .bool(true) }
                for key in OperationLogSanitizer.countKeys { body[key] = .integer(1) }
            }
            if kind == "bytes" { body["extra_private"] = .string(String(repeating: marker, count: 10000)) }
            let end = try event(90, "failed", body)
            session.receive(end)
            check(await session.finish(outcome(end, exit: 2), error: .coreFailure("bootstrap_failed")) == .incomplete)
            let read = try await store.read(session.id)
            let finish = read.records.last
            check(!read.damaged && read.incomplete && finish?.terminalValid == true && finish?.verificationStatus == "complete")
            check(finish?.losses?.isEmpty == false)
            if kind == "dense" || kind == "nodes" { check((finish?.losses?["truncated"] ?? 0) > 0) }
            let terminal = read.records.first { $0.eventType == "failed" }
            check(terminal?.facts?.flags["publication_occurred"] == true && terminal?.facts?.flags["unknown_consequences"] == true)
            check(terminal?.evidence?.contains { $0.counts["verified_count"] == 1500 } == true)
            let domains = Set(read.records.compactMap { $0.facts?.codes["domain"] })
            check(domains.contains("shell-zsh") && domains.contains("vscode-settings"))
            check(read.records.contains { $0.client == .gracefulStopDelivered })
            let bytes = try Data(contentsOf: logPath(store.directory, session.id))
            check(bytes.count <= limits.fileBytes && !String(decoding: bytes, as: UTF8.self).contains(marker))
            print("PASS: independent causes, stop, process and Verification survive \(kind) limits")
        }
    }

    static func retentionSettingsTests(_ root: URL) async throws {
        let suite = "macseed.log.limit." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let limits = OperationLogLimits()
        check(limits.operations == 500 && limits.totalBytes == 256 * 1024 * 1024 && limits.retention == 90 * 86400)
        check(limits.recordBytes == 16384 && limits.fileBytes == 8388608)
        check(OperationLogHistoryLimit.choices == [100, 250, 500])
        check(OperationLogHistoryLimit.read(preferences) == 500)
        for invalid in [0, -1, 1, 99, 101, 501] {
            preferences.set(invalid, forKey: OperationLogHistoryLimit.key)
            check(OperationLogHistoryLimit.read(preferences) == 500)
        }
        for invalid: Any in ["bad", "100", 100.0, 250.5, true, [100]] as [Any] {
            preferences.set(invalid, forKey: OperationLogHistoryLimit.key)
            check(OperationLogHistoryLimit.read(preferences) == 500)
        }
        preferences.removeObject(forKey: OperationLogHistoryLimit.key)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func file(_ age: TimeInterval, _ size: Int, schema: Int? = 2, active: Bool = false) -> OperationLogFootprint {
            OperationLogFootprint(id: UUID(), device: 1, inode: 1, bytes: size,
                                  date: now.addingTimeInterval(-age), active: active, schema: schema)
        }
        let edge = file(limits.retention, 20)
        let expired = file(limits.retention + 1, 21)
        let legacy = file(limits.retention + 2, 22, schema: 1)
        let unknown = file(0, 23, schema: nil)
        let live = file(limits.retention + 3, 24, active: true)
        let plan = OperationLogRotation.plan([live, legacy, expired, edge, unknown], limits: limits, now: now)
        check(plan.fits && plan.removals == [expired])
        check(plan.remainingBytes == limits.totalBytes - limits.reserve - 89)
        let fullSize = (0..<32).map { file(TimeInterval(32 - $0), limits.fileBytes) }
        let exact = OperationLogRotation.plan(fullSize, limits: limits, now: now)
        check(exact.fits && exact.remainingBytes == 0 && exact.removals.isEmpty)
        let over = OperationLogRotation.plan(fullSize, limits: limits, now: now, bytes: 1)
        check(over.fits && over.removals == [fullSize[0]])
        var byteCap = limits
        byteCap.totalBytes = 42
        let younger = file(0, 22)
        check(OperationLogRotation.plan([edge, younger], limits: byteCap, now: now).removals.isEmpty)
        let oneOver = OperationLogRotation.plan([edge, younger], limits: byteCap, now: now, bytes: 1)
        check(oneOver.fits && oneOver.removals == [edge])
        let cannotFit = OperationLogRotation.plan([edge, unknown], limits: byteCap, now: now, bytes: 20)
        check(!cannotFit.fits && cannotFit.removals.isEmpty)
        var tight = limits
        // The small-store reserve is recomputed from totalBytes.
        tight.totalBytes = 2 * limits.recordBytes + live.bytes
        check(tight.totalBytes == tight.reserve + live.bytes)
        check(OperationLogRotation.plan([live], limits: tight, now: now, bytes: 1).fits == false)
        check(OperationLogRotation.plan([live], limits: tight, now: now, bytes: 1, finishing: live.id).fits)
        tight.operations = 1
        let impossible = OperationLogRotation.plan([legacy, expired], limits: tight, now: now, bytes: 1024, creating: true)
        check(!impossible.fits && impossible.removals.isEmpty)

        let path = root.appendingPathComponent("settings")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let writer = OperationLogStore(directory: path, historyPreferences: preferences, now: { now })
        let reader = OperationLogStore(directory: path, historyPreferences: preferences, now: { now })
        func seed(_ schema: Int, age: TimeInterval) throws -> UUID {
            let id = UUID()
            var header = OperationLogRecord(.header, time: now.addingTimeInterval(-age))
            header.storageID = id; header.operation = request().command.operation; header.schema = schema
            let url = logPath(path, id)
            try raw(header).write(to: url)
            check(chmod(url.path, 0o600) == 0)
            return id
        }
        func exists(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: logPath(path, id).path) }
        var ids = try (1...80).map { try seed(2, age: Double($0)) }
        check(try await reader.setHistoryLimit(100) == .saved)
        check(writer.historyLimit == 100 && ids.allSatisfy(exists))
        check(OperationLogStore(directory: path, historyPreferences: UserDefaults(suiteName: suite)!).historyLimit == 100)
        check(OperationLogStore(directory: path).historyLimit == 500)
        ids += try (81...100).map { try seed(2, age: Double($0)) }
        check(try await reader.history().map(\.id) == ids)
        let oldest = try seed(2, age: 101)
        check(try await reader.history().map(\.id) == ids)
        check(!exists(oldest))
        check(try await reader.setHistoryLimit(500) == .saved)
        let next = writer.begin(request(), coreVersion: nil)
        next.receive(try event(1, "started"))
        next.receive(try event(2, "result"))
        next.receive(try terminal())
        check(await next.finish(outcome(try terminal()), error: nil) == .complete)
        ids.insert(next.id, at: 0)
        check(try await reader.history().map(\.id) == ids)
        print("PASS: raising the limit to 500 preserves all 100 eligible journals and the next completed operation")
        ids += try (101...250).map { try seed(2, age: Double($0)) }
        // Cancel dismisses the notice, without a second call to the store.
        check(try await reader.setHistoryLimit(250) == .needsConfirmation)
        check(writer.historyLimit == 500 && ids.allSatisfy(exists))
        check(try await reader.history().map(\.id) == ids)
        check(try await reader.setHistoryLimit(250) == .needsConfirmation)
        check(try await reader.setHistoryLimit(250, confirmed: true) == .saved)
        check(writer.historyLimit == 250 && ids.allSatisfy(exists))
        let reopened = OperationLogStore(directory: path, historyPreferences: UserDefaults(suiteName: suite)!, now: { now })
        check(reopened.historyLimit == 250)
        check(try await reopened.history().map(\.id) == Array(ids.prefix(250)))
        check(!exists(ids.last!))
        check(try await reader.setHistoryLimit(500) == .saved)
        check(try await reopened.history().count == 250)
        check(try await reader.clearInactive() == 250)
        print("PASS: integer preferences, 80 to 100, 100/101, 251 to 250 cancel, confirmation, delayed cleanup and no resurrection")

        // Another writer may start while the confirmation sheet is open.
        for n in 1...99 { _ = try seed(1, age: Double(n)) }
        let locked = try seed(2, age: 100)
        let other = try seed(2, age: 101)
        check(try await reader.setHistoryLimit(100) == .needsConfirmation)
        let fd = open(logPath(path, locked).path, O_RDONLY | O_NOFOLLOW)
        check(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        check(try await reader.setHistoryLimit(100, confirmed: true) == .protectedLogs)
        check(writer.historyLimit == 500 && exists(locked) && exists(other))
        var constrained = limits
        constrained.operations = 99
        let crowded = OperationLogStore(directory: path, limits: constrained, now: { now })
        check(try await crowded.history().count == 101)
        let refused = crowded.begin(request(), coreVersion: nil)
        check(await refused.finish(nil, error: nil) == .unavailable)
        check(exists(locked) && exists(other))
        check(try await reader.clearInactive() == 100)
        check(exists(locked) && Darwin.close(fd) == 0)
        check(try await reader.clearInactive() == 1)
        print("PASS: protected count rechecked on confirmation, impossible reservations preserve readable history")

        await expectFailure { _ = try await reader.setHistoryLimit(101, confirmed: true) }
        check(writer.historyLimit == 500)
        var protected = [UUID]()
        for n in 0..<100 { protected.append(try seed(1, age: Double(n + 100) * 86400)) }
        let current = writer.begin(request(), coreVersion: nil)
        _ = try await writer.read(current.id)
        check(try await reader.history().count == 101)
        check(try await reader.setHistoryLimit(100, confirmed: true) == .protectedLogs)
        check(writer.historyLimit == 500)
        current.receive(try event(1, "started"))
        current.receive(try event(2, "result"))
        current.receive(try terminal())
        check(await current.finish(outcome(try terminal()), error: nil) == .complete)
        check(try await reader.read(current.id).checkedFinish?.terminalValid == true)
        check(try await reader.history().count == 101)
        check(try await reader.setHistoryLimit(100) == .protectedLogs)
        check(protected.allSatisfy(exists))
        check(try await reader.clearInactive() == 101)

        let past = try seed(2, age: limits.retention + 1)
        let boundary = try seed(2, age: limits.retention)
        var fresh = [UUID]()
        for n in 1...499 { fresh.append(try seed(2, age: TimeInterval(n))) }
        let full = try await reader.history()
        check(full.count == 500 && !exists(past) && full.last?.id == boundary)
        check(Set(full.map(\.id)).count == 500)
        let active = writer.begin(request(), coreVersion: nil)
        _ = try await writer.read(active.id)
        check(!exists(boundary) && exists(active.id) && fresh.allSatisfy(exists))
        check(try await reader.history().count == 500)
        check(try await reader.setHistoryLimit(250) == .needsConfirmation)
        check(writer.historyLimit == 500 && fresh.allSatisfy(exists))
        check(try await reader.setHistoryLimit(250, confirmed: true) == .saved)
        check(writer.historyLimit == 250 && fresh.allSatisfy(exists))
        let reduced = try await reader.history()
        check(reduced.map(\.id) == [active.id] + Array(fresh.prefix(249)))
        check(try await reader.setHistoryLimit(100, confirmed: true) == .saved)
        active.receive(try event(1, "started"))
        active.receive(try event(2, "result"))
        active.receive(try terminal())
        check(await active.finish(outcome(try terminal()), error: nil) == .complete)
        let persisted = OperationLogStore(directory: path, historyPreferences: UserDefaults(suiteName: suite)!, now: { now })
        check(persisted.historyLimit == 100)
        check(try await persisted.history().map(\.id) == [active.id] + Array(fresh.prefix(99)))
        check(try await persisted.read(active.id).checkedFinish?.terminalValid == true)
        check(try await reader.setHistoryLimit(500) == .saved)
        check(try await persisted.history().count == 100)
        check(try await reader.clearInactive() == 100)
        check(preferences.object(forKey: OperationLogHistoryLimit.key) as? Int == 500)
        print("PASS: history preferences, confirmation, protected journals, rotation at 500/250/100 and active finish")

        // The rotation clock is evaluated between enumeration and removal.
        // Substitute a byte-identical journal or lock with a different inode.
        for name in ["file", "lock"] {
            let folder = root.appendingPathComponent("swap-" + name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            var header = OperationLogRecord(.header, time: now.addingTimeInterval(-limits.retention - 1))
            header.storageID = UUID(); header.operation = .captureExecute; header.schema = 2
            let file = logPath(folder, header.storageID!)
            let data = try raw(header)
            try data.write(to: file)
            check(chmod(file.path, 0o600) == 0)
            let victim = name == "file" ? file : folder.appendingPathComponent(".store-lock")
            let original = folder.appendingPathComponent("held")
            let swapped = OperationLogStore(directory: folder, now: {
                try! FileManager.default.moveItem(at: victim, to: original)
                try! FileManager.default.copyItem(at: original, to: victim)
                return now
            })
            await expectFailure { _ = try await swapped.history() }
            check(try Data(contentsOf: file) == data)
            check(try Data(contentsOf: original) == Data(contentsOf: victim))
        }
        print("PASS: journal and store-lock replacements refused immediately before rotation")
    }

    static func capTests(_ root: URL) async throws {
        var limits = OperationLogLimits(); limits.fileBytes = 8192; limits.recordBytes = 1024; limits.totalBytes = 24 * 1024
        let store = newStore(root, "caps", limits: limits)
        let log = store.begin(request(), coreVersion: nil)
        // Waiting for each read tests disk caps independently of queue overflow.
        for sequence in 1...100 {
            log.receive(try event(sequence, "execution_event", ["state": .string("started"), "domain": .string("homebrew-casks")]))
            _ = try await store.read(log.id)
        }
        check(await log.finish(outcome(try terminal()), error: nil) == .incomplete)
        let value = try await store.read(log.id)
        check(value.records.contains { $0.client == .truncated } && value.records.last?.kind == .finish)
        check(try Data(contentsOf: logPath(store.directory, log.id)).count <= limits.fileBytes)
        check(value.records.allSatisfy { (try! raw($0)).count <= limits.recordBytes })

        var queueLimits = limits; queueLimits.pendingRecords = 0
        let queued = newStore(root, "queue", limits: queueLimits)
        let overflow = queued.begin(request(), coreVersion: nil)
        overflow.receive(try event(1, "started"))
        check(await overflow.finish(outcome(try terminal()), error: nil) == .incomplete)
        let lost = try await queued.read(overflow.id)
        check(lost.records.contains { $0.client == .eventSkipped } && lost.records.last?.droppedEvents == 1)
        print("PASS: file/record caps, explicit truncation, reserved finish and bounded ingress loss")

        var retentionLimits = limits; retentionLimits.operations = 2
        retentionLimits.retention = 30 * 86400
        let retention = newStore(root, "retention", limits: retentionLimits)
        let active = retention.begin(request(), coreVersion: nil)
        _ = try await retention.read(active.id)
        let secondStore = OperationLogStore(directory: retention.directory, limits: retentionLimits)
        let activeElsewhere = secondStore.begin(request(), coreVersion: nil)
        _ = try await secondStore.read(activeElsewhere.id)
        let refused = retention.begin(request(), coreVersion: nil)
        check(await refused.finish(outcome(try terminal()), error: nil) == .unavailable)
        check(FileManager.default.fileExists(atPath: logPath(retention.directory, active.id).path))
        _ = await active.finish(outcome(try terminal()), error: nil)
        _ = await activeElsewhere.finish(outcome(try terminal()), error: nil)
        let newest = retention.begin(request(), coreVersion: nil)
        _ = await newest.finish(outcome(try terminal()), error: nil)
        check(try await retention.history().count == 2)

        let expiredStore = OperationLogStore(directory: retention.directory, limits: retentionLimits, now: { Date().addingTimeInterval(31 * 24 * 60 * 60) })
        let foreign = retention.directory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: foreign)
        check(try await expiredStore.history().isEmpty)
        check(FileManager.default.fileExists(atPath: foreign.path))

        var totalLimits = limits; totalLimits.totalBytes = 5000
        let total = newStore(root, "total", limits: totalLimits)
        for _ in 0..<10 {
            let next = total.begin(request(), coreVersion: nil)
            for sequence in 1...5 { next.receive(try event(sequence, "started")); _ = try await total.read(next.id) }
            _ = await next.finish(outcome(try terminal()), error: nil)
        }
        let histories = try await total.history()
        let totalBytes = try histories.reduce(0) { try $0 + Data(contentsOf: logPath(total.directory, $1.id)).count }
        check(totalBytes <= totalLimits.totalBytes && histories.count < 10)
        print("PASS: retention, count/total caps, foreign-file preservation and cross-instance active protection")
    }

    static func crashTests(_ root: URL) async throws {
        let store = newStore(root, "crash")
        var session: OperationLogSession? = store.begin(request(), coreVersion: nil)
        let id = session!.id
        session!.receive(try event(1, "started"))
        let partial = try await store.read(id)
        check(partial.records.count == 2 && partial.incomplete)
        session = nil // No implicit finish on teardown/crash.
        try append(Data("{\"kind\":\"event\"".utf8), to: logPath(store.directory, id))
        let reopened = OperationLogStore(directory: store.directory)
        let value = try await reopened.read(id)
        check(value.damaged && value.incomplete && value.records.count == 2)
        let history = try await reopened.history()
        check(history.count == 1 && history[0].finish == nil && history[0].incomplete)
        let malformedSession = reopened.begin(request(), coreVersion: nil)
        _ = await malformedSession.finish(outcome(try terminal()), error: nil)
        try append(Data("{\"secret\":\"fixture-secret\"}\n".utf8), to: logPath(store.directory, malformedSession.id))
        let malformed = try await reopened.read(malformedSession.id)
        check(malformed.damaged && malformed.incomplete && malformed.records.last?.kind == .finish)
        print("PASS: progressive append, abandoned operation, crash-tail, malformed trailing records and restart history")
    }

    static func fixture(_ root: URL, body: String) throws -> CoreLocation {
        let core = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("modules/core/application-interface"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("config"), withIntermediateDirectories: true)
        for name in ["modules/core/application-interface/core.py", "config/toolkit.conf", "bootstrap.sh"] { try Data().write(to: core.appendingPathComponent(name)) }
        try body.write(to: core.appendingPathComponent("modules/core/application-interface/core.sh"), atomically: false, encoding: .utf8)
        let python = core.appendingPathComponent("python3")
        try "#!/bin/sh\nexit 0\n".write(to: python, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)
        return CoreLocation(root: core, python: python, home: root, temporaryBase: root)
    }
    @MainActor static func runtimeTests(_ root: URL) async throws {
        let store = newStore(root, "runtime")
        let commands: [CoreCommand] = [.capturePrepare(selection: nil),
            .captureExecute(selection: CoreCaptureSelection(categories: [], items: [:], secureIdentities: []), destination: "/private/destination", preparedID: "fixture"),
            .bundleInspect(path: "/private/input"), .restorePrepare(path: "/private/input", disabledGroups: [], includeSecure: false),
            .restoreExecute(path: "/private/input", disabledGroups: [], includeSecure: false, preparedID: "fixture"),
            .environmentCompareBundle(path: "/private/input")]
        for command in commands {
            let request = CoreRequest(command)
            var lines = [try event(1, "started", id: request.operationID)]
            for sequence in 2...301 { lines.append(try event(sequence, "execution_event", ["state": .string("started")], id: request.operationID)) }
            lines.append(try event(302, "result", ["publication_occurred": .bool(true), "verification": .object(["status": .string("partial")])], id: request.operationID))
            lines.append(try event(303, "completed", id: request.operationID))
            let text = lines.map { String(data: try! JSONEncoder().encode(CoreJSON.object($0.fields)), encoding: .utf8)! }.joined(separator: "\n")
            let location = try fixture(root, body: "#!/bin/bash\n/bin/cat >/dev/null\nprintf 'fixture-secret-stderr' >&2\n/bin/cat <<'EVENTS'\n" + text + "\nEVENTS\n")
            let runtime = CoreRuntime(operationLogs: store)
            runtime.start(request, location: location); await runtime.waitForCompletion()
            check(runtime.state == .completed && runtime.events.count == 256 && runtime.historyTruncated)
            check(runtime.latestResult?.sequence == 302 && runtime.publicationOccurred == true)
            let history = try await runtime.operationLogHistory()
            let saved = try await store.read(history.first { $0.header.operationID?.uuidString == request.operationID }!.id)
            // A burst may hit bounded ingress. Either all events precede ring eviction,
            // or their loss is explicitly recorded; the Core result is unaffected.
            let count = saved.records.filter { $0.kind == .event }.count
            check(count > 0 && (count == 303 || saved.incomplete))
            check(saved.records.contains { $0.kind == .event && $0.sequence == 1 })
            check(!String(decoding: try Data(contentsOf: logPath(store.directory, saved.records[0].storageID!)), as: UTF8.self).contains("fixture-secret"))
            let disabled = CoreRuntime(operationLogs: nil)
            disabled.start(request, location: location); await disabled.waitForCompletion()
            check(disabled.state == runtime.state && disabled.latestResult == runtime.latestResult && disabled.termination?.exitCode == runtime.termination?.exitCode)
        }
        let next = CoreRuntime(operationLogs: OperationLogStore(directory: store.directory))
        check(try await next.operationLogHistory().count == 6 && next.state == .idle && next.events.isEmpty)

        let brokenPath = root.appendingPathComponent("not-a-directory")
        try Data().write(to: brokenPath)
        let brokenStore = OperationLogStore(directory: brokenPath)
        let id = UUID().uuidString
        let lines = [try event(1, "started", id: id), try event(2, "result", id: id), try event(3, "completed", id: id)]
        let text = lines.map { String(data: try! JSONEncoder().encode(CoreJSON.object($0.fields)), encoding: .utf8)! }.joined(separator: "\n")
        let location = try fixture(root, body: "#!/bin/bash\n/bin/cat >/dev/null\n/bin/cat <<'EVENTS'\n" + text + "\nEVENTS\n")
        let failedStoreRuntime = CoreRuntime(operationLogs: brokenStore)
        failedStoreRuntime.start(CoreRequest(.capturePrepare(selection: nil), operationID: id), location: location)
        await failedStoreRuntime.waitForCompletion()
        check(failedStoreRuntime.state == .completed && failedStoreRuntime.operationLogStatus == .unavailable)

        let malformed = CoreRuntime(operationLogs: store)
        malformed.start(CoreRequest(.capturePrepare(selection: nil)), location: try fixture(root, body: "#!/bin/sh\nprintf 'fixture-secret-invalid-output\\n'\n"))
        await malformed.waitForCompletion()
        check(malformed.error == .malformedEvent && malformed.state == .failed && malformed.operationLogStatus == .incomplete)
        let malformedLog = try await store.read((try await store.history())[0].id)
        check(malformedLog.records.last?.runtimeError == "malformed_event" && malformedLog.records.last?.terminalValid == false)
        let missing = CoreRuntime(resolver: CoreLocationResolver(resources: nil), operationLogs: store)
        missing.start(CoreRequest(.restorePrepare(path: "/private/input", disabledGroups: [], includeSecure: false)))
        await missing.waitForCompletion()
        check(missing.error == .runtimeUnavailable && missing.operationLogStatus == .incomplete)
        try await cancellationTests(root, store: store)
        print("PASS: all requested Runtime operations, ring eviction, restart without retry, process-output exclusion and persistence failure independence")
    }
    @MainActor static func cancellationTests(_ root: URL, store: OperationLogStore) async throws {
        let runtime = CoreRuntime(operationLogs: store)
        let capsID = UUID().uuidString
        let caps = [try event(1, "started", id: capsID), try event(2, "result", ["protocol_version": .integer(1), "product_version": .string("3.4.0"),
            "operations": .array([.string("restore_execute")]), "features": .object(["homebrew_graceful_stop": .object(["version": .integer(1)])])], id: capsID), try event(3, "completed", id: capsID)]
        func encoded(_ value: CoreEvent) -> String { String(data: try! JSONEncoder().encode(CoreJSON.object(value.fields)), encoding: .utf8)! }
        let capsBody = "#!/bin/bash\n/bin/cat >/dev/null\n/bin/cat <<'EVENTS'\n" + caps.map(encoded).joined(separator: "\n") + "\nEVENTS\n"
        runtime.start(CoreRequest(.capabilities, operationID: capsID), location: try fixture(root, body: capsBody))
        await runtime.waitForCompletion()
        check(runtime.homebrewGracefulSupported && runtime.operationLogStatus == .inactive)
        let id = UUID().uuidString
        let started = encoded(try event(1, "started", id: id))
        let accepted = encoded(try event(2, "execution_event", ["state": .string("graceful_stop_accepted"), "domain": .string("orchestration")], id: id))
        let stopped = encoded(try event(3, "failed", ["code": .string("cancelled"), "unknown_consequences": .bool(false)], id: id))
        let body = "#!/bin/bash\n/bin/cat >/dev/null\nprintf '%s\\n' '" + started + "'\nIFS= read -r -n 1 control <&3\n[[ $control == S ]] || exit 2\nprintf '%s\\n' '" + accepted + "' '" + stopped + "'\nexit 130\n"
        runtime.start(CoreRequest(.restoreExecute(path: "/private/input", disabledGroups: [], includeSecure: false, preparedID: "fixture"), operationID: id), location: try fixture(root, body: body))
        let deadline = Date().addingTimeInterval(5)
        while runtime.events.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        check(runtime.state == .running)
        runtime.requestGracefulStop(); await runtime.waitForCompletion()
        check(runtime.state == .cancelled && runtime.termination?.exitCode == 130)
        let gracefulHistory = try await store.history()
        let graceful = try await store.read(gracefulHistory.first { $0.header.operationID?.uuidString == id }!.id)
        check(graceful.records[0].coreVersion == "3.4.0")
        check(graceful.records.contains { $0.client == .gracefulStopDelivered && $0.sequence == nil })
        check(graceful.records.contains { $0.facts?.codes["state"] == "graceful_stop_accepted" })
        check(graceful.records.last?.terminalValid == true && graceful.records.last?.runtimeError == nil)

        let forceID = UUID().uuidString
        let forceStarted = encoded(try event(1, "started", id: forceID))
        let forceBody = "#!/bin/bash\n/bin/cat >/dev/null\ntrap '' TERM\nprintf '%s\\n' '" + forceStarted + "'\nwhile true; do /bin/sleep 0.05; done\n"
        runtime.start(CoreRequest(.capturePrepare(selection: nil), operationID: forceID), location: try fixture(root, body: forceBody))
        while runtime.events.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        check(runtime.state == .running)
        runtime.cancel(); await runtime.waitForCompletion()
        check(runtime.error == .interrupted && runtime.termination?.signalled == true)
        let forceHistory = try await store.history()
        let force = try await store.read(forceHistory.first { $0.header.operationID?.uuidString == forceID }!.id)
        check(force.records.contains { $0.client == .forceStopRequested && $0.sequence == nil })
        check(force.records.last?.terminalValid == false && force.records.last?.signalNumber == SIGKILL && force.incomplete)
        print("PASS: capability/Core version, confirmed Graceful delivery/acceptance and Force Stop interruption without fabricated sequences")
    }
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        if CommandLine.arguments.contains("--diagnostic-reliability-only") { try diagnosticReliabilityTests(); return }
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"] ?? "/private/tmp",
            isDirectory: true).appendingPathComponent("macseed-operation-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--history-limit-only") {
            try await storageTests(root)
            try await capTests(root)
            try await retentionSettingsTests(root)
            return
        }
        try await parentIdentityTests(root)
        try await reviewContextInTail(root)
        try await integrityTests(root)
        try await priorityTests(root)
        if CommandLine.arguments.contains("--integrity-only") { return }
        try sanitizerTests()
        try diagnosticReliabilityTests()
        try await storageTests(root)
        try await capTests(root)
        try await retentionSettingsTests(root)
        try await crashTests(root)
        try await runtimeTests(root)
    }
}
