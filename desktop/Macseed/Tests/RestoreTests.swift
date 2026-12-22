import Foundation
import AppKit
import SwiftUI
import Vision
import CryptoKit

@main struct RestoreTests {
    @MainActor static func shellRecoveryCoreChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp/macseed-native-shell-recovery-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let setup = root.appendingPathComponent("setup.py")
        try write("""
        import os, shutil, sys
        from pathlib import Path
        repo, root = map(Path, sys.argv[1:])
        core, home, source, stage, tools = [root / name for name in ('core', 'home', 'source', 'stage', 'tools')]
        for path in (core, home, source, stage, tools): path.mkdir(mode=0o700)
        for name in ('modules', 'bootstrap.sh', 'config/toolkit.conf', 'scripts/install-bs.sh', 'bin/bs'):
            target=core/name; target.parent.mkdir(parents=True, exist_ok=True)
            if (repo/name).is_dir(): shutil.copytree(repo/name, target)
            else: shutil.copy2(repo/name, target)
        # Only external preflight tools are fixtures; Shell planning/Apply/Verify remain production.
        for name, body in [('curl','exit 0'), ('xcode-select','exit 0'), ('sw_vers','echo 99'), ('sudo','exit 0')]:
            path=tools/name; path.write_text('#!/bin/sh\\n'+body+'\\n'); path.chmod(0o700)
        (tools/'bs').symlink_to(core/'bin/bs')
        sys.path.insert(0,str(core/'modules/bundle')); import bundle
        recovery=bundle.shell_contract().recovery_contract()
        (source/'.config/zsh').mkdir(parents=True)
        (source/'.local/bin').mkdir(parents=True)
        (source/'.zshrc').write_text('source "$HOME/.config/zsh/aliases"\\n')
        (source/'.config/zsh/aliases').write_text("alias platform='$HOME/.local/bin/platform-info'\\n")
        script=source/'.local/bin/platform-info'
        script.write_text('#!/bin/bash\\n# Unicode café fixture\\nreport() { for x in one two; do echo $x; done; }\\nif true; then report; fi\\nfixture-unavailable-command\\n'); script.chmod(0o755)
        os.environ['HOME']=str(source); os.environ.pop('ZDOTDIR',None)
        value=recovery.capture(str(source))
        value=recovery.authorize_capture(value,str(source),[recovery.script_id('.local/bin/platform-info')],policy=recovery.FILE_POLICY)
        assert value['version']==5 and len(value['aliases'])==1 and len(value['scripts'])==1
        raw='[categories]\\n'+''.join(name+'="'+('true' if name=='shell-zsh' else 'false')+'"\\n' for name in bundle.CATEGORY_FLAGS)
        raw+=''.join('\\n['+name+']\\n' for name in bundle.ITEMS)
        bundle.write_file(stage/'blueprint.conf',raw.encode())
        recovery.save(stage/'generated/shell/zshrc.snapshot',value)
        bundle.pack(stage,root/'shell-recovery.mbt',str(source))
        only=recovery.select(value, {recovery.file_identity('.local/bin/platform-info')})
        recovery.save(stage/'generated/shell/zshrc.snapshot',only)
        bundle.pack(stage,root/'shell-file.mbt',str(source))
        # A separate A/B/C Bundle has an unqualified dynamic alias source.
        (source/'.zshrc').write_text('eval "$(touch "$HOME/startup-must-not-run")"\\n' +
            "alias fixture_a='echo A'\\nalias fixture_b='$HOME/.local/bin/platform-info'\\n")
        standalone=source/'.local/bin/standalone'; standalone.write_text('#!/bin/sh\\nprintf "C\\\\n"\\n'); standalone.chmod(0o600)
        blocked=recovery.authorize_capture(recovery.capture(str(source)),str(source),
            [recovery.script_id('.local/bin/'+name) for name in ('platform-info','standalone')],
            policy=recovery.FILE_POLICY,script_paths=['.local/bin/standalone'])
        recovery.save(stage/'generated/shell/zshrc.snapshot',blocked)
        bundle.pack(stage,root/'shell-blocked.mbt',str(source))
        (source/'.zshrc').write_text('source "$HOME/.config/zsh/aliases"\\n')
        """, setup)
        let process = Process(); process.executableURL = python
        process.arguments = ["-B", setup.path, repository.path, root.path]
        process.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path, "PYTHONDONTWRITEBYTECODE": "1"]
        try process.run(); process.waitUntilExit(); precondition(process.terminationStatus == 0)
        let home = root.appendingPathComponent("home"), source = root.appendingPathComponent("source")
        let archive = root.appendingPathComponent("shell-recovery.mbt")
        let originalBundle = try Data(contentsOf: archive)
        let runtime = CoreRuntime(operationLogs: nil)
        let location = CoreLocation(root: root.appendingPathComponent("core"), python: python, home: home, temporaryBase: root,
                                    toolDirectories: [root.appendingPathComponent("tools")])
        try await shellClosureReadOnlyChecks(runtime: runtime, location: location, root: root, source: source)
        if CommandLine.arguments.contains("--shell-closure-review-only") { return }
        let model = RestoreModel(runtime: runtime, location: location)
        model.choose(archive); await model.waitForCompletion()
        precondition(model.state == .review, "Production Bundle inspection failed")
        let area = model.selectionAreas.first { $0.id == "shell-zsh" }!, alias = area.items[0].id
        let script = model.shellScriptCandidates[0]
        precondition(area.selectionMode == "items" && area.items.map(\.label) == ["platform"] && model.shellScriptCandidates.count == 1)
        precondition(model.authorizedShellScripts.isEmpty && model.selectionState(area) == .none)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.count == 1 && model.authorizedShellScripts.isEmpty)
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.selectedItemCount == 1 && model.authorizedShellScripts.isEmpty, "Capture payload/parent selection grants no Restore consent")
        precondition(model.selectionSummary == "Some items excluded", "The footer must agree with mixed Shell parents when Scripts are excluded")
        let tree = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true).union([ShellCommandPresentation.scriptsID])
        func snapshot(_ scenario: String, preview: Bool) throws {
            for dark in [false, true] {
                try render(model, runtime, state: "shell-custom-acceptance-" + scenario + (preview ? "-preview-" : "-selection-") + (dark ? "dark" : "light"),
                           expanded: preview, selectionTree: preview ? nil : tree, dark: dark)
            }
        }
        func prepare() async {
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview, "Production Shell Preview failed: \(model.failure ?? "")")
            precondition(model.preparation?.selection.items["shell-zsh"] == [alias])
        }
        try snapshot("missing-script", preview: false)
        await prepare()
        precondition(!model.canRebuild && model.preparation?.hasComparedExecutableChanges == false)
        precondition(model.preparation!.plan.contains { $0.itemID == alias && $0.disposition == "blocked" && $0.reason == "shell_dependency_missing_prerequisite" })
        let blocker = model.preview!.categories.flatMap(\.items).first { $0.title == "Alias: platform" }!
        precondition(blocker.action.contains("missing") && blocker.action.contains("Scripts") && !blocker.action.contains("Install"),
                     "A missing saved dependency must explain the existing selection route")
        let missingHome = try fm.contentsOfDirectory(atPath: home.path)
        precondition(model.preparation?.shellScripts == nil && missingHome.isEmpty)
        try snapshot("missing-script", preview: true)
        model.back(); model.selectShellScript(script.id, included: true)
        precondition(model.state == .review && model.preparation == nil && model.authorizedShellScripts == [script.id])
        precondition(model.selectionSummary == "Everything selected")
        try snapshot("authorized", preview: false)
        await prepare()
        let authorizedID = model.preparation!.preparedPlanID
        precondition(model.canRebuild && model.preparation?.shellScripts?.map(\.id) == [script.id])
        precondition(model.preparation!.plan.contains { $0.itemID == alias && $0.disposition == "planned" })
        let authorizedHome = try fm.contentsOfDirectory(atPath: home.path)
        precondition(model.preparation?.selectedItemCounts["shell-zsh"] == 1 && authorizedHome.isEmpty)
        try snapshot("authorized", preview: true)
        // Back -> deselect -> fresh blocked plan -> select -> fresh authorized plan.
        model.back(); model.selectShellScript(script.id, included: false)
        precondition(model.preparation == nil && !model.canRebuild)
        precondition(model.selectionSummary == "Some items excluded")
        await prepare()
        precondition(!model.canRebuild && model.preparation?.preparedPlanID != authorizedID)
        model.back(); model.selectShellScript(script.id, included: true); await prepare()
        precondition(model.canRebuild && model.shellScriptConsentReady)
        model.requestRebuild(); precondition(model.state == .confirming)
        model.confirmRebuild(); await model.waitForCompletion()
        precondition(model.state == .result && model.executionResult?.outcome == .attention,
                     "Capability 3 retains partial Shell coverage even after successful selected recovery")
        let verification = model.executionResult?.structuredEvidence?["verification"]?.object
        precondition(verification?["status"]?.string == "complete" && verification?["verified_count"]?.integer == 2
                     && verification?["mismatch_count"]?.integer == 0 && verification?["unverified_count"]?.integer == 0
                     && verification?["unresolved_count"]?.integer == 1)
        let files = [".local/bin/platform-info", ".config/zsh/aliases", ".zshrc"]
        for path in files {
            let actual = try Data(contentsOf: home.appendingPathComponent(path)), expected = try Data(contentsOf: source.appendingPathComponent(path))
            precondition(actual == expected)
        }
        let scriptAttributes = try fm.attributesOfItem(atPath: home.appendingPathComponent(script.path).path)
        precondition((scriptAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        let tasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
            events: model.categoryPresentationEvents, result: model.executionResult, operationProgress: true)
        precondition(tasks.automaticDomains.count == 1 && tasks.automaticDomains[0].items.count == 3,
                     "Alias, independently restored file and retained Shell coverage")
        precondition(tasks.automaticDomains[0].items.filter { $0.item.title == "Alias: platform" }.count == 1)
        precondition(tasks.automaticDomains[0].items.first { $0.item.title == "Alias: platform" }!.resultLabels.contains("Verified"))
        let progressRows = RestoreExecutionCategories.orderedRows(tasks.automaticDomains)
        precondition(progressRows.map(\.id) == ["shell-zsh"], "Progress keeps one physical Shell execution row")
        let resultDomains = RestoreResultDetails.domains(tasks.automaticDomains, result: model.executionResult)
        precondition(resultDomains.map(\.id) == ["shell-zsh"])
        let shellResult = resultDomains[0]
        let commandGroups = shellResult.rebuildResultChildren
        precondition(commandGroups.map(\.id) == [ShellCommandPresentation.commandsID])
        let subgroups = commandGroups[0].rebuildResultChildren
        precondition(subgroups.map(\.id) == [ShellCommandPresentation.aliasesID, ShellCommandPresentation.scriptsID])
        let scriptID = "shell-script:" + script.id
        precondition(subgroups[0].items.map(\.sourceItemID) == [alias] && subgroups[1].items.map(\.sourceItemID) == [scriptID])
        precondition(subgroups.flatMap(\.items).allSatisfy(RestoreResultDetails.verified))
        precondition(shellResult.items.compactMap(\.sourceItemID).sorted() == [alias, scriptID, "scope"].sorted())
        precondition(RestoreExecutionCategories.disclosureIDs(resultDomains) == ["shell-zsh", ShellCommandPresentation.commandsID,
            ShellCommandPresentation.aliasesID, ShellCommandPresentation.scriptsID])
        let status = EnvironmentStatusModel(runtime: runtime, location: location)
        func check(_ matching: Int, _ differing: Int) async {
            status.selectBundle(archive); status.compare(); await status.waitForCompletion()
            precondition(status.state == .result && status.presentation?.counts["matching"] == matching && status.presentation?.counts["differing"] == differing)
            precondition(status.presentation?.categories.count == 1 && status.presentation?.categories[0].items.count == 3,
                         "Independent alias and script evidence plus one coverage diagnostic")
            precondition(status.presentation?.categories[0].items.filter { $0.title == "Alias: platform" }.count == 1
                         && status.presentation?.categories[0].items.filter { $0.title == "Shell coverage" && $0.status == .attention }.count == 1)
            precondition(EnvironmentComparisonView.disclosureIDs(status.presentation!) == [DeveloperSelectionGroup.shell.id, "shell-zsh", ShellCommandPresentation.aliasesID, ShellCommandPresentation.scriptsID])
        }
        await check(2, 0)
        let stamps = try files.map { try fm.attributesOfItem(atPath: home.appendingPathComponent($0).path)[.modificationDate] as! Date }
        model.choose(archive); await model.waitForCompletion(); model.selectArea(area.id, included: true)
        precondition(model.authorizedShellScripts.isEmpty, "Opening a captured Bundle starts fresh Restore consent")
        try snapshot("already-matches", preview: false)
        await prepare()
        precondition(!model.canRebuild && model.preparation?.shellScripts == nil)
        precondition(model.preparation!.plan.filter { $0.itemID == alias }.allSatisfy { $0.disposition == "satisfied" })
        let matchingTasks = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        let matchingAlias = matchingTasks.domains.flatMap(\.items).first { $0.item.title == "Alias: platform" }!
        precondition(RestorePreviewVisibility.isMatching(matchingAlias))
        precondition(matchingTasks.domains.flatMap(\.previewItems).filter { !RestorePreviewVisibility.isMatching($0) }.count == 1,
                     "Matching aliases are hidden; genuine partial coverage remains visible")
        try snapshot("already-matches", preview: true)
        let freshStamps = try files.map { try fm.attributesOfItem(atPath: home.appendingPathComponent($0).path)[.modificationDate] as! Date }
        precondition(stamps == freshStamps)
        // Each failure is observed without running the transferred code or rewriting it.
        let targetScript = home.appendingPathComponent(script.path), leaf = home.appendingPathComponent(".config/zsh/aliases")
        let scriptBytes = try Data(contentsOf: targetScript), aliasBytes = try Data(contentsOf: leaf)
        // Change bytes only; alias and independent script evidence both detect it.
        try Data("#!/bin/sh\n/bin/date\n".utf8).write(to: targetScript); await check(0, 2)
        let unchangedAlias = try Data(contentsOf: leaf)
        precondition(unchangedAlias == aliasBytes)
        try scriptBytes.write(to: targetScript)
        try write("alias platform='pwd'\n", leaf); await check(1, 1)
        let unchangedScript = try Data(contentsOf: targetScript)
        precondition(unchangedScript == scriptBytes)
        try aliasBytes.write(to: leaf); await check(2, 0)
        let unchangedBundle = try Data(contentsOf: archive)
        precondition(unchangedBundle == originalBundle)
        let fileHome = root.appendingPathComponent("file-target")
        try fm.createDirectory(at: fileHome, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let fileLocation = CoreLocation(root: location.root, python: python, home: fileHome, temporaryBase: root,
                                       toolDirectories: [root.appendingPathComponent("tools")])
        let fileModel = RestoreModel(runtime: runtime, location: fileLocation)
        let fileArchive = root.appendingPathComponent("shell-file.mbt")
        fileModel.choose(fileArchive); await fileModel.waitForCompletion()
        precondition(fileModel.state == .review && fileModel.availableShellScripts.count == 1 && !fileModel.canPreview)
        fileModel.selectShellScript(script.id, included: true)
        precondition(fileModel.selectedItemCount == 1 && fileModel.canPreview && fileModel.selectionSummary == "Everything selected")
        fileModel.selectShellParent(included: false)
        precondition(fileModel.authorizedShellScripts.isEmpty && !fileModel.canPreview && fileModel.selectionSummary == "Nothing selected")
        fileModel.selectShellScript(script.id, included: true)
        let fileTree = RestoreSelectionPresentation.disclosureIDs(fileModel.selectionAreas, advanced: true).union([ShellCommandPresentation.scriptsID])
        for dark in [false, true] { try render(fileModel, runtime, state: "shell-custom-file-selection-" + (dark ? "dark" : "light"), selectionTree: fileTree, dark: dark) }
        fileModel.refreshPreview(); await fileModel.waitForCompletion()
        precondition(fileModel.state == .preview && fileModel.canRebuild && fileModel.hasAutomaticSelection && fileModel.preparation?.selectedItemCounts["shell-zsh"] == 1)
        precondition(fileModel.preparation!.plan.contains { $0.itemID == "shell-script:" + script.id && $0.disposition == "planned" })
        for dark in [false, true] { try render(fileModel, runtime, state: "shell-custom-file-preview-" + (dark ? "dark" : "light"), expanded: true, dark: dark) }
        fileModel.requestRebuild(); fileModel.confirmRebuild(); await fileModel.waitForCompletion()
        precondition(fileModel.state == .result)
        precondition(!fm.fileExists(atPath: fileHome.appendingPathComponent(".zshrc").path) && !fm.fileExists(atPath: fileHome.appendingPathComponent(".config").path))
        let actualFile = try Data(contentsOf: fileHome.appendingPathComponent(script.path))
        precondition(actualFile == scriptBytes)
        let fileStatus = EnvironmentStatusModel(runtime: runtime, location: fileLocation)
        fileStatus.selectBundle(fileArchive); fileStatus.compare(); await fileStatus.waitForCompletion()
        precondition(fileStatus.state == .result && fileStatus.presentation?.counts["matching"] == 1)
        let expectedScriptTitle = ShellScriptPresentation.title(script.path, paths: [script.path])
        let checkedScriptItems = fileStatus.presentation?.categories.flatMap(\.items) ?? []
        precondition(checkedScriptItems.contains { $0.id == "shell-zsh:shell-script:" + script.id
            && $0.title == expectedScriptTitle && $0.pathHelp == "~/" + script.path && $0.status == .matching })
        fileModel.choose(fileArchive); await fileModel.waitForCompletion(); fileModel.selectShellScript(script.id, included: true)
        fileModel.refreshPreview(); await fileModel.waitForCompletion()
        precondition(fileModel.state == .preview && !fileModel.canRebuild && fileModel.preparation?.shellScripts == nil)
        print("PASS: independent script Selection -> Preview -> Rebuild -> script_file Verify -> Check -> no-op; no alias or startup files created")
        let blockedHome = root.appendingPathComponent("blocked-target")
        try fm.createDirectory(at: blockedHome, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let startup = blockedHome.appendingPathComponent(".zshrc")
        let startupBytes = Data("eval \"$(touch \"$HOME/startup-must-not-run\")\"\nreturn\n".utf8)
        try startupBytes.write(to: startup)
        let blockedLocation = CoreLocation(root: location.root, python: python, home: blockedHome, temporaryBase: root,
                                          toolDirectories: [root.appendingPathComponent("tools")])
        let blocked = RestoreModel(runtime: runtime, location: blockedLocation)
        let blockedArchive = root.appendingPathComponent("shell-blocked.mbt")
        blocked.choose(blockedArchive); await blocked.waitForCompletion()
        blocked.selectArea("shell-zsh", included: true)
        for candidate in blocked.availableShellScripts { blocked.selectShellScript(candidate.id, included: true) }
        blocked.refreshPreview(); await blocked.waitForCompletion()
        precondition(blocked.state == .preview && blocked.canRebuild && blocked.shellScriptConsentReady)
        let blockedPlan = blocked.preparation!
        precondition(blockedPlan.shellSkippedItems?.count == 2 && blockedPlan.plan.filter { $0.disposition == "planned" }.count == 2)
        let blockedTasks = RestoreTaskPresentation(preview: blocked.preview!, plan: blockedPlan)
        for candidate in blocked.selectedShellScripts {
            precondition(blockedPlan.plan.contains { $0.itemID == "shell-script:" + candidate.id && $0.disposition == "planned" })
            precondition(blockedTasks.domains.flatMap(\.items).contains {
                $0.sourceDomain == "shell-zsh" && $0.sourceItemID == "shell-script:" + candidate.id
                    && $0.item.title == ShellScriptPresentation.title(candidate.path, paths: blocked.selectedShellScripts.map(\.path))
                    && $0.item.pathHelp == "~/" + candidate.path
            },
                         "Every independently selected file, including alias-linked B, appears in native Preview")
        }
        var withoutSkip = blockedPlan; withoutSkip.shellSkippedItems = nil
        precondition(!withoutSkip.plan.contains { withoutSkip.isItemLocalSkip($0) }, "Generic blocked rows never grant a local skip")
        var invalidSkip = blockedPlan; invalidSkip.shellSkippedItems = ["shell-script:" + blocked.selectedShellScripts[0].id]
        do { try invalidSkip.validate(expected: blockedPlan.selection, catalog: blocked.inspection!.restoreSelection!, shellStateVersion: blocked.inspection!.requiredFeatures?["shell-state"]); preconditionFailure("A planned operation cannot be marked skipped") }
        catch { precondition(error is CoreRuntimeError) }
        blocked.requestRebuild(); blocked.confirmRebuild(); await blocked.waitForCompletion()
        precondition(blocked.state == .result && blocked.executionResult?.outcome == .attention)
        let keptStartup = try Data(contentsOf: startup); precondition(keptStartup == startupBytes)
        precondition(!fm.fileExists(atPath: blockedHome.appendingPathComponent("startup-must-not-run").path))
        let blockedStatus = EnvironmentStatusModel(runtime: runtime, location: blockedLocation)
        blockedStatus.selectBundle(blockedArchive); blockedStatus.compare(); await blockedStatus.waitForCompletion()
        precondition(blockedStatus.state == .result && blockedStatus.presentation?.counts["matching"] == 2 && blockedStatus.presentation?.counts["missing"] == 2)
        blocked.choose(blockedArchive); await blocked.waitForCompletion(); blocked.selectArea("shell-zsh", included: true)
        for candidate in blocked.availableShellScripts { blocked.selectShellScript(candidate.id, included: true) }
        blocked.refreshPreview(); await blocked.waitForCompletion()
        precondition(blocked.state == .preview && !blocked.canRebuild && blocked.preparation?.shellScripts == nil)
        print("PASS: blocked aliases retain attention; both v5 scripts appear and execute independently; Check 2 Match / 2 Missing; repeat has no executable work")
        let trackedHome = root.appendingPathComponent("tracked-target")
        try fm.createDirectory(at: trackedHome, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let trackedSource = trackedHome.appendingPathComponent(".zshrc")
        let trackedBytes = Data("eval \"$(touch \"$HOME/startup-must-not-run\")\"\nhelper() { :; }\n".utf8)
        try trackedBytes.write(to: trackedSource)
        let tracking = Process(); tracking.executableURL = python
        tracking.arguments = ["-B", "-c", "import os,sys; os.chmod(sys.argv[1],0o640); os.chflags(sys.argv[1],0x40)", trackedSource.path]
        tracking.environment = ["HOME": trackedHome.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path]
        try tracking.run(); tracking.waitUntilExit(); precondition(tracking.terminationStatus == 0)
        let trackedLocation = CoreLocation(root: location.root, python: python, home: trackedHome, temporaryBase: root,
                                          toolDirectories: [root.appendingPathComponent("tools")])
        let tracked = RestoreModel(runtime: runtime, location: trackedLocation)
        tracked.choose(blockedArchive); await tracked.waitForCompletion(); tracked.selectArea("shell-zsh", included: true)
        for candidate in tracked.availableShellScripts { tracked.selectShellScript(candidate.id, included: true) }
        tracked.refreshPreview(); await tracked.waitForCompletion()
        precondition(tracked.state == .preview && tracked.canRebuild && tracked.preparation?.shellSkippedItems == [])
        precondition(tracked.preparation!.plan.filter { $0.disposition == "planned" }.count == 4)
        let fixtureWriter = location.root.appendingPathComponent("modules/shell/sources.py")
        let productionWriter = try Data(contentsOf: fixtureWriter)
        defer { try? productionWriter.write(to: fixtureWriter) }
        try (productionWriter + Data("""

        _fixture_write = write_file
        def write_file(directory, name, *args, **kwargs):
            result = _fixture_write(directory, name, *args, **kwargs)
            if name == 'observed': raise base.Invalid('metadata_copy_mismatch')
            return result

        """.utf8)).write(to: fixtureWriter)
        tracked.requestRebuild(); tracked.confirmRebuild(); await tracked.waitForCompletion()
        precondition(tracked.state == .result && tracked.executionResult?.outcome == .failedAfterMutation)
        precondition(tracked.categoryPresentationEvents.contains { $0.type == "operation_record" && $0.data?["reason"]?.string == "shell_staging_metadata_copy_mismatch" })
        let failedTasks = RestoreTaskPresentation(preview: tracked.executionPreview!, plan: tracked.executionPlan!,
            events: tracked.categoryPresentationEvents, result: tracked.executionResult, executing: true, operationProgress: true)
        let visible = RestoreResultDetails.domains(failedTasks.automaticDomains, result: tracked.executionResult)
        let shell = visible.first { $0.id == "shell-zsh" }!
        let commands = shell.rebuildResultChildren.first { $0.id == ShellCommandPresentation.commandsID }!
        let aliasResult = commands.rebuildResultChildren.first { $0.id == ShellCommandPresentation.aliasesID }!
        let scriptResult = commands.rebuildResultChildren.first { $0.id == ShellCommandPresentation.scriptsID }!
        precondition(aliasResult.items.allSatisfy { $0.sourceItemID?.hasPrefix("shell-script:") != true })
        precondition(scriptResult.items.count == 2 && scriptResult.items.allSatisfy(RestoreResultDetails.verified))
        precondition(!scriptResult.resultCategoryIssue && RestoreResultDetails.title(scriptResult) == "Complete")
        precondition(commands.rebuildResultChildren.flatMap(\.items).map(\.id).sorted() == commands.items.map(\.id).sorted())
        precondition(RestoreExecutionCategories.disclosureIDs(visible).contains(ShellCommandPresentation.scriptsID))
        try productionWriter.write(to: fixtureWriter)
        let restoredScripts = tracked.selectedShellScripts.map { trackedHome.appendingPathComponent($0.path) }
        let restoredStamps = try restoredScripts.map { try fm.attributesOfItem(atPath: $0.path)[.modificationDate] as! Date }
        for _ in 0..<2 {
            tracked.refreshPreview(); await tracked.waitForCompletion()
            precondition(tracked.state == .preview && !tracked.canRebuild && tracked.preparation?.shellScripts == nil)
            let plan = tracked.preparation!
            precondition(plan.plan.filter { $0.itemID.hasPrefix("shell-alias:") }.allSatisfy { $0.reason == "shell_publication_uncertain" })
            let tasks = RestoreTaskPresentation(preview: tracked.preview!, plan: plan)
            let counts = RestorePreviewMetrics.counts(tasks.automaticDomains)
            precondition(counts.changes == 0 && counts.attention == 3 && counts.matching == 2)
            precondition(tasks.automaticDomains.flatMap(\.items).filter { $0.sourceItemID?.hasPrefix("shell-script:") == true }.allSatisfy(RestorePreviewVisibility.isMatching))
        }
        precondition(ShellCommandPresentation.dependencyExplanation("shell_publication_uncertain")?.contains("recovery evidence") == true)
        let pending = try fm.contentsOfDirectory(at: trackedHome, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix(".macseed-shell-pending-") }
        precondition(pending.count == 1)
        // Reviewed archival is fixture setup, never automatic production recovery.
        try fm.moveItem(at: pending[0], to: trackedHome.appendingPathComponent("reviewed-" + pending[0].lastPathComponent))
        tracked.refreshPreview(); await tracked.waitForCompletion()
        precondition(tracked.canRebuild && tracked.preparation?.shellScripts == nil)
        precondition(tracked.preparation!.plan.filter { $0.disposition == "planned" }.count == 2)
        tracked.requestRebuild(); tracked.confirmRebuild(); await tracked.waitForCompletion()
        precondition(tracked.state == .result && tracked.executionResult?.outcome == .attention, "Partial Shell coverage remains visible")
        let trackedResult = try Data(contentsOf: trackedSource)
        precondition(trackedResult == trackedBytes + Data("alias fixture_a='echo A'\nalias fixture_b='$HOME/.local/bin/platform-info'\n".utf8))
        let retryStamps = try restoredScripts.map { try fm.attributesOfItem(atPath: $0.path)[.modificationDate] as! Date }
        precondition(retryStamps == restoredStamps, "Already matching scripts are never rewritten on alias retry")
        precondition(!fm.fileExists(atPath: trackedHome.appendingPathComponent("startup-must-not-run").path))
        let trackedStatus = EnvironmentStatusModel(runtime: runtime, location: trackedLocation)
        trackedStatus.selectBundle(blockedArchive); trackedStatus.compare(); await trackedStatus.waitForCompletion()
        precondition(trackedStatus.state == .result && trackedStatus.presentation?.counts["matching"] == 4 && trackedStatus.presentation?.counts["missing"] == 0)
        tracked.choose(blockedArchive); await tracked.waitForCompletion(); tracked.selectArea("shell-zsh", included: true)
        for candidate in tracked.availableShellScripts { tracked.selectShellScript(candidate.id, included: true) }
        tracked.refreshPreview(); await tracked.waitForCompletion()
        precondition(tracked.state == .preview && !tracked.canRebuild && tracked.preparation?.shellScripts == nil)
        print("PASS: dynamic UF_TRACKED source A/B/C -> 4 planned -> Restore -> Check 4 Match -> no-op; source prefix retained and no startup execution")
        print("PASS: production Core -> native Rebuild missing/authorized/matching Selection/Preview, explicit consent, Back/replan, Execute/Verify/Check, independent file/declaration failures and unchanged flat counts")
    }

    @MainActor static func shellClosureReadOnlyChecks(runtime: CoreRuntime, location: CoreLocation, root: URL, source: URL) async throws {
        // Reuse the production Bundle fixture, but do not repeat the accepted Restore
        // execution chain. Preview/Check observe a known disposable target directly.
        let home = root.appendingPathComponent("closure-target"), fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let target = CoreLocation(root: location.root, python: location.python, home: home, temporaryBase: root,
                                 toolDirectories: [root.appendingPathComponent("tools")])
        let model = RestoreModel(runtime: runtime, location: target)
        model.choose(root.appendingPathComponent("shell-file.mbt")); await model.waitForCompletion()
        precondition(model.state == .review && !model.canPreview && model.authorizedShellScripts.isEmpty)
        let script = model.shellScriptCandidates[0], identity = "shell-script:" + model.shellScriptCandidates[0].id
        model.selectShellScript(script.id, included: true)
        precondition(model.selectedItemCount == 1 && model.selection.items["shell-zsh"] == [identity] && model.selection.categories.isEmpty)
        model.refreshPreview(); await model.waitForCompletion()
        func preview(_ disposition: String, coverage: Bool, requirements: Int = 1) {
            precondition(model.state == .preview)
            let plan = model.preparation!, tasks = RestoreTaskPresentation(preview: model.preview!, plan: plan)
            precondition(plan.selectedItemCounts["shell-zsh"] == 1 && plan.plan.filter { $0.domain == "shell-zsh" && $0.itemID != "scope" }.count == requirements)
            precondition(plan.plan.filter { $0.domain == "shell-zsh" && $0.itemID != "scope" }.allSatisfy { $0.disposition == disposition })
            precondition(plan.plan.contains { $0.domain == "shell-zsh" && $0.itemID == "scope" } == coverage)
            precondition(tasks.automaticAttentionCount == (coverage ? 1 : 0))
            precondition(model.canRebuild == (disposition == "planned"))
        }
        preview("planned", coverage: false)
        precondition(model.preparation?.selection.items["shell-zsh"] == [identity])
        print("COUNTS Preview file-only missing: requirements=script_file(platform-info); changes=1 match=0 attention=0; Rebuild enabled")
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-closure-file-missing-" + (dark ? "dark" : "light"), expanded: true, dark: dark) }
        let path = home.appendingPathComponent(script.path)
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(contentsOf: source.appendingPathComponent(script.path)).write(to: path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let status = EnvironmentStatusModel(runtime: runtime, location: target)
        status.selectBundle(root.appendingPathComponent("shell-file.mbt")); status.compare(); await status.waitForCompletion()
        precondition(status.state == .result)
        let checked = status.presentation!
        precondition(checked.counts["matching"] == 1 && checked.counts["unresolved"] == 0 && !checked.needsAttention)
        precondition(checked.categories.count == 1 && checked.categories[0].id == "shell-zsh" && checked.categories[0].title == "Custom Commands")
        precondition(checked.categories[0].items.count == 1 && checked.categories[0].items[0].title == ShellScriptPresentation.title(script.path, paths: [script.path]) && checked.categories[0].items[0].pathHelp == "~/" + script.path && checked.categories[0].items[0].status == .matching)
        precondition(EnvironmentComparisonView.disclosureIDs(checked) == [DeveloperSelectionGroup.shell.id, "shell-zsh", ShellCommandPresentation.scriptsID], "Check keeps its existing hierarchy")
        if !CommandLine.arguments.contains("--no-renders") {
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let content = EnvironmentComparisonView(result: checked, categoryExpansion: .constant(EnvironmentComparisonView.disclosureIDs(checked)))
                    .padding(24).frame(width: 985, height: 650, alignment: .top).background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: content)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 985, height: 650), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = host; host.frame = window.contentView!.bounds
                host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("ShellClosure-Check-file-\(dark ? "dark" : "light").png"))
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let lines = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                precondition(lines.contains { $0.contains("Custom Commands") } && !lines.contains { $0.contains("Aliases & Functions") }, "The file result must have an accurate visible category title")
                window.close()
            }
        }
        model.refreshPreview(); await model.waitForCompletion(); preview("satisfied", coverage: false)
        precondition(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains.flatMap(\.previewItems).allSatisfy(RestorePreviewVisibility.isMatching))
        print("COUNTS Check/Preview file-only known target: requirements=script_file(platform-info); match=1 attention=0 changes=0; Rebuild disabled; matching hidden")
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-closure-file-matching-" + (dark ? "dark" : "light"), expanded: true, dark: dark) }
        for file in [".zshrc", ".config/zsh/aliases"] {
            let destination = home.appendingPathComponent(file)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(contentsOf: source.appendingPathComponent(file)).write(to: destination)
        }
        model.choose(root.appendingPathComponent("shell-recovery.mbt")); await model.waitForCompletion()
        model.selectArea("shell-zsh", included: true); model.selectShellScript(script.id, included: true)
        model.refreshPreview(); await model.waitForCompletion(); preview("satisfied", coverage: true, requirements: 2)
        status.selectBundle(root.appendingPathComponent("shell-recovery.mbt")); status.compare(); await status.waitForCompletion()
        precondition(status.state == .result && status.presentation?.counts["matching"] == 2 && status.presentation?.counts["unresolved"] == 1 && status.presentation?.needsAttention == true)
        precondition(status.presentation?.categories[0].title == "Custom Commands")
        print("COUNTS Check/Preview alias+file: requirements=alias_recovery(platform), script_file(platform-info), scope(partial); match=2 attention=1 changes=0; Rebuild disabled")
        let alias = model.selection.items["shell-zsh"]![0]
        model.back(); model.selectItem("shell-zsh", item: alias, included: false)
        precondition(model.authorizedShellScripts == [script.id] && model.selectedItemCount == 1 && model.preparation == nil)
        model.refreshPreview(); await model.waitForCompletion(); preview("satisfied", coverage: false)
        precondition(model.preparation?.selection.items["shell-zsh"] == [identity])
        print("COUNTS Preview after alias deselection: requirements=script_file(platform-info); match=1 attention=0 changes=0; fresh Preview retains independent file consent")
        print("PASS: targeted production Core -> native script-only scope, visible Check file category, exact counters and preserved alias coverage; no Restore execution repeated")
    }

    @MainActor static func shellParentUIChecks(core: URL, source: URL, python: URL, root: URL, checkContrast: Bool = false) async throws {
        let path = core.appendingPathComponent("inspection.json"), original = try Data(contentsOf: core.appendingPathComponent("inspection.json"))
        defer { try! original.write(to: path) }
        let aliases = (1...(checkContrast ? 6 : 12)).map { index in
            (checkContrast && index > 3 ? "shell-function:" : "shell-alias:") + String(format: "%064x", index)
        }
        let scriptPath = ".local/bin/ui-fixture"
        let scriptID = SHA256.hash(data: Data(("shell-script:" + scriptPath).utf8)).map { String(format: "%02x", $0) }.joined()
        let scripts = (checkContrast ? [scriptPath, ".local/bin/second"] : [scriptPath]).map { name -> [String: Any] in
            ["id": SHA256.hash(data: Data(("shell-script:" + name).utf8)).map { String(format: "%02x", $0) }.joined(),
             "path": name, "alias_ids": checkContrast ? [aliases[0]] : aliases, "observation_id": String(repeating: "e", count: 64), "independent": true]
        }
        let rows: [[String: Any]] = [
            ["domain": "shell-zsh", "label": "Aliases & Functions", "selection_mode": "items", "availability": "available", "items": aliases.map { ["item_id": $0, "label": $0] }],
            ["domain": "homebrew-casks", "label": "Homebrew Applications", "selection_mode": "items", "availability": "available", "items": [["item_id": "fixture-app", "label": "Fixture App"]]],
            ["domain": "homebrew-packages", "label": "Homebrew Packages", "selection_mode": "items", "availability": "available", "items": [["item_id": "fixture-package", "label": "Fixture Package"]]]]
        try JSONSerialization.data(withJSONObject: ["format_version": 1, "selected_categories": [],
            "selected_item_counts": ["shell-zsh": aliases.count, "homebrew-casks": 1, "homebrew-packages": 1], "secure_component": false,
            "restore_selection": ["groups": [["id": "Shell", "domains": ["shell-zsh"]], ["id": "Homebrew", "domains": ["homebrew-casks", "homebrew-packages"]]], "inventory": rows],
            "shell_script_candidates": scripts]).write(to: path)
        let runtime = CoreRuntime(operationLogs: nil)
        let model = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
        model.choose(source); await model.waitForCompletion()
        precondition(model.state == .review && model.shellScriptCandidates.count == scripts.count)
        let tree = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true).subtracting([ShellCommandPresentation.scriptsID])
        if checkContrast {
            let collapsed = tree.subtracting(["shell-zsh"])
            for count in [0, 1, 6] {
                model.selectArea("shell-zsh", included: false)
                for id in aliases.prefix(count) { model.selectItem("shell-zsh", item: id, included: true) }
                model.selectAllShellScripts(included: false)
                for script in model.shellScriptCandidates.prefix(min(count, 2)) { model.selectShellScript(script.id, included: true) }
                let state = count == 0 ? "Not Selected" : count == 1 ? "Partially Selected" : "All Selected"
                let view = RestoreSelectionContent(model: model, expansion: .constant(collapsed))
                    .padding(16).frame(width: 985).background(Color.white).environment(\.colorScheme, .light)
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.isReleasedWhenClosed = false; window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let recognition = VNRecognizeTextRequest()
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let observations = recognition.results ?? []
                func boxes(_ label: String) -> [CGRect] {
                    observations.compactMap { observation in
                        guard let candidate = observation.topCandidates(1).first, let range = candidate.string.range(of: label, options: [.caseInsensitive, .anchored, .backwards]) else { return nil }
                        return try? candidate.boundingBox(for: range)?.boundingBox
                    }
                }
                let parents = boxes(state)
                precondition(parents.count >= 2, "Shell and Custom Commands must retain their aggregate statuses: " + String(describing: observations.compactMap { $0.topCandidates(1).first?.string }))
                let labels = ["\(count) of 6 selected", "\(min(count, 2)) of 2 selected"]
                if count == 0 {
                    precondition(labels.allSatisfy { boxes($0).isEmpty })
                    continue
                }
                let counters = labels.map { boxes($0).first! }
                let width = CGFloat(bitmap.pixelsWide), height = CGFloat(bitmap.pixelsHigh)
                func darkest(_ box: CGRect) -> CGFloat {
                    var luminance: CGFloat = 1
                    for x in Int(box.minX * width)..<Int(box.maxX * width) {
                        for y in Int((1 - box.maxY) * height)..<Int((1 - box.minY) * height) {
                            if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                                luminance = min(luminance, (color.redComponent + color.greenComponent + color.blueComponent) / 3)
                            }
                        }
                    }
                    return luminance
                }
                let tones = counters.map(darkest)
                precondition(abs(tones[0] - tones[1]) < 0.05 && parents.map(darkest).allSatisfy { $0 > tones.max()! + 0.12 },
                    "Both counters must have primary contrast and both parent statuses must remain secondary: \(tones), \(parents.map(darkest))")
                precondition(abs(counters[0].minX - counters[1].minX) * width < 6)
            }
            print("PASS: rendered Rebuild zero/partial/all, aligned 6 of 6 and 2 of 2 with primary foreground and secondary parent statuses")
            return
        }
        func click(_ label: String, state: NSControl.StateValue) {
            let host = NSHostingView(rootView: RestoreSelectionContent(model: model, expansion: .constant(tree)))
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 985, height: 1100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> NSButton? {
                if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
                return view.subviews.lazy.compactMap(find).first
            }
            let button = find(host)!
            precondition(button.isEnabled && button.state == state)
            button.performClick(nil)
        }
        for label in ["Select Shell", "Select Custom Commands"] {
            model.selectArea("shell-zsh", included: true)
            precondition(model.selectedItems["shell-zsh"]?.count == 12 && model.authorizedShellScripts.isEmpty)
            click(label, state: .mixed)
            precondition(model.developerGroupState(.shell) == .none && model.shellParentConsent == nil)
            let before = model.selection
            click(label, state: .off)
            precondition(model.shellParentConsent?.newScripts.map(\.id) == [scriptID] && model.selection == before)
            model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
            precondition(model.selection == before && model.authorizedShellScripts.isEmpty)
            click(label, state: .off)
            model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
            precondition(model.developerGroupState(.shell) == .all && model.authorizedShellScripts == [scriptID])
            model.selectItem("shell-zsh", item: aliases[0], included: false)
            precondition(model.authorizedShellScripts == [scriptID])
            model.selectItem("shell-zsh", item: aliases[0], included: true)
            click(label, state: .on)
            precondition(model.developerGroupState(.shell) == .none && model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
        }
        let before = model.selection
        for choice in [ShellParentConsent.Choice.aliasesOnly, .cancel, .includeScripts] {
            click("Select Scripts", state: .off)
            precondition(model.shellParentConsent?.selectAliases == false && model.shellParentConsent?.keepSelectionTitle == "Keep current selection")
            model.resolveShellParent(model.shellParentConsent!, choice: choice)
            precondition(model.selection.categories == before.categories && model.selectedItems["shell-zsh"]?.isEmpty != false)
            precondition(model.authorizedShellScripts == (choice == .includeScripts ? [scriptID] : []))
        }
        click("Select Scripts", state: .on)
        precondition(model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
        print("PASS: Rebuild native Shell/Custom Commands 12-of-12 aliases, 0-of-1 scripts: mixed/all clear; none requests exact consent; Cancel preserves; Scripts-only context; alias deselection preserves scripts")
    }

    @MainActor static func shellCustomChecks(core: URL, source: URL, python: URL, root: URL) async throws {
        try await shellParentUIChecks(core: core, source: source, python: python, root: root)
        try await shellParentUIChecks(core: core, source: source, python: python, root: root, checkContrast: true)
        let inspectionPath = core.appendingPathComponent("inspection.json"), mode = core.appendingPathComponent("mode")
        let original = try Data(contentsOf: inspectionPath), originalMode = try? Data(contentsOf: mode)
        let requestsPath = core.appendingPathComponent("requests.jsonl"), originalRequests = try? Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
        defer {
            try! original.write(to: inspectionPath)
            if let originalMode { try! originalMode.write(to: mode) } else { try? FileManager.default.removeItem(at: mode) }
            if let originalRequests { try! originalRequests.write(to: requestsPath) } else { try? FileManager.default.removeItem(at: requestsPath) }
        }
        let aliases = (1...3).map { "shell-alias:" + String(repeating: String($0), count: 64) }
        func script(_ path: String, _ ids: [String]) -> [String: Any] {
            ["id": SHA256.hash(data: Data(("shell-script:" + path).utf8)).map { String(format: "%02x", $0) }.joined(),
             "path": path, "alias_ids": ids, "observation_id": String(repeating: "e", count: 64)]
        }
        let candidates = [script(".local/bin/platform-info", Array(aliases.prefix(2))), script(".local/bin/version-info", [aliases[2]])]
        let rows: [[String: Any]] = [["domain": "shell-zsh", "label": "Aliases & Functions", "selection_mode": "items", "availability": "available",
            "reason": NSNull(), "items": zip(aliases, ["platform", "system-info", "version"]).map { ["item_id": $0, "label": $1] }]]
        var inspection: [String: Any] = ["format_version": 1, "selected_categories": ["shell-zsh"], "selected_item_counts": ["shell-zsh": 3], "secure_component": false,
            "restore_selection": ["groups": [["id": "Shell", "domains": ["shell-zsh"]]], "inventory": rows], "shell_script_candidates": candidates]
        try JSONSerialization.data(withJSONObject: inspection).write(to: inspectionPath)
        try write("shell-custom", mode)
        let runtime = CoreRuntime(operationLogs: nil)
        let model = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
        model.choose(source); await model.waitForCompletion()
        precondition(model.state == .review && model.authorizedShellScripts.isEmpty && model.shellScriptCandidates.count == 2)
        let initial = model.selection
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.count == 2 && model.selection == initial && !model.canPreview)
        model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
        precondition(model.selection == initial && model.authorizedShellScripts.isEmpty)
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.selectedItemCount == 3 && model.authorizedShellScripts.isEmpty)
        precondition(model.developerGroupState(.shell) == .mixed)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && !model.canRebuild && model.preparation?.shellScripts == nil)
        precondition(model.preparation!.plan.allSatisfy { $0.disposition == "blocked" })
        model.back()
        let shared = candidates[0]["id"] as! String, other = candidates[1]["id"] as! String
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
        precondition(model.authorizedShellScripts == [shared, other])
        precondition(model.developerGroupState(.shell) == .all)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent == nil && model.authorizedShellScripts == [shared, other])
        model.selectAllShellScripts(included: false)
        precondition(model.authorizedShellScripts.isEmpty && model.developerGroupState(.shell) == .mixed)
        model.selectAllShellScripts(included: true)
        precondition(model.authorizedShellScripts == [shared, other] && model.shellParentConsent == nil)
        model.selectShellScript(other, included: false)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.map(\.id) == [other])
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.authorizedShellScripts == [shared])
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
        precondition(model.authorizedShellScripts == [shared] && model.selectedItemCount == 3)
        model.selectItem("shell-zsh", item: aliases[2], included: false)
        precondition(model.authorizedShellScripts == [shared] && model.selectedItemCount == 2)
        model.selectItem("shell-zsh", item: aliases[0], included: false)
        model.selectItem("shell-zsh", item: aliases[1], included: false)
        precondition(model.authorizedShellScripts == [shared] && !model.canPreview && model.shellSelectionIssue != nil)
        model.selectItem("shell-zsh", item: aliases[0], included: true)
        model.selectItem("shell-zsh", item: aliases[1], included: true)
        precondition(model.shellSelectionIssue == nil && model.canPreview)
        let tree = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true).union([ShellCommandPresentation.scriptsID])
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-selection-" + (dark ? "dark" : "light"), selectionTree: tree, dark: dark) }
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.canRebuild && model.preparation?.shellScripts?.count == 1)
        precondition(model.preparation?.selectedItemCounts["shell-zsh"] == 2 && model.shellScriptConsentReady)
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-preview-" + (dark ? "dark" : "light"), expanded: true, dark: dark) }
        model.requestRebuild(); precondition(model.state == .confirming && model.authorizedShellScripts == [shared])
        model.cancelRebuildConfirmation(); model.back()
        precondition(model.state == .review && model.authorizedShellScripts == [shared])
        model.selectShellScript(shared, included: false)
        precondition(model.preparation == nil)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && !model.canRebuild)
        model.back(); model.selectShellScript(shared, included: true)
        try write("shell-custom-matching", mode)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && !model.canRebuild && model.preparation?.shellScripts == nil)
        let tasks = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        precondition(tasks.domains.allSatisfy { !RestorePreviewVisibility.includes($0) }, "Matching aliases must remain suppressed in Preview")
        model.back()
        var changedCandidates = candidates
        changedCandidates[0]["observation_id"] = String(repeating: "f", count: 64)
        inspection["shell_script_candidates"] = changedCandidates
        try JSONSerialization.data(withJSONObject: inspection).write(to: inspectionPath)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .failed && model.technicalReason == "script_selection_changed"
                     && model.authorizedShellScripts.isEmpty && model.preparation == nil,
                     "A changed payload at the same path cannot inherit Restore authorization")
        model.back(); model.choose(source); await model.waitForCompletion()
        precondition(model.authorizedShellScripts.isEmpty, "Bundle re-entry cannot inherit Restore consent")
        model.selectDeveloperGroup(.shell, included: true)
        let stalePrompt = model.shellParentConsent!
        inspection.removeValue(forKey: "shell_script_candidates")
        try JSONSerialization.data(withJSONObject: inspection).write(to: inspectionPath)
        model.choose(source); await model.waitForCompletion()
        model.resolveShellParent(stalePrompt, choice: .includeScripts)
        precondition(model.state == .review && model.shellScriptCandidates.isEmpty)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent == nil && model.authorizedShellScripts.isEmpty && model.developerGroupState(.shell) == .all)
        let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        precondition(!requests.contains("restore_execute"), "UI fixture never mutates")
        print("PASS: native Rebuild Scripts default-off, shared file selection, consent-independent Preview blockers, read-only Confirmation, matching suppression, counts and Bundle re-entry")
    }
    private final class SecureExpansion: ObservableObject { @Published var ids: Set<String> = [] }
    private struct SecureSelectionHost: View {
        @ObservedObject var expansion: SecureExpansion
        let model: RestoreModel
        var body: some View {
            RestoreSelectionContent(model: model, expansion: $expansion.ids)
                .padding(16).frame(width: 785).background(Color(nsColor: .windowBackgroundColor))
        }
    }
    private struct SecureExpandHost: View {
        @ObservedObject var expansion: SecureExpansion
        let ids: Set<String>
        var body: some View {
            CaptureExpandButton(ids: ids, title: "For Experienced Users", expanded: $expansion.ids).frame(width: 120, height: 36)
        }
    }
    private struct SecureFrames: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
    }
    private struct SecureRestoreHost: View {
        @ObservedObject var expansion: SecureExpansion
        let model: RestoreModel
        let runtime: CoreRuntime
        var body: some View {
            VStack(spacing: 0) {
                WorkflowContentViewport(pinned: true) {
                    RestoreView(model: model, runtime: runtime, categoryExpansion: .constant(true), selectionExpansion: $expansion.ids,
                        showsRebuildActions: false, showsPreviewActions: false, showsSelectionActions: false,
                        showsPreparationActions: false, showsResultActions: false).padding(16)
                }
                Divider()
                footer.modifier(WorkspaceFooterPadding())
                    .background(GeometryReader { Color.clear.preference(key: SecureFrames.self, value: ["footer": $0.frame(in: .named("restore"))]) })
            }.coordinateSpace(name: "restore")
        }
        @ViewBuilder var footer: some View {
            if model.state == .review {
                RestoreSelectionActions(status: model.selectionSummary, canPreview: model.canPreview, preview: {})
            } else if model.state == .result, let result = model.executionResult {
                RestoreResultActions(result: result, refresh: {}, done: {}, logRuntime: runtime)
            } else {
                RestorePreviewActions(back: {}, refresh: {}, rebuild: {}, canRebuild: model.canRebuild, showsRebuild: model.hasAutomaticSelection)
            }
        }
    }
    @MainActor static func secureRestoreLayout(_ model: RestoreModel, _ runtime: CoreRuntime, phase: String) async throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        _ = NSApplication.shared
        let output = DesktopTestArtifacts.directory.appendingPathComponent("Stage16HSecureRestore")
        func descendants<T: NSView>(_ view: NSView, _: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, T.self) }
        }
        for width: CGFloat in [580, 1040] { for dark in [false, true] {
            let expansion = SecureExpansion()
            var footer = CGRect.zero
            let host = NSHostingView(rootView: SecureRestoreHost(expansion: expansion, model: model, runtime: runtime)
                .onPreferenceChange(SecureFrames.self) { footer = $0["footer"] ?? .zero }
                .frame(width: width, height: 640).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            func settle() async { try? await Task.sleep(for: .milliseconds(60)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded() }
            await settle()
            let selection = model.selection, included = model.includeSecure, prepared = model.preparation?.preparedPlanID
            let scrolls = descendants(host, NSScrollView.self)
            precondition(scrolls.count == 1)
            let scroll = scrolls[0], document = scroll.documentView!, before = footer
            if model.state == .review {
                precondition(!descendants(host, NSButton.self).contains { $0.accessibilityLabel() == "Select SSH Keys" },
                             "SSH is collapsed by default")
                expansion.ids = [CaptureHierarchy.sshID]; await settle()
                let boxes = descendants(host, NSButton.self).filter { $0.target is NativeSelectionCheckbox.Coordinator }
                let secure = boxes.first { $0.accessibilityLabel() == "Select SSH Keys" }
                precondition((secure != nil) == (model.inspection?.secureComponent == true))
                if let secure, let advanced = boxes.first(where: { $0.accessibilityLabel() == "Select Git" }) {
                    let a = advanced.convert(advanced.bounds, to: host), s = secure.convert(secure.bounds, to: host)
                    precondition(abs(s.minX - a.minX - CaptureReviewPresentation.hierarchyStep) < 1 && s.minY > a.minY + 96)
                    for _ in 0..<2 {
                        precondition(NSApp.sendAction(secure.action!, to: secure.target, from: secure)); await settle()
                        precondition(model.selection == selection && expansion.ids == [CaptureHierarchy.sshID])
                    }
                    for _ in 0..<2 {
                        precondition(NSApp.sendAction(advanced.action!, to: advanced.target, from: advanced)); await settle()
                        precondition(model.includeSecure == included && expansion.ids == [CaptureHierarchy.sshID])
                    }
                    let point = host.convert(NSPoint(x: host.bounds.width - 38, y: s.midY), to: nil)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
                    }
                    await settle()
                    precondition(expansion.ids == [CaptureHierarchy.sshID, CaptureHierarchy.secureTransferID], "Secure disclosure must not change selection")
                }
                expansion.ids = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: false)
                    .union(RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true, secureAvailable: model.inspection?.secureComponent == true))
                await settle()
            }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.frame.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView); await settle()
            precondition(footer == before && footer.height > 0, "Fixed footer: before \(before), after \(footer)")
            precondition(document.frame.width <= scroll.contentView.bounds.width + 1)
            precondition(abs(scroll.contentView.bounds.minY - max(0, document.frame.height - scroll.contentView.bounds.height)) < 1)
            precondition(model.selection == selection && model.includeSecure == included && model.preparation?.preparedPlanID == prepared)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("\(phase)-\(Int(width))-\(dark ? "dark" : "light").png"))
            print("PASS: Secure Restore \(phase), native layout/scroll/fixed actions at \(Int(width))pt \(dark ? "Dark" : "Light")")
        } }
    }
    // Check the actual writer descriptor, even if a different store's
    // history could otherwise produce the same operation names.
    private final class JournalTrace: @unchecked Sendable {
        private let lock = NSLock()
        private var paths = Set<String>()

        func sync(_ fd: Int32) -> Int32 {
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            precondition(fcntl(fd, F_GETPATH, &path) == 0)
            lock.withLock { _ = paths.insert(String(cString: path)) }
            return Darwin.fsync(fd)
        }

        func verify(_ history: [OperationLogHistory], in directory: URL) {
            let expected = Set(history.map { directory.appendingPathComponent($0.id.uuidString + ".jsonl").path })
            precondition(!expected.isEmpty && lock.withLock { paths == expected })
            print("PASS: all \(expected.count) journal writer paths match the isolated Restore fixture")
        }
    }

    private final class SecureClock: @unchecked Sendable {
        private let lock = NSLock()
        private var offset: TimeInterval = 0
        func now() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return ProcessInfo.processInfo.systemUptime + offset }
        func expire() { lock.lock(); offset += 121; lock.unlock() }
    }

    // Both fixtures start Execute with a pristine admission path. The only
    // existing directory whose entries change is HOME itself.
    static func checkAdmission(_ home: URL, before: [String: Data], after: [String: Data]) throws {
        let fm = FileManager.default
        let base = home.appendingPathComponent("Library/Application Support/Macseed/ExternalProcesses")
        let journal = base.appendingPathComponent("active.json")
        let lock = base.appendingPathComponent("lifecycle.lock")
        var unchanged = after
        var added = [journal, lock]
        var parent = base
        while parent.path != home.path {
            precondition(parent.path.hasPrefix(home.path + "/"))
            added.append(parent)
            parent.deleteLastPathComponent()
        }
        for path in added {
            var info = stat()
            let file = path == journal || path == lock
            precondition(before[path.path] == nil && unchanged.removeValue(forKey: path.path) != nil)
            precondition(lstat(path.path, &info) == 0 && info.st_uid == getuid())
            precondition(info.st_mode == (file ? S_IFREG | 0o600 : S_IFDIR | 0o700))
            if file { precondition(info.st_nlink == 1) }
        }
        let owner = try String(contentsOf: lock, encoding: .utf8)
        precondition(owner.range(of: "^[0-9a-f]{32}\\z", options: .regularExpression) != nil)
        let receipt = try JSONDecoder().decode(CoreJSON.self, from: Data(contentsOf: journal))
        precondition(receipt == .object(["contract": .integer(1), "tool": .string("external_process"),
            "owner": .string(owner), "state": .string("quiescent"), "quiescence_confirmed": .bool(true)]))
        let old = String(decoding: before[home.path]!, as: UTF8.self).split(separator: ":")
        let new = String(decoding: unchanged[home.path]!, as: UTF8.self).split(separator: ":")
        precondition(old.prefix(4) == new.prefix(4) && Int(new[4]) == Int(old[4])! + 1)
        unchanged[home.path] = before[home.path]
        precondition(unchanged == before && !fm.fileExists(atPath: home.appendingPathComponent(".ssh").path))
    }

    // Keep HOME under the runner's resolved path. FileManager.temporaryDirectory
    // may use the /var alias, which is not an admissible SSH destination.
    static var secureFixtureBase: URL {
        ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? URL(fileURLWithPath: "/private/tmp")
    }

    @MainActor static func securePassphraseChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = secureFixtureBase.appendingPathComponent("macseed-passphrase-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        // The separate CLI-route fixture can use a verified historical age on a controlled PATH.
        let directories = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":")
        guard let age = directories.filter({ $0.hasPrefix("/") }).map({ $0 + "/age" }).first(where: fm.isExecutableFile(atPath:)) else {
            preconditionFailure("CLI age fixture required")
        }
        let keySecret = Data(("fixture-key-" + UUID().uuidString).utf8), bundleSecret = Data(("fixture-bundle-" + UUID().uuidString).utf8)
        let setup = Process(), input = Pipe()
        setup.executableURL = python
        setup.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/Tests/SecureRestoreFixture.py").path, repository.path, root.path, age, "--capture-source", "--passphrase-source"]
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path, "PYTHONDONTWRITEBYTECODE": "1"]
        setup.standardInput = input; setup.standardOutput = FileHandle.nullDevice; setup.standardError = FileHandle.nullDevice
        try setup.run(); try input.fileHandleForWriting.write(contentsOf: keySecret + Data([10]) + bundleSecret)
        try input.fileHandleForWriting.close(); setup.waitUntilExit()
        precondition(setup.terminationStatus == 0, "Disposable source setup failed")
        let core = root.appendingPathComponent("core"), source = root.appendingPathComponent("home"), target = root.appendingPathComponent("target"), bin = root.appendingPathComponent("bin")
        let ssh = target.appendingPathComponent(".ssh")
        try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let logs = OperationLogStore(directory: root.appendingPathComponent("operations")), runtime = CoreRuntime(operationLogs: logs)
        let bundledOnly = CommandLine.arguments.contains("--bundled-age-only")
        let application = root.appendingPathComponent("Fixture.app")
        let resources = application.appendingPathComponent("Contents/Resources")
        let embeddedAge = application.appendingPathComponent("Contents/Helpers/age")
        if bundledOnly {
            let preparation = Process()
            preparation.executableURL = python
            #if arch(arm64)
            let architecture = "arm64"
            #elseif arch(x86_64)
            let architecture = "x86_64"
            #else
            #error("Unsupported bundled age test architecture")
            #endif
            preparation.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/prepare-age.py").path, resources.path, architecture]
            preparation.standardOutput = FileHandle.nullDevice; preparation.standardError = FileHandle.nullDevice
            try preparation.run(); preparation.waitUntilExit(); precondition(preparation.terminationStatus == 0)
            let descriptor: [String: Any] = ["Version": 1, "Mode": "development", "CoreRoot": core.path, "PythonExecutable": python.path]
            try PropertyListSerialization.data(fromPropertyList: descriptor, format: .xml, options: 0).write(to: resources.appendingPathComponent("CoreRuntime.plist"))
            try fm.removeItem(at: bin.appendingPathComponent("age"))
            try fm.removeItem(at: bin.appendingPathComponent("brew"))
        }
        func location(_ home: URL) throws -> CoreLocation {
            if !bundledOnly { return CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin]) }
            let resolved = try CoreLocationResolver(resources: resources).resolve()
            precondition(resolved.applicationBundle?.path == application.path)
            let value = CoreLocation(root: resolved.root, python: resolved.python, home: home, temporaryBase: root,
                                     toolDirectories: [bin], applicationBundle: resolved.applicationBundle)
            precondition(value.environment(temporary: root)["MACSEED_DESKTOP_BUNDLE"] == application.path)
            precondition(!value.environment(temporary: root)["PATH"]!.contains("/opt/homebrew"))
            return value
        }
        var capture = CaptureModel(runtime: runtime, location: try location(source))
        let restore = RestoreModel(runtime: runtime, location: try location(target))
        var identities: [CoreCaptureSecureInventory.Identity] = []
        func snapshot(_ directory: URL) throws -> [String: Data] {
            var values: [String: Data] = [:]
            for url in [directory] + ((fm.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []) {
                var info = stat(); precondition(lstat(url.path, &info) == 0)
                var data = Data("\(info.st_dev):\(info.st_ino):\(info.st_mode):\(info.st_uid):\(info.st_nlink):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)".utf8)
                if info.st_mode & S_IFMT == S_IFREG { data += try Data(contentsOf: url) }
                values[url.path] = data
            }
            return values
        }
        func staging() throws -> Set<String> {
            let prefixes = ["ssh-migrate-", "macseed-evidence-", "macseed-capture-", "macseed-restore-", "macseed-secure-"]
            return Set(try [root, URL(fileURLWithPath: "/private/tmp")].flatMap { base in
                try fm.contentsOfDirectory(atPath: base.path).filter { name in prefixes.contains { name.hasPrefix($0) } }.map { base.path + "/" + $0 }
            })
        }
        func interact(_ mode: String = "valid", preview: Bool = false) async throws -> [CoreSecureChallenge] {
            let deadline = Date().addingTimeInterval(120)
            var seen = Set<String>(), challenges: [CoreSecureChallenge] = []
            while capture.busy || restore.busy || runtime.isActive {
                precondition(Date() < deadline, "Secure fixture timed out")
                if let challenge = runtime.secureChallenge, seen.insert(challenge.challengeID).inserted {
                    precondition(challenge.operationID == runtime.operationID)
                    if preview { precondition(challenge.kind == .bundleUnlock, "Preview requested a key passphrase or import consent") }
                    challenges.append(challenge)
                    var response = CoreSecureResponse.secret(bundleSecret)
                    if challenge.kind == .sshKeyUnlock {
                        guard let identity = challenge.identity, let expected = identities.first(where: { $0.label == identity.name }) else { preconditionFailure("Missing authoritative identity context") }
                        precondition(identity.keyType == expected.keyType && identity.fingerprint == expected.fingerprint && identity.typeLabel == "Ed25519")
                        let position = identities.map(\.label).sorted().firstIndex(of: identity.name)! + 1
                        precondition(identity.position == position && identity.total == identities.count && identity.name != "id_plain")
                        let secret = identity.name == "id_second" ? Data(keySecret.reversed()) : keySecret
                        response = .secret(mode == "reject" || (mode == "retry" && challenge.attempt == 1) ? Data("incorrect-fixture-passphrase".utf8) : secret)
                        if challenge.attempt > 1 { precondition(challenges.dropLast().last?.identity == challenge.identity) }
                    } else {
                        precondition(challenge.identity == nil)
                        if challenge.kind == .importConfirmation {
                            if mode == "race" { try install(); try Data("preserve changed target".utf8).write(to: ssh.appendingPathComponent("id_disposable")) }
                            response = .confirmImport
                        }
                    }
                    if mode == "cancel" { response = .cancel }
                    precondition(runtime.respond(to: challenge, with: response))
                    precondition(runtime.secureChallenge == nil)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await capture.waitForCompletion(); await restore.waitForCompletion()
            precondition(runtime.secureChallenge == nil)
            if let last = challenges.last { precondition(!runtime.respond(to: last, with: .secret(bundleSecret))) }
            return challenges
        }
        func createBundle(_ name: String) async throws -> URL {
            let before = try snapshot(source), temporary = try staging()
            capture.scan(); await capture.waitForCompletion()
            precondition(capture.state == .review && capture.selectedSecureIdentities.isEmpty)
            identities = capture.secureInventory.items
            for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: category.id == "homebrew-packages") }
            for identity in identities { capture.selectSecureIdentity(identity.id, included: true) }
            let bundle = root.appendingPathComponent(name + ".mbt")
            capture.prepare(destination: bundle); await capture.waitForCompletion()
            precondition(capture.state == .confirmation)
            capture.create(); let challenges = try await interact()
            precondition(capture.state == .result && capture.publicationEvidence == .occurred && capture.publication?.bundle.secureComponent == true, "Secure Capture failed")
            precondition(challenges.filter { $0.kind == .sshKeyUnlock }.count == identities.count - 1 && challenges.last?.kind == .bundleEncrypt)
            precondition(try! snapshot(source) == before && staging() == temporary)
            return bundle
        }
        func choose(_ bundle: URL, secure: Bool = true) async {
            restore.choose(bundle); await restore.waitForCompletion()
            precondition(restore.state == .review && !restore.includeSecure)
            for area in restore.eligibleAreas { restore.selectArea(area.id, included: false) }
            restore.selectSecureTransfer(secure)
        }
        func clearTarget() throws { if fm.fileExists(atPath: ssh.path) { try fm.removeItem(at: ssh) } }
        func install() throws {
            try fm.createDirectory(at: ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for identity in identities { for suffix in ["", ".pub"] {
                let destination = ssh.appendingPathComponent(identity.label + suffix)
                try Data(contentsOf: source.appendingPathComponent(".ssh/" + identity.label + suffix)).write(to: destination)
                try fm.setAttributes([.posixPermissions: suffix.isEmpty ? 0o600 : 0o644], ofItemAtPath: destination.path)
            } }
        }
        func preview(_ decision: CoreSecureComparison.Decision?, mode: String = "valid") async throws {
            let before = try snapshot(target), config = try snapshot(core.appendingPathComponent("config")), temporary = try staging()
            restore.refreshPreview(); let challenges = try await interact(mode, preview: true)
            precondition(challenges.map(\.kind) == [.bundleUnlock])
            precondition(try! snapshot(target) == before && snapshot(core.appendingPathComponent("config")) == config && staging() == temporary, "Preview changed target/configuration or leaked plaintext")
            if let decision {
                precondition(restore.state == .preview && restore.preparation?.secureComparison?.decision == decision, "Wrong secure comparison result")
                let tasks = RestoreTaskPresentation(preview: restore.preview!, plan: restore.preparation!)
                let secure = tasks.domains.first { $0.id == CoreRestorePreparation.secureDomain }!
                let counts = RestorePreviewMetrics.counts([secure])
                precondition(counts.matching == (decision == .allMatch ? 1 : 0) && counts.changes == (decision == .importRequired ? 1 : 0) && counts.attention == (decision == .conflict ? 1 : 0))
                let badges = RestorePreviewMetrics.badges(secure)
                precondition(badges.map(\.0) == (decision == .allMatch ? [] : [decision == .conflict ? "Attention" : "Planned"]))
                precondition(badges.map(\.1) == (decision == .allMatch ? [] : [1]))
                precondition(restore.canRebuild == (decision == .importRequired))
            } else { precondition(restore.preparation == nil && restore.preview == nil && !restore.canRebuild) }
            precondition(!runtime.events.contains { $0.type == "secure_publication_started" || $0.type == "operation_record" })
            let raw = try JSONEncoder().encode(runtime.events.map(\.fields))
            precondition(identities.allSatisfy { raw.range(of: Data($0.label.utf8)) == nil && raw.range(of: Data($0.fingerprint.utf8)) == nil })
        }
        func execute(_ mode: String = "valid") async throws -> [CoreSecureChallenge] {
            let before = try snapshot(target), temporary = try staging()
            precondition(restore.canRebuild)
            restore.requestRebuild(); restore.confirmRebuild()
            let challenges = try await interact(mode)
            precondition(restore.state == .result && challenges.first?.kind == .bundleUnlock)
            let evidence = CoreSecureRestoreEvidence(events: restore.categoryPresentationEvents)
            if mode == "reject" {
                precondition(challenges.filter { $0.kind == .sshKeyUnlock }.map(\.attempt) == [1, 2, 3])
                precondition(!challenges.contains { $0.kind == .importConfirmation } && !evidence.verified && restore.executionResult?.outcome == .failedBeforeMutation)
                precondition(runtime.termination?.terminal?.code == "secure_key_unlock_rejected")
                try checkAdmission(target, before: before, after: snapshot(target))
            } else if mode == "race" {
                precondition(!evidence.verified && restore.executionResult?.outcome != .clean)
                precondition(try! Data(contentsOf: ssh.appendingPathComponent("id_disposable")) == Data("preserve changed target".utf8))
            } else {
                precondition(evidence.verified && restore.executionResult?.outcome == .clean, "Importer evidence/Verification missing")
                precondition(challenges.filter { $0.kind == .importConfirmation }.count == 1)
                for identity in identities { for suffix in ["", ".pub"] {
                    precondition(try! Data(contentsOf: ssh.appendingPathComponent(identity.label + suffix)) == Data(contentsOf: source.appendingPathComponent(".ssh/" + identity.label + suffix)))
                } }
            }
            precondition(try! staging() == temporary, "Execute leaked staging")
            let raw = try JSONEncoder().encode(runtime.events.map(\.fields))
            precondition(identities.allSatisfy { raw.range(of: Data($0.label.utf8)) == nil && raw.range(of: Data($0.fingerprint.utf8)) == nil })
            return challenges
        }
        let bundle = try await createBundle("two-keys")
        precondition(identities.count == 2)
        print("PASS: production Secure Capture with protected + plain Ed25519; authoritative per-key context; source unchanged")
        if bundledOnly {
            await choose(bundle); try await preview(.importRequired)
            _ = try await execute()
            await choose(bundle); try await preview(.allMatch)
            print("PASS: bundled age Capture -> missing Preview -> verified import -> matching Preview, without external age or Homebrew on controlled PATH")
            let fake = bin.appendingPathComponent("age"), marker = root.appendingPathComponent("age-hijacked")
            let fakeBody = "#!/bin/sh\ntouch '" + marker.path + "'\nexit 99\n"
            func installFake() throws {
                if fm.fileExists(atPath: fake.path) { try fm.removeItem(at: fake) }
                try Data(fakeBody.utf8).write(to: fake); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
            }
            try installFake()
            let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
            setenv("PATH", bin.path + ":/opt/homebrew/bin:" + inheritedPath, 1)
            defer { setenv("PATH", inheritedPath, 1) }
            await choose(bundle); try await preview(.allMatch)
            precondition(!fm.fileExists(atPath: marker.path))
            print("PASS: fake age earlier in inherited AND controlled PATH cannot hijack Desktop decryption")
            // Previous external-age route is used only to create a compatibility
            // Bundle. It never supplies the packaged executable or Desktop resolver.
            try fm.removeItem(at: fake); try fm.createSymbolicLink(at: fake, withDestinationURL: URL(fileURLWithPath: age))
            capture = CaptureModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: source, temporaryBase: root, toolDirectories: [bin]))
            let legacy = try await createBundle("previous-external-age")
            await choose(legacy); try await preview(.allMatch)
            try installFake()
            capture = CaptureModel(runtime: runtime, location: try location(source))
            print("PASS: production Bundle encrypted by the previous external-age route decrypts with bundled age")
            let originalAge = try Data(contentsOf: embeddedAge)
            for invalid in ["missing", "corrupt"] {
                if invalid == "missing" { try fm.removeItem(at: embeddedAge) }
                else { var corrupt = originalAge; corrupt[corrupt.count - 1] ^= 1; try corrupt.write(to: embeddedAge); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: embeddedAge.path) }
                let before = try snapshot(target)
                await choose(bundle); restore.refreshPreview(); let challenges = try await interact()
                precondition(challenges.isEmpty && restore.state == .failed && restore.technicalReason == "secure_comparison_unavailable" && !restore.canRebuild)
                precondition(try! snapshot(target) == before)
                capture.scan(); await capture.waitForCompletion()
                precondition(capture.state == .review)
                for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: false) }
                for identity in capture.secureInventory.items { capture.selectSecureIdentity(identity.id, included: true) }
                capture.prepare(destination: root.appendingPathComponent(invalid + ".mbt")); await capture.waitForCompletion()
                precondition(capture.state == .failed && capture.failure?.technicalReason == "age_unavailable")
                runtime.start(CoreRequest(.capabilities), location: try location(target)); await runtime.waitForCompletion()
                precondition(runtime.termination?.terminal?.type == "completed")
                precondition(!fm.fileExists(atPath: marker.path))
                try originalAge.write(to: embeddedAge); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: embeddedAge.path)
            }
            print("PASS: missing/corrupt bundled age blocks secure work before prompts; ordinary scan/capabilities continue; no external fallback")
            let forbidden = [keySecret, bundleSecret, Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)] + identities.flatMap { [Data($0.label.utf8), Data($0.fingerprint.utf8)] }
            for entry in try await logs.history() {
                let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
                precondition(forbidden.allSatisfy { report.utf8.range(of: $0) == nil })
            }
            for base in [logs.directory, core.appendingPathComponent("logs")] {
                for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                    if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        let raw = try Data(contentsOf: file); precondition(forbidden.allSatisfy { raw.range(of: $0) == nil })
                    }
                }
            }
            print("PASS: bundled workflow credentials/key context absent from logs and diagnostics; Preview target/config snapshots and staging checks preserved")
            return
        }
        await choose(bundle)
        try fm.createDirectory(at: DesktopTestArtifacts.directory.appendingPathComponent("Stage16HSecureRestore"), withIntermediateDirectories: true)
        try await secureRestoreLayout(restore, runtime, phase: "passphrase-selection")
        try await preview(.importRequired)
        try install(); try await preview(.allMatch)
        try Data(contentsOf: source.appendingPathComponent(".ssh/id_plain.pub")).write(to: ssh.appendingPathComponent("id_disposable.pub"))
        try await preview(.conflict)
        try install(); try fm.removeItem(at: ssh.appendingPathComponent("id_disposable.pub")); try await preview(.conflict)
        try install(); try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: ssh.appendingPathComponent("id_disposable").path); try await preview(.conflict)
        print("PASS: missing/matching/different/partial/unsafe Preview: Bundle prompt 1, key prompts 0, one metric/pill, no target/config writes or plaintext residue")
        try clearTarget(); await choose(bundle); try await preview(nil, mode: "cancel")
        print("PASS: cancelled Preview clears comparison and never presents confirmed result text")
        await choose(bundle); try await preview(.importRequired)
        let rejected = try await execute("reject")
        precondition(rejected.filter { $0.kind == .sshKeyUnlock }.allSatisfy { $0.identity == rejected[1].identity })
        print("PASS: Execute requires crypto validation; three wrong key passphrases cannot import or produce Verified")
        await choose(bundle); try await preview(.importRequired)
        let retried = try await execute("retry")
        precondition(retried.map(\.kind) == [.bundleUnlock, .sshKeyUnlock, .sshKeyUnlock, .importConfirmation])
        print("PASS: Execute retry keeps exact name/type/fingerprint/position; one correct unlock; unchanged key encryption; authoritative import Verification")
        try clearTarget(); await choose(bundle); try await preview(.importRequired)
        let fresh = try await execute()
        precondition(fresh.map(\.kind) == [.bundleUnlock, .sshKeyUnlock, .importConfirmation])
        print("PASS: new operation re-prompts; exact-byte validation evidence is operation-local, no password cache")
        try clearTarget(); await choose(bundle); try await preview(.importRequired); _ = try await execute("race")
        print("PASS: target change at confirmation defeats cached proof; conflict bytes preserved, no false Verified")
        try clearTarget()
        for suffix in ["", ".pub"] { try fm.copyItem(at: root.appendingPathComponent("disposable_second" + suffix), to: source.appendingPathComponent(".ssh/id_second" + suffix)) }
        let multiple = try await createBundle("three-keys")
        await choose(multiple); try await preview(.importRequired)
        let distinct = try await execute()
        let keys = distinct.filter { $0.kind == .sshKeyUnlock }
        precondition(keys.count == 2 && Set(keys.compactMap { $0.identity?.fingerprint }).count == 2 && keys.map(\.attempt) == [1, 1])
        print("PASS: two distinct protected keys use different passphrases/context; plain key never prompts; no repeated post-import unlock")
        let forbidden = [keySecret, Data(keySecret.reversed()), bundleSecret, Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)] + identities.flatMap { [Data($0.label.utf8), Data($0.fingerprint.utf8)] }
        for entry in try await logs.history() {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(forbidden.allSatisfy { report.utf8.range(of: $0) == nil })
        }
        for base in [logs.directory, core.appendingPathComponent("logs")] {
            for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let raw = try Data(contentsOf: file); precondition(forbidden.allSatisfy { raw.range(of: $0) == nil })
                }
            }
        }
        print("PASS: no credentials, transient key context or private bytes in Core/Desktop logs, JSONL interaction events or diagnostics")
    }

    @MainActor static func secureStartupChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default, name = "macseed-secure-startup-" + UUID().uuidString
        let root = URL(fileURLWithPath: "/private/tmp/" + name)
        let alias = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: alias, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: alias) }
        guard let age = ["/opt/homebrew/bin/age", "/usr/local/bin/age"].first(where: fm.isExecutableFile(atPath:)) else { preconditionFailure("Existing age required; no installation attempted") }
        let keySecret = Data(("fixture-key-" + UUID().uuidString).utf8), bundleSecret = Data(("fixture-bundle-" + UUID().uuidString).utf8)
        let setup = Process(), input = Pipe()
        setup.executableURL = python
        setup.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/Tests/SecureRestoreFixture.py").path, repository.path, root.path, age, "--capture-source"]
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path, "PYTHONDONTWRITEBYTECODE": "1"]
        setup.standardInput = input; setup.standardOutput = FileHandle.nullDevice; setup.standardError = FileHandle.nullDevice
        try setup.run(); try input.fileHandleForWriting.write(contentsOf: keySecret + Data([10]) + bundleSecret)
        try input.fileHandleForWriting.close(); setup.waitUntilExit()
        precondition(setup.terminationStatus == 0, "Disposable Capture source setup failed")
        let core = root.appendingPathComponent("core"), source = root.appendingPathComponent("home"), target = root.appendingPathComponent("target"), bin = root.appendingPathComponent("bin")
        try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let logs = OperationLogStore(directory: root.appendingPathComponent("operations")), runtime = CoreRuntime(operationLogs: logs)
        let capture = CaptureModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: source, temporaryBase: root, toolDirectories: [bin]))
        // Use the actual native /var temporary spelling that earlier /private/tmp
        // fixtures missed. HOME stays canonical, as required by migration.
        let restore = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: target, temporaryBase: alias, toolDirectories: [bin]))
        let canonicalTemporary = realpath(alias.path, nil)!
        precondition(String(cString: canonicalTemporary) != alias.path, "Fixture must exercise the native temporary-directory alias")
        free(canonicalTemporary)
        func snapshot(_ directory: URL) throws -> [String: Data] {
            var values: [String: Data] = [:]
            for url in [directory] + ((fm.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []) {
                var info = stat(); precondition(lstat(url.path, &info) == 0)
                var data = Data("\(info.st_dev):\(info.st_ino):\(info.st_mode):\(info.st_uid):\(info.st_nlink):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)".utf8)
                if info.st_mode & S_IFMT == S_IFREG { data += try Data(contentsOf: url) }
                values[url.path] = data
            }
            return values
        }
        func staging() throws -> Set<String> {
            Set(try fm.contentsOfDirectory(atPath: "/private/tmp").filter { $0.hasPrefix("ssh-migrate-") || $0.hasPrefix("macseed-evidence-") || $0.hasPrefix("macseed-capture-") })
                .union(try fm.contentsOfDirectory(atPath: alias.path))
        }
        func interact() async -> [CoreSecureChallenge] {
            let deadline = Date().addingTimeInterval(90)
            var seen = Set<String>(), challenges: [CoreSecureChallenge] = []
            while capture.busy || restore.busy || runtime.isActive {
                if Date() > deadline {
                    capture.cancel(); restore.cancel(); runtime.cancel(); await runtime.waitForCompletion()
                    preconditionFailure("Secure startup fixture timed out")
                }
                if let challenge = runtime.secureChallenge, seen.insert(challenge.challengeID).inserted {
                    precondition(challenge.operationID == runtime.operationID && challenge.attempt == 1)
                    precondition(challenge.kind != .importConfirmation, "Preview must never request import consent")
                    challenges.append(challenge)
                    precondition(runtime.respond(to: challenge, with: .secret(challenge.kind == .sshKeyUnlock ? keySecret : bundleSecret)))
                    precondition(runtime.secureChallenge == nil)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await capture.waitForCompletion(); await restore.waitForCompletion()
            precondition(runtime.secureChallenge == nil)
            if let last = challenges.last { precondition(!runtime.respond(to: last, with: .secret(bundleSecret))) }
            return challenges
        }
        let sourceBefore = try snapshot(source)
        func createBundle(secure: Bool) async throws -> URL {
            capture.scan(); await capture.waitForCompletion()
            precondition(capture.state == .review && capture.selectedSecureIdentities.isEmpty && capture.secureInventory.items.count == 1)
            for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: category.id == "homebrew-packages") }
            if secure { capture.selectSecureIdentity(capture.secureInventory.items[0].id, included: true) }
            let bundle = root.appendingPathComponent(secure ? "captured.mbt" : "ordinary.mbt")
            capture.prepare(destination: bundle); await capture.waitForCompletion()
            precondition(capture.state == .confirmation, "Production Capture preparation failed")
            capture.create(); let challenges = await interact()
            precondition(capture.state == .result && capture.publicationEvidence == .occurred && capture.publication?.bundle.secureComponent == secure)
            precondition(secure ? challenges.map(\.kind) == [.sshKeyUnlock, .bundleEncrypt] : challenges.isEmpty)
            let after = try snapshot(source); precondition(after == sourceBefore)
            return bundle
        }
        let bundle = try await createBundle(secure: true)
        print("PASS: Bundle created through native production Secure Capture/Execute, protected-key unlock and age encryption")
        restore.choose(bundle); await restore.waitForCompletion()
        precondition(restore.state == .review && !restore.includeSecure && restore.inspection?.secureComponent == true)
        restore.selectSecureTransfer(true)
        func preview(_ expected: CoreSecureComparison.Decision?, failure: String? = nil) async throws {
            let before = try snapshot(target), temporary = try staging()
            restore.refreshPreview(); let challenges = await interact()
            let after = try snapshot(target), remaining = try staging()
            precondition(before == after, "Preview changed target bytes or metadata")
            precondition(temporary == remaining, "Preview leaked private staging")
            precondition(runtime.termination?.processLaunched == true && runtime.termination?.terminal != nil)
            if let expected {
                precondition(restore.state == .preview && restore.preparation?.secureComparison?.decision == expected, "Production comparison failed: \(restore.technicalReason ?? "unknown")")
                precondition(challenges.allSatisfy { $0.kind == .bundleUnlock } && !challenges.isEmpty)
                precondition(runtime.events.contains { $0.type == "secure_challenge_waiting" })
                let plan = restore.preparation!, tasks = RestoreTaskPresentation(preview: restore.preview!, plan: plan)
                let secure = tasks.domains.first { $0.id == CoreRestorePreparation.secureDomain }!, counts = RestorePreviewMetrics.counts([secure])
                precondition(counts.matching == (expected == .allMatch ? 1 : 0) && counts.changes == (expected == .importRequired ? 1 : 0) && counts.attention == (expected == .conflict ? 1 : 0))
                let badges = RestorePreviewMetrics.badges(secure)
                precondition(badges.map(\.0) == (expected == .allMatch ? [] : [expected == .conflict ? "Attention" : "Planned"]))
                precondition(badges.map(\.1) == (expected == .allMatch ? [] : [1]))
            } else {
                precondition(restore.state == .failed && restore.technicalReason == failure, "Unexpected early failure code")
                precondition(challenges.isEmpty && !runtime.events.contains { $0.type == "secure_challenge_waiting" })
                precondition(runtime.events.contains { $0.type == "phase_started" && $0.phase == "secure_compare" })
                precondition(runtime.mutationMayHaveStarted == false && runtime.publicationOccurred == false)
                if failure == "secure_comparison_failed" { precondition(restore.failure?.contains("temporary-folder access") == true) }
            }
            precondition(!runtime.events.contains { $0.type == "secure_publication_started" || $0.type == "operation_record" })
        }
        if CommandLine.arguments.contains("--expect-aliased-failure") {
            try await preview(nil, failure: "secure_payload_invalid")
            print("REPRODUCED: aliased native temporary parent fails before bundle_unlock with secure_payload_invalid; target unchanged")
            return
        }
        try await preview(.importRequired)
        print("PASS: system temporary alias reaches the real Bundle challenge; missing target -> Changes Planned +1; no writes/plaintext residue")
        let ssh = target.appendingPathComponent(".ssh")
        try fm.createDirectory(at: ssh, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for suffix in ["", ".pub"] { try fm.copyItem(at: source.appendingPathComponent(".ssh/id_disposable" + suffix), to: ssh.appendingPathComponent("id_disposable" + suffix)) }
        try await preview(.allMatch)
        print("PASS: matching target -> Already Match +1; target bytes/metadata unchanged; no import consent or retained challenge")
        try Data("disposable-conflict".utf8).write(to: ssh.appendingPathComponent("id_disposable.pub"))
        try await preview(.conflict)
        print("PASS: conflicting target -> Needs Attention +1; conflict preserved; private staging cleaned")
        restore.back(); restore.selectSecureTransfer(false); restore.refreshPreview()
        let off = await interact()
        precondition(off.isEmpty && restore.state == .preview && runtime.operation == .restorePrepare && restore.preparation?.includeSecure == false)
        let ordinary = try await createBundle(secure: false)
        restore.choose(ordinary); await restore.waitForCompletion(); restore.selectSecureTransfer(true)
        precondition(!restore.includeSecure && restore.inspection?.secureComponent == false)
        restore.refreshPreview(); let absent = await interact()
        precondition(absent.isEmpty && restore.state == .preview && runtime.operation == .restorePrepare)
        print("PASS: Secure OFF and Bundle without secure.age retain ordinary Preview without Compare or password prompts")
        restore.choose(bundle); await restore.waitForCompletion(); restore.selectSecureTransfer(true)
        let launcher = core.appendingPathComponent("scripts/ssh-identity-migrate.sh"), originalLauncher = try Data(contentsOf: core.appendingPathComponent("scripts/ssh-identity-migrate.sh"))
        try Data("#!/bin/sh\nexit 2\n".utf8).write(to: launcher)
        try await preview(nil, failure: "secure_comparison_failed")
        try originalLauncher.write(to: launcher)
        let df = bin.appendingPathComponent("df")
        try Data("#!/bin/sh\nexit 2\n".utf8).write(to: df); try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: df.path)
        try await preview(nil, failure: "secure_comparison_failed")
        try fm.removeItem(at: df)
        print("PASS: early child exit and unavailable private staging report comparison failure before challenge, not malformed payload")
        let adapter = core.appendingPathComponent("modules/core/application-interface/secure.py"), originalAdapter = try String(contentsOf: core.appendingPathComponent("modules/core/application-interface/secure.py"), encoding: .utf8)
        let marker = "                elif compare:\n"
        precondition(originalAdapter.components(separatedBy: marker).count == 2)
        for injection in ["package.rename(package.with_suffix('.original')); package.symlink_to(package.with_suffix('.original'))", "os.link(package, package.with_suffix('.linked'))", "os.chmod(package, 0o644)"] {
            let witness = core.appendingPathComponent("fixture-package-changed")
            try originalAdapter.replacingOccurrences(of: marker, with: marker + "                    " + injection + "\n                    Path('fixture-package-changed').touch()\n").write(to: adapter, atomically: false, encoding: .utf8)
            try await preview(nil, failure: "secure_comparison_failed")
            precondition(fm.fileExists(atPath: witness.path))
            try fm.removeItem(at: witness)
        }
        try originalAdapter.write(to: adapter, atomically: false, encoding: .utf8)
        print("PASS: symlink, hardlink and unsafe package mode still reject before decryption; strict input checks retained")
        let secrets = [keySecret, bundleSecret, Data("id_disposable".utf8), Data(bundle.path.utf8), Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)]
        for entry in try await logs.history() {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(secrets.allSatisfy { report.utf8.range(of: $0) == nil })
        }
        for base in [logs.directory, core.appendingPathComponent("logs")] {
            for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let raw = try Data(contentsOf: file); precondition(secrets.allSatisfy { raw.range(of: $0) == nil })
                }
            }
        }
        print("PASS: no fixture credentials, identity names, key material or Bundle paths in logs/diagnostics")
    }

    @MainActor static func secureRequestBudgetChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = secureFixtureBase.appendingPathComponent("macseed-request-budget-" + UUID().uuidString)
        let functionsOnly = CommandLine.arguments.contains("--secure-functions-preview-only")
        let mixed = functionsOnly || CommandLine.arguments.contains("--secure-mixed-budget-only")
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        guard let age = ["/opt/homebrew/bin/age", "/usr/local/bin/age"].first(where: fm.isExecutableFile(atPath:)) else { preconditionFailure("Existing age required; no installation attempted") }
        let keySecret = Data(("fixture-key-" + UUID().uuidString).utf8), bundleSecret = Data(("fixture-bundle-" + UUID().uuidString).utf8)
        let setup = Process(), input = Pipe()
        setup.executableURL = python
        setup.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/Tests/SecureRestoreFixture.py").path, repository.path, root.path, age, mixed ? "--mixed-selection" : "--large-selection"]
        if functionsOnly { setup.arguments?.append("--functions-only") }
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path, "PYTHONDONTWRITEBYTECODE": "1"]
        setup.standardInput = input; setup.standardOutput = FileHandle.nullDevice; setup.standardError = FileHandle.nullDevice
        try setup.run(); try input.fileHandleForWriting.write(contentsOf: keySecret + Data([10]) + bundleSecret)
        try input.fileHandleForWriting.close(); setup.waitUntilExit()
        precondition(setup.terminationStatus == 0, "Disposable large Bundle setup failed")
        let core = root.appendingPathComponent("core"), home = root.appendingPathComponent("home"), bin = root.appendingPathComponent("bin"), bundle = root.appendingPathComponent(mixed ? "mixed.mbt" : "large.mbt")
        let canonicalHome = realpath(home.path, nil)!
        defer { free(canonicalHome) }
        precondition(home.path == String(cString: canonicalHome))
        let logs = OperationLogStore(directory: root.appendingPathComponent("operations")), runtime = CoreRuntime(operationLogs: logs)
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin])
        let model = RestoreModel(runtime: runtime, location: location)
        func snapshot() throws -> [String: Data] {
            var values: [String: Data] = [:]
            for url in [home] + ((fm.enumerator(at: home, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []) {
                var info = stat(); precondition(lstat(url.path, &info) == 0)
                var data = Data("\(info.st_dev):\(info.st_ino):\(info.st_mode):\(info.st_uid):\(info.st_nlink):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)".utf8)
                if info.st_mode & S_IFMT == S_IFREG { data += try Data(contentsOf: url) }
                values[url.path] = data
            }
            return values
        }
        func rawSize(_ request: CoreRequest) throws -> Int {
            let value: CoreJSON = .object(["protocol_version": .integer(1), "operation_id": .string(request.operationID),
                "operation": .string(request.command.operation.rawValue), "parameters": try request.command.parameters()!])
            return try JSONEncoder().encode(value).count
        }
        func interact(cancel: Bool = false) async -> [CoreSecureChallenge] {
            // Native Preview shares one deadline across Prepare and Compare.
            let deadline = Date().addingTimeInterval(180)
            var seen = Set<String>(), challenges: [CoreSecureChallenge] = []
            while model.busy || runtime.isActive {
                precondition(Date() < deadline, "Focused request-budget operation timed out")
                if let challenge = runtime.secureChallenge, seen.insert(challenge.challengeID).inserted {
                    challenges.append(challenge)
                    precondition(challenge.kind != .importConfirmation, "Read-only/cancelled fixture must not reach import consent")
                    if cancel { runtime.cancelSecureChallenge(challenge) }
                    else { runtime.respond(to: challenge, with: .secret(challenge.kind == .bundleUnlock ? bundleSecret : keySecret)) }
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await model.waitForCompletion()
            precondition(runtime.secureChallenge == nil)
            return challenges
        }
        model.choose(bundle); await model.waitForCompletion()
        precondition(model.state == .review && !model.includeSecure)
        if mixed {
            let before = try snapshot()
            for area in model.eligibleAreas { model.selectArea(area.id, included: false) }
            model.selectShellParent(included: true)
            precondition(model.authorizedShellScripts.isEmpty && model.shellParentConsent?.newScripts.count == 128)
            model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
            let selection = model.selection, ids = model.authorizedShellScripts.sorted()
            precondition(selection.items["shell-zsh"]?.count == 640 && ids.count == 128)
            model.customizeDestinations()
            let inventory = await interact()
            precondition(inventory.map(\.kind) == [.bundleUnlock] && model.destinationInventory?.items.count == 32)
            model.selectAllIdentities(true)
            model.dismissDestinations()
            precondition(!model.includeSecure)
            model.selectSecureTransfer(true)
            precondition(model.selectedIdentityIDs.count == 32)
            let clock = ContinuousClock()
            var launched = clock.now
            var completed: [CoreOperation] = []
            let timing = runtime.$state.dropFirst().sink { state in
                if state == .launching { launched = clock.now }
                if state == .completed, let operation = runtime.operation {
                    completed.append(operation)
                    print("\(operation.rawValue) \(launched.duration(to: clock.now))")
                }
            }
            let started = clock.now
            model.refreshPreview()
            let prompts = await interact()
            let elapsed = started.duration(to: clock.now)
            timing.cancel()
            print("Native Preview \(elapsed)")
            precondition(elapsed < .seconds(180) && completed == [.restorePrepare, .secureRestoreCompare])
            precondition(model.canRebuild && prompts.map(\.kind) == [.bundleUnlock],
                         "Mixed Preview failed: \(model.technicalReason ?? String(describing: model.state))")
            let plan = model.preparation!, receipt = plan.secureComparison!
            precondition(plan.selection == selection && receipt.selection == selection && plan.shellScriptSelection == ids)
            precondition(Set(plan.shellScripts!.map(\.id)) == Set(ids))
            precondition(try! snapshot() == before)
            if functionsOnly {
                let selected = selection.items["shell-zsh"]!
                let rows = plan.plan.filter { $0.domain == "shell-zsh" && $0.itemID != "scope" }
                precondition(selected.filter { $0.hasPrefix("shell-function:") }.count == 512)
                precondition(rows.count == 640 && Set(rows.map(\.itemID)) == Set(selected))
                precondition(rows.allSatisfy { $0.disposition == "planned" } && receipt.decision == .importRequired)
                print("PASS: read-only Preview, 512 functions, 128 authorized Scripts, 32 selected SSH Keys")
                return
            }
            let request = CoreRequest(.restoreExecute(path: bundle.path, disabledGroups: [], includeSecure: true,
                preparedID: plan.preparedPlanID, selection: selection, secureComparison: receipt),
                restoreDestinations: model.privateDestinations, shellScriptIDs: ids, shellScriptSelection: ids)
            let wire = try request.wire(), manifest = wire.manifest!
            let digest = SHA256.hash(data: manifest).map { String(format: "%02x", $0) }.joined()
            let compact = try JSONDecoder().decode(CoreJSON.self, from: wire.request)
            precondition(wire.request.count <= 4096 && manifest.count <= 262144 && (try! rawSize(request)) > 4096)
            precondition(compact.object?["parameters"]?.object?["script_manifest"]?.string == digest)
            let wrong = CoreRestoreSelection(categories: [], items: ["shell-zsh": Array(selection.items["shell-zsh"]!.dropLast())])
            let mismatch = CoreRequest(.restoreExecute(path: bundle.path, disabledGroups: [], includeSecure: true,
                preparedID: plan.preparedPlanID, selection: wrong, secureComparison: receipt))
            do { _ = try mismatch.wire(); preconditionFailure("Rebound receipt accepted") }
            catch CoreRuntimeError.invalidRequest {}
            model.requestRebuild()
            precondition(model.state == .confirming)
            model.confirmRebuild()
            let execution = await interact(cancel: true)
            precondition(execution.map(\.kind) == [.bundleUnlock] && runtime.termination?.terminal?.code == "secure_cancelled")
            precondition(!runtime.events.contains { $0.phase == "bootstrap" || $0.type == "secure_publication_started" })
            try checkAdmission(home, before: before, after: snapshot())
            print("PASS: 512 declarations, 128 authorized Scripts, 32 selected SSH Keys. Execute \(wire.request.count) bytes, manifest \(manifest.count) bytes. Cancelled before import.")
            return
        }
        for area in model.eligibleAreas { model.selectArea(area.id, included: ["workspace-folders", "git-repositories"].contains(area.id)) }
        let packages = model.areas.first { $0.id == "homebrew-packages" }!.items.map(\.id).sorted()
        precondition(packages.count == 5)
        for item in packages.prefix(3) { model.selectItem("homebrew-packages", item: item, included: true) }
        let canonical = model.canonicalSelection, compact = model.selection
        precondition(canonical.items.values.reduce(0) { $0 + $1.count } == 93)
        precondition(canonical.items.values.flatMap { $0 }.allSatisfy { $0.count == 72 && $0.hasPrefix("restore:") })
        precondition(compact.categories == ["git-repositories", "workspace-folders"] && compact.items == ["homebrew-packages": Array(packages.prefix(3))])
        let before = try snapshot()
        model.refreshPreview(); let ordinary = await interact()
        precondition(model.state == .preview && ordinary.isEmpty && runtime.operation == .restorePrepare, "Ordinary fixture Preview failed: \(model.technicalReason ?? "unknown")")
        precondition(model.preparation?.selection == canonical && model.preparation?.includeSecure == false)
        model.back(); model.selectSecureTransfer(true); model.refreshPreview()
        let challenges = await interact()
        precondition(model.state == .preview, "Large Preview failed: \(model.technicalReason ?? "unknown")")
        let plan = model.preparation!, comparison = plan.secureComparison!
        precondition(plan.selection == canonical && comparison.selection == compact && comparison.decision == .importRequired)
        try comparison.validate(plan: plan, operationID: runtime.operationID!, requestSelection: compact)
        precondition(challenges.allSatisfy { $0.kind == .bundleUnlock } && !challenges.isEmpty)
        precondition(runtime.termination?.processLaunched == true && runtime.events.first?.type == "started")
        precondition(runtime.events.contains { $0.type == "phase_started" && $0.phase == "secure_compare" })
        precondition(runtime.termination?.terminal?.type == "completed")
        let after = try snapshot(); precondition(after == before, "Large Preview modified target HOME")
        let compare = CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: plan.preparedPlanID, selection: compact), operationID: runtime.operationID!)
        let oldCompare = CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: plan.preparedPlanID, selection: canonical), operationID: compare.operationID)
        let oldBytes = try rawSize(oldCompare), newBytes = try compare.encoded().count
        let fullSelectionBytes = try JSONEncoder().encode(canonical).count, compactSelectionBytes = try JSONEncoder().encode(compact).count
        precondition(oldBytes > 4096 && newBytes <= 4096)
        let execute = CoreRequest(.restoreExecute(path: bundle.path, disabledGroups: [], includeSecure: true, preparedID: plan.preparedPlanID, selection: compact, secureComparison: comparison), operationID: compare.operationID)
        let oldReceipt = CoreSecureComparison(decision: comparison.decision, targetState: comparison.targetState, sourceFingerprint: comparison.sourceFingerprint, preparedPlanID: comparison.preparedPlanID, selection: canonical, includeSecure: true, comparisonOperationID: comparison.comparisonOperationID)
        let oldExecute = CoreRequest(.restoreExecute(path: bundle.path, disabledGroups: [], includeSecure: true, preparedID: plan.preparedPlanID, selection: compact, secureComparison: oldReceipt), operationID: compare.operationID)
        let executeBytes = try execute.encoded().count
        print("PASS: real Core inventory: 93 selected / 95 available, two complete item domains, explicit 3-of-5 subset, Advanced scope, Secure opt-in")
        print("SIZE: Compare \(oldBytes) -> \(newBytes) bytes; selection \(fullSelectionBytes) -> \(compactSelectionBytes); Execute \(try rawSize(oldExecute)) -> \(executeBytes); limit 4096")
        print("PASS: ordinary Prepare unchanged; production Compare launched, started, challenged Bundle over FD and completed; canonical scope exact; no target writes")
        let secure = RestoreTaskPresentation(preview: model.preview!, plan: plan).domains.first { $0.id == CoreRestorePreparation.secureDomain }!
        precondition(RestorePreviewMetrics.counts([secure]).changes == 1 && RestorePreviewMetrics.badges(secure).map(\.1) == [1])
        // Launch Execute only to its first unlock, then cancel. No SSH import,
        // package installation or repository clone is permitted in this fixture.
        precondition(model.canRebuild, "Large selected plan should be executable in this fixture")
        model.requestRebuild(); model.confirmRebuild(); let executionChallenges = await interact(cancel: true)
        precondition(executionChallenges.first?.kind == .bundleUnlock && runtime.termination?.processLaunched == true)
        precondition(!runtime.events.contains { $0.phase == "bootstrap" || $0.type == "secure_publication_started" })
        precondition(runtime.termination?.terminal?.code == "secure_cancelled")
        try checkAdmission(home, before: before, after: snapshot())
        print("PASS: production Execute accepted the bound receipt. Cancellation left only quiescent operation admission.")
        // Explicit partial lists cannot be widened to whole domains to fit the budget.
        let huge = CoreRestoreSelection(categories: [], items: ["workspace-folders": Array(canonical.items["workspace-folders"]!.dropLast()),
            "git-repositories": Array(canonical.items["git-repositories"]!.dropLast()), "homebrew-packages": Array(packages.prefix(3))])
        let unsupported = CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: plan.preparedPlanID, selection: huge))
        precondition(try! rawSize(unsupported) > 4096)
        runtime.start(unsupported, location: location); await runtime.waitForCompletion()
        precondition(runtime.error == .requestTooLarge && runtime.events.isEmpty && runtime.termination?.processLaunched == false)
        let rejected = try await logs.history().first { $0.header.operationID?.uuidString == unsupported.operationID }!.finish!
        precondition(rejected.failedBeforeLaunch && OperationLogPresentation.outcome(rejected) == "Failed Before Launch")
        precondition(rejected.verificationStatus == "not_run" && rejected.runtimeError == "request_too_large")
        print("PASS: genuinely oversized partial whitelist rejected before spawn; no Core events, Failed Before Launch, Verification Not Run")
        let subset = CoreRestoreSelection(categories: compact.categories, items: ["homebrew-packages": Array(packages.prefix(2))])
        for request in [CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: plan.preparedPlanID, selection: subset)),
                        CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: String(repeating: "f", count: 64), selection: compact))] {
            runtime.start(request, location: location); await runtime.waitForCompletion()
            precondition(runtime.termination?.processLaunched == true && runtime.termination?.terminal?.code == "stale_plan" && runtime.secureChallenge == nil)
        }
        let original = try Data(contentsOf: bundle)
        try (original + Data(repeating: 0, count: 512)).write(to: bundle)
        runtime.start(compare, location: location); await runtime.waitForCompletion()
        precondition(runtime.termination?.terminal?.code == "stale_plan" && runtime.secureChallenge == nil)
        try original.write(to: bundle)
        print("PASS: changed selection, prepared ID and Bundle still reject before secure input")
        let adapter = core.appendingPathComponent("modules/core/application-interface/core.py"), originalAdapter = try Data(contentsOf: core.appendingPathComponent("modules/core/application-interface/core.py"))
        try Data("from pathlib import Path\nPath('fixture-adapter-exit').touch()\nraise SystemExit(2)\n".utf8).write(to: adapter)
        let interrupted = CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: plan.preparedPlanID, selection: compact))
        runtime.start(interrupted, location: location); await runtime.waitForCompletion()
        try originalAdapter.write(to: adapter)
        precondition(fm.fileExists(atPath: core.appendingPathComponent("fixture-adapter-exit").path))
        precondition(runtime.termination?.exitCode == 2)
        precondition(runtime.events.isEmpty && runtime.termination?.processLaunched == true && runtime.termination?.terminal == nil)
        let interruptedFinish = try await logs.history().first { $0.header.operationID?.uuidString == interrupted.operationID }!.finish!
        precondition(!interruptedFinish.failedBeforeLaunch && OperationLogPresentation.outcome(interruptedFinish) == "Interrupted or Unknown")
        print("PASS: launched process without valid terminal evidence remains Interrupted or Unknown")
        let secrets = [keySecret, bundleSecret, Data(bundle.path.utf8), Data("id_disposable".utf8), Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)]
        for entry in try await logs.history() {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(secrets.allSatisfy { report.utf8.range(of: $0) == nil })
            if entry.header.operationID?.uuidString == unsupported.operationID {
                precondition(report.text.contains("Process Result: Failed Before Launch") && report.text.contains("Reason: request_too_large") && report.text.contains("Terminal validity: Not applicable (not launched)"))
            }
        }
        for base in [logs.directory, core.appendingPathComponent("logs")] {
            for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let raw = try Data(contentsOf: file)
                    precondition(secrets.allSatisfy { raw.range(of: $0) == nil })
                }
            }
        }
        print("PASS: request contents, Bundle path, identity names, key material and passphrases absent from logs/reports")
    }

    @MainActor static func secureComparisonChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = secureFixtureBase.appendingPathComponent("macseed-native-secure-compare-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        guard let age = ["/opt/homebrew/bin/age", "/usr/local/bin/age"].first(where: fm.isExecutableFile(atPath:)) else {
            preconditionFailure("Existing age required; no installation attempted")
        }
        let keySecret = Data(("fixture-key-" + UUID().uuidString).utf8), bundleSecret = Data(("fixture-bundle-" + UUID().uuidString).utf8)
        let setup = Process(), input = Pipe()
        setup.executableURL = python
        setup.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/Tests/SecureRestoreFixture.py").path, repository.path, root.path, age, "--two-identities"]
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path, "PYTHONDONTWRITEBYTECODE": "1"]
        setup.standardInput = input; setup.standardOutput = FileHandle.nullDevice; setup.standardError = FileHandle.nullDevice
        try setup.run(); try input.fileHandleForWriting.write(contentsOf: keySecret + Data([10]) + bundleSecret)
        try input.fileHandleForWriting.close(); setup.waitUntilExit()
        precondition(setup.terminationStatus == 0, "Disposable setup failed")
        let core = root.appendingPathComponent("core"), home = root.appendingPathComponent("home"), bin = root.appendingPathComponent("bin")
        let bundle = root.appendingPathComponent("secure.mbt"), ordinary = root.appendingPathComponent("ordinary.mbt"), ssh = home.appendingPathComponent(".ssh")
        let logs = OperationLogStore(directory: root.appendingPathComponent("operations")), clock = SecureClock()
        let runtime = CoreRuntime(operationLogs: logs, secureClock: { clock.now() })
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin])
        let model = RestoreModel(runtime: runtime, location: location)
        let output = DesktopTestArtifacts.directory.appendingPathComponent("Stage16HSecureRestore")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        func snapshot() throws -> [String: Data] {
            var result: [String: Data] = [:]
            for base in [home, core.appendingPathComponent("config")] {
                let urls = [base] + ((fm.enumerator(at: base, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? [])
                for url in urls {
                    var value = stat()
                    precondition(lstat(url.path, &value) == 0)
                    let stamp = "\(value.st_dev):\(value.st_ino):\(value.st_mode):\(value.st_uid):\(value.st_nlink):\(value.st_size):\(value.st_mtimespec.tv_sec):\(value.st_mtimespec.tv_nsec):\(value.st_ctimespec.tv_sec):\(value.st_ctimespec.tv_nsec)"
                    var bytes = Data(stamp.utf8)
                    if value.st_mode & S_IFMT == S_IFREG { bytes += try Data(contentsOf: url) }
                    result[url.path] = bytes
                }
            }
            return result
        }
        func stages() throws -> Set<String> {
            Set(try fm.contentsOfDirectory(atPath: "/private/tmp").filter { $0.hasPrefix("ssh-migrate-") || $0.hasPrefix("macseed-evidence-") })
        }
        func choose(_ source: URL? = nil, secure: Bool = true, workspace: Bool = false) async {
            model.choose(source ?? bundle); await model.waitForCompletion()
            precondition(model.state == .review && !model.includeSecure && model.preparation == nil)
            for area in model.eligibleAreas { model.selectArea(area.id, included: workspace && area.id == "workspace-folders") }
            model.selectSecureTransfer(secure)
        }
        func interact(_ mode: String = "valid", preparing: Bool = true) async -> [CoreSecureChallenge] {
            var seen = Set<String>(), challenges: [CoreSecureChallenge] = []
            var wrongKinds = Set<CoreSecureChallenge.Kind>()
            let deadline = Date().addingTimeInterval(65)
            while (preparing ? model.state == .preparing : model.state == .rebuilding) || runtime.isActive {
                precondition(Date() < deadline, "Focused operation exceeded deadline")
                if let challenge = runtime.secureChallenge, seen.insert(challenge.challengeID).inserted {
                    challenges.append(challenge)
                    if preparing { precondition(challenge.kind != .importConfirmation && [.secureRestoreCompare, .secureRestoreInventory].contains(runtime.operation)) }
                    if mode == "cancel" { runtime.cancelSecureChallenge(challenge) }
                    else if mode == "timeout" { clock.expire() }
                    else if challenge.kind == .importConfirmation {
                        if mode == "change-at-confirm" { try! install(second: false) }
                        runtime.respond(to: challenge, with: .confirmImport)
                    }
                    else if mode == "reject" || (mode == "retry" && wrongKinds.insert(challenge.kind).inserted) {
                        runtime.respond(to: challenge, with: .secret(Data("incorrect-fixture-input".utf8)))
                    } else { runtime.respond(to: challenge, with: .secret(challenge.kind == .bundleUnlock ? bundleSecret : keySecret)) }
                }
                try? await Task.sleep(for: .milliseconds(12))
            }
            await model.waitForCompletion()
            precondition(runtime.secureChallenge == nil)
            return challenges
        }
        @discardableResult func preview(_ decision: CoreSecureComparison.Decision?, mode: String = "valid", label: String) async throws -> [CoreSecureChallenge] {
            let before = try snapshot(), temporary = try stages()
            model.refreshPreview()
            let challenges = await interact(mode)
            let after = try snapshot()
            precondition(after == before, "Preview modified target/configuration: \(label)")
            let remaining = try stages()
            precondition(remaining == temporary, "Preview leaked private staging: \(label)")
            if let decision {
                precondition(model.state == .preview && model.preparation?.secureComparison?.decision == decision, "Wrong comparison: \(label), state \(model.state), reason \(model.technicalReason ?? "none")")
                let plan = model.preparation!, tasks = RestoreTaskPresentation(preview: model.preview!, plan: plan)
                let secure = tasks.domains.first { $0.id == CoreRestorePreparation.secureDomain }!
                let counts = RestorePreviewMetrics.counts([secure])
                precondition(counts.matching == (decision == .allMatch ? 1 : 0))
                precondition(counts.changes == (decision == .importRequired ? 1 : 0))
                precondition(counts.attention == (decision == .conflict ? 1 : 0))
                let badges = RestorePreviewMetrics.badges(secure)
                precondition(badges.map(\.0) == (decision == .allMatch ? [] : [decision == .conflict ? "Attention" : "Planned"]))
                precondition(badges.map(\.1) == (decision == .allMatch ? [] : [1]))
                precondition(challenges.allSatisfy { $0.kind == .bundleUnlock } && !challenges.isEmpty)
                precondition(!runtime.events.contains { $0.type == "secure_publication_started" || $0.type == "operation_record" })
            } else {
                precondition(model.state == .failed || model.state == .cancelled)
                precondition(model.preparation == nil && model.preview == nil && !model.canRebuild)
            }
            print("PASS: \(label); target content/metadata and configuration unchanged; private staging cleaned")
            return challenges
        }
        func clearTarget() throws { if fm.fileExists(atPath: ssh.path) { try fm.removeItem(at: ssh) } }
        func install(_ first: Bool = true, second: Bool = true) throws {
            try fm.createDirectory(at: ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for (enabled, source, name) in [(first, "disposable_identity", "id_disposable"), (second, "disposable_second", "id_second")] where enabled {
                for suffix in ["", ".pub"] {
                    let target = ssh.appendingPathComponent(name + suffix)
                    try Data(contentsOf: root.appendingPathComponent(source + suffix)).write(to: target)
                    try fm.setAttributes([.posixPermissions: suffix.isEmpty ? 0o600 : 0o644], ofItemAtPath: target.path)
                }
            }
        }
        if CommandLine.arguments.contains("--secure-blocked-preview-only") {
            await choose()
            let directory = home.appendingPathComponent("Library/Application Support/Macseed/ExternalProcesses")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let owner = String(repeating: "a", count: 32)
            let journal = try JSONSerialization.data(withJSONObject: ["contract": 1, "tool": "external_process",
                "owner": owner, "state": "unknown_consequences", "cause": "external_execution_unconfirmed"])
            for (file, bytes) in [("active.json", journal), ("lifecycle.lock", Data(owner.utf8))] {
                precondition(fm.createFile(atPath: directory.appendingPathComponent(file).path, contents: bytes,
                                           attributes: [.posixPermissions: 0o600]))
            }
            let before = try snapshot()
            model.refreshPreview()
            let prompts = await interact()
            precondition(try! snapshot() == before)
            precondition(model.state == .preview && model.preview != nil && model.failure == nil,
                         "Recovery Preview lost: \(model.technicalReason ?? "missing")")
            let plan = model.preparation!
            precondition(plan.readiness.operationRecovery?.reason == "operation_collection_missing")
            let blocker = plan.readiness.conditions.first { $0.recoveryReason == "operation_collection_missing" }!
            precondition(RestorePrerequisiteView(condition: blocker, label: "Rebuild").message.contains("never confirmed stopped"))
            precondition(runtime.operation == .restorePrepare && prompts.isEmpty && plan.secureComparison == nil)
            precondition(!model.canRebuild && !model.ready)
            model.requestRebuild()
            precondition(model.state == .preview && !runtime.isActive)
            print("PASS: blocked Preview retained recovery reason without Secure Compare, secret input or Rebuild")
            return
        }
        if CommandLine.arguments.contains("--secure-identity-selection-only") {
            await choose(secure: false)
            precondition(model.secureIdentitySelectionSupported && !model.includeSecure)
            model.customizeDestinations(); _ = await interact()
            let inventory = model.destinationInventory!
            let excluded = inventory.items.first { $0.name == "id_disposable" }!
            let selected = inventory.items.first { $0.name == "id_second" }!
            let custom = root.appendingPathComponent("selected-only")
            try fm.createDirectory(at: custom, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            precondition(model.selectedIdentityIDs.isEmpty && !model.includeSecure, "Authentication is not key selection or transfer consent")
            model.selectIdentity(selected.id, included: true)
            model.setDestination(custom.path, for: selected.id)
            model.dismissDestinations(); precondition(!model.includeSecure)
            model.selectSecureTransfer(true)
            precondition(model.privateDestinations?.version == 2 && model.selectedIdentityIDs == [selected.id])
            try await preview(.importRequired, label: "Selective native Preview")
            precondition(try! fm.contentsOfDirectory(atPath: custom.path).isEmpty)
            model.requestRebuild(); model.confirmRebuild(); let challenges = await interact(preparing: false)
            precondition(challenges.filter { $0.kind == .sshKeyUnlock }.map { $0.identity?.name } == [selected.name])
            precondition(model.executionResult?.outcome == .clean && CoreSecureRestoreEvidence(events: model.categoryPresentationEvents).verified)
            for suffix in ["", ".pub"] {
                precondition(try! Data(contentsOf: custom.appendingPathComponent(selected.name + suffix)) == Data(contentsOf: root.appendingPathComponent("disposable_second" + suffix)))
            }
            precondition(!fm.fileExists(atPath: ssh.path))
            try await preview(.allMatch, label: "Selective native repeated Preview")
            precondition(!model.canRebuild)
            let secrets = [keySecret, bundleSecret] + [custom.path, selected.id, excluded.id, selected.name, excluded.name].map { Data($0.utf8) }
            for entry in try await logs.history() {
                let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
                precondition(secrets.allSatisfy { report.utf8.range(of: $0) == nil })
            }
            model.back(); model.customizeDestinations(); _ = await interact()
            model.selectIdentity(selected.id, included: false)
            precondition(!model.includeSecure && !model.canPreview && !model.canRebuild && model.preparation == nil)
            model.dismissDestinations(); model.selectArea("workspace-folders", included: true)
            precondition(model.canPreview)
            model.refreshPreview(); let zeroChallenges = await interact()
            precondition(zeroChallenges.isEmpty && model.preparation?.includeSecure == false)
            precondition(model.preparation?.plan.contains(where: \.isSecureImport) == false)
            await choose(ordinary, secure: false)
            precondition(model.selectedIdentityIDs.isEmpty && model.destinationInventory == nil)
            print("PASS: native private v2 subset, selected protected-key prompt only, selected-location Verification/no-op, zero selection with ordinary Preview, Bundle reset and diagnostic privacy")
            return
        }
        if CommandLine.arguments.contains("--secure-destinations-only") {
            await choose(secure: false)
            precondition(model.canCustomizeDestinations && !model.includeSecure)
            model.customizeDestinations(); let cancelled = await interact("cancel")
            precondition(cancelled.count == 1 && model.state == .review && model.destinationInventory == nil && !model.includeSecure)
            model.customizeDestinations(); let rejected = await interact("reject")
            precondition(rejected.map(\.attempt) == [1, 2, 3] && model.destinationInventory == nil)
            model.customizeDestinations(); let unlocked = await interact()
            precondition(unlocked.map(\.kind) == [.bundleUnlock] && model.showingDestinations && !model.includeSecure)
            precondition(runtime.restoreIdentityInventory == nil && runtime.termination?.restoreIdentityInventory == nil)
            let inventory = model.destinationInventory!
            precondition(inventory.items.count == 2 && !fm.fileExists(atPath: ssh.path))
            precondition(model.selectedIdentityIDs.isEmpty, "Unlock does not select keys")
            model.selectAllIdentities(true)
            let custom = root.appendingPathComponent("custom-private-destination")
            try fm.createDirectory(at: custom, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let identity = inventory.items.first { $0.name == "id_disposable" }!
            model.setDestination(custom.path, for: identity.id)
            precondition(model.privateDestinations == nil, "Configuration must not select Secure Transfer")
            if !CommandLine.arguments.contains("--no-renders") {
                _ = NSApplication.shared
                let renderDirectory = DesktopTestArtifacts.directory.appendingPathComponent("SecureDestinations")
                try fm.createDirectory(at: renderDirectory, withIntermediateDirectories: true)
                for dark in [false, true] {
                    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let host = NSHostingView(rootView: RestoreDestinationsView(model: model)
                        .frame(width: 668, height: 540).background(Color(nsColor: .windowBackgroundColor)))
                    host.frame = NSRect(x: 0, y: 0, width: 668, height: 540)
                    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false; window.contentView = host
                    window.orderFront(nil)
                    try? await Task.sleep(for: .milliseconds(180)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                    let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                    host.cacheDisplay(in: host.bounds, to: image)
                    try image.representation(using: .png, properties: [:])!.write(to: renderDirectory.appendingPathComponent("customize-" + (dark ? "dark" : "light") + ".png"))
                    window.orderOut(nil)
                }
            }
            model.dismissDestinations(); model.selectSecureTransfer(true)
            let mapping = model.privateDestinations!
            let request = CoreRequest(.restorePrepare(path: bundle.path, disabledGroups: [], includeSecure: true, selection: model.selection), restoreDestinations: mapping)
            let wire = try request.encoded()
            precondition(wire.range(of: Data(custom.path.utf8)) == nil && wire.range(of: Data(identity.name.utf8)) == nil && wire.range(of: Data(identity.id.utf8)) == nil)
            try await preview(.importRequired, label: "Custom destination Preview")
            precondition(model.canRebuild)
            model.back(); model.customizeDestinations(); let reopened = await interact()
            precondition(reopened.map(\.kind) == [.bundleUnlock] && model.showingDestinations)
            model.setDestination(nil, for: identity.id)
            precondition(model.preparation == nil && model.preview == nil
                         && model.privateDestinations?.items.allSatisfy { $0.selected == true && $0.directory == nil } == true)
            model.setDestination(custom.path, for: identity.id); model.dismissDestinations()
            try await preview(.importRequired, label: "Changed mapping needs fresh Preview")
            model.requestRebuild(); model.confirmRebuild(); let imported = await interact(preparing: false)
            precondition(imported.filter { $0.kind == .importConfirmation }.count == 1)
            precondition(model.executionResult?.outcome == .clean && CoreSecureRestoreEvidence(events: model.categoryPresentationEvents).verified)
            for suffix in ["", ".pub"] {
                let actual = try Data(contentsOf: custom.appendingPathComponent("id_disposable" + suffix))
                let expected = try Data(contentsOf: root.appendingPathComponent("disposable_identity" + suffix))
                precondition(actual == expected && !fm.fileExists(atPath: ssh.appendingPathComponent("id_disposable" + suffix).path))
            }
            precondition(fm.fileExists(atPath: ssh.appendingPathComponent("id_second").path))
            try await preview(.allMatch, label: "Custom/default no-op comparison")
            precondition(!model.canRebuild)
            let privateValues = [custom.path, identity.name, identity.fingerprint, identity.id].map { Data($0.utf8) } + [keySecret, bundleSecret]
            for entry in try await logs.history() {
                let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
                precondition(privateValues.allSatisfy { report.utf8.range(of: $0) == nil })
            }
            for base in [logs.directory, core.appendingPathComponent("logs")] {
                for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                    if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        let bytes = try Data(contentsOf: file)
                        precondition(privateValues.allSatisfy { bytes.range(of: $0) == nil })
                    }
                }
            }
            await choose(ordinary, secure: false)
            precondition(model.destinationInventory == nil && model.destinationDirectories.isEmpty && !model.showingDestinations)
            print("PASS: authenticated private Customize, cancellation/retry, default-off scope, mapping invalidation, mixed production import, exact bytes, Verification/no-op, privacy and Bundle reset")
            return
        }
        if CommandLine.arguments.contains("--secure-compare-binding-only") {
            await choose()
            try await preview(.importRequired, label: "Fresh comparison for Core binding checks")
            let bound = model.preparation!, before = try snapshot()
            let staleRequests: [CoreCommand] = [
                .secureRestoreCompare(path: bundle.path, preparedID: String(repeating: "f", count: 64), selection: model.canonicalSelection),
                .secureRestoreCompare(path: bundle.path, preparedID: bound.preparedPlanID,
                    selection: .init(categories: [], items: ["workspace-folders": model.areas.first { $0.id == "workspace-folders" }!.items.map(\.id)]))]
            for request in staleRequests {
                runtime.start(CoreRequest(request), location: location); await runtime.waitForCompletion()
                precondition(runtime.termination?.terminal?.code == "stale_plan" && runtime.secureChallenge == nil)
            }
            let original = try Data(contentsOf: bundle)
            try (original + Data(repeating: 0, count: 512)).write(to: bundle)
            runtime.start(CoreRequest(.secureRestoreCompare(path: bundle.path, preparedID: bound.preparedPlanID, selection: model.canonicalSelection)), location: location)
            await runtime.waitForCompletion()
            precondition(runtime.termination?.terminal?.code == "stale_plan" && runtime.secureChallenge == nil)
            try original.write(to: bundle)
            let after = try snapshot(); precondition(after == before)
            print("PASS: Core comparison rejects changed prepared ID, selection and Bundle before any unlock or target mutation")
            await choose(workspace: true)
            try await preview(.importRequired, label: "Mixed ordinary plus secure planned work")
            let counts = RestorePreviewMetrics.counts(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains)
            precondition(counts.changes == 2 && counts.matching == 0 && counts.attention == 0)
            model.requestRebuild(); model.confirmRebuild(); let challenges = await interact(preparing: false)
            precondition(challenges.filter { $0.kind == .importConfirmation }.count == 1)
            precondition(model.executionResult?.outcome == .clean && CoreSecureRestoreEvidence(events: model.categoryPresentationEvents).verified)
            precondition(fm.fileExists(atPath: home.appendingPathComponent("Projects").path))
            print("PASS: authenticated missing-state digest permits explicit import and Verification before dependent ordinary work")
            try clearTarget()
            await choose(); try await preview(.importRequired, label: "Fresh comparison before confirmation-time target change")
            model.requestRebuild(); model.confirmRebuild(); _ = await interact("change-at-confirm", preparing: false)
            precondition(runtime.termination?.terminal?.code == "secure_target_changed")
            precondition(!runtime.events.contains { $0.type == "secure_publication_started" })
            precondition(!fm.fileExists(atPath: ssh.appendingPathComponent("id_second").path))
            precondition(try! Data(contentsOf: ssh.appendingPathComponent("id_disposable")) == Data(contentsOf: root.appendingPathComponent("disposable_identity")))
            print("PASS: confirmation-time target change rejects import and preserves the changed target")
            return
        }
        await choose(ordinary, workspace: true)
        precondition(!model.includeSecure)
        model.refreshPreview(); let absent = await interact()
        precondition(absent.isEmpty && runtime.operation == .restorePrepare && model.state == .preview)
        await choose(secure: false, workspace: true)
        model.refreshPreview(); let off = await interact()
        precondition(off.isEmpty && runtime.operation == .restorePrepare && model.preparation?.secureComparison == nil)
        print("PASS: absent secure.age / Secure OFF retain ordinary preparation without a secure operation or prompt")
        await choose()
        let retry = try await preview(.importRequired, mode: "retry", label: "Automatic Preview, missing identities, Bundle-only retry")
        precondition(retry.filter { $0.attempt == 2 }.count == 1 && model.canRebuild)
        try await secureRestoreLayout(model, runtime, phase: "compare-missing")
        let oldComparison = model.preparation!.secureComparison!
        model.back(); model.selectSecureTransfer(false)
        precondition(model.preparation == nil && model.preview == nil)
        model.selectSecureTransfer(true)
        try await preview(.importRequired, label: "Fresh Preview replaces comparison operation binding")
        precondition(model.preparation!.secureComparison!.comparisonOperationID != oldComparison.comparisonOperationID)
        // Changing the target after Preview must fail closed through the real importer.
        try install()
        model.requestRebuild(); model.confirmRebuild(); _ = await interact(preparing: false)
        precondition(runtime.termination?.terminal?.code == "secure_target_changed")
        precondition(!runtime.events.contains { $0.type == "secure_publication_started" })
        print("PASS: changed target rejected by Execute before secure mutation")
        await choose()
        try await preview(.allMatch, label: "All identities match: one green requirement and secure-only no-op")
        precondition(!model.canRebuild && !model.preparation!.hasComparedExecutableChanges)
        model.requestRebuild(); precondition(model.state == .preview)
        try await secureRestoreLayout(model, runtime, phase: "compare-match")
        await choose(workspace: true)
        try await preview(.allMatch, label: "Mixed ordinary work retains selected matching secure scope")
        precondition(model.canRebuild)
        model.requestRebuild(); model.confirmRebuild(); let mixed = await interact(preparing: false)
        precondition(mixed.first?.kind == .bundleUnlock && runtime.termination?.terminal?.type == "completed")
        precondition(fm.fileExists(atPath: home.appendingPathComponent("Projects").path))
        print("PASS: mixed Execute re-unlocks and verifies all-match identities before ordinary work")
        try clearTarget(); try install(second: false)
        await choose()
        try await preview(.importRequired, label: "Partial match plus missing identities counts once")
        try clearTarget(); try install()
        // A valid, different pair uses the same strict target_plan conflict semantics.
        for suffix in ["", ".pub"] {
            try Data(contentsOf: root.appendingPathComponent("disposable_second" + suffix)).write(to: ssh.appendingPathComponent("id_disposable" + suffix))
        }
        await choose(); try await preview(.conflict, label: "Different target pair is one genuine blocker")
        precondition(!model.canRebuild)
        try await secureRestoreLayout(model, runtime, phase: "compare-conflict")
        try clearTarget(); try install(); try fm.removeItem(at: ssh.appendingPathComponent("id_disposable.pub"))
        await choose(); try await preview(.conflict, label: "Partial target pair blocks without mutation")
        try clearTarget(); try install(); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path)
        await choose(); try await preview(.conflict, label: "Unsafe target permissions block without mutation")
        try clearTarget()
        for mode in ["cancel", "reject", "timeout"] {
            await choose()
            let challenges = try await preview(nil, mode: mode, label: "Incomplete comparison: \(mode)")
            if mode == "reject" { precondition(challenges.map(\.attempt) == [1, 2, 3]) }
            precondition(!model.canRebuild)
        }
        let adapter = core.appendingPathComponent("modules/core/application-interface/secure.py")
        let original = try String(contentsOf: adapter)
        let relay = "                        metadata(channel, message)"
        precondition(original.components(separatedBy: relay).count == 2)
        try original.replacingOccurrences(of: relay, with: "                        if compare:\n                            channel.shutdown(socket.SHUT_RDWR)\n                            Path('fixture-channel-closed').touch()\n                            raise SecureError('secure_channel_invalid')\n" + relay).write(to: adapter, atomically: true, encoding: .utf8)
        await choose(); try await preview(nil, label: "Unexpected secure FD closure")
        precondition(fm.fileExists(atPath: core.appendingPathComponent("fixture-channel-closed").path))
        precondition(runtime.termination?.terminal?.code == "secure_channel_invalid")
        try original.write(to: adapter, atomically: true, encoding: .utf8)
        let adapterCore = core.appendingPathComponent("modules/core/application-interface/core.py"), originalCore = try String(contentsOf: core.appendingPathComponent("modules/core/application-interface/core.py"))
        let receiptID = "comparison_operation_id=operation_id)"
        precondition(originalCore.components(separatedBy: receiptID).count == 2)
        try originalCore.replacingOccurrences(of: receiptID, with: "comparison_operation_id='other-operation')").write(to: adapterCore, atomically: true, encoding: .utf8)
        await choose(); try await preview(nil, label: "Mismatched comparison identity is discarded")
        precondition(runtime.latestResult?.data?["comparison_operation_id"]?.string == "other-operation")
        precondition(model.technicalReason == "invalid_result" && runtime.termination?.terminal?.type == "completed")
        try originalCore.write(to: adapterCore, atomically: true, encoding: .utf8)
        await choose(); try await preview(.importRequired, label: "Fresh comparison before stale source")
        let bytes = try Data(contentsOf: bundle)
        try (bytes + Data(repeating: 0, count: 512)).write(to: bundle)
        model.requestRebuild(); model.confirmRebuild(); let stale = await interact(preparing: false)
        precondition(stale.isEmpty && runtime.termination?.terminal?.code == "stale_plan")
        try bytes.write(to: bundle)
        print("PASS: changed Bundle rejected before Execute unlock")
        await choose(); try await preview(.importRequired, label: "Fresh comparison before stale prepared ID")
        let plan = model.preparation!, before = try snapshot()
        runtime.start(CoreRequest(.restoreExecute(path: bundle.path, disabledGroups: [], includeSecure: true,
            preparedID: String(repeating: "f", count: 64), selection: model.selection, secureComparison: plan.secureComparison)), location: location)
        await runtime.waitForCompletion()
        precondition(runtime.termination?.terminal?.code == "stale_plan" && runtime.secureChallenge == nil)
        let afterStale = try snapshot()
        precondition(afterStale == before)
        await choose(ordinary, workspace: true); precondition(model.preparation == nil)
        print("PASS: stale prepared ID rejected; choosing another Bundle clears comparison")
        try fm.removeItem(at: bin.appendingPathComponent("age"))
        await choose(); try await preview(nil, label: "Missing age is incomplete, not a fabricated conflict or planned import")
        let secrets = [keySecret, bundleSecret, Data("id_disposable".utf8), Data("id_second".utf8), Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)]
        for entry in try await logs.history() {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(secrets.allSatisfy { report.utf8.range(of: $0) == nil })
        }
        for base in [logs.directory, core.appendingPathComponent("logs")] {
            for case let file as URL in fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects ?? [] {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let raw = try Data(contentsOf: file)
                    precondition(secrets.allSatisfy { raw.range(of: $0) == nil })
                }
            }
        }
        print("PASS: Core logs, native operation history and diagnostic reports contain no fixture secrets or SSH identity names")
    }

    @MainActor static func secureRestoreChecks(repository: URL, python: URL) async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = secureFixtureBase.appendingPathComponent("macseed-native-secure-restore-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let agePaths = ["/opt/homebrew/bin/age", "/usr/local/bin/age"]
        guard let age = agePaths.first(where: fm.isExecutableFile(atPath:)) else { preconditionFailure("Existing age is required; no installation is attempted") }
        let keySecret = Data(("fixture-key-" + UUID().uuidString).utf8), bundleSecret = Data(("fixture-bundle-" + UUID().uuidString).utf8)
        let setup = Process(), input = Pipe(), output = Pipe()
        setup.executableURL = python
        setup.arguments = ["-B", repository.appendingPathComponent("desktop/Macseed/Tests/SecureRestoreFixture.py").path, repository.path, root.path, age]
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "TMPDIR": root.path]
        setup.standardInput = input; setup.standardOutput = FileHandle.nullDevice; setup.standardError = output
        try setup.run(); try input.fileHandleForWriting.write(contentsOf: keySecret + Data([10]) + bundleSecret); try input.fileHandleForWriting.close()
        let setupDiagnostic = output.fileHandleForReading.readDataToEndOfFile(); setup.waitUntilExit()
        precondition(setup.terminationStatus == 0, "Disposable setup failed (no private diagnostic output): \(setup.terminationStatus), \(setupDiagnostic.count) bytes")
        let core = root.appendingPathComponent("core"), home = root.appendingPathComponent("home"), bin = root.appendingPathComponent("bin")
        let bundle = root.appendingPathComponent("secure.mbt"), ordinary = root.appendingPathComponent("ordinary.mbt")
        let clock = SecureClock(), logs = OperationLogStore(directory: root.appendingPathComponent("operations"))
        let runtime = CoreRuntime(operationLogs: logs, secureClock: { clock.now() })
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin])
        let model = RestoreModel(runtime: runtime, location: location)
        func choose(_ url: URL = bundle, secure: Bool = true, workspace: Bool = false) async {
            model.choose(url); await model.waitForCompletion()
            precondition(model.state == .review && !model.includeSecure, "Inspection/default-OFF failed")
            model.selectSecureTransfer(true)
            precondition(model.includeSecure == (url == bundle))
            model.toggleAll(); precondition(model.includeSecure == (url == bundle))
            for area in model.eligibleAreas { model.selectArea(area.id, included: workspace && area.id == "workspace-folders") }
            model.selectSecureTransfer(secure)
            precondition(model.includeSecure == (secure && url == bundle))
        }
        var preparedBytes: Data?
        let preparationObserver = runtime.$latestResult.sink { event in
            if runtime.operation == .restorePrepare, let data = event?.fields["data"] { preparedBytes = try? JSONEncoder().encode(data) }
        }
        defer { preparationObserver.cancel() }
        func prepare(expectFailure: Bool = false) async {
            precondition(model.canPreview)
            model.refreshPreview()
            var seen = Set<String>()
            while model.state == .preparing || runtime.isActive {
                if let challenge = runtime.secureChallenge, seen.insert(challenge.challengeID).inserted {
                    precondition(challenge.kind != .importConfirmation)
                    runtime.respond(to: challenge, with: .secret(challenge.kind == .bundleUnlock ? bundleSecret : keySecret))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await model.waitForCompletion()
            precondition(model.state == (expectFailure ? .failed : .preview), "Secure Preview failed")
        }
        func tasks() -> RestoreTaskPresentation {
            RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                events: model.categoryPresentationEvents, result: model.executionResult, operationProgress: true)
        }
        func execute(_ mode: String = "success") async -> [CoreSecureChallenge] {
            precondition(model.canRebuild, "Executable secure plan was blocked")
            model.requestRebuild(); precondition(model.state == .confirming)
            model.confirmRebuild()
            var challenges: [CoreSecureChallenge] = [], seen = Set<String>(), stopped = false
            let deadline = Date().addingTimeInterval(60)
            while model.busy && Date() < deadline {
                if let challenge = runtime.secureChallenge, seen.insert(challenge.id).inserted {
                    challenges.append(challenge)
                    if let previous = challenges.dropLast().last { precondition(!runtime.respond(to: previous, with: .secret(bundleSecret))) }
                    if mode == "timeout" { clock.expire() }
                    else if mode == "force-input" { model.requestForceStop(); model.confirmStop() }
                    else if mode == "stop-input" { model.requestStop(); model.confirmStop() }
                    else {
                        let response: CoreSecureResponse
                        if mode == "cancel" || (mode == "cancel-confirm" && challenge.kind == .importConfirmation) { response = .cancel }
                        else if challenge.kind == .importConfirmation { response = .confirmImport }
                        else {
                            let wrong = mode == "rejected" || (mode == "retry" && challenge.attempt == 1)
                            response = .secret(wrong ? Data("incorrect-disposable-input".utf8) : challenge.kind == .bundleUnlock ? bundleSecret : keySecret)
                        }
                        precondition(runtime.respond(to: challenge, with: response))
                    }
                }
                if mode == "stop-after-import", !stopped, fm.fileExists(atPath: core.appendingPathComponent("fixture-waiting").path) {
                    precondition(CoreSecureRestoreEvidence(events: model.categoryPresentationEvents).verified)
                    precondition(model.executionActivities.first { $0.id == CoreRestorePreparation.secureDomain }?.status == .complete)
                    model.requestStop(); model.confirmStop(); stopped = true
                    try? fm.removeItem(at: core.appendingPathComponent("fixture-gate"))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            if model.busy { runtime.cancel(); await model.waitForCompletion(); preconditionFailure("Native secure Restore fixture deadline exceeded") }
            await model.waitForCompletion()
            precondition(model.state == .result && runtime.secureChallenge == nil)
            if let last = challenges.last { precondition(!runtime.respond(to: last, with: .secret(bundleSecret))) }
            return challenges
        }
        await choose(ordinary, secure: false, workspace: true)
        precondition(model.inspection?.secureComponent == false && !model.includeSecure)
        try await secureRestoreLayout(model, runtime, phase: "absent-selection")
        await prepare()
        precondition(!model.preparation!.includeSecure && model.preparation!.plan.allSatisfy { $0.domain != CoreRestorePreparation.secureDomain })
        await choose(secure: false, workspace: true); await prepare()
        precondition(model.preparation?.hasBlockedSelectedWork == false)
        precondition(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains.allSatisfy { $0.id != CoreRestorePreparation.secureDomain })
        print("PASS: No secure package and explicit OFF preserve ordinary preparation, confirmation and task scope")

        for mode in ["cancel", "cancel-confirm", "rejected", "stop-input", "timeout", "force-input"] {
            await choose(); precondition(model.selectedAreaCount == 0 && model.canPreview)
            await prepare()
            let counts = RestorePreviewMetrics.counts(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains)
            precondition(counts.changes == 1 && counts.attention == 0 && counts.matching == 0)
            let challenges = await execute(mode)
            precondition(!fm.fileExists(atPath: home.appendingPathComponent(".ssh/id_disposable").path))
            precondition(tasks().domains.count == 1 && !RestoreResultDetails.verified(tasks().domains[0].items[0]))
            if ["timeout", "force-input"].contains(mode) {
                precondition(model.executionResult?.outcome != .clean)
                if mode == "timeout" { precondition(runtime.error == .secureChannelTimeout && model.executionResult?.outcome == .interrupted) }
            } else if mode == "rejected" {
                precondition(challenges.map(\.attempt) == [1, 2, 3] && model.executionResult?.outcome == .failedBeforeMutation)
            } else {
                precondition(model.executionResult?.outcome == .stoppedBeforeMutation)
                precondition(model.executionResult?.structuredEvidence?["target_mutation_may_have_started"]?.boolean == false)
            }
            if mode == "timeout" || mode == "cancel" { try await secureRestoreLayout(model, runtime, phase: mode + "-result") }
            print("PASS: Native secure Restore \(mode), challenge clearing and no false Verified")
        }

        await choose()
        try await secureRestoreLayout(model, runtime, phase: "selection")
        await prepare()
        try await secureRestoreLayout(model, runtime, phase: "preview")
        let plan = model.preparation!, catalog = model.inspection!.restoreSelection!
        let planBytes = preparedBytes!
        try secureRestoreContractChecks(planBytes, plan: plan, catalog: catalog)
        let challenges = await execute("retry")
        // Core re-reads target pairs after publication, reusing exact-byte crypto
        // evidence only within this operation; no duplicate successful unlock.
        precondition(Array(challenges.prefix(5).map(\.kind)) == [.bundleUnlock, .bundleUnlock, .sshKeyUnlock, .sshKeyUnlock, .importConfirmation])
        precondition(challenges.count == 5 && challenges.filter { $0.kind == .importConfirmation }.count == 1)
        precondition(model.executionResult?.outcome == .clean, "Verified import did not complete: \(runtime.termination?.terminal?.code ?? "no code")")
        let imported = home.appendingPathComponent(".ssh/id_disposable")
        let sourceBytes = try Data(contentsOf: root.appendingPathComponent("disposable_identity"))
        precondition(try! Data(contentsOf: imported) == sourceBytes)
        for (path, permissions) in [(home.appendingPathComponent(".ssh"), 0o700), (imported, 0o600)] {
            precondition((try! fm.attributesOfItem(atPath: path.path)[.posixPermissions] as! NSNumber).intValue == permissions)
        }
        precondition(tasks().domains.count == 1 && RestoreFinalDomain.counts(tasks().domains[0]).map(\.1) == [1])
        precondition(RestoreResultDetails.verified(tasks().domains[0].items[0]))
        precondition(RestoreResultSummary(domains: tasks().domains, result: model.executionResult!, appStore: nil).issues.isEmpty)
        try await secureRestoreLayout(model, runtime, phase: "verified-result")
        print("PASS: Production native FD → Bundle/key retry → explicit import confirmation → no-clobber import and verified one-requirement Result")

        await choose(); await prepare()
        precondition(model.preparation?.secureComparison?.decision == .allMatch && !model.canRebuild)
        await choose(workspace: true); await prepare(); _ = await execute()
        let matchedSecure = tasks().domains.first { $0.id == CoreRestorePreparation.secureDomain }!
        precondition(model.executionResult?.outcome == .clean && matchedSecure.items[0].resultLabels == ["Already Matches", "Verified"])
        precondition(RestoreResultDetails.title(matchedSecure) == "Already Matches")
        precondition(RestoreResultSummary(domains: tasks().domains, result: model.executionResult!, appStore: nil).issues.isEmpty)
        precondition(try! Data(contentsOf: imported) == sourceBytes)
        try await secureRestoreLayout(model, runtime, phase: "noop-result")
        // A conflicting, bounded target is preserved by the production importer.
        try Data("preserved disposable conflict\n".utf8).write(to: imported)
        await choose(); await prepare()
        precondition(model.preparation?.secureComparison?.decision == .conflict && !model.canRebuild)
        precondition(try! Data(contentsOf: imported) == Data("preserved disposable conflict\n".utf8))
        let conflictPreview = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        precondition(RestorePreviewMetrics.counts(conflictPreview.domains).attention == 1)
        try fm.removeItem(at: home.appendingPathComponent("Projects"))
        print("PASS: Already-matching no-op and strict target-conflict preservation; one Result count")

        try fm.removeItem(at: home.appendingPathComponent(".ssh"))
        let adapter = core.appendingPathComponent("modules/core/application-interface/core.py")
        let original = try String(contentsOf: adapter, encoding: .utf8)
        let boundary = "                    state[\"secure_restore_status\"] = \"completed\"\n"
        precondition(original.components(separatedBy: boundary).count == 2)
        try write(original.replacingOccurrences(of: boundary, with: boundary + """
                            if (ROOT / 'fixture-failure').exists():
                                (ROOT / 'fixture-failed').touch()
                                raise ExecuteFailed('bootstrap_failed')
                            if (ROOT / 'fixture-gate').exists():
                                import time
                                (ROOT / 'fixture-waiting').touch()
                                while (ROOT / 'fixture-gate').exists():
                                    time.sleep(.01)
        """ + "\n"), adapter)
        // A post-import exit before Bootstrap handoff has no collection receipt.
        // Preserve the fenced HOME intact and isolate each subsequent scenario.
        func checkFence(_ code: String) async throws {
            let result = model.executionResult!
            precondition(runtime.termination?.terminal?.code == code && result.outcome == .interrupted)
            precondition(result.structuredEvidence?["unknown_consequences"]?.boolean == true)
            precondition(result.structuredEvidence?["recovery_reason"]?.string == "operation_collection_missing")
            precondition(result.structuredEvidence?["bootstrap_status"]?.string == "not_started")
            precondition(CoreSecureRestoreEvidence(payload: result.structuredEvidence).verified)
            let journal = home.appendingPathComponent("Library/Application Support/Macseed/ExternalProcesses/active.json")
            let before = try Data(contentsOf: journal)
            await choose(workspace: true); await prepare()
            precondition(runtime.operation == .restorePrepare && !model.canRebuild && model.preparation?.recoveryBlocked == true)
            precondition(try! Data(contentsOf: journal) == before)
            precondition(try! Data(contentsOf: imported) == sourceBytes)
            precondition(!fm.fileExists(atPath: home.appendingPathComponent("Projects").path))
            try fm.moveItem(at: home, to: root.appendingPathComponent("fenced-" + code))
            try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        try write("", core.appendingPathComponent("fixture-gate"))
        await choose(workspace: true); await prepare(); _ = await execute("stop-after-import")
        precondition(fm.fileExists(atPath: core.appendingPathComponent("fixture-waiting").path))
        precondition(!fm.fileExists(atPath: core.appendingPathComponent("fixture-gate").path))
        precondition(runtime.events.contains { $0.data?["state"]?.string == "graceful_stop_accepted" })
        precondition(!fm.fileExists(atPath: home.appendingPathComponent("Projects").path))
        let stopped = RestoreResultDetails.domains(tasks().domains, result: model.executionResult)
        let secure = stopped.first { $0.id == CoreRestorePreparation.secureDomain }!
        precondition(RestoreResultDetails.verified(secure.items[0]) && RestoreFinalDomain.counts(secure).map(\.1) == [1])
        try await secureRestoreLayout(model, runtime, phase: "stopped-result")
        try await checkFence("cancelled")
        try write("", core.appendingPathComponent("fixture-failure"))
        await choose(workspace: true); await prepare(); _ = await execute()
        precondition(fm.fileExists(atPath: core.appendingPathComponent("fixture-failed").path))
        try await secureRestoreLayout(model, runtime, phase: "interrupted-result")
        try await checkFence("bootstrap_failed")
        try fm.removeItem(at: core.appendingPathComponent("fixture-failure"))
        try write(original, adapter)
        await choose(workspace: true); await prepare(); _ = await execute()
        precondition(model.executionResult?.outcome == .clean && fm.fileExists(atPath: home.appendingPathComponent("Projects").path))
        let events = model.categoryPresentationEvents
        precondition(events.first { $0.type == "verification_record" && $0.data?["item_id"]?.string == CoreRestorePreparation.secureItem }!.sequence
            < events.first { $0.type == "execution_event" && $0.data?["domain"]?.string == "workspace" && $0.data?["state"]?.string == "started" }!.sequence)
        print("PASS: accepted Stop and injected failure retain verified import and block dependent Workspace and re-entry. Clean HOME runs import before Workspace.")

        try fm.removeItem(at: home.appendingPathComponent(".ssh"))
        await choose(); await prepare()
        let originalBundle = try Data(contentsOf: bundle)
        try (originalBundle + Data(repeating: 0, count: 512)).write(to: bundle)
        let stale = await execute()
        precondition(stale.isEmpty && runtime.termination?.terminal?.code == "stale_plan")
        try originalBundle.write(to: bundle)
        try fm.removeItem(at: bin.appendingPathComponent("age"))
        await choose(); await prepare(expectFailure: true)
        precondition(!model.canRebuild && model.preparation == nil && model.preview == nil)
        print("PASS: Stale plan before unlock, missing-age genuine blocker and no double counting")

        let history = try await logs.history()
        let secrets = [keySecret, bundleSecret, sourceBytes, Data("id_disposable".utf8)]
        for entry in history {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(secrets.allSatisfy { report.utf8.range(of: $0) == nil })
        }
        for base in [logs.directory, core.appendingPathComponent("logs")] {
            guard let files = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let file as URL in files.allObjects {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let bytes = try Data(contentsOf: file); precondition(secrets.allSatisfy { bytes.range(of: $0) == nil })
                }
            }
        }
        print("PASS: Native Operation Log, diagnostic reports and disposable Core logs contain no fixture secrets/private key contents/key names")
    }

    static func secureRestoreContractChecks(_ data: Data, plan: CoreRestorePreparation, catalog: CoreRestoreInspection.Inventory) throws {
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        try plan.validate(expected: plan.selection, catalog: catalog, expectedIncludeSecure: true)
        for scenario in ["selection", "status", "missing-row", "duplicate-row", "action", "name", "launch", "scope"] {
            var value = raw, rows = raw["plan"] as! [[String: Any]], readiness = raw["readiness"] as! [String: Any]
            var conditions = readiness["conditions"] as! [[String: Any]]
            let index = rows.firstIndex { $0["domain"] as? String == CoreRestorePreparation.secureDomain }!
            switch scenario {
            case "selection": value["include_secure"] = false
            case "status": value["secure_restore_status"] = "completed"
            case "missing-row": rows.remove(at: index)
            case "duplicate-row": rows.append(rows[index])
            case "action": rows[index]["action"] = "install"
            case "name": rows[index]["display_name"] = "unauthenticated identity"
            case "launch": conditions.removeAll { $0["code"] as? String == "secure_bridge_required" }
            default: let index = conditions.firstIndex { $0["code"] as? String == "secure_bridge_required" }!; conditions[index]["scope"] = "operation"
            }
            value["plan"] = rows; readiness["conditions"] = conditions; value["readiness"] = readiness
            do {
                let invalid = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: value))
                try invalid.validate(expected: plan.selection, catalog: catalog, expectedIncludeSecure: true)
                preconditionFailure("Malformed secure preparation accepted: \(scenario)")
            } catch {}
        }
        print("PASS: Typed secure preparation accepts the production contract and rejects eight malformed/binding cases")
    }
    static var finalUXFixtures: Bool {
        CommandLine.arguments.contains("--final-restore-ux-only") || CommandLine.arguments.contains("--selection-preview-only") || CommandLine.arguments.contains("--preview-appstore-layout-only")
    }
    static func write(_ value: String, _ path: URL) throws { try value.write(to: path, atomically: false, encoding: .utf8) }
    // Native production Views with mocked Protocol responses. Core behavior is
    // independently exercised by the disposable-HOME Python fixture tests.
    @MainActor static func renderSSHFixture(_ model: RestoreModel, _ runtime: CoreRuntime, name: String) async throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        let output = DesktopTestArtifacts.directory.appendingPathComponent("SSHFinalUX")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared; NSApp.appearance = NSAppearance(named: .aqua)
        let view = VStack(alignment: .leading, spacing: 18) {
            WorkspaceHeader(title: ProductTask.restore.title, subtitle: ProductTask.restore.subtitle, symbol: ProductTask.restore.symbol)
            RestoreView(model: model, runtime: runtime, categoryExpansion: .constant(true),
                selectionExpansion: .constant(CaptureHierarchy.disclosureIDs(["ssh-configuration", CaptureHierarchy.secureTransferID], scope: .advanced)),
                showsPreviewActions: true, showsSelectionActions: false, showsResultActions: false)
        }.padding(28).frame(width: 785).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 785, height: host.fittingSize.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; host.frame = window.contentView!.bounds
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + "-mock-ui-light.png"))
        window.close()
    }

    @MainActor static func sshResolutionChecks(_ model: RestoreModel, runtime: CoreRuntime, core: URL) async throws {
        precondition(model.sshResolutionSupported && !model.includeSecure)
        model.selectArea("ssh-configuration", included: true)
        model.selectArea("homebrew-packages", included: true)
        do {
            _ = try CoreRequest(.sshRestoreReview(path: "/fixture.mbt", selection: model.canonicalSelection)).encoded()
            preconditionFailure("Regression fixture must exceed the old expanded request limit")
        } catch CoreRuntimeError.requestTooLarge { }
        precondition(model.sshReviewSelection.categories == ["ssh-configuration"] && model.sshReviewSelection.items.isEmpty)
        func reviewCount() throws -> Int {
            try String(contentsOf: core.appendingPathComponent("requests.jsonl")).split(separator: "\n").filter { $0.contains("ssh_restore_review") }.count
        }
        try write("failure", core.appendingPathComponent("review-state"))
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition(model.sshReviewFailed && model.sshNeedsAttention && model.canRetrySSHReview)
        let attempts = try reviewCount()
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition((try? reviewCount()) == attempts, "Failed reviews must not automatically loop")
        model.selectArea("homebrew-packages", included: false)
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition((try? reviewCount()) == attempts, "Unrelated selection cannot trigger another SSH review")
        let ssh = model.areas.first { $0.id == "ssh-configuration" }!
        let host = ssh.items[0].id
        precondition(ssh.reason == nil && RestoreAreaSelectionView.notices(ssh).isEmpty,
                     "A review failure is separate from Bundle/category limitations")
        model.selectItem(ssh.id, item: host, included: false)
        precondition(model.sshReviewMessage == nil && !model.sshReviewFailed && !model.sshNeedsAttention && !model.canRetrySSHReview)
        model.selectItem(ssh.id, item: host, included: true)
        precondition(!model.sshNeedsAttention, "Re-selecting a Host must not revive the previous scope's error")
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition(model.sshReviewFailed && model.sshNeedsAttention && model.canRetrySSHReview)
        model.selectArea(ssh.id, included: false)
        model.selectArea(ssh.id, included: true)
        precondition(model.sshReviewMessage == nil && !model.sshReviewFailed && !model.sshNeedsAttention)
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition(model.sshReviewFailed && model.sshNeedsAttention && model.canRetrySSHReview,
                     "A fresh genuine failure retains the scoped warning and Retry")
        try await renderSSHFixture(model, runtime, name: "review-category-warning")
        for malformed in ["extra-field", "duplicate-field"] {
            try write(malformed, core.appendingPathComponent("review-state"))
            model.reviewSSHReferences(retry: true); await model.waitForCompletion()
            precondition(runtime.error == .malformedEvent && model.sshReviewFailed && model.sshNeedsAttention && model.canRetrySSHReview,
                         "Accepting the known reason field must not admit extra or duplicate private response fields")
        }
        try write("empty", core.appendingPathComponent("review-state"))
        model.reviewSSHReferences(retry: true); await model.waitForCompletion()
        precondition(model.sshReview?.items.isEmpty == true && !model.sshNeedsAttention && model.sshReviewMessage == nil && !model.canRetrySSHReview)
        try await renderSSHFixture(model, runtime, name: "normal-selection")
        let successful = try reviewCount()
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition((try? reviewCount()) == successful, "Successful empty reviews are cached")
        try write("locked", core.appendingPathComponent("review-state"))
        model.selectArea(ssh.id, included: false); model.selectArea(ssh.id, included: true)
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition(model.sshReview?.items.first?.reason == "locked_or_invalid_identity")
        precondition(model.sshCorrections(for: host).isEmpty && model.sshCorrectionSummary != nil,
                     "Unchanged unverified references retain advisory evidence without correction controls")
        precondition(!model.sshNeedsAttention && model.sshReviewMessage == nil && !model.canRetrySSHReview
            && !model.includeSecure && runtime.secureChallenge == nil,
                     "An encrypted/unverified key must not become a Selection conflict or unlock request")
        try write("missing", core.appendingPathComponent("review-state"))
        model.back()
        precondition(model.privateSSHApprovals == nil)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.preparation?.sshResolution?.ready == true && model.ready && model.canRebuild)
        precondition(model.preview?.categories.flatMap(\.items).contains { $0.title == "SSH key references" } == false)
        try await renderSSHFixture(model, runtime, name: "missing-key-warning")
        model.selectArea("ssh-configuration", included: true)
        model.reviewSSHReferences(); await model.waitForCompletion()
        precondition(model.state == .review && model.sshReview?.items.count == 2 && runtime.secureChallenge == nil)
        let item = model.sshReview!.items[0]
        let other = model.sshReview!.items[1]
        precondition(model.sshCorrections(for: "unselected-host").isEmpty)
        precondition(model.sshCorrectionSummary == "Some SSH keys could not be verified. Configuration can be restored, but affected connections may require their keys.")
        try await renderSSHFixture(model, runtime, name: "unified-config-only")
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.canRebuild && model.preparation?.sshDependenciesReady == true)
        let advisory = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        precondition(advisory.automaticAttentionCount == 0 && advisory.domains.first { $0.id == "ssh-configuration" }?.sshKeyAdvisory != nil)
        try await renderSSHFixture(model, runtime, name: "unverified-key-advisory")
        model.back()

        model.approveSSHReference(item, approved: true)
        precondition(model.privateSSHApprovals == nil, "No approval control before qualification")
        model.proposeSSHReference("~/keys/invalid", for: item)
        await model.waitForCompletion()
        precondition(model.sshProposals.isEmpty && model.privateSSHApprovals == nil)
        model.proposeSSHReference("~/keys/deploy", for: item)
        precondition(model.sshProposals.isEmpty && model.privateSSHApprovals == nil)
        await model.waitForCompletion()
        precondition(model.sshProposals[item.id]?.reference == "~/keys/deploy" && model.privateSSHApprovals == nil)
        precondition(model.sshReviewMessage == nil && !model.sshNeedsAttention,
                     "Fresh successful qualification clears the earlier proposal error")
        model.approveSSHReference(item, approved: true)
        precondition(model.sshCorrectionSummary == "1 path change approved. Some SSH keys are missing. Configuration can be restored, but affected connections require their keys.")
        let approval = model.privateSSHApprovals!
        let request = CoreRequest(.restorePrepare(path: "/fixture.mbt", disabledGroups: [], includeSecure: false), sshApprovals: approval)
        let ordinary = String(decoding: try request.encoded(), as: UTF8.self)
        precondition(ordinary.contains("ssh_approvals") && !ordinary.contains("deploy") && !ordinary.contains(item.hostID))
        precondition(!String(reflecting: approval).contains("deploy"))
        try await renderSSHFixture(model, runtime, name: "approved-custom-path")
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.preparation?.sshDependenciesReady == true && model.canRebuild, "An unrelated advisory cannot block a qualified correction")
        model.selectArea("ssh-configuration", included: true)
        model.proposeSSHReference("~/keys/fallback", for: other); await model.waitForCompletion()
        model.approveSSHReference(other, approved: true)
        precondition(model.sshCorrectionSummary == "2 path changes approved.")
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.preparation?.sshDependenciesReady == true && model.canRebuild)
        model.selectArea("ssh-configuration", included: true)
        model.proposeSSHReference("~/keys/changed", for: item)
        precondition(model.privateSSHApprovals?.items.count == 1 && model.preparation == nil && !model.canRebuild)
        await model.waitForCompletion()
        precondition(model.sshProposals[item.id] == nil)
        model.selectItem("ssh-configuration", item: item.hostID, included: false)
        precondition(model.sshCorrections(for: item.hostID).isEmpty && model.privateSSHApprovals == nil)
        model.selectArea("ssh-configuration", included: true)
        model.selectSecureTransfer(true)
        precondition(model.privateSSHApprovals == nil && model.includeSecure && runtime.secureChallenge == nil)
        func complete() async {
            let deadline = Date().addingTimeInterval(15)
            while model.busy || runtime.isActive {
                precondition(Date() < deadline)
                if let challenge = runtime.secureChallenge {
                    precondition(challenge.kind == .bundleUnlock)
                    runtime.respond(to: challenge, with: .secret(Data("presentation-fixture".utf8)))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await model.waitForCompletion()
        }
        try await renderSSHFixture(model, runtime, name: "unified-both-selected")
        try write("expected", core.appendingPathComponent("preview-state"))
        model.refreshPreview(); await complete()
        precondition(model.canRebuild && model.preparation?.sshDependenciesReady == true,
                     "Expected-import Preview failed: \(model.state), \(String(describing: runtime.error)), \(model.technicalReason ?? "none")")
        let expectedTasks = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        precondition(expectedTasks.domains.first { $0.id == "ssh-configuration" }?.sshKeyAdvisory?.contains("after Secure Transfer") == true)
        let secureTask = expectedTasks.domains.first { $0.id == CoreRestorePreparation.secureDomain }!
        precondition(secureTask.state == .planned && RestorePreviewVisibility.includes(secureTask))
        precondition(model.preview?.categories.first { $0.id == "ssh-configuration" }.map(RestorePreviewPresentation.state) == "Changes Planned")
        try await renderSSHFixture(model, runtime, name: "pending-selected-import")
        model.back()
        try write("unresolved", core.appendingPathComponent("preview-state"))
        model.refreshPreview(); await complete()
        precondition(model.canRebuild && model.preparation?.sshDependenciesReady == true,
                     "An unrelated missing reference remains advisory after successful selected comparison")
        model.back(); model.selectSecureTransfer(false)
        try write("conflict", core.appendingPathComponent("preview-state"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(!model.canRebuild && model.preparation?.readiness.ready == false)
        let conflictTasks = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
        precondition(conflictTasks.automaticAttentionCount > 0 && conflictTasks.domains.contains(where: RestorePreviewVisibility.includes))
        try await renderSSHFixture(model, runtime, name: "host-conflict")
        model.requestRebuild(); precondition(model.state == .preview)
        let logs = try String(contentsOf: core.appendingPathComponent("requests.jsonl"))
        precondition(!logs.contains("deploy") && !logs.contains("/old-mac") && !logs.contains("secure_restore_inventory"))
        print("PASS: SSH review error lifecycle, unverified-key advisory, inline corrections, explicit consent, freshness, planned imports, Host conflicts and private transport")
    }

    @MainActor static func sshHostSelectionChecks(_ model: RestoreModel, runtime: CoreRuntime) async throws {
        let ssh = model.areas.first { $0.id == "ssh-configuration" }!
        let hosts = ssh.items.map(\.id)
        precondition(model.state == .review && model.selectionState(ssh) == .none && !model.includeSecure)
        model.selectArea(ssh.id, included: true)
        precondition(model.selectionState(ssh) == .all && model.selection.categories.contains(ssh.id))
        for host in hosts.suffix(2) { model.selectItem(ssh.id, item: host, included: false) }
        precondition(model.selection.items[ssh.id] == Array(hosts.prefix(2)).sorted())
        let selected = model.selection
        model.selectItem(ssh.id, item: "unknown", included: true)
        precondition(model.selection == selected)
        model.selectSecureTransfer(true)
        model.selectItem(ssh.id, item: hosts[1], included: false)
        precondition(model.includeSecure)
        model.selectItem(ssh.id, item: hosts[1], included: true)
        model.selectSecureTransfer(false)
        precondition(model.selection == selected)
        try render(model, runtime, state: "ssh-host-selection", selectionTree: CaptureHierarchy.disclosureIDs([ssh.id], scope: .advanced))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.preparation?.selection == model.canonicalSelection)
        precondition(model.preparation?.selectedItemCounts[ssh.id] == 2 && model.canRebuild)
        model.selectItem(ssh.id, item: hosts[1], included: false)
        precondition(model.state == .review && model.preparation == nil && model.preview == nil && !model.canRebuild)
        model.selectItem(ssh.id, item: hosts[0], included: false)
        precondition(model.selectionState(ssh) == .none && model.selection.items[ssh.id] == nil)
        precondition(model.selection.categories == ["macos-finder"] && !model.includeSecure)
        model.selectArea(ssh.id, included: true)
        precondition(model.selectedItems[ssh.id] == Set(hosts))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.preparation?.selection.items[ssh.id]?.count == 4)
        print("PASS: Rebuild Host full/subset/empty scope, exact canonical Preview, invalidation, independent Secure Transfer and native disclosure")
    }
    @MainActor static func render(_ model: RestoreModel, _ runtime: CoreRuntime, state: String, expanded: Bool = false, settingsOnly: Bool = false, selectionTree: Set<String>? = nil, dark: Bool = false) throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        for width in (state.hasPrefix("shell-custom") ? [580, 985] : Self.finalUXFixtures ? [420, 785, 985] : [785, 985]) {
            let selection = model.selection
            let preparedID = model.preparation?.preparedPlanID
            let workspace = VStack(alignment: .leading, spacing: 20) {
                WorkspaceHeader(title: ProductTask.restore.title, subtitle: ProductTask.restore.subtitle, symbol: ProductTask.restore.symbol)
                if settingsOnly, let group = model.groups.first(where: { $0.id == "macOS Settings" }) {
                    RestoreMacOSSelectionView(model: model, group: group, expansion: .constant(true), childExpansion: .constant(true))
                        .modifier(WorkspaceCardSurface())
                } else {
                    RestoreView(model: model, runtime: runtime, categoryExpansion: expanded ? .constant(true) : nil,
                        selectionExpansion: selectionTree.map { .constant($0) },
                        showsPreviewActions: false, showsSelectionActions: false, showsResultActions: false)
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
            let footer = Group {
                if model.showingAppStore {
                    AppStoreRestoreActions(model: model).modifier(WorkspaceFooterPadding())
                } else if model.state == .result, let result = model.executionResult {
                    RestoreResultActions(result: result, refresh: {}, done: {}, logRuntime: runtime)
                        .modifier(WorkspaceFooterPadding())
                } else if model.state == .review {
                    RestoreSelectionActions(status: model.selectionSummary, canPreview: model.canPreview, preview: {})
                        .modifier(WorkspaceFooterPadding())
                } else {
                    RestorePreviewActions(back: {}, refresh: {}, rebuild: {}, canRebuild: model.canRebuild, showsRebuild: model.hasAutomaticSelection)
                        .modifier(WorkspaceFooterPadding())
                }
            }
            let content = VStack(spacing: 0) {
                ScrollView { workspace }
                Divider()
                footer
            }.frame(width: CGFloat(width), height: 850).background(Color(nsColor: .windowBackgroundColor))
            if state.hasPrefix("layout-") || state == "final-selection" {
                let fullContent = VStack(spacing: 0) { workspace; Divider(); footer }
                    .frame(width: CGFloat(width)).background(Color(nsColor: .windowBackgroundColor))
                let fullHost = NSHostingView(rootView: fullContent)
                let fullHeight = fullHost.fittingSize.height
                let fullWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: CGFloat(width), height: fullHeight),
                    styleMask: [.borderless], backing: .buffered, defer: false)
                fullWindow.isReleasedWhenClosed = false; fullWindow.contentView = fullHost
                fullHost.frame = fullWindow.contentView!.bounds
                fullHost.layoutSubtreeIfNeeded(); fullHost.displayIfNeeded()
                let bitmap = fullHost.bitmapImageRepForCachingDisplay(in: fullHost.bounds)!
                fullHost.cacheDisplay(in: fullHost.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("RestoreUnified-\(state)-full-\(width).png"))
                fullWindow.close()
            }
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 850), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            host.frame = window.contentView!.bounds
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            if state.hasPrefix("shell-custom-acceptance-") {
                func boxes(_ view: NSView) -> [NSButton] {
                    if let button = view as? NSButton, button.target is NativeSelectionCheckbox.Coordinator { return [button] }
                    return view.subviews.flatMap(boxes)
                }
                let controls = boxes(host)
                if model.state == .review {
                    precondition(controls.first { $0.accessibilityLabel() == "Alias: platform" }?.state == .on)
                    let script = model.shellScriptCandidates[0]
                    precondition(controls.first { $0.accessibilityLabel() == ShellScriptPresentation.title(script.path, paths: model.shellScriptCandidates.map(\.path)) }?.state
                                 == (model.authorizedShellScripts.contains(script.id) ? .on : .off))
                    precondition(controls.first { $0.accessibilityLabel() == "Select Scripts" }?.state
                                 == (model.authorizedShellScripts.contains(script.id) ? .on : .off))
                    for label in ["Select Shell", "Select Custom Commands"] {
                        precondition(controls.first { $0.accessibilityLabel() == label }?.state
                                     == (model.authorizedShellScripts.contains(script.id) ? .on : .mixed))
                    }
                } else { precondition(controls.isEmpty, "Preview is read-only") }
            }
            if state == "ssh-host-selection" {
                func boxes(_ view: NSView) -> [NSButton] {
                    if let button = view as? NSButton, button.target is NativeSelectionCheckbox.Coordinator { return [button] }
                    return view.subviews.flatMap(boxes)
                }
                let controls = boxes(host)
                for name in ["github", "production", "home-server", "test-vps"] {
                    let box = controls.first { $0.accessibilityLabel() == name }!
                    precondition(box.state == (["github", "production"].contains(name) ? .on : .off))
                }
                precondition(controls.contains { $0.accessibilityLabel() == "Select SSH Configuration" && $0.state == .mixed })
                precondition(controls.contains { $0.accessibilityLabel() == "Select SSH Keys" && $0.state == .off })
            }
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            precondition(bitmap.pixelsWide == Int(CGFloat(width) * window.backingScaleFactor))
            try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("RestoreUnified-\(state)\(expanded ? "-expanded" : "")-\(width).png"))
            if state.hasPrefix("shell-custom-file-preview-"), model.canRebuild {
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                precondition((recognition.results ?? []).contains { $0.boundingBox.minY < 0.12 && $0.topCandidates(1).first?.string == "Rebuild" },
                             "Standalone file recovery must expose the production footer's Rebuild action at both widths")
            }
            if state.hasPrefix("shell-custom-acceptance-"), model.state == .preview, width == 985, !dark {
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let lines = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let plannedFiles = model.preparation?.shellScripts ?? []
                // OCR may include the adjacent system symbol in the title line.
                precondition(lines.filter { $0.range(of: "^[^A-Za-z]*Scripts[^A-Za-z]*$", options: .regularExpression) != nil }.count == (plannedFiles.isEmpty ? 0 : 1),
                             "Scripts is a separate Preview child only for actual Core-authorized writes: \(lines)")
                precondition(!lines.contains { $0.contains("Executable files to restore") })
                for script in plannedFiles {
                    precondition(lines.filter { $0.contains(script.path) }.count == 1, "Shared dependency is displayed exactly once")
                }
            }
            precondition(model.selection == selection && model.preparation?.preparedPlanID == preparedID)
            if CommandLine.arguments.contains("--preview-appstore-layout-only"), state.hasPrefix("layout-") {
                func findScroll(_ view: NSView) -> NSScrollView? {
                    if let scroll = view as? NSScrollView { return scroll }
                    return view.subviews.lazy.compactMap { findScroll($0) }.first
                }
                guard let scroll = findScroll(host), let document = scroll.documentView else {
                    preconditionFailure("Expected the production ScrollView")
                }
                precondition(document.bounds.height > scroll.documentVisibleRect.height, "Fixture must exercise scrolling")
                let original = scroll.documentVisibleRect.minY
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.maxY - scroll.documentVisibleRect.height))
                scroll.reflectScrolledClipView(scroll.contentView)
                host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                precondition(scroll.documentVisibleRect.minY > original, "Inventory must scroll independently of the footer")
                let bottom = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bottom)
                try bottom.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("RestoreUnified-\(state)-bottom-\(width).png"))
            }
            window.close()
        }
    }
    @MainActor static func macOSRequirementChecks() throws {
        let domains = CaptureMacOSSettingsGroup.domainIDs
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "macOS Settings", domains: domains)],
            inventory: domains.map { .init(domain: $0, label: CaptureCategory.title(for: $0), selectionMode: "category", availability: "available", reason: nil, items: []) })
        let rows = [
            ("macos-finder", "com.apple.finder/ShowPathbar", "set_preference"),
            ("macos-finder", "Finder", "restart_process"),
            ("macos-dock", "com.apple.dock/tilesize", "set_preference"),
            ("macos-dock", "Dock", "restart_process"),
            ("macos-windows", "NSGlobalDomain/AppleActionOnDoubleClick", "set_preference"),
            ("macos-keyboard", "NSGlobalDomain/KeyRepeat", "none"),
            ("macos-trackpad", "com.apple.AppleMultitouchTrackpad/Clicking", "none"),
            ("macos-screenshots", "destination", "create_directory"),
            ("macos-screenshots", "com.apple.screencapture/location", "set_preference"),
            ("macos-screenshots", "SystemUIServer", "restart_process"),
            ("macos-screenshots", "com.apple.screencapture/show-thumbnail", "set_preference")]
        let planID = String(repeating: "a", count: 64)
        let raw: [String: Any] = ["prepared_plan_id": planID, "selection": ["categories": domains, "items": [:]],
            "selected_groups": ["macOS Settings"], "selected_categories": domains, "selected_item_counts": [:],
            "include_secure": false, "secure_restore_status": "not_selected", "has_planned_changes": true,
            "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"],
            "warning_count": 0, "error_count": 0, "plan": rows.map {
                ["domain": $0.0, "item_id": $0.1, "action": $0.2, "disposition": $0.2 == "none" ? "satisfied" : "planned"]
            }]
        let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: raw))
        try plan.validate(expected: .init(categories: domains, items: [:]), catalog: catalog)
        let preview = RestorePreviewPresentation(plan, catalog: catalog)
        let tasks = RestoreTaskPresentation(preview: preview, plan: plan)
        let children = RestoreSettingsPresentation.children(tasks.domains, categories: preview.categories)
        let parent = tasks.domains[0]
        precondition(plan.plan.count == 11 && plan.hasComparedExecutableChanges && tasks.domains.count == 1)
        precondition(parent.items.map(\.id) == [0, 2, 4, 5, 6, 7, 8, 10].map { "restore-\($0)" })
        precondition(preview.summary == RestorePreviewPresentation.summary(changes: 6, matches: 2, attention: 0))
        precondition(children.map(\.id) == domains && children.map { $0.items.count } == [1, 1, 1, 1, 1, 3])
        precondition(children.map { RestorePreviewMetrics.counts([$0]).changes } == [1, 1, 1, 0, 0, 3])
        precondition(Dictionary(uniqueKeysWithValues: RestorePreviewMetrics.badges(parent)) == ["Planned": 6])
        precondition(children.last!.items.compactMap(\.sourceItemID) == ["destination", rows[8].1, rows[10].1])

        let requirements = plan.plan.filter { $0.action != "restart_process" }
        let facts: [[String: CoreJSON]] = requirements.enumerated().map { index, row in
            ["record_id": .string("v:\(index)"), "domain": .string(row.domain), "item_id": .string(row.itemID),
             "predicate": .string(row.itemID == "destination" ? "directory" : "stored_preference"),
             "support": .string("supported"), "conformity": .string("verified")]
        }
        precondition(RestoreTaskPresentation.hasVerifiedRequirements(entries: plan.plan, observations: facts))
        precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: [plan.plan[1]], observations: facts))
        for index in facts.indices {
            var missing = facts
            missing.remove(at: index)
            precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: plan.plan, observations: missing))
            var wrong = facts
            wrong[index]["predicate"] = .string("other")
            precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: plan.plan, observations: wrong))
            var unsupported = facts
            unsupported[index]["support"] = .string("unsupported")
            precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: plan.plan, observations: unsupported))
        }
        func event(_ index: Int, _ type: String, _ key: String, _ value: String, action: String? = nil,
                   item: String? = nil, fields: [String: String] = [:]) throws -> CoreEvent {
            let row = rows[index]
            let data = ["domain": row.0, "item_id": item ?? row.1, "action": action ?? row.2, key: value].merging(fields) { _, value in value }
            return try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "settings",
                "sequence": index + 1, "type": type, "data": data]))
        }
        func progress(_ events: [CoreEvent]) -> TaskDomainPresentation {
            RestoreTaskPresentation(preview: preview, plan: plan, events: events, executing: true, operationProgress: true).domains[0]
        }
        let phase = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "settings",
            "sequence": 12, "type": "execution_event", "data": ["domain": "verification", "item_id": "scope", "state": "started"]]))
        let missing = progress([try event(8, "verification_record", "conformity", "verified"), phase])
        precondition(missing.items.count == 8 && missing.state == .unverified && missing.executionStatus == .awaitingVerification)
        precondition(missing.executionMessages.isEmpty && RestoreOperationSummary(domains: [missing]).completed == 0)
        let wrongAction = try event(2, "operation_record", "outcome", "success", action: "verify")
        precondition(RestoreOperationSummary(domains: [progress([wrongAction])]).completed == 0)
        let frozen = RestoreProgressRow.freeze(preview: preview, plan: plan)
        let receipts = try [0, 2, 4, 7, 8, 10].map { try event($0, "operation_record", "outcome", "success") }
        for index in [1, 3, 9] {
            let (domain, name, _) = rows[index]
            let active = try event(index, "execution_event", "state", "applying")
            precondition(RestoreProgressRow.activity(events: [active], rows: frozen, mutationPossible: true) == "Restart \(name)…")
            precondition(progress([active]).executionStatus == .working)
            precondition(RestoreOperationSummary(domains: [progress([active])]).working == 0)
            let success = try event(index, "operation_record", "outcome", "success")
            let completed = progress(receipts + [success])
            precondition(RestoreOperationSummary(domains: [completed]).completed == 6 && !completed.resultCategoryIssue)
            let skipped = try event(index, "operation_record", "outcome", "skipped", fields: ["reason": "not_applicable"])
            precondition(!progress(receipts + [skipped]).resultCategoryIssue)
            let blocked = try event(index, "operation_record", "outcome", "skipped", fields: ["reason": "dependency_failed"])
            precondition(progress(receipts + [blocked]).resultCategoryExplanation == "Restarting \(name) needs attention.")
            let failure = try event(index, "operation_record", "outcome", "failure", fields: ["record_id": "action"])
            let diagnostic = try event(index, "diagnostic_record", "code", "operation_failed", fields: ["record_id": "action", "severity": "error"])
            precondition(progress(receipts + [failure, diagnostic]).resultCategoryExplanation == "Failed to restart \(name).")
            let independent = try event(index, "diagnostic_record", "code", "observation_failed", fields: ["record_id": "action", "severity": "error"])
            let explanation = progress(receipts + [failure, diagnostic, independent]).resultCategoryExplanation
            precondition(explanation.contains("Failed to restart \(name).") && explanation.contains("could not be inspected"))
            for problem in [try event(index, "operation_record", "outcome", "failure"),
                            try event(index, "execution_event", "state", "failed"),
                            try event(index, "execution_event", "state", "failed", action: "restore", item: "scope", fields: ["reason": "module_failed"])] {
                let failed = progress(receipts + [problem])
                precondition(failed.executionStatus == .attention && failed.resultProblemDomains == [domain])
                precondition(failed.resultCategoryExplanation.contains(name) == (problem.data?["item_id"]?.string == name))
                precondition(RestoreOperationSummary(domains: [failed]).attention == 0)
            }
        }
        let operations = receipts.compactMap(\.data)
        let failures = try [1, 3, 9].map { try event($0, "operation_record", "outcome", "failure").data! }
        let scopes = try [1, 3, 9].map { try event($0, "execution_event", "state", "failed", action: "restore", item: "scope").data! }
        let successes = try [1, 3, 9].map { try event($0, "operation_record", "outcome", "success").data! }
        let scenarios: [([[String: CoreJSON]], [[String: CoreJSON]])] = [([], []), (failures, []), ([], scopes), (successes, [])]
        for (extra, lifecycle) in scenarios {
            let details: [String: CoreJSON] = ["status": .string("complete"), "verification_records": .array(facts.map(CoreJSON.object)),
                "operation_records": .array((operations + extra).map(CoreJSON.object)), "module_outcomes": .array(lifecycle.map(CoreJSON.object))]
            let payload: [String: CoreJSON] = ["prepared_plan_id": .string(planID), "target_mutation_may_have_started": .bool(true),
                "verification": .object(["status": .string("complete"), "verdict": .string("selected_requirements_verified"),
                    "selected_count": .integer(8), "verified_count": .integer(8), "mismatch_count": .integer(0),
                    "unverified_count": .integer(0), "unresolved_count": .integer(0), "warning_count": .integer(0),
                    "error_count": .integer(0), "details": .object(details)])]
            let result = RestoreExecutionPresentation(runtime: CoreRuntime(operationLogs: nil), payload: payload, expectedID: planID, catalog: catalog)
            let final = RestoreTaskPresentation(preview: preview, plan: plan, result: result, executing: true, operationProgress: true)
            let summary = RestoreResultSummary(domains: final.domains, result: result, appStore: nil)
            precondition(summary.appliedCount == 6 && summary.verifiedAppliedCount == 6 && summary.verifiedRestorationCount == 6)
            precondition(summary.uncounted == 0 && summary.cards.map(\.count) == [8])
            let visible = RestoreResultDetails.domains(final.domains)[0]
            precondition(Dictionary(uniqueKeysWithValues: RestoreFinalDomain.counts(visible)) == ["Success": 6])
            precondition(visible.resultChildren.map { RestoreFinalDomain.counts($0).first!.1 } == [1, 1, 1, 3])
            let failed = !lifecycle.isEmpty || extra.contains { $0["outcome"]?.string == "failure" }
            let verification = RestoreVerificationSummary(payload: payload)
            precondition(verification.selectionVerified && verification.executionConsistent == !failed)
            precondition(visible.resultCategoryIssue == failed && visible.resultChildren.filter(\.resultCategoryIssue).count == (failed ? 3 : 0))
            if failed {
                precondition(summary.issues.count == 3 && summary.issues.allSatisfy { $0.count == nil })
                precondition(RestoreResultDetails.title(visible) == "Needs Attention")
            }
        }
        print("PASS: macOS Preview, Progress, Result and nested badges retain requirements, actions and independent restart failures")
    }

    @MainActor static func taskPresentationChecks() throws {
        let casks = ["firefox", "iina", "keka"] + (4...16).map { "cask-\($0)" }
        let packages = ["firefox"] + (2...21).map { "formula-\($0)" }
        let domains = ["homebrew-casks", "homebrew-packages"]
        let titles = ["Homebrew Applications", "Homebrew Packages"]
        let names = [casks, packages]
        let catalog = CoreRestoreInspection.Inventory(
            groups: [.init(id: "Homebrew", domains: domains)],
            inventory: domains.enumerated().map { index, domain in
                .init(domain: domain, label: titles[index], selectionMode: "items", availability: "available", reason: nil,
                      items: names[index].map { .init(itemID: $0, label: $0) })
            })
        var rows: [[String: Any]] = domains.enumerated().flatMap { index, domain in
            names[index].map { ["domain": domain, "item_id": $0, "display_name": $0,
                               "action": "install", "disposition": "planned"] }
        }
        rows[0]["action"] = "reinstall"
        rows[1]["authorization_required"] = true
        let raw: [String: Any] = ["prepared_plan_id": String(repeating: "a", count: 64),
            "selection": ["categories": [], "items": Dictionary(uniqueKeysWithValues: zip(domains, names))],
            "selected_groups": ["Homebrew"], "selected_categories": [],
            "selected_item_counts": [domains[0]: 16, domains[1]: 21],
            "include_secure": false, "secure_restore_status": "not_selected", "plan": rows,
            "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"],
            "has_planned_changes": true, "warning_count": 0, "error_count": 0]
        let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: raw))
        let preview = RestorePreviewPresentation(plan, catalog: catalog)
        precondition(plan.plan[1].authorizationRequired == true)
        precondition(preview.categories[0].items[1].action.contains("Administrator authorization required"))
        func event(_ type: String, _ domain: String, _ item: String, _ key: String, _ value: String, action: String = "install") throws -> CoreEvent {
            try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "presentation",
                "sequence": 1, "type": type, "data": ["domain": domain, "item_id": item, "action": action, key: value]]))
        }
        // Operation progress never infers execution from conformity or a phase change.
        let finished = try event("operation_record", domains[0], "firefox", "outcome", "success", action: "reinstall")
        let activeEvent = try event("execution_event", domains[1], "firefox", "state", "applying")
        let verifiedOnly = try event("verification_record", domains[0], "iina", "conformity", "verified")
        let phase = try event("execution_event", "verification", "scope", "state", "started")
        let failure = try event("operation_record", domains[0], "keka", "outcome", "failure")
        func operationTasks(_ events: [CoreEvent]) -> RestoreTaskPresentation {
            RestoreTaskPresentation(preview: preview, plan: plan, events: events, executing: true, operationProgress: true)
        }
        var multiActionRaw = raw
        var secondAction = rows[0]
        secondAction["action"] = "install"
        multiActionRaw["plan"] = [rows[0], secondAction]
        let multiPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: multiActionRaw))
        let multiPreview = RestorePreviewPresentation(multiPlan, catalog: catalog)
        let multiTasks = RestoreTaskPresentation(preview: multiPreview, plan: multiPlan, events: [finished], executing: true, operationProgress: true)
        let multiItems = multiTasks.domains.flatMap(\.items)
        precondition(multiItems[0].resultLabels.contains("Applied") && !multiItems[1].resultLabels.contains("Applied"))
        let verifiedRepair = try event("verification_record", domains[0], "firefox", "conformity", "verified")
        let verifiedTasks = operationTasks([finished, verifiedRepair])
        let verifiedRow = verifiedTasks.domains.flatMap(\.items).first { $0.id == "restore-0" }!
        precondition(verifiedRow.resultLabels == ["Applied", "Verified"] && verifiedRow.resultTitle == "Verified")
        precondition(verifiedRow.resultBreakdown == "verified")
        precondition(operationTasks([finished]).domains.flatMap(\.items).first { $0.id == "restore-0" }!.resultBreakdown == "applied, not verified")
        let multiVerified = RestoreTaskPresentation(preview: multiPreview, plan: multiPlan, events: [finished, verifiedRepair], executing: true, operationProgress: true)
        precondition(multiVerified.domains.flatMap(\.items).allSatisfy { $0.resultLabels.contains("Verified") })
        precondition(!multiVerified.domains.flatMap(\.items)[1].resultLabels.contains("Applied"))
        precondition(RestoreResultSummary(domains: multiVerified.domains).cards.first?.count == 2)
        let emptyProgress = operationTasks([])
        precondition(emptyProgress.domains.count == 2 && emptyProgress.domains.flatMap(\.items).count == 37)
        precondition(RestoreOperationSummary(domains: emptyProgress.domains).completed == 0)
        let unrelatedAction = try event("operation_record", domains[0], "firefox", "outcome", "success", action: "inspect")
        precondition(RestoreOperationSummary(domains: operationTasks([unrelatedAction]).domains).completed == 0)
        let projected = operationTasks([finished, activeEvent, failure])
        let counts = RestoreOperationSummary(domains: projected.domains)
        precondition(counts.completed == 1 && counts.working == 1 && counts.attention == 1)
        for problem in ["failed", "blocked", "conflict"] {
            let changed = try event("execution_event", domains[0], "firefox", "state", "changed", action: "reinstall")
            let trouble = try event("execution_event", domains[0], "firefox", "state", problem, action: "reinstall")
            let tasks = operationTasks([changed, trouble])
            let item = tasks.domains.flatMap(\.items).first { $0.id == "restore-0" }!
            precondition(item.resultLabels.contains("Applied"))
            precondition(RestoreFinalDomain.group(item) == "Needs Attention")
            precondition(RestoreFinalDomain.finalStatus(tasks.domains[0]) == (problem == "failed" ? .failed : .attention))
            precondition(RestoreFinalDomain.showsItemDetails(item))
            precondition(item.resultTechnicalDetails!.contains("state: " + problem))
            precondition(RestoreFinalDomain.visibleLabels(item) == [problem == "failed" ? "Failed" : "Needs Attention"])
        }
        let skippedItem = TaskItemPresentation(id: "skip", item: DisplayItem(id: "skip", title: "Dependent item",
            status: .attention, action: "Skipped", reason: "dependency_failed"), state: .skipped)
        precondition(RestoreOperationSummary(domains: [.init(id: "skip", title: "Skipped", symbol: "app", items: [skippedItem])]).attention == 1)
        let checking = operationTasks([finished, activeEvent, verifiedOnly, phase])
        precondition(RestoreOperationSummary(domains: checking.domains).completed == 1)
        let itemResults = checking.domains.flatMap(\.items)
        precondition(itemResults.first { $0.id == "restore-0" }!.resultLabels == ["Applied"])
        precondition(itemResults.first { $0.id == "restore-1" }!.resultLabels == ["Verified"])
        precondition(emptyProgress.domains.flatMap(\.items).allSatisfy { $0.resultLabels == ["Unverified"] })
        precondition(operationTasks([unrelatedAction]).domains.flatMap(\.items).allSatisfy { !$0.resultLabels.contains("Applied") })
        precondition(checking.domains.flatMap(\.items).first { $0.id == "restore-1" }!.state == .unverified)
        precondition(RestoreOperationSummary(domains: checking.domains).working == 0)
        var twoRaw = raw
        twoRaw["plan"] = [rows[0], rows[16]]
        let twoPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: twoRaw))
        let twoPreview = RestorePreviewPresentation(twoPlan, catalog: catalog)
        var matchingRaw = twoRaw
        var matchingRows = [rows[0], rows[16]]
        matchingRows[1]["disposition"] = "satisfied"
        matchingRaw["plan"] = matchingRows
        let matchingPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: matchingRaw))
        let matchingPreview = RestorePreviewPresentation(matchingPlan, catalog: catalog)
        func live(_ events: [CoreEvent]) -> RestoreTaskPresentation {
            RestoreTaskPresentation(preview: matchingPreview, plan: matchingPlan, events: events, executing: true, operationProgress: true)
        }
        let starting = live([])
        precondition(starting.domains.allSatisfy { ![.completed, .matching].contains($0.executionStatus) })
        precondition(starting.domains[0].executionStatus == .waiting && starting.domains[1].executionStatus == .awaitingVerification)
        precondition(live([finished]).domains[0].executionStatus == .awaitingVerification)
        let verifiedCask = try event("verification_record", domains[0], "firefox", "conformity", "verified")
        let verifiedPackage = try event("verification_record", domains[1], "firefox", "conformity", "verified")
        precondition(live([finished, verifiedCask]).domains[0].executionStatus == .completed)
        precondition(live([finished, verifiedCask]).domains[1].executionStatus == .awaitingVerification)
        precondition(live([finished, verifiedCask, phase]).domains[0].executionStatus == .completed)
        precondition(live([finished, verifiedCask, verifiedPackage, phase]).domains[1].executionStatus == .matching)
        let mismatch = try event("verification_record", domains[0], "firefox", "conformity", "mismatch")
        let withMismatch = live([finished, verifiedCask, verifiedPackage, phase, mismatch])
        precondition(withMismatch.domains[0].executionStatus == .attention && withMismatch.domains[1].executionStatus == .matching)
        precondition(live([mismatch, activeEvent]).domains[0].executionStatus == .attention)

        let two = RestoreTaskPresentation(preview: twoPreview, plan: twoPlan, executing: true, operationProgress: true)
        precondition(two.domains.count == 2 && two.domains.flatMap(\.items).count == 2)
        var manyRaw = raw
        manyRaw["plan"] = (0..<120).map { index in
            ["domain": domains[index % 2], "item_id": "item-\(index)", "display_name": "Item \(index)",
             "action": "install", "disposition": "planned"]
        }
        let manyPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: manyRaw))
        let manyPreview = RestorePreviewPresentation(manyPlan, catalog: catalog)
        let many = RestoreTaskPresentation(preview: manyPreview, plan: manyPlan, executing: true, operationProgress: true)
        precondition(many.domains.count == 2 && many.domains.flatMap(\.items).count == 120)
        precondition(RestoreOperationSummary(domains: many.domains).completed == 0)
        try macOSRequirementChecks()
        precondition(emptyProgress.domains.allSatisfy { $0.executionStatus == .waiting })
        precondition(projected.domains[0].executionStatus == .attention)
        precondition(projected.domains[1].executionStatus == .working)
        let warning = try event("operation_record", domains[0], "firefox", "outcome", "warning", action: "reinstall")
        precondition(operationTasks([warning]).domains[0].executionStatus == .attention)
        precondition(operationTasks([warning, warning]).domains[0].executionMessages.count == 1)
        let matchingDomain = TaskDomainPresentation(id: "matching", title: "Matching", symbol: "app", items: [
            .init(id: "match", item: preview.categories[0].items[0], state: .matching)])
        precondition(matchingDomain.executionStatus == .awaitingVerification)
        let neutralSkip = TaskDomainPresentation(id: "skip", title: "Skip", symbol: "app", items: [
            .init(id: "skip", item: DisplayItem(id: "skip", title: "Skip", status: .waiting, action: "", reason: "not_applicable"), state: .skipped)])
        precondition(neutralSkip.executionStatus == .waiting && neutralSkip.executionMessages.isEmpty)
        let cancelled = try event("execution_event", domains[0], "firefox", "state", "cancelled")
        precondition(operationTasks([cancelled]).domains[0].executionStatus == .waiting)
        precondition(operationTasks([cancelled]).domains[0].executionMessages.isEmpty)
        let summary = RestoreVerificationSummary(payload: ["verification": .object([
            "status": .string("complete"), "selected_count": .integer(127), "verified_count": .integer(127), "mismatch_count": .integer(0),
            "unverified_count": .integer(0), "unresolved_count": .integer(0)])])
        precondition(summary.verified == 127 && summary.mismatch == 0 && counts.completed == 1)
        precondition(RestoreVerificationSummary(payload: nil).verified == nil)
        precondition(summary.complete && summary.title == "Verification Complete")
        precondition(RestoreVerificationSummary(payload: nil).title == "Verification Not Reported")
        for status in ["not_run", "incomplete", "failed", "complete"] {
            let incomplete = RestoreVerificationSummary(payload: ["verification": .object(["status": .string(status), "verified_count": .integer(3)])])
            precondition(!incomplete.complete && incomplete.mismatch == nil && incomplete.unverified == nil && incomplete.unresolved == nil)
        }
        let activeRows = RestoreProgressRow.freeze(preview: preview, plan: plan)
        func activity(_ events: [CoreEvent]) -> String {
            RestoreProgressRow.activity(events: events, rows: activeRows, mutationPossible: true)
        }
        let firstActivity = try event("execution_event", domains[0], "firefox", "state", "applying", action: "reinstall")
        let nextActivity = try event("execution_event", domains[1], "firefox", "state", "applying")
        precondition(activity([]) == "Rebuilding environment…")
        precondition(activity([firstActivity]) == "Repairing firefox…")
        precondition(activity([firstActivity, nextActivity]) == "Installing firefox…")
        precondition(activity([firstActivity, finished]) == "Rebuilding environment…")
        precondition(activity([firstActivity, failure]) == "Repairing firefox…") // unrelated receipt
        precondition(activity([firstActivity, phase]) == "Verifying restored environment…")
        precondition(activity([firstActivity, cancelled]) == "Rebuilding environment…")
        let unknownActivity = try event("execution_event", domains[0], "opaque:unknown", "state", "applying")
        precondition(activity([firstActivity, unknownActivity]) == "Homebrew Applications…")
        let startedCategory = try event("execution_event", domains[1], "scope", "state", "started")
        precondition(activity([firstActivity, startedCategory]) == "Homebrew Packages…")
        for type in ["phase_started", "phase_completed", "completed", "failed", "cancelled"] {
            let boundary = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "presentation", "sequence": 2,
                "type": type, "data": ["phase": "bootstrap"]]))
            precondition(activity([firstActivity, boundary]) == "Rebuilding environment…")
        }
        func resultSummary(_ counts: [String: CoreJSON]) -> RestoreVerificationSummary {
            RestoreVerificationSummary(payload: ["verification": .object(counts)])
        }
        let facts = (1...129).map { index in CoreJSON.object(["domain": .string("homebrew-packages"),
            "item_id": .string("fixture-\(index)"), "record_id": .string("v:\(index)"), "predicate": .string("installed"),
            "support": .string("supported"), "conformity": .string("verified")]) }
        let cleanCounts: [String: CoreJSON] = ["status": .string("complete"), "verified_count": .integer(129),
            "selected_count": .integer(129), "verdict": .string("selected_requirements_verified"),
            "warning_count": .integer(0), "error_count": .integer(0),
            "details": .object(["status": .string("complete"), "verification_records": .array(facts)]),
            "mismatch_count": .integer(0), "unverified_count": .integer(0), "unresolved_count": .integer(0)]
        let cleanSummary = resultSummary(cleanCounts)
        precondition(cleanSummary.overallResult(outcome: .clean) == "OK" && cleanSummary.verified == 129)
        for (outcome, expected) in [(RestoreExecutionPresentation.Outcome.failedBeforeMutation, "Failed"), (.failedAfterMutation, "Failed"),
            (.stoppedBeforeMutation, "Stopped"), (.stoppedAfterMutation, "Stopped"), (.interrupted, "Interrupted"), (.partial, "Needs Attention"), (.attention, "Needs Attention")] {
            precondition(cleanSummary.overallResult(outcome: outcome) == expected)
            if ["Failed", "Stopped", "Interrupted"].contains(expected) {
                precondition(resultSummary([:]).overallResult(outcome: outcome) == expected)
            }
        }
        precondition(resultSummary([:]).overallResult(outcome: .clean) == "Incomplete")
        for key in ["mismatch_count", "unverified_count", "unresolved_count"] {
            var counts = cleanCounts; counts[key] = .integer(1)
            if key != "unresolved_count" { counts["selected_count"] = .integer(130) }
            precondition(resultSummary(counts).overallResult(outcome: .clean) == "Needs Attention")
            counts.removeValue(forKey: key)
            precondition(resultSummary(counts).overallResult(outcome: .attention) == "Incomplete")
        }
        var events: [CoreEvent] = []
        func project() -> RestoreTaskPresentation {
            RestoreTaskPresentation(preview: preview, plan: plan, events: events, executing: true)
        }
        func stable(_ tasks: RestoreTaskPresentation) {
            precondition(tasks.domains.map(\.id) == domains)
            precondition(tasks.domains.map(\.title) == titles)
            precondition(tasks.domains.map { $0.items.count } == [16, 21])
            precondition(tasks.counters.reduce(0) { $0 + $1.count } == 2)
        }
        func state(_ item: String, domain: String = "homebrew-casks") -> TaskRowState {
            project().domains.first { $0.id == domain }!.items.first { $0.item.title == item }!.state
        }
        stable(RestoreTaskPresentation(preview: preview, plan: plan))
        let repairItem = preview.categories.first { $0.id == domains[0] }!.items[0]
        precondition(repairItem.action == "Will Repair" && repairItem.restoreReadyText == "Ready to Repair")
        let repairProgress = RestoreProgressRow.freeze(preview: preview, plan: plan).first { $0.id == domains[0] }!
        let repairEvent = try event("execution_event", domains[0], "firefox", "state", "applying", action: "reinstall")
        precondition(repairProgress.project(events: [repairEvent]).restoreActivity == "Repairing firefox…")
        let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let view = try String(contentsOf: sourceRoot.appendingPathComponent("RestoreView.swift"), encoding: .utf8)
        precondition(!view.contains("DisclosureGroup(\"Technical Details\")") && !view.contains("DisclosureGroup(\"View Details\")"))
        precondition(view.contains("Macseed will apply the changes shown in Preview."))
        precondition(!view.contains("Some changes may require administrator authorization."))
        precondition(!view.contains("Some Homebrew casks require administrator authorization") && !view.contains("A separate password prompt will appear."))
        // These are the actual production Preview, Rebuild and Result consumers.
        precondition(view.contains("RestoreTaskPresentation(preview: preview, plan: prepared)"))
        precondition(view.contains("RestoreTaskPresentation(preview: preview, plan: plan, events: model.categoryPresentationEvents, executing: true, operationProgress: true)"))
        precondition(view.contains("RestoreResultContent(result: result"))
        precondition(view.contains("RestoreRebuildProgressContent(tasks: tasks"))
        precondition(TaskDomainPresentation(id: "mixed", title: "Mixed", symbol: "app", items: [
            .init(id: "1", item: preview.categories[0].items[0], state: .matching),
            .init(id: "2", item: preview.categories[0].items[1], state: .attention)
        ], previewOnly: true).state == .attention)
        for state in [TaskRowState.planned, .matching, .attention, .unverified] {
            precondition(TaskDomainPresentation(id: "one", title: "One", symbol: "app", items: [
                .init(id: "1", item: preview.categories[0].items[0], state: state)
            ], previewOnly: true).state == state)
        }
        var scopedRaw = raw
        var scopedRows = rows
        scopedRows[2]["disposition"] = "satisfied"
        scopedRaw["plan"] = scopedRows
        let scopedPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: scopedRaw))
        let scopedPreview = RestorePreviewPresentation(scopedPlan, catalog: catalog)
        let scoped = RestoreTaskPresentation(preview: scopedPreview, plan: scopedPlan, executing: true)
        precondition(scoped.domains.flatMap(\.items).count == rows.count - 1)
        precondition(!scoped.domains.flatMap(\.items).contains { $0.id == "restore-2" })
        let scopedCounts = RestorePreviewMetrics.counts(RestoreTaskPresentation(preview: scopedPreview, plan: scopedPlan).domains)
        precondition(scopedCounts.changes == rows.count - 1 && scopedCounts.matching == 1)
        var semanticRaw = scopedRaw
        var semanticRows = scopedRows
        semanticRows[3]["disposition"] = "blocked"
        semanticRows[3]["reason"] = "cask_target_conflict"
        semanticRows[3]["diagnostic"] = ["primitive": "launchctl", "condition": "foreign_target"]
        semanticRows[4]["disposition"] = "unknown"
        semanticRaw["plan"] = semanticRows
        let semanticPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: semanticRaw))
        let semanticPreview = RestorePreviewPresentation(semanticPlan, catalog: catalog)
        let semanticTasks = RestoreTaskPresentation(preview: semanticPreview, plan: semanticPlan)
        let metrics = RestorePreviewMetrics.counts(semanticTasks.domains)
        precondition(metrics.changes == rows.count - 3 && metrics.attention == 2 && metrics.matching == 1)
        precondition(!semanticTasks.domains.contains { $0.state == .partial })
        let diagnosticItem = semanticTasks.domains.flatMap(\.items).first { $0.id == "restore-3" }!
        precondition(diagnosticItem.item.reason == "cask_target_conflict")
        precondition(diagnosticItem.item.action.contains("launch service"))
        precondition(diagnosticItem.diagnostic?.technicalDescription == "primitive: launchctl\ncondition: foreign_target")
        var rosettaRaw = semanticRaw
        var rosettaRows = semanticRows
        rosettaRows[3]["action"] = "reinstall"
        rosettaRows[3]["reason"] = "cask_rosetta_required"
        rosettaRows[3]["diagnostic"] = ["primitive": "rosetta", "condition": "installation_required"]
        rosettaRaw["plan"] = rosettaRows
        let rosettaPlan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: rosettaRaw))
        let rosettaTasks = RestoreTaskPresentation(preview: RestorePreviewPresentation(rosettaPlan, catalog: catalog), plan: rosettaPlan)
        let rosettaItem = rosettaTasks.domains.flatMap(\.items).first { $0.id == "restore-3" }!
        precondition(rosettaItem.item.action.contains("softwareupdate --install-rosetta"))
        precondition(rosettaItem.item.action.contains("Refresh Preview"))
        precondition(rosettaItem.diagnostic?.technicalDescription == "primitive: rosetta\ncondition: installation_required")
        rosettaRows[3]["reason"] = "cask_metadata_unavailable"
        rosettaRows[3]["diagnostic"] = ["primitive": "rosetta", "condition": "observation_failed"]
        rosettaRaw["plan"] = rosettaRows
        let unknownRosetta = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: rosettaRaw))
        let unknownTasks = RestoreTaskPresentation(preview: RestorePreviewPresentation(unknownRosetta, catalog: catalog), plan: unknownRosetta)
        let unknownItem = unknownTasks.domains.flatMap(\.items).first { $0.id == "restore-3" }!
        precondition(unknownItem.item.action.contains("could not reliably inspect"))
        precondition(!unknownItem.item.action.contains("install-rosetta"))
        if CommandLine.arguments.contains("--rosetta-only") { return }
        let automationRaw: [String: Any] = ["domain": "homebrew-casks", "code": "cask_authorization_required",
            "status": "external_action_required", "scope": "operation", "selected_item_index": 1,
            "diagnostic": ["primitive": "login_item", "condition": "authorization_denied"]]
        let automation = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: automationRaw))
        precondition(automation.diagnostic?.automationRequirement == true && !automation.isItemLocal)
        precondition(RestorePrerequisiteSummaryPresentation.status([automation]) == "Authorization Required")
        precondition(automation.diagnostic!.explanation.contains("Refresh Preview"))
        precondition(RestorePrerequisiteSummaryPresentation(conditions: [automation], ready: false).blockers.count == 1)
        var launchRaw = automationRaw
        launchRaw["code"] = "cask_launchctl_observation_failed"
        launchRaw["diagnostic"] = ["primitive": "launchctl", "condition": "observation_failed"]
        let launch = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: launchRaw))
        var unavailableRaw = automationRaw
        unavailableRaw["code"] = "cask_metadata_unavailable"
        unavailableRaw["diagnostic"] = ["primitive": "login_item", "condition": "application_unavailable"]
        let unavailable = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: unavailableRaw))
        let scopedPrerequisites = RestorePrerequisiteSummaryPresentation(conditions: [launch, unavailable], ready: false)
        precondition(scopedPrerequisites.blockers.count == 2)
        precondition(scopedPrerequisites.blockers.contains { $0.diagnostic?.automationRequirement == true })
        precondition(launch.diagnostic?.automationRequirement == false)
        let aggregateRaw: [String: Any] = ["domain": "homebrew-casks", "code": "preview_observation_failed", "status": "external_action_required"]
        let aggregate = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: aggregateRaw))
        let deduplicated = RestorePrerequisiteSummaryPresentation(conditions: [aggregate, unavailable, unavailable], ready: false)
        precondition(deduplicated.conditions.count == 3 && deduplicated.conditions.first?.code == "preview_observation_failed")
        precondition(deduplicated.blockers.count == 1 && deduplicated.blockers[0].diagnostic == unavailable.diagnostic)
        precondition(RestorePrerequisiteSummaryPresentation(conditions: [aggregate], ready: false).blockers.count == 1)
        var foreignRaw = launchRaw
        foreignRaw["code"] = "cask_target_conflict"
        foreignRaw["diagnostic"] = ["primitive": "launchctl", "condition": "foreign_target"]
        let foreign = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: foreignRaw))
        precondition(RestorePrerequisiteSummaryPresentation(conditions: [aggregate, foreign], ready: false).blockers.count == 2)
        let compact = RestorePrerequisiteSummaryPresentation(conditions: [], ready: true)
        precondition(compact.title == "Ready" && compact.blockers.isEmpty && !compact.detailsInitiallyExpanded)
        var successfulRaw = aggregateRaw
        successfulRaw["code"] = "ready"
        successfulRaw["status"] = "ready"
        let successful = try JSONDecoder().decode(CoreRestorePreparation.Condition.self, from: JSONSerialization.data(withJSONObject: successfulRaw))
        let allReady = RestorePrerequisiteSummaryPresentation(conditions: [successful], ready: true)
        precondition(allReady.isTerminalReady && allReady.conditions.count == 1 && allReady.blockers.isEmpty)
        precondition(!scopedPrerequisites.isTerminalReady && !deduplicated.isTerminalReady)
        precondition(!RestorePrerequisiteSummaryPresentation(conditions: [successful], ready: false).isTerminalReady)
        let summarySource = try String(contentsOf: sourceRoot.appendingPathComponent("RestoreSummary.swift"), encoding: .utf8)
        let prerequisiteView = summarySource.components(separatedBy: "struct RestorePrerequisiteSummaryView: View {")[1]
            .components(separatedBy: "private struct RestoreBlockingPrerequisiteAreaView: View {")[0]
        precondition(prerequisiteView.contains("if !summary.manualConditions.isEmpty {"))
        precondition(prerequisiteView.contains("ForEach(summary.manualDomains") && prerequisiteView.contains("summary.manualConditions.filter"))
        precondition(!prerequisiteView.contains("Label(\"Ready\"") && !prerequisiteView.contains("Button("))
        precondition(summarySource.contains("RestoreBlockingPrerequisiteAreaView(") && summarySource.contains("private var expanded = true"))
        let forged = CoreRestorePreparation.Diagnostic(primitive: "/private/path", condition: "foreign_target")
        precondition(!forged.valid)
        let verificationPhase = try event("execution_event", "verification", "scope", "state", "started")
        precondition(RestoreProgressRow.phase(events: [verificationPhase], mutationPossible: true) == "Verifying restored environment…")
        for item in casks.prefix(3) {
            events.append(try event("execution_event", domains[0], item, "state", "applying", action: item == "firefox" ? "reinstall" : "install"))
            stable(project())
            precondition(project().domains.flatMap(\.items).filter { $0.state == .working }.map { $0.item.title } == [item])
            precondition(project().domains[0].summary.contains("1 working"))
            precondition(project().counters.first { $0.state == .working }?.count == 1)
            events.append(try event("operation_record", domains[0], item, "outcome", "success", action: item == "firefox" ? "reinstall" : "install"))
            precondition(state(item) == .awaitingVerification, "Operation success awaits authoritative conformity")
            precondition(state(item).tone == .neutral && state(item).symbol == "clock")
            precondition(!project().domains.flatMap(\.items).contains { $0.state == .working })
            precondition(!project().counters.contains { $0.state == .working })
        }
        // Even missing terminal evidence must not retain stale activity or imply success.
        events.append(try event("execution_event", domains[0], "cask-4", "state", "applying"))
        events.append(try event("execution_event", domains[1], "firefox", "state", "applying"))
        precondition(state("cask-4") == .unverified)
        precondition(state("firefox") == .awaitingVerification && state("firefox", domain: domains[1]) == .working)
        precondition(project().domains[0].state != .working && project().domains[1].state == .working)
        events.append(try event("operation_record", domains[1], "firefox", "outcome", "failure"))
        precondition(state("firefox", domain: domains[1]) == .failed)
        events.append(try event("operation_record", domains[0], "cask-5", "outcome", "skipped"))
        precondition(state("cask-5") == .skipped)
        events.append(try event("execution_event", domains[0], "cask-6", "state", "applying"))
        events.append(try event("execution_event", domains[0], "cask-6", "state", "changed"))
        precondition(state("cask-6") == .unverified)
        events.append(try event("execution_event", domains[0], "keka", "state", "verifying"))
        precondition(state("keka") == .working)
        events.append(try event("verification_record", domains[0], "keka", "conformity", "verified"))
        precondition(state("keka") == .completed)
        precondition(!project().counters.contains { $0.state == .working })
        events.append(try event("execution_event", "verification", "scope", "state", "started"))
        stable(project())
        precondition(!project().domains.flatMap(\.items).contains { $0.state == .working })
        let verified: [[String: Any]] = rows.map { ["domain": $0["domain"]!, "item_id": $0["item_id"]!, "conformity": "verified"] }
        // Final evidence overrides any earlier live observation.
        events.append(try event("verification_record", domains[0], "firefox", "conformity", "mismatch"))
        precondition(state("firefox") == .unverified && state("firefox").tone == .warning)
        let payloadRaw: [String: Any] = ["verification": ["details": ["verification_records": verified, "operation_records": []]]]
        let payload = try JSONDecoder().decode(CoreJSON.self, from: JSONSerialization.data(withJSONObject: payloadRaw)).object!
        let result = RestoreExecutionPresentation(runtime: CoreRuntime(), payload: payload, expectedID: plan.preparedPlanID)
        let final = RestoreTaskPresentation(preview: preview, plan: plan, events: events.filter { $0.type != "operation_record" }, result: result)
        stable(final)
        precondition(final.domains.allSatisfy { $0.state == .completed })
        precondition(final.domains.flatMap(\.items).allSatisfy { $0.state == .completed })
        let unfinished = RestoreTaskPresentation(preview: preview, plan: plan, events: [],
            result: RestoreExecutionPresentation(runtime: CoreRuntime(), payload: nil, expectedID: plan.preparedPlanID))
        stable(unfinished)
        precondition(unfinished.domains.flatMap(\.items).allSatisfy { $0.state == .unverified })
        print("PASS: Homebrew Applications (16) and Packages (21) stay separate through Preview/Rebuild/Verification/Result")
        print("PASS: Sequential items clear Working without inferred success; counters and final Verification stay authoritative")
        print("PASS: Production Restore projection distinguishes Will Repair / Ready to Repair / Repairing")
    }
    @MainActor static func restoreEvidenceChecks() throws {
        func json(_ value: [String: Any]) throws -> [String: CoreJSON] {
            try JSONDecoder().decode(CoreJSON.self, from: JSONSerialization.data(withJSONObject: value)).object!
        }
        let launcherFailure = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1,
            "operation_id": "checks", "sequence": 1, "type": "execution_event",
            "data": ["domain": "launcher", "item_id": "scope", "state": "failed", "reason": "module_failed"]]))
        precondition(RestoreExecutionPresentation.launcherFailureMessages(events: [launcherFailure]).count == 1)
        precondition(RestoreExecutionPresentation.launcherFailureMessages(events: []).isEmpty)
        let launcherRecord: [String: Any] = ["domain": "launcher", "item_id": "scope", "action": "restore", "outcome": "failure", "reason": "launcher_destination_conflict"]
        let launcherPayload = try json(["verification": ["details": ["operation_records": [launcherRecord]]]])
        precondition(RestoreExecutionPresentation.launcherFailureMessages(events: [], payload: launcherPayload).first!.contains("It was preserved"))
        precondition(!RestoreExecutionPresentation.launcherFailureMessages(events: [launcherFailure]).first!.contains("points elsewhere"))
        let provider = CoreRestorePreparation.Diagnostic(primitive: "payload", condition: "provider_conflict")
        precondition(provider.explanation.contains("uncertain") && provider.repairExplanation == provider.explanation)
        precondition(AssistedAppStoreItem(appID: "747648890", status: .missing).statusTitle == "Not in App Store")
        precondition(AssistedAppStoreItem(appID: "747648890", status: .missing).message == "Install in App Store, then Refresh Status.")
        let preparation = try JSONDecoder().decode(CoreRestorePreparation.Diagnostic.self,
            from: JSONSerialization.data(withJSONObject: ["primitive": "pkgutil", "condition": "preparation_required"]))
        let requirement = TaskItemPresentation(id: "pkg", item: DisplayItem(id: "pkg", title: "Fixture", status: .attention,
            action: "Unsupported", reason: "cask_execution_requirements_unsupported"), state: .attention, diagnostic: preparation,
            resultLabels: ["Unsupported"])
        precondition(requirement.resultExplanation!.contains("Refresh Preview and choose Fix Issues…"))
        precondition(requirement.resultExplanation!.contains("does not guarantee installation"))
        var unsupported = requirement; unsupported.diagnostic = nil
        precondition(!unsupported.resultExplanation!.contains("Fix Issues"))
        let id = String(repeating: "a", count: 64)
        let skip: [String: Any] = ["record_id": "o:0", "domain": "homebrew-casks", "item_id": "tailscale-app", "action": "install", "outcome": "skipped", "reason": "cask_execution_requirements_unsupported"]
        let success: [String: Any] = ["record_id": "o:1", "domain": "homebrew-packages", "item_id": "bat", "action": "install", "outcome": "success"]
        let noop: [String: Any] = ["domain": "homebrew-packages", "item_id": "htop", "action": "install", "outcome": "noop"]
        let aggregate: [String: Any] = ["domain": "orchestration", "item_id": "bootstrap", "action": "execute", "outcome": "failure"]
        let observations: [[String: Any]] = [["domain": "homebrew-casks", "item_id": "tailscale-app", "conformity": "mismatch"], ["domain": "homebrew-packages", "item_id": "bat", "conformity": "verified"]]
        func payload(_ operations: [[String: Any]], observations: [[String: Any]] = observations) throws -> [String: CoreJSON] {
            try json(["code": "bootstrap_failed", "prepared_plan_id": id, "independent_work_completed": true,
                "target_mutation_may_have_started": true, "verification": ["status": "complete", "details": ["status": "complete", "operation_records": operations, "verification_records": observations]]])
        }
        let partial = try payload([skip, success, noop, aggregate])
        precondition(RestoreExecutionPresentation.hasPartialEvidence(payload: partial, expectedID: id))
        let manual: [String: Any] = ["domain": "app-store", "item_id": "747648890", "action": "inspect", "outcome": "skipped", "reason": "manual_installation_required"]
        let manualObservation: [String: Any] = ["domain": "app-store", "item_id": "747648890", "predicate": "installed", "conformity": "mismatch"]
        let mixedPartial = try payload([skip, success, aggregate, manual], observations: observations + [manualObservation])
        precondition(RestoreExecutionPresentation.hasPartialEvidence(payload: mixedPartial, expectedID: id))
        let launcherFailed = try payload([skip, success, aggregate, manual, launcherRecord], observations: observations + [manualObservation])
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: launcherFailed, expectedID: id))
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: partial, expectedID: "wrong"))
        var wrongAggregate = aggregate; wrongAggregate["action"] = "install"
        let wrongAggregatePayload = try payload([skip, success, wrongAggregate])
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: wrongAggregatePayload, expectedID: id))
        var failedItem = success; failedItem["outcome"] = "failure"; failedItem["reason"] = "install_failed"
        let failedPayload = try payload([skip, success, failedItem, aggregate])
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: failedPayload, expectedID: id))
        let noopPayload = try payload([skip, noop, aggregate])
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: noopPayload, expectedID: id))
        var incompletePartial = partial
        incompletePartial["independent_work_completed"] = .bool(false)
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: incompletePartial, expectedID: id))
        var diagnosticPayload = partial
        var verificationObject = diagnosticPayload["verification"]!.object!
        var diagnosticDetails = verificationObject["details"]!.object!
        diagnosticDetails["diagnostics"] = .array([.object(["record_id": .string("run"), "code": .string("observation_failed"), "severity": .string("error")])])
        verificationObject["details"] = .object(diagnosticDetails); diagnosticPayload["verification"] = .object(verificationObject)
        precondition(!RestoreExecutionPresentation.hasPartialEvidence(payload: diagnosticPayload, expectedID: id))
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "macOS Settings", domains: ["macos-dock"]), .init(id: "Homebrew", domains: ["homebrew-casks"])], inventory: [
            .init(domain: "macos-dock", label: "Dock", selectionMode: "category", availability: "available", reason: nil, items: []),
            .init(domain: "homebrew-casks", label: "Homebrew Applications", selectionMode: "items", availability: "available", reason: nil, items: [])])
        let planRaw: [String: Any] = ["prepared_plan_id": id, "selection": ["categories": ["macos-dock"], "items": ["homebrew-casks": ["tailscale-app", "iina"]]], "selected_groups": ["macOS Settings"], "selected_categories": ["macos-dock"], "selected_item_counts": ["homebrew-casks": 2], "include_secure": false, "secure_restore_status": "not_selected", "plan": [
            ["domain": "macos-dock", "item_id": "com.apple.dock/tilesize", "action": "set_preference", "disposition": "planned"],
            ["domain": "macos-dock", "item_id": "com.apple.dock/autohide", "action": "set_preference", "disposition": "planned"],
            ["domain": "homebrew-casks", "item_id": "tailscale-app", "action": "install", "disposition": "blocked", "reason": "cask_execution_requirements_unsupported"],
            ["domain": "homebrew-casks", "item_id": "iina", "action": "install", "disposition": "planned"]],
            "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"], "has_planned_changes": true, "warning_count": 1, "error_count": 0]
        let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: planRaw))
        let preview = RestorePreviewPresentation(plan, catalog: catalog)
        func event(_ domain: String, _ item: String, _ state: String) throws -> CoreEvent {
            try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "checks", "sequence": 1, "type": "execution_event", "data": ["domain": domain, "item_id": item, "state": state, "action": "set_preference"]]))
        }
        let caskActive = try event("homebrew-casks", "iina", "applying")
        let working = RestoreTaskPresentation(preview: preview, plan: plan, events: [caskActive], executing: true, operationProgress: true)
        let caskRow = working.domains.first { $0.id == "homebrew-casks" }!
        precondition(caskRow.executionStatus == .working && caskRow.executionStatusTitle == "Working · Needs Attention" && !caskRow.executionMessages.isEmpty)
        let changed = try event("macos-dock", "com.apple.dock/tilesize", "changed")
        let verifying = try event("verification", "scope", "started")
        let localVerifying = try event("macos-dock", "com.apple.dock/tilesize", "verifying")
        for events in [[changed], [changed, localVerifying, verifying]] {
            let rows = RestoreTaskPresentation(preview: preview, plan: plan, events: events, executing: true, operationProgress: true)
            precondition(rows.domains.first { $0.id == "macOS Settings" }!.executionStatus == .awaitingVerification)
        }
        let dockRecords: [[String: Any]] = ["tilesize", "autohide"].map {
            ["domain": "macos-dock", "item_id": "com.apple.dock/" + $0, "predicate": "stored_preference", "conformity": "verified"]
        }
        let dockEvidence = try dockRecords.map { try json($0) }
        let dockEntries = plan.plan.filter { $0.domain == "macos-dock" }
        precondition(RestoreTaskPresentation.hasVerifiedRequirements(entries: dockEntries, observations: dockEvidence))
        precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: dockEntries, observations: Array(dockEvidence.prefix(1))))
        var mismatchEvidence = dockEvidence; mismatchEvidence[1]["conformity"] = .string("mismatch")
        precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: dockEntries, observations: mismatchEvidence))
        // A runtime without a terminal receipt cannot certify a final outcome.
        let runtime = CoreRuntime()
        func finalRows(_ observations: [[String: Any]]) throws -> RestoreTaskPresentation {
            let data = try payload([skip, success, aggregate], observations: observations + observationsForPackage)
            let result = RestoreExecutionPresentation(runtime: runtime, payload: data, expectedID: id, catalog: catalog)
            return RestoreTaskPresentation(preview: preview, plan: plan, result: result, executing: true, operationProgress: true)
        }
        let observationsForPackage: [[String: Any]] = [["domain": "homebrew-packages", "item_id": "bat", "conformity": "verified"]]
        // The incomplete runtime intentionally cannot certify a terminal outcome.
        let uncertified = try finalRows(dockRecords)
        precondition(uncertified.domains.first { $0.id == "macOS Settings" }!.executionStatus == .unverified)
        let names = ["homebrew-casks": ["tailscale-app": "Tailscale", "iina": "IINA"]]
        let normalized = RestoreResultFindings(payload: partial, events: [], catalog: catalog, verified: false, itemNames: names, completedWithIssues: true)
        precondition(normalized.findings.count == 1 && normalized.findings[0].title == "Tailscale")
        var second = skip; second["item_id"] = "iina"
        let two = RestoreResultFindings(payload: try payload([skip, second, success, aggregate]), events: [], catalog: catalog, verified: false, itemNames: names, completedWithIssues: true)
        precondition(two.findings.count == 2 && Set(two.findings.map(\.title)) == ["Tailscale", "IINA"])
        let technical = RestoreExecutionPresentation(runtime: runtime, payload: partial, expectedID: id).technicalDetails.joined(separator: "\n")
        precondition(technical.contains("bootstrap_failed") && technical.contains("cask_execution_requirements_unsupported") && technical.contains("tailscale-app") && technical.contains("mismatch"))
        var privatePayload = partial; privatePayload["access_token"] = .string("DO_NOT_RENDER")
        privatePayload["stderr"] = .string("DO_NOT_RENDER")
        precondition(!RestoreExecutionPresentation(runtime: runtime, payload: privatePayload, expectedID: id).technicalDetails.joined().contains("DO_NOT_RENDER"))
        let privateResult = RestoreExecutionPresentation(runtime: runtime, payload: privatePayload, expectedID: id)
        precondition(!privateResult.diagnosticReport.contains("DO_NOT_RENDER"))
        precondition(privateResult.diagnosticReport.contains("homebrew-packages") && privateResult.diagnosticReport.contains("verified"))
        precondition(!privateResult.compactTechnicalDetails.joined().contains("item_id: bat"))
        precondition(privateResult.compactTechnicalDetails.count < privateResult.technicalDetails.count)
        let safeHash = String(repeating: "d", count: 64)
        var stalePayload: [String: CoreJSON] = ["code": .string("stale_plan"),
            "target_mutation_may_have_started": .bool(false),
            "plan_validation": .object(["check": .string("prepared_plan_id"), "expected_id": .string(id),
                "recomputed_id": .string(safeHash), "components": .object(["plan": .string(safeHash), "bundle": .string(id), "secret": .string("DO_NOT_COPY")]),
                "private_path": .string("/Users/DO_NOT_COPY")])]
        let diagnostic = RestoreExecutionPresentation(runtime: runtime, payload: stalePayload, expectedID: id,
            expectedDiagnostics: ["plan": id, "bundle": id]).diagnosticReport
        precondition(diagnostic.contains("Desktop prepared ID: " + id) && diagnostic.contains("Execute requested ID: " + id))
        precondition(diagnostic.contains("Core recomputed ID: " + safeHash) && diagnostic.contains("plan changed: true"))
        precondition(diagnostic.contains("bundle changed: false") && diagnostic.contains("selection changed: unknown"))
        precondition(!diagnostic.contains("DO_NOT_COPY") && !diagnostic.contains("/Users/"))
        stalePayload["plan_validation"] = .object(["check": .string("DO_NOT_COPY"), "expected_id": .string("DO_NOT_COPY"),
            "components": .object(["plan": .string("DO_NOT_COPY")])])
        precondition(!RestoreExecutionPresentation(runtime: runtime, payload: stalePayload, expectedID: id,
            expectedDiagnostics: ["plan": "DO_NOT_COPY"]).diagnosticReport.contains("DO_NOT_COPY"))
        print("PASS: Working retains Preview warnings; execution awaits Verification; Partial requires typed independent success; item diagnostics preserve independent problems")
    }
    @MainActor static func applicationPrecedenceChecks() throws {
        let catalog = CoreRestoreInspection.Inventory(
            groups: [.init(id: "Applications", domains: ["homebrew-casks", "app-store"])],
            inventory: [
                .init(domain: "homebrew-casks", label: "Homebrew Applications", selectionMode: "items",
                      availability: "available", reason: nil, items: [.init(itemID: "cask", label: "Telegram")]),
                .init(domain: "app-store", label: "App Store Applications", selectionMode: "items",
                      availability: "available", reason: nil, items: [.init(itemID: "duplicate", label: "Telegram"),
                          .init(itemID: "other", label: "Other application")])])
        let requested = CoreRestoreSelection(categories: [], items: ["homebrew-casks": ["cask"], "app-store": ["duplicate", "other"]])
        var raw: [String: Any] = [
            "prepared_plan_id": String(repeating: "d", count: 64),
            "selection": ["categories": [], "items": requested.items],
            "effective_selection": ["categories": [], "items": ["homebrew-casks": ["cask"], "app-store": ["other"]]],
            "application_duplicates": [["app_store_item_id": "duplicate", "cask_item_id": "cask"]],
            "selected_groups": ["Applications"], "selected_categories": [],
            "selected_item_counts": ["homebrew-casks": 1, "app-store": 1],
            "include_secure": false, "secure_restore_status": "not_selected",
            "plan": [
                ["domain": "homebrew-casks", "item_id": "telegram", "selection_item_id": "cask", "action": "install", "disposition": "planned"],
                ["domain": "app-store", "item_id": "425264550", "selection_item_id": "other", "action": "inspect", "disposition": "warning", "reason": "manual_installation_required"]],
            "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"],
            "has_planned_changes": true, "has_executable_changes": true, "warning_count": 1, "error_count": 0]
        func decode(_ value: [String: Any]) throws -> CoreRestorePreparation {
            try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let plan = try decode(raw)
        try plan.validate(expected: requested, catalog: catalog)
        let preview = RestorePreviewPresentation(plan, catalog: catalog)
        let tasks = RestoreTaskPresentation(preview: preview, plan: plan)
        precondition(preview.categories.flatMap(\.items).filter { $0.title == "Telegram" }.count == 1)
        precondition(plan.selection == requested && requested.items["app-store"]?.count == 2)
        precondition(plan.selectedItemCounts["app-store"] == 1 && plan.effectiveSelection?.items["app-store"]?.count == 1)
        precondition(tasks.appStore.items.count == 1)
        precondition(tasks.appStore.items[0].item.title == "Other application")
        var onlyDuplicate = raw
        let onlyRequested = CoreRestoreSelection(categories: [], items: ["homebrew-casks": ["cask"], "app-store": ["duplicate"]])
        onlyDuplicate["selection"] = ["categories": [], "items": onlyRequested.items]
        onlyDuplicate["effective_selection"] = ["categories": [], "items": ["homebrew-casks": ["cask"]]]
        onlyDuplicate["selected_item_counts"] = ["homebrew-casks": 1, "app-store": 0]
        onlyDuplicate["plan"] = [(raw["plan"] as! [[String: String]])[0]]
        let onlyPlan = try decode(onlyDuplicate)
        try onlyPlan.validate(expected: onlyRequested, catalog: catalog)
        let onlyPreview = RestorePreviewPresentation(onlyPlan, catalog: catalog)
        precondition(onlyPreview.categories.count == 1)
        precondition(RestoreTaskPresentation(preview: onlyPreview, plan: onlyPlan).appStore.items.isEmpty)
        // A Core reduction must name exactly the removed MAS IDs and selected Casks.
        for key in ["effective_selection", "application_duplicates"] {
            var invalid = raw; invalid.removeValue(forKey: key)
            do { try decode(invalid).validate(expected: requested, catalog: catalog); preconditionFailure("Unbound scope reduction") }
            catch {}
        }
        var invalid = raw
        invalid["application_duplicates"] = [["app_store_item_id": "duplicate", "cask_item_id": "unselected"]]
        do { try decode(invalid).validate(expected: requested, catalog: catalog); preconditionFailure("Unselected provider") }
        catch {}
        invalid = raw
        invalid["selected_item_counts"] = ["homebrew-casks": 1, "app-store": 2]
        do { try decode(invalid).validate(expected: requested, catalog: catalog); preconditionFailure("Duplicate counts") }
        catch {}
        // A failed retained Cask stays failed; no manual duplicate is resurrected.
        var rows = raw["plan"] as! [[String: String]]
        rows[0]["disposition"] = "unknown"; rows[0]["reason"] = "observation_failed"
        raw["plan"] = rows; raw["has_planned_changes"] = false; raw["has_executable_changes"] = false
        let failed = try decode(raw)
        try failed.validate(expected: requested, catalog: catalog)
        let failedPreview = RestorePreviewPresentation(failed, catalog: catalog)
        precondition(failedPreview.categories.first?.items.first?.status == .unverified)
        precondition(RestoreTaskPresentation(preview: failedPreview, plan: failed).appStore.items.count == 1)
    }

    @MainActor static func assistedAppStoreChecks() throws {
        try applicationPrecedenceChecks()
        let id = "425264550"
        let url = AssistedAppStoreItem.productURL(id)!
        precondition(url.absoluteString == "macappstore://apps.apple.com/app/id425264550")
        for invalid in ["", "0", "000", "-1", "425264550?x=1", "425264550/other", "App Name", " 425264550", "４２５", "1\n", String(repeating: "1", count: 21)] {
            precondition(AssistedAppStoreItem.productURL(invalid) == nil, invalid)
            for status in [AssistedAppStoreItem.Status.missing, .unverified] {
                precondition(AssistedAppStoreItem(appID: invalid, status: status).productURL == nil)
            }
        }
        var opened: [URL] = []
        precondition(AppStoreProductButton.open(url, using: { opened.append($0); return true }))
        precondition(opened == [url])
        precondition(!AppStoreProductButton.open(URL(string: "https://example.test/app/id425264550")!, using: { opened.append($0); return true }))
        precondition(opened == [url])
        precondition(!AppStoreProductButton.open(url, using: { _ in false }))
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "Applications", domains: ["app-store"])],
            inventory: [.init(domain: "app-store", label: "App Store Applications", selectionMode: "items", availability: "available", reason: nil,
                items: [.init(itemID: "selected-app", label: "Blackmagic Disk Speed Test")])])
        var appRows: [TaskItemPresentation] = []
        for (disposition, reason, expected) in [("satisfied", "", AssistedAppStoreItem.Status.installed),
                                                ("warning", "manual_installation_required", .missing),
                                                ("unknown", "observation_failed", .unverified)] {
            var row: [String: Any] = ["domain": "app-store", "item_id": id, "selection_item_id": "selected-app", "action": "inspect", "disposition": disposition]
            if !reason.isEmpty {
                row["reason"] = reason
                row["diagnostic"] = ["primitive": "inventory", "condition": "observation_failed"]
            }
            let raw: [String: Any] = ["prepared_plan_id": String(repeating: "a", count: 64),
                "selection": ["categories": [], "items": ["app-store": ["selected-app"]]],
                "selected_groups": ["Applications"], "selected_categories": [], "selected_item_counts": ["app-store": 1],
                "include_secure": false, "secure_restore_status": "not_selected", "plan": [row],
                "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"],
                "has_planned_changes": false, "has_executable_changes": false, "warning_count": 0, "error_count": 0]
            let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: raw))
            try plan.validate(expected: plan.selection, catalog: catalog)
            let preview = RestorePreviewPresentation(plan, catalog: catalog)
            let before = RestoreTaskPresentation(preview: preview, plan: plan).domains.flatMap(\.items)[0]
            appRows.append(before)
            let partition = RestoreTaskPresentation(preview: preview, plan: plan)
            precondition(partition.automaticDomains.isEmpty && partition.appStore.items.count == 1)
            precondition(partition.counters.isEmpty)
            precondition(partition.appStore.allInstalled == (expected == .installed))
            precondition(RestorePreviewMetrics.counts(partition.automaticDomains).attention == 0)
            precondition(RestoreResultSummary(domains: partition.automaticDomains).cards.isEmpty)
            precondition(before.item.title == "Blackmagic Disk Speed Test" && before.assistedAppStore?.status == expected)
            precondition((before.assistedAppStore?.productURL != nil) == (expected != .installed))
            precondition(before.assistedAppStore != nil)
            precondition(before.item.reason == (reason.isEmpty ? nil : reason))
            precondition(before.diagnostic?.condition == (reason.isEmpty ? nil : "observation_failed"))
            // No final Verification means Unverified, even with a matching Preview.
            let unknown = RestoreTaskPresentation(preview: preview, plan: plan, executing: true, operationProgress: true).domains.flatMap(\.items)[0]
            precondition(unknown.assistedAppStore?.status == .unverified)
            for (conformity, status) in [("verified", AssistedAppStoreItem.Status.installed), ("mismatch", .missing), ("unverified", .unverified)] {
                let event = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1,
                    "operation_id": "assisted", "sequence": 1, "type": "verification_record",
                    "data": ["domain": "app-store", "item_id": id, "predicate": "installed", "conformity": conformity]]))
                let item = RestoreTaskPresentation(preview: preview, plan: plan, events: [event], executing: true, operationProgress: true).domains.flatMap(\.items)[0]
                precondition(item.assistedAppStore?.status == status)
                precondition(item.resultTitle == status.rawValue)
                precondition(item.resultGroup == (status == .installed ? "Success" : "Needs Attention"))
                precondition(item.assistedAppStore != nil)
                precondition(item.resultTechnicalDetails != nil)
                precondition((item.assistedAppStore?.productURL != nil) == (status != .installed))
                if let productURL = item.assistedAppStore?.productURL {
                    let evidence = event.data, labels = item.resultLabels
                    for opened in [true, false] {
                        precondition(AppStoreProductButton.open(productURL, using: { _ in opened }) == opened)
                        precondition(item.assistedAppStore?.status == status && item.resultLabels == labels && event.data == evidence)
                    }
                }
            }
        }
        let summary = AppStoreRestorePresentation(domains: [.init(id: "app-store", title: "App Store", symbol: "app", items: appRows)])
        precondition(summary.items.count == 3 && summary.installed.count == 1 && summary.pending.count == 2)
        precondition(summary.missingCount == 1 && summary.unverifiedCount == 1 && !summary.allInstalled)
        precondition(summary.pending.map { AppStoreRestorePresentation.status($0) } == [.missing, .unverified])
        precondition(summary.summary == "1 installed · 1 manual action required · 1 unverified")
        precondition(!AppStoreRestorePresentation(domains: []).allInstalled)
        for domain in ["homebrew-casks", "homebrew-packages", "workspace-folders", "macos-finder", "vscode-extensions"] {
            let item = TaskItemPresentation(id: domain, item: DisplayItem(id: domain, title: domain, status: .attention,
                action: "Needs inspection", reason: "observation_failed"), state: .attention,
                resultLabels: ["Unverified"], resultTechnicalDetails: "Retained diagnostics", resultEvidenceAvailable: true)
            precondition(item.item.reason == "observation_failed")
            precondition(item.resultTechnicalDetails == "Retained diagnostics")
            let working = TaskItemPresentation(id: item.id, item: item.item, state: .working)
            precondition(working.item.reason == "observation_failed")
        }
        print("PASS: Assisted Missing/Unverified actions preserve evidence, Installed has no action, and all workflow rows retain diagnostics in their models")
    }
    @MainActor static func topologyPreviewChecks() throws {
        let domain = "git-repositories"
        let ids = ["base", "linked", "detached", "occupied", "unsupported", "unverified"]
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "Workspace", domains: [domain])],
            inventory: [.init(domain: domain, label: "Git Repositories", selectionMode: "items", availability: "available",
                reason: nil, items: ids.map { .init(itemID: $0, label: $0) })])
        let selection = CoreRestoreSelection(categories: [], items: [domain: ids])
        let actions = ["clone", "add_worktree", "switch_branch", "inspect", "inspect", "inspect"]
        let dispositions = ["planned", "planned", "planned", "conflict", "blocked", "unknown"]
        let reasons = ["", "", "", "workspace_branch_occupied", "workspace_git_unsupported", "workspace_observation_failed"]
        let rows = ids.indices.map { index in
            ["domain": domain, "item_id": String(index + 1), "selection_item_id": ids[index],
             "action": actions[index], "disposition": dispositions[index], "reason": reasons[index],
             "head_kind": index == 2 ? "detached" : "branch"]
        }
        let raw: [String: Any] = ["prepared_plan_id": String(repeating: "a", count: 64),
            "selection": ["categories": [], "items": [domain: ids]], "selected_groups": ["Workspace"],
            "selected_categories": [], "selected_item_counts": [domain: ids.count], "include_secure": false,
            "secure_restore_status": "not_selected", "plan": rows,
            "readiness": ["ready": false, "ready_scope": "environment", "reentry": "restore_prepare", "conditions": [
                ["domain": "Workspace", "code": "workspace_restore_not_enabled", "status": "unsupported", "scope": "operation"]]],
            "has_planned_changes": true, "has_executable_changes": true, "warning_count": 1, "error_count": 0]
        let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: raw))
        try plan.validate(expected: selection, catalog: catalog)
        precondition(!plan.readiness.ready)
        let items = RestorePreviewPresentation(plan, catalog: catalog).categories[0].items
        precondition(RestorePreviewPresentation(plan, catalog: catalog).needsAttention(plan))
        precondition(items[0].action == "Will clone repository")
        precondition(items[1].action == "Will add linked worktree")
        precondition(items[2].action == "Will restore detached HEAD")
        precondition(items[3].action.contains("already used"))
        precondition(items[4].action.hasPrefix("Unsupported:"))
        precondition(items[5].status == .unverified)
        var executable = raw
        executable["readiness"] = ["ready": true, "ready_scope": "environment", "reentry": "restore_prepare", "conditions": []] as [String: Any]
        var conditionalRows = rows
        conditionalRows[1]["reason"] = "workspace_dependency_pending"
        executable["plan"] = conditionalRows
        let enabled = try JSONDecoder().decode(CoreRestorePreparation.self,
            from: JSONSerialization.data(withJSONObject: executable))
        try enabled.validate(expected: selection, catalog: catalog)
        let enabledPresentation = RestorePreviewPresentation(enabled, catalog: catalog)
        precondition(enabled.readiness.ready && enabled.hasExecutableChanges)
        precondition(enabledPresentation.categories[0].items[1].restoreReadyText == "Conditional")
        precondition(enabledPresentation.categories[0].items[1].action.contains("recheck"))
        precondition(enabled.hasBlockedSelectedWork)
        for code in CoreRestorePreparation.workspacePreviewReasons.keys {
            precondition(OperationLogSanitizer.reasons.contains(code))
            precondition(DiagnosticReportPrivacy.reasons.contains(code))
            if CoreRestorePreparation.workspacePreviewReasons[code]!.hasPrefix("Unsupported:") {
                var diagnostic = raw
                var diagnosticRows = rows
                diagnosticRows[4]["reason"] = code
                diagnostic["plan"] = diagnosticRows
                let decoded = try JSONDecoder().decode(CoreRestorePreparation.self,
                    from: JSONSerialization.data(withJSONObject: diagnostic))
                let item = RestorePreviewPresentation(decoded, catalog: catalog).categories[0].items[4]
                precondition(item.action == CoreRestorePreparation.workspacePreviewReasons[code])
                precondition(item.reason == code)
            }
        }
        var matching = raw
        let matchingRows = rows.map { row -> [String: String] in
            var value = row
            value["action"] = "none"; value["disposition"] = "satisfied"; value["reason"] = ""
            return value
        }
        matching["plan"] = matchingRows
        matching["has_planned_changes"] = false; matching["has_executable_changes"] = false
        matching["warning_count"] = 0; matching["scope_warnings"] = [String]()
        let matched = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: matching))
        try matched.validate(expected: selection, catalog: catalog)
        let presentation = RestorePreviewPresentation(matched, catalog: catalog)
        precondition(!matched.readiness.ready && !presentation.needsAttention(matched))
        precondition(presentation.categories.flatMap(\.items).allSatisfy { $0.status == .matching })
        precondition(!matched.hasBlockedSelectedWork)
        let prerequisites = RestorePrerequisiteSummaryPresentation(conditions: matched.readiness.conditions, ready: false)
        precondition(prerequisites.manualConditions.isEmpty && prerequisites.displayConditions.isEmpty)
        precondition(!prerequisites.isTerminalReady && !prerequisites.needsAttention)
        precondition(prerequisites.operationAvailabilityMessage == "Rebuild Preview completed. Rebuild for Git worktree topology is not yet available.")
        var currentMatching = matching
        currentMatching["readiness"] = executable["readiness"]
        let currentNoop = try JSONDecoder().decode(CoreRestorePreparation.self,
            from: JSONSerialization.data(withJSONObject: currentMatching))
        precondition(currentNoop.readiness.ready && !currentNoop.hasExecutableChanges)
        precondition(!RestorePreviewPresentation(currentNoop, catalog: catalog).needsAttention(currentNoop))
        var recovery = currentMatching
        var readiness = currentMatching["readiness"] as! [String: Any]
        readiness["operation_recovery"] = ["eligible": true, "reason": "operation_collected"] as [String: Any]
        recovery["readiness"] = readiness
        let collected = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: recovery))
        try collected.validate(expected: selection, catalog: catalog)
        precondition(!collected.hasExecutableChanges && collected.hasComparedExecutableChanges)
        readiness["ready"] = false
        readiness["operation_recovery"] = ["eligible": false, "reason": "operation_active"] as [String: Any]
        readiness["conditions"] = [["domain": "Rebuild", "scope": "operation", "code": "privileged_lifecycle_unknown",
                                     "status": "external_action_required", "recovery_reason": "operation_active"]]
        recovery["readiness"] = readiness
        let active = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: recovery))
        try active.validate(expected: selection, catalog: catalog)
        precondition(!active.hasComparedExecutableChanges && !active.readiness.ready)
        for key in ["recovery_reason", "predecessor_disposition"] {
            let code = key == "recovery_reason" ? "operation_active" : "operation_receipt_retained"
            precondition(OperationLogSanitizer.vocabularies[key]!.contains(code))
            precondition(!OperationLogSanitizer.vocabularies[key]!.contains("/private/operator"))
            precondition(DiagnosticReportPrivacy.code(code, key: key) == code)
            precondition(DiagnosticReportPrivacy.code("/private/operator", key: key) == nil)
        }
        precondition(RestorePrerequisiteView(condition: active.readiness.conditions[0], label: "Rebuild").message.contains("recovery lock"))
        for (disposition, reason) in [("conflict", "workspace_origin_conflict"), ("blocked", "workspace_git_unsupported"),
                                      ("unknown", "workspace_observation_failed")] {
            var problem = matching
            var problemRows = matchingRows
            problemRows[0]["disposition"] = disposition; problemRows[0]["reason"] = reason
            problem["plan"] = problemRows; problem["warning_count"] = 1
            let decoded = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: problem))
            precondition(RestorePreviewPresentation(decoded, catalog: catalog).needsAttention(decoded))
        }
        matching["readiness"] = ["ready": true, "ready_scope": "environment", "reentry": "restore_prepare", "conditions": []] as [String: Any]
        let legacy = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: matching))
        precondition(legacy.readiness.ready && !RestorePreviewPresentation(legacy, catalog: catalog).needsAttention(legacy))
        precondition(RestorePrerequisiteSummaryPresentation(conditions: [], ready: true).operationAvailabilityMessage == nil)
        print("PASS: topology Protocol V1, conditional Rebuild, no-op, conflicts and compatible operation gate")
    }

    @MainActor static func appStoreRefreshCancellationChecks(_ model: RestoreModel, runtime: CoreRuntime, location: CoreLocation, core: URL, source: URL) async throws {
        model.toggleAll()
        model.selectArea("app-store", included: true)
        model.selectItem("app-store", item: "stable-app-store-4", included: false)
        let selection = model.selection
        let areaIDs = model.areas.map(\.id)
        try write("assisted_installed", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.appStorePresentation.allInstalled)
        model.reviewAppStore()
        for mode in ["refresh-cancel", "refresh-no-terminal", "refresh-complete-on-cancel"] {
            try write(mode, core.appendingPathComponent("mode"))
            model.refreshAppStore()
            precondition(model.isRefreshingAppStore && model.canCancelAppStoreRefresh)
            precondition(runtime.operation == .restorePrepare && model.preparation == nil && model.preview == nil)
            precondition(model.appStorePresentation.items.isEmpty)
            let operationID = runtime.operationID
            for _ in 0..<200 {
                if runtime.currentPhase == "preparation" && runtime.latestResult != nil { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            precondition(runtime.currentPhase == "preparation" && runtime.latestResult != nil)
            model.cancelAppStoreRefresh()
            precondition(model.appStoreRefreshState == .cancelling && !model.canCancelAppStoreRefresh)
            model.cancelAppStoreRefresh() // Repeated clicks cannot send a second cancellation.
            await model.waitForCompletion()
            precondition(!runtime.isActive && !model.busy && !model.isRefreshingAppStore)
            precondition(model.source == source && model.selection == selection && model.areas.map(\.id) == areaIDs)
            precondition(model.showingAppStore && model.canPreview && runtime.operationID == operationID)
            switch mode {
            case "refresh-cancel":
                precondition(runtime.termination?.terminal?.isCancellation == true)
                precondition(model.appStoreRefreshState == .cancelled && model.state == .review)
                precondition(model.failure == nil && model.appStorePresentation.items.isEmpty)
            case "refresh-no-terminal":
                precondition(runtime.termination?.terminal == nil && runtime.error != nil)
                precondition(model.appStoreRefreshState != .cancelled && model.state == .failed)
                precondition(model.failure?.contains("without confirmation") == true)
                precondition(model.preparation == nil && model.preview == nil && model.appStorePresentation.items.isEmpty)
            default:
                precondition(runtime.termination?.terminal?.type == "completed")
                precondition(model.appStoreRefreshState == .idle && model.state == .preview)
                precondition(model.appStorePresentation.allInstalled) // Valid completion wins the race.
                let preparedID = model.preparation?.preparedPlanID
                model.cancelAppStoreRefresh()
                precondition(model.preparation?.preparedPlanID == preparedID && model.appStoreRefreshState == .idle)
            }
            model.closeAppStore()
            precondition(!model.showingAppStore && model.source == source && model.selection == selection)
            try write("assisted_missing", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            model.reviewAppStore()
            precondition(model.appStorePresentation.missingCount == 3) // Retry publishes only new evidence.
        }
        // The same cancellation from Result retains navigation scope, not old status.
        model.closeAppStore()
        model.selectArea("workspace-folders", included: true)
        try write("assisted_missing", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
        precondition(model.state == .result)
        let completedExecutionID = model.executionResult!.operationID
        let resultSelection = model.selection
        model.reviewAppStore()
        try write("refresh-cancel", core.appendingPathComponent("mode"))
        model.refreshAppStore()
        for _ in 0..<200 {
            if runtime.currentPhase == "preparation" && runtime.latestResult != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(model.canCancelAppStoreRefresh && runtime.operation == .restorePrepare)
        model.cancelAppStoreRefresh(); await model.waitForCompletion()
        precondition(model.appStoreRefreshState == .cancelled && model.state == .review)
        precondition(model.executionResult == nil && model.appStorePresentation.items.isEmpty)
        precondition(model.source == source && model.selection == resultSelection && model.canPreview)
        // This action cannot cancel another read-only Prepare or any Execute.
        model.closeAppStore()
        model.selectArea("workspace-folders", included: false)
        try write("slow", core.appendingPathComponent("mode"))
        model.refreshPreview()
        for _ in 0..<200 {
            if runtime.currentPhase == "preparation" && runtime.isActive { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        model.cancelAppStoreRefresh()
        precondition(!runtime.stopping && !model.isRefreshingAppStore)
        model.cancel(); await model.waitForCompletion()
        try write("assisted_installed", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        let execute = CoreRequest(.restoreExecute(path: source.path, disabledGroups: [], includeSecure: false,
            preparedID: model.preparation!.preparedPlanID, selection: model.selection))
        model.reviewAppStore()
        runtime.start(execute, location: location)
        model.cancelAppStoreRefresh()
        precondition(runtime.operation == .restoreExecute && !runtime.stopping)
        await runtime.waitForCompletion()
        precondition(runtime.termination?.cancellationRequested == false)
        let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"))
            .split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        let executions = requests.filter { $0["operation"] as? String == "restore_execute" }
        precondition(executions.compactMap { $0["operation_id"] as? String } == [completedExecutionID, execute.operationID])
        precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("MUTATION_ATTEMPT").path))
        print("PASS: App Store Refresh cancellation, operation ownership, terminal evidence, completion race, selection/navigation and fresh retry")
    }
    @MainActor static func selectionAccordionRender(_ model: RestoreModel, runtime: CoreRuntime, name: String, expanded: Set<String>) throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)
        let selection = model.selection
        for width in [785, 985] {
            let content = VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 20) {
                    WorkspaceHeader(title: ProductTask.restore.title, subtitle: ProductTask.restore.subtitle, symbol: ProductTask.restore.symbol)
                    RestoreView(model: model, runtime: runtime, selectionExpansion: .constant(expanded), showsSelectionActions: false)
                }.padding(28).environment(\.workflowListViewport, true)
                Divider()
                RestoreSelectionActions(status: model.selectionSummary, canPreview: model.canPreview, preview: {}, reviewModel: model)
                    .modifier(WorkspaceFooterPadding())
            }.frame(width: CGFloat(width), height: 850).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 850), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; host.frame = window.contentView!.bounds
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            func scrolls(_ view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
            }
            let viewports = scrolls(host)
            precondition(viewports.count == 1, "Selection must have one scroll viewport")
            let scroll = viewports[0]
            let maximum = max(0, scroll.documentView!.bounds.height - scroll.documentVisibleRect.height)
            let offsets: [(String, CGFloat)] = expanded.isEmpty ? [("", 0)] : [("-top", 0), ("-middle", maximum / 2), ("-bottom", maximum)]
            for (suffix, offset) in offsets {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                scroll.reflectScrolledClipView(scroll.contentView)
                host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("RestoreSelection-\(name)\(suffix)-\(width).png"))
            }
            precondition(model.selection == selection && model.preparation == nil)
            window.close()
        }
    }

    @MainActor static func selectionAccordionChecks(_ model: RestoreModel, runtime: CoreRuntime, core: URL, source: URL) async throws {
        typealias Taxonomy = WorkspacePresentationTaxonomy
        func row(_ id: String, mode: String = "category", available: String = "available", captured: Bool = true,
                 present: Bool = true, items: [String] = [], reason: String? = nil) -> [String: Any] {
            ["domain": id, "label": CaptureCategory.title(for: id), "selection_mode": mode, "availability": available,
             "source_present": present, "capture_selected": captured, "reason": reason as Any? ?? NSNull(),
             "items": items.enumerated().map { ["item_id": "stable-\(id)-\($0.offset)", "label": $0.element] }]
        }
        func inspect(_ rows: [[String: Any]], legacy: Bool = false) async throws {
            let catalog = legacy ? rows.map { row -> [String: Any] in
                var row = row; row.removeValue(forKey: "source_present"); row.removeValue(forKey: "capture_selected"); return row
            } : rows
            let captured = rows.filter { $0["capture_selected"] as? Bool == true && $0["source_present"] as? Bool == true }
            let raw: [String: Any] = ["format_version": 1, "selected_categories": captured.filter { $0["selection_mode"] as? String == "category" }.map { $0["domain"]! },
                "selected_item_counts": Dictionary(uniqueKeysWithValues: captured.filter { $0["selection_mode"] as? String == "items" }.map { ($0["domain"] as! String, ($0["items"] as! [[String: String]]).count) }),
                "secure_component": false, "restore_selection": ["groups": [["id": "Inspected scope", "domains": rows.map { $0["domain"]! }]], "inventory": catalog]]
            try JSONSerialization.data(withJSONObject: raw).write(to: core.appendingPathComponent("inspection.json"))
            model.choose(source); await model.waitForCompletion()
            precondition(model.state == .review, model.failure ?? "Inspection failed")
        }
        func selected() -> Set<String> { Set(model.selection.categories).union(model.selection.items.keys) }
        func group(_ kind: Taxonomy.Group) -> CoreRestoreInspection.Group {
            RestoreSelectionPresentation.group(model.selectionAreas.filter { Taxonomy.group(for: $0.id) == kind && $0.id != "ssh-configuration" })
        }
        func requests() -> Data { try! Data(contentsOf: core.appendingPathComponent("requests.jsonl")) }
        let ordinary = [row("app-store", mode: "items", items: ["Xcode", "Pages"]),
            row("homebrew-casks", mode: "items", items: ["Firefox", "Visual Studio Code"]),
            row("homebrew-packages", mode: "items", items: ["git", "ripgrep"]),
            row("macos-finder"), row("macos-dock"),
            row("vscode-extensions", mode: "items", items: ["ms-python.python", "editorconfig.editorconfig"]), row("vscode-settings")]
        let advanced = [row("git-configuration"), row("git-repositories", mode: "items", items: ["Macseed", "Macseed worktree"]),
            row("workspace-folders", mode: "items", items: ["Projects"]), row("ssh-configuration"), row("shell-zsh"),
            row("vscode-workspaces", mode: "items", items: ["Development.code-workspace"])]
        let absent = [row("macos-windows", captured: false), row("macos-keyboard", present: false),
            row("macos-trackpad", captured: false, present: false)]
        let limitations = [row("macos-screenshots", available: "unsupported", reason: "unsupported"),
            row("future-domain", available: "unavailable", reason: "observation_error"),
            row("future-eligible")]
        try await inspect((ordinary + advanced + absent + limitations).reversed())
        let expected = Set((ordinary + advanced + limitations).map { $0["domain"] as! String })
        precondition(Set(model.selectionAreas.map(\.id)) == expected)
        precondition(selected() == Set(ordinary.map { $0["domain"] as! String }))
        precondition(!model.reviewCancellationNeedsConfirmation && model.canPreview)
        precondition(model.groupState(group(.advanced)) == .none && model.groupState(group(.vscode)) == .all)
        let ordered = RestoreSelectionPresentation.ordered(model.selectionAreas)
        let projections = CaptureHierarchy.project(ordered)
        precondition(projections.map(\.group) == [.applicationsTools, .macOSSettings, .vscode, .advanced, .otherFindings])
        precondition(projections[0].rows.map(\.id) == ["app-store", "homebrew-casks", "homebrew-packages"])
        precondition(projections[1].rows.map(\.id) == ["macos-finder", "macos-dock", "macos-screenshots"])
        precondition(projections[1].rows.allSatisfy { $0.items.isEmpty }, "Aggregate settings must not invent preference keys")
        precondition(projections[2].rows.map(\.id) == ["vscode-extensions", "vscode-settings"])
        precondition(projections[3].rows.map(\.id) == Taxonomy.Group.advanced.domains)
        precondition(Set(ordered.map(\.id)) == expected && ordered.count == expected.count)
        let beforeLocalActions = requests()
        let initial = model.selection
        model.selectGroup(.init(id: "Excluded", domains: absent.map { $0["domain"] as! String }), included: true)
        model.selectItem("homebrew-packages", item: "invented", included: true)
        model.selectArea("macos-screenshots", included: true)
        precondition(model.selection == initial)
        model.selectItem("vscode-extensions", item: "stable-vscode-extensions-0", included: false)
        precondition(model.groupState(group(.vscode)) == .mixed)
        precondition(model.selection.items["vscode-extensions"] == ["stable-vscode-extensions-1"])
        model.selectGroup(group(.vscode), included: true)
        precondition(model.selection == initial && model.selection.items["vscode-extensions"] == nil)
        model.selectGroup(group(.vscode), included: false)
        precondition(model.groupState(group(.vscode)) == .none && !selected().contains("vscode-extensions"))
        precondition(selected().contains("app-store") && !selected().contains("vscode-workspaces"))
        model.selectGroup(group(.vscode), included: true)
        model.selectArea("vscode-workspaces", included: true)
        precondition(model.groupState(group(.advanced)) == .mixed)
        precondition(selected().intersection(Taxonomy.Group.advanced.domains) == ["vscode-workspaces"], "Never infer descriptor dependencies")
        model.selectItem("git-repositories", item: "stable-git-repositories-1", included: true)
        precondition(model.selectedItems["git-repositories"] == ["stable-git-repositories-1"], "Never select base/parent worktrees implicitly")
        precondition(!selected().contains("workspace-folders"))
        model.selectGroup(group(.advanced), included: true)
        precondition(model.groupState(group(.advanced)) == .all && selected().isSuperset(of: initial.categories))
        precondition(!selected().contains("ssh-configuration") && !model.includeSecure,
                     "Advanced selects neither SSH profiles nor keys")
        precondition(!selected().contains("future-eligible"))
        model.selectGroup(group(.advanced), included: false)
        precondition(model.selection == initial && !model.reviewCancellationNeedsConfirmation)
        precondition(requests() == beforeLocalActions, "Selection and masters must not call Core")
        let ordinaryIDs = RestoreSelectionPresentation.disclosureIDs(ordered, advanced: false)
        let advancedIDs = RestoreSelectionPresentation.disclosureIDs(ordered, advanced: true)
        precondition(ordinaryIDs.isDisjoint(with: advancedIDs) && !advancedIDs.contains(CaptureHierarchy.secureTransferID))
        var expansion = CaptureHierarchy.toggled([], ids: advancedIDs)
        expansion = CaptureHierarchy.toggled(expansion, ids: ordinaryIDs)
        expansion = CaptureHierarchy.toggled(expansion, ids: ordinaryIDs)
        precondition(expansion == advancedIDs && model.selection == initial && requests() == beforeLocalActions)
        model.selectItem("homebrew-packages", item: "stable-homebrew-packages-0", included: false)
        model.selectArea("vscode-workspaces", included: true)
        let explicit = model.selection
        model.requestReviewCancellation(); precondition(model.reviewCancelConfirmation)
        model.keepReviewSelection(); precondition(model.selection == explicit)
        try write("workspace_dependency_missing", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .failed && model.technicalReason == "workspace_dependency_missing")
        model.back(); precondition(model.selection == explicit && model.preparation == nil)
        model.selectArea("vscode-workspaces", included: false)
        model.selectArea("workspace-folders", included: true)
        let draft = model.selection
        try write("clean", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.selection == draft)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.selection == draft)
        model.back(); precondition(model.state == .review && model.selection == draft && model.preparation == nil && model.preview == nil)
        model.selectArea("app-store", included: false)
        precondition(model.preparation == nil && model.reviewCancellationNeedsConfirmation)
        model.requestReviewCancellation(); model.confirmReviewCancellation(); precondition(model.state == .choose)
        // Capture-like inventory is never reconstructed for a sparse or legacy Bundle.
        try await inspect([advanced[2]] + absent)
        precondition(model.selectionAreas.map(\.id) == ["workspace-folders"] && !model.canPreview && selected().isEmpty)
        precondition(CaptureHierarchy.project(model.selectionAreas).map(\.group) == [.advanced])
        precondition(RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: false).isEmpty)
        let beforeEmptyPreview = requests(); model.refreshPreview()
        precondition(requests() == beforeEmptyPreview && model.state == .review)
        model.selectArea("workspace-folders", included: true); precondition(model.canPreview)
        try await inspect([ordinary[6]] + absent, legacy: true)
        precondition(model.selectionAreas.map(\.id) == ["vscode-settings"] && model.selection.categories == ["vscode-settings"])
        precondition(RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true).isEmpty)
        try await inspect([limitations[0], limitations[1]])
        precondition(model.selectionAreas.count == 2 && !model.canPreview && selected().isEmpty)
        precondition(!model.reviewCancellationNeedsConfirmation)
        model.requestReviewCancellation(); precondition(model.state == .choose)
        try await inspect(ordinary + advanced)
        precondition(model.selection == initial && !model.reviewCancellationNeedsConfirmation, "New inspection alone reapplies defaults")
        try selectionAccordionRender(model, runtime: runtime, name: "collapsed", expanded: [])
        let all = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: false)
            .union(RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true))
        try selectionAccordionRender(model, runtime: runtime, name: "expanded", expanded: all)
        let calls = try String(contentsOf: core.appendingPathComponent("requests.jsonl")).split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
        }
        precondition(calls.allSatisfy { ["capabilities", "bundle_inspect", "restore_prepare"].contains($0["operation"] as! String) })
        print("PASS: Restore accordion Bundle ceiling, sparse/legacy/Advanced-only scope, defaults, tri-state masters, stable subsets, explicit dependencies, cancellation and Back/Refresh preservation; no Execute")
    }

    @MainActor static func secureDestinationUIChecks(_ model: RestoreModel, runtime: CoreRuntime, core: URL, source: URL,
                                                    python: URL, repository: URL) async throws {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        let fm = FileManager.default, secureID = CoreRestorePreparation.secureDomain
        let output = DesktopTestArtifacts.directory.appendingPathComponent("SecureDestinationsUI")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        func json(_ value: Any, _ name: String) throws {
            try JSONSerialization.data(withJSONObject: value).write(to: core.appendingPathComponent(name))
        }
        // Execute only the new public presentation projection, without Core workflows.
        let projection = Process()
        projection.executableURL = python
        projection.arguments = ["-B", "-c", """
        import ast,os,sys
        from pathlib import Path
        sys.path.insert(0,str(Path(sys.argv[1]).parents[2]/'migration'))
        import restore_destinations
        tree=ast.parse(open(sys.argv[1]).read())
        prepare=next(node for node in tree.body if isinstance(node,ast.FunctionDef) and node.name=='prepared_restore')
        blocks=[node for node in prepare.body if isinstance(node,ast.With) for node in node.body
                if isinstance(node,ast.If) and any(isinstance(item,ast.Constant) and item.value=='secure_destination_scope' for item in ast.walk(node))]
        assert len(blocks)==1
        code=compile(ast.Module(body=blocks,type_ignores=[]),'<destination presentation>','exec')
        ssh=os.path.join(os.environ['HOME'],'.ssh')
        for directories,expected in [(None,'default'),([None,None],'default'),([ssh],'default'),(['/fixture/one'],'custom'),(['/fixture/one','/fixture/two'],'custom'),([None,'/fixture/one'],'mixed'),([ssh,'/fixture/one'],'mixed')]:
            values=dict(os=os,restore_destinations=restore_destinations,include_secure=True,destinations=None if directories is None else dict(version=1,items=[dict(directory=p) for p in directories]),summary={})
            exec(code,values); assert values['summary']==dict(secure_destination_scope=expected)
        values=dict(os=os,include_secure=False,destinations=None,summary={});exec(code,values);assert values['summary']=={}
        print('PASS: production prepared destination projection: default/custom/mixed, explicit default, off; no private fields')
        """, repository.appendingPathComponent("modules/core/application-interface/core.py").path]
        projection.environment = ["HOME": core.deletingLastPathComponent().path, "PATH": "/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"]
        try projection.run(); projection.waitUntilExit(); precondition(projection.terminationStatus == 0)
        try write("secure-ui", core.appendingPathComponent("mode"))
        try write(repository.appendingPathComponent("modules/migration").path, core.appendingPathComponent("migration-path"))
        let names = ["id_work_" + String(repeating: "long_identity_", count: 5), "id_personal"]
        let ids = [String(repeating: "1", count: 64), String(repeating: "2", count: 64)]
        let identities: [[String: Any]] = zip(ids, names).enumerated().map { index, pair in
            ["identity_id": pair.0, "name": pair.1, "key_type": "ssh-ed25519",
             "fingerprint": "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        }
        try json(["version": 1, "bundle_id": String(repeating: "b", count: 64), "items": identities], "identities.json")
        try json(["format_version": 1, "selected_categories": ["ssh-configuration"], "selected_item_counts": ["homebrew-packages": 2], "secure_component": true,
                  "restore_selection": ["groups": [["id": "Homebrew", "domains": ["homebrew-packages"]], ["id": "SSH Configuration", "domains": ["ssh-configuration"]]],
                    "inventory": [["domain": "homebrew-packages", "label": "Homebrew Packages", "selection_mode": "items", "availability": "available",
                                   "source_present": true, "capture_selected": true, "items": [["item_id": "git", "label": "git"], ["item_id": "jq", "label": "jq"]]],
                                  ["domain": "ssh-configuration", "label": "SSH Configuration", "selection_mode": "category", "availability": "available",
                                   "source_present": true, "capture_selected": true, "items": []]]]], "inspection.json")
        try json(["prepared_plan_id": String(repeating: "a", count: 64), "plan_diagnostics": ["bundle": String(repeating: "b", count: 64)],
                  "selection": ["categories": [], "items": [:]], "selected_groups": [], "selected_categories": [], "selected_item_counts": [:],
                  "include_secure": true, "secure_restore_status": "selected_pending",
                  "plan": [["domain": secureID, "item_id": CoreRestorePreparation.secureItem, "action": "validate_and_import", "disposition": "pending_unlock", "reason": "secure_unlock_required"]],
                  "readiness": ["ready": true, "ready_scope": "environment", "conditions": [["domain": secureID, "code": "secure_bridge_required", "status": "external_action_required", "scope": "execution_launch"]], "reentry": "restore_prepare"],
                  "has_planned_changes": true, "has_executable_changes": true, "warning_count": 0, "error_count": 0], "secure-plan.json")
        func complete() async {
            let deadline = Date().addingTimeInterval(15)
            while model.busy || runtime.isActive {
                precondition(Date() < deadline)
                if let challenge = runtime.secureChallenge {
                    precondition(challenge.kind == .bundleUnlock)
                    runtime.respond(to: challenge, with: .secret(Data("presentation-fixture".utf8)))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await model.waitForCompletion()
        }
        func descendants<T: NSView>(_ view: NSView, _: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, T.self) }
        }
        func click(_ host: NSView, _ window: NSWindow, _ point: NSPoint) {
            let location = host.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
        }
        func settle(_ view: NSView) async {
            try? await Task.sleep(for: .milliseconds(80)); view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        }
        func render<V: View>(_ content: V, name: String, width: CGFloat = 785, height: CGFloat = 560) async throws {
            for dark in [false, true] {
                let host = NSHostingView(rootView: content.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = host; host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.makeKeyAndOrderFront(nil); await settle(host)
                if name == "customize-partial" {
                    let checkboxes = descendants(host, NSButton.self).filter { $0.accessibilityLabel()?.hasPrefix("Select id_") == true }
                    precondition(checkboxes.count == 2 && checkboxes.allSatisfy { $0.frame.width <= 22 })
                    let checkbox = checkboxes.first { $0.accessibilityLabel() == "Select id_personal" }!
                    for selected in [true, false] {
                        precondition(NSApp.sendAction(checkbox.action!, to: checkbox.target, from: checkbox)); await settle(host)
                        precondition(model.selectedIdentityIDs.contains(ids[1]) == selected)
                    }
                    precondition(model.selectedIdentityIDs == [ids[0]])
                }
                precondition(host.fittingSize.width <= width + 1)
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + (dark ? "-dark.png" : "-light.png")))
                if name.hasPrefix("customize-") || name.hasPrefix("selection-") {
                    // SwiftUI exposes no in-process AX children on this SDK. Check
                    // rendered actions with local Vision instead of assuming NSButton.
                    let recognition = VNRecognizeTextRequest()
                    recognition.recognitionLevel = .accurate; recognition.usesLanguageCorrection = false
                    try VNImageRequestHandler(cgImage: bitmap.cgImage!).perform([recognition])
                    let renderedText = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                    func bounds(_ text: String) throws -> CGRect {
                        let matches = (recognition.results ?? []).compactMap { $0.topCandidates(1).first }
                            .filter { $0.string.contains(text) }
                        precondition(matches.count == 1, "Expected one visible \(text): \(renderedText)")
                        return try matches[0].boundingBox(for: matches[0].string.range(of: text)!)!.boundingBox
                    }
                    if name == "selection-collapsed" {
                        precondition(!renderedText.contains("Customize") && !renderedText.contains("keys selected")
                                     && !renderedText.contains("Encrypted SSH keys"), "Collapsed Secure Transfer must retain only its header")
                    } else if name.hasPrefix("selection-expanded") {
                        let explanation = try bounds("Encrypted SSH keys"), customize = try bounds("Customize")
                        let summary = try bounds(model.includeSecure ? model.identitySelectionSummary! : "Off")
                        let category = try bounds("SSH Keys")
                        precondition(explanation.minY > customize.maxY && abs(customize.minX - explanation.minX) < 0.03
                                     && abs(category.midY - summary.midY) < 0.012 && summary.minX > category.maxX,
                                     "Status/count stays in the category header; Customize follows the explanation")
                    } else {
                        let explanation = try bounds("Choose keys and restore locations.")
                        let action = try bounds(model.allIdentitiesSelected ? "Deselect All" : "Select All")
                        let count = try bounds(model.identitySelectionSummary!)
                        precondition(explanation.minY > action.maxY && abs(explanation.minX - action.minX) < 0.03
                                     && count.minX > action.maxX && abs(count.midY - action.midY) < 0.012,
                                     "Bulk action must be below the explanation, leading the accurate count on one row")
                        let actions = (recognition.results ?? []).filter { $0.topCandidates(1).first?.string.hasPrefix("Choose Folder") == true }
                        precondition(actions.count == 2, "Both folder actions must remain visible")
                        let frames = actions.map(\.boundingBox)
                        precondition(abs(frames[0].minX - frames[1].minX) < 0.004
                                     && frames.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).contains($0) && $0.width > 0 })
                        // Vision can merge checkbox glyphs into a name's bounds.
                        // Measure labels in the area after the native checkbox rail.
                        let nameStart = descendants(host, NSButton.self)
                            .filter { $0.accessibilityLabel()?.hasPrefix("Select id_") == true }
                            .map { $0.convert($0.bounds, to: host).maxX }.max()! / width
                        recognition.regionOfInterest = CGRect(x: nameStart, y: 0, width: 1 - nameStart, height: 1)
                        try VNImageRequestHandler(cgImage: bitmap.cgImage!).perform([recognition])
                        let names = (recognition.results ?? []).filter { $0.topCandidates(1).first?.string.hasPrefix("id_") == true }
                        precondition(names.count == 2 && names.allSatisfy { $0.boundingBox.minX < 0.05 }
                                     && abs(names[0].boundingBox.minX - names[1].boundingBox.minX) < 0.004,
                                     "Identity names must align beside compact checkboxes")
                        let viewSource = try String(contentsOf: repository.appendingPathComponent("desktop/Macseed/Sources/RestoreView.swift"))
                        precondition(viewSource.contains(".accessibilityValue(model.destinationDirectories[identity.id] ?? \"~/.ssh\")")
                                     && viewSource.contains(".truncationMode(.middle).textSelection(.enabled)"), "Full path binding and text selection must survive truncation")
                    }
                }
                window.close()
            }
        }
        model.choose(source); await model.waitForCompletion()
        precondition(model.state == .review && !model.includeSecure && model.canCustomizeDestinations)
        model.selectAllIdentities(true)
        precondition(model.selectedIdentityIDs.isEmpty && !model.includeSecure, "Bulk selection requires authenticated Customize metadata")
        for area in model.eligibleAreas { model.selectArea(area.id, included: true) }
        precondition(model.bulkState == .all && model.selectionSummary == "Some items excluded",
                     "Available but Off Secure Transfer must not claim Everything selected")
        model.selectSecureTransfer(true)
        precondition(model.selectionSummary == "Everything selected", "Default opt-in still selects the whole package")
        model.selectSecureTransfer(false)
        let expansion = SecureExpansion()
        expansion.ids = [CaptureHierarchy.sshID]
        let selectionHost = NSHostingView(rootView: SecureSelectionHost(expansion: expansion, model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 785, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = selectionHost; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        await settle(selectionHost)
        func secureCheckbox() -> NSButton {
            descendants(selectionHost, NSButton.self).first { $0.accessibilityLabel() == "Select SSH Keys" }!
        }
        func disclose() async {
            expansion.ids.insert(CaptureHierarchy.sshID); await settle(selectionHost)
            let checkbox = secureCheckbox(), frame = checkbox.convert(checkbox.bounds, to: selectionHost)
            click(selectionHost, window, NSPoint(x: selectionHost.bounds.width - 38, y: frame.midY)); await settle(selectionHost)
        }
        precondition(expansion.ids == [CaptureHierarchy.sshID])
        for _ in 0..<2 {
            let box = secureCheckbox(); precondition(NSApp.sendAction(box.action!, to: box.target, from: box)); await settle(selectionHost)
            precondition(expansion.ids == [CaptureHierarchy.sshID])
        }
        try await render(SecureRestoreHost(expansion: expansion, model: model, runtime: runtime), name: "selection-collapsed")
        model.customizeDestinations(); await complete()
        precondition(model.showingDestinations && !model.includeSecure)
        precondition(model.secureIdentitySelectionSupported && model.selectedIdentityIDs.isEmpty)
        model.selectIdentity(ids[0], included: true)
        precondition(model.identitySelectionSummary == "1 of 2 keys selected" && !model.includeSecure)
        let path = "/private/tmp/ssh-ui-fixture/" + String(repeating: "long-folder-name/", count: 8) + "keys"
        model.setDestination(path, for: ids[0])
        let remembered = model.destinationDirectories
        model.selectAllIdentities(true)
        precondition(model.allIdentitiesSelected && !model.includeSecure && model.destinationDirectories == remembered)
        precondition(model.selectionSummary == "Some items excluded")
        model.selectSecureTransfer(true)
        precondition(model.selectionSummary == "Everything selected")
        model.selectIdentity(ids[1], included: false)
        precondition(!model.allIdentitiesSelected && model.selectionSummary == "Some items excluded")
        model.selectAllIdentities(true)
        precondition(model.includeSecure && model.selectionSummary == "Everything selected")
        model.selectAllIdentities(false)
        precondition(model.selectedIdentityIDs.isEmpty && !model.includeSecure && model.canPreview
                     && model.preparation == nil && model.preview == nil && !model.canRebuild
                     && model.destinationDirectories == remembered, "Deselect All preserves mappings and ordinary Preview eligibility")
        model.selectAllIdentities(true)
        precondition(model.allIdentitiesSelected && !model.includeSecure && model.destinationDirectories == remembered,
                     "Select All restores keys without enabling Secure Transfer")
        try await render(RestoreDestinationsView(model: model), name: "customize-all", width: 620, height: 440)
        model.selectIdentity(ids[1], included: false)
        try await render(RestoreDestinationsView(model: model), name: "customize-partial", width: 620, height: 440)
        model.dismissDestinations()
        let directories = model.destinationDirectories
        await disclose()
        precondition(expansion.ids == [CaptureHierarchy.sshID, CaptureHierarchy.secureTransferID] && !model.includeSecure && model.destinationDirectories == directories)
        // Inline and Customize controls share the authenticated subset. Editing
        // it while transfer is off does not silently enable the parent consent.
        let inlineIdentity = descendants(selectionHost, NSButton.self).first { $0.accessibilityLabel() == model.destinationInventory!.items[1].name }!
        precondition(!model.showingDestinations && inlineIdentity.state == .off)
        precondition(NSApp.sendAction(inlineIdentity.action!, to: inlineIdentity.target, from: inlineIdentity)); await settle(selectionHost)
        precondition(model.selectedIdentityIDs == Set(ids) && !model.includeSecure && model.preparation == nil && model.preview == nil)
        precondition(NSApp.sendAction(inlineIdentity.action!, to: inlineIdentity.target, from: inlineIdentity)); await settle(selectionHost)
        precondition(model.selectedIdentityIDs == [ids[0]] && model.destinationDirectories == directories)
        for _ in 0..<2 {
            let box = secureCheckbox(); precondition(NSApp.sendAction(box.action!, to: box.target, from: box)); await settle(selectionHost)
            precondition(expansion.ids == [CaptureHierarchy.sshID, CaptureHierarchy.secureTransferID] && model.destinationDirectories == directories)
        }
        try await render(SecureRestoreHost(expansion: expansion, model: model, runtime: runtime), name: "selection-expanded")
        let all = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true, secureAvailable: true)
        precondition(all.contains(CaptureHierarchy.secureTransferID))
        expansion.ids = [CaptureHierarchy.sshID]; await settle(selectionHost)
        precondition(!WorkflowExpansion.allExpanded(expansion.ids, available: all))
        let expandHost = NSHostingView(rootView: SecureExpandHost(expansion: expansion, ids: all))
        let expandWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 36), styleMask: [.borderless], backing: .buffered, defer: false)
        expandWindow.isReleasedWhenClosed = false; expandWindow.contentView = expandHost; expandWindow.makeKeyAndOrderFront(nil)
        await settle(expandHost)
        for index in 0..<2 {
            click(expandHost, expandWindow, NSPoint(x: 60, y: 18)); await settle(expandHost); await settle(selectionHost)
            precondition(WorkflowExpansion.allExpanded(expansion.ids, available: all) == (index == 0))
            precondition(model.destinationDirectories == directories && !model.includeSecure)
        }
        expandWindow.close()
        precondition(!WorkflowExpansion.allExpanded(expansion.ids, available: all))
        model.selectSecureTransfer(true)
        for area in model.eligibleAreas { model.selectArea(area.id, included: false) }
        for (scope, text) in [("default", "Selected keys will be restored to ~/.ssh."), ("custom", "Selected keys will be restored to selected locations."), ("mixed", "Selected keys will use default and custom locations.")] {
            try write(scope, core.appendingPathComponent("reported-scope"))
            model.refreshPreview(); await complete()
            precondition(model.state == .preview && model.canRebuild, model.technicalReason ?? "Preview fixture failed")
            let plan = model.preparation!, preview = model.preview!
            let tasks = RestoreTaskPresentation(preview: preview, plan: plan)
            let message = tasks.domains.first { $0.id == secureID }!.items[0].item.action
            precondition(message == text + " Existing keys won't be overwritten." + (scope == "default" ? "" : "\nSSH configuration may need updating."))
            precondition(!message.contains(path) && (scope == "default" || !message.contains("~/.ssh")))
            await disclose()
            precondition(model.preparation?.preparedPlanID == plan.preparedPlanID && model.preview?.summary == preview.summary && model.destinationDirectories == directories)
            if scope == "custom" {
                try await render(RestoreView(model: model, runtime: runtime, categoryExpansion: .constant(true)).padding(20), name: "preview-custom", height: 650)
            }
        }
        // The same mixed UI mapping above deliberately received all three Core scopes.
        // Display follows prepared evidence, never the current session dictionary.
        model.setDestination(nil, for: ids[0])
        precondition(model.preparation != nil && model.destinationDirectories == directories, "Preview is not editable")
        model.selectIdentity(ids[0], included: false)
        precondition(model.preparation != nil && model.selectedIdentityIDs == [ids[0]], "Preview selection is not editable")
        model.selectAllIdentities(true)
        precondition(model.preparation != nil && model.selectedIdentityIDs == [ids[0]], "Bulk selection is unavailable in Preview")
        model.back(); model.customizeDestinations(); await complete()
        model.selectAllIdentities(false)
        precondition(!model.includeSecure && !model.canPreview && !model.canRebuild && model.preparation == nil && model.preview == nil)
        precondition(model.selectionSummary == "Nothing selected")
        precondition(model.identitySelectionSummary == "0 of 2 keys selected" && model.privateDestinations == nil)
        precondition(model.destinationSummary == nil, "Zero selection must not claim a restore destination")
        model.setDestination(nil, for: ids[0])
        precondition(model.destinationDirectories == directories, "Excluded destination controls are inactive")
        let ordinary = model.eligibleAreas.first!.id
        model.selectArea(ordinary, included: true); precondition(model.canPreview)
        model.selectArea(ordinary, included: false)
        model.selectIdentity(ids[1], included: true)
        precondition(!model.includeSecure && !model.canPreview, "Customize must not silently enable transfer")
        model.selectSecureTransfer(true)
        precondition(model.selectedIdentityIDs == [ids[1]] && model.canPreview && model.privateDestinations?.version == 2)
        precondition(model.privateDestinations?.items.first { $0.identityID == ids[0] }?.directory == nil)
        model.selectIdentity(ids[1], included: false)
        model.selectSecureTransfer(true)
        precondition(model.selectedIdentityIDs == Set(ids) && model.includeSecure, "Parent selection restores an empty subset explicitly")
        model.dismissDestinations()
        model.back(); model.customizeDestinations(); await complete(); model.setDestination(nil, for: ids[0])
        precondition(model.destinationDirectories.isEmpty && model.privateDestinations?.version == 2
                     && model.privateDestinations?.items.allSatisfy { $0.selected == true && $0.directory == nil } == true
                     && model.preparation == nil && model.preview == nil)
        model.dismissDestinations()
        let bound = model.privateDestinations!
        try json(["version": 1, "bundle_id": String(repeating: "d", count: 64), "items": identities], "identities.json")
        model.customizeDestinations(); await complete()
        precondition(!model.showingDestinations && model.destinationMessage != nil && model.privateDestinations == bound,
                     "A changed Bundle must not discard authenticated selection and fall back to the whole package")
        var ordinaryInspection = try JSONSerialization.jsonObject(with: Data(contentsOf: core.appendingPathComponent("inspection.json"))) as! [String: Any]
        ordinaryInspection["secure_component"] = false
        try json(ordinaryInspection, "inspection.json")
        model.choose(source); await model.waitForCompletion()
        for area in model.eligibleAreas { model.selectArea(area.id, included: true) }
        precondition(model.selectionSummary == "Everything selected", "Ordinary-only bundles keep their complete-selection summary")
        precondition(!fm.fileExists(atPath: core.appendingPathComponent("MUTATION_ATTEMPT").path))
        print("PASS: Select All/Deselect All preserves destinations and parent opt-in; zero-selection and Preview guards; truthful footer for absent/off/all/partial Secure Transfer")
        print("PASS: native subset selection, zero-selection/parent recovery, independent checkbox/chevron, shared Expand All scope, mapping persistence, prepared destination copy and stale Preview invalidation")
        print("PASS: Light/Dark Selection, Customize (long name/path and aligned folder actions), and custom Preview fixtures; no importer or Execute")
    }

    @MainActor static func developerSelectionChecks(core: URL, source: URL, repo: URL, python: URL, root: URL) async throws {
        let names = ["inspection.json", "mode", "identities.json", "migration-path", "requests.jsonl"]
        let previous = names.map { try? Data(contentsOf: core.appendingPathComponent($0)) }
        defer {
            for (name, data) in zip(names, previous) {
                if let data { try? data.write(to: core.appendingPathComponent(name)) }
                else { try? FileManager.default.removeItem(at: core.appendingPathComponent(name)) }
            }
        }
        func json(_ value: Any, _ name: String) throws { try JSONSerialization.data(withJSONObject: value).write(to: core.appendingPathComponent(name)) }
        let domains = DeveloperSelectionGroup.allCases.flatMap(\.domains).filter { $0 != CaptureHierarchy.secureTransferID }
        let rows: [[String: Any]] = domains.map { domain in
            if domain == "git-configuration" {
                return ["domain": domain, "label": "Git Configuration", "selection_mode": "items",
                        "availability": "available", "source_present": true, "capture_selected": true,
                        "items": [["item_id": "personal", "label": "Personal Identity"],
                                  ["item_id": "work", "label": "Work Identity"],
                                  ["item_id": "studio", "label": "Identity: Studio"],
                                  ["item_id": "alias", "label": "Alias: Équipe Paris"],
                                  ["item_id": "helpers", "label": "Credential Helpers"]]]
            }
            let itemMode = ["ssh-configuration", "git-repositories", "workspace-folders", "vscode-workspaces"].contains(domain)
            return ["domain": domain, "label": CaptureCategory.title(for: domain), "selection_mode": itemMode ? "items" : "category",
                    "availability": "available", "source_present": true, "capture_selected": true,
                    "items": itemMode ? [["item_id": "fixture-" + domain, "label": domain == "ssh-configuration" ? "development" : "Development"]] : []]
        }
        var inspection: [String: Any] = ["format_version": 1, "required_features": ["git-configuration": 4], "selected_categories": domains, "selected_item_counts": [:], "secure_component": true,
            "restore_selection": ["groups": [["id": "Developer", "domains": domains]], "inventory": rows]]
        try json(inspection, "inspection.json"); try write("secure-ui", core.appendingPathComponent("mode"))
        try write(repo.appendingPathComponent("modules/migration").path, core.appendingPathComponent("migration-path"))
        let ids = [String(repeating: "1", count: 64), String(repeating: "2", count: 64)]
        let identities: [[String: Any]] = ids.enumerated().map { index, id in
            ["identity_id": id, "name": index == 0 ? "personal_key" : "work_key", "key_type": "ssh-ed25519",
             "fingerprint": "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        }
        try json(["version": 1, "bundle_id": String(repeating: "b", count: 64), "items": identities], "identities.json")
        let runtime = CoreRuntime(operationLogs: nil)
        let model = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
        model.choose(source); await model.waitForCompletion()
        precondition(model.state == .review && !model.includeSecure && model.destinationInventory == nil)
        let initial = model.selection
        let calls = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
        for group in DeveloperSelectionGroup.allCases {
            precondition(model.developerGroupState(group) == .none)
            model.selectDeveloperGroup(group, included: true)
            precondition(model.developerGroupState(group) == .all)
            if group == .ssh { precondition(model.includeSecure && model.destinationInventory == nil && model.privateDestinations == nil) }
            model.selectDeveloperGroup(group, included: false)
            precondition(model.selection == initial && !model.includeSecure)
        }
        model.selectArea("git-configuration", included: true)
        precondition(model.selection.categories.contains("git-configuration"))
        precondition(Set(model.canonicalSelection.items["git-configuration"] ?? []) == ["personal", "work", "studio", "alias", "helpers"])
        model.selectItem("git-configuration", item: "personal", included: false)
        precondition(Set(model.selection.items["git-configuration"] ?? []) == ["work", "studio", "alias", "helpers"] && model.developerGroupState(.git) == .mixed)
        model.selectArea("git-configuration", included: false)
        precondition(model.selection == initial && !model.includeSecure)
        let afterSelection = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
        precondition(afterSelection == calls, "Checkboxes never authenticate, prepare or import")
        model.toggleAll(); model.toggleAll(); precondition(!model.includeSecure)
        model.customizeDestinations()
        let deadline = Date().addingTimeInterval(15)
        while model.busy || runtime.isActive {
            precondition(Date() < deadline)
            if let challenge = runtime.secureChallenge {
                precondition(challenge.kind == .bundleUnlock)
                runtime.respond(to: challenge, with: .secret(Data("static-ui-fixture".utf8)))
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        await model.waitForCompletion()
        precondition(model.destinationInventory != nil && model.selectedIdentityIDs.isEmpty && !model.includeSecure,
                     "Explicit Customize authentication alone cannot create consent")
        model.selectIdentity(ids[0], included: true)
        model.setDestination("/fixture/custom-keys", for: ids[0])
        model.selectIdentity(ids[0], included: false)
        model.dismissDestinations()
        let expanded = RestoreSelectionPresentation.disclosureIDs(model.selectionAreas, advanced: true, secureAvailable: true)
        precondition(Set(DeveloperSelectionGroup.allCases.map(\.id)).isSubset(of: expanded))
        func snapshot(_ name: String, expansion: Set<String>) async throws {
            guard !CommandLine.arguments.contains("--no-renders") else { return }
            _ = NSApplication.shared; NSApp.appearance = NSAppearance(named: .aqua)
            let view = VStack(alignment: .leading, spacing: 16) {
                WorkspaceHeader(title: "Rebuild", subtitle: "Choose what to rebuild", symbol: ProductTask.restore.symbol)
                RestoreSelectionContent(model: model, expansion: .constant(expansion))
            }.padding(24).frame(width: 1040).background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.light)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            func boxes(_ node: NSView) -> [NSButton] { (node as? NSButton).map { [$0] } ?? node.subviews.flatMap(boxes) }
            let masters = boxes(host).filter { ["Select Git", "Select SSH", "Select Workspace", "Select Shell"].contains($0.accessibilityLabel() ?? "") }
            precondition(masters.count == 4 && masters.allSatisfy(\.isEnabled))
            let x = masters.map { $0.convert($0.bounds, to: host).minX }
            precondition(x.max()! - x.min()! < 1)
            let output = DesktopTestArtifacts.directory.appendingPathComponent("DeveloperSelection")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        try await snapshot("rebuild-collapsed-light", expansion: [])
        try await snapshot("rebuild-expanded-light", expansion: expanded)
        model.selectIdentity(ids[0], included: true)
        precondition(!model.includeSecure)
        model.selectDeveloperGroup(.ssh, included: true)
        precondition(model.includeSecure && model.selectedIdentityIDs == [ids[0]] && model.developerGroupState(.ssh) == .mixed)
        let destinations = model.privateDestinations
        try await snapshot("rebuild-ssh-partial-light", expansion: expanded)
        model.selectDeveloperGroup(.ssh, included: false); model.selectDeveloperGroup(.ssh, included: true)
        precondition(model.selectedIdentityIDs == [ids[0]] && model.privateDestinations == destinations)
        model.selectIdentity(ids[1], included: true)
        precondition(model.developerGroupState(.ssh) == .all)
        try await snapshot("rebuild-ssh-full-light", expansion: expanded)
        precondition(model.preparation == nil && model.preview == nil)
        inspection.removeValue(forKey: "required_features")
        inspection["secure_component"] = false
        inspection["restore_selection"] = ["groups": [["id": "Shell", "domains": ["shell-zsh"]]], "inventory": [
            ["domain": "shell-zsh", "label": "Shell", "selection_mode": "category", "availability": "unsupported",
             "source_present": true, "capture_selected": true, "reason": "source_excluded", "items": []] as [String: Any]]]
        try json(inspection, "inspection.json")
        model.choose(source); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true); model.selectDeveloperGroup(.ssh, included: true)
        precondition(!model.developerGroupAvailable(.shell) && !model.developerGroupAvailable(.ssh) && !model.includeSecure)
        precondition(model.selection.categories.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("MUTATION_ATTEMPT").path))
        print("PASS: Rebuild developer siblings, aggregate states, explicit whole-package opt-in, unlock without consent, protected subset/custom destination preservation and unavailable categories")
    }

    @MainActor static func completionContracts() throws {
        _ = NSApplication.shared
        func inspection(_ version: Int, _ group: ShellSettingGroup?, marker: Bool? = nil, feature: Int? = nil,
                        captureOnly: Bool = false, integration: String? = nil, starship: Int? = nil, tools: Int? = nil,
                        sibling: ShellSettingGroup? = nil, placement: Int? = nil, duplicate: Bool = false) -> CoreRestoreInspection {
            let id = (integration ?? (group == nil ? "shell-initializer:" : "shell-setting:")) + String(repeating: "a", count: 64)
            let item = CoreRestoreInspection.Item(itemID: id, label: "Saved setting", environment:
                .init(explanation: "Saved declaration", context: "Interactive", origin: ".zshrc", homebrewEnvironment: marker,
                      settingGroup: group, captureOnly: captureOnly))
            var items = [item]
            if duplicate, let integration {
                items.append(.init(itemID: integration + String(repeating: "d", count: 64),
                    label: "Second initializer", environment: item.environment))
            }
            if let sibling {
                items.append(.init(itemID: "shell-setting:" + String(repeating: "c", count: 64), label: "Saved setting",
                    environment: .init(explanation: "Saved declaration", context: "Interactive", origin: ".zshrc", settingGroup: sibling, captureOnly: false)))
            }
            let area = CoreRestoreInspection.Area(domain: "shell-zsh", label: "Shell", selectionMode: "items",
                availability: "available", reason: nil, items: items)
            var required = ["shell-state": version]
            required["shell-integration-placement"] = placement
            required["shell-integrations"] = tools
            required["starship"] = starship
            required["homebrew-environment"] = feature
            return CoreRestoreInspection(requiredFeatures: required,
                shellFunctionalCounts: CoreCaptureCounts.shell(items: Set(items.map(\.id)), scripts: []), restoreSupported: true,
                formatVersion: 1, selectedCategories: [], selectedItemCounts: ["shell-zsh": items.count], secureComponent: false,
                restoreSelection: .init(groups: [.init(id: "Shell", domains: ["shell-zsh"])], inventory: [area]))
        }
        try inspection(4, .completion).validate()
        try inspection(3, .options).validate()
        let declarative = inspection(2, nil, marker: true, feature: 1)
        try declarative.validate()
        try inspection(2, nil).validate()
        for invalid in [inspection(3, .completion), inspection(4, .options), inspection(99, .completion),
                        inspection(2, nil, feature: 1), inspection(2, nil, marker: true),
                        inspection(2, nil, marker: false), inspection(2, nil, marker: true, feature: 99),
                        inspection(4, .completion, marker: true, feature: 1),
                        inspection(2, nil, marker: true, feature: 1, captureOnly: true)] {
            do { try invalid.validate(); preconditionFailure("Unbound Shell feature admitted") }
            catch CoreRuntimeError.malformedEvent {}
        }
        let oldFeatures: [String: CoreJSON] = [
            "shell_environment_capture": .object(["version": .integer(2), "restore_supported": .bool(true), "explicit_plaintext": .bool(true)]),
            "shell_settings": .object(["version": .integer(1), "restore_supported": .bool(true), "required_feature": .object(["shell-state": .integer(3)])])]
        let legacy = CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: oldFeatures)
        precondition(inspection(3, .options).canRestore(using: legacy))
        precondition(!inspection(4, .completion).canRestore(using: legacy))
        precondition(!declarative.canRestore(using: legacy))
        var supported = oldFeatures
        supported["homebrew_environment"] = .object(["version": .integer(1), "restore_supported": .bool(true),
            "required_feature": .object(["homebrew-environment": .integer(1)])])
        precondition(declarative.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: supported)))
        supported["starship"] = .object(["version": .integer(1), "explicit_activation": .bool(true),
            "restore_supported": .bool(true), "required_feature": .object(["starship": .integer(1)])])
        for prefix in ["shell-starship-config:", "shell-starship-init:"] {
            let integration = inspection(5, nil, integration: prefix, starship: 1)
            let mixed = inspection(5, nil, integration: prefix, starship: 1, sibling: .completion)
            try mixed.validate()
            precondition(!mixed.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: supported)))
            var mixedFeatures = supported
            mixedFeatures["shell_completion"] = .object(["version": .integer(1), "restore_supported": .bool(true),
                "required_feature": .object(["shell-state": .integer(4)])])
            precondition(mixed.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: mixedFeatures)))
            try integration.validate()
            precondition(integration.shellFunctionalCounts?["integrations"] == 1)
            precondition(!integration.canRestore(using: legacy))
            precondition(integration.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: supported)))
            for invalid in [inspection(4, nil, integration: prefix, starship: 1), inspection(5, nil, integration: prefix)] {
                do { try invalid.validate(); preconditionFailure("Unbound Starship feature admitted") }
                catch CoreRuntimeError.malformedEvent {}
            }
        }
        for prefix in ["shell-fzf-init:", "shell-zoxide-init:"] {
            let integration = inspection(6, nil, integration: prefix, tools: 1)
            try integration.validate()
            precondition(!integration.canRestore(using: legacy))
            var features = supported
            features["shell_integrations"] = .object(["version": .integer(1), "restore_supported": .bool(true),
                "required_feature": .object(["shell-integrations": .integer(1)])])
            precondition(integration.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: features)))
            let comparisonOnly = inspection(6, nil, placement: 1)
            try comparisonOnly.validate()
            precondition(!comparisonOnly.canRestore(using: legacy))
            precondition(comparisonOnly.canRestore(using: CoreCapabilities(protocolVersion: 1, productVersion: "fixture", operations: [], features: features)))
            for invalid in [inspection(6, nil, integration: prefix, tools: 1, duplicate: true),
                            inspection(6, nil, integration: prefix, tools: 1, placement: 1),
                            inspection(2, nil, placement: 1), inspection(5, nil, integration: prefix, tools: 1), inspection(6, nil, integration: prefix)] {
                do { try invalid.validate(); preconditionFailure("Unbound integration feature admitted") }
                catch CoreRuntimeError.malformedEvent {}
            }
        }
        let items: [CoreCaptureInventoryRow.Item] = [("shell-starship-init:", "Initialize Starship"), ("shell-starship-config:", "Prompt configuration")].map { prefix, label in
            .init(itemID: prefix + String(repeating: "b", count: 64), label: label,
                  environment: .init(explanation: "Fixture", context: "Interactive shells", origin: "Starship", captureOnly: false))
        }
        for selection in [[items[0]], [items[1]], items] {
            precondition(CaptureModel.confirmationPrivacyMessage(includesSSHIdentities: false, declarations: selection) == nil)
            precondition(CaptureModel.confirmationPrivacyMessage(includesSSHIdentities: true, declarations: selection) ==
                         CaptureModel.confirmationPrivacyMessage(includesSSHIdentities: true))
            let scope = CoreCaptureSelection(categories: [], items: ["shell-zsh": selection.map(\.itemID)], secureIdentities: [])
            guard let message = CaptureActionsView.destinationPanel(for: scope).message else { preconditionFailure("Missing destination disclosure") }
            precondition(message.contains("as plaintext") && message.contains("Confirm Replace"))
            precondition(message.contains("executable Starship initializer") == selection.contains(where: { $0.itemID == items[0].itemID }))
            precondition(!message.contains("hooks") && !message.contains("inherited PATH"))
        }
        precondition(ShellCommandPresentation.starshipCaptureInfo.contains("as plaintext"))
        let activationID = items[0].itemID
        let selected = CoreCaptureSelection(categories: [], items: ["shell-zsh": [activationID]], secureIdentities: [])
        let capture = CoreCommand.captureExecute(selection: selected, destination: "/fixture.mbt", preparedID: "prepared")
        let restore = CoreCommand.restoreExecute(path: "/fixture.mbt", disabledGroups: [], includeSecure: false, preparedID: "prepared")
        for command in [capture, restore] {
            let request = try CoreRequest(command, starshipActivationIDs: [activationID]).encoded()
            let wire = try JSONDecoder().decode(CoreJSON.self, from: request)
            precondition(wire.object?["parameters"]?.object?["starship_activation_ids"] == .array([.string(activationID)]))
        }
        for request in [CoreRequest(.capturePrepare(selection: selected), starshipActivationIDs: [activationID]),
                        CoreRequest(restore, starshipActivationIDs: [items[1].itemID]),
                        CoreRequest(capture, starshipActivationIDs: [activationID, activationID])] {
            do { _ = try request.encoded(); preconditionFailure("Invalid Starship consent admitted") }
            catch CoreRuntimeError.invalidRequest {}
        }
        let integrationIDs = items.map(\.itemID)
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "Shell", domains: ["shell-zsh"])],
            inventory: [.init(domain: "shell-zsh", label: "Shell", selectionMode: "items", availability: "available",
                reason: nil, items: items.map { .init(itemID: $0.itemID, label: $0.label, environment: $0.environment) })])
        for disposition in ["planned", "satisfied"] {
            let planned = disposition == "planned"
            let payload: [String: Any] = ["prepared_plan_id": String(repeating: "a", count: 64),
                "selection": ["categories": [], "items": ["shell-zsh": integrationIDs]],
                "selected_groups": ["Shell"], "selected_categories": [], "selected_item_counts": ["shell-zsh": integrationIDs.count],
                "include_secure": false, "secure_restore_status": "not_selected", "starship_activation_ids": planned ? [activationID] : [],
                "plan": integrationIDs.map { ["domain": "shell-zsh", "item_id": $0, "action": planned ? "create" : "none", "disposition": disposition] },
                "readiness": ["ready": true, "ready_scope": "environment", "conditions": [], "reentry": "restore_prepare"],
                "has_planned_changes": planned, "warning_count": 0, "error_count": 0]
            let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: payload))
            try plan.validate(expected: plan.selection, catalog: catalog)
            if planned {
                var unselected = payload
                unselected["selection"] = ["categories": [], "items": ["shell-zsh": [items[1].itemID]]]
                unselected["selected_item_counts"] = ["shell-zsh": 1]
                let forged = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: unselected))
                do { try forged.validate(expected: forged.selection, catalog: catalog); preconditionFailure("Unselected activation admitted") }
                catch CoreRuntimeError.malformedEvent {}
            }
            let preview = RestorePreviewPresentation(plan, catalog: catalog)
            let rows = RestoreTaskPresentation(preview: preview, plan: plan).domains.flatMap(\.items)
            precondition(Set(rows.compactMap(\.sourceItemID)) == Set(integrationIDs))
            if planned { precondition(rows.allSatisfy { $0.state == .planned && $0.item.action.isEmpty }) }
            if !CommandLine.arguments.contains("--no-renders") {
                _ = NSApplication.shared
                let sheet = NSHostingView(rootView: RestoreConfirmationSheet(plan: plan, scriptConsentReady: true,
                    cancel: {}, rebuild: {}).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: sheet.fittingSize),
                    styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = sheet
                defer { window.close() }
                sheet.layoutSubtreeIfNeeded()
                let image = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds)!
                sheet.cacheDisplay(in: sheet.bounds, to: image)
                let recognition = VNRecognizeTextRequest()
                try VNImageRequestHandler(cgImage: image.cgImage!).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                let expected = "Rebuild this Mac? Macseed will apply the changes shown in Preview. Cancel Rebuild"
                precondition(text.split(separator: " ").sorted() == expected.split(separator: " ").sorted(),
                             "Unexpected confirmation for \(disposition): \(text)")
            }
        }
        let rows = items.map { item in
            TaskItemPresentation(id: item.itemID, item: DisplayItem(id: item.itemID, title: item.label, status: .information, action: ""),
                                 state: .planned, sourceDomain: "shell-zsh", sourceItemID: item.itemID)
        }
        let shell = TaskDomainPresentation(id: "shell-zsh", title: "Shell", symbol: "terminal", items: rows)
        let groups = shell.rebuildResultChildren
        precondition(groups.map(\.id) == [DeveloperSelectionGroup.integrationsID])
        precondition(groups[0].rebuildResultChildren.map(\.id) == [DeveloperSelectionGroup.starshipID])
        precondition(groups[0].rebuildResultChildren[0].items.map(\.sourceItemID) == items.map(\.itemID))
        let disclosure = RestorePreviewHierarchy.disclosureIDs([shell], settings: [])
        precondition(disclosure.isSuperset(of: [DeveloperSelectionGroup.integrationsID, DeveloperSelectionGroup.starshipID]))
        precondition(!disclosure.contains(DeveloperSelectionGroup.environmentID))
        let selection = ShellSettingsSelection(items: items, selected: [items[1].itemID], select: { _, _ in })
        precondition(selection.state(for: items) == .mixed)
        let host = NSHostingView(rootView: selection.integrationRows(expanded: .constant([DeveloperSelectionGroup.starshipID]))!.frame(width: 720))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        func boxes(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(boxes) }
        let controls = boxes(host).filter { $0.target is NativeSelectionCheckbox.Coordinator }
        precondition(Set(controls.compactMap { $0.accessibilityLabel() }) == Set(["Select Starship", "Initialize Starship", "Prompt configuration"]))
        precondition(controls.first { $0.accessibilityLabel() == "Prompt configuration" }?.state == .on)
        let extra: [CoreCaptureInventoryRow.Item] = [ShellIntegration.fzf, .zoxide].map { provider in
            .init(itemID: provider.id + "-init:" + String(repeating: "d", count: 64), label: "Initialize " + provider.rawValue,
                  environment: .init(explanation: "Fixture", context: "Interactive shells", origin: ".zshrc", captureOnly: false))
        }
        let mixedItems = items + extra
        let integrationSelection = ShellSettingsSelection(items: mixedItems, selected: Set(extra.map(\.itemID)), select: { _, _ in })
        precondition(integrationSelection.providers == [.starship, .fzf, .zoxide])
        precondition(integrationSelection.state(for: mixedItems) == .mixed)
        let mixedTree = NSHostingView(rootView: integrationSelection.integrationRows(expanded: .constant(Set(integrationSelection.integrationDisclosureIDs)))!.frame(width: 720))
        mixedTree.frame.size = mixedTree.fittingSize
        mixedTree.layoutSubtreeIfNeeded()
        let visible = Set(boxes(mixedTree).compactMap { $0.accessibilityLabel() })
        precondition(["Select fzf", "Initialize fzf", "Select zoxide", "Initialize zoxide"].allSatisfy(visible.contains))
        let activationIDs = mixedItems.map(\.itemID).filter(ShellIntegration.isActivation)
        let request = try CoreRequest(restore, starshipActivationIDs: activationIDs).encoded()
        let wire = try JSONDecoder().decode(CoreJSON.self, from: request)
        precondition(wire.object?["parameters"]?.object?["starship_activation_ids"] == .array(activationIDs.map(CoreJSON.string)))
        print("PASS: Native Shell feature negotiation and inventory version binding")
    }
    @MainActor static func main() async throws {
        defer { DesktopTestArtifacts.finish() }
        if CommandLine.arguments.contains("--macos-requirements-only") { try macOSRequirementChecks(); return }
        try completionContracts()
        if CommandLine.arguments.contains("--completion-contracts-only") { return }
        if CommandLine.arguments.contains("--shell-recovery-core-only") || CommandLine.arguments.contains("--shell-closure-review-only") {
            try await shellRecoveryCoreChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        if CommandLine.arguments.contains("--secure-passphrase-only") || CommandLine.arguments.contains("--bundled-age-only") {
            try await securePassphraseChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        if CommandLine.arguments.contains("--secure-startup-only") {
            try await secureStartupChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        if CommandLine.arguments.contains("--secure-request-budget-only") || CommandLine.arguments.contains("--secure-mixed-budget-only") || CommandLine.arguments.contains("--secure-functions-preview-only") {
            try await secureRequestBudgetChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        if CommandLine.arguments.contains("--secure-blocked-preview-only") || CommandLine.arguments.contains("--secure-compare-only") || CommandLine.arguments.contains("--secure-compare-binding-only") || CommandLine.arguments.contains("--secure-destinations-only") || CommandLine.arguments.contains("--secure-identity-selection-only") {
            try await secureComparisonChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        if CommandLine.arguments.contains("--secure-restore-only") {
            try await secureRestoreChecks(repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        let homebrewSetupOnly = CommandLine.arguments.contains("--homebrew-setup-only")
        let secureUIOnly = CommandLine.arguments.contains("--secure-destination-ui-only")
        let developerOnly = CommandLine.arguments.contains("--developer-selection-only")
        let sshResolutionOnly = CommandLine.arguments.contains("--ssh-resolution-only")
        let sshHostOnly = CommandLine.arguments.contains("--ssh-host-selection-only") || sshResolutionOnly
        let countUIOnly = CommandLine.arguments.contains("--selection-count-ui-only")
        let shellUIOnly = CommandLine.arguments.contains("--shell-ui-only") || countUIOnly
        let shellCustomOnly = CommandLine.arguments.contains("--shell-custom-only") || shellUIOnly
        let selectionAccordionOnly = CommandLine.arguments.contains("--selection-accordion-only") || homebrewSetupOnly || secureUIOnly || sshHostOnly || developerOnly || shellCustomOnly
        let refreshCancellationOnly = CommandLine.arguments.contains("--appstore-refresh-cancel-only")
        // These constant model/decoder contracts run in the mandatory standard
        // invocation. The two additional workflows have independent fixtures
        // below; repeating the identical contracts adds no workflow coverage.
        let workflowSubset = CommandLine.arguments.contains("--final-restore-ux-only") || CommandLine.arguments.contains("--assisted-appstore-only")
        if !selectionAccordionOnly && !refreshCancellationOnly && !workflowSubset { try topologyPreviewChecks() }
        if CommandLine.arguments.contains("--topology-preview-only") { return }
        if !selectionAccordionOnly && !refreshCancellationOnly && !workflowSubset { try assistedAppStoreChecks() }
        if CommandLine.arguments.contains("--rosetta-only") {
            try taskPresentationChecks()
            print("PASS: Rosetta prerequisite and observation failure in Rebuild Preview and retained diagnostic evidence")
            return
        }
        if !selectionAccordionOnly && !refreshCancellationOnly && !workflowSubset && !CommandLine.arguments.contains("--preview-appstore-layout-only") && !CommandLine.arguments.contains("--selection-preview-only") && !CommandLine.arguments.contains("--independent-ownership-only") && !CommandLine.arguments.contains("--review-cancel-only") && !CommandLine.arguments.contains("--restore-macos-only") && !CommandLine.arguments.contains("--pkg-preparation-only") && !CommandLine.arguments.contains("--fix-issues-only") {
            for id in WorkspaceCategoryStyle.groups.flatMap({ $0.1 }) {
                let problem = TaskItemPresentation(id: "problem", item: DisplayItem(id: "problem", title: "Problem", status: .attention, action: "Needs inspection"), state: .failed, resultLabels: ["Failed", "Mismatch"])
                var category = TaskDomainPresentation(id: id, title: id, symbol: "folder", items: [problem], activityState: .working)
                precondition(category.executionStatusTitle == "Working · Needs Attention")
                category.activityState = nil
                precondition(category.executionStatusTitle == "Needs Attention")
                let counts = Dictionary(uniqueKeysWithValues: RestoreFinalDomain.counts(category))
                precondition(counts == ["Needs Attention": 1])
                precondition(counts["Applied"] == nil && counts["Verified"] == nil)
            }
            func resultItem(_ labels: [String], state: TaskRowState = .completed, reason: String? = nil) -> TaskItemPresentation {
                TaskItemPresentation(id: labels.joined(separator: ":"), item: DisplayItem(id: "fixture", title: "Fixture", status: .information, action: "", reason: reason), state: state, resultLabels: labels)
            }
            let success = resultItem(["Applied", "Verified"])
            let matching = resultItem(["Already Matches", "Verified"])
            let unsupported = resultItem(["Skipped", "Unsupported"], state: .skipped, reason: "cask_execution_requirements_unsupported")
            let skipped = resultItem(["Skipped", "Verified"], state: .skipped, reason: "not_applicable")
            let unverified = resultItem(["Applied", "Unverified"])
            let waiting = resultItem(["Unverified"], state: .waiting)
            let category = TaskDomainPresentation(id: "fixture", title: "Fixture", symbol: "folder", items: [success, matching, unsupported, skipped, unverified, waiting])
            precondition(Dictionary(uniqueKeysWithValues: RestoreFinalDomain.counts(category)) == ["Success": 2, "Needs Attention": 3, "Skipped": 1])
            let visible = RestoreResultDetails.domains([category])[0]
            precondition(visible.items.map(\.id) == [success, unsupported, unverified, waiting].map(\.id))
            precondition(Dictionary(uniqueKeysWithValues: RestoreFinalDomain.counts(visible)) == ["Success": 1, "Needs Attention": 3])
            precondition(RestoreFinalDomain.visibleLabels(success) == ["Verified"])
            precondition(!RestoreFinalDomain.showsItemDetails(success))
            precondition(!RestoreFinalDomain.showsItemDetails(matching))
            precondition(RestoreFinalDomain.group(unverified) == "Needs Attention")
            let ids = Set(WorkspaceCategoryStyle.groups.flatMap { $0.1 })
            precondition(RestoreExecutionCategories.toggledCategories([], ids: ids) == ids)
            precondition(RestoreExecutionCategories.toggledCategories(ids, ids: ids).isEmpty)
            precondition(RestoreExecutionCategories.toggledCategories(["homebrew-casks"], ids: ids) == ids)

            precondition(RestoreFinalDomain.visibleLabels(matching) == ["Verified"] && !RestoreResultDetails.isVisible(matching))
            precondition(RestoreFinalDomain.visibleLabels(unverified) == ["Unverified"] && RestoreFinalDomain.showsItemDetails(unverified))
            precondition(RestoreFinalDomain.visibleLabels(unsupported) == ["Needs Attention"] && unsupported.resultLabels.contains("Unsupported"))
            precondition(RestoreFinalDomain.visibleLabels(success, notRun: true) == ["Verified"])
            precondition(RestoreFinalDomain.group(resultItem(["Skipped", "Unverified"], state: .skipped)) == "Needs Attention")
            precondition(!RestoreResultDetails.isVisible(resultItem(["Verified"])))
            precondition(RestoreFinalDomain.counts(TaskDomainPresentation(id: "not-run", title: "Not Run", symbol: "folder", items: [waiting], confirmedFinalState: .notRun)).isEmpty)
            try taskPresentationChecks()
            try restoreEvidenceChecks()
        }
        if CommandLine.arguments.contains("--presentation-only") { return }
        if !selectionAccordionOnly && !refreshCancellationOnly {
        for (status, expected, prompts) in [(Int32(0), RestoreAutomationPermission.Outcome.available, 0),
                                            (-1744, .available, 1), (-1743, .denied, 0), (-10004, .unavailable, 0)] {
            var promptCount = 0
            var starts = 0
            let outcome = await RestoreAutomationPermission.resolve(check: { status }, prompt: { promptCount += 1; return 0 }, start: { starts += 1 })
            precondition(outcome == expected && promptCount == prompts && starts == 0)
        }
        var checks = 0
        let unavailableThenUndetermined = await RestoreAutomationPermission.resolve(check: { checks += 1; return checks == 1 ? -600 : -1744 }, prompt: { 0 }, start: {})
        precondition(unavailableThenUndetermined == .available && checks == 2)
        let deniedPrompt = await RestoreAutomationPermission.resolve(check: { -1744 }, prompt: { -1743 }, start: {})
        precondition(deniedPrompt == .denied && deniedPrompt.message != nil)
        }
        let repo = URL(fileURLWithPath: CommandLine.arguments[1])
        let python = URL(fileURLWithPath: CommandLine.arguments[2])
        let assistedOnly = CommandLine.arguments.contains("--assisted-appstore-only")
        let fixtureBase = assistedOnly ? secureFixtureBase : URL(fileURLWithPath: "/private/tmp")
        let root = (shellUIOnly ? FileManager.default.temporaryDirectory : fixtureBase)
            .appendingPathComponent("macseed-desktop-restore-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let core = root.appendingPathComponent("fake")
        try FileManager.default.createDirectory(at: core.appendingPathComponent("modules/core/application-interface"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("config"), withIntermediateDirectories: true)
        for path in ["bootstrap.sh", "config/toolkit.conf", "modules/core/application-interface/core.py"] { try Data().write(to: core.appendingPathComponent(path)) }
        try write("#!/bin/bash\nexec python3 -B fixture.py \"$@\"\n", core.appendingPathComponent("modules/core/application-interface/core.sh"))
        try write("""
        import json, sys, time, os, signal
        from pathlib import Path
        request=json.load(sys.stdin)
        with open('requests.jsonl','a') as out: out.write(json.dumps(request)+'\\n')
        mode=Path('mode').read_text() if Path('mode').exists() else 'clean'
        refresh_mode=mode if mode.startswith('refresh-') else None
        refresh_released=False
        if refresh_mode: mode='assisted_installed'
        session=mode.startswith('session')
        session_id=__import__('hashlib').sha256(Path('session-count').read_bytes()).hexdigest() if Path('session-count').exists() else 'a'*64
        sequence=0
        def emit(kind,data=None):
            global sequence
            sequence+=1
            row=dict(protocol_version=1,operation_id=request['operation_id'],sequence=sequence,type=kind)
            if data is not None: row['data']=data
            print(json.dumps(row),flush=True)
        def cancelled(signum, frame):
            global refresh_released
            if refresh_mode=='refresh-no-terminal': sys.exit(130)
            if refresh_mode=='refresh-complete-on-cancel': refresh_released=True; return
            emit('cancelled',{'code':'cancelled'}); sys.exit(130)
        signal.signal(signal.SIGTERM,cancelled)
        emit('started')
        operation=request['operation']
        if mode=='secure-ui' and operation in ('restore_prepare','secure_restore_inventory','secure_restore_compare'):
            # Presentation fixture only: no Bundle decryption, importer or Execute.
            if operation!='restore_prepare':
                sys.path.insert(0,Path('migration-path').read_text())
                from secret_input import inherited_socket,metadata,receive,response
                channel=inherited_socket(int(sys.argv[2]))
                emit('phase_started',dict(phase='secure_compare'))
                challenge=dict(type='challenge',protocol_version=1,operation_id=request['operation_id'],challenge_id='a'*32,kind='bundle_unlock',attempt=1)
                metadata(channel,challenge); response(receive(channel,time.monotonic()+10),challenge)
                emit('phase_completed',dict(phase='secure_compare')); channel.close()
            if operation=='secure_restore_inventory':
                result=json.loads(Path('identities.json').read_text()); result['operation_id']=request['operation_id']
                private=Path(os.environ['TMPDIR'])/'secure-restore-inventory.json'
                private.write_text(json.dumps(result)); private.chmod(0o600)
                result=dict(status='authenticated')
            elif operation=='secure_restore_compare':
                result=dict(decision='import_required',target_state='c'*64,source_fingerprint='b'*64,prepared_plan_id='a'*64,
                            selection=request['parameters']['selection'],include_secure=True,comparison_operation_id=request['operation_id'])
            else:
                result=json.loads(Path('secure-plan.json').read_text())
                result['secure_destination_scope']=Path('reported-scope').read_text()
            emit('result',result); emit('completed'); sys.exit(0)
        if mode=='ssh-resolution' and operation=='secure_restore_compare':
            sys.path.insert(0,Path('migration-path').read_text())
            from secret_input import inherited_socket,metadata,receive,response
            channel=inherited_socket(int(sys.argv[2]))
            emit('phase_started',dict(phase='secure_compare'))
            challenge=dict(type='challenge',protocol_version=1,operation_id=request['operation_id'],challenge_id='a'*32,kind='bundle_unlock',attempt=1)
            metadata(channel,challenge); response(receive(channel,time.monotonic()+10),challenge)
            emit('phase_completed',dict(phase='secure_compare')); channel.close()
            ready=Path('preview-state').read_text()=='expected'
            result=dict(decision='import_required',target_state='c'*64,source_fingerprint='b'*64,prepared_plan_id='a'*64,
                selection=request['parameters']['selection'],include_secure=True,comparison_operation_id=request['operation_id'],
                ssh_resolution=dict(version=1,action='create',ready=True,pending=False,
                    dependencies=dict(version=1,findings=['selected_expected'] if ready else ['missing','selected_expected']),remote_authentication='not_assessed'))
            emit('result',result); emit('completed'); sys.exit(0)
        if operation=='capabilities':
            features={} if mode=='old_core' else {'restore_selection':{'version':1},'bundle_comparison':{'version':1}}
            result=dict(protocol_version=1, product_version='3.4.0',operations=['bundle_inspect','restore_prepare','environment_compare'],features=features)
            if mode=='ssh-resolution':
                result['operations'].append('ssh_restore_review')
                features['ssh_identity_resolution']=dict(version=1,review='ssh_restore_review',max_items=32)
            if mode=='secure-ui':
                result['operations'].append('secure_restore_inventory')
                features['secure_restore_destinations']=dict(version=1,selection_version=2,inventory='secure_restore_inventory',max_items=32)
        elif operation=='ssh_restore_review':
            assert request['parameters']['selection']==dict(categories=['ssh-configuration'],items={})
            review_state=Path('review-state').read_text() if Path('review-state').exists() else 'missing'
            if review_state=='failure': emit('failed',dict(code='ssh_review_unavailable')); sys.exit(2)
            host='restore:'+'c'*64
            result=dict(version=1,operation_id=request['operation_id'],bundle_id='b'*64,
                items=[dict(host_id=host,host='production',index=0,reference='/old-mac/keys/deploy',status='unresolved',proposal=None),
                       dict(host_id=host,host='production',index=1,reference='~/.ssh/fallback',status='missing',proposal=None)])
            assert request['parameters']['include_secure'] is False
            if request['parameters'].get('ssh_approvals'):
                control=Path(os.environ['TMPDIR'])/'ssh-restore-approvals.json'
                assert control.stat().st_mode & 0o777 == 0o600
                envelope=json.loads(control.read_text()); assert envelope['operation_id']==request['operation_id']
                candidate=envelope['approvals']['items'][0]; assert candidate['approved'] is False
                if candidate['reference'] in ('~/keys/deploy','~/keys/fallback'):
                    result['items'][candidate['index']]['proposal']=dict(reference=candidate['reference'],identity_id=None,status='local_satisfied')
            if review_state=='empty': result['items']=[]
            if review_state in ('locked','extra-field','duplicate-field'):
                result['items']=[dict(host_id=host,host='production',index=0,reference='~/.ssh/locked',status='unresolved',reason='locked_or_invalid_identity',proposal=None)]
            if review_state=='extra-field': result['items'][0]['unexpected']=True
            payload=json.dumps(result)
            if review_state=='duplicate-field':
                payload=payload.replace('"reason": "locked_or_invalid_identity"','"reason": "locked_or_invalid_identity", "reason": "locked_or_invalid_identity"')
            private=Path(os.environ['TMPDIR'])/'ssh-restore-references.json'
            private.write_text(payload); private.chmod(0o600)
            result=dict(status='reviewed')
        elif operation=='environment_compare':
            result=json.loads(Path('comparison.json').read_text())
        elif operation=='bundle_inspect':
            if mode in ('bundle_invalid','unsupported_bundle'):
                emit('failed',{'code':mode}); sys.exit(2)
            result=json.loads(Path('inspection.json').read_text())
        elif operation=='restore_prepare':
            if mode in ('slow','interrupted'):
                emit('phase_started',{'phase':'preparation'})
                if mode=='interrupted': os.kill(os.getpid(),signal.SIGKILL)
                time.sleep(20)
            if mode=='prepare_failure': emit('failed',{'code':'preview_failed'}); sys.exit(2)
            if mode=='workspace_dependency_missing': emit('failed',{'code':'workspace_dependency_missing'}); sys.exit(2)
            if mode!='ssh-resolution': assert request['parameters']['include_secure'] is False
            assert request['parameters']['disabled_groups']==[]
            requested=request['parameters']['selection']
            catalog=json.loads(Path('inspection.json').read_text())['restore_selection']
            selected_categories=[]; selected_items={}; plan=[]
            for area in catalog['inventory']:
                domain=area['domain']
                if domain in requested['categories']:
                    if area['selection_mode']=='category': selected_categories.append(domain)
                    else: selected_items[domain]=[x['item_id'] for x in area['items']]
                elif domain in requested['items']: selected_items[domain]=requested['items'][domain]
                if domain in selected_categories:
                    plan.append(dict(domain=domain,item_id='scope',action='set_setting',disposition='planned',reason=None))
                for index,item in enumerate(selected_items.get(domain,[])):
                    disposition=['satisfied','planned','warning','conflict'][index%4] if mode=='attention' else 'planned'
                    plan.append(dict(domain=domain,item_id=str(index+1),selection_item_id=item,action='install',disposition=disposition,reason='target_conflict' if disposition=='conflict' else None))
            selected=set(selected_categories)|set(selected_items)
            groups=[group['id'] for group in catalog['groups'] if selected.intersection(group['domains'])]
            conditions=[] if mode!='attention' else [dict(domain='homebrew-packages',code='homebrew_installation_requires_interaction',status='external_action_required')]
            if mode=='automation': conditions=[dict(domain='homebrew-casks',code='cask_metadata_unavailable',status='external_action_required',scope='operation',selected_item_index=1,diagnostic=dict(primitive='login_item',condition='application_unavailable'))]
            if mode=='safe': conditions=[dict(domain='homebrew-packages',code='homebrew_path_activation',status='safely_satisfiable')]
            if mode=='satisfied': conditions=[dict(domain='homebrew-packages',code='ready',status='satisfied')]
            if mode=='unsupported_condition': conditions=[dict(domain='homebrew-packages',code='unsupported_interactive_operation',status='unsupported')]
            result=dict(prepared_plan_id=('b' if mode=='safe' else 'a')*64,
                selection=dict(categories=sorted(selected_categories),items={k:sorted(v) for k,v in selected_items.items()}),
                selected_groups=groups, selected_categories=selected_categories,selected_item_counts={k:len(v) for k,v in selected_items.items()},
                include_secure=False,secure_restore_status='not_selected',plan=plan,readiness=dict(ready=not conditions or mode in ('safe','satisfied'),ready_scope='environment',conditions=conditions,reentry='restore_prepare'),
                has_planned_changes=mode not in ('no_changes','no_changes_attention'),warning_count=1 if mode=='attention' else 0,error_count=0)
            if mode.startswith('shell-custom'):
                candidates=json.loads(Path('inspection.json').read_text()).get('shell_script_candidates',[])
                scripts=request['parameters'].get('shell_script_selection')
                if scripts is not None: result['shell_script_selection']=scripts
                result['shell_script_candidates']=[dict(item,alias_ids=[alias for alias in item['alias_ids'] if alias in selected_items.get('shell-zsh',[])])
                    for item in candidates if item['id'] in (scripts or []) and set(item['alias_ids']) & set(selected_items.get('shell-zsh',[]))]
                required=[]
                for row in plan:
                    if row['domain']!='shell-zsh': continue
                    row['item_id']=row['selection_item_id']
                    dependencies=[item for item in candidates if row['item_id'] in item['alias_ids']]
                    matching=mode=='shell-custom-matching'
                    allowed=all(item['id'] in (scripts or []) for item in dependencies)
                    row.update(disposition='satisfied' if matching else 'planned' if allowed else 'blocked',
                        action='none' if matching or not allowed else 'create', reason=None if matching or allowed else 'dependency_prerequisite')
                    if allowed and not matching: required.extend(item for item in dependencies if item['id'] not in [x['id'] for x in required])
                if required: result['shell_scripts']=[dict(id=row['id'],path=row['path']) for row in required]
                result['has_executable_changes']=any(row['disposition']=='planned' for row in plan)
                result['has_planned_changes']=result['has_executable_changes']
            if mode=='ssh-resolution':
                approved=request['parameters'].get('ssh_approvals') is True
                if approved:
                    private=Path(os.environ['TMPDIR'])/'ssh-restore-approvals.json'
                    assert private.stat().st_mode & 0o777 == 0o600
                    envelope=json.loads(private.read_text()); assert envelope['operation_id']==request['operation_id']
                    assert envelope['approvals']['items'][0]['approved'] is True
                    assert all(row['reference'] in ('~/keys/deploy','~/keys/fallback') for row in envelope['approvals']['items'])
                    approved=len(envelope['approvals']['items'])==2
                result['ssh_resolution']=dict(version=1,action='create',ready=True,pending=False,
                    dependencies=dict(version=1,findings=['local_satisfied' if approved else 'unresolved']),remote_authentication='not_assessed')
                result['plan']=[row for row in result['plan'] if row['domain']!='ssh-configuration']
                result['plan'].append(dict(domain='ssh-configuration',item_id='config',action='create',disposition='planned',reason=None))
                if not approved:
                    result['plan'].append(dict(domain='ssh-configuration',item_id='identity-references',action='none',disposition='warning',reason='identity_dependencies_unresolved'))
                if request['parameters']['include_secure']:
                    result.update(include_secure=True,secure_restore_status='selected_pending',plan_diagnostics=dict(bundle='b'*64))
                    result['readiness']['conditions'].append(dict(domain='secure-ssh-identities',code='secure_bridge_required',status='external_action_required',scope='execution_launch'))
                    result['plan'].append(dict(domain='secure-ssh-identities',item_id='encrypted_identity_set',action='validate_and_import',disposition='pending_unlock',reason='secure_unlock_required'))
                    result['ssh_resolution'].update(pending=False)
                if Path('preview-state').exists() and Path('preview-state').read_text()=='conflict':
                    result['plan']=[dict(domain='ssh-configuration',item_id='config',action='none',disposition='conflict',reason='target_conflict')]
                    result['ssh_resolution'].update(action='blocked',ready=False,pending=False)
                    result['readiness']=dict(ready=False,ready_scope='environment',conditions=[dict(domain='ssh-configuration',code='ssh_configuration_not_ready',status='external_action_required',scope='operation')],reentry='restore_prepare')
            if mode.startswith('assisted_'):
                result['warning_count']=0 if mode=='assisted_installed' else 1
                for index,row in enumerate(result['plan']):
                    if row['domain']=='app-store':
                        row['item_id']=str(425264550+index)
                        row['action']='inspect'
                        row['disposition']={'assisted_missing':'warning','assisted_installed':'satisfied','assisted_unverified':'unknown','assisted_launcher_failure':'warning','assisted_deduplicated':'warning'}[mode]
                        row['reason']={'assisted_missing':'manual_installation_required','assisted_installed':None,'assisted_unverified':'observation_failed','assisted_launcher_failure':'manual_installation_required','assisted_deduplicated':'manual_installation_required'}[mode]
                        if mode=='assisted_deduplicated':
                            row['item_id']=str(425264550+int(row['selection_item_id'].split('-')[-1])-1)
                if mode=='assisted_deduplicated' and selected_items.get('homebrew-casks') and selected_items.get('app-store'):
                    duplicate=selected_items['app-store'][0]
                    result['effective_selection']=json.loads(json.dumps(result['selection']))
                    result['effective_selection']['items']['app-store'].remove(duplicate)
                    result['application_duplicates']=[dict(app_store_item_id=duplicate,cask_item_id=selected_items['homebrew-casks'][0])]
                    result['selected_item_counts']['app-store']-=1
                    result['plan']=[row for row in result['plan'] if row.get('selection_item_id')!=duplicate]
                result['has_executable_changes']=any(row['disposition']=='planned' for row in result['plan'])
                result['has_planned_changes']=result['has_executable_changes']
            if mode=='ux':
                ux=json.loads(Path('ux.json').read_text())
                store=[row for row in result['plan'] if row['domain']=='app-store']
                for index,row in enumerate(store):
                    missing=index<ux.get('manual',0)
                    unverified=not missing and index<ux.get('manual',0)+ux.get('unverified',0)
                    row.update(item_id=str(425264550+index),action='inspect',disposition='warning' if missing else 'unknown' if unverified else 'satisfied',reason='manual_installation_required' if missing else 'observation_failed' if unverified else None)
                if ux.get('layout_preview'):
                    casks=[row for row in result['plan'] if row['domain']=='homebrew-casks']
                    for index,row in enumerate(casks):
                        row.update(disposition='warning' if index==0 else 'planned' if index==1 else 'satisfied',reason='observation_failed' if index==0 else None)
                    for row in result['plan']:
                        if row['domain'] in ['homebrew-packages','vscode-extensions']: row.update(disposition='satisfied',reason=None)
                if ux.get('partial'):
                    cask=next(row for row in result['plan'] if row['domain']=='homebrew-casks')
                    cask.update(disposition='blocked',reason='cask_execution_requirements_unsupported')
                    result['readiness']['conditions']=[dict(domain='homebrew-casks',code='cask_execution_requirements_unsupported',status='unsupported',scope='item',selected_item_index=1)]
                result['has_executable_changes']=any(row['disposition']=='planned' for row in result['plan'])
                result['has_planned_changes']=result['has_executable_changes']
            if mode=='mixed_progress':
                for row in result['plan']:
                    if row['domain'] in ('app-store','ssh-configuration'): row['disposition']='satisfied'
            if mode in ('no_changes','no_changes_attention'):
                for row in result['plan']: row['disposition']='satisfied'
                if mode=='no_changes_attention': result['plan'][0]['disposition']='warning'
            if mode in ('item_local','only_item_local','forged_item_local','scoped_ssh') and (mode!='scoped_ssh' or 'homebrew-casks' in selected_items):
                casks=[row for row in result['plan'] if row['domain']=='homebrew-casks']
                casks[1]['disposition']='blocked'
                casks[1]['reason']='cask_execution_requirements_unsupported'
                if mode=='only_item_local':
                    for row in result['plan']:
                        if row is not casks[1]: row['disposition']='satisfied'
                result['readiness']['conditions']=[dict(domain='homebrew-casks',code='homebrew_unavailable' if mode=='forged_item_local' else 'cask_execution_requirements_unsupported',status='unsupported',scope='item',selected_item_index=2)]
                if mode=='item_local':
                    # Existing no-action conflict semantics are preserved;
                    # they must not block unrelated executable work in the UI.
                    preserved=next(row for row in result['plan'] if row['domain']=='git-repositories')
                    preserved.update(action='none',disposition='conflict',reason='target_conflict')
                result['readiness']['ready']=True
                result['has_executable_changes']=any(row['disposition']=='planned' for row in result['plan'])
            if mode=='ownership_conflict':
                casks=[row for row in result['plan'] if row['domain']=='homebrew-casks']
                blocked=casks[1]
                ready=[row for row in result['plan'] if row is not blocked][:4]
                for row in result['plan']: row['disposition']='planned' if row in ready else 'satisfied'
                blocked.update(action='reinstall',disposition='blocked',reason='cask_target_conflict',diagnostic=dict(primitive='lifecycle',condition='ownership_unproven'))
                result['readiness'].update(ready=True,conditions=[dict(domain='homebrew-casks',code='cask_target_conflict',status='unsupported',scope='item',selected_item_index=2,diagnostic=blocked['diagnostic'])])
                result['has_executable_changes']=True
            if mode in ('pkg-preparation','pkg-and-automation'):
                approved=request['parameters'].get('installer_preparations')
                assert approved is None or approved==['c'*64]
                cask=next(row for row in result['plan'] if row['domain']=='homebrew-casks')
                if approved is None:
                    cask.update(disposition='blocked',reason='cask_execution_requirements_unsupported',installer_preparation_id='c'*64,diagnostic=dict(primitive='pkgutil',condition='preparation_required'))
                    result['readiness']['conditions']=[dict(domain='homebrew-casks',code='cask_execution_requirements_unsupported',status='unsupported',scope='item',selected_item_index=1)]
                result['readiness']['ready']=True
                result['prepared_plan_id']=('d' if approved else 'a')*64
                if mode=='pkg-and-automation' and not Path('automation-fixed').exists():
                    second=next(row for row in result['plan'] if row['domain']=='homebrew-casks' and row is not cask)
                    second.update(disposition='blocked',reason='cask_metadata_unavailable',diagnostic=dict(primitive='login_item',condition='application_unavailable'))
                    result['readiness']['conditions'].append(dict(domain='homebrew-casks',code='cask_metadata_unavailable',status='external_action_required',scope='operation',selected_item_index=2,diagnostic=dict(primitive='login_item',condition='application_unavailable')))
                    result['readiness']['ready']=False
                    result['prepared_plan_id']='e'*64
            if mode=='scoped_ssh':
                if 'ssh-configuration' in selected_categories:
                    result['readiness']['conditions'].append(dict(domain='ssh-configuration',code='ssh_configuration_not_ready',status='external_action_required',scope='operation'))
                    result['readiness']['ready']=False
                result['prepared_plan_id']=__import__('hashlib').sha256(json.dumps(result['selection'],sort_keys=True).encode()).hexdigest()
            if mode in ('session-automation','session-skip'):
                casks=[row for row in result['plan'] if row['domain']=='homebrew-casks']
                casks[1].update(disposition='blocked',reason='cask_execution_requirements_unsupported')
                result['readiness']['conditions']=[dict(domain='homebrew-casks',code='cask_execution_requirements_unsupported',status='unsupported',scope='item',selected_item_index=2)]
                result['readiness']['ready']=mode=='session-skip'
                if mode=='session-automation':
                    casks[0].update(disposition='blocked',reason='cask_metadata_unavailable',diagnostic=dict(primitive='login_item',condition='application_unavailable'))
                    result['readiness']['conditions'].append(dict(domain='homebrew-casks',code='cask_metadata_unavailable',status='external_action_required',scope='operation',selected_item_index=1,diagnostic=dict(primitive='login_item',condition='application_unavailable')))
            if session:
                count=int(Path('session-count').read_text())+1 if Path('session-count').exists() else 1
                Path('session-count').write_text(str(count))
                result['prepared_plan_id']=__import__('hashlib').sha256(str(count).encode()).hexdigest()
                result['plan_diagnostics']={key:result['prepared_plan_id'] for key in ('bundle','stage','selection','parameters','plan','readiness','modules')}
                if mode=='session-delay': time.sleep(0.15)
            if mode=='wrong_selection': result['selection']['categories']=['not-chosen']
            if mode=='assisted_missing' and selected=={'app-store'}:
                # Older Core could offer a collected receipt even for manual-only work.
                result['readiness']['operation_recovery']=dict(eligible=True,reason='operation_collected')
            Path('prepared-rows.json').write_text(json.dumps(result['plan']))
        elif operation=='restore_execute':
            assert request['parameters']['include_secure'] is False
            assert request['parameters']['selection'] is not None
            requests=[json.loads(line) for line in Path('requests.jsonl').read_text().splitlines()]
            last_prepare=next(r for r in reversed(requests) if r['operation']=='restore_prepare')
            assert request['parameters']['selection']==last_prepare['parameters']['selection']
            assert request['parameters']['expected_prepared_plan_id']==(session_id if session else 'a'*64)
            if mode=='ux':
                ux=json.loads(Path('ux.json').read_text())
                if ux.get('interrupted'): os._exit(9)
                before=ux.get('before',False)
                records=[]; operations=[]
                if not before:
                    for index in range(104):
                        operations.append(dict(record_id='o:'+str(index),domain='workspace-folders',item_id=str(index+1),action='install',outcome='success'))
                        records.append(dict(record_id='v:'+str(index),domain='workspace-folders',item_id=str(index+1),predicate='exists',conformity='verified'))
                    if ux.get('layout'):
                        for domain in ['homebrew-casks','homebrew-packages','vscode-extensions']:
                            for index in range(4):
                                operations.append(dict(record_id=domain+':o:'+str(index),domain=domain,item_id=str(index+1),action='install',outcome='success'))
                                records.append(dict(record_id=domain+':v:'+str(index),domain=domain,item_id=str(index+1),predicate='installed',conformity='verified'))
                    for index in range(15):
                        records.append(dict(record_id='mas:'+str(index),domain='app-store',item_id=str(425264550+index),predicate='installed',conformity='mismatch' if index<ux.get('manual',0) else 'verified'))
                if ux.get('partial'):
                    operations.append(dict(domain='homebrew-casks',item_id='1',action='install',outcome='skipped',reason='cask_execution_requirements_unsupported'))
                    records.append(dict(domain='homebrew-casks',item_id='1',predicate='payload',conformity='mismatch'))
                launcher=dict(record_id='launcher:0',domain='launcher',item_id='scope',action='restore',outcome='failure',reason='launcher_destination_conflict')
                if ux.get('launcher'):
                    operations.append(launcher)
                    emit('operation_record',launcher)
                    emit('execution_event',dict(domain='launcher',item_id='scope',state='failed',reason='module_failed'))
                for record in records: record['support']='supported'
                details=dict(status='incomplete' if ux.get('unknown') else 'complete',operation_records=operations,verification_records=records,module_outcomes=[],diagnostics=[])
                if ux.get('launcher'):
                    details['module_outcomes']=[dict(domain='launcher',item_id='scope',state='failed',reason='module_failed')]
                    details['diagnostics']=[dict(record_id='launcher:0',code='operation_failed',severity='error')]
                mismatch=ux.get('manual',0)+(1 if ux.get('partial') else 0)
                verification=dict(status='not_run' if before else 'complete',verdict='incomplete' if before else 'differences_detected' if mismatch else 'selected_requirements_verified',verified_count=0 if before else 119-ux.get('manual',0)+(12 if ux.get('layout') else 0),mismatch_count=mismatch,unverified_count=0,unresolved_count=0,warning_count=0,error_count=0,details=details)
                verification['selected_count']=len(records)
                failed=before or ux.get('launcher') or ux.get('partial') or ux.get('stopped')
                result=dict(prepared_plan_id='a'*64,execution_status='failed' if failed else 'completed',target_mutation_may_have_started=not before,verification=verification,warning_count=1 if ux.get('unknown') else 0,error_count=1 if failed else 0,independent_work_completed=bool(ux.get('partial')))
                if failed:
                    result['code']='cancelled' if ux.get('stopped') else 'bootstrap_failed'
                    emit('failed',result);sys.exit(130 if ux.get('stopped') else 2)
                emit('result',result);emit('completed');sys.exit(0)
            if mode=='execute_missing_result': emit('completed'); sys.exit(0)
            if mode in ('execute_partial','execute_item_skip','execute_ownership_skip'):
                emit('phase_started',dict(phase='bootstrap'))
                item_reason='cask_execution_requirements_unsupported' if mode in ('execute_item_skip','execute_ownership_skip') else 'item_stalled_timeout'
                item_outcome='skipped' if mode in ('execute_item_skip','execute_ownership_skip') else 'failure'
                emit('operation_record',dict(domain='homebrew-casks',item_id=('2' if mode=='execute_ownership_skip' else '1'),action='install',outcome=item_outcome,reason=item_reason))
                details=dict(status='complete',operation_records=[dict(domain='homebrew-casks',item_id=('2' if mode=='execute_ownership_skip' else '1'),action='install',outcome=item_outcome,reason=item_reason),dict(domain='vscode-extensions',item_id=('2' if mode=='execute_ownership_skip' else '1'),action='install',outcome='success',reason=None)],verification_records=[dict(domain='homebrew-casks',item_id=('2' if mode=='execute_ownership_skip' else '1'),conformity='mismatch'),dict(domain='vscode-extensions',item_id=('2' if mode=='execute_ownership_skip' else '1'),conformity='verified')])
                verification=dict(status='complete',verdict='differences_detected',mismatch_count=1,unverified_count=0,unresolved_count=0,warning_count=0,error_count=1,details=details)
                emit('failed',dict(code='bootstrap_failed',prepared_plan_id='a'*64,target_mutation_may_have_started=True,independent_work_completed=True,verification=verification)); sys.exit(2)
            if mode=='execute_interrupted':
                emit('phase_started',dict(phase='bootstrap')); os._exit(9)
            if mode in ('execute_stop_before','execute_stop_after'):
                mutation=mode=='execute_stop_after'
                def stop(signum,frame):
                    emit('failed',dict(code='cancelled',target_mutation_may_have_started=mutation)); sys.exit(130)
                signal.signal(signal.SIGTERM,stop)
                emit('phase_started',dict(phase='bootstrap' if mutation else 'preparation'))
                time.sleep(10)
            if mode in ('execute_fail_before','execute_fail_after','execute_stale'):
                failed=dict(code='stale_plan' if mode=='execute_stale' else 'bootstrap_failed',target_mutation_may_have_started=mode=='execute_fail_after')
                if mode=='execute_stale': failed['plan_validation']=dict(check='prepared_plan_id',expected_id=request['parameters']['expected_prepared_plan_id'],recomputed_id='d'*64,components={'plan':'d'*64})
                if mode=='execute_stale': failed.update(execution_status='failed_before_mutation',bootstrap_status='not_started',verification=dict(status='not_run'))
                emit('failed',failed); sys.exit(2)
            emit('phase_started',dict(phase='bootstrap'))
            if mode=='session-evidence-window':
                emit('verification_record',dict(domain='homebrew-packages',item_id='1',predicate='installed',conformity='verified'))
                for index in range(300): emit('execution_event',dict(domain='verification',item_id='scope',state='started'))
            emit('execution_event',dict(domain='homebrew-packages',item_id='first',state='changed',action='install'))
            facts=[dict(record_id='v:'+str(i),domain=row['domain'],item_id=row['item_id'],
                        predicate='stored_preference' if row['domain'].startswith('macos-') else 'installed',
                        support='supported',conformity='verified')
                   for i,row in enumerate(json.loads(Path('prepared-rows.json').read_text()))]
            verification=dict(status='complete',verdict='selected_requirements_verified',verified_count=len(facts),
                mismatch_count=0,unverified_count=0,unresolved_count=0,warning_count=0,error_count=0,
                details=dict(status='complete',verification_records=facts))
            if mode in ('assisted_missing','assisted_launcher_failure'):
                manual_selection=last_prepare['parameters']['selection']
                manual_count=4 if 'app-store' in manual_selection['categories'] else len(manual_selection['items'].get('app-store',[]))
                records=[dict(domain='app-store',item_id=str(425264550+i),predicate='installed',conformity='mismatch') for i in range(manual_count)]
                records += [dict(domain='workspace-folders',item_id=str(i+1),predicate='exists',conformity='verified') for i in range(4)]
                verification.update(verdict='differences_detected',verified_count=4,mismatch_count=manual_count,details=dict(verification_records=records))
            if mode=='assisted_deduplicated':
                records=[dict(domain='app-store',item_id=str(425264550+i),predicate='installed',conformity='mismatch') for i in range(1,4)]
                records += [dict(domain=domain,item_id=str(i+1),predicate='installed',conformity='verified') for domain in ['homebrew-casks','workspace-folders'] for i in range(4)]
                verification.update(verdict='differences_detected',verified_count=8,mismatch_count=3,details=dict(verification_records=records))
            if mode=='execute_attention': verification['unverified_count']=1; verification['verdict']='incomplete'
            verification['selected_count']=sum(verification[key] for key in ('verified_count','mismatch_count','unverified_count'))
            verification['details']['status']='complete'
            result=dict(prepared_plan_id=session_id if session else 'a'*64,execution_status='completed',target_mutation_may_have_started=True,publication_occurred=True,verification=verification,warning_count=0,error_count=0)
            if mode=='assisted_launcher_failure':
                verification['details']['operation_records']=[dict(domain='launcher',item_id='scope',action='restore',outcome='failure',reason='launcher_destination_conflict')]
                result.update(code='bootstrap_failed',execution_status='failed',error_count=1)
                emit('failed',result); sys.exit(2)
        else:
            Path('MUTATION_ATTEMPT').write_text(operation)
            emit('failed',dict(code='forbidden_operation')); sys.exit(2)
        emit('result',result)
        if operation=='restore_prepare' and refresh_mode:
            emit('phase_started',{'phase':'preparation'})
            deadline=time.monotonic()+5
            while not refresh_released and time.monotonic()<deadline: time.sleep(0.01)
            if not refresh_released: emit('failed',{'code':'fixture_deadline'}); sys.exit(2)
        emit('completed')
        """, core.appendingPathComponent("fixture.py"))
        let macOS = ["finder", "dock", "windows", "keyboard", "trackpad", "screenshots"].map { "macos-" + $0 }
        let applications = ["homebrew-casks", "app-store", "vscode-extensions"]
        let workspace = ["workspace-folders", "git-repositories"]
        let itemDomains = ["homebrew-packages"] + applications + workspace
        var inventory: [[String: Any]] = itemDomains.map { domain in
            ["domain": domain, "label": Self.finalUXFixtures ? CaptureCategory.title(for: domain) : "Core label " + domain, "selection_mode": "items", "availability": "available", "reason": NSNull(),
             "items": (1...(Self.finalUXFixtures ? (CommandLine.arguments.contains("--preview-appstore-layout-only") ? (["homebrew-casks": 16, "homebrew-packages": 21, "vscode-extensions": 24, "app-store": 15][domain] ?? 4) : (domain == "workspace-folders" ? 104 : domain == "app-store" ? 15 : 4)) : 4)).map { ["item_id": "stable-\(domain)-\($0)", "label": "Core item \($0)"] }]
        }
        inventory += macOS.map { ["domain": $0, "label": "Core label " + $0, "selection_mode": "category", "availability": "available", "reason": NSNull(), "items": []] }
        inventory += [["domain": "ssh-configuration", "label": "SSH Configuration", "selection_mode": "category", "availability": "available", "reason": NSNull(), "items": []],
                      ["domain": "unavailable-area", "label": "Unavailable area", "selection_mode": "category", "availability": "unavailable", "reason": "no_selectable_content", "items": []]]
        inventory.append(["domain": "empty-items", "label": "Empty items", "selection_mode": "items", "availability": "available", "reason": NSNull(), "items": []])
        var groups: [[String: Any]] = [["id": "Applications", "domains": applications], ["id": "Workspace", "domains": workspace],
                                      ["id": "macOS Settings", "domains": macOS], ["id": "SSH Configuration", "domains": ["ssh-configuration"]], ["id": "Other Core group", "domains": ["homebrew-packages", "unavailable-area", "empty-items"]]]
        if CommandLine.arguments.contains("--restore-macos-only") {
            for index in inventory.indices where macOS.contains(inventory[index]["domain"] as? String ?? "") {
                inventory[index]["label"] = CaptureCategory.title(for: inventory[index]["domain"] as! String)
            }
        }
        if sshHostOnly {
            inventory = [["domain": "ssh-configuration", "label": "SSH Configuration", "selection_mode": "items", "availability": "available", "reason": NSNull(),
                          "capture_selected": true, "source_present": true,
                          "items": ["github", "production", "home-server", "test-vps"].enumerated().map { ["item_id": "host-\($0.offset)", "label": $0.element] }],
                         ["domain": "macos-finder", "label": "Finder", "selection_mode": "category", "availability": "available", "reason": NSNull(), "items": []]]
            groups = [["id": "SSH Configuration", "domains": ["ssh-configuration"]], ["id": "macOS Settings", "domains": ["macos-finder"]]]
        }
        if sshResolutionOnly {
            try write("ssh-resolution", core.appendingPathComponent("mode"))
            inventory[0]["items"] = [["item_id": "restore:" + String(repeating: "c", count: 64), "label": "production"]]
            inventory.append(["domain": "homebrew-packages", "label": "Homebrew Packages", "selection_mode": "items", "availability": "available", "reason": NSNull(),
                              "items": (0..<100).map { ["item_id": "restore:" + String(repeating: "d", count: 64) + String($0), "label": "fixture-\($0)"] }])
            groups.append(["id": "Homebrew", "domains": ["homebrew-packages"]])
            try write(repo.appendingPathComponent("modules/migration").path, core.appendingPathComponent("migration-path"))
        }
        let inspection: [String: Any] = ["format_version": 1, "selected_categories": sshHostOnly ? ["ssh-configuration", "macos-finder"] : macOS + ["ssh-configuration"], "selected_item_counts": [:], "secure_component": !Self.finalUXFixtures,
                                        "restore_selection": ["groups": groups, "inventory": inventory]]
        try JSONSerialization.data(withJSONObject: inspection).write(to: core.appendingPathComponent("inspection.json"))
        let logDirectory = root.appendingPathComponent("restore-test-logs", isDirectory: true)
        let trace = JournalTrace()
        let testLogs: OperationLogStore? = refreshCancellationOnly || secureUIOnly || sshHostOnly ? nil :
            OperationLogStore(directory: logDirectory, syncFinishBody: { trace.sync($0) })
        let runtime = CoreRuntime(operationLogs: testLogs)
        let location = CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: [])
        let model = RestoreModel(runtime: runtime, location: location)
        let source = root.appendingPathComponent("sample.mbt")
        if countUIOnly {
            try await shellParentUIChecks(core: core, source: source, python: python, root: root, checkContrast: true); return
        }
        if shellUIOnly {
            try await shellCustomChecks(core: core, source: source, python: python, root: root)
            return
        }
        if shellCustomOnly || !CommandLine.arguments.dropFirst(3).contains(where: { $0.hasSuffix("-only") }) {
            try await shellCustomChecks(core: core, source: source, python: python, root: root)
            try await shellRecoveryCoreChecks(repository: repo, python: python)
            if shellCustomOnly { return }
        }
        if developerOnly || !CommandLine.arguments.dropFirst(3).contains(where: { $0.hasSuffix("-only") }) {
            try await developerSelectionChecks(core: core, source: source, repo: repo, python: python, root: root)
            if developerOnly { return }
        }
        if secureUIOnly {
            try await secureDestinationUIChecks(model, runtime: runtime, core: core, source: source, python: python,
                repository: URL(fileURLWithPath: CommandLine.arguments[1]))
            return
        }
        model.choose(source); await model.waitForCompletion()
        if sshResolutionOnly {
            try await sshResolutionChecks(model, runtime: runtime, core: core)
            return
        }
        if sshHostOnly {
            try await sshHostSelectionChecks(model, runtime: runtime)
            try await realPrepare(repo: repo, python: python, root: root, sshHosts: true)
            return
        }
        if homebrewSetupOnly {
            try write("attention", core.appendingPathComponent("mode"))
            model.selectArea("homebrew-packages", included: true)
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && !model.canRebuild)
            precondition(model.preparation!.readiness.conditions.contains { $0.code == "homebrew_installation_requires_interaction" })
            let selected = model.selection
            let suite = "org.macseed.homebrew-test.restore." + UUID().uuidString
            let preferences = UserDefaults(suiteName: suite)!
            defer { preferences.removePersistentDomain(forName: suite) }
            preferences.set(false, forKey: HomebrewSetupModel.reminderKey)
            var observed = HomebrewObservation.absent
            let setup = HomebrewSetupModel(preferences: preferences, detect: { observed })
            setup.beginSetup(rechecked: { model.refreshPreview() })
            await setup.checkAgain(); await model.waitForCompletion()
            precondition(model.state == .preview && !model.canRebuild, "Reminder suppression cannot hide a Core blocker")
            try write("clean", core.appendingPathComponent("mode"))
            observed = .usable
            await setup.checkAgain(); await model.waitForCompletion()
            precondition(model.state == .preview && model.selection == selected && model.preparation!.readiness.ready)
            let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"))
            precondition(requests.components(separatedBy: "restore_prepare").count - 1 == 3)
            precondition(!requests.contains("restore_execute") && !FileManager.default.fileExists(atPath: core.appendingPathComponent("MUTATION_ATTEMPT").path))
            print("PASS: actual RestoreModel + owned Core fixture transport: missing blocker survives reminders off; setup Check Again issues fresh Prepare, regenerates Preview, preserves selection and never Executes")
            return
        }
        if selectionAccordionOnly {
            try await selectionAccordionChecks(model, runtime: runtime, core: core, source: source)
            try await realPrepare(repo: repo, python: python, root: root)
            return
        }
        precondition(model.state == .review && model.bulkState == .mixed && !model.reviewCancellationNeedsConfirmation)
        // These existing workflow fixtures explicitly exercise the entire eligible scope.
        if !CommandLine.arguments.contains("--review-cancel-only") { model.toggleAll() }
        precondition(model.state == .review && model.areas.count == inventory.count && model.groups.count == 5)
        precondition(model.canPreview)
        precondition(model.inspection?.secureComponent == !Self.finalUXFixtures)
        if !CommandLine.arguments.contains("--review-cancel-only") { precondition(model.selectedAreaCount == 13) }
        if refreshCancellationOnly || CommandLine.arguments.contains("--assisted-appstore-only") {
            try await appStoreRefreshCancellationChecks(model, runtime: runtime, location: location, core: core, source: source)
            if refreshCancellationOnly { return }
            try FileManager.default.moveItem(at: core.appendingPathComponent("requests.jsonl"),
                                            to: core.appendingPathComponent("refresh-cancellation-requests.jsonl"))
            try write("clean", core.appendingPathComponent("mode"))
            model.choose(source); await model.waitForCompletion()
        }
        if Self.finalUXFixtures {
            model.toggleAll()
            model.selectArea("workspace-folders", included: true)
            model.selectArea("app-store", included: true)
            let chosen = model.selection
            let included = RestorePresentationSection.includedAreas(model.areas)
            let sections = RestorePresentationSection.visible(model.groups, inventory: included)
            let displayed = sections.flatMap { $0.areas(in: included) }
            precondition(sections.first?.areas(in: included).map(\.id) == ["app-store", "homebrew-casks", "homebrew-packages", "vscode-extensions"])
            precondition(displayed.filter { $0.id == "app-store" }.count == 1)
            precondition(Set(displayed.map(\.id)) == Set(included.map(\.id)))
            let store = model.areas.first { $0.id == "app-store" }!
            model.selectItem("app-store", item: store.items[0].id, included: false)
            precondition(model.selectionState(store) == .mixed && model.selectedItems["app-store"]?.count == store.items.count - 1)
            model.selectItem("app-store", item: store.items[0].id, included: true)
            precondition(model.selectionState(store) == .all && model.selection == chosen)
            try render(model, runtime, state: "final-selection")
            if CommandLine.arguments.contains("--preview-appstore-layout-only") {
                model.selectArea("workspace-folders", included: false)
                for id in ["homebrew-casks", "homebrew-packages", "vscode-extensions"] { model.selectArea(id, included: true) }
                let selected = model.selection
                for (name, fixture) in [("installed", ["manual": 0]), ("missing", ["manual": 1]), ("unverified", ["unverified": 1])] {
                    var values = fixture; values["layout_preview"] = 1
                    try JSONSerialization.data(withJSONObject: values).write(to: core.appendingPathComponent("ux.json"))
                    try write("ux", core.appendingPathComponent("mode"))
                    model.refreshPreview(); await model.waitForCompletion()
                    precondition(model.state == .preview && model.canRebuild && model.selection == selected)
                    let tasks = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
                    let casks = tasks.automaticDomains.first { $0.id == "homebrew-casks" }!
                    precondition(casks.items.filter { $0.state == .attention }.count == 1)
                    precondition(casks.items.filter { $0.state == .planned }.count == 1)
                    precondition(casks.items.filter { $0.state == .matching }.count == 14)
                    if name == "installed" { try render(model, runtime, state: "layout-expanded-preview", expanded: true) }
                    model.reviewAppStore()
                    precondition(model.showingAppStore && model.appStorePresentation.items.count == 15)
                    precondition(model.appStorePresentation.pending.count == (name == "installed" ? 0 : 1))
                    try render(model, runtime, state: "layout-store-" + name)
                    if name == "unverified" {
                        model.refreshAppStore(); await model.waitForCompletion()
                        precondition(model.showingAppStore && model.state == .preview && model.selection == selected)
                    }
                    model.closeAppStore()
                    precondition(model.selection == selected && model.state == .preview)
                }
                print("PASS: expanded Preview 1 attention/1 planned/14 matching plus 21 packages and 24 extensions; immediate installed/missing/unverified App Store lists; navigation/selection preserved")
                return
            }
            if CommandLine.arguments.contains("--selection-preview-only") {
                for id in ["homebrew-casks", "homebrew-packages", "vscode-extensions"] { model.selectArea(id, included: true) }
                let selected = model.selection
                try JSONSerialization.data(withJSONObject: ["manual": 1, "layout": true]).write(to: core.appendingPathComponent("ux.json"))
                try write("ux", core.appendingPathComponent("mode"))
                model.refreshPreview(); await model.waitForCompletion()
                precondition(model.state == .preview && model.canRebuild)
                try render(model, runtime, state: "layout-preview")
                model.reviewAppStore(); model.closeAppStore()
                precondition(model.selection == selected)
                try write("workspace_dependency_missing", core.appendingPathComponent("mode"))
                model.refreshPreview(); await model.waitForCompletion()
                precondition(model.state == .failed && model.technicalReason == "workspace_dependency_missing")
                precondition(model.failure?.contains("base and parent") == true && !model.canRebuild && model.selection == selected)
                model.back()
                precondition(model.state == .review && model.selection == selected)
                print("PASS: Selection/navigation preserved; explicit Workspace dependency failure explains Review Selection and blocks Rebuild")
                return
            }
            let scenarios: [(String, [String: Any], RestoreExecutionPresentation.Outcome)] = [
                ("successful", [:], .clean),
                ("launcher-failed", ["launcher": true], .failedAfterMutation),
                ("launcher-plus-manual", ["launcher": true, "manual": 1], .failedAfterMutation),
                ("manual-only-outstanding", ["manual": 1], .attention),
                ("all-appstore-installed", [:], .clean),
                ("failed-before-mutation", ["before": true], .failedBeforeMutation),
                ("interrupted", ["interrupted": true], .interrupted),
                ("incomplete-evidence", ["unknown": true], .attention),
                ("partial", ["partial": true], .partial),
                ("stopped", ["stopped": true], .stoppedAfterMutation)]
            for (name, fixture, expected) in scenarios {
                if model.state == .result { model.checkCurrentState(); await model.waitForCompletion() }
                model.selectArea("homebrew-casks", included: false)
                if fixture["partial"] as? Bool == true { model.selectItem("homebrew-casks", item: "stable-homebrew-casks-1", included: true) }
                try JSONSerialization.data(withJSONObject: fixture).write(to: core.appendingPathComponent("ux.json"))
                try write("ux", core.appendingPathComponent("mode"))
                model.refreshPreview(); await model.waitForCompletion()
                precondition(model.state == .preview && model.canRebuild)
                if name == "launcher-plus-manual" { try render(model, runtime, state: "final-preview") }
                model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
                precondition(model.state == .result && model.executionResult?.outcome == expected, name)
                let result = model.executionResult!
                let tasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!, events: model.categoryPresentationEvents,
                    result: result, executing: true, operationProgress: true)
                let summary = RestoreResultSummary(domains: tasks.automaticDomains, result: result, appStore: tasks.appStore)
                precondition(summary.successfulCount == (["failed-before-mutation", "interrupted"].contains(name) ? 0 : 104), name)
                if name == "launcher-plus-manual" {
                    precondition(summary.attentionCount == 2 && summary.automaticAttentionCount == 1 && summary.manualAttentionCount == 1)
                    precondition(summary.issues.map(\.id) == ["launcher:scope", "app-store"])
                    precondition(summary.attentionCaption == "1 rebuild issue · 1 app to install")
                    precondition(RestoreResultContent.message(result: result, summary: summary) == "Macseed Launcher could not be configured.")
                    var independent = summary
                    independent.independentIssueTitles = ["Secure preparation"]
                    precondition(RestoreResultContent.message(result: result, summary: independent)
                        == "Macseed Launcher could not be configured; Secure preparation needs review.")
                }
                if name == "launcher-failed" {
                    precondition(summary.attentionCount == 1)
                    precondition(RestoreVerificationSummary(payload: result.structuredEvidence).requirementsTitle == "Verified",
                        "Execution failure is independent from selected requirement conformity")
                }
                if name == "manual-only-outstanding" {
                    precondition(summary.attentionCount == 1 && summary.automaticAttentionCount == 0)
                    precondition(summary.issues.count == 1 && summary.issues[0].appStore)
                    precondition(RestoreResultContent.heading(outcome: result.outcome, original: result.title, pendingManualWork: true, automaticProblems: false) == "Rebuild Completed")
                }
                if expected == .clean { precondition(summary.issues.isEmpty && summary.attentionCount == 0) }
                if ["failed-before-mutation", "interrupted", "incomplete-evidence"].contains(name) { precondition(summary.attentionCount == nil) }
                if name == "failed-before-mutation" {
                    precondition(RestoreVerificationSummary(payload: result.structuredEvidence).requirementsTitle == "Not confirmed")
                }
                if name == "stopped" { precondition(summary.issues.isEmpty, "Stopping is not an invented failed requirement") }
                if name == "partial" { precondition(summary.issues.filter { $0.id.hasPrefix("homebrew-casks:") }.count == 1) }
                let snapshot = model.selection
                try render(model, runtime, state: "final-" + name)
                precondition(model.selection == snapshot)
                print("PASS: consolidated Result \(name)")
            }
            model.checkCurrentState(); await model.waitForCompletion()
            for id in ["homebrew-casks", "homebrew-packages", "vscode-extensions"] { model.selectArea(id, included: true) }
            try JSONSerialization.data(withJSONObject: ["manual": 1, "launcher": true, "layout": true]).write(to: core.appendingPathComponent("ux.json"))
            model.refreshPreview(); await model.waitForCompletion()
            try render(model, runtime, state: "layout-preview")
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.state == .result && model.executionResult?.outcome == .failedAfterMutation)
            try render(model, runtime, state: "layout-result")
            for id in ["homebrew-casks", "homebrew-packages", "vscode-extensions"] { model.selectArea(id, included: false) }
            model.selectArea("workspace-folders", included: false)
            try JSONSerialization.data(withJSONObject: ["manual": 1]).write(to: core.appendingPathComponent("ux.json"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && !model.canRebuild && !model.hasAutomaticSelection)
            let before = model.selection
            model.reviewAppStore(); model.closeAppStore()
            precondition(model.selection == before && model.source == source)
            try render(model, runtime, state: "final-appstore-only")
            precondition(chosen.items.isEmpty)
            print("PASS: App Store-only selection, navigation, original scope and fixed footer")
            return
        }
        if CommandLine.arguments.contains("--assisted-appstore-only") {
            model.selectGroup(RestoreSelectionPresentation.group(model.eligibleAreas), included: false)
            model.selectArea("app-store", included: true)
            for (mode, expected) in [("assisted_missing", AssistedAppStoreItem.Status.missing),
                                     ("assisted_installed", .installed), ("assisted_unverified", .unverified)] {
                try write(mode, core.appendingPathComponent("mode"))
                model.refreshPreview(); await model.waitForCompletion()
                precondition(model.state == .preview && model.ready && !model.canRebuild && !model.hasAutomaticSelection)
                let plan = model.preparation!, selection = model.selection
                if mode == "assisted_missing" {
                    precondition(plan.readiness.operationRecovery?.eligible == true && !plan.hasComparedExecutableChanges)
                    model.requestRebuild()
                    precondition(model.state == .preview)
                }
                let source = model.source, inspection = model.inspection
                let requestBytes = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
                model.reviewAppStore()
                precondition(model.showingAppStore && model.appStoreSelected)
                precondition(model.appStorePresentation.items.count == 4)
                try render(model, runtime, state: "screen-" + mode)
                model.closeAppStore()
                precondition(!model.showingAppStore && model.preparation?.preparedPlanID == plan.preparedPlanID)
                precondition(model.selection == selection && model.source == source && model.inspection?.restoreSelection?.inventory.count == inspection?.restoreSelection?.inventory.count)
                precondition(try! Data(contentsOf: core.appendingPathComponent("requests.jsonl")) == requestBytes)
                model.reviewAppStore(); model.refreshAppStore(); await model.waitForCompletion()
                precondition(model.showingAppStore && model.selection == selection && model.source == source)
                precondition(model.appStorePresentation.items.allSatisfy { $0.assistedAppStore?.status == expected })
                model.closeAppStore()
                let items = RestoreTaskPresentation(preview: model.preview!, plan: plan).domains.flatMap(\.items)
                precondition(items.allSatisfy { $0.assistedAppStore?.status == expected })
                precondition(items.allSatisfy { ($0.assistedAppStore?.productURL != nil) == (expected != .installed) })
                if let url = items.first?.assistedAppStore?.productURL {
                    let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
                    let evidence = runtime.events.map(\.data)
                    let rows = plan.plan.map { [$0.itemID, $0.action, $0.disposition, $0.reason ?? ""] }
                    for opened in [true, false] {
                        precondition(AppStoreProductButton.open(url, using: { _ in opened }) == opened)
                        precondition(model.preparation?.preparedPlanID == plan.preparedPlanID && model.selection == selection)
                        precondition(model.preparation?.plan.map { [$0.itemID, $0.action, $0.disposition, $0.reason ?? ""] } == rows)
                        precondition(runtime.events.map(\.data) == evidence)
                        precondition(try! Data(contentsOf: core.appendingPathComponent("requests.jsonl")) == requests)
                        let after = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains.flatMap(\.items)
                        precondition(after.allSatisfy { $0.assistedAppStore?.status == expected })
                    }
                }
                try render(model, runtime, state: mode, expanded: true)
                model.selectArea("workspace-folders", included: true)
                model.refreshPreview(); await model.waitForCompletion()
                precondition(model.ready && model.canRebuild)
                precondition(model.hasAutomaticSelection)
                let mixed = RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!)
                precondition(mixed.automaticDomains.map(\.id) == ["workspace-folders"])
                precondition(mixed.counters.count == 1 && mixed.counters[0].state == .planned && mixed.counters[0].count == 1)
                precondition(mixed.automaticDomains.flatMap(\.items).count == 4 && mixed.appStore.items.count == 4)
                precondition(RestorePreviewMetrics.counts(mixed.automaticDomains).changes == 4)
                precondition(RestorePreviewMetrics.counts(mixed.automaticDomains).attention == 0)
                precondition(mixed.automaticAttentionCount == 0)
                precondition(model.preparation?.hasBlockedSelectedWork == false)
                var scopePlan = model.preparation!
                scopePlan.scopeWarnings = ["homebrew-packages"]
                precondition(!scopePlan.hasBlockedSelectedWork && !RestoreTaskPresentation.scopeWarningMessages(scopePlan).isEmpty)
                model.selectArea("workspace-folders", included: false)
            }
            let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"))
            precondition(!requests.contains("restore_execute"))
            // Simulated execution only: automatic outcomes and final manual evidence stay independent.
            try write("assisted_missing", core.appendingPathComponent("mode"))
            model.selectArea("workspace-folders", included: true)
            model.refreshPreview(); await model.waitForCompletion()
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.state == .result && model.executionResult?.outcome == .attention)
            let result = model.executionResult!, selection = model.selection, source = model.source
            let finalTasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                events: model.categoryPresentationEvents, result: result, executing: true, operationProgress: true)
            precondition(finalTasks.appStore.missingCount == 4)
            precondition(finalTasks.automaticDomains.map(\.id) == ["workspace-folders"])
            precondition(RestoreResultSummary(domains: finalTasks.automaticDomains).cards.first { $0.id == "Success" }?.count == 4)
            precondition(RestoreVerificationSummary(payload: result.structuredEvidence).overallResult(outcome: result.outcome) == "Needs Attention")
            model.reviewAppStore()
            precondition(model.appStorePresentation.missingCount == 4)
            model.closeAppStore()
            precondition(model.state == .result && model.executionResult?.operationID == result.operationID)
            try render(model, runtime, state: "assisted-result")
            model.reviewAppStore()
            try write("assisted_installed", core.appendingPathComponent("mode"))
            model.refreshAppStore(); await model.waitForCompletion()
            precondition(model.state == .preview && model.showingAppStore && model.appStorePresentation.allInstalled)
            precondition(model.selection == selection && model.source == source)
            precondition(model.executionResult == nil)
            model.closeAppStore()
            model.selectItem("app-store", item: "stable-app-store-4", included: false)
            let partialSelection = model.selection
            model.refreshPreview(); await model.waitForCompletion()
            model.reviewAppStore(); model.refreshAppStore(); await model.waitForCompletion()
            precondition(model.selection == partialSelection && model.appStorePresentation.items.count == 3)
            precondition(model.appStorePresentation.allInstalled)
            // Failed refresh must not continue displaying confirmed installation from the prior Preview.
            try write("prepare_failure", core.appendingPathComponent("mode"))
            model.refreshAppStore(); await model.waitForCompletion()
            precondition(model.state == .failed && model.appStorePresentation.items.isEmpty && !model.appStorePresentation.allInstalled)
            precondition(model.selection == partialSelection && model.source == source)
            model.closeAppStore()
            precondition(!model.showingAppStore)
            try write("assisted_launcher_failure", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.state == .result && model.executionResult?.outcome == .failedAfterMutation)
            let failed = model.executionResult!
            precondition(failed.globalProblemMessages(knownDomains: ["app-store", "workspace-folders"]).contains { $0.contains("Macseed Launcher could not be restored") && $0.contains("preserved") })
            precondition(model.appStorePresentation.missingCount == 3)
            try render(model, runtime, state: "launcher-failed-manual-pending")
            // Fresh Prepare after Result must keep requested IDs while displaying
            // only Core's effective scope. The mock supplies the same confirmed
            // decision; Core integration tests exercise real offline cache reuse.
            model.checkCurrentState(); await model.waitForCompletion()
            model.selectArea("homebrew-casks", included: true)
            model.selectArea("app-store", included: true)
            try write("assisted_deduplicated", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            let requested = model.canonicalSelection
            precondition(model.preparation?.selection == requested && model.appStorePresentation.items.count == 3)
            precondition(model.selectedItems["app-store"]?.count == 4)
            let effective = model.preparation?.effectiveSelection
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.state == .result && model.executionPlan?.effectiveSelection == effective)
            precondition(model.appStorePresentation.items.count == 3 && model.canonicalSelection == requested)
            model.reviewAppStore(); model.refreshAppStore(); await model.waitForCompletion()
            precondition(model.state == .preview && model.showingAppStore)
            precondition(model.preparation?.effectiveSelection == effective && model.canonicalSelection == requested)
            precondition(model.appStorePresentation.items.count == 3)
            model.closeAppStore()
            model.selectArea("homebrew-casks", included: false)
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.preparation?.effectiveSelection == nil && model.appStorePresentation.items.count == 4)
            await runtime.waitForCompletion()
            precondition(testLogs != nil && runtime.operationLogStore === testLogs)
            let fixtureHistory = try await runtime.operationLogHistory()
            precondition(fixtureHistory.contains { $0.header.operation == .restorePrepare })
            precondition(fixtureHistory.contains { $0.header.operation == .restoreExecute })
            trace.verify(fixtureHistory, in: logDirectory)
            print("PASS: Preview and Execute recorded in the disposable Restore history")
            print("PASS: Result Refresh preserves requested IDs and effective App Store scope; App Store-only restores the full scope")
            print("PASS: Dedicated App Store navigation, refresh, independent automatic outcomes, truthful verification and failed recheck")
            return
        }
        if CommandLine.arguments.contains("--independent-ownership-only") {
            try write("ownership_conflict", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.canRebuild && model.ready)
            let plan = model.preparation!
            precondition(plan.plan.filter { $0.disposition == "planned" }.count == 4)
            let blocked = plan.plan.first { $0.reason == "cask_target_conflict" }!
            precondition(plan.isItemLocalSkip(blocked))
            let item = model.preview!.categories.flatMap(\.items).first { $0.reason == "cask_target_conflict" }!
            precondition(item.action.contains("ownership") && !item.action.contains("System Events"))
            let tasks = RestoreTaskPresentation(preview: model.preview!, plan: plan, events: [])
            let task = tasks.domains.flatMap(\.items).first { $0.item.reason == "cask_target_conflict" }!
            precondition(task.item.action == item.action && task.diagnostic?.technicalDescription.contains("ownership_unproven") == true)
            model.requestRebuild(); precondition(model.state == .confirming)
            try write("execute_ownership_skip", core.appendingPathComponent("mode"))
            model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.executionResult?.outcome == .partial)
            model.choose(source); await model.waitForCompletion()
            try write("attention", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(!model.canRebuild)
            print("PASS: four ready operations plus ownership skip, primary diagnostic, partial Result and global blocker")
            return
        }
        if CommandLine.arguments.contains("--pkg-preparation-only") || CommandLine.arguments.contains("--fix-issues-only") {
            try write("pkg-preparation", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.installerPreparationRows.count == 1)
            let plan = model.preparation!.preparedPlanID
            let requests = core.appendingPathComponent("requests.jsonl")
            let before = try Data(contentsOf: requests)
            await model.checkPrerequisites()
            precondition(model.installerConsent && model.preparation!.preparedPlanID == plan)
            let unchanged = try Data(contentsOf: requests); precondition(unchanged == before)
            model.cancelInstallerPreparation()
            precondition(!model.installerConsent && model.preparation!.preparedPlanID == plan)
            let refused = try Data(contentsOf: requests); precondition(refused == before)
            await model.checkPrerequisites()
            model.confirmInstallerPreparation(); await model.waitForCompletion()
            precondition(model.state == .preview && model.preparation!.preparedPlanID == String(repeating: "d", count: 64))
            precondition(model.installerPreparationRows.isEmpty && !model.installerConsent)
            let sent = try String(contentsOf: requests).split(separator: "\n").map {
                try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
            }
            precondition(sent.allSatisfy { $0["operation"] as? String != "restore_execute" })
            precondition((sent.last!["parameters"] as! [String: Any])["installer_preparations"] as? [String] == [String(repeating: "c", count: 64)])
            model.refreshPreview(); await model.waitForCompletion()
            await model.checkPrerequisites()
            let recorded = try Data(contentsOf: requests)
            model.selectItem("homebrew-casks", item: "stable-homebrew-casks-1", included: false)
            model.confirmInstallerPreparation()
            let stale = try Data(contentsOf: requests); precondition(stale == recorded && !model.installerConsent)
            // One Fix Issues action processes Automation first, then a separate
            // explicit PKG decision. Neither choice grants the other permission.
            for outcome in [RestoreAutomationPermission.Outcome.available, .denied, .unavailable] {
                for approve in [false, true] {
                    try? FileManager.default.removeItem(at: core.appendingPathComponent("automation-fixed"))
                    model.choose(source); await model.waitForCompletion()
                    try write("pkg-and-automation", core.appendingPathComponent("mode"))
                    model.refreshPreview(); await model.waitForCompletion()
                    let retainedID = model.preparation!.preparedPlanID
                    let beforeFix = try Data(contentsOf: requests)
                    var permissionCalls = 0
                    await model.checkPrerequisites(permission: {
                        permissionCalls += 1
                        if outcome == .available { try! write("yes", core.appendingPathComponent("automation-fixed")) }
                        return outcome
                    })
                    precondition(permissionCalls == 1 && model.installerConsent && model.preparation!.preparedPlanID == retainedID)
                    let pending = try Data(contentsOf: requests); precondition(pending == beforeFix)
                    if approve { model.confirmInstallerPreparation() } else { model.cancelInstallerPreparation() }
                    await model.waitForCompletion()
                    precondition(model.state == .preview && !model.installerConsent)
                    precondition(model.installerPreparationRows.isEmpty == approve)
                    precondition(model.preparation!.readiness.conditions.contains { $0.diagnostic?.automationRequirement == true } == (outcome != .available))
                    precondition((model.prerequisiteRetryMessage != nil) == (outcome != .available))
                    let last = try String(contentsOf: requests).split(separator: "\n").last!
                    let request = try JSONSerialization.jsonObject(with: Data(last.utf8)) as! [String: Any]
                    let ids = (request["parameters"] as! [String: Any])["installer_preparations"] as? [String]
                    precondition(ids == (approve ? [String(repeating: "c", count: 64)] : nil))
                }
            }
            model.choose(source); await model.waitForCompletion()
            try write("automation", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.installerPreparationRows.isEmpty)
            await model.checkPrerequisites(permission: {
                try! write("clean", core.appendingPathComponent("mode")); return .available
            })
            await model.waitForCompletion()
            precondition(model.state == .preview && model.preparation!.readiness.ready && !model.installerConsent)
            let allRequests = try String(contentsOf: requests).split(separator: "\n")
            precondition(allRequests.allSatisfy { !$0.contains("restore_execute") })
            print("PASS: Unified fixes: Automation, PKG consent/refusal, both outcomes, errors, stale selection and no Execute")
            return
        }
        if CommandLine.arguments.contains("--restore-macos-only") {
            let group = model.groups.first { $0.id == "macOS Settings" }!
            let otherSelection = Set(model.selection.categories).subtracting(macOS)
            for id in macOS {
                precondition(model.areas.first { $0.id == id }!.selectionMode == "category")
                model.selectArea(id, included: false)
                precondition(model.groupState(group) == .mixed && !model.selection.categories.contains(id))
                precondition(Set(model.selection.categories).intersection(macOS) == Set(macOS).subtracting([id]))
                model.selectArea(id, included: true)
                precondition(model.groupState(group) == .all)
            }
            model.selectGroup(group, included: false)
            precondition(model.groupState(group) == .none && Set(model.selection.categories) == otherSelection)
            model.selectGroup(group, included: true)
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.preparation != nil)
            model.selectArea("macos-finder", included: false)
            precondition(model.state == .review && model.preparation == nil && model.preview == nil)
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && !model.selection.categories.contains("macos-finder"))
            let lines = try String(contentsOf: core.appendingPathComponent("requests.jsonl")).split(separator: "\n")
            let requests = try lines.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
            let prepare = requests.last { $0["operation"] as? String == "restore_prepare" }!
            let parameters = prepare["parameters"] as! [String: Any]
            let selected = parameters["selection"] as! [String: Any]
            precondition(Set(selected["categories"] as! [String]) == Set(model.selection.categories))
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.state == .result)
            model.finish(); model.choose(source); await model.waitForCompletion()
            model.selectArea("macos-finder", included: false)
            _ = NSApplication.shared; NSApp.appearance = NSAppearance(named: .aqua)
            let content = RestoreMacOSSelectionView(model: model, group: group, expansion: .constant(true))
                .modifier(WorkspaceCardSurface()).padding(28).frame(width: 785).background(Color(nsColor: .windowBackgroundColor))
            // AppKit checkbox bridges require NSHostingView rather than ImageRenderer.
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 785, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            host.frame = window.contentView!.bounds
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("Restore-macOS-Selection.png"))
            window.close()
            print("PASS: Six category selections, parent all/mixed/none, independent exclusion, Preview invalidation; native Selection render")
            return
        }
        if CommandLine.arguments.contains("--review-cancel-only") {
            let originalBytes = Data("disposable saved environment bytes".utf8)
            try originalBytes.write(to: source)
            let counts = ["matching": 1, "missing": 0, "differing": 0, "unverified": 0, "unsupported": 0,
                "unresolved": 0, "extra": 0, "unknown_difference": 0]
            let comparison: [String: Any] = ["read_only": true, "publication_occurred": false, "target_mutation_may_have_started": false,
                "comparison": ["status": "complete", "verdict": "no_differences_detected", "also_incomplete": false, "counts": counts],
                "comparison_records": [["record_id": "v:0", "domain": "homebrew-packages", "item_id": "bat", "comparison_kind": "matching", "support": "supported"]],
                "verification": ["status": "complete"], "extra": ["domains": [], "items": []],
                "records": ["status": "complete", "verification_records": [], "coverage_records": [], "operation_records": [], "diagnostics": []]]
            try JSONSerialization.data(withJSONObject: comparison).write(to: core.appendingPathComponent("comparison.json"))
            let status = EnvironmentStatusModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
            status.selectBundle(source); status.compare(); await status.waitForCompletion()
            precondition(status.state == .result && status.presentation?.counts["matching"] == 1)
            let reference = status.reference, statusCounts = status.presentation!.counts, statusID = status.operationID
            let log = core.appendingPathComponent("requests.jsonl")
            func requestBytes() -> Data { try! Data(contentsOf: log) }
            func unchangedStatusAndFile() {
                precondition(status.state == .result && status.reference == reference && status.operationID == statusID && status.presentation?.counts == statusCounts)
                precondition(try! Data(contentsOf: source) == originalBytes)
            }
            let originalRequests = requestBytes()
            precondition(model.canCancelReview && !model.reviewCancellationNeedsConfirmation)
            model.requestReviewCancellation()
            precondition(model.state == .choose && model.source == nil && model.inspection == nil)
            precondition(model.selectedCategories.isEmpty && model.selectedItems.isEmpty && model.preparation == nil && model.preview == nil)
            precondition(model.executionPlan == nil && model.executionPreview == nil && model.failure == nil && model.technicalReason == nil && model.prerequisiteRetryMessage == nil)
            precondition(!model.reviewCancelConfirmation && requestBytes() == originalRequests)
            unchangedStatusAndFile()
            model.choose(source)
            precondition(model.state == .inspecting && !model.canCancelReview)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .inspecting && model.source == source)
            await model.waitForCompletion()
            precondition(model.state == .review && !model.reviewCancellationNeedsConfirmation && requestBytes() != originalRequests)
            let area = model.areas.first(where: \.selectable)!
            model.selectArea(area.id, included: false)
            let dirtySelection = model.selection, dirtyRequests = requestBytes()
            model.requestReviewCancellation()
            precondition(model.reviewCancelConfirmation && model.state == .review && model.selection == dirtySelection)
            model.keepReviewSelection()
            precondition(!model.reviewCancelConfirmation && model.selection == dirtySelection && model.source == source)
            model.confirmReviewCancellation()
            precondition(model.state == .review)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .choose && model.source == nil && model.inspection == nil && requestBytes() == dirtyRequests)
            unchangedStatusAndFile()
            model.choose(source); await model.waitForCompletion()
            model.selectArea(area.id, included: false); model.requestReviewCancellation()
            precondition(model.reviewCancelConfirmation)
            model.choose(source); await model.waitForCompletion()
            precondition(!model.reviewCancelConfirmation && !model.reviewCancellationNeedsConfirmation)
            model.confirmReviewCancellation(); precondition(model.state == .review && model.source == source)
            // Shared-runtime activity also blocks Review cancellation, even when owned by Status.
            status.compare()
            precondition(runtime.isActive && !model.canCancelReview)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .review && model.source == source)
            await status.waitForCompletion()
            let refreshedStatusID = status.operationID
            precondition(status.state == .result && status.reference == reference && status.presentation?.counts == statusCounts)
            model.refreshPreview()
            precondition(model.state == .preparing && !model.canCancelReview)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            await model.waitForCompletion()
            precondition(model.state == .preview && model.preparation != nil && model.reviewCancellationNeedsConfirmation)
            let preparedID = model.preparation!.preparedPlanID, previewRequests = requestBytes()
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .preview && model.preparation?.preparedPlanID == preparedID && requestBytes() == previewRequests)
            model.requestRebuild()
            precondition(model.state == .confirming && !model.canCancelReview)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .confirming && model.preparation?.preparedPlanID == preparedID)
            model.cancelRebuildConfirmation()
            try write("execute_stop_before", core.appendingPathComponent("mode"))
            model.requestRebuild(); model.confirmRebuild()
            precondition(model.state == .rebuilding && !model.canCancelReview)
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .rebuilding && model.source == source)
            model.requestStop(); model.confirmStop(); await model.waitForCompletion()
            precondition(model.state == .result)
            let result = model.executionResult
            model.requestReviewCancellation(); model.confirmReviewCancellation()
            precondition(model.state == .result && model.executionResult?.title == result?.title)
            model.finish()
            try write("clean", core.appendingPathComponent("mode"))
            model.choose(source); await model.waitForCompletion()
            precondition(model.state == .review && !model.reviewCancellationNeedsConfirmation && model.preparation == nil && model.preview == nil)
            precondition(status.reference == reference && status.operationID == refreshedStatusID && status.state == .result && status.presentation?.counts == statusCounts)
            precondition(try! Data(contentsOf: source) == originalBytes)
            // Third and final control render: real Review view and fixed footer.
            _ = NSApplication.shared
            let content = VStack(spacing: 0) {
                ScrollView { RestoreView(model: model, runtime: runtime, showsSelectionActions: false).padding(28) }
                Divider()
                RestoreSelectionActions(status: model.selectionSummary, canPreview: model.canPreview, preview: {}, reviewModel: model)
                    .modifier(WorkspaceFooterPadding())
            }.frame(width: 785, height: 850).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 785, height: 850), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; host.frame = window.contentView!.bounds
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("FinalCorrections-Restore-Selection.png"))
            window.close()
            print("PASS: Review Cancel/reset, discard/keep confirmation, session ownership, active/inspect/prepare/preview/confirm/rebuild/result guards, Bundle/Status preservation and fresh reinspection; one native render")
            return
        }
        if CommandLine.arguments.contains("--status-handoff-only") {
            let navigation = ProductionNavigation()
            navigation.task = .status
            let log = core.appendingPathComponent("requests.jsonl")
            func requests() -> [[String: Any]] {
                try! String(contentsOf: log).split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
            }
            let originalSelection = model.selection
            let originalRequests = requests().count
            navigation.reviewInRestore(source, restore: model)
            precondition(navigation.task == .restore && model.state == .review)
            precondition(requests().count == originalRequests)
            precondition(model.selection.categories == originalSelection.categories && model.selection.items == originalSelection.items)
            navigation.task = .status
            let replacement = root.appendingPathComponent("different.mbt")
            navigation.reviewInRestore(replacement, restore: model)
            precondition(navigation.pendingRestoreBundle == replacement && navigation.task == .status && model.source == source)
            navigation.cancelRestoreReplacement()
            precondition(model.source == source && model.state == .review && navigation.task == .status)
            navigation.reviewInRestore(replacement, restore: model)
            navigation.confirmRestoreReplacement(replacement, restore: model)
            precondition(navigation.task == .restore && model.source == replacement && model.state == .inspecting)
            let blockedSource = model.source
            navigation.task = .status
            navigation.reviewInRestore(source, restore: model)
            precondition(navigation.task == .status && model.source == blockedSource && navigation.pendingRestoreBundle == nil)
            await model.waitForCompletion()
            precondition(model.state == .review)
            let replacementRequests = requests().dropFirst(originalRequests)
            precondition(replacementRequests.map { $0["operation"] as! String } == ["capabilities", "bundle_inspect"])
            precondition((replacementRequests.last!["parameters"] as! [String: Any])["path"] as? String == replacement.path)
            try write("safe", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview)
            let planID = model.preparation!.preparedPlanID
            let previewSelection = model.selection
            let previewRequests = requests().count
            navigation.reviewInRestore(replacement, restore: model)
            precondition(model.state == .preview && model.preparation?.preparedPlanID == planID)
            precondition(model.selection.categories == previewSelection.categories && model.selection.items == previewSelection.items)
            precondition(requests().count == previewRequests)
            model.requestRebuild()
            precondition(model.state == .confirming)
            navigation.task = .status
            navigation.reviewInRestore(source, restore: model)
            precondition(navigation.task == .status && navigation.pendingRestoreBundle == nil && model.preparation?.preparedPlanID == planID)
            model.cancelRebuildConfirmation()
            let fresh = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
            navigation.reviewInRestore(source, restore: fresh)
            await fresh.waitForCompletion()
            precondition(fresh.source == source && fresh.state == .review && fresh.preparation == nil)
            try write("bundle_invalid", core.appendingPathComponent("mode"))
            navigation.task = .status
            navigation.reviewInRestore(replacement, restore: fresh)
            navigation.confirmRestoreReplacement(replacement, restore: fresh)
            await fresh.waitForCompletion()
            precondition(fresh.state == .failed && fresh.preview == nil && fresh.preparation == nil)
            precondition(requests().allSatisfy { $0["operation"] as? String != "restore_execute" && $0["operation"] as? String != "environment_compare" })
            print("PASS: Status handoff preserves Review/Preview, confirms replacement, blocks active/confirming Restore and only starts independent inspection")
            return
        }
        if CommandLine.arguments.contains("--plan-session-only") {
            func prepare(_ mode: String = "session") async throws {
                try write(mode, core.appendingPathComponent("mode"))
                model.refreshPreview()
                precondition(!model.canRebuild && model.preparation == nil)
                await model.waitForCompletion()
                precondition(model.canRebuild)
            }
            func execute() async throws {
                let id = model.preparation!.preparedPlanID
                try write("session", core.appendingPathComponent("mode"))
                model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
                precondition(model.executionPlan?.preparedPlanID == id && model.executionResult?.outcome == .clean)
                model.checkCurrentState(); await model.waitForCompletion()
            }
            try await prepare(); try await execute()
            try await prepare()
            try write("session-evidence-window", core.appendingPathComponent("mode"))
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(runtime.historyTruncated)
            precondition(!runtime.events.contains { $0.type == "verification_record" })
            precondition(model.categoryPresentationEvents.contains { $0.type == "verification_record" })
            model.checkCurrentState(); await model.waitForCompletion()
            try await prepare(); let first = model.preparation!.preparedPlanID
            try await prepare(); precondition(model.preparation!.preparedPlanID != first)
            try await execute()
            try write("automation", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            await model.checkPrerequisites(permission: {
                try! write("session", core.appendingPathComponent("mode")); return .available
            })
            await model.waitForCompletion()
            precondition(model.prerequisiteRetryMessage == nil && model.canRebuild)
            try await prepare(); try await execute()
            try await prepare("session-delay")
            let latest = model.preparation!.preparedPlanID
            try write("session-delay", core.appendingPathComponent("mode"))
            model.refreshPreview()
            let pending = model.waitForCompletion
            model.refreshPreview(); model.requestRebuild()
            precondition(model.state == .preparing && !model.canRebuild)
            await pending()
            precondition(model.preparation!.preparedPlanID != latest)
            let finalID = model.preparation!.preparedPlanID
            try await Task.sleep(nanoseconds: 200_000_000)
            precondition(model.preparation!.preparedPlanID == finalID)
            try await execute()
            try write("session-automation", core.appendingPathComponent("mode"))
            model.refreshPreview(); await model.waitForCompletion()
            precondition(!model.canRebuild && model.preparation!.readiness.conditions.contains { $0.diagnostic?.automationRequirement == true })
            await model.checkPrerequisites(permission: { .denied })
            await model.waitForCompletion()
            precondition(model.prerequisiteRetryMessage!.contains("Privacy & Security → Automation"))
            await model.checkPrerequisites(permission: {
                try! write("session-skip", core.appendingPathComponent("mode")); return .available
            })
            await model.waitForCompletion()
            precondition(model.prerequisiteRetryMessage == nil && model.canRebuild)
            precondition(!model.preparation!.readiness.conditions.contains { $0.diagnostic?.automationRequirement == true })
            precondition(model.preparation!.plan.contains { $0.reason == "cask_execution_requirements_unsupported" })
            try write("clean", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            try write("execute_stale", core.appendingPathComponent("mode"))
            model.requestRebuild(); model.confirmRebuild(); await model.waitForCompletion()
            precondition(model.executionResult?.outcome == .failedBeforeMutation)
            precondition(model.executionResult?.title == "Rebuild Plan Is Outdated")
            let notRun = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                events: runtime.events, result: model.executionResult!, operationProgress: true)
            precondition(notRun.domains.allSatisfy { $0.executionStatus == .notRun && $0.executionStatus.tone == .neutral })
            let summary = RestoreVerificationSummary(payload: model.executionResult!.structuredEvidence)
            precondition(summary.title == "Verification Not Run" && summary.mismatch == nil && summary.unverified == nil && summary.unresolved == nil)
            // Each required pre-mutation fact is necessary; a failure alone is not Not Run.
            for key in ["code", "execution_status", "target_mutation_may_have_started", "verification"] {
                var changed = model.executionResult!.structuredEvidence!
                changed.removeValue(forKey: key)
                let changedResult = RestoreExecutionPresentation(runtime: runtime, payload: changed, expectedID: model.executionPlan!.preparedPlanID)
                let changedTasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                    result: changedResult, operationProgress: true)
                precondition(changedTasks.domains.allSatisfy { $0.executionStatus != .notRun })
            }
            let performed = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1,
                "operation_id": "performed", "sequence": 1, "type": "operation_record",
                "data": ["domain": "homebrew-casks", "item_id": "1", "action": "install", "outcome": "success"]]))
            let mixed = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                events: [performed], result: model.executionResult!, operationProgress: true)
            precondition(mixed.domains.first { $0.id == "homebrew-casks" }!.executionStatus == .unverified)

            precondition(model.executionResult!.message.contains("No changes were made by this Rebuild attempt."))
            precondition(model.executionResult!.diagnosticReport.contains("stale_plan"))
            precondition(model.executionResult!.diagnosticReport.contains("Core recomputed ID:"))
            precondition(model.executionResult!.diagnosticReport.contains("Execute requested ID:"))

            // With a synthetic source path, Prepare fits but the Execute ID crosses the limit.
            let size = try CoreRequest(.restorePrepare(path: "/x.mbt", disabledGroups: [], includeSecure: false,
                selection: model.selection)).wire().request.count
            let longSource = URL(fileURLWithPath: "/" + String(repeating: "x", count: 4051 - size) + ".mbt")
            model.choose(longSource); await model.waitForCompletion()
            model.toggleAll()
            try await prepare()
            let prepared = model.preparation!, preview = model.preview!
            let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            model.requestRebuild()
            precondition(model.state == .failed && model.technicalReason == "request_too_large")
            let oversized = CoreRequest(.restoreExecute(path: longSource.path, disabledGroups: [], includeSecure: false,
                preparedID: prepared.preparedPlanID, selection: model.selection))
            runtime.start(oversized, location: location)
            await runtime.waitForCompletion()
            precondition(runtime.termination?.processLaunched == false && runtime.error == .requestTooLarge && runtime.events.isEmpty)
            let rejected = RestoreExecutionPresentation(runtime: runtime, payload: nil, expectedID: prepared.preparedPlanID)
            precondition(rejected.failedBeforeLaunch && rejected.outcome == .failedBeforeMutation)
            let tasks = RestoreTaskPresentation(preview: preview, plan: prepared, result: rejected, operationProgress: true)
            precondition(!tasks.domains.isEmpty && tasks.domains.allSatisfy { $0.executionStatus == .notRun })
            let failedSummary = RestoreResultSummary(domains: tasks.domains, result: rejected, appStore: tasks.appStore)
            precondition(RestoreResultContent.message(result: rejected, summary: failedSummary).contains("Rebuild did not start"))
            precondition(try! Data(contentsOf: core.appendingPathComponent("requests.jsonl")) == requests)
            print("PASS: oversized Execute rejected before confirmation, no launch or mutation, all categories Not Run")
            print("PASS: Same-session Prepare/Refresh/Check Again/Execute use latest IDs; overlapping Refresh is blocked; stale-plan UX and independent warnings remain")
            return
        }
        try render(model, runtime, state: "selection")
        try render(model, runtime, state: "selection", expanded: true)
        try render(model, runtime, state: "macOS-settings", settingsOnly: true)
        let initialSelection = model.selection
        precondition(model.selectionCategoryCounts.fully == model.areas.filter(\.selectable).count)
        precondition(model.selectionCategoryCounts.partially == 0 && model.selectionCategoryCounts.notSelected == 0)
        let itemArea = model.areas.first { $0.selectable && $0.items.count > 1 }!
        model.selectItem(itemArea.id, item: itemArea.items[0].id, included: false)
        precondition(model.selectionCategoryCounts.partially == 1)
        model.selectArea(itemArea.id, included: false)
        precondition(model.selectionCategoryCounts.notSelected == 1 && model.selectionCategoryCounts.partially == 0)
        model.selectArea(itemArea.id, included: true)
        precondition(model.selection == initialSelection)
        let summaryMacOSGroup = model.groups.first { $0.id == "macOS Settings" }!
        model.selectArea(summaryMacOSGroup.domains[0], included: false)
        precondition(model.groupState(summaryMacOSGroup) == .mixed && model.selectionCategoryCounts.notSelected == 1)
        model.selectGroup(summaryMacOSGroup, included: true)
        precondition(model.selection == initialSelection)

        for id in applications + workspace {
            model.selectArea(id, included: false)
            precondition(!model.selection.categories.contains(id))
            model.selectArea(id, included: true)
        }
        let presentationGroups = model.groups + [CoreRestoreInspection.Group(id: "Homebrew", domains: ["homebrew-packages"])]
        let sections = RestorePresentationSection.project(presentationGroups)
        precondition(sections.map(\.id) == ["Applications & Tools", "Settings", "Git", "SSH Configuration", "Workspace", "Shell", "Other Findings"])
        precondition(sections[0].areas(in: model.areas).map(\.id) == ["app-store", "homebrew-casks", "homebrew-packages", "vscode-extensions"])
        precondition(sections[1].groups.map(\.id) == ["macOS Settings"])
        precondition(sections[4].areas(in: model.areas).map(\.id) == workspace)
        let projectedIDs = sections.flatMap { $0.areas(in: model.areas).map(\.id) }
        precondition(Set(projectedIDs) == Set(model.areas.map(\.id)))
        precondition(projectedIDs.count == Set(projectedIDs).count)
        precondition(sections.last!.areas(in: model.areas).contains { $0.id == "unavailable-area" })

        precondition(RestorePresentationSection.project(presentationGroups.reversed()).map(\.id) == sections.map(\.id))
        for id in applications + workspace + ["homebrew-packages"] {
            let area = model.areas.first { $0.id == id }!
            model.selectItem(id, item: area.items[0].id, included: false)
            precondition(model.selectionState(area) == .mixed && model.selection.items[id]?.count == 3)
            model.selectArea(id, included: true)
        }
        let shellGroup = CoreRestoreInspection.Group(id: "Shell", domains: ["unavailable-area"])
        let visibleGroups = presentationGroups + [shellGroup]
        var absent = model.areas.first { $0.id == "unavailable-area" }!
        absent.sourcePresent = false
        var presentEmpty = absent
        presentEmpty.sourcePresent = true
        precondition(RestorePresentationSection.includedAreas([absent]).isEmpty)
        precondition(RestorePresentationSection.includedAreas([presentEmpty]).count == 1)
        var presentUnsupported = presentEmpty
        presentUnsupported = CoreRestoreInspection.Area(domain: "unsupported-test", label: "Unsupported", selectionMode: "category", availability: "unsupported", sourcePresent: true, reason: "unsupported", items: [])
        precondition(RestorePresentationSection.includedAreas([presentUnsupported]).count == 1)
        var inventoryOnly = presentEmpty
        inventoryOnly.captureSelected = false
        precondition(RestorePresentationSection.includedAreas([inventoryOnly]).isEmpty)
        var wholeSelected = presentEmpty
        wholeSelected.captureSelected = true
        precondition(RestorePresentationSection.includedAreas([wholeSelected]).count == 1)
        presentUnsupported.captureSelected = true
        precondition(RestorePresentationSection.includedAreas([presentUnsupported]).count == 1)
        let selectedError = CoreRestoreInspection.Area(domain: "error-test", label: "Error", selectionMode: "items", availability: "unavailable", sourcePresent: true, captureSelected: true, reason: "observation_error", items: [])
        precondition(RestorePresentationSection.includedAreas([selectedError]).first?.reason == "observation_error")
        let selectedItemsArea = model.areas.first { $0.selectionMode == "items" && !$0.items.isEmpty }!
        precondition(RestorePresentationSection.includedAreas([selectedItemsArea]).count == 1)
        let inventoryBefore = model.areas.map(\.id)
        let selectionBefore = model.canonicalSelection
        let visible = RestorePresentationSection.visible(visibleGroups, inventory: model.areas)
        precondition(visible.contains { $0.id == "Shell" }, "Unknown presence must not hide unavailable state")
        precondition(visible.contains { $0.id == "Settings" } && visible.contains { $0.id == "Applications & Tools" })
        let availableShell = CoreRestoreInspection.Group(id: "Shell", domains: ["ssh-configuration", "unavailable-area"])
        precondition(RestorePresentationSection.visible([availableShell], inventory: model.areas).map(\.id) == ["SSH Configuration", "Shell"])
        precondition(model.areas.map(\.id) == inventoryBefore && model.canonicalSelection == selectionBefore)
        precondition(model.areas.first { $0.id == "unavailable-area" }?.reason == "no_selectable_content")
        let macOSGroup = model.groups.first { $0.id == "macOS Settings" }!
        model.selectArea("macos-dock", included: false)
        precondition(model.groupState(macOSGroup) == .mixed && model.selectedAreaCount == 12)
        model.selectGroup(macOSGroup, included: false); precondition(model.groupState(macOSGroup) == .none && model.selectionSummary == "Some items excluded")
        model.selectGroup(macOSGroup, included: true)
        precondition(model.groupState(macOSGroup) == .all
                     && model.selectionSummary == (Self.finalUXFixtures ? "Everything selected" : "Some items excluded"))
        model.selectItem("macos-dock", item: "invented", included: false)
        precondition(model.selectedCategories.contains("macos-dock"))
        let packages = model.areas.first { $0.id == "homebrew-packages" }!
        model.selectItem(packages.id, item: packages.items[0].id, included: false)
        precondition(model.selectionSummary == "Some items excluded")
        precondition(model.selectionState(packages) == .mixed && model.selection.items[packages.id]?.count == 3)
        model.selectArea("unavailable-area", included: true); precondition(!model.selection.categories.contains("unavailable-area"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.ready && model.preparation?.preparedPlanID == String(repeating: "a", count: 64))
        try render(model, runtime, state: "preview")
        try render(model, runtime, state: "preview", expanded: true)

        precondition(model.preview?.categories.first { $0.id == packages.id }?.items.first?.title == "Core item 2")
        let productPreview = model.preview!
        precondition(productPreview.sections.map(\.id) == ["Applications & Tools", "Settings", "SSH Configuration", "Workspace"])
        let settingsRows = productPreview.sections.first { $0.id == "Settings" }!.rows
        precondition(settingsRows.count == 1 && settingsRows[0].id == "macOS Settings")
        precondition(settingsRows[0].items.count == macOS.count)
        precondition(RestorePreviewPresentation.state(settingsRows[0]) == "Changes Planned")
        precondition(RestorePreviewPresentation.summary(changes: 0, matches: 122, attention: 1) == "0 changes · 122 already match · 1 needs attention")
        precondition(RestorePreviewPresentation.summary(changes: 1, matches: 1, attention: 2) == "1 change · 1 already matches · 2 need attention")
        let matching = DisplayCategory(id: "matches", title: "Matches", symbol: "checkmark.circle", items: [DisplayItem(id: "match", title: "Item", status: .matching, action: "Already Matches")])
        precondition(RestorePreviewPresentation.state(matching) == "Already Matches")
        for status in [DisplayStatus.unverified, .unsupported, .attention, .unresolved] {
            let aggregate = DisplayCategory(id: "macOS Settings", title: "macOS Settings", symbol: "slider.horizontal.3", items: settingsRows[0].items + [DisplayItem(id: "attention", title: "Detail", status: status, action: "Needs Attention")])
            precondition(RestorePreviewPresentation.state(aggregate) == "Needs Attention")
        }
        precondition(RestorePreviewPresentation.readyText(action: "install") == "Ready to Install")
        precondition(RestorePreviewPresentation.readyText(action: "set_preference") == "Ready to Change")
        precondition(RestorePreviewPresentation.readyText(action: "create_directory") == "Ready to Create")
        precondition(RestorePreviewPresentation.readyText(action: "unknown") == "Ready to Restore")
        precondition(settingsRows[0].items.allSatisfy { $0.restoreReadyText == "Ready to Change" })
        func event(_ domain: String, _ state: String, item: String = "scope", action: String = "restore") throws -> CoreEvent {
            try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "test", "sequence": 1,
                "type": "execution_event", "data": ["domain": domain, "state": state, "item_id": item, "action": action]]))
        }
        let frozen = RestoreProgressRow.freeze(preview: productPreview, plan: model.preparation!)
        let taskPreview = RestoreTaskPresentation(preview: productPreview, plan: model.preparation!)
        let taskIDs = taskPreview.domains.map(\.id)
        precondition(Set(taskIDs).count == taskIDs.count)
        // This fixture places packages in an unknown group, outside projected sections.
        // The dedicated Homebrew presentation fixture above covers both real domains.
        precondition(taskIDs.contains("homebrew-casks"))
        precondition(!taskIDs.contains("homebrew"))
        precondition(taskPreview.counters.reduce(0) { $0 + $1.count } == taskPreview.automaticDomains.count)
        let taskWorking = RestoreTaskPresentation(preview: productPreview, plan: model.preparation!,
            events: [try event("homebrew-casks", "started")], executing: true)
        precondition(taskWorking.domains.map(\.id) == taskIDs)
        precondition(taskWorking.domains.first { $0.id == "homebrew-casks" }?.state == .working)
        precondition(frozen.map(\.id) == productPreview.sections.flatMap(\.rows).map(\.id))
        precondition(frozen.allSatisfy { $0.project(events: []).status == .waiting })
        let casks = frozen.first { $0.id == "homebrew-casks" }!
        let packageRow = frozen.first { $0.id == "vscode-extensions" }!
        var events = [try event(packageRow.id, "started"), try event(casks.id, "started")]
        precondition(casks.project(events: events).status == .working && packageRow.project(events: events).status == .working)
        precondition(frozen.map { $0.project(events: events).id } == frozen.map(\.id))
        events.append(try event(casks.id, "changed", item: "one-item"))
        precondition(casks.project(events: events).status == .working)
        events.append(try event(casks.id, "changed"))
        precondition(casks.project(events: events).action == "OK")
        events.append(try event("verification", "started"))
        precondition(RestoreProgressRow.phase(events: events, mutationPossible: true) == "Verifying restored environment…")
        precondition(casks.project(events: events).action == "OK" && frozen.count == productPreview.sections.flatMap(\.rows).count)
        precondition(packageRow.project(events: events).status == .working)
        events.append(try event(packageRow.id, "failed"))
        events.append(try event(packageRow.id, "changed"))
        precondition(packageRow.project(events: events).status == .attention)
        precondition(RestoreProgressRow.phase(events: [], mutationPossible: false) == "Preparing rebuild…")
        precondition(RestoreProgressRow.phase(events: [], mutationPossible: true) == "Rebuilding environment…")
        let settingsProgress = frozen.first { $0.id == "macOS Settings" }!
        let oneSettingEvent = try event(macOS[0], "changed")
        let allSettingsEvents = try macOS.map { try event($0, "changed") }
        precondition(settingsProgress.project(events: [oneSettingEvent]).status != .complete)
        precondition(settingsProgress.project(events: allSettingsEvents).action == "OK")
        for (domain, item, name) in [("homebrew-casks", "appcleaner", "AppCleaner"),
                                     ("homebrew-packages", "tree", "tree"),
                                     ("vscode-extensions", "anthropic.claude-code", "anthropic.claude-code")] {
            let row = RestoreProgressRow(id: domain, title: domain, domains: [domain], hasAttention: false,
                                         itemNames: [domain: [item: name, "next": "Next Item"]])
            var activityEvents = [try event(domain, "applying", item: item, action: "install")]
            precondition(row.project(events: activityEvents).restoreActivity == "Installing \(name)…")
            activityEvents.append(try event("another-domain", "applying", item: "other", action: "install"))
            precondition(row.project(events: activityEvents).restoreActivity == "Installing \(name)…")
            activityEvents.append(try event(domain, "changed", item: item))
            precondition(row.project(events: activityEvents).restoreActivity == nil)
            activityEvents.append(try event(domain, "applying", item: "next", action: "install"))
            precondition(row.project(events: activityEvents).restoreActivity == "Installing Next Item…")
            activityEvents.append(try event(domain, "applying", item: "opaque:unknown", action: "install"))
            precondition(row.project(events: activityEvents).restoreActivity == nil)
            activityEvents.append(try event(domain, "applying", item: item, action: "unknown"))
            precondition(row.project(events: activityEvents).restoreActivity == nil)
        }
        let knownActivity = try event(casks.id, "applying", item: "1", action: "install")
        precondition(casks.project(events: [knownActivity]).restoreActivity == "Installing Core item 1…")
        let completedItem = try CoreEvent(line: JSONSerialization.data(withJSONObject: ["protocol_version": 1, "operation_id": "test", "sequence": 2,
            "type": "operation_record", "data": ["domain": casks.id, "item_id": "1", "outcome": "success"]]))
        precondition(casks.project(events: [knownActivity, completedItem]).restoreActivity == nil)
        func normalize(_ operations: [[String: Any]], _ verificationRecords: [[String: Any]], lifecycle: [CoreEvent] = []) throws -> RestoreResultFindings {
            let raw: [String: Any] = ["code": "bootstrap_failed", "verification": ["verdict": "differences_detected", "details": [
                "operation_records": operations, "verification_records": verificationRecords]]]
            let payload = try JSONDecoder().decode(CoreJSON.self, from: JSONSerialization.data(withJSONObject: raw)).object
            return RestoreResultFindings(payload: payload, events: lifecycle, catalog: model.inspection!.restoreSelection, verified: false)
        }
        let failedCask: [String: Any] = ["domain": "homebrew-casks", "item_id": "appcleaner", "action": "install", "outcome": "failure", "reason": "install_failed"]
        let aggregateFailure: [String: Any] = ["domain": "bootstrap", "item_id": "scope", "action": "restore", "outcome": "failure", "reason": "bootstrap_failed"]
        let mismatch: [String: Any] = ["domain": "homebrew-casks", "item_id": "appcleaner", "conformity": "mismatch"]
        let normalized = try normalize([failedCask, failedCask, aggregateFailure], [mismatch, mismatch], lifecycle: [try event("homebrew-casks", "failed")])
        let expectedFindingReasons = [
            "homebrew-casks:appcleaner:install:install_failed": "install_failed",
            "bootstrap:scope:restore:bootstrap_failed": "bootstrap_failed",
            "homebrew-casks:scope::failed": "failed",
        ]
        precondition(normalized.findings.count == expectedFindingReasons.count)
        precondition(Set(normalized.findings.map(\.id)) == Set(expectedFindingReasons.keys))
        precondition(normalized.findings.allSatisfy {
            $0.status == .attention && $0.reason == expectedFindingReasons[$0.id]
        })
        precondition(normalized.details.filter { $0.reason == "install_failed" }.count == 1)
        precondition(normalized.details.filter { $0.reason == "mismatch" }.count == 1)
        precondition(normalized.details.filter { $0.reason == "bootstrap_failed" }.count == 1)
        precondition(normalized.details.contains { $0.title == "Rebuild" && $0.reason == "bootstrap_failed" })
        precondition(normalized.details.filter { $0.reason == "differences_detected" }.count == 1)
        let failedExtension: [String: Any] = ["domain": "vscode-extensions", "item_id": "extension", "action": "install", "outcome": "failure", "reason": "install_failed"]
        let secondSpecificEvent = try event("homebrew-casks", "blocked", item: "other-item")
        let specificFailures = try normalize([failedCask], [], lifecycle: [secondSpecificEvent])
        precondition(specificFailures.details.contains { $0.reason == "blocked" })
        let distinct = try normalize([failedCask, failedExtension], [mismatch])
        precondition(distinct.findings.count == 2 && Set(distinct.findings.map(\.id)) == [
            "homebrew-casks:appcleaner:install:install_failed",
            "vscode-extensions:extension:install:install_failed",
        ])
        precondition(distinct.findings.allSatisfy { $0.status == .attention && $0.reason == "install_failed" })
        var anotherFailure = failedCask; anotherFailure["reason"] = "authorization_required"
        let sameArea = try normalize([failedCask, anotherFailure], [mismatch])
        precondition(sameArea.findings.count == 2 && Set(sameArea.findings.map(\.id)) == [
            "homebrew-casks:appcleaner:install:install_failed",
            "homebrew-casks:appcleaner:install:authorization_required",
        ])
        precondition(sameArea.findings.allSatisfy { $0.status == .attention })
        precondition(Set(sameArea.findings.compactMap(\.reason)) == ["install_failed", "authorization_required"])
        precondition(sameArea.details.filter { $0.reason == "authorization_required" }.count == 1)
        let uncertain = try normalize([], [["domain": "homebrew-casks", "conformity": "unverified"]])
        precondition(uncertain.findings.count == 1 && uncertain.findings[0].status == .unverified)
        print("PASS: Structured active items, identity fallback, completion/replacement, concurrent domains and semantic result normalization")
        model.selectItem(packages.id, item: packages.items[0].id, included: true)
        precondition(model.preparation == nil && model.preview == nil && model.state == .review)
        try write("attention", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && !model.ready && model.preparation?.readiness.conditions.first?.status == "external_action_required")
        try render(model, runtime, state: "needs-attention")

        let projected = model.preview!.categories.first { $0.id == packages.id }!.items
        precondition(projected.map(\.action).contains("Already Matches") && projected.map(\.action).contains("Will install"))
        precondition(projected.contains { $0.action.hasPrefix("Conflict:") } && projected.contains { $0.requiresAttention })
        let attentionScope = RestoreProgressRow.freeze(preview: model.preview!, plan: model.preparation!)
        precondition(attentionScope.first { $0.id == "homebrew-casks" }?.project(events: []).status == .attention)
        let oldOperation = runtime.operationID
        try write("safe", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        precondition(runtime.operationID != oldOperation && model.ready && model.preparation?.preparedPlanID == String(repeating: "b", count: 64))
        precondition(model.preparation?.readiness.conditions.first?.status == "safely_satisfiable")
        for mode in ["satisfied", "unsupported_condition"] {
            try write(mode, core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.ready == (mode == "satisfied"))
        }
        model.back(); precondition(model.state == .review && model.preparation == nil && model.bulkState == .all)
        model.toggleAll(); precondition(model.selectedAreaCount == 0 && !model.canPreview && model.selectionSummary == "Nothing selected")
        model.toggleAll()
        precondition(model.bulkState == .all
                     && model.selectionSummary == (Self.finalUXFixtures ? "Everything selected" : "Some items excluded"))
        for mode in ["prepare_failure", "wrong_selection", "interrupted"] {
            try write(mode, core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .failed && model.preparation == nil && model.preview == nil)
        }
        try write("slow", core.appendingPathComponent("mode")); model.refreshPreview()
        for _ in 0..<100 { if runtime.isActive && runtime.currentPhase == "preparation" { break }; try await Task.sleep(nanoseconds: 20_000_000) }
        model.cancel(); await model.waitForCompletion()
        precondition(model.state == .cancelled && model.preparation == nil && model.preview == nil)
        model.refreshPreview(); model.cancel(); await model.waitForCompletion()
        precondition(model.state == .cancelled && model.preparation == nil)
        for mode in ["old_core", "bundle_invalid", "unsupported_bundle"] {
            try write(mode, core.appendingPathComponent("mode")); model.choose(root.appendingPathComponent("another.mbt")); await model.waitForCompletion()
            precondition(model.state == .failed && model.inspection == nil && model.preparation == nil)
        }
        try write("clean", core.appendingPathComponent("mode")); model.choose(source); await model.waitForCompletion()
        model.refreshPreview(); await model.waitForCompletion()
        model.choose(root.appendingPathComponent("changed.mbt"))
        precondition(model.preparation == nil && model.preview == nil)
        await model.waitForCompletion()
        let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8).split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        precondition(requests.allSatisfy { ["capabilities", "bundle_inspect", "restore_prepare"].contains($0["operation"] as! String) })
        precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("MUTATION_ATTEMPT").path))
        print("PASS: Capability/inventory, independent areas/groups/items, stable selection IDs, whole/subset requests, Preview correlation/readiness, invalidation, cancellation/interruption and no Execute")
        try write("automation", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(!model.canRebuild && model.prerequisiteRetryMessage == nil)
        let blockedAutomationID = model.preparation!.preparedPlanID
        let retryRequestsBefore = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        await model.checkPrerequisites(permission: { .denied })
        await model.waitForCompletion()
        precondition(model.prerequisiteRetryMessage != nil && !model.canRebuild && model.preparation!.preparedPlanID == blockedAutomationID)
        let deniedRequests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        precondition(deniedRequests.split(separator: "\n").count == retryRequestsBefore.split(separator: "\n").count + 1)
        var permissionCalls = 0
        await model.checkPrerequisites(permission: {
            permissionCalls += 1
            try! write("clean", core.appendingPathComponent("mode"))
            return .available
        })
        await model.waitForCompletion()
        precondition(permissionCalls == 1 && model.canRebuild && model.prerequisiteRetryMessage == nil)
        let retryRequestsAfter = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        precondition(retryRequestsAfter.split(separator: "\n").count == retryRequestsBefore.split(separator: "\n").count + 2)
        print("PASS: Actionable Automation denial preserves fail-closed Preview; user retry performs one Prepare after access")
        // A fresh Bundle inspection leaves Advanced OFF. This fixture explicitly
        // needs SSH in scope to exercise its prerequisite blocker.
        model.selectArea("ssh-configuration", included: true)
        try write("scoped_ssh", core.appendingPathComponent("mode"))
        model.refreshPreview(); await model.waitForCompletion()
        precondition(!model.canRebuild && model.preparation!.readiness.conditions.contains { $0.code == "ssh_configuration_not_ready" })
        func prepareRequests() throws -> [[String: Any]] {
            try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8)
                .split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
                .filter { $0["operation"] as? String == "restore_prepare" }
        }
        let prepareCount = try prepareRequests().count
        let sshRequestParameters = try prepareRequests().last!["parameters"] as! [String: Any]
        let sshRequestSelection = sshRequestParameters["selection"] as! [String: Any]
        precondition((sshRequestSelection["categories"] as! [String]).contains("ssh-configuration"))
        precondition(model.preparation!.selection.categories.contains("ssh-configuration"))
        let sshPlanID = model.preparation!.preparedPlanID
        let selectedMetrics = RestorePreviewMetrics.counts(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains)
        model.selectPreviewDomain("ssh-configuration", included: false)
        precondition(model.previewNeedsRefresh && !model.canRebuild && model.state == .preview)
        precondition(model.preparation!.preparedPlanID == sshPlanID && model.preview != nil)
        model.selectPreviewDomain("homebrew-casks", included: false)
        model.selectPreviewDomain("homebrew-casks", included: true)
        await Task.yield()
        let countAfterEdits = try prepareRequests().count
        precondition(countAfterEdits == prepareCount)
        model.requestRebuild(); precondition(model.state == .preview)
        let finalDraft = model.canonicalSelection
        model.refreshPreview(); await model.waitForCompletion()
        precondition((try? prepareRequests().count) == prepareCount + 1)
        precondition(model.preparation!.selection == finalDraft && !model.previewNeedsRefresh)
        precondition(model.canRebuild && !model.preparation!.selection.categories.contains("ssh-configuration"))
        precondition(model.preparation!.preparedPlanID != sshPlanID)
        precondition(!model.preparation!.readiness.conditions.contains { $0.domain == "ssh-configuration" })
        let unselectedMetrics = RestorePreviewMetrics.counts(RestoreTaskPresentation(preview: model.preview!, plan: model.preparation!).domains)
        precondition(unselectedMetrics.changes + unselectedMetrics.attention + unselectedMetrics.matching == selectedMetrics.changes + selectedMetrics.attention + selectedMetrics.matching - 1)
        precondition(model.preparation!.plan.filter { $0.domain == "homebrew-casks" && $0.disposition == "planned" }.count == 3)
        precondition(model.preparation!.readiness.conditions.contains { $0.isItemLocal })
        model.selectPreviewDomain("ssh-configuration", included: true)
        precondition(model.previewNeedsRefresh && !model.canRebuild)
        model.selectPreviewDomain("ssh-configuration", included: false)
        precondition(!model.previewNeedsRefresh && model.canRebuild)
        precondition((try? prepareRequests().count) == prepareCount + 1)
        model.selectPreviewDomain("ssh-configuration", included: true)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(!model.canRebuild && model.preparation!.readiness.conditions.contains { $0.code == "ssh_configuration_not_ready" })
        model.selectPreviewDomain("ssh-configuration", included: false)
        try write("no_changes", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        precondition(!model.canRebuild && !model.preparation!.hasExecutableChanges)
        precondition(model.preparation!.plan.allSatisfy { $0.disposition == "satisfied" })
        model.back()
        if model.bulkState != .all { model.toggleAll() }
        model.toggleAll(); model.selectArea("ssh-configuration", included: true)
        try write("scoped_ssh", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        model.selectPreviewDomain("ssh-configuration", included: false)
        precondition(model.state == .preview && model.selectedAreaCount == 0 && !model.canRebuild)
        precondition(model.previewNeedsRefresh && model.preparation != nil && model.preview != nil && !model.canPreview)
        model.back(); model.toggleAll(); try write("clean", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        print("PASS: Draft checkbox edits make zero Prepare calls; one explicit refresh binds final selection; SSH re-entry, item skips, selected metrics and no-op eligibility")
        for mode in ["item_local", "only_item_local"] {
            try write(mode, core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.ready)
            precondition(model.canRebuild == (mode == "item_local"))
            precondition(model.preview!.categories.first { $0.id == "homebrew-casks" }!.items.contains {
                $0.status == .attention && $0.reason == "cask_execution_requirements_unsupported"
            })
            precondition(model.preparation!.readiness.conditions.first!.isItemLocal)
        }
        try write("forged_item_local", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .failed && !model.canRebuild)
        for mode in ["no_changes", "attention"] {
            try write(mode, core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            precondition(!model.canRebuild)
            if mode == "no_changes" {
                precondition(RestoreProgressRow.freeze(preview: model.preview!, plan: model.preparation!).isEmpty)
            }
            model.requestRebuild(); precondition(model.state == .preview)
        }
        try write("mixed_progress", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
        let mixedScope = RestoreProgressRow.freeze(preview: model.preview!, plan: model.preparation!)
        precondition(!mixedScope.contains { $0.id == "app-store" || $0.id == "ssh-configuration" })
        let matchingEvents = [try event("app-store", "started"), try event("app-store", "already_satisfied")]
        precondition(mixedScope.map { $0.project(events: matchingEvents).id } == mixedScope.map(\.id))
        precondition(mixedScope.allSatisfy { $0.project(events: matchingEvents).status == .waiting })
        let outcomes: [(String, RestoreExecutionPresentation.Outcome)] = [
            ("execute_clean", .clean), ("execute_partial", .failedAfterMutation), ("execute_item_skip", .partial), ("execute_attention", .attention),
            ("execute_fail_before", .failedBeforeMutation), ("execute_fail_after", .failedAfterMutation),
            ("execute_stale", .failedBeforeMutation), ("execute_interrupted", .interrupted), ("execute_missing_result", .interrupted),
            ("execute_stop_before", .stoppedBeforeMutation), ("execute_stop_after", .stoppedAfterMutation)]
        for (mode, outcome) in outcomes {
            try write("clean", core.appendingPathComponent("mode")); model.refreshPreview(); await model.waitForCompletion()
            precondition(model.canRebuild)
            let id = model.preparation!.preparedPlanID
            let progressIDs = RestoreProgressRow.freeze(preview: model.preview!, plan: model.preparation!).map(\.id)
            model.requestRebuild(); precondition(model.state == .confirming && !runtime.isActive)
            model.cancelRebuildConfirmation(); precondition(model.canRebuild && model.preparation?.preparedPlanID == id)
            model.requestRebuild()
            try write(mode, core.appendingPathComponent("mode")); model.confirmRebuild()
            precondition(model.executionActivities.map(\.id) == progressIDs && model.executionActivities.allSatisfy { $0.status == .waiting })
            let operation = runtime.operationID
            model.confirmRebuild(); model.choose(source); model.back()
            precondition(runtime.operationID == operation && model.state == .rebuilding)
            if mode.hasPrefix("execute_stop") {
                for _ in 0..<100 { if runtime.currentPhase != nil { break }; try await Task.sleep(nanoseconds: 20_000_000) }
                // This fixture has a TERM handler, not a graceful control channel.
                // Exercise the explicit Force Stop confirmation for that boundary.
                precondition(!runtime.homebrewGracefulSupported)
                model.requestForceStop()
                precondition(model.stopConfirmation && model.forceStopConfirmation && runtime.isActive && !runtime.stopping)
                model.requestForceStop(); precondition(model.stopConfirmation && !runtime.stopping)
                if mode == "execute_stop_after" {
                    precondition(model.mutationPossible)
                    model.dismissStopConfirmation(); precondition(runtime.isActive)
                    model.requestForceStop()
                }
                model.confirmStop(); model.confirmStop()
                precondition(!model.stopConfirmation)
            }
            if mode == "execute_clean" { model.requestStop() }
            await model.waitForCompletion()
            precondition(!model.stopConfirmation)
            model.confirmStop(); model.requestStop()
            precondition(!runtime.stopping && !model.stopConfirmation)
            precondition(model.state == .result && model.executionResult?.outcome == outcome,
                "\(mode): state=\(model.state), outcome=\(String(describing: model.executionResult?.outcome)), failure=\(model.failure ?? "none")")
            precondition(model.executionStartedAt != nil && model.executionFinishedAt != nil)
            precondition(model.executionFinishedAt! >= model.executionStartedAt!)
            let tasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!,
                events: runtime.events, result: model.executionResult!)
            precondition(tasks.domains.map(\.id) == taskIDs)
            precondition(tasks.counters.reduce(0) { $0 + $1.count } == tasks.automaticDomains.count)
            if mode == "execute_clean" {
                precondition(tasks.domains.allSatisfy { $0.state == .completed })
                let compact = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!, events: runtime.events, result: model.executionResult!, operationProgress: true)
                precondition(compact.domains.allSatisfy { [.completed, .matching].contains($0.executionStatus) })
                precondition(model.executionResult!.title == "Rebuild Completed")
                precondition(model.executionResult!.message.hasPrefix("Your selected environment has been restored and verified."))
                precondition(model.executionResult!.findings.isEmpty)
            }
            if mode == "execute_partial" {
                precondition(tasks.domains.first { $0.id == "homebrew-casks" }?.state == .failed)
                precondition(tasks.domains.first { $0.id == "homebrew-casks" }?.items.contains { $0.item.reason == "item_stalled_timeout" } == true)
            }
            if mode == "execute_item_skip" {
                precondition(tasks.domains.first { $0.id == "homebrew-casks" }?.items.contains { $0.state == .skipped } == true)
                precondition(tasks.domains.first { $0.id == "homebrew-casks" }?.items.contains { $0.item.reason == "cask_execution_requirements_unsupported" } == true)
                var payload = model.executionResult!.structuredEvidence!
                var verification = payload["verification"]!.object!
                var evidence = verification["details"]!.object!
                let casks = model.executionPlan!.plan.filter { $0.domain == "homebrew-casks" }
                evidence["operation_records"] = .array(casks.map { row in
                    .object(["domain": .string(row.domain), "item_id": .string(row.itemID), "action": .string(row.action),
                        "outcome": .string(row.itemID == "1" ? "skipped" : "success"),
                        "reason": row.itemID == "1" ? .string("cask_execution_requirements_unsupported") : .null])
                })
                evidence["verification_records"] = .array(casks.map { row in
                    .object(["domain": .string(row.domain), "item_id": .string(row.itemID),
                        "conformity": .string(row.itemID == "1" ? "unverified" : "verified")])
                })
                verification["details"] = .object(evidence); payload["verification"] = .object(verification)
                let mixed = RestoreExecutionPresentation(runtime: runtime, payload: payload, expectedID: id,
                    catalog: model.inspection?.restoreSelection)
                let mixedTasks = RestoreTaskPresentation(preview: model.executionPreview!, plan: model.executionPlan!, result: mixed)
                let homebrew = mixedTasks.domains.first { $0.id == "homebrew-casks" }!
                precondition(homebrew.state == .partial)
                precondition(homebrew.items.first { $0.item.reason == "cask_execution_requirements_unsupported" }?.state == .skipped)
                precondition(homebrew.items.contains { $0.state == .completed })
                precondition(mixedTasks.domains.map(\.id) == taskIDs)
            }
            if mode == "execute_interrupted" || mode == "execute_missing_result" {
                precondition(!tasks.domains.contains { $0.state == .completed })
            }
            precondition(model.executionActivities.map(\.id) == progressIDs)
            precondition(!model.executionActivities.contains { $0.status == .complete })
            if mode == "execute_partial" {
                let result = model.executionResult!
                precondition(result.title == "Rebuild Failed")
                precondition(result.findings.count == 1 && result.findings[0].title == "Core item 1")
                precondition(result.findings[0].action == "Download stalled. Check your network or VPN and try again.")
                precondition(result.details.contains { $0.action == "Rebuild could not complete." })
                precondition(result.details.contains { $0.reason == "item_stalled_timeout" })
            }
            if mode == "execute_item_skip" {
                precondition(model.executionResult!.title == "Partial Rebuild")
                precondition(!model.executionResult!.details.contains { $0.action == "Rebuild could not complete." })
                precondition(model.executionResult!.details.contains { $0.reason == "differences_detected" })
                precondition(model.executionResult!.details.contains { $0.reason == "cask_execution_requirements_unsupported" })
                precondition(model.executionResult!.findings.contains {
                    $0.title == "Core item 1" && $0.status == .attention && $0.reason == "cask_execution_requirements_unsupported"
                })
            }
            precondition(model.preparation == nil && !model.canRebuild)
            try write("clean", core.appendingPathComponent("mode")); model.checkCurrentState(); await model.waitForCompletion()
            precondition(model.state == .preview && model.canRebuild)
        }
        print("PASS: Stage 16G eligibility, confirmation, fine Execute request, ownership, zero-change, explicit Force Stop with handled fixture cancellation, failure/interruption and Verification outcomes; fixtures only")
        if !CommandLine.arguments.contains("--fixtures-only") { try await realPrepare(repo: repo, python: python, root: root) }
    }

    @MainActor static func realPrepare(repo: URL, python: URL, root: URL, sshHosts: Bool = false) async throws {
        let setup = root.appendingPathComponent("setup.py")
        try write("""
        import sys, shutil
        from pathlib import Path
        repo=Path(sys.argv[1]); root=Path(sys.argv[2]); core=root/'real-core'; core.mkdir()
        ssh_hosts=sys.argv[3]=='ssh'
        shutil.copytree(repo/'modules',core/'modules'); shutil.copy2(repo/'bootstrap.sh',core/'bootstrap.sh')
        (core/'config').mkdir(); shutil.copy2(repo/'config/toolkit.conf',core/'config/toolkit.conf')
        home=root/'real-home'; home.mkdir(); tools=root/'tools'; tools.mkdir()
        for name,body in [('curl','exit 0'),('xcode-select','exit 0'),('sw_vers','echo 99'),('sudo','exit 99'),('age','exit 99')]:
            p=tools/name; p.write_text('#!/bin/bash\\n'+body+'\\n'); p.chmod(0o700)
        sys.path.insert(0,str(repo/'modules/bundle')); import bundle
        stage=root/'source'; stage.mkdir()
        flags={name:False for name in bundle.CATEGORY_FLAGS}
        raw='[categories]\\n'+''.join(name+'="false"\\n' for name in flags)
        raw+=''.join('\\n['+name+']\\n'+('Projects\\nOther\\n' if name=='workspace-folders' else '') for name in bundle.ITEMS)
        if ssh_hosts:
            raw=raw.replace('ssh-configuration="false"','ssh-configuration="true"')
            payload=''.join('Host '+name+'\\n    HostName '+name+'.invalid\\n' for name in ['github','production','home-server','test-vps'])
            bundle.write_file(stage/'generated/ssh/config.snapshot',('# toolkit-ssh-snapshot: 1\\n# status: ready\\n# excluded-profiles: 0\\n\\n'+payload).encode())
        bundle.write_file(stage/'blueprint.conf',raw.encode())
        bundle.write_file(stage/'generated/workspace/folders.conf',b'Projects|workspace\\nOther|workspace\\n')
        bundle.pack(stage,root/'real.mbt','/Users/fixture-source')
        """, setup)
        let process = Process(); process.executableURL = python; process.arguments = ["-B", setup.path, repo.path, root.path, sshHosts ? "ssh" : "workspace"]
        try process.run(); process.waitUntilExit(); precondition(process.terminationStatus == 0)
        let home = root.appendingPathComponent("real-home")
        let core = root.appendingPathComponent("real-core")
        let original = try Data(contentsOf: root.appendingPathComponent("real.mbt"))
        let testLogs: OperationLogStore? = sshHosts ? nil :
            OperationLogStore(directory: root.appendingPathComponent("prepare-test-logs", isDirectory: true))
        let runtime = CoreRuntime(operationLogs: testLogs)
        let model = RestoreModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [root.appendingPathComponent("tools")]))
        model.choose(root.appendingPathComponent("real.mbt")); await model.waitForCompletion()
        precondition(model.state == .review, "Real inspection failed: \(model.failure ?? "")")
        if sshHosts {
            let ssh = model.areas.first { $0.id == "ssh-configuration" }!
            precondition(ssh.selectionMode == "items" && ssh.items.map(\.label) == ["github", "production", "home-server", "test-vps"])
            precondition(model.selectionState(ssh) == .none && !model.includeSecure)
            for item in ssh.items.prefix(2) { model.selectItem(ssh.id, item: item.id, included: true) }
            model.refreshPreview(); await model.waitForCompletion()
            precondition(model.state == .preview && model.ready, "Real SSH Prepare failed: \(model.failure ?? "")")
            precondition(model.preparation?.selection == model.canonicalSelection && model.preparation?.selectedItemCounts[ssh.id] == 2)
            precondition(model.preparation?.plan.count == 1 && model.preparation?.plan.first?.domain == ssh.id)
            precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".ssh").path))
            precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("config/generated").path))
            let after = try Data(contentsOf: root.appendingPathComponent("real.mbt"))
            precondition(after == original)
            model.selectItem(ssh.id, item: ssh.items[2].id, included: true)
            precondition(model.preparation == nil && model.preview == nil && !model.canRebuild)
            print("PASS: Swift → validated Bundle Host inventory → exact production SSH Preview subset, no publication or target mutation")
            return
        }
        precondition(model.selectedAreaCount == 0 && !model.canPreview && !model.reviewCancellationNeedsConfirmation)
        precondition(model.selectionAreas.map(\.id) == ["workspace-folders"])
        let area = model.areas.first { $0.id == "workspace-folders" }!
        model.selectItem(area.id, item: area.items[1].id, included: true)
        model.refreshPreview(); await model.waitForCompletion()
        precondition(model.state == .preview && model.ready, "Real Prepare failed: \(model.failure ?? "")")
        precondition(model.preparation?.plan.count == 1 && model.preparation?.plan.first?.selectionItemID == area.items[1].id)
        precondition(model.preview?.categories.first?.items.first?.title == area.items[1].label)
        precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Other").path))
        precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Projects").path))
        precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("config/generated").path))
        precondition(!FileManager.default.fileExists(atPath: core.appendingPathComponent("config/blueprint.conf").path))
        let after = try Data(contentsOf: root.appendingPathComponent("real.mbt"))
        precondition(after == original)
        precondition(runtime.operation == .restorePrepare)
        print("PASS: Swift → real bundle_inspect → stable subset → production Rebuild Preview, no target/config/Bundle mutation")
    }
}
