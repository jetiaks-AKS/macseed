import Foundation
import AppKit
import SwiftUI
import Vision

@main struct CaptureTests {
    @MainActor static func shellConfirmationUICheck(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventory = core.appendingPathComponent("inventory.json"), scripts = core.appendingPathComponent("shell-scripts.json")
        let saved = try Data(contentsOf: inventory), savedScripts = try? Data(contentsOf: scripts)
        defer {
            try! saved.write(to: inventory)
            if let savedScripts { try! savedScripts.write(to: scripts) } else { try? FileManager.default.removeItem(at: scripts) }
        }
        let ids = ["alias", "function"].flatMap { kind in (1...3).map { "shell-" + kind + ":" + String(format: "%064x", $0) } }
        let items = zip(ids, ["first", "second", "third", "one", "two", "three"]).map { ["item_id": $0, "label": $1] }
        let rows: [Object] = [["domain": "shell-zsh", "selection_mode": "items", "status": "present", "reason": NSNull(), "items": items]]
        try JSONSerialization.data(withJSONObject: rows).write(to: inventory)
        try JSONSerialization.data(withJSONObject: [["path": "Scripts/linked", "alias_ids": [ids[0]]],
            ["path": "Scripts/manual", "alias_ids": []]]).write(to: scripts)
        model.scan(); await model.waitForCompletion()
        model.selectCategory("shell-zsh", included: true)
        model.selectAllShellScripts(included: true); await model.waitForCompletion()
        model.prepare(destination: root.appendingPathComponent("eight-items.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 8, "Prepared eight items: \(model.state), \(String(describing: model.failure)), \(model.selectedItemCount)")
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID, ShellCommandPresentation.scriptsID])
            .subtracting(["shell-zsh"])
        try render(model, runtime, state: "b4-confirmation", tree: tree)
        model.editSelection()
    }

    @MainActor static func starshipConfirmationCheck(core: URL, root: URL, python: URL) async throws {
        let isolated = root.appendingPathComponent("starship-confirmation-core")
        try FileManager.default.copyItem(at: core, to: isolated)
        let ids = ["shell-starship-init:", "shell-starship-config:", "shell-variable:"].map { $0 + String(repeating: "a", count: 64) }
        let labels = ["Initialize Starship", "Prompt configuration", "EDITOR"]
        let items: [Object] = zip(ids, labels).map { id, label in
            ["item_id": id, "label": label, "environment": ["context": "Interactive shells", "origin": ".zshrc",
                "explanation": "Fixture", "capture_only": false]]
        }
        let rows: [Object] = [["domain": "shell-zsh", "selection_mode": "items", "status": "present", "reason": NSNull(), "items": items]]
        try JSONSerialization.data(withJSONObject: rows).write(to: isolated.appendingPathComponent("inventory.json"))
        try write("starship", isolated.appendingPathComponent("mode"))
        let runtime = CoreRuntime(operationLogs: nil)
        let location = CoreLocation(root: isolated, python: python, home: root, temporaryBase: root, toolDirectories: [])
        let model = CaptureModel(runtime: runtime, location: location)
        runtime.start(CoreRequest(.capabilities), location: location); await runtime.waitForCompletion()
        precondition(runtime.starshipSupported)
        model.scan(); await model.waitForCompletion()
        precondition(model.integrationItems.count == 2 && model.selectedItemCount == 0)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(Set(model.selection.items["shell-zsh"] ?? []) == Set(ids))
        model.prepare(destination: root.appendingPathComponent("starship.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 3)
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", DeveloperSelectionGroup.integrationsID, DeveloperSelectionGroup.starshipID])
        try render(model, runtime, state: "starship-confirmation", tree: tree)
        let additions: [Object] = ["fzf", "zoxide"].map { name in
            ["item_id": "shell-" + name + "-init:" + String(repeating: "b", count: 64), "label": "Initialize " + name,
             "environment": ["context": "Interactive shells", "origin": ".zshrc", "explanation": "Fixture", "capture_only": false]]
        }
        var mixed = rows
        mixed[0]["items"] = items + additions
        try JSONSerialization.data(withJSONObject: mixed).write(to: isolated.appendingPathComponent("inventory.json"))
        model.editSelection()
        model.scan(); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true)
        precondition(Set(model.selection.items["shell-zsh"] ?? []) == Set(ids + additions.compactMap { $0["item_id"] as? String }))
        precondition(model.integrationItems.count == 4 && model.environmentItems.count == 1 && model.shellParentConsent == nil)
        let selection = CoreCaptureSelection(categories: [], items: ["shell-zsh": model.integrationItems.map(\.itemID)], secureIdentities: [])
        let tasks = CaptureTaskPresentation(categories: model.categories, selection: selection, phase: .confirmation)
        for expanded in [false, true] {
            let groups: Set<String> = expanded ? [DeveloperSelectionGroup.shell.id, DeveloperSelectionGroup.integrationsID] : [DeveloperSelectionGroup.shell.id]
            let view = TaskDomainList(domains: tasks.domains, stateTitles: [.planned: "Ready to Save"], compactReadyItems: true,
                captureHierarchy: true, expansion: .constant(groups))
            let text = try lifecycleText(view, width: 985).lowercased()
            precondition(text.contains("shell integrations") && !text.contains("4 items included"), text)
            precondition(text.components(separatedBy: "ready to save").count - 1 == (expanded ? 5 : 2), text)
            precondition(text.components(separatedBy: "2 items included").count - 1 == (expanded ? 1 : 0), text)
            precondition(text.components(separatedBy: "1 item included").count - 1 == (expanded ? 2 : 0), text)
        }
        print("PASS: mixed Starship Capture Confirmation")
    }

    @MainActor static func environmentSelectionCheck(model: CaptureModel, core: URL, root: URL) async throws {
        let inventory = core.appendingPathComponent("inventory.json")
        let original = try Data(contentsOf: inventory)
        defer { try? original.write(to: inventory) }
        let mode = core.appendingPathComponent("mode")
        let originalMode = try Data(contentsOf: mode)
        defer { try? originalMode.write(to: mode) }
        let location = CoreLocation(root: core, python: URL(fileURLWithPath: CommandLine.arguments[2]),
                                    home: root, temporaryBase: root, toolDirectories: [])
        try write("legacy_capture", mode)
        model.runtime.start(CoreRequest(.capabilities), location: location); await model.runtime.waitForCompletion()
        precondition(model.runtime.environmentCaptureSupported == false)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.environmentItems.isEmpty)
        try write("environment_recovery", mode)
        model.runtime.start(CoreRequest(.capabilities), location: location); await model.runtime.waitForCompletion()
        precondition(model.runtime.environmentCaptureSupported == true)
        let id = "shell-variable:" + String(repeating: "a", count: 64)
        let alias = "shell-alias:" + String(repeating: "b", count: 64)
        let label = "EDITOR — Preferred text editor"
        let details: [String: Any] = ["explanation": "Sets the preferred editor.", "context": "Interactive shells",
                                      "origin": ".zshrc", "capture_only": false]
        let rows: [[String: Any]] = [["domain": "shell-zsh", "status": "present", "reason": NSNull(), "selection_mode": "items",
            "items": [["item_id": id, "label": label, "environment": details], ["item_id": alias, "label": "ll"]]]]
        try JSONSerialization.data(withJSONObject: rows).write(to: inventory)
        model.scan(); await model.waitForCompletion()
        precondition(model.environmentItems.map(\.label) == [label] && model.environmentItems.first?.environment?.origin == ".zshrc")
        precondition(model.developerGroupState(.shell) == .none && model.environmentSelectionState == .none)
        model.selectEnvironmentItems(included: true)
        precondition(model.selection.items["shell-zsh"] == [id] && model.environmentSelectionState == .all)
        precondition(model.developerGroupState(.shell) == .mixed && model.developerGroupState(.shell, commandsOnly: true) == .none)
        model.selectDeveloperGroup(.shell, included: false)
        precondition(model.environmentSelectionState == .none && model.selectedItemCount == 0)
        model.selectDeveloperGroup(.shell, included: true)
        precondition(Set(model.selection.items["shell-zsh"] ?? []) == [alias, id] && model.shellParentConsent == nil)
        precondition(model.developerGroupState(.shell, commandsOnly: true) == .all)
        precondition(CaptureReviewPresentation.selectionLabel(model.categories.first { $0.id == "shell-zsh" }!.customCommands, model: model) == "1 of 1 selected")
        precondition(model.developerGroupState(.shell) == .all && model.environmentSelectionState == .all)
        let renders = CommandLine.arguments.contains("--environment-only") && !CommandLine.arguments.contains("--no-renders")
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID, "shell-environment"])
        if renders {
            try await environmentInfo(model, tree: tree, label: label)
            try render(model, model.runtime, state: "environment-mixed", tree: tree)
        }
        model.selectShellParent(included: false)
        precondition(model.selection.items["shell-zsh"] == [id] && model.selectedItemCount == 1)
        precondition(model.developerGroupState(.shell) == .mixed && model.developerGroupState(.shell, commandsOnly: true) == .none)
        model.prepare(destination: root.appendingPathComponent("variables.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 1)
        if renders { try render(model, model.runtime, state: "environment-confirmation", tree: tree) }
        model.create(); await model.waitForCompletion()
        precondition(model.publication?.bundle.restoreSupported == true && model.publication?.bundle.requiredFeatures?["shell-state"] == 2)
        if renders {
            try render(model, model.runtime, state: "environment-result", scrollToBottom: true, tree: tree)
            let many = (1...40).map { index in
                ["item_id": "shell-variable:" + String(format: "%064x", index),
                 "label": "PROJECT_BUILD_DIRECTORY_\(index) — Custom shell variable", "environment": details] as Object
            }
            var list = rows[0]
            list["items"] = many
            try JSONSerialization.data(withJSONObject: [list]).write(to: inventory)
            model.scan(); await model.waitForCompletion()
            precondition(model.environmentItems.count == 40 && model.selectedItemCount == 0)
            let items = model.environmentItems
            model.selectItem("shell-zsh", item: items[0].itemID, included: true)
            precondition(model.environmentSelectionState == .mixed && model.developerGroupState(.shell) == .mixed)
            precondition(model.environmentSelectedCount == 1 && model.authorizedShellScripts.isEmpty)
            clickShellCheckbox("Select Shell", state: .mixed, model: model, runtime: model.runtime, tree: tree)
            precondition(model.shellParentConsent == nil && model.selectedItemCount == 0)
            clickShellCheckbox("Select Shell", state: .off, model: model, runtime: model.runtime, tree: tree)
            precondition(model.developerGroupState(.shell) == .all && model.environmentSelectedCount == 40)
            precondition(model.selection.items["shell-zsh"] == items.map(\.itemID).sorted() && model.selection.secureIdentities.isEmpty)
            model.selectEnvironmentItems(included: false)
            precondition(model.developerGroupState(.shell) == .none && model.selectedItemCount == 0)
            try render(model, model.runtime, state: "environment-long-list", scrollToBottom: true, tree: tree)
        }
        let scripts = core.appendingPathComponent("shell-scripts.json")
        let originalScripts = try? Data(contentsOf: scripts)
        defer {
            if let originalScripts { try? originalScripts.write(to: scripts) }
            else { try? FileManager.default.removeItem(at: scripts) }
        }
        try JSONSerialization.data(withJSONObject: [["path": ".local/bin/example", "alias_ids": [alias]]]).write(to: scripts)
        try JSONSerialization.data(withJSONObject: rows).write(to: inventory)
        model.scan(); await model.waitForCompletion()
        let script = model.shellScriptCandidates[0].id
        model.selectItem("shell-zsh", item: id, included: true)
        let previous = model.selection
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.map(\.id) == [script] && model.selection == previous)
        model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
        precondition(model.selection == previous && model.authorizedShellScripts.isEmpty)
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.selection.items["shell-zsh"] == [alias, id] && model.authorizedShellScripts.isEmpty)
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
        await model.waitForCompletion()
        precondition(model.developerGroupState(.shell) == .all && model.authorizedShellScripts == [script])
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent == nil)
        model.selectDeveloperGroup(.shell, included: false)
        precondition(model.selectedItemCount == 0 && model.shellParentConsent == nil)
        model.selectShellParent(included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.selection.items["shell-zsh"] == [alias] && model.environmentSelectionState == .none)
        try FileManager.default.removeItem(at: scripts)
        if renders {
            let vscode = "vscode-extensions"
            try JSONSerialization.data(withJSONObject: rows + [row(vscode, mode: "items", items: ["fixture.extension"])]).write(to: inventory)
            model.scan(); await model.waitForCompletion()
            model.selectEnvironmentItems(included: true)
            model.selectCategory(vscode, included: true)
            model.prepare(destination: root.appendingPathComponent("alignment.mbt")); await model.waitForCompletion()
            precondition(model.state == .confirmation && model.selectedItemCount == 2)
            try render(model, model.runtime, state: "environment-alignment",
                tree: tree.union(CaptureHierarchy.disclosureIDs([vscode], scope: .ordinary)))
        }
        try write("environment_excluded", mode)
        try JSONSerialization.data(withJSONObject: rows).write(to: inventory)
        model.scan(); await model.waitForCompletion()
        precondition(model.environmentItems.map(\.label) == [label] && !model.environmentNotes.isEmpty)
        if renders { try await environmentInfo(model, tree: tree, label: label) }
        let shell = model.categories.first { $0.id == "shell-zsh" }!
        model.selectEnvironmentItems(included: true)
        precondition(!shell.reviewNeedsAttention(model.selection) && !shell.customCommands.reviewNeedsAttention(model.selection))
        model.selectItem("shell-zsh", item: alias, included: true)
        precondition(shell.reviewNeedsAttention(model.selection) && shell.customCommands.reviewNeedsAttention(model.selection))
        model.selectItem("shell-zsh", item: alias, included: false)
        precondition(!shell.reviewNeedsAttention(model.selection) && model.selectedItems["shell-zsh"] == [id])
        model.prepare(destination: root.appendingPathComponent("coverage.mbt")); await model.waitForCompletion()
        let note = "Unsupported Shell initializers are outside the saved scope."
        precondition(model.state == .confirmation && model.selection.items["shell-zsh"] == [id])
        precondition(model.environmentNotes == [note] && model.confirmationWarnings.isEmpty)
        let partial = CoreCaptureInventoryRow(domain: "shell-zsh", status: "present", reason: "source_partial",
            selectionMode: "items", items: model.environmentItems, includedSettings: nil)
        for code in ["unsupported_context", "unsafe_source"] {
            let observation = try JSONDecoder().decode(CoreCaptureShellObservation.self, from:
                JSONSerialization.data(withJSONObject: ["status": "unsupported", "codes": [code]]))
            let category = CaptureCategory(row: partial, shellObservation: observation)
            let tasks = CaptureTaskPresentation(categories: [category], selection: model.selection, phase: .confirmation)
            let contents = CaptureConfirmationContents(tasks.domains[0].items)
            precondition(contents.ordinary.count == 1 && contents.ordinary[0].state == .planned)
            precondition(contents.categoryProblems.count == (code == "unsafe_source" ? 1 : 0))
            if code == "unsafe_source" {
                precondition(contents.categoryProblems[0].item.action.contains("failed safety checks"))
            }
        }
        if renders { try render(model, model.runtime, state: "environment-confirmation", tree: tree) }
        model.editSelection()
        model.selectEnvironmentItems(included: false)
        model.selectItem("shell-zsh", item: alias, included: true)
        model.prepare(destination: root.appendingPathComponent("coverage-alias.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.environmentNotes == [note])
        try JSONSerialization.data(withJSONObject: [row("shell-zsh", mode: "items", status: "unsupported")]).write(to: inventory)
        model.scan(); await model.waitForCompletion()
        precondition(model.environmentItems.isEmpty && !model.environmentNotes.isEmpty && model.categories.contains { $0.id == "shell-zsh" })
        precondition(!model.canCreate && model.reviewCategories.isEmpty)
        // An available manual picker keeps Scripts reachable and carries the remaining coverage Info.
        try JSONSerialization.data(withJSONObject: []).write(to: scripts)
        model.scan(); await model.waitForCompletion()
        precondition(model.showsCustomCommands && model.reviewCategories.map(\.id) == ["shell-zsh"])
        if renders {
            try render(model, model.runtime, state: "environment-exclusions", tree: tree)
            try await environmentInfo(model, tree: tree, label: "Scripts")
        }
        let workspace = row("vscode-workspaces", mode: "items", status: "observation_error", reason: "inventory_invalid")
        try JSONSerialization.data(withJSONObject: rows + [workspace]).write(to: inventory)
        model.scan(); await model.waitForCompletion()
        let failed = model.reviewCategories.filter { $0.id == "vscode-workspaces" }
        precondition(failed.count == 1 && failed[0].scanNeedsAttention && !failed[0].selectable)
        precondition(CaptureReviewPresentation.attention(failed, model: model) == "Scan Incomplete")
        precondition(CaptureSummaryPresentation.review(categories: model.reviewCategories, domainCount: 0,
            itemCount: 0, selection: model.selection).attentionCount == 1)
    }

    @MainActor static func environmentInfo(_ model: CaptureModel, tree: Set<String>, label: String) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        let host = NSHostingView(rootView: VStack(spacing: 0) {
            Spacer(minLength: 0)
            CaptureView(model: model, runtime: model.runtime, showsActions: false,
                categoryTreeExpansion: .constant(tree), experiencedVisibility: .constant(true)).padding(.horizontal)
            Divider()
            CaptureActionsView(model: model, runtime: model.runtime).modifier(WorkspaceFooterPadding())
        }.frame(width: 785))
        let window = NSWindow(contentRect: .init(x: 80, y: 80, width: 785, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func nodes(_ item: AnyObject, depth: Int = 0) -> [AnyObject] {
            guard depth < 28 else { return [] }
            return [item] + (item.accessibilityChildren?() ?? []).flatMap { nodes($0 as AnyObject, depth: depth + 1) }
        }
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
        let before = model.selection
        func checkbox(_ view: NSView, named name: String) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityLabel() == name,
               button.target is NativeSelectionCheckbox.Coordinator { return button }
            return view.subviews.lazy.compactMap { checkbox($0, named: name) }.first
        }
        let operation = model.runtime.operationID
        precondition(!nodes(host).contains { $0.accessibilityLabel?() == "About Shell coverage" })
        let hasDeclaration = !model.environmentItems.isEmpty
        for expected in hasDeclaration ? [false, true] : [] {
            guard let button = checkbox(host, named: label) else { preconditionFailure("Missing declaration checkbox") }
            button.performClick(nil)
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
            precondition((model.selection == before) == expected && model.state == .review)
            precondition(model.shellParentConsent == nil && model.runtime.secureChallenge == nil && model.runtime.operationID == operation)
            let summary = model.environmentSelectionState == .all ? "All Selected" : "Not Selected"
            let labels = nodes(host).compactMap { $0.accessibilityLabel?() }
            precondition(labels.contains { $0.contains("Variables & PATH") && $0.contains(summary) },
                         "Variables & PATH must expose its current selection summary: \(labels)")
        }
        if hasDeclaration {
            precondition(!nodes(host).contains { $0.accessibilityLabel?() == "About " + label })
            let group = checkbox(host, named: "Select Variables & PATH")
            precondition(group?.toolTip?.contains(ShellDeclarationHelp.plaintext) == true)
            precondition(model.environmentNotes.allSatisfy { group?.accessibilityHelp()?.contains($0) == true })
            precondition(checkbox(host, named: label)?.accessibilityHelp()?.contains(".zshrc") == true)
            return
        }
        guard let info = nodes(host).first(where: { $0.accessibilityLabel?() == "About " + label }) else {
            preconditionFailure("Missing Variables & PATH Info control")
        }
        precondition(info.accessibilityPerformPress?() == true)
        try await Task.sleep(for: .milliseconds(250))
        let popups = NSApp.windows.filter { $0 !== window && $0.isVisible }
        func text(in window: NSWindow) -> String {
            guard let view = window.contentView else { return "" }
            return nodes(view).flatMap { node -> [String] in
                var text = [node.accessibilityLabel?()].compactMap { $0 }
                if let object = node as? NSObject, object.responds(to: #selector(NSAccessibilityProtocol.accessibilityValue)),
                   let value = object.perform(#selector(NSAccessibilityProtocol.accessibilityValue))?.takeUnretainedValue() as? String { text.append(value) }
                return text
            }.joined(separator: " ")
        }
        let expected = model.environmentNotes
        guard let popup = popups.first(where: { window in
            let description = text(in: window)
            return expected.allSatisfy { description.contains($0) }
        }) else { preconditionFailure("Missing accessible Info content for " + label) }
        let anchor = info.accessibilityFrame?() ?? .zero
        precondition(!anchor.isEmpty && (!hasDeclaration || popup.frame.minY >= anchor.minY - 2), "Info overlaps the footer below its anchor: \(popup.frame), \(anchor)")
        print("PASS: accessible Info for " + label)
        popup.cancelOperation(nil)
        precondition(model.selection == before && model.state == .review)
    }

    @MainActor static func shellCounterChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        try await shellConfirmationUICheck(model: model, runtime: runtime, core: core, root: root)
        let inventory = core.appendingPathComponent("inventory.json"), scripts = core.appendingPathComponent("shell-scripts.json")
        let original = try Data(contentsOf: inventory)
        defer { try? original.write(to: inventory); try? FileManager.default.removeItem(at: scripts) }
        let aliases = (0..<12).map { "shell-alias:" + String(format: "%064x", $0) }
        let rows = [row("shell-zsh", mode: "items", items: aliases),
                    row("homebrew-packages", mode: "items", items: (0..<76).map { "package-\($0)" }),
                    row("app-store", mode: "items", items: ["fixture-app"]),
                    row("vscode-extensions", mode: "items", items: ["fixture.extension"])]
            + ["git-configuration", "vscode-settings", "macos-finder", "macos-dock", "macos-windows",
               "macos-keyboard", "macos-trackpad", "macos-screenshots"].map { row($0, mode: "category") }
        let files: [Object] = [
            ["path": "Scripts/linked", "alias_ids": Array(aliases.prefix(2))],
            ["path": "Scripts/one.sh", "alias_ids": [String]()],
            ["path": "Scripts/two.py", "alias_ids": [String]()]]
        try JSONSerialization.data(withJSONObject: rows).write(to: inventory)
        try JSONSerialization.data(withJSONObject: files).write(to: scripts)
        let location = CoreLocation(root: core, python: URL(fileURLWithPath: CommandLine.arguments[2]),
            home: root, temporaryBase: root, toolDirectories: [])
        runtime.start(CoreRequest(.capabilities), location: location); await runtime.waitForCompletion()
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID, DeveloperSelectionGroup.environmentID])
        // Same unrelated baseline as the report: 11 domains and 78 objects.
        for (label, other, includeAliases, scriptCount, domains, items) in [
            ("aliases-only", false, true, 0, 1, 12), ("scripts-only", false, false, 3, 1, 3),
            ("baseline", true, true, 0, 12, 90), ("linked", true, true, 1, 13, 91),
            ("three", true, true, 3, 13, 93), ("typed-linked", true, true, 1, 13, 93),
            ("observed-all", true, true, 1, 14, 95), ("observed-no-variables", true, true, 1, 13, 93),
            ("observed-no-scripts", true, true, 0, 13, 94)] {
            let observed = label.hasPrefix("observed-")
            let typed = label == "typed-linked" || observed
            var inventoryRows = rows
            if typed {
                inventoryRows[0] = row("shell-zsh", mode: "items", items: aliases + (1...2).map { "shell-function:" + String(format: "%064x", $0) })
            }
            if observed {
                let detail: Object = ["explanation": "Fixture setting", "context": "Interactive shells", "origin": ".zshrc", "capture_only": true]
                let declarations: [Object] = ["variable", "path-operation"].map { kind in
                    ["item_id": "shell-" + kind + ":" + String(repeating: "c", count: 64), "label": kind, "environment": detail]
                }
                inventoryRows[0]["items"] = (inventoryRows[0]["items"] as! [Object]) + declarations
            }
            try JSONSerialization.data(withJSONObject: inventoryRows).write(to: inventory)
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review && model.shellScriptCandidates.count == 3)
            for category in model.categories { model.selectCategory(category.id, included: category.id == "shell-zsh" ? includeAliases : other) }
            if observed {
                precondition(model.availableAreaCount == 14)
                model.selectEnvironmentItems(included: label != "observed-no-variables")
            }
            if label == "observed-no-scripts" {
                let previous = model.selection
                func click(_ label: String, _ state: NSControl.StateValue) {
                    clickShellCheckbox("Select " + label, state: state, model: model, runtime: runtime, tree: tree)
                }
                click("Custom Commands", .mixed)
                precondition(model.environmentSelectedCount == 2 && model.selectedItems["shell-zsh"]?.count == 2 && model.shellParentConsent == nil)
                let environmentOnly = model.selection
                click("Custom Commands", .off)
                model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
                precondition(model.selection == environmentOnly && model.authorizedShellScripts.isEmpty)
                click("Shell", .mixed)
                precondition(model.selectedItems["shell-zsh"] == nil && model.shellParentConsent == nil)
                click("Shell", .off)
                model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
                precondition(model.selection == previous && model.authorizedShellScripts.isEmpty)
                click("Shell", .mixed)
                precondition(model.selectedItems["shell-zsh"] == nil && model.shellParentConsent == nil)
                click("Shell", .off)
                model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
                model.selectItem("shell-zsh", item: model.environmentItems[0].itemID, included: false)
                click("Variables & PATH", .mixed)
                precondition(model.environmentSelectedCount == 0 && model.selectedItems["shell-zsh"]?.count == 14 && model.shellParentConsent == nil)
                click("Variables & PATH", .off)
                precondition(model.selection == previous && model.shellParentConsent == nil)
            }
            let chosen = model.shellScriptCandidates.filter { scriptCount == 3 || (scriptCount == 1 && $0.path == "Scripts/linked") }
            for script in chosen { model.selectShellScript(script.id, included: true); await model.waitForCompletion() }
            precondition(model.selectedDomainCount == domains && model.selectedItemCount == items, label)
            model.prepare(destination: root.appendingPathComponent(label + ".mbt")); await model.waitForCompletion()
            precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == domains
                         && model.preparation?.summary.selectedItems == items, "Confirmation: " + label)
            let prepared = model.preparation!
            model.create(); await model.waitForCompletion()
            precondition(model.state == .result, "Result: \(label) \(String(describing: model.failure))")
            let publication = model.publication!
            precondition(publication.bundle.functionalDomainCount == domains && publication.bundle.capturedItemCount == items)
            precondition(publication.bundle.itemCount == items - (includeAliases && scriptCount > 0 && !typed ? 1 : 0),
                         "Physical Restore requirement counts stay unchanged")
            precondition(model.resultPresentation?.scope == "\(domains) \(domains == 1 ? "domain" : "domains") · \(items) items saved")
            if observed { print("PASS: \(label) at Review, Prepare, publication and Result: \(domains) domains, \(items) items") }
            if scriptCount > 0 {
                let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(runtime.latestResult!.fields["data"]!)) as! Object
                for corruption in ["missing", "duplicate", "association", "count", "typed-contract", "kind-counts"] {
                    var invalid = value, bundle = value["bundle"] as! Object
                    var candidates = bundle["shell_script_candidates"] as! [Object]
                    if corruption == "missing" { candidates = [] }
                    if corruption == "duplicate" { candidates.append(candidates[0]) }
                    if corruption == "association" { candidates[0]["alias_ids"] = ["unselected-alias"] }
                    if corruption == "count" {
                        var counts = bundle["selected_item_counts"] as! [String: Int]
                        counts["shell-zsh", default: 0] += 1; bundle["selected_item_counts"] = counts
                    }
                    if corruption == "kind-counts" {
                        guard var groups = bundle["shell_functional_counts"] as? [String: Int] else { continue }
                        groups["aliases_functions", default: 0] += 1
                        groups["variables_path", default: 0] -= 1
                        bundle["shell_functional_counts"] = groups
                    }
                    if corruption == "typed-contract" {
                        if !typed { continue }
                        bundle.removeValue(forKey: "required_features")
                    }
                    bundle["shell_script_candidates"] = candidates; invalid["bundle"] = bundle
                    let decoded = try JSONDecoder().decode(CoreCapturePublication.self, from: JSONSerialization.data(withJSONObject: invalid))
                    var rejected = false
                    do { try decoded.validate(preparation: prepared, destination: URL(fileURLWithPath: publication.destination)) } catch { rejected = true }
                    precondition(rejected, "Saved counters require exact persisted file identities: " + corruption)
                }
            }
            model.done()
        }
        for mode in ["wrong_binding", "missing_item_counts", "wrong_item_counts"] {
            try write("success", core.appendingPathComponent("mode"))
            model.scan(); await model.waitForCompletion()
            model.selectCategory("homebrew-packages", included: true)
            let destination = root.appendingPathComponent("receipt-" + mode + ".mbt")
            model.prepare(destination: destination); await model.waitForCompletion()
            precondition(model.state == .confirmation)
            // Simulate the file published by Core; Native may neither replace
            // it nor retry after rejecting the receipt.
            let published = Data("fixture published bundle".utf8)
            try published.write(to: destination)
            try write(mode, core.appendingPathComponent("mode"))
            model.create(); await model.waitForCompletion()
            precondition(model.state == .failed && model.failure == .invalidPublication && model.publicationEvidence == .occurred)
            precondition(!model.failure!.message.contains("scan results"))
            let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            model.create(); await model.waitForCompletion()
            let afterRequests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            let after = try Data(contentsOf: destination)
            precondition(requests == afterRequests && published == after)
        }
        try write("success", core.appendingPathComponent("mode"))
        print("PASS: legacy and typed multi-domain Capture receipts; 12 Aliases + 2 Functions + linked Script; exact counts, identities, feature binding and malformed receipt rejection")
    }

    typealias Object = [String: Any]
    static func write(_ text: String, _ url: URL, executable: Bool = false) throws {
        try text.write(to: url, atomically: false, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
    }
    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func snapshot(_ directory: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for case let url as URL in FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])! {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { files[url.path] = try Data(contentsOf: url) }
        }
        return files
    }
    static func row(_ domain: String, mode: String, status: String = "present", items: [String] = [], reason: String? = nil) -> Object {
        ["domain": domain, "selection_mode": mode, "status": status, "reason": reason ?? NSNull(),
         "items": items.map { ["item_id": $0, "label": $0] }]
    }
    @MainActor static func shellPreparationChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventoryPath = core.appendingPathComponent("inventory.json")
        let securePath = core.appendingPathComponent("secure-inventory.json")
        let scriptsPath = core.appendingPathComponent("shell-scripts.json")
        let original = try Data(contentsOf: inventoryPath), secure = try? Data(contentsOf: securePath)
        defer {
            try! original.write(to: inventoryPath)
            if let secure { try! secure.write(to: securePath) } else { try? FileManager.default.removeItem(at: securePath) }
            try? FileManager.default.removeItem(at: scriptsPath)
        }
        // Sanitized shape of the reported failure: 16 domains, 109 items,
        // 12 aliases and two independently selected identities.
        let aliases = (1...12).map { "shell-alias:fixture-\($0)" }
        let rows = [row("shell-zsh", mode: "items", items: aliases, reason: "source_partial"),
            row("homebrew-packages", mode: "items", items: (1...90).map { "package-\($0)" })]
            + ["homebrew-casks", "app-store", "vscode-extensions", "git-repositories", "workspace-folders", "vscode-workspaces", "ssh-configuration"].map {
                row($0, mode: "items", items: ["fixture"])
            } + ["git-configuration", "vscode-settings", "macos-finder", "macos-dock", "macos-windows", "macos-keyboard", "macos-trackpad"].map { row($0, mode: "category") }
        let ids = [String(repeating: "a", count: 64), String(repeating: "b", count: 64)]
        let keys: [Object] = ids.enumerated().map { index, id in
            ["item_id": id, "label": "fixture_key_\(index)", "key_type": "ssh-ed25519",
             "validation": "candidate_requires_pair_validation", "fingerprint": "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        }
        try JSONSerialization.data(withJSONObject: rows).write(to: inventoryPath)
        try JSONSerialization.data(withJSONObject: ["status": "present", "items": keys]).write(to: securePath)
        // The fixture driver derives the same path-bound ID as Core.
        try JSONSerialization.data(withJSONObject: [".local/bin/fixture-helper"]).write(to: scriptsPath)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.selectedSecureIdentities.isEmpty)
        for category in model.categories { model.selectCategory(category.id, included: true) }
        for id in ids { model.selectSecureIdentity(id, included: true) }
        precondition(model.selection.categories.contains("shell-zsh") && model.selection.items["shell-zsh"] == nil,
                     "Legacy-only all-alias selection retains its whole-category contract")
        model.prepare(destination: root.appendingPathComponent("shell-confirmation.mbt")); await model.waitForCompletion()
        precondition(runtime.state == .completed && runtime.termination?.exitCode == 0)
        precondition(model.state == .confirmation, "Valid whole-domain Shell consent must reach Confirmation")
        let prepared = model.preparation!
        precondition(prepared.summary.selectedDomains == 16 && prepared.summary.selectedItems == 109 && prepared.summary.secureIdentityCount == 2)
        precondition(prepared.selection?.secureIdentities == ids && prepared.shellScripts?.count == 1 && model.authorizedShellScripts.isEmpty)
        var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(runtime.latestResult!.fields["data"]!)) as! Object
        func reject(_ value: Object, expected: CoreCaptureSelection?) throws {
            let decoded = try JSONDecoder().decode(CoreCapturePreparation.self, from: JSONSerialization.data(withJSONObject: value))
            var rejected = false
            do { try decoded.validate(expected: expected) } catch { rejected = true }
            precondition(rejected, "Malformed or unrequested consent evidence must remain rejected")
        }
        var invalid = payload
        invalid["summary"] = ["selected_domains": 16, "selected_items": 108, "secure_identity_count": 2]
        try reject(invalid, expected: prepared.selection)
        invalid = payload; invalid["shell_scripts"] = [["id": String(repeating: "0", count: 64), "path": ".local/bin/fixture-helper"]]
        try reject(invalid, expected: prepared.selection)
        let scripts = payload["shell_scripts"] as! [Object]
        invalid = payload; invalid["shell_scripts"] = scripts + scripts
        try reject(invalid, expected: prepared.selection)
        let noShell = CoreCaptureSelection(categories: prepared.selection!.categories.filter { $0 != "shell-zsh" }, items: [:], secureIdentities: ids)
        invalid = payload; invalid["selection"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(noShell))
        invalid["summary"] = ["selected_domains": 15, "selected_items": 97, "secure_identity_count": 2]
        try reject(invalid, expected: noShell)
        invalid["selection"] = NSNull(); invalid["summary"] = ["selected_domains": 0, "selected_items": 0, "secure_identity_count": 0]
        try reject(invalid, expected: nil)
        model.editSelection(); model.selectItem("shell-zsh", item: aliases.last!, included: false)
        model.prepare(destination: root.appendingPathComponent("shell-subset.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.selection?.items["shell-zsh"]?.count == 11)
        precondition(model.preparation?.summary.selectedItems == 108 && model.preparation?.shellScripts?.count == 1 && model.authorizedShellScripts.isEmpty)
        // Historical capability 1/2 responses omit optional script metadata.
        payload.removeValue(forKey: "shell_scripts")
        try JSONDecoder().decode(CoreCapturePreparation.self, from: JSONSerialization.data(withJSONObject: payload)).validate(expected: prepared.selection)
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("shell-confirmation.mbt").path))
        print("PASS: native Shell Prepare → Confirmation: 16 domains/109 items/2 identities, whole/subset selection, default-off consent and strict negative validation")
    }
    @MainActor static func completionReview(_ model: CaptureModel, tree: Set<String>, ids: Set<String>) async throws {
        let shell = model.categories.first { $0.id == "shell-zsh" }!
        precondition(model.runtime.latestResult?.data?["shell_functions"]?.object?["codes"] == .array([.string("unsupported_context")]) && shell.shellObservation?.status == .unsupported)
        precondition(model.supportsManualScripts && model.shellScriptCandidates.isEmpty && model.showsCustomCommands)
        precondition(model.environmentItems.isEmpty && !model.reviewCategories.contains { $0.id == "vscode-workspaces" })
        let operation = model.runtime.operationID
        for selected in [true, false, true] {
            clickShellCheckbox("Select Completion", state: selected ? .off : .on, model: model, runtime: model.runtime, tree: tree)
            precondition(Set(model.selection.items["shell-zsh"] ?? []) == (selected ? ids : []))
            precondition(model.selectedDomainCount == (selected ? 1 : 0) && model.selectedItemCount == (selected ? 2 : 0))
            precondition(!model.scriptsNeedAttention && model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil &&
                model.runtime.operationID == operation && model.shellScriptInspections.isEmpty)
            precondition(CaptureReviewPresentation.attention([shell], model: model) == nil)
            precondition(CaptureSummaryPresentation.review(categories: [shell], domainCount: model.selectedDomainCount,
                itemCount: model.selectedItemCount, selection: model.selection).attentionCount == 0)
        }
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        for expanded in [false, true] {
            let disclosure = expanded ? tree.union([ShellCommandPresentation.commandsID, ShellCommandPresentation.scriptsID]) : tree
            let host = NSHostingView(rootView: CaptureView(model: model, runtime: model.runtime, showsActions: false,
                categoryTreeExpansion: .constant(disclosure), experiencedVisibility: .constant(true)))
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 985, height: 1400),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            defer { window.contentView = nil; window.close() }
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded()
            func labels(_ node: AnyObject, depth: Int = 0) -> [String] {
                guard depth < 40 else { return [] }
                return [node.accessibilityLabel?()].compactMap { $0 } +
                    (node.accessibilityChildren?() ?? []).flatMap { labels($0 as AnyObject, depth: depth + 1) }
            }
            func checkboxes(_ view: NSView) -> [String] {
                let label = (view as? NSButton).flatMap { $0.target is NativeSelectionCheckbox.Coordinator ? $0.accessibilityLabel() : nil }
                return [label].compactMap { $0 } + view.subviews.flatMap(checkboxes)
            }
            let boxes = checkboxes(host)
            let text = labels(host)
            precondition(boxes.contains("Select Custom Commands") && boxes.contains("Select Completion"), "Checkboxes: \(boxes)")
            precondition(!boxes.contains("Select Variables & PATH") && !boxes.contains("Select VS Code Workspace"))
            precondition(text.contains("Add Script…") == expanded && text.contains("About Scripts") == expanded, "Expanded=\(expanded), accessible rows: \(text)")
            precondition(!text.contains("About Aliases & Functions") && !text.contains("Script files are saved unencrypted."))
            precondition(!text.contains { $0.contains("Custom Commands") && ($0.contains("Needs Attention") || $0.contains("Unavailable")) })
            precondition(model.selectedItemCount == 2 && model.selectedDomainCount == 1)
        }
    }
    @MainActor static func savedCompletion(_ capture: CaptureModel, mixed: Bool = false) async throws {
        let result = capture.resultPresentation!
        let labels = ["Completion — Initialize with search directory", "Completion — menu select"]
        precondition(result.scope == (mixed ? "3 domains · 5 items saved" : "1 domain · 2 items saved"))
        precondition(result.attention.isEmpty && result.resultHierarchy.roots.isEmpty && result.resultHierarchy.children.isEmpty)
        precondition(capture.publication?.bundle.shellFunctionalCounts?["settings"] == (mixed ? 3 : 2))
        let stages: [Set<String>] = [[], [DeveloperSelectionGroup.shell.id, DeveloperSelectionGroup.settingsID,
            ShellSettingGroup.completion.disclosureID, ShellCommandPresentation.commandsID, "shell-zsh"]]
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        func text(_ node: AnyObject, depth: Int = 0) -> [String] {
            guard depth < 40 else { return [] }
            var values = [node.accessibilityLabel?()].compactMap { $0 }
            let selector = NSSelectorFromString("accessibilityValue")
            if let object = node as? NSObject, object.responds(to: selector),
               let value = object.perform(selector)?.takeUnretainedValue() as? String { values.append(value) }
            return values + (node.accessibilityChildren?() ?? []).flatMap { text($0 as AnyObject, depth: depth + 1) }
        }
        for ids in stages {
            let host = NSHostingView(rootView: CaptureResultContent(result: result, expansion: .constant(ids)).frame(width: 985))
            let window = NSWindow(contentRect: .init(x: 100, y: 100, width: 985, height: 1100),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
            defer { window.contentView = nil; window.close() }
            try await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded()
            let shown = text(host).joined(separator: "\n")
            precondition(shown.contains("Save Complete") && shown.contains(result.scope) &&
                shown.contains(result.destination.lastPathComponent) && shown.contains("Reveal in Finder"), shown)
            for hidden in labels + ["Saved Shell contents", "Shell Settings", "Aliases & Functions", "Variables & PATH",
                "Shell Options", "Standard Setup", "For Experienced Users", "Expand All", "Collapse All", "Needs Attention",
                "Functions are excluded", "0 items included"] { precondition(!shown.contains(hidden), shown) }
        }
    }

    @MainActor static func clickShellCheckbox(_ label: String, state: NSControl.StateValue, model: CaptureModel, runtime: CoreRuntime, tree: Set<String>) {
        let host = NSHostingView(rootView: CaptureView(model: model, runtime: runtime, showsActions: false,
            categoryTreeExpansion: .constant(tree), experiencedVisibility: .constant(true)))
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
    @MainActor static func shellParentUIChecks(model: CaptureModel, runtime: CoreRuntime, core: URL) async throws {
        let inventory = core.appendingPathComponent("inventory.json"), scripts = core.appendingPathComponent("shell-scripts.json")
        let original = try Data(contentsOf: inventory), originalScripts = try? Data(contentsOf: scripts)
        defer {
            try! original.write(to: inventory)
            if let originalScripts { try! originalScripts.write(to: scripts) } else { try? FileManager.default.removeItem(at: scripts) }
        }
        let aliases = (1...12).map { "shell-alias:" + String(format: "%064x", $0) }
        try JSONSerialization.data(withJSONObject: [row("shell-zsh", mode: "items", items: aliases),
            row("homebrew-casks", mode: "items", items: ["fixture-app"]), row("homebrew-packages", mode: "items", items: ["fixture-package"]) ]).write(to: inventory)
        try JSONSerialization.data(withJSONObject: [["path": ".local/bin/ui-fixture", "alias_ids": aliases]]).write(to: scripts)
        model.scan(); await model.waitForCompletion()
        let script = model.shellScriptCandidates[0]
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID])
        for label in ["Select Shell", "Select Custom Commands"] {
            model.selectCategory("shell-zsh", included: true)
            precondition(model.selectedItems["shell-zsh"]?.count == 12 && model.authorizedShellScripts.isEmpty)
            clickShellCheckbox(label, state: .mixed, model: model, runtime: runtime, tree: tree)
            precondition(model.developerGroupState(.shell) == .none && model.shellParentConsent == nil && !model.inspectingShellScripts)
            let before = model.selection
            clickShellCheckbox(label, state: .off, model: model, runtime: runtime, tree: tree)
            precondition(model.shellParentConsent?.newScripts.map(\.id) == [script.id] && model.selection == before)
            model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
            precondition(model.selection == before && model.authorizedShellScripts.isEmpty)
            clickShellCheckbox(label, state: .off, model: model, runtime: runtime, tree: tree)
            model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
            await model.waitForCompletion()
            precondition(model.developerGroupState(.shell) == .all && model.authorizedShellScripts == [script.id])
            model.selectItem("shell-zsh", item: aliases[0], included: false)
            precondition(model.authorizedShellScripts == [script.id])
            model.selectItem("shell-zsh", item: aliases[0], included: true)
            clickShellCheckbox(label, state: .on, model: model, runtime: runtime, tree: tree)
            precondition(model.developerGroupState(.shell) == .none && model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
        }
        let before = model.selection
        for choice in [ShellParentConsent.Choice.aliasesOnly, .cancel, .includeScripts] {
            clickShellCheckbox("Select Scripts", state: .off, model: model, runtime: runtime, tree: tree)
            precondition(model.shellParentConsent?.selectAliases == false && model.shellParentConsent?.keepSelectionTitle == "Keep current selection")
            model.resolveShellParent(model.shellParentConsent!, choice: choice)
            await model.waitForCompletion()
            precondition(model.selection == before, "Scripts-only action must not add aliases")
            precondition(model.authorizedShellScripts == (choice == .includeScripts ? [script.id] : []))
        }
        clickShellCheckbox("Select Scripts", state: .on, model: model, runtime: runtime, tree: tree)
        precondition(model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
        for category in model.categories {
            model.selectCategory(category.id, included: false)
            precondition(CaptureReviewPresentation.selectionLabel(category, model: model).isEmpty)
        }
        print("PASS: Capture native Shell/Custom Commands 12-of-12 aliases, 0-of-1 scripts: mixed/all clear; empty requests exact consent; Cancel preserves; Scripts-only context; alias deselection preserves scripts; nested zero blank")
    }

    @MainActor static func shellCustomSelectionChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        try await shellParentUIChecks(model: model, runtime: runtime, core: core)
        print("CHECK: automatic Shell qualification entry")
        let inventoryPath = core.appendingPathComponent("inventory.json"), scriptsPath = core.appendingPathComponent("shell-scripts.json")
        let original = try Data(contentsOf: inventoryPath)
        defer { try! original.write(to: inventoryPath); try? FileManager.default.removeItem(at: scriptsPath) }
        let aliases = ["shell-alias:" + String(repeating: "1", count: 64), "shell-alias:" + String(repeating: "2", count: 64), "shell-alias:" + String(repeating: "3", count: 64)]
        let rows: [Object] = [["domain": "shell-zsh", "selection_mode": "items", "status": "present", "reason": "source_partial",
            "items": zip(aliases, ["platform", "system-info", "version"]).map { ["item_id": $0, "label": $1] }],
            row("vscode-extensions", mode: "items", items: ["fixture.extension"]), row("vscode-settings", mode: "category")]
        let scriptRows: [Object] = [["path": ".local/bin/platform-info", "alias_ids": Array(aliases.prefix(2))],
            ["path": ".local/bin/version-info", "alias_ids": [aliases[2]]]]
        try JSONSerialization.data(withJSONObject: rows).write(to: inventoryPath)
        try JSONSerialization.data(withJSONObject: scriptRows).write(to: scriptsPath)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.shellScriptCandidates.count == 2 && model.authorizedShellScripts.isEmpty)
        let shared = model.shellScriptCandidates[0].id, other = model.shellScriptCandidates[1].id
        let ids = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID, ShellCommandPresentation.scriptsID])
            .union(CaptureHierarchy.disclosureIDs(["vscode-extensions", "vscode-settings"], scope: .ordinary))
        precondition(model.shellScriptInspections.isEmpty)
        let initial = model.selection
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.count == 2 && model.selection == initial && !model.canCreate)
        model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
        precondition(model.selection == initial && model.authorizedShellScripts.isEmpty)
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.selectedItems["shell-zsh"]?.count == 3 && model.authorizedShellScripts.isEmpty && model.shellScriptInspections.isEmpty)
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-pending", scrollToBottom: true, tree: ids, dark: dark) }
        let host = NSHostingView(rootView: AnyView(CaptureView(model: model, runtime: runtime, showsActions: false,
            categoryTreeExpansion: .constant(ids), experiencedVisibility: .constant(true))))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 985, height: 1100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 985, height: 1100); host.layoutSubtreeIfNeeded()
        func checkbox(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityLabel() == "platform-info" { return button }
            return view.subviews.lazy.compactMap(checkbox).first
        }
        let control = checkbox(host)!
        precondition(control.isEnabled && control.state == .off)
        control.performClick(nil)
        precondition(model.inspectingShellScripts && model.pendingShellScripts == [shared] && !model.canCreate && model.authorizedShellScripts.isEmpty)
        await model.waitForCompletion()
        precondition(model.authorizedShellScripts == [shared] && model.shellScriptInspections[shared]?.status == "qualified")
        window.close()
        window.contentView = nil
        host.rootView = AnyView(EmptyView())
        model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent?.newScripts.map(\.id) == [other])
        model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        precondition(model.authorizedShellScripts.isEmpty, "Continue Without Scripts excludes previously authorized files")
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
        precondition(model.inspectingShellScripts && !model.canCreate)
        await model.waitForCompletion()
        precondition(model.authorizedShellScripts == [shared, other] && model.developerGroupState(.shell) == .all)
        model.selectAllShellScripts(included: false)
        precondition(model.authorizedShellScripts.isEmpty && model.developerGroupState(.shell) == .mixed)
        model.selectAllShellScripts(included: true); await model.waitForCompletion()
        precondition(model.authorizedShellScripts == [shared, other])
        model.selectShellScript(other, included: false)
        precondition(model.selectedItemCount == 5 && model.selectedDomainCount == 4 && model.standaloneShellScripts.isEmpty)
        precondition(model.developerGroupState(.shell) == .mixed && model.selectedItems["shell-zsh"]?.count == 3)
        print("COUNTS Capture: aliases=platform,system-info,version; scripts=platform-info(shared by first two); other=fixture.extension,vscode-settings; items=5 domains=4; Shell=mixed aliases=3/3 scripts=1/2; alias definitions and one shared file count separately")
        model.selectItem("shell-zsh", item: aliases[0], included: false)
        model.selectItem("shell-zsh", item: aliases[1], included: false)
        precondition(model.authorizedShellScripts == [shared] && model.standaloneShellScripts.map(\.id) == [shared] && model.canCreate,
                     "Deselecting aliases never silently discards file consent")
        precondition(model.selectedItemCount == 3 && model.selectedDomainCount == 4 && model.developerGroupState(.shell) == .mixed)
        print("COUNTS Capture after deselection: aliases=version; scripts=platform-info(independent); other=fixture.extension,vscode-settings; items=3 domains=4; Shell=mixed aliases=1/3 scripts=1/2")
        model.selectItem("shell-zsh", item: aliases[0], included: true)
        precondition(model.standaloneShellScripts.isEmpty && model.authorizedShellScripts == [shared])
        model.selectItem("shell-zsh", item: aliases[1], included: true)
        model.selectAllShellScripts(included: false)
        model.selectItem("shell-zsh", item: aliases[2], included: false)
        let collapsedScope = model.selection
        model.selectCollapsedShellScripts(included: true)
        precondition(Set(model.shellParentConsent!.newScripts.map(\.id)) == [shared, other])
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts); await model.waitForCompletion()
        precondition(model.selection == collapsedScope && model.authorizedShellScripts == [shared, other])
        model.selectShellScript(other, included: false)
        model.selectItem("shell-zsh", item: aliases[2], included: true)
        let scope = model.selection, consent = model.authorizedShellScripts
        for label in ["Select Shell", "Select Custom Commands"] {
            clickShellCheckbox(label, state: .mixed, model: model, runtime: runtime, tree: ids)
            precondition(model.developerGroupState(.shell) == .none && model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
            let cleared = model.selection
            clickShellCheckbox(label, state: .off, model: model, runtime: runtime, tree: ids)
            precondition(model.selection == cleared && Set(model.shellParentConsent!.newScripts.map(\.id)) == [shared, other])
            model.resolveShellParent(model.shellParentConsent!, choice: .cancel)
            precondition(model.selection == cleared && model.authorizedShellScripts.isEmpty)
            model.selectCategory("shell-zsh", included: true)
            model.selectShellScript(shared, included: true); await model.waitForCompletion()
            precondition(model.selection == scope && model.authorizedShellScripts == consent)
        }
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-selection", scrollToBottom: true, tree: ids, dark: dark) }
        print("CHECK: automatic qualification and native selection complete; preparing Confirmation")
        model.prepare(destination: root.appendingPathComponent("custom-commands.mbt")); await model.waitForCompletion()
        print("CHECK: Capture Prepare returned \(model.state)")
        precondition(model.state == .confirmation && model.authorizedShellScripts == [shared] && model.selectedShellScripts.count == 1)
        precondition(model.preparation?.summary.selectedItems == 5)
        let aliasConfirmation = CaptureTaskPresentation(categories: model.categories, selection: model.preparation!.publicationSelection!,
            phase: .confirmation, standaloneScripts: model.standaloneShellScripts)
        precondition(aliasConfirmation.domains.first { $0.id == "shell-zsh" }!.items.contains { $0.item.reason == "source_partial" && $0.state == .attention })
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-confirmation", scrollToBottom: true, tree: ids, dark: dark) }
        model.editSelection()
        for category in model.categories { model.selectCategory(category.id, included: false) }
        precondition(model.authorizedShellScripts == [shared] && model.canCreate && model.selectedItemCount == 1 && model.selectedDomainCount == 1)
        model.prepare(destination: root.appendingPathComponent("file-only.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 1 && model.preparation?.summary.selectedDomains == 1)
        let fileConfirmation = CaptureTaskPresentation(categories: model.categories, selection: model.preparation!.publicationSelection!,
            phase: .confirmation, standaloneScripts: model.standaloneShellScripts)
        precondition(fileConfirmation.domains.count == 1 && fileConfirmation.domains[0].items.count == 1 && fileConfirmation.domains[0].state == .planned,
                     "File-only Confirmation must not inherit the Scan's unselected alias coverage warning")
        var unrelatedWarning = rows[0]; unrelatedWarning["reason"] = "source_unavailable"
        let warningCategory = CaptureCategory(row: try JSONDecoder().decode(CoreCaptureInventoryRow.self, from: JSONSerialization.data(withJSONObject: unrelatedWarning)))
        let warned = CaptureTaskPresentation(categories: [warningCategory], selection: model.preparation!.publicationSelection!,
            phase: .confirmation, standaloneScripts: model.standaloneShellScripts)
        precondition(warned.domains[0].items.contains { $0.item.reason == "source_unavailable" && $0.state == .attention },
                     "Only the alias coverage diagnostic is scoped away, never an independent problem")
        precondition(model.developerGroupState(.shell) == .mixed && (model.selectedItems["shell-zsh"] ?? []).isEmpty)
        print("COUNTS Capture file-only: aliases=none; scripts=platform-info(independent); other=none; items=1 domains=1; Shell=mixed aliases=0/3 scripts=1/2; Confirmation=1 ready,0 attention")
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-file-confirmation", scrollToBottom: true, tree: ids, dark: dark) }
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.itemCount == 1)
        model.scan(); await model.waitForCompletion()
        for category in model.categories { model.selectCategory(category.id, included: true) }
        model.selectShellScript(shared, included: true); await model.waitForCompletion()
        var changed = scriptRows; changed[0]["revision"] = "changed"
        try JSONSerialization.data(withJSONObject: changed).write(to: scriptsPath)
        model.prepare(destination: root.appendingPathComponent("custom-commands.mbt")); await model.waitForCompletion()
        precondition(model.state == .failed && model.failure == .invalidEvidence && model.authorizedShellScripts.isEmpty)
        model.scan(); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true)
        let stalePrompt = model.shellParentConsent!
        try JSONSerialization.data(withJSONObject: [scriptRows[0]]).write(to: scriptsPath)
        model.scan(); await model.waitForCompletion(); model.resolveShellParent(stalePrompt, choice: .includeScripts)
        precondition(model.authorizedShellScripts.isEmpty && model.shellParentConsent == nil)
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts); await model.waitForCompletion()
        precondition(model.authorizedShellScripts == [shared])
        try write("script_transfer_unsupported", core.appendingPathComponent("mode"))
        model.prepare(destination: root.appendingPathComponent("rejected.mbt")); await model.waitForCompletion()
        precondition(model.state == .failed && model.canReviewSelection && model.preparation == nil)
        precondition(model.failure?.message.contains("did not pass safe-transfer checks") == true && model.failure?.message.contains("wrappers") == false)
        let retained = model.inventory.map(\.domain)
        model.editSelection(); model.selectShellScript(shared, included: false)
        try write("success", core.appendingPathComponent("mode"))
        model.prepare(destination: root.appendingPathComponent("alias-only.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.authorizedShellScripts.isEmpty && model.inventory.map(\.domain) == retained)
        model.editSelection()
        var unsupported = scriptRows[0]; unsupported["eligibility"] = "unsupported"
        try JSONSerialization.data(withJSONObject: [unsupported]).write(to: scriptsPath)
        model.scan(); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts); await model.waitForCompletion()
        precondition(model.selectedItems["shell-zsh"]?.count == 3 && model.authorizedShellScripts.isEmpty && model.availableShellScripts.isEmpty)
        model.selectShellScript(shared, included: true)
        precondition(!model.inspectingShellScripts && model.authorizedShellScripts.isEmpty)
        for dark in [false, true] {
            try render(model, runtime, state: "shell-custom-unsupported", scrollToBottom: true, tree: ids, dark: dark)
            try render(model, runtime, state: "shell-custom-collapsed", scrollToBottom: true, tree: ids.subtracting([ShellCommandPresentation.scriptsID]), dark: dark)
        }
        model.prepare(destination: root.appendingPathComponent("unsupported-alias-only.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.authorizedShellScripts.isEmpty)
        model.editSelection(); try JSONSerialization.data(withJSONObject: scriptRows).write(to: scriptsPath)
        model.scan(); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true); model.resolveShellParent(model.shellParentConsent!, choice: .aliasesOnly)
        try write("slow_inspection", core.appendingPathComponent("mode"))
        model.selectShellScript(shared, included: true)
        precondition(model.inspectingShellScripts && !model.canCreate)
        let deadline = Date(timeIntervalSinceNow: 3)
        while !runtime.events.contains(where: { $0.type == "started" }) && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(runtime.events.contains { $0.type == "started" }, "Cancel must cover a running check")
        for dark in [false, true] { try render(model, runtime, state: "shell-custom-checking", scrollToBottom: true, tree: ids, dark: dark) }
        model.cancel(); await model.waitForCompletion()
        precondition(model.state == .review && model.authorizedShellScripts.isEmpty && !model.inspectingShellScripts)
        try write("success", core.appendingPathComponent("mode"))
        model.selectShellScript(shared, included: true); await model.waitForCompletion()
        precondition(model.authorizedShellScripts == [shared], "Cancelled automatic checks can be retried without Scan")
        try FileManager.default.removeItem(at: scriptsPath)
        model.scan(); await model.waitForCompletion(); model.selectDeveloperGroup(.shell, included: true)
        precondition(model.shellParentConsent == nil && model.authorizedShellScripts.isEmpty && model.developerGroupState(.shell) == .all)
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("custom-commands.mbt").path))
        print("PASS: automatic exact-file checks, independent consent, cancellation/retry, unsupported alias-only Confirmation, preserved choices, freshness and native counts")
    }
    static func focusDiscovery(_ core: URL, workspace: Bool) throws {
        // The preceding realCore scenario covers the full collector boundary.
        // These fixtures qualify Workspace or application overlap, so retain
        // their production collectors and omit unrelated observations only in
        // this disposable copy, as the secure Capture fixture already does.
        let bootstrap = core.appendingPathComponent("bootstrap.sh")
        let source = try String(contentsOf: bootstrap, encoding: .utf8)
        let marker = "source modules/discovery/workspace.sh\n"
        precondition(source.components(separatedBy: marker).count == 2)
        var disabled = ["discover_git", "discover_ssh_configuration", "export_vscode_settings",
                        "export_finder_settings", "export_dock_settings", "export_windows_settings",
                        "export_keyboard_settings", "export_trackpad_settings", "export_screenshots_settings"]
        // The neither-folder-nor-repository case still publishes an independent
        // selected category. Keep the real shell collector for that boundary.
        if !workspace { disabled += ["discover_workspace", "discover_zsh"] }
        try write(source.replacingOccurrences(of: marker, with: marker + disabled.map { "\($0)() { return 1; }\n" }.joined()), bootstrap)
    }
    @MainActor static func sshHostSelectionChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let hosts = ["github", "production", "home-server", "test-vps"]
        try JSONSerialization.data(withJSONObject: [row("ssh-configuration", mode: "items", items: hosts),
            row("macos-finder", mode: "category")]).write(to: core.appendingPathComponent("inventory.json"))
        let keyID = String(repeating: "a", count: 64)
        let identity: Object = ["item_id": keyID, "label": "fixture_key", "key_type": "ssh-ed25519",
            "validation": "candidate_requires_pair_validation", "fingerprint": "SHA256:" + Data(repeating: 1, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        try JSONSerialization.data(withJSONObject: ["status": "present", "items": [identity]]).write(to: core.appendingPathComponent("secure-inventory.json"))
        model.scan(); await model.waitForCompletion()
        let ssh = model.categories.first { $0.id == "ssh-configuration" }!
        precondition(ssh.itemSelectable && model.selectionState(ssh) == .none && model.selection.secureIdentities.isEmpty)
        model.selectCategory(ssh.id, included: true)
        precondition(model.selectionState(ssh) == .all && model.selection.categories.contains(ssh.id))
        for host in hosts.suffix(2) { model.selectItem(ssh.id, item: host, included: false) }
        precondition(model.selection.items[ssh.id] == ["github", "production"])
        precondition(CaptureReviewPresentation.selectionLabel(ssh, model: model) == "2 of 4 selected")
        let selected = model.selection
        model.selectItem(ssh.id, item: "unknown", included: true)
        precondition(model.selection == selected)
        model.selectSecureIdentity(keyID, included: true)
        for _ in 0..<2 {
            model.toggleAll(in: .advanced)
            precondition(model.selection.items[ssh.id] == ["github", "production"] && model.selectedSecureIdentities == [keyID],
                         "Advanced bulk selection excludes both SSH profiles and keys")
        }
        model.selectItem(ssh.id, item: "production", included: false)
        precondition(model.selectedSecureIdentities == [keyID])
        model.selectItem(ssh.id, item: "production", included: true)
        model.selectSecureIdentity(keyID, included: false)
        precondition(model.selection == selected)
        try render(model, runtime, state: "ssh-host-selection", tree: DeveloperSelectionGroup.disclosureIDs([ssh.id]))
        let expandedSSH = DeveloperSelectionGroup.disclosureIDs([ssh.id, CaptureHierarchy.secureTransferID])
        precondition(expandedSSH.contains(CaptureHierarchy.sshID) && model.selection == selected)
        precondition(!model.selection.categories.contains(CaptureHierarchy.sshID) && model.selection.items[CaptureHierarchy.sshID] == nil)
        try render(model, runtime, state: "ssh-unified-config-only-mock-ui-light", tree: expandedSSH)
        model.selectSecureIdentity(keyID, included: true)
        try render(model, runtime, state: "ssh-unified-both-mock-ui-light", tree: expandedSSH)
        model.selectSecureIdentity(keyID, included: false)
        model.prepare(destination: root.appendingPathComponent("hosts.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 2)
        precondition(model.preparation?.selection?.items[ssh.id] == ["github", "production"])
        model.editSelection(); model.selectItem(ssh.id, item: "production", included: false)
        precondition(model.preparation == nil && model.state == .review)
        model.selectItem(ssh.id, item: "github", included: false)
        precondition(model.selectionState(ssh) == .none && model.selection.items[ssh.id] == nil)
        precondition(model.selection.categories == ["macos-finder"] && model.selection.secureIdentities.isEmpty)
        model.selectCategory(ssh.id, included: true)
        precondition(model.selectedItems[ssh.id] == Set(hosts))
        model.selectItem(ssh.id, item: "home-server", included: false)
        model.prepare(destination: root.appendingPathComponent("saved-hosts.mbt")); await model.waitForCompletion()
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.selectedItemCounts[ssh.id] == 3)
        print("PASS: Capture Host default-off, full/subset/empty scope, invalid IDs, fresh confirmation, publication counts and native checkboxes")
    }
    @MainActor static func render(_ model: CaptureModel, _ runtime: CoreRuntime, state: String, expanded: Bool = false, settingsOnly: Bool = false, scrollToBottom: Bool = false, tree: Set<String>? = nil, dark: Bool = false) throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        let terminal = state.hasPrefix("terminal-")
        let inspectAccessibility = terminal || ["environment-confirmation", "starship-confirmation"].contains(state)
        if inspectAccessibility { NSApp.accessibilitySetValue(true, forAttribute: enhanced) }
        defer { if inspectAccessibility { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) } }
        let sizes = state.hasPrefix("shell-custom") || state.hasPrefix("consistency") || state.hasPrefix("environment-") ? [(580, 900), (985, 900)] : [(785, 660), (985, 760), (1385, 1010)]
        for (width, viewportHeight) in (terminal ? [(420, 540), (580, 620), (1200, 800)] + sizes : sizes) {
            let height = state == "starship-confirmation" ? 1060 : state == "environment-alignment" ? 1250 : settingsOnly ? 1120 : viewportHeight
            let content = VStack(spacing: 0) {
                WorkflowContentViewport(pinned: !settingsOnly && [.review, .confirmation, .result].contains(model.state)) {
                    VStack(alignment: .leading, spacing: 20) {
                        WorkspaceHeader(title: ProductTask.capture.title, subtitle: ProductTask.capture.subtitle, symbol: ProductTask.capture.symbol)
                        if settingsOnly {
                            CaptureMacOSSettingsView(model: model, childExpansion: .constant(true))
                                .modifier(WorkspaceCardSurface())
                        } else {
                            CaptureView(model: model, runtime: runtime, showsActions: false,
                                categoryTreeExpansion: tree.map { .constant($0) } ?? (expanded ? .constant(
                                    CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .ordinary)
                                        .union(model.state == .review ? DeveloperSelectionGroup.disclosureIDs(model.categories.map(\.id))
                                            : CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .advanced))) : nil),
                                experiencedVisibility: state.hasPrefix("ssh-") || expanded || tree != nil ? .constant(true) : nil)
                        }
                    }.modifier(WorkspaceContentGeometry())
                }
                Divider()
                CaptureActionsView(model: model, runtime: runtime).modifier(WorkspaceFooterPadding())
            }.modifier(OperationLogPresenter(runtime: runtime))
                .frame(width: CGFloat(width), height: CGFloat(height)).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            if inspectAccessibility { window.makeKeyAndOrderFront(nil) }
            host.layoutSubtreeIfNeeded()
            if terminal {
                func elements(_ view: AnyObject, depth: Int = 0) -> [AnyObject] {
                    guard depth < 40 else { return [] }
                    return [view] + (view.accessibilityChildren?() ?? []).flatMap { elements($0 as AnyObject, depth: depth + 1) }
                }
                let buttons = elements(host).filter { $0.accessibilityRole?() == .button }
                func frame(_ name: String) -> CGRect {
                    guard let button = buttons.first(where: { $0.accessibilityLabel?() == name }),
                          button.isAccessibilityEnabled?() == true, let bounds = button.accessibilityFrame?() else {
                        preconditionFailure("Missing enabled \(name) at \(width) pt")
                    }
                    return bounds
                }
                let left = frame("View Log"), right = frame("Scan Again")
                let visible = window.convertToScreen(host.convert(host.bounds, to: nil))
                precondition(abs(left.minX - visible.minX - WorkspaceGeometry.margin) < 6
                    && abs(visible.maxX - right.maxX - WorkspaceGeometry.margin) < 6
                    && left.maxX < right.minX && abs(left.midY - right.midY) < 3
                    && (0...24).contains(right.minY - visible.minY), "Footer bounds: \(left), \(right), \(visible)")
            }
            func checkboxes(_ view: NSView) -> [NSButton] {
                if let button = view as? NSButton, button.target is NativeSelectionCheckbox.Coordinator { return [button] }
                return view.subviews.flatMap(checkboxes)
            }
            if [.confirmation, .result].contains(model.state) {
                precondition(checkboxes(host).isEmpty, "Prepared and published scope is read-only")
            }
            if state == "environment-mixed" {
                let boxes = checkboxes(host)
                func box(_ label: String) -> NSButton { boxes.first { $0.accessibilityLabel() == label }! }
                let commands = box("Select Custom Commands"), environment = box("Select Variables & PATH")
                precondition(commands.state == .on && environment.state == .on && box("Select Shell").state == .on)
                let a = commands.convert(commands.bounds, to: host), b = environment.convert(environment.bounds, to: host)
                precondition(abs(a.midX - b.midX) < 1 && a.size == b.size && abs(a.midY - b.midY) >= 48)
                let previous = model.selection
                environment.performClick(nil)
                precondition(model.environmentSelectionState == .none && model.developerGroupState(.shell, commandsOnly: true) == .all)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded()
                box("Select Variables & PATH").performClick(nil)
                precondition(model.selection == previous && model.shellParentConsent == nil)
            }
            if state == "environment-exclusions" {
                let boxes = checkboxes(host)
                precondition(!boxes.contains { $0.accessibilityLabel() == "Select Variables & PATH" })
                for title in ["Select Custom Commands", "Select Scripts"] {
                    guard let master = boxes.first(where: { $0.accessibilityLabel() == title }) else {
                        preconditionFailure("Missing manual-add hierarchy: " + title)
                    }
                    precondition(!master.isEnabled && master.state == .off && !master.visibleRect.isEmpty)
                }
            }
            if state == "shell-custom-selection", width == 580, !dark {
                for label in ["Select Shell", "Select Custom Commands", "Select Scripts"] {
                    precondition(checkboxes(host).first { $0.accessibilityLabel() == label }?.state == .mixed)
                }
                precondition(checkboxes(host).filter { ($0.accessibilityLabel() ?? "").hasPrefix("~/") }.allSatisfy { $0.isEnabled && $0.target != nil && $0.action != nil })
            }
            if state == "ssh-host-selection" {
                let boxes = checkboxes(host)
                let selected = model.selection
                for name in ["github", "production", "home-server", "test-vps"] {
                    let box = boxes.first { $0.accessibilityLabel() == name }!
                    precondition(box.state == (["github", "production"].contains(name) ? .on : .off))
                }
                for _ in 0..<2 {
                    let box = checkboxes(host).first { $0.accessibilityLabel() == "home-server" }!
                    precondition(NSApp.sendAction(box.action!, to: box.target, from: box))
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                    host.layoutSubtreeIfNeeded()
                }
                precondition(model.selection == selected && model.selection.secureIdentities.isEmpty)
                precondition(checkboxes(host).contains { $0.accessibilityLabel() == "Select SSH Configuration" && $0.state == .mixed })
            }
            if state.hasPrefix("policy-review") {
                let masters = Set(["Select Applications & Tools", "Select macOS Settings", "Select Application Extras", "Select VS Code"]
                    + DeveloperSelectionGroup.allCases.map { "Select " + $0.title })
                let actual = checkboxes(host).filter { !masters.contains($0.accessibilityLabel() ?? "") }
                let visible = model.categories.filter { $0.selectable && (expanded || CaptureHierarchy.group(for: $0.id) == .otherFindings) }
                let expected = visible.count + (expanded ? visible.filter(\.itemSelectable).reduce(0) { $0 + $1.row.items.count } : 0)
                precondition(actual.count == expected, "Group masters must preserve the exact category/item inventory: \(actual.count) != \(expected)")
                precondition(actual.allSatisfy { $0.isEnabled && $0.target != nil && $0.action != nil && !($0.accessibilityLabel() ?? "").isEmpty })
                if let checkbox = actual.first(where: { $0.accessibilityLabel() == "Select future-eligible" }) {
                    let selection = model.selection
                    checkbox.performClick(nil)
                    precondition(model.selectedCategories.contains("future-eligible"))
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded()
                    let updated = checkboxes(host).first { $0.accessibilityLabel() == "Select future-eligible" }!
                    updated.performClick(nil)
                    precondition(model.selection == selection)
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded()
                }
            }
            if state.hasPrefix("policy-review") && expanded {
                let folders = model.categories.first { $0.id == "workspace-folders" }!
                let original = model.selection
                func flush() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)); host.layoutSubtreeIfNeeded() }
                checkboxes(host).first { $0.accessibilityLabel() == "Select Workspace Folders" }!.performClick(nil); flush()
                precondition(model.selectedItems[folders.id] == Set(folders.row.items.map(\.itemID)))
                checkboxes(host).first { $0.accessibilityLabel() == "Select Workspace Folders" }!.performClick(nil); flush()
                precondition(model.selectedItems[folders.id] == nil)
                for item in folders.row.items {
                    checkboxes(host).first { $0.accessibilityLabel() == item.label }!.performClick(nil); flush()
                }
                precondition(model.selectedItems[folders.id] == Set(folders.row.items.map(\.itemID)))
                checkboxes(host).first { $0.accessibilityLabel() == "Select Workspace Folders" }!.performClick(nil); flush()
                for id in original.items[folders.id] ?? [] { model.selectItem(folders.id, item: id, included: true) }
                flush(); precondition(model.selection == original, "Native folder category and six item controls preserve the other scopes")
            }
            if scrollToBottom {
                func scrollView(_ view: NSView) -> NSScrollView? {
                    (view as? NSScrollView) ?? view.subviews.lazy.compactMap(scrollView).first
                }
                if let scroll = scrollView(host), let document = scroll.documentView {
                    let y = document.isFlipped ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
            host.displayIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { preconditionFailure("Native Capture render unavailable") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if state == "starship-confirmation" {
                let recognition = VNRecognizeTextRequest()
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                for expected in ["Save this environment?", "Shell Integrations", "Initialize Starship", "Prompt configuration", "Ready to Save"] {
                    precondition(text.localizedCaseInsensitiveContains(expected), "Missing \(expected): \(text)")
                }
                for rejected in ["plaintext", "separate authorization", "including after updates", "inherited PATH", "Needs Attention"] {
                    precondition(!text.localizedCaseInsensitiveContains(rejected), "Unexpected standalone guidance: \(text)")
                }
                if width == 985 {
                    func nodes(_ node: AnyObject, depth: Int = 0) -> [AnyObject] {
                        guard depth < 40 else { return [] }
                        return [node] + (node.accessibilityChildren?() ?? []).flatMap { nodes($0 as AnyObject, depth: depth + 1) }
                    }
                    let elements = nodes(host)
                    let buttons = elements.filter { $0.accessibilityLabel?() == "About Starship" }
                    precondition(buttons.count == 1, "Expected one Starship group Info")
                    for leaf in ["Initialize Starship", "Prompt configuration"] {
                        precondition(!elements.contains { $0.accessibilityLabel?() == "About " + leaf })
                    }
                    precondition(buttons[0].accessibilityPerformPress?() == true)
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
                    let popovers = NSApp.windows.filter { $0 !== window && $0.isVisible }
                    precondition(popovers.compactMap(\.contentView).contains { popup in
                        nodes(popup).contains { node in
                            if node.accessibilityLabel?() == ShellCommandPresentation.starshipCaptureInfo { return true }
                            let value = #selector(NSAccessibilityProtocol.accessibilityValue)
                            guard let object = node as? NSObject, object.responds(to: value) else { return false }
                            return object.perform(value)?.takeUnretainedValue() as? String == ShellCommandPresentation.starshipCaptureInfo
                        }
                    }, "Group Info must disclose plaintext")
                }
            }
            if state.hasPrefix("environment-") {
                let expected = [
                    "environment-mixed": ["Custom Commands", "Variables & PATH", "1 of 1 selected", "Preferred text editor"],
                    "environment-long-list": ["PROJECT_BUILD_DIRECTORY_40", "Custom shell variable"],
                    "environment-alignment": ["Ready to Save", "Variables & PATH", "Extensions", "1 item included"],
                    "environment-confirmation": ["Save this environment?"],
                    "environment-result": ["Save Complete"],
                    "environment-exclusions": ["Shell", "Custom Commands"]
                ]
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                precondition(expected[state]!.allSatisfy { text.localizedCaseInsensitiveContains($0) }, "\(state) at \(width): \(text)")
                if state == "environment-confirmation" {
                    // Confirmation shows prepared requirements and their privacy disclosure.
                    // Inventory-wide coverage belongs in selection help.
                    func checkConfirmation(_ node: AnyObject, depth: Int = 0) {
                        guard depth < 40 else { return }
                        var labels = [node.accessibilityLabel?()].compactMap { $0 }
                        if let view = node as? NSObject, view.responds(to: #selector(NSAccessibilityProtocol.accessibilityValue)),
                           let value = view.perform(#selector(NSAccessibilityProtocol.accessibilityValue))?.takeUnretainedValue() as? String { labels.append(value) }
                        for label in labels {
                            precondition(!label.contains("Some Shell configuration could not be captured.")
                                && !model.environmentNotes.contains(where: { label.contains($0) }))
                        }
                        for child in node.accessibilityChildren?() ?? [] { checkConfirmation(child as AnyObject, depth: depth + 1) }
                    }
                    checkConfirmation(host)
                    precondition(text.contains("Ready to Save") && !text.contains("Needs Attention") && text.localizedCaseInsensitiveContains("plaintext"))
                }
                if state == "environment-exclusions" { precondition(!text.contains("Variables & PATH")) }
                if state == "environment-mixed" || state == "environment-exclusions" {
                    precondition(!text.localizedCaseInsensitiveContains("plaintext") && !text.contains("Excluded declarations")
                                 && !text.contains("Limited coverage") && !text.contains("Shell Settings") && !text.contains("Completion"))
                }
                precondition(!text.contains("2 of 1 selected") && !text.localizedCaseInsensitiveContains("Rebuild and Check are unavailable"))
                if state == "environment-alignment" {
                    // Vision identifies the two captions, but its inferred word
                    // boxes can extend several points past identical glyphs.
                    // Compare the first rendered digit in each caption.
                    let counts = try (recognition.results ?? []).compactMap { observation -> CGFloat? in
                        guard let line = observation.topCandidates(1).first,
                              let range = line.string.range(of: "1 item included"),
                              let box = try line.boundingBox(for: range)?.boundingBox else { return nil }
                        let scale = CGFloat(bitmap.pixelsWide) / CGFloat(width)
                        let left = box.minX * CGFloat(bitmap.pixelsWide)
                        let top = Int((1 - box.maxY) * CGFloat(bitmap.pixelsHigh))
                        let bottom = Int((1 - box.minY) * CGFloat(bitmap.pixelsHigh))
                        let digit = (Int(left - 6 * scale)...Int(left + 8 * scale)).first { x in
                            (top...bottom).contains { y in
                                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                                return pixel.alphaComponent > 0.9 && pixel.brightnessComponent < 0.65
                            }
                        }
                        return digit.map { CGFloat($0) / scale }
                    }
                    precondition(counts.count == 2 && abs(counts[0] - counts[1]) < 2,
                                 "Variables & PATH and Extensions count alignment at \(width): \(counts), \(text)")
                }
            }
            if state == "b4-confirmation", width == 985 {
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
                for label in ["save this environment?", "eight-items.mbt", "included in this capture", "aliases & functions",
                              "ready to save", "scripts", "6 items included", "2 items included", "selected script files will be saved unencrypted"] {
                    precondition(text.contains(label), "Missing " + label + " in Confirmation: " + text)
                }
                precondition(!text.contains("settings are not encrypted") && !text.contains("3 aliases"))
            }
            if state.hasPrefix("shell-custom"), width == 985, !dark {
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
                precondition(text.contains("scripts"))
                if state == "shell-custom-checking" { precondition(text.contains("checking")) }
                precondition(!text.contains("inspect") && !text.contains("optional executable-code transfer") && !text.contains("as authorized in selection"))
                let warning = model.state == .confirmation ? "selected script files will be saved unencrypted" : "script files are saved unencrypted"
                if state == "shell-custom-collapsed" {
                    precondition(!text.contains(warning) && !text.contains("platform-info"), "Collapsed Scripts shows only its category row")
                } else {
                    precondition(text.contains(warning) == (model.state == .confirmation) && text.contains("platform-info"), "Confirmation discloses unencrypted saving; Selection keeps the disclosure in Scripts Info")
                }
            }
            if state == "consistency-result" {
                let recognition = VNRecognizeTextRequest(); recognition.recognitionLevel = .accurate
                try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([recognition])
                let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
                precondition(text.components(separatedBy: "needs attention").count - 1 == 3,
                    "Only the summary and two final functional headers repeat the visible status: " + text)
                for expected in ["save complete", "shell coverage is incomplete", "saved supported state may be incomplete", "custom commands", "aliases", "done"] {
                    precondition(text.contains(expected), "Narrow/normal Capture Result retains readable content: " + expected)
                }
            }
            let output = DesktopTestArtifacts.directory
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("CaptureUIv2-\(state)\(expanded ? "-expanded" : "")-\(width)\(dark ? "-dark" : "").png"))
            window.close()
        }
    }
    @MainActor static func developerSelectionChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let rows = [row("git-configuration", mode: "category"), row("git-repositories", mode: "items", items: ["Macseed"]),
            row("ssh-configuration", mode: "items", items: ["development", "work"]),
            row("workspace-folders", mode: "items", items: ["Projects"]), row("vscode-workspaces", mode: "items", items: ["Development"]),
            row("shell-zsh", mode: "category")]
        try JSONSerialization.data(withJSONObject: rows).write(to: core.appendingPathComponent("inventory.json"))
        let ids = [String(repeating: "a", count: 64), String(repeating: "b", count: 64)]
        let keys: [Object] = ids.enumerated().map { index, id in
            ["item_id": id, "label": index == 0 ? "personal_key" : "work_key", "key_type": "ssh-ed25519",
             "validation": "candidate_requires_pair_validation", "fingerprint": "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        }
        try JSONSerialization.data(withJSONObject: ["status": "present", "items": keys]).write(to: core.appendingPathComponent("secure-inventory.json"))
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.selectedSecureIdentities.isEmpty)
        precondition(DeveloperSelectionGroup.allCases.map(\.title) == ["Git", "SSH", "Workspace", "Shell"])
        let initial = model.selection
        let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
        for group in DeveloperSelectionGroup.allCases {
            precondition(model.developerGroupState(group) == .none)
            model.selectDeveloperGroup(group, included: true)
            precondition(model.developerGroupState(group) == .all)
            model.selectDeveloperGroup(group, included: false)
            precondition(model.selection == initial)
        }
        model.toggleAll(); model.toggleAll()
        precondition(model.selectedSecureIdentities.isEmpty, "Global selection never opts into secrets")
        let expanded = DeveloperSelectionGroup.disclosureIDs(model.categories.map(\.id) + [CaptureHierarchy.secureTransferID])
        precondition(!expanded.contains(CaptureHierarchy.sectionID(.advanced)))
        let beforeExpansion = model.selection
        precondition(CaptureHierarchy.toggled(CaptureHierarchy.toggled([], ids: expanded), ids: expanded).isEmpty)
        precondition(model.selection == beforeExpansion)
        func snapshot(_ name: String, expansion: Set<String>) async throws {
            guard !CommandLine.arguments.contains("--no-renders") else { return }
            _ = NSApplication.shared
            NSApp.appearance = NSAppearance(named: .aqua)
            let view = VStack(alignment: .leading, spacing: 16) {
                WorkspaceHeader(title: "Capture", subtitle: "Review and select", symbol: ProductTask.capture.symbol)
                CaptureView(model: model, runtime: runtime, showsActions: false,
                    categoryTreeExpansion: .constant(expansion), experiencedVisibility: .constant(true))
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
            precondition((x.max()! - x.min()!) < 1, "All four master checkbox columns align")
            precondition(masters.first { $0.accessibilityLabel() == "Select SSH" }!.state == (model.developerGroupState(.ssh) == .all ? .on : model.developerGroupState(.ssh) == .mixed ? .mixed : .off))
            let output = DesktopTestArtifacts.directory.appendingPathComponent("DeveloperSelection")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        try await snapshot("capture-collapsed-light", expansion: [])
        try await snapshot("capture-expanded-light", expansion: expanded)
        model.selectItem("ssh-configuration", item: "development", included: true)
        model.selectSecureIdentity(ids[0], included: true)
        precondition(model.developerGroupState(.ssh) == .mixed)
        try await snapshot("capture-ssh-partial-light", expansion: expanded)
        model.selectDeveloperGroup(.ssh, included: true)
        precondition(model.selectedSecureIdentities == [ids[0]] && model.developerGroupState(.ssh) == .mixed,
                     "Explicit group opt-in must not broaden an existing identity subset")
        model.selectAllSecureIdentities(included: true)
        precondition(model.developerGroupState(.ssh) == .all)
        try await snapshot("capture-ssh-full-light", expansion: expanded)
        let afterActions = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
        precondition(afterActions == requests, "Local controls never call Core")
        let selected = model.selection
        model.prepare(destination: root.appendingPathComponent("developer-selection.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation != nil)
        model.editSelection(); precondition(model.selection == selected)
        model.selectDeveloperGroup(.ssh, included: false)
        precondition(model.preparation == nil && model.selectedSecureIdentities.isEmpty)
        try JSONSerialization.data(withJSONObject: [row("shell-zsh", mode: "category", status: "unsupported", reason: "source_excluded")])
            .write(to: core.appendingPathComponent("inventory.json"))
        try JSONSerialization.data(withJSONObject: ["status": "observation_error", "items": []] as Object)
            .write(to: core.appendingPathComponent("secure-inventory.json"))
        model.scan(); await model.waitForCompletion()
        model.selectDeveloperGroup(.shell, included: true); model.selectDeveloperGroup(.ssh, included: true)
        precondition(!model.developerGroupAvailable(.shell) && !model.developerGroupAvailable(.ssh))
        precondition(model.selection.categories.isEmpty && model.selectedSecureIdentities.isEmpty)
        print("PASS: Capture developer siblings, native aggregate states/alignment, default-off/explicit SSH consent, subset preservation, unavailable children and preparation invalidation")
    }
    @MainActor static func main() async throws {
        defer { DesktopTestArtifacts.finish() }
        setbuf(stdout, nil)
        if CommandLine.arguments.contains("--settings-presentation-only") {
            try await settingsPresentationChecks()
            return
        }
        // Foundation resolves /private/var to /var, while Core requires Python's
        // canonical parent spelling. Use an explicit canonical fixture root.
        let scratch = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let lifecycle = CommandLine.arguments.contains("--completion-only") || CommandLine.arguments.contains("--settings-colors-only") || CommandLine.arguments.contains("--settings-scan-only") || CommandLine.arguments.contains("--settings-only") || CommandLine.arguments.contains("--environment-lifecycle-only") || CommandLine.arguments.contains("--environment-function-preview-only")
        let lifecycleRoot = URL(fileURLWithPath: scratch.path.hasPrefix("/var/") ? "/private" + scratch.path : scratch.path)
        let root = ProcessInfo.processInfo.environment["MACSEED_DESKTOP_TEST_ROOT"].map {
            URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("capture")
        } ?? (lifecycle ? lifecycleRoot : !Set(["--shell-ui-only", "--confirmation-ui-only", "--starship-confirmation-only", "--ssh-confirmation-only", "--environment-only"]).isDisjoint(with: CommandLine.arguments) ? scratch : URL(fileURLWithPath: "/private/tmp"))
            .appendingPathComponent("macseed-desktop-capture-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let python = URL(fileURLWithPath: CommandLine.arguments[2])
        if lifecycle {
            try await realCore(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, environmentOnly: true)
            return
        }
        if CommandLine.arguments.contains("--mixed-shell-only") || CommandLine.arguments.contains("--capture-gui-only") {
            try await realCore(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, mixedOnly: true, guiOnly: CommandLine.arguments.contains("--capture-gui-only"))
            return
        }
        if CommandLine.arguments.contains("--workspace-core-only") || CommandLine.arguments.contains("--overlap-core-only") {
            try await realCore(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python)
            return
        }
        if CommandLine.arguments.contains("--secure-invalidation-only") {
            try await secureCaptureInvalidationCheck(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python)
            return
        }
        if CommandLine.arguments.contains("--secure-capture-only") {
            try await secureCaptureChecks(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python)
            return
        }
        let core = root.appendingPathComponent("fake-core")
        try FileManager.default.createDirectory(at: core.appendingPathComponent("modules/core/application-interface"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("config"), withIntermediateDirectories: true)
        for path in ["modules/core/application-interface/core.py", "config/toolkit.conf", "bootstrap.sh"] { try Data().write(to: core.appendingPathComponent(path)) }
        try write("#!/bin/bash\nexec python3 -B fixture.py\n", core.appendingPathComponent("modules/core/application-interface/core.sh"))
        let inventory = [row("homebrew-packages", mode: "items", items: ["one", "two"], reason: "source_partial"),
                         row("macos-finder", mode: "category"), row("vscode-settings", mode: "category", status: "observation_error", reason: "observation_failed"),
                         row("shell-zsh", mode: "category", status: "unsupported", reason: "source_excluded"),
                         row("app-store", mode: "items", status: "unavailable", reason: "tool_unavailable"),
                         row("future-domain", mode: "future_mode")]
        try JSONSerialization.data(withJSONObject: inventory).write(to: core.appendingPathComponent("inventory.json"))
        try write("success", core.appendingPathComponent("mode"))
        try write("""
        import hashlib, json, pathlib, signal, sys, time, os
        request = json.loads(sys.stdin.buffer.read())
        assert request['operation'] in ('capabilities', 'capture_prepare', 'capture_execute', 'capture_script_inspect')
        with open('requests.jsonl', 'a') as stream: stream.write(json.dumps(request) + '\\n')
        params = request.get('parameters', {}); selection = params.get('selection'); mode = pathlib.Path('mode').read_text()
        prepared_id = hashlib.sha256(json.dumps(selection, sort_keys=True).encode()).hexdigest()
        secure_path = pathlib.Path('secure-inventory.json')
        secure = json.loads(secure_path.read_text()) if secure_path.exists() else dict(status='unavailable', items=[])
        assert selection is None or set(selection['secure_identities']) <= {item['item_id'] for item in secure['items']}
        if request['operation'] == 'capture_execute': assert selection['secure_identities'] == []
        sequence = 0; published = False
        def emit(kind, data=None):
            global sequence
            sequence += 1
            event = dict(protocol_version=1, operation_id=request['operation_id'], sequence=sequence, type=kind)
            if data is not None: event['data'] = data
            print(json.dumps(event), flush=True)
        def stop(signum, frame):
            emit('failed', dict(code='cancelled', publication_occurred=published)); sys.exit(130)
        signal.signal(signal.SIGTERM, stop)
        emit('started')
        if request['operation'] == 'capabilities':
            features = {} if mode == 'legacy_capture' else dict(shell_environment_capture=dict(version=2, restore_supported=mode in ('environment_recovery', 'starship'), explicit_plaintext=True))
            if mode == 'starship': features['starship'] = dict(version=1, restore_supported=True, explicit_activation=True, required_feature={'starship':1})
            emit('result', dict(protocol_version=1, product_version='3.4.0', operations=['capture_prepare','capture_execute'], features=features))
            emit('completed'); sys.exit(0)
        if mode == 'legacy_capture':
            assert 'shell_environment' not in params and 'shell_plaintext_ids' not in params
        if request['operation'] == 'capture_script_inspect':
            if mode == 'slow_inspection': time.sleep(10)
            entries = json.loads(pathlib.Path('shell-scripts.json').read_text())
            result = []
            for entry in entries:
                key = hashlib.sha256(('shell-script:'+entry['path']).encode()).hexdigest()
                if key in params['scripts']:
                    status = entry.get('eligibility','qualified')
                    result.append(dict(id=key, observation_id=params['scripts'][key], status=status,
                        reason=None if status=='qualified' else 'script_sensitive_indicator'))
            emit('result', dict(scripts=result, shell_script_policy=params.get('shell_script_policy'))); emit('completed'); sys.exit(0)
        emit('phase_started', dict(phase='discovery'))
        if mode == 'slow_scan':
            while True: time.sleep(.05)
        if mode == 'prepare_failure': emit('failed', dict(code='capture_discovery_failed', publication_occurred=False)); sys.exit(2)
        if mode == 'protocol': print('bad JSON', flush=True); sys.exit(0)
        rows = json.loads(pathlib.Path('inventory.json').read_text())
        for row in rows:
            if request['operation'] == 'capture_execute' and mode == 'missing_category_event' and row['domain'] == 'homebrew-packages': continue
            emit('capture_category', {key:row[key] for key in ('domain', 'status', 'reason')})
        extra = pathlib.Path('extra-notices.json')
        if request['operation'] == 'capture_execute' and extra.exists():
            for event in json.loads(extra.read_text()): emit('capture_category', event)
        emit('phase_completed', dict(phase='discovery'))
        if selection is not None and mode in ('invalid_workspace_selection', 'workspace_dependency_missing', 'workspace_path_conflict', 'capture_source_unavailable', 'script_transfer_unsupported'):
            emit('failed', dict(code=mode, publication_occurred=False)); sys.exit(2)
        if request['operation'] == 'capture_prepare':
            if mode == 'prepare_diagnostics' and selection:
                assert os.environ.get('MACSEED_CAPTURE_DIAGNOSTICS') == '1'
                path = pathlib.Path(os.environ['TMPDIR']) / 'capture-binding.json'
                with os.fdopen(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), 'w') as stream:
                    json.dump(dict(prepared_id=prepared_id, parts={'fixture': 'private-component-marker'}), stream)
            summary = dict(selected_domains=0, selected_items=0, secure_identity_count=0)
            if selection:
                summary['selected_domains'] = len(selection['categories']) + len(selection['items'])
                summary['selected_items'] = sum(map(len, selection['items'].values())) + sum(len(row['items']) for row in rows if row['domain'] in selection['categories'])
                summary['secure_identity_count'] = len(selection['secure_identities'])
            result = dict(prepared_capture_id=prepared_id, inventory=[] if mode == 'empty_inventory' else rows,
                 selection=selection, summary=summary, secure_identities=secure)
            if any('environment' in item for row in rows for item in row['items']):
                result['shell_environment'] = dict(available=True, explanations=[])
                assert params.get('shell_environment') is True
                selected = set((selection or {}).get('items', {}).get('shell-zsh', []))
                env = {item['item_id'] for row in rows for item in row['items'] if 'environment' in item}
                assert set(params['shell_plaintext_ids']) == selected & env
                if selected & env and selected - env: summary['selected_domains'] += 1
                if mode == 'starship' and any(i.startswith('shell-starship-') for i in selected) and any(i.startswith('shell-variable:') for i in selected):
                    summary['selected_domains'] += 1
            if mode == 'environment_excluded':
                result['shell_functions'] = dict(status='unsupported', codes=['unsupported_context'])
                result['shell_environment'] = dict(available=True, explanations=['Unsupported Shell initializers are outside the saved scope.'])
            scripts = pathlib.Path('shell-scripts.json')
            if scripts.exists():
                aliases = next(row['items'] for row in rows if row['domain']=='shell-zsh')
                candidates = []
                for entry in json.loads(scripts.read_text()):
                    path = entry if isinstance(entry,str) else entry['path']
                    candidates.append(dict(id=hashlib.sha256(('shell-script:'+path).encode()).hexdigest(), path=path,
                        alias_ids=[row['item_id'] for row in aliases] if isinstance(entry,str) else entry['alias_ids'],
                        observation_id=hashlib.sha256(('observation:'+path+str(entry)).encode()).hexdigest(), independent=True))
                result['shell_script_candidates'] = candidates
                result['shell_script_policies'] = ['opaque-file-v4', 'opaque-file-v5']
                if 'shell_script_policy' in params:
                    result['shell_script_policy'] = params['shell_script_policy']
                    result['shell_script_selection'] = params.get('shell_script_selection', [])
                if selection:
                    selected = {row['item_id'] for row in aliases} if 'shell-zsh' in selection['categories'] else set(selection['items'].get('shell-zsh',[]))
                    matched = [dict(id=row['id'],path=row['path']) for row in candidates if selected.intersection(row['alias_ids']) or row['id'] in params.get('shell_script_selection',[])]
                    summary['selected_items'] += len(set(params.get('shell_script_selection',[])))
                    if params.get('shell_script_selection'): summary['selected_domains'] += 1
                    if matched: result['shell_scripts'] = matched
            emit('result', result)
            emit('completed'); sys.exit(0)
        assert params['expected_prepared_capture_id'] == prepared_id
        if mode == 'binding_mismatch':
            path = pathlib.Path(os.environ['TMPDIR']) / 'capture-binding.json'
            assert os.environ.get('MACSEED_CAPTURE_DIAGNOSTICS') == '1' and path.stat().st_mode & 0o777 == 0o600
            assert json.loads(path.read_text()) == dict(prepared_id=prepared_id, parts={'fixture': 'private-component-marker'})
            assert 'private-component-marker' not in json.dumps(request)
            emit('failed', dict(code='stale_prepared_capture', publication_occurred=False, domain='git-repositories',
                 capture_check='prepared_capture_id', discrepancy='selected_source', unexpected='private-component-marker'))
            sys.exit(2)
        if mode == 'stale_prepared_capture': emit('failed', dict(code=mode, publication_occurred=False)); sys.exit(2)
        emit('phase_started', dict(phase='bundle_creation'))
        if mode == 'kill_save': os.kill(os.getpid(), signal.SIGKILL)
        if mode == 'published_cancel': published = True
        if mode in ('slow_save', 'published_cancel'):
            while True: time.sleep(.05)
        if mode == 'execute_failure': emit('failed', dict(code='capture_failed', publication_occurred=False)); sys.exit(2)
        if mode in ('published_failure', 'publication_cleanup_failed'):
            pathlib.Path(params['destination']).write_bytes(b'preserved publication evidence')
            emit('failed', dict(code='capture_failed' if mode == 'published_failure' else mode, publication_occurred=True)); sys.exit(2)
        counts = {row['domain']:len(row['items']) for row in rows if row['domain'] in selection['categories'] and row['selection_mode']=='items'}
        counts.update({key:len(value) for key,value in selection['items'].items()})
        if params.get('shell_script_policy') in ('opaque-file-v4', 'opaque-file-v5') and pathlib.Path('shell-scripts.json').exists():
            aliases = next(row['items'] for row in rows if row['domain']=='shell-zsh')
            selected = {row['item_id'] for row in aliases} if 'shell-zsh' in selection['categories'] else set(selection['items'].get('shell-zsh',[]))
            standalone = sum(hashlib.sha256(('shell-script:'+entry['path']).encode()).hexdigest() in params.get('shell_script_selection',[]) and not selected.intersection(entry['alias_ids']) for entry in json.loads(pathlib.Path('shell-scripts.json').read_text()))
            if standalone: counts['shell-zsh'] = counts.get('shell-zsh',0)+standalone
        saved_scripts = []
        if params.get('shell_script_selection'):
            for entry in json.loads(pathlib.Path('shell-scripts.json').read_text()):
                key = hashlib.sha256(('shell-script:'+entry['path']).encode()).hexdigest()
                if key in params['shell_script_selection']:
                    saved_scripts.append(dict(id=key, path=entry['path'], alias_ids=sorted(selected.intersection(entry['alias_ids'])), independent=True))
        environment = bool(params.get('shell_plaintext_ids'))
        typed = environment or any(key.startswith('shell-function:') for key in selection['items'].get('shell-zsh', []))
        if typed:
            counts['shell-zsh'] = len(selection['items']['shell-zsh']) + len(saved_scripts)
            saved_scripts = [dict(row, alias_ids=[]) for row in saved_scripts]
        if mode == 'missing_item_counts': counts = {}
        if mode == 'wrong_item_counts': counts = {key:value+1 for key,value in counts.items()}
        emit('result', dict(publication_occurred=mode!='unpublished', destination=params['destination'],
             prepared_capture_id='b'*64 if mode=='wrong_binding' else prepared_id,
             bundle=dict(format_version=1, selected_categories=[row['domain'] for row in rows if row['domain'] in selection['categories'] and row['selection_mode']=='category'], selected_item_counts=counts, secure_component=False, shell_script_candidates=saved_scripts, **({'required_features': {'shell-state': 2}, 'restore_supported': mode == 'environment_recovery',
                 'shell_functional_counts': dict(variables_path=len(params['shell_plaintext_ids']), scripts=len(saved_scripts),
                                                aliases_functions=len(selection['items']['shell-zsh'])-len(params['shell_plaintext_ids']))} if environment else {'required_features': {'shell-state': 1}} if typed else {}))))
        emit('completed'); sys.exit(0)
        """, core.appendingPathComponent("fixture.py"))
        let runtime = CoreRuntime(operationLogs: nil)
        let model = CaptureModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
        if CommandLine.arguments.contains("--starship-confirmation-only") || CommandLine.arguments.dropFirst(3).allSatisfy({ $0 == "--no-renders" }) {
            try await starshipConfirmationCheck(core: core, root: root, python: python)
            if CommandLine.arguments.contains("--starship-confirmation-only") { return }
        }
        if CommandLine.arguments.dropFirst(3).allSatisfy({ $0 == "--no-renders" }) {
            let environmentCore = root.appendingPathComponent("environment-core")
            try FileManager.default.copyItem(at: core, to: environmentCore)
            let isolated = CaptureModel(runtime: CoreRuntime(operationLogs: nil),
                location: CoreLocation(root: environmentCore, python: python, home: root, temporaryBase: root, toolDirectories: []))
            try await environmentSelectionCheck(model: isolated, core: environmentCore, root: root)
        }
        if CommandLine.arguments.contains("--environment-only") {
            // A native popover can stop Swift's command-line async-main loop.
            // Keep the fixture's event loop alive through dismissal and the final assertion.
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                    MainActor.assumeIsolated {
                        var result: Result<Void, Error>?
                        Task { @MainActor in
                            do { try await environmentSelectionCheck(model: model, core: core, root: root); result = .success(()) }
                            catch { result = .failure(error) }
                            CFRunLoopStop(CFRunLoopGetMain())
                        }
                        while result == nil {
                            let status = CFRunLoopRunInMode(.defaultMode, Date.distantFuture.timeIntervalSinceNow, false)
                            precondition(status != .finished || result != nil)
                        }
                        done.resume(with: result!)
                    }
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            print("PASS: Variables & PATH selection, script consent, counts, Confirmation and exclusions"); return
        }
        if CommandLine.arguments.contains("--consistency-only") {
            try await captureConsistencyChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--terminal-only") {
            try await captureTerminalChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--shell-ui-only") {
            try await shellParentUIChecks(model: model, runtime: runtime, core: core)
            return
        }
        if CommandLine.arguments.contains("--confirmation-ui-only") {
            try await shellConfirmationUICheck(model: model, runtime: runtime, core: core, root: root); return
        }
        if CommandLine.arguments.contains("--shell-counts-only") {
            try await shellCounterChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--shell-copy-only") {
            try await shellCustomSelectionChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--shell-prepare-only") || CommandLine.arguments.contains("--shell-custom-only") {
            try await shellPreparationChecks(model: model, runtime: runtime, core: core, root: root)
            try await shellCustomSelectionChecks(model: model, runtime: runtime, core: core, root: root)
            try await shellCounterChecks(model: model, runtime: runtime, core: core, root: root)
            try await realCore(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, shellOnly: true)
            return
        }
        if CommandLine.arguments.contains("--ssh-confirmation-only") {
            let id = String(repeating: "a", count: 64)
            try JSONSerialization.data(withJSONObject: [row("ssh-configuration", mode: "category")]).write(to: core.appendingPathComponent("inventory.json"))
            try JSONSerialization.data(withJSONObject: ["status": "present", "items": [[
                "item_id": id, "label": "fixture-key", "key_type": "ssh-ed25519", "validation": "candidate_requires_pair_validation",
                "fingerprint": "SHA256:" + Data(repeating: 1, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]]])
                .write(to: core.appendingPathComponent("secure-inventory.json"))
            model.scan(); await model.waitForCompletion()
            model.selectCategory("ssh-configuration", included: true)
            for secure in [false, true] {
                if model.state == .confirmation { model.editSelection() }
                model.selectSecureIdentity(id, included: secure)
                model.prepare(destination: root.appendingPathComponent(secure ? "secure.mbt" : "settings.mbt")); await model.waitForCompletion()
                precondition(model.state == .confirmation)
                let included = !model.preparation!.publicationSelection!.secureIdentities.isEmpty
                precondition(included == secure)
                let message = CaptureModel.confirmationPrivacyMessage(includesSSHIdentities: included)
                if secure {
                    let guidance = message!
                    precondition(guidance.contains("SSH identities are encrypted separately") && guidance.contains("not encrypted"))
                    precondition(guidance.contains("passphrase safe") && !guidance.contains("~/.ssh") && !guidance.contains("manually"))
                } else {
                    precondition(message == nil)
                }
            }
            precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("secure.mbt").path), "Confirmation does not save or import")
            print("PASS: Capture Confirmation concise encryption boundary and passphrase disclosure only for selected SSH identities; no destination restriction")
            return
        }
        if CommandLine.arguments.contains("--developer-selection-only") {
            try await developerSelectionChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--ssh-host-selection-only") {
            try await sshHostSelectionChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--capture-disclosure-only") {
            try await captureDisclosureChecks(model: model, runtime: runtime, core: core)
            return
        }
        if CommandLine.arguments.contains("--secure-selection-only") {
            try await secureSelectionChecks(model: model, core: core)
            return
        }
        if CommandLine.arguments.contains("--capture-result-only") {
            try await captureResultChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        if CommandLine.arguments.contains("--capture-visual-only") {
            try await captureVisualChecks(model: model, runtime: runtime, core: core)
            return
        }
        if CommandLine.arguments.contains("--capture-policy-only") {
            try await capturePolicyChecks(model: model, runtime: runtime, core: core, root: root)
            return
        }
        let originalInventory = try Data(contentsOf: core.appendingPathComponent("inventory.json"))
        let requestsPath = core.appendingPathComponent("requests.jsonl")
        let originalRequests = try? Data(contentsOf: requestsPath)
        try await shellPreparationChecks(model: model, runtime: runtime, core: core, root: root)
        try await shellCustomSelectionChecks(model: model, runtime: runtime, core: core, root: root)
        try await shellCounterChecks(model: model, runtime: runtime, core: core, root: root)
        try await developerSelectionChecks(model: model, runtime: runtime, core: core, root: root)
        try originalInventory.write(to: core.appendingPathComponent("inventory.json"))
        try FileManager.default.removeItem(at: core.appendingPathComponent("secure-inventory.json"))
        if let originalRequests { try originalRequests.write(to: requestsPath) }
        else { try FileManager.default.removeItem(at: requestsPath) }
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.selectedDomainCount == 2 && model.selectedItemCount == 2)
        precondition(model.bulkState == .all && model.selection.secureIdentities.isEmpty)
        let renderSelection = model.selection
        try render(model, runtime, state: "review")
        try render(model, runtime, state: "review", expanded: true)
        precondition(model.selection == renderSelection && model.state == .review)
        let packages = model.categories.first { $0.id == "homebrew-packages" }!
        let finder = model.categories.first { $0.id == "macos-finder" }!
        precondition(packages.itemSelectable && packages.notices[0].requiresAttention)
        precondition(finder.selectable && !finder.itemSelectable && finder.headerSummary == "Whole category")
        precondition(!model.categories.first { $0.id == "future-domain" }!.selectable
                     && model.categories.first { $0.id == "future-domain" }!.headerSummary == "Not Supported")
        precondition(model.categories.first { $0.id == "vscode-settings" }!.display.hasAttention)
        model.selectItem(finder.id, item: "invented-setting", included: true)
        precondition(model.selection.items[finder.id] == nil && Set(model.selection.categories) == [finder.id, packages.id])
        model.selectItem(packages.id, item: "one", included: false)
        precondition(model.selectionState(packages) == .mixed && model.bulkState.bulkActionTitle == "Select All" && model.selectedItemCount == 1)
        precondition(model.selectionSummary == "2 domains selected · 1 item selected")
        model.toggleAll(); precondition(model.bulkState == .all && model.selectedItemCount == 2)
        model.toggleAll(); precondition(model.bulkState == .none && !model.canCreate && model.selection.categories.isEmpty && model.selection.items.isEmpty)
        model.selectCategory(finder.id, included: true)
        precondition(model.selectedDomainCount == 1 && model.selectedItemCount == 0 && model.selection.categories == [finder.id])
        model.selectCategory("vscode-settings", included: true)
        precondition(model.selectedDomainCount == 1)
        print("PASS: Real prepare payload mapping, item/category-only modes, mixed/bulk selection and observation/unsupported warnings")

        for name in ["Saved Environment", "Saved Environment.mbt", "Saved Environment.mbt.mbt"] {
            let normalized = CaptureDestination.normalized(root.appendingPathComponent(name))
            precondition(normalized.lastPathComponent == "Saved Environment.mbt")
            precondition(normalized.deletingLastPathComponent().path == root.path)
        }
        precondition(CaptureDestination.normalized(root.appendingPathComponent("my.archive.txt")).lastPathComponent == "my.archive.txt.mbt")
        let target = root.appendingPathComponent("selected.mbt")
        model.prepare(destination: target); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == 1)
        precondition(model.confirmationSummary == "1 domain selected · 0 items selected")
        precondition(model.confirmationAreas.map(\.content) == ["1 of 1"])

        precondition(model.destination == target && model.preparation?.selection?.secureIdentities.isEmpty == true)
        model.editSelection(); precondition(model.state == .review && model.preparation == nil)
        model.selectCategory(packages.id, included: true)
        model.prepare(destination: target); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 2)
        precondition(model.confirmationWarnings.map(\.id) == [packages.id])
        precondition(model.confirmationAreas.first { $0.id == packages.id }?.requiresAttention == true)

        let ordinaryFailure = CaptureFailure.runtime(.coreFailure("capture_validation_failed"))
        precondition(!ordinaryFailure.isOutdatedPreparation && ordinaryFailure.presentationTitle == "Needs Attention")
        precondition(ordinaryFailure.presentationMessage == ordinaryFailure.message)

        let captureSummary = CaptureSummaryPresentation.review(categories: model.categories, domainCount: model.selectedDomainCount, itemCount: model.selectedItemCount)
        precondition(captureSummary.domainCount == model.selectedDomainCount && captureSummary.itemCount == model.selectedItemCount)
        precondition(!model.supportsManualScripts && model.inventory.first { $0.domain == "shell-zsh" }?.status == "unsupported")
        precondition(!model.categories.contains { $0.id == "shell-zsh" }, "Legacy unsupported Shell stays in inventory, outside visible category totals")
        precondition(captureSummary.attentionCount == 2 && captureSummary.unsupportedCount == 1)
        let rows = CaptureReviewRow.project(model.categories)
        precondition(rows.flatMap(\.categories).count == model.categories.count)
        precondition(Set(rows.flatMap(\.categories).map(\.id)) == Set(model.categories.map(\.id)))
        precondition(rows.map(\.id) == ["app-store", "homebrew-packages", "macos-settings", "vscode-settings", "future-domain"])
        precondition(CaptureReviewRow.project([]).isEmpty)
        precondition(SelectionState.mixed.captureTitle == "Partially Selected")
        precondition(CaptureReviewRow.attentionMessage(rows) == "2 categories need attention")
        precondition(CaptureReviewRow.attentionMessage(rows.filter { !$0.needsAttention }) == nil)
        let futureRow = try JSONDecoder().decode(CoreCaptureInventoryRow.self,
            from: JSONSerialization.data(withJSONObject: row("future-domain", mode: "future", status: "unsupported")))
        let future = CaptureReviewRow.project([CaptureCategory(row: futureRow)])
        precondition(future.count == 1 && future[0].categories[0].id == "future-domain")
        precondition(future[0].categories[0].title == "future-domain" && !future[0].categories[0].selectable)
        precondition(CaptureReviewRow.attentionMessage(future) == nil)

        let confirmedSelection = model.selection
        try render(model, runtime, state: "confirmation")
        try render(model, runtime, state: "confirmation", expanded: true)
        precondition(model.selection == confirmedSelection && model.state == .confirmation)
        let preparedScope = model.preparation!
        let plannedTasks = CaptureTaskPresentation(categories: preparedScope.inventory.map { CaptureCategory(row: $0) }, selection: preparedScope.selection!, phase: .confirmation)
        let waitingTasks = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .progress)
        precondition(plannedTasks.domains.map(\.id) == waitingTasks.domains.map(\.id))
        precondition(waitingTasks.domains.flatMap(\.items).allSatisfy { $0.state == .waiting && $0.item.reason == nil })
        precondition(plannedTasks.domains.flatMap(\.items).contains { $0.item.reason == "source_partial" })
        precondition(plannedTasks.domains.first?.id == "homebrew-packages")
        let preparedPackages = plannedTasks.domains.first!
        precondition(preparedPackages.items.filter { $0.state == .planned }.count == 2)
        precondition(preparedPackages.items.filter { $0.item.reason == "source_partial" }.count == 1)
        let contents = CaptureConfirmationContents(preparedPackages.items)
        precondition(contents.ordinary.count == 2 && contents.problems.count == 1)
        precondition(contents.problems.first?.item.reason == "source_partial")
        precondition(Set(contents.ordinary.map(\.id)).isDisjoint(with: Set(contents.problems.map(\.id))))
        let reordered = CaptureConfirmationContents([contents.problems[0]] + contents.ordinary + [contents.problems[0]])
        precondition(reordered.ordinary.map(\.id) == contents.ordinary.map(\.id) && reordered.problems.count == 1)
        precondition(contents.itemProblems.isEmpty && contents.categoryProblems.count == 1)
        let wholeCategory = TaskItemPresentation(id: "whole", item: DisplayItem(id: "whole", title: "Future Domain",
            status: .ready, action: "Whole category"), state: .planned, captureRole: .wholeCategory)
        precondition(CaptureConfirmationContents([wholeCategory]).ordinary.isEmpty)
        precondition(CaptureConfirmationContents([wholeCategory]).explanations.count == 1)
        let settingsRow = try JSONDecoder().decode(CoreCaptureInventoryRow.self,
            from: JSONSerialization.data(withJSONObject: row("vscode-settings", mode: "category", reason: "source_partial")))
        let settingsDomain = CaptureTaskPresentation(categories: [CaptureCategory(row: settingsRow)],
            selection: CoreCaptureSelection(categories: ["vscode-settings"], items: [:], secureIdentities: []), phase: .confirmation).domains[0]
        let settingsContents = CaptureConfirmationContents(settingsDomain.items)
        precondition(settingsContents.ordinary.map { $0.item.title } == ["JSON configuration"])
        precondition(settingsContents.explanations[0].item.action.contains("settings.json"))
        precondition(settingsContents.categoryProblems.count == 1 && settingsContents.itemProblems.isEmpty)

        var firstProblem = contents.problems[0]
        firstProblem.captureRole = nil
        let secondProblem = TaskItemPresentation(id: "independent", item: DisplayItem(id: "independent", title: firstProblem.item.title,
            status: firstProblem.item.status, action: firstProblem.item.action, reason: firstProblem.item.reason), state: .attention)
        let mixedProblems = CaptureConfirmationContents([wholeCategory, contents.problems[0], firstProblem, secondProblem])
        precondition(mixedProblems.ordinary.isEmpty && mixedProblems.itemProblems.map(\.id) == [firstProblem.id, secondProblem.id])
        precondition(mixedProblems.categoryProblems.isEmpty, "Same structured fact is shown once at item level")
        let independentCategory = TaskItemPresentation(id: "category-source", item: DisplayItem(id: "category-source", title: firstProblem.item.title,
            status: .attention, action: firstProblem.item.action, reason: firstProblem.item.reason), state: .attention, captureRole: .categoryWarning)
        let combined = CaptureConfirmationContents([independentCategory, firstProblem, secondProblem])
        precondition(combined.itemProblems.map(\.id) == [firstProblem.id, secondProblem.id] && combined.categoryProblems.count == 1)
        precondition(CaptureConfirmationContents(contents.ordinary).problems.isEmpty)



        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publicationEvidence == .occurred && model.publication?.destination == target.path)
        precondition(model.publication?.bundle.capturedDomains.count == 2 && model.resultNotices.count == 1)
        try render(model, runtime, state: "result")
        try render(model, runtime, state: "result", expanded: true)
        let captured = model.publication!.bundle
        let resultTasks = CaptureTaskPresentation(categories: preparedScope.inventory.map { CaptureCategory(row: $0) }, selection: preparedScope.selection!,
            phase: .result, publication: model.publication, notices: model.resultNotices)
        precondition(resultTasks.domains.map(\.id) == plannedTasks.domains.map(\.id))
        precondition(resultTasks.domains.first { $0.id == "homebrew-packages" }?.state == .attention)
        precondition(resultTasks.domains.first { $0.id == "macos-settings" }?.state == .completed)
        precondition(CaptureConfirmationContents(resultTasks.domains.first { $0.id == "macos-settings" }!.items).ordinary.map { $0.item.title } == ["Finder"])
        let unknownResult = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .result,
            capturedDomains: captured.capturedDomains)
        precondition(unknownResult.domains.allSatisfy { $0.state == .unverified })
        precondition(unknownResult.domains.flatMap(\.items).allSatisfy { $0.state != .completed })

        precondition(resultTasks.domains.flatMap(\.items).contains { $0.state == .attention && $0.item.reason == "source_partial" })
        let resultMetrics = CaptureSummaryPresentation(domainCount: captured.capturedDomains.count, itemCount: captured.itemCount, attentionCount: 1, unsupportedCount: 0, captured: true)
        precondition(resultMetrics.metrics.first?.title == "Captured Domains" && resultMetrics.domainCount == 2 && resultMetrics.itemCount == 2)
        let requests = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8).split(separator: "\n")
        let sent = try requests.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! Object }
        precondition(sent.map { $0["operation"] as! String } == ["capture_prepare", "capture_prepare", "capture_prepare", "capture_execute"])
        precondition((sent[0]["parameters"] as! Object)["selection"] is NSNull)
        let execution = sent.last!["parameters"] as! Object
        let firstSelection = (sent[1]["parameters"] as! Object)["selection"] as! Object
        let finalSelection = (sent[2]["parameters"] as! Object)["selection"] as! NSDictionary
        precondition(firstSelection["categories"] as? [String] == ["macos-finder"])
        precondition(finalSelection.isEqual(execution["selection"] as! NSDictionary))
        precondition(execution["expected_prepared_capture_id"] as? String == preparedScope.preparedCaptureID)
        precondition((execution["selection"] as! Object)["categories"] as? [String] == ["homebrew-packages", "macos-finder"])
        print("PASS: Destination → fresh selected preparation → inline confirmation → bound execution and published result/warnings")
        if CommandLine.arguments.contains("--result-actions-only") {
            let before = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            model.done()
            precondition(model.state == .idle && model.publication == nil && model.preparation == nil && model.destination == nil)
            precondition(model.inventory.isEmpty && model.selectedCategories.isEmpty && model.selectedItems.isEmpty && model.operationID == nil)
            precondition(!runtime.isActive && (try! Data(contentsOf: core.appendingPathComponent("requests.jsonl"))) == before)
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review && !model.inventory.isEmpty)
            print("PASS: Done returns Capture to pre-scan idle without Core requests; Capture Again retains scan")
            return
        }


        try await captureConsistencyChecks(model: model, runtime: runtime, core: core, root: root)
        try await captureResultChecks(model: model, runtime: runtime, core: core, root: root)
        try await captureTerminalChecks(model: model, runtime: runtime, core: core, root: root)
        try await capturePolicyChecks(model: model, runtime: runtime, core: core, root: root)
        try await captureVisualChecks(model: model, runtime: runtime, core: core)
        for code in ["invalid_workspace_selection", "workspace_dependency_missing", "workspace_path_conflict", "capture_source_unavailable"] {
            try write("success", core.appendingPathComponent("mode"))
            model.scan(); await model.waitForCompletion()
            let selection = model.selection
            try write(code, core.appendingPathComponent("mode"))
            model.prepare(destination: root.appendingPathComponent("not-yet-saving.mbt")); await model.waitForCompletion()
            precondition(model.state == .failed && !model.savingAttempted && model.publicationEvidence == .notOccurred)
            precondition(model.failure?.technicalReason == code && model.selection == selection)
            precondition(model.failure?.message != "Capture could not complete. Scan this Mac again before another attempt.")
            if ["workspace_dependency_missing", "workspace_path_conflict"].contains(code) {
                precondition(model.canReviewSelection)
                model.editSelection()
                precondition(model.state == .review && model.selection == selection)
            }
        }
        precondition(CaptureFailure.runtime(.coreFailure("private_token_shaped_value")).technicalReason == nil)
        for mode in ["prepare_failure", "empty_inventory", "protocol"] {
            try write(mode, core.appendingPathComponent("mode"))
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .failed && model.publication == nil && model.inventory.isEmpty && !model.canCreate)
        }
        try write("slow_scan", core.appendingPathComponent("mode"))
        model.scan(); await waitUntil(runtime) { !$0.events.isEmpty }
        model.cancel(); await model.waitForCompletion()
        precondition(model.state == .cancelled && model.publication == nil)
        for mode in ["stale_prepared_capture", "execute_failure", "unpublished", "wrong_binding", "missing_item_counts", "wrong_item_counts", "kill_save", "slow_save", "published_cancel"] {
            try write("success", core.appendingPathComponent("mode"))
            model.scan(); await model.waitForCompletion()
            model.prepare(destination: root.appendingPathComponent(mode + ".mbt")); await model.waitForCompletion()
            precondition(model.state == .confirmation)
            try write(mode, core.appendingPathComponent("mode"))
            model.create()
            if ["slow_save", "published_cancel"].contains(mode) {
                await waitUntil(runtime) { $0.events.contains { $0.phase == "bundle_creation" } }
                if mode == "slow_save" { try render(model, runtime, state: "saving") }
                model.cancel()
            }
            await model.waitForCompletion()
            precondition(model.state != .result && model.publication == nil && model.preparation == nil && model.resultPresentation == nil)
            precondition(model.savingAttempted && !model.canReviewSelection)
            if mode == "stale_prepared_capture" {
                precondition(model.failure?.presentationTitle == "A New Scan Is Required")
                precondition(model.failure?.presentationMessage == "Macseed could not confirm that your selected environment is unchanged. Scan this Mac again.")
                precondition(model.failure?.technicalReason == "stale_prepared_capture" && model.publicationEvidence == .notOccurred)

                precondition(model.failure == .runtime(.coreFailure(mode)))
                let countBefore = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8).split(separator: "\n").count
                model.create(); await model.waitForCompletion()
                let countAfter = try String(contentsOf: core.appendingPathComponent("requests.jsonl"), encoding: .utf8).split(separator: "\n").count
                precondition(countBefore == countAfter, "No silent retry of stale execution")
            }
            if mode == "kill_save" { precondition(model.failure == .interrupted && model.publicationEvidence == .unknown && model.publicationMayHaveStarted) }
            if mode == "published_cancel" { precondition(model.state == .cancelled && model.publicationEvidence == .occurred && model.destination != nil) }
            if mode == "slow_save" { precondition(model.state == .cancelled && model.publicationEvidence == .notOccurred) }
        }
        try write("success", core.appendingPathComponent("mode"))
        model.scan(); await model.waitForCompletion()
        let existing = root.appendingPathComponent("existing.mbt")
        try write("existing user data", existing)
        model.prepare(destination: existing)
        let unchanged = try String(contentsOf: existing, encoding: .utf8)
        precondition(model.state == .failed && model.failure == .invalidDestination && unchanged == "existing user data")
        let macOSDomains = CaptureMacOSSettingsGroup.domainIDs
        let includedLabels = ["Show extensions", "Auto-hide", "Window tabbing", "Key repeat", "Tap to click", "Save location"]
        let groupedInventory = macOSDomains.enumerated().map { index, domain -> Object in
            var category = row(domain, mode: "category")
            category["included_settings"] = [["id": "setting-\(index)", "label": includedLabels[index]]]
            return category
        }
            + [row("homebrew-packages", mode: "items", items: ["one"])]
        try JSONSerialization.data(withJSONObject: groupedInventory).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        precondition(model.macOSSettings.state == .all && model.macOSSettings.summary == "6 of 6 selected")
        precondition(model.macOSSettings.children.enumerated().allSatisfy { index, category in
            category.row.includedSettings?.map(\.label) == [includedLabels[index]] && category.row.items.isEmpty
        })
        precondition(model.selectedDomainCount == 7 && model.selectedItemCount == 1 && !model.macOSSettings.hasAttention)
        let settingsSelection = model.selection
        try render(model, runtime, state: "macOS-settings", settingsOnly: true)
        precondition(model.selection == settingsSelection && model.selectedDomainCount == 7 && model.selectedItemCount == 1)
        let nestedTasks = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .confirmation)
        let children = CaptureSettingsPresentation.children(nestedTasks.domains)
        precondition(children.map(\.id) == macOSDomains)
        precondition(children.flatMap(\.items).map(\.id) == nestedTasks.domains.first { $0.id == "macos-settings" }!.items.map(\.id))
        precondition(CaptureSettingsPresentation.labels(model.inventory).values.flatMap { $0 }.count == 6)

        let macOSReviewRows = CaptureReviewRow.project(model.categories)
        precondition(macOSReviewRows.map(\.id) == ["homebrew-packages", "macos-settings"])
        precondition(macOSReviewRows.last?.categories.count == 6)
        let fullMacOS = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .confirmation)
            .domains.first { $0.id == "macos-settings" }!
        precondition(CaptureConfirmationContents(fullMacOS.items).ordinary.map { $0.item.title } == ["Finder", "Dock", "Windows", "Keyboard", "Trackpad", "Screenshots"])


        precondition(model.availableAreaCount == 7 && model.selectionSummary == "7 domains selected · 1 item selected")
        model.selectCategory("macos-finder", included: false)
        precondition(model.macOSSettings.state == .mixed && model.macOSSettings.summary == "5 of 6 selected")
        let partialMacOS = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .confirmation)
            .domains.first { $0.id == "macos-settings" }!
        precondition(CaptureConfirmationContents(partialMacOS.items).ordinary.map { $0.item.title } == ["Dock", "Windows", "Keyboard", "Trackpad", "Screenshots"])

        precondition(model.selectionSummary == "6 of 7 domains selected · 1 item selected")
        precondition(!model.selection.categories.contains("macos-finder"))
        model.selectMacOSSettings(included: false)
        precondition(model.macOSSettings.state == .none && model.macOSSettings.summary == "0 of 6 selected")
        precondition(model.selectedDomainCount == 1 && model.selectedItemCount == 1)
        model.selectMacOSSettings(included: true)
        precondition(model.macOSSettings.state == .all && Set(model.selectedCategories) == Set(macOSDomains))
        precondition(model.selection.items.isEmpty && Set(model.selection.categories) == Set(macOSDomains + ["homebrew-packages"]))
        model.toggleAll(); precondition(model.bulkState == .none && model.macOSSettings.state == .none)
        precondition(model.selectionSummary == "0 of 7 domains selected · 0 items selected")
        model.toggleAll(); precondition(model.bulkState == .all && model.macOSSettings.state == .all)
        model.prepare(destination: root.appendingPathComponent("grouped.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == 7)
        precondition(model.confirmationSummary == "7 domains selected · 1 item selected")
        precondition(model.confirmationAreas.count == 2)
        precondition(model.confirmationAreas.first { $0.id == "macos-settings" }?.content == "6 of 6")
        precondition(model.confirmationAreas.first { $0.id == "homebrew-packages" }?.content == "1")

        precondition(Set(model.preparation!.selection!.categories) == Set(macOSDomains + ["homebrew-packages"]))
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.capturedDomains.count == 7)
        let compactInventory = groupedInventory + [row("ssh-configuration", mode: "category", reason: "source_partial")]
        try JSONSerialization.data(withJSONObject: compactInventory).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        model.selectCategory("ssh-configuration", included: true)
        model.selectCategory("macos-dock", included: false)
        model.prepare(destination: root.appendingPathComponent("compact-summary")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.destination?.lastPathComponent == "compact-summary.mbt")
        precondition(model.confirmationAreas.first { $0.id == "macos-settings" }?.content == "5 of 6")
        precondition(model.confirmationAreas.first { $0.id == "ssh-configuration" }?.content == "Included")
        precondition(model.confirmationWarnings.map(\.id) == ["ssh-configuration"])
        let sshPrepared = model.preparation!
        let sshCategory = sshPrepared.inventory.map { CaptureCategory(row: $0) }.first { $0.id == "ssh-configuration" }!
        let sshResult = CaptureTaskPresentation(categories: sshPrepared.inventory.map { CaptureCategory(row: $0) }, selection: sshPrepared.selection!, phase: .result, capturedDomains: Set(sshPrepared.selection!.categories).union(sshPrepared.selection!.items.keys),
            notices: [DisplayCategory(id: sshCategory.id, title: sshCategory.title, symbol: sshCategory.symbol, items: sshCategory.notices)])
        precondition(sshResult.domains.first { $0.id == "ssh-configuration" }?.state == .attention)
        precondition(sshResult.domains.first { $0.id == "ssh-configuration" }?.items.contains { $0.item.reason == "source_partial" && $0.state == .attention } == true)
        precondition(model.confirmationSummary == "7 domains selected · 1 item selected")
        model.editSelection()
        precondition(model.state == .review && model.preparation == nil && model.selectionState(model.categories.first { $0.id == "macos-dock" }!) == .none)
        print("PASS: Prepared summary-only rows, category Included, partial macOS grouping, visible deduplicated warnings and destination normalization")
        let attentionInventory = [row("macos-finder", mode: "category", status: "observation_error", reason: "observation_failed"),
                                  row("macos-dock", mode: "category", status: "unsupported", reason: "source_excluded"),
                                  row("macos-windows", mode: "category", status: "unavailable", reason: "source_absent")]
            + macOSDomains.dropFirst(3).map { row($0, mode: "category", reason: $0 == "macos-trackpad" ? "source_partial" : nil) }
        try JSONSerialization.data(withJSONObject: attentionInventory).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        precondition(model.macOSSettings.state == .all && model.macOSSettings.summary == "3 of 3 selected" && model.macOSSettings.hasAttention)
        precondition(model.availableAreaCount == 3 && model.selectionSummary == "3 domains selected · 0 items selected")
        model.selectMacOSSettings(included: false); precondition(model.selectedDomainCount == 0)
        precondition(model.selectionSummary == "0 of 3 domains selected · 0 items selected")
        model.selectMacOSSettings(included: true)
        model.selectCategory("macos-finder", included: true)
        precondition(Set(model.selection.categories) == Set(macOSDomains.dropFirst(3)) && model.selection.items.isEmpty)
        print("PASS: macOS Settings all/mixed/none, parent/child/global selection, real IDs through prepare/execute and unavailable/attention aggregation")
        let initialWhole = [row("homebrew-packages", mode: "items", items: ["one", "two"])]
        try JSONSerialization.data(withJSONObject: initialWhole).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        let refreshedWhole = [row("homebrew-packages", mode: "items", items: ["one", "two", "three"])]
        try JSONSerialization.data(withJSONObject: refreshedWhole).write(to: core.appendingPathComponent("inventory.json"))
        model.prepare(destination: root.appendingPathComponent("fresh-whole.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.selectedItemCount == 3 && model.preparation?.summary.selectedItems == 3)
        let large = [row("homebrew-packages", mode: "items", items: (0..<2048).map { "package-\($0)" })]
        try JSONSerialization.data(withJSONObject: large).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        precondition(model.selectedItemCount == 2048 && model.selection.categories == ["homebrew-packages"] && model.selection.items.isEmpty)
        let compactRequest = try CoreRequest(.capturePrepare(selection: model.selection)).encoded()
        precondition(compactRequest.count < 4096)
        model.prepare(destination: root.appendingPathComponent("large.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 2048)
        model.editSelection()
        model.selectItem("homebrew-packages", item: "package-0", included: false)
        model.prepare(destination: root.appendingPathComponent("oversized-subset.mbt")); await model.waitForCompletion()
        precondition(model.state == .failed && model.failure == .runtime(.requestTooLarge) && model.publication == nil)
        precondition(model.failure?.message.contains("whole categories") == true)
        print("PASS: Large Select All uses compact whole-domain V1 selection; fresh confirmation reflects refreshed scope")
        let unresolved = CaptureModel(runtime: CoreRuntime(resolver: CoreLocationResolver(resources: root.appendingPathComponent("missing-runtime")), operationLogs: nil))
        unresolved.scan(); await unresolved.waitForCompletion()
        precondition(unresolved.state == .failed && unresolved.inventory.isEmpty && unresolved.publication == nil)
        #if DEBUG
        let demo = DemoSession(); demo.load(.captureSuccess)
        precondition(demo.captureState == .result && unresolved.publication == nil)
        #else
        precondition(!BuildFeatures.sampleExperience)
        #endif
        print("PASS: Prepare/protocol failure, cancellation, stale binding, no-clobber and no false success/fallback after failure/interruption/publication")
        try await secureSelectionChecks(model: model, core: core)
        try await realCore(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python)
        try await realCore(root: root.appendingPathComponent("shell-focused"), repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, shellOnly: true)
        try await settingsPresentationChecks()
        try await realCore(root: root.appendingPathComponent("environment-lifecycle"), repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, environmentOnly: true)
        try await realCore(root: root.appendingPathComponent("mixed-shell-focused"), repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, mixedOnly: true)
        try await realCore(root: root.appendingPathComponent("gui-mixed-focused"), repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python, mixedOnly: true, guiOnly: true)
        try await secureCaptureChecks(root: root, repository: URL(fileURLWithPath: CommandLine.arguments[1]), python: python)
    }
    @MainActor static func secureSelectionChecks(model: CaptureModel, core: URL) async throws {
        let path = core.appendingPathComponent("inventory.json"), securePath = core.appendingPathComponent("secure-inventory.json")
        let original = try Data(contentsOf: path)
        defer { try? original.write(to: path); try? FileManager.default.removeItem(at: securePath) }
        try write("success", core.appendingPathComponent("mode"))
        let rows = [row("homebrew-packages", mode: "items", items: ["fixture-package"]),
                    row("ssh-configuration", mode: "category"), row("git-configuration", mode: "category")]
        try JSONSerialization.data(withJSONObject: rows).write(to: path)
        let ids = [String(repeating: "a", count: 64), String(repeating: "b", count: 64)]
        let identities: [Object] = ids.enumerated().map { index, id in
            ["item_id": id, "label": "fixture_key_\(index)", "key_type": "ssh-ed25519", "validation": "candidate_requires_pair_validation",
             "fingerprint": "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")]
        }
        try JSONSerialization.data(withJSONObject: ["status": "present", "items": identities]).write(to: securePath)
        model.scan(); await model.waitForCompletion()
        func check(_ state: SelectionState, _ status: String) {
            let view = CaptureSecureTransferView(inventory: model.secureInventory, selected: model.selectedSecureIdentities)
            precondition(view.selectionState == state && view.selectionStatus == status)
        }
        precondition(model.state == .review && model.selectedSecureIdentities.isEmpty)
        check(.none, "Off")
        let ordinary = model.selection
        model.selectAllSecureIdentities(included: true)
        check(.all, "All Selected")
        precondition(model.selection.secureIdentities == ids && model.selection.categories == ordinary.categories && model.selection.items == ordinary.items)
        precondition(model.selectedDomainCount == 1 && model.selectedItemCount == 1)
        model.selectSecureIdentity(ids[0], included: false)
        check(.mixed, "1 of 2 selected")
        for _ in 0..<2 {
            model.toggleAll(in: .advanced)
            precondition(model.selectedSecureIdentities == [ids[1]], "Advanced bulk controls must preserve partial secure selection")
        }
        model.selectCategory("ssh-configuration", included: true)
        precondition(model.selectedSecureIdentities == [ids[1]])
        model.selectAllSecureIdentities(included: true)
        check(.all, "All Selected")
        model.selectAllSecureIdentities(included: false)
        check(.none, "Off")
        precondition(model.selectedCategories.contains("ssh-configuration"), "Clearing identities must preserve SSH Configuration")
        model.toggleAll(in: .advanced); model.toggleAll(in: .advanced)
        check(.none, "Off")
        model.selectSecureIdentity(ids[0], included: true)
        check(.mixed, "1 of 2 selected")
        model.selectSecureIdentity(ids[1], included: true)
        check(.all, "All Selected")
        for _ in 0..<2 {
            model.toggleAll(in: .advanced)
            precondition(model.selectedSecureIdentities == Set(ids), "Advanced bulk controls must preserve all secure selection")
        }
        model.prepare(destination: core.appendingPathComponent("selection-only.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.selection?.secureIdentities == ids)
        model.selectAllSecureIdentities(included: false)
        precondition(model.preparation != nil && model.selectedSecureIdentities == Set(ids), "Confirmation must remain read-only")
        model.editSelection()
        precondition(model.preparation == nil)
        model.selectAllSecureIdentities(included: false)
        precondition(model.preparation == nil && model.selectedSecureIdentities.isEmpty)
        model.prepare(destination: core.appendingPathComponent("fresh-selection-only.mbt")); await model.waitForCompletion()
        precondition(model.preparation?.selection?.secureIdentities.isEmpty == true && model.preparation?.summary.secureIdentityCount == 0)
        model.editSelection()
        model.selectAllSecureIdentities(included: true)
        for category in model.categories { model.selectCategory(category.id, included: false) }
        precondition(model.canCreate && model.selectedDomainCount == 0 && model.selectedItemCount == 0)
        precondition(model.bulkState(in: .advanced) == .none && model.selection.secureIdentities == ids)
        let advancedDisclosures = CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .advanced)
        precondition(!advancedDisclosures.contains(CaptureHierarchy.secureTransferID))
        let expanded: Set<String> = [CaptureHierarchy.secureTransferID]
        let toggled = CaptureHierarchy.toggled(expanded, ids: advancedDisclosures)
        precondition(toggled.contains(CaptureHierarchy.secureTransferID) && model.selection.secureIdentities == ids)
        model.prepare(destination: core.appendingPathComponent("secure-only-selection.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == 0
            && model.preparation?.summary.selectedItems == 0 && model.preparation?.summary.secureIdentityCount == 2)
        model.scan(); await model.waitForCompletion()
        check(.none, "Off")
        let summary = CaptureSummaryPresentation.review(categories: model.categories, domainCount: model.selectedDomainCount,
            itemCount: model.selectedItemCount, selection: model.selection, secureIdentityCount: model.selectedSecureIdentities.count)
        precondition(summary.attentionCount == 0, "Unselected identities must not fabricate attention")
        print("PASS: Secure master OFF-PARTIAL-ALL, independent Advanced/SSH Configuration/disclosure, secure-only preparation, fresh Scan reset and ordinary counts")
    }

    @MainActor static func waitUntil(_ runtime: CoreRuntime, predicate: (CoreRuntime) -> Bool) async {
        for _ in 0..<200 {
            if predicate(runtime) { return }
            try! await Task.sleep(nanoseconds: 20_000_000)
        }
        preconditionFailure("Fixture did not reach expected phase")
    }
    @MainActor static func shellPrepareCore(root: URL, core: URL, home: URL, bin: URL, python: URL) async throws {
        // Reuse production Discovery/Prepare/Protocol with disposable HOME and
        // unrelated collectors disabled only in this disposable Core copy.
        let bootstrap = core.appendingPathComponent("bootstrap.sh")
        let source = try String(contentsOf: bootstrap, encoding: .utf8)
        let marker = "source modules/discovery/workspace.sh\n"
        precondition(source.components(separatedBy: marker).count == 2)
        let disabled = ["discover_git", "discover_ssh_configuration", "export_vscode_settings", "discover_workspace",
            "export_finder_settings", "export_dock_settings", "export_windows_settings", "export_keyboard_settings", "export_trackpad_settings", "export_screenshots_settings"]
        try write(source.replacingOccurrences(of: marker, with: marker + disabled.map { "\($0)() { return 1; }\n" }.joined()), bootstrap)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        for path in [".ssh", ".local/bin"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        for name in ["fixture_one", "fixture_two"] {
            let keygen = Process()
            keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            keygen.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", home.appendingPathComponent(".ssh/" + name).path]
            keygen.standardOutput = FileHandle.nullDevice; keygen.standardError = FileHandle.nullDevice
            try keygen.run(); keygen.waitUntilExit(); precondition(keygen.terminationStatus == 0)
        }
        let aliases = (1...11).map { "alias fixture\($0)='ls -la'\n" }.joined() + "alias fixture_script='$HOME/.local/bin/fixture-helper'\n"
        try write("export FIXTURE_CONTEXT=stable\n" + aliases, home.appendingPathComponent(".zshrc"))
        // Metadata-only candidate: even unsupported code must never be run/read
        // into public Prepare evidence before explicit Capture consent.
        let helper = home.appendingPathComponent(".local/bin/fixture-helper")
        // The fixture uses plain bytes; the manual picker below also covers TextEncoding.
        try Data("#!/bin/sh\ntouch \"$HOME/must-not-run\"\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let before = try snapshot(home)
        let runtime = CoreRuntime(operationLogs: nil)
        let model = CaptureModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin]))
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.secureInventory.items.count == 2)
        let shell = model.categories.first { $0.id == "shell-zsh" }!
        precondition(shell.row.items.count == 12)
        for category in model.categories { model.selectCategory(category.id, included: category.id == shell.id) }
        for identity in model.secureInventory.items { model.selectSecureIdentity(identity.id, included: true) }
        for subset in [false, true] {
            if subset { model.editSelection(); model.selectItem(shell.id, item: shell.row.items[0].itemID, included: false) }
            let requested = model.selection
            precondition(subset ? requested.items[shell.id]?.count == 11 : requested.categories.contains(shell.id))
            model.prepare(destination: root.appendingPathComponent("production-shell.mbt")); await model.waitForCompletion()
            precondition(runtime.state == .completed && runtime.termination?.exitCode == 0)
            precondition(model.state == .confirmation && model.preparation?.selection == requested)
            precondition(model.preparation?.summary.selectedItems == (subset ? 11 : 12) && model.preparation?.summary.secureIdentityCount == 2)
            precondition(model.preparation?.shellScripts?.map(\.path) == [".local/bin/fixture-helper"] && model.authorizedShellScripts.isEmpty)
            let evidence = try JSONEncoder().encode(runtime.latestResult!.fields["data"]!)
            let text = String(decoding: evidence, as: UTF8.self)
            precondition(!text.contains("must-not-run") && !text.contains("PRIVATE KEY") && !text.contains(home.path))
        }
        let after = try snapshot(home)
        precondition(after == before)
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("production-shell.mbt").path))
        print("PASS: production Core Shell capability 3 → native Confirmation, 12/11 aliases, two SSH identities, metadata-only consent and unchanged disposable HOME")
        try await manualScriptsCore(model: model, runtime: runtime, home: home, root: root)
    }

    @MainActor static func manualScriptsCore(model: CaptureModel, runtime: CoreRuntime, home: URL, root: URL) async throws {
        let maximumIDs = (0..<128).map { String(format: "%064x", $0) }
        let maximumPaths = (0..<128).map { "/" + String(repeating: "a", count: 1019) + String(format: "%04d", $0) }
        let maximum = CoreRequest(.captureExecute(selection: .init(categories: [], items: [:], secureIdentities: []),
            destination: root.appendingPathComponent("maximum.mbt").path, preparedID: String(repeating: "a", count: 64)),
            shellScriptIDs: maximumIDs, shellScriptSelection: maximumIDs, shellScriptPolicy: "opaque-file-v5", shellScriptPaths: maximumPaths)
        let wire = try maximum.wire()
        precondition(wire.request.count <= 4096 && wire.manifest!.count <= 262144 && wire.manifest!.count > 4096)
        let reference = try JSONSerialization.jsonObject(with: wire.request) as! [String: Any]
        precondition((reference["parameters"] as! [String: Any])["script_manifest"] is String)
        print("PASS: maximum native Scripts request uses \(wire.request.count)-byte envelope and \(wire.manifest!.count)-byte private manifest")
        let picker = CaptureView.scriptPicker()
        precondition(picker.allowsMultipleSelection && picker.canChooseFiles && !picker.canChooseDirectories)
        precondition(!picker.resolvesAliases && picker.allowedContentTypes.isEmpty)
        model.editSelection()
        let linked = home.appendingPathComponent(".local/bin/fixture-helper")
        let oldIDs = model.shellScriptCandidates.map(\.id)
        model.addShellScripts([linked, linked]); await model.waitForCompletion()
        precondition(model.shellScriptCandidates.map(\.id) == oldIDs && model.authorizedShellScripts.isEmpty && model.shellInspectionError == nil)
        for identity in model.secureInventory.items { model.selectSecureIdentity(identity.id, included: false) }
        for (aliases, scripts, domains, items) in [(true, false, 1, 12), (true, true, 2, 13), (false, true, 1, 1), (false, false, 0, 0)] {
            model.selectCategory("shell-zsh", included: aliases)
            model.selectAllShellScripts(included: scripts); await model.waitForCompletion()
            precondition(model.selectedDomainCount == domains && model.selectedItemCount == items, "aliases=\(aliases) scripts=\(scripts): domains=\(model.selectedDomainCount) items=\(model.selectedItemCount) state=\(model.state) inspection=\(String(describing: model.shellInspectionError)) evidence=\(model.shellScriptInspections)")
            if domains > 0 {
                model.prepare(destination: root.appendingPathComponent("count-review.mbt")); await model.waitForCompletion()
                precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == domains && model.preparation?.summary.selectedItems == items)
                model.editSelection()
            }
        }
        // Remove only this disposable fixture's aliases. The real Capture model
        // must expose Add Script and complete publication with zero aliases.
        try FileManager.default.removeItem(at: home.appendingPathComponent(".zshrc"))
        let urls = ["manual.sh", "manual.zsh", "manual.py", "manual-command"].map { home.appendingPathComponent(".local/bin/" + $0) }
        for (index, url) in urls.enumerated() {
            let text = index == 2 ? "#!/usr/bin/env python3\nprint('fixture')\n" : "#!/bin/sh\r\ntouch \"$HOME/must-not-run\"\r\n"
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: index == 1 ? 0o600 : 0o700], ofItemAtPath: url.path)
        }
        let quarantine = Process(); quarantine.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        quarantine.arguments = ["-w", "com.apple.quarantine", "0083;12345678;MacseedFixture;", urls[0].path]
        try quarantine.run(); quarantine.waitUntilExit(); precondition(quarantine.terminationStatus == 0)
        let original = try snapshot(home)
        model.scan(); await model.waitForCompletion()
        for category in model.categories { model.selectCategory(category.id, included: false) }
        precondition(model.state == .review && model.supportsManualScripts && model.shellScriptCandidates.isEmpty)
        precondition(!model.canCreate)
        let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID, ShellCommandPresentation.scriptsID])
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previousAccessibility = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previousAccessibility, forAttribute: enhanced) }
        func elements(_ value: AnyObject, depth: Int = 0) -> [AnyObject] {
            guard depth < 30 else { return [] }
            return [value] + (value.accessibilityChildren?() ?? []).flatMap { elements($0 as AnyObject, depth: depth + 1) }
        }
        for width: CGFloat in [580, 985] {
            let host = NSHostingView(rootView: CaptureView(model: model, runtime: runtime, showsActions: false,
                categoryTreeExpansion: .constant(tree), experiencedVisibility: .constant(true)))
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 1400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            defer { window.contentView = nil; window.close() }
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            let button = elements(host).first { $0.accessibilityLabel?() == "Add Script…" }
            if button?.accessibilityRole?() != .button || button?.isAccessibilityEnabled?() != true {
                print("Manual Scripts AX:", elements(host).map { "\($0.accessibilityLabel?() ?? ""):\($0.accessibilityRole?()?.rawValue ?? ""):\(String(describing: $0.isAccessibilityEnabled?()))" })
                if let output = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"], let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent("manual-scripts-probe.png"))
                }
            }
            precondition(button?.accessibilityRole?() == .button && button?.isAccessibilityEnabled?() == true,
                         "Empty real Capture must expose an enabled Add Script button at both widths")
            let frame = button!.accessibilityFrame!()
            let visible = window.convertToScreen(host.convert(host.bounds, to: nil))
            precondition(frame.width > 0 && frame.width < 160 && frame.minX >= visible.minX && frame.maxX < visible.midX,
                         "Add Script is compact and left aligned at normal/narrow widths")
            host.rootView = CaptureView(model: model, runtime: runtime, showsActions: false,
                categoryTreeExpansion: .constant(tree.subtracting([ShellCommandPresentation.scriptsID])), experiencedVisibility: .constant(true))
            try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded()
            precondition(!elements(host).contains { $0.accessibilityLabel?() == "Add Script…" },
                         "Add Script belongs to expanded content, never the Scripts header")
        }
        model.addShellScripts(Array(urls.prefix(2))); await model.waitForCompletion()
        model.addShellScripts(Array(urls.suffix(2)) + [urls[0]]); await model.waitForCompletion()
        precondition(model.shellInspectionError == nil && model.shellScriptCandidates.count == 4)
        precondition(model.authorizedShellScripts.isEmpty && !model.canCreate)
        model.selectCollapsedShellScripts(included: true)
        let consent = model.shellParentConsent!
        model.resolveShellParent(consent, choice: .cancel)
        precondition(model.authorizedShellScripts.isEmpty && !model.canCreate)
        model.selectShellParent(included: true)
        model.resolveShellParent(model.shellParentConsent!, choice: .includeScripts)
        await model.waitForCompletion()
        precondition(model.authorizedShellScripts.count == 4 && model.selectedItemCount == 4 && model.selectedDomainCount == 1)
        precondition(model.selection == CoreCaptureSelection(categories: [], items: [:], secureIdentities: []))
        precondition(model.developerGroupState(.shell) == .all)
        let destination = root.appendingPathComponent("native-manual.mbt")
        model.prepare(destination: destination); await model.waitForCompletion()
        precondition(model.state == .confirmation, "Manual file-only Prepare must validate: \(String(describing: model.failure))")
        precondition(model.preparation?.summary.selectedItems == 4 && model.preparation?.standaloneScriptCount == 4)
        let tasks = CaptureTaskPresentation(categories: model.categories, selection: model.selection,
            phase: .confirmation, standaloneScripts: model.standaloneShellScripts)
        precondition(tasks.domains.count == 1 && tasks.domains[0].items.count == 4)
        precondition(Set(tasks.domains[0].items.map { $0.item.title }) == Set(urls.map(\.lastPathComponent)))
        precondition(Set(tasks.domains[0].items.compactMap { $0.item.pathHelp }) == Set(urls.map { "~/.local/bin/" + $0.lastPathComponent }))
        model.editSelection()
        precondition(model.authorizedShellScripts.count == 4)
        model.prepare(destination: destination); await model.waitForCompletion()
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.itemCount == 4)
        precondition(model.publication?.bundle.capturedDomains == ["shell-zsh"] && model.resultNotices.isEmpty)
        let result = CaptureTaskPresentation(categories: model.categories, selection: model.selection, phase: .result,
            publication: model.publication, standaloneScripts: model.standaloneShellScripts)
        precondition(result.domains[0].items.count == 4 && result.domains[0].items.allSatisfy { $0.state == .completed })
        let finalSource = try snapshot(home)
        precondition(finalSource == original)
        precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent("must-not-run").path))
        model.done(); model.scan(); await model.waitForCompletion()
        let bad = home.appendingPathComponent(".local/bin/unsupported.py")
        try Data("print('no supported shebang')\n".utf8).write(to: bad)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bad.path)
        let metadata = home.appendingPathComponent(".local/bin/metadata.sh")
        try write("#!/bin/sh\necho fixture\n", metadata, executable: true)
        model.addShellScripts([bad, metadata, urls[0]]); await model.waitForCompletion()
        precondition(model.shellScriptCandidates.count == 2 && model.authorizedShellScripts.isEmpty)
        precondition(model.shellScriptCandidates.contains { $0.path == ".local/bin/metadata.sh" }, "TextEncoding is supported by Scripts v5")
        precondition(model.shellInspectionError?.contains("unsupported.py") == true)
        precondition(model.shellInspectionError?.contains("metadata.sh") == false)
        print("PASS: native manual picker contract, duplicate/add-many/default-off/cancel consent, zero-alias Prepare → Confirmation → Execute → Result, rejection and unchanged source bytes")
    }

    @MainActor static func settingsLabels(_ capture: CaptureModel) throws {
        let items = capture.settingItems
        let expected = ["AUTO_CD — Enabled": "Automatic directory change — On", "BEEP — Disabled": "Terminal bell — Off",
                        "HISTSIZE — 1000000": "History in memory — 1,000,000", "SAVEHIST — 1000000": "Saved history limit — 1,000,000",
                        "Keymap — Emacs": "Editing mode — Emacs"]
        let titles = Dictionary(uniqueKeysWithValues: items.map { ($0.itemID, expected[$0.label]!) })
        let settings = ShellSettingsSelection(items: items, selected: [], select: capture.selectDeclarations)
        let declarations = items.compactMap { item -> String? in
            let detail = item.environment!
            let row = settings.row(for: item, detail: detail)
            precondition(row.title == titles[item.itemID] && row.provenance?.hasSuffix(detail.provenance) == true)
            return row.provenance?.components(separatedBy: "\n").first
        }
        precondition(Set(declarations) == ["setopt AUTO_CD", "unsetopt BEEP", "HISTSIZE=1000000", "SAVEHIST=1000000", "bindkey -e"])
        let captureRows = capture.categories.first { $0.id == "shell-zsh" }!.display.items.filter { titles[$0.id] != nil }
        precondition(Dictionary(uniqueKeysWithValues: captureRows.map { ($0.id, $0.title) }) == titles)
        let area = CoreRestoreInspection.Area(domain: "shell-zsh", label: "Shell", selectionMode: "items", availability: "available",
            reason: nil, items: items.map { .init(itemID: $0.itemID, label: $0.label, environment: $0.environment) })
        precondition(Dictionary(uniqueKeysWithValues: area.displayItems.map { ($0.id, $0.label) }) == titles)
        let id = items[0].itemID
        precondition(ShellSettingPresentation(id: id, label: "HISTSIZE — 12345")?.title == "History in memory — 12,345")
        precondition(ShellSettingPresentation(id: id, label: "SAVEHIST — 42")?.title == "Saved history limit — 42")
        precondition(ShellSettingPresentation(id: id, label: "Future setting") == nil)
        let checked = try settingsComparison(items)
        let rows = checked.categories.first { $0.id == "shell-zsh" }!.items
        precondition(rows.count == titles.count && rows.allSatisfy { $0.status == .matching })
        precondition(Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) }) ==
            Dictionary(uniqueKeysWithValues: titles.map { ("shell-zsh:" + $0.key, $0.value) }))
    }

    @MainActor static func settingsComparison(_ items: [CoreCaptureInventoryRow.Item]) throws -> EnvironmentStatusPresentation {
        let labels = Dictionary(uniqueKeysWithValues: items.map { ($0.itemID, $0.label) })
        let owners = items.map { ["record_id": "v:" + $0.itemID, "domain": "shell-zsh", "item_id": $0.itemID] }
        let response: Object = ["read_only": true, "publication_occurred": false, "target_mutation_may_have_started": false,
            "comparison": ["status": "complete", "verdict": "no_differences_detected", "also_incomplete": false,
                "counts": ["matching": items.count, "missing": 0, "differing": 0, "unverified": 0, "unsupported": 0,
                           "unresolved": 0, "extra": 0, "unknown_difference": 0]],
            "comparison_records": owners.map { $0.merging(["comparison_kind": "matching", "support": "supported"]) { _, v in v } },
            "verification": ["status": "complete"], "extra": ["domains": [], "items": []],
            "records": ["status": "complete", "verification_records": owners.map { $0.merging(["predicate": CoreCaptureInventoryRow.Item.environmentPredicate($0["item_id"]!)!]) { _, v in v } },
                        "operation_records": [], "coverage_records": [], "diagnostics": []],
            "reference_presentation": ["groups": [], "app_store_names": [:], "shell_environment_labels": labels]]
        return try EnvironmentStatusPresentation(JSONDecoder().decode(CoreComparisonResult.self,
            from: JSONSerialization.data(withJSONObject: response)))
    }

    @MainActor static func settingsPlan(_ items: [CoreCaptureInventoryRow.Item], matching: Set<String> = []) throws -> (RestorePreviewPresentation, CoreRestorePreparation) {
        let area = CoreRestoreInspection.Area(domain: "shell-zsh", label: "Shell", selectionMode: "items", availability: "available",
            reason: nil, items: items.map { .init(itemID: $0.itemID, label: $0.label, environment: $0.environment) })
        let catalog = CoreRestoreInspection.Inventory(groups: [.init(id: "Shell", domains: [area.id])], inventory: [area])
        let ids = items.map(\.itemID)
        let rows = ids.map { ["domain": area.id, "item_id": $0, "selection_item_id": $0,
                              "action": matching.contains($0) ? "none" : "set_setting",
                              "disposition": matching.contains($0) ? "satisfied" : "planned"] }
        let payload: Object = ["selection": ["categories": [], "items": [area.id: ids]], "selected_groups": ["Shell"],
            "selected_categories": [area.id], "selected_item_counts": [area.id: ids.count], "prepared_plan_id": String(repeating: "0", count: 64),
            "include_secure": false, "secure_restore_status": "not_selected", "plan": rows, "has_planned_changes": matching.count < ids.count,
            "readiness": ["ready": true, "ready_scope": "environment", "reentry": "restore_prepare", "conditions": []],
            "warning_count": 0, "error_count": 0]
        let plan = try JSONDecoder().decode(CoreRestorePreparation.self, from: JSONSerialization.data(withJSONObject: payload))
        return (RestorePreviewPresentation(plan, catalog: catalog), plan)
    }

    @MainActor static func settingsPresentationChecks() async throws {
        let labels: [(String, ShellSettingGroup)] = [("AUTO_CD — Enabled", .options), ("BEEP — Disabled", .options),
            ("HISTSIZE — 1000000", .history), ("SAVEHIST — 1000000", .history), ("Keymap — Emacs", .keymaps),
            ("Completion — Initialize", .completion)]
        let items = labels.enumerated().map { index, pair in
            CoreCaptureInventoryRow.Item(itemID: "shell-setting:" + String(repeating: String(index), count: 64),
                label: pair.0, environment: .init(explanation: "Saved setting", context: "Interactive shells",
                    origin: ".zshrc", settingGroup: pair.1, captureOnly: false))
        }
        let variable = CoreCaptureInventoryRow.Item(itemID: "shell-variable:" + String(repeating: "0", count: 64), label: "EDITOR")
        let note = "Unsupported Shell initializers are outside the saved scope."
        let captureSelection = ShellSettingsSelection(items: items, selected: [], select: { _, _ in }, captureCoverage: [note])
        let rebuildSelection = ShellSettingsSelection(items: items, selected: [], select: { _, _ in })
        for item in items {
            let capture = captureSelection.row(for: item, detail: item.environment!)
            let rebuild = rebuildSelection.row(for: item, detail: item.environment!)
            precondition(capture.provenance == rebuild.provenance && capture.provenance?.hasSuffix("Interactive shells · .zshrc") == true)
            precondition(capture.provenance?.contains(note) == false)
        }
        _ = NSApplication.shared
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let originalAX = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhanced) }
        for selection in [captureSelection, rebuildSelection] {
            let rows = selection.rows(expanded: .constant(Set(selection.disclosureIDs)))!
            let host = NSHostingView(rootView: rows.frame(width: 780))
            let window = NSWindow(contentRect: .init(x: 80, y: 80, width: 780, height: 800),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            defer { window.contentView = nil; window.close() }
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            func labels(_ node: AnyObject, depth: Int = 0) -> [String] {
                guard depth < 40 else { return [] }
                return [node.accessibilityLabel?()].compactMap { $0 } +
                    (node.accessibilityChildren?() ?? []).flatMap { labels($0 as AnyObject, depth: depth + 1) }
            }
            func buttonLabels(_ view: NSView) -> [String] {
                [(view as? NSButton)?.accessibilityLabel()].compactMap { $0 } + view.subviews.flatMap(buttonLabels)
            }
            let displayed = labels(host) + buttonLabels(host)
            for item in items {
                let title = selection.row(for: item, detail: item.environment!).title
                precondition(displayed.contains(title) && !displayed.contains("About " + title), displayed.joined(separator: " · "))
            }
        }
        let ordinaryHelp = ShellDeclarationHelp.group(items, capture: true, coverage: [note])
        precondition(ordinaryHelp == ShellDeclarationHelp.plaintext + "\n" + note)
        let captureOnly = CoreCaptureInventoryRow.Item(itemID: variable.itemID, label: "Example", environment: .init(
            explanation: "This setting has shell-owned behavior.", context: "Interactive shells", origin: ".zshrc", captureOnly: true))
        precondition(ShellDeclarationHelp.group([captureOnly], capture: true)?.contains("Example — This setting has shell-owned behavior.") == true)
        precondition(CaptureModel.confirmationPrivacyMessage(includesSSHIdentities: false, declarations: [captureOnly]) ==
            "Saved as plaintext. Rebuild and Check are unavailable for this bundle.")
        let typed = SelectionCategoryTitle(id: "shell-zsh", title: "Aliases & Functions", symbol: "terminal", flow: .rebuild)
        var legacy = typed
        legacy.wholeFileShell = true
        precondition(typed.helpDescription?.contains("Historical") == false && legacy.helpDescription?.contains("whole-file") == true)
        let checked = try settingsComparison(items + [variable])
        let section = EnvironmentComparisonView.visibleSections(checked).first!
        let shell = section.entries.first!
        precondition(shell.category.title == "Shell" && shell.children.map(\.title) == ["Variables & PATH", "Shell Settings"])
        let settings = shell.children.last!
        let groups = EnvironmentComparisonDomain.shellChildren(settings)
        precondition(groups.map(\.id) == ShellSettingGroup.allCases.map(\.disclosureID))
        precondition(groups.map { $0.items.map(\.title) } == [["Automatic directory change — On", "Terminal bell — Off"],
            ["History in memory — 1,000,000", "Saved history limit — 1,000,000"], ["Editing mode — Emacs"], ["Completion — Initialize"]])
        precondition(groups.map { checked.categoryCount(.match, category: $0) } == [2, 2, 1, 1])
        precondition(Set(groups.flatMap(\.items).map(\.id)) == Set(items.map { "shell-zsh:" + $0.itemID }))
        precondition(checked.categoryCount(.match, category: settings) == 6 && checked.counts["matching"] == 7)
        let onlySettings = try settingsComparison(items)
        precondition(EnvironmentComparisonDomain.shellChildren(onlySettings.sections.first!.entries.first!.children.first!).map(\.id) == groups.map(\.id))

        let all = EnvironmentComparisonView.disclosureIDs(in: section)
        var expanded = Set<String>()
        let tree = Binding(get: { expanded }, set: { expanded = $0 })
        expanded = CaptureHierarchy.toggled(expanded, ids: all)
        precondition(Set(groups.map(\.id)).isSubset(of: expanded))
        WorkflowExpansion.binding(ShellSettingGroup.history.disclosureID, in: tree).wrappedValue = false
        let manual = expanded
        WorkflowExpansion.binding(ShellSettingGroup.history.disclosureID, in: tree).wrappedValue = true
        expanded = CaptureHierarchy.toggled(expanded, ids: all)
        precondition(expanded.isEmpty)

        let alias = CoreCaptureInventoryRow.Item(itemID: "shell-alias:" + String(repeating: "a", count: 64), label: "listing")
        let script = CoreShellScript(id: String(repeating: "b", count: 64), path: "Scripts/example", observationID: "example")
        let category = CaptureCategory(row: .init(domain: "shell-zsh", status: "present", reason: nil,
            selectionMode: "items", items: items + [alias], includedSettings: nil))
        let confirmationIDs = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID,
            ShellCommandPresentation.scriptsID, DeveloperSelectionGroup.settingsID] + groups.map(\.id))
        func confirmation(_ selected: [CoreCaptureInventoryRow.Item], expansion: Binding<Set<String>>? = nil) -> TaskDomainList {
            let selection = CoreCaptureSelection(categories: [], items: ["shell-zsh": (selected + [alias]).map(\.itemID)], secureIdentities: [])
            let tasks = CaptureTaskPresentation(categories: [category], selection: selection, phase: .confirmation, standaloneScripts: [script])
            let projected = tasks.domains.flatMap(\.items).filter { $0.item.shellSettingGroup != nil }
            precondition(projected.count == selected.count && Set(projected.map(\.id)) == Set(selected.map { "shell-zsh:" + $0.itemID }))
            return TaskDomainList(domains: tasks.domains, stateTitles: [.planned: "Ready to Save"], compactReadyItems: true,
                captureHierarchy: true, expansion: expansion, captureShellScripts: [script],
                captureShellScriptInspections: [script.id: .init(id: script.id, observationID: "example", status: "qualified", reason: nil)])
        }
        let publication = CoreCapturePublication(publicationOccurred: true, destination: "/fixture.mbt",
            preparedCaptureID: String(repeating: "a", count: 64), bundle: .init(formatVersion: 1, selectedCategories: [],
                selectedItemCounts: ["shell-zsh": items.count], secureComponent: false, requiredFeatures: ["shell-state": 4]))
        let selection = CoreCaptureSelection(categories: [], items: ["shell-zsh": items.map(\.itemID)], secureIdentities: [])
        let savedTasks = CaptureTaskPresentation(categories: [category], selection: selection, phase: .result, publication: publication)
        let savedContents = TaskDomainList(domains: savedTasks.domains, stateTitles: [.completed: "Saved"], compactReadyItems: true,
            captureResultLayout: true, captureHierarchy: true, expansion: .constant(confirmationIDs))
        let (settingsPreview, settingsPlan) = try Self.settingsPlan(items)
        var warningPlan = settingsPlan
        warningPlan.scopeWarnings = ["vscode-extensions"]
        precondition(RestoreTaskPresentation.scopeWarningMessages(warningPlan) == ["Preview reported a category-level warning for VS Code Extensions."])
        precondition(settingsPreview.needsAttention(warningPlan))
        let (partialPreview, partialPlan) = try Self.settingsPlan(items, matching: Set(items[2...3].map(\.itemID)))
        let planned = RestoreTaskPresentation(preview: settingsPreview, plan: settingsPlan).automaticDomains
        let mixed = RestoreTaskPresentation(preview: partialPreview, plan: partialPlan).automaticDomains
        let scriptItem = CoreCaptureInventoryRow.Item(itemID: "shell-script:" + script.id, label: "example")
        let (shellPreview, shellPlan) = try Self.settingsPlan(items + [alias, scriptItem, variable])
        func progress(_ preview: RestorePreviewPresentation, _ plan: CoreRestorePreparation) -> [TaskDomainPresentation] {
            RestoreTaskPresentation(preview: preview, plan: plan, executing: true, operationProgress: true).automaticDomains
        }
        let (matchingPreview, matchingPlan) = try Self.settingsPlan(items + [alias], matching: [alias.itemID])
        precondition(progress(matchingPreview, matchingPlan).map(\.title) == ["Shell Settings"])
        let settingsProgress = progress(settingsPreview, settingsPlan)
        let mixedProgress = progress(shellPreview, shellPlan)
        precondition(settingsProgress.map(\.title) == ["Shell Settings"] && mixedProgress.map(\.title) == ["Shell"])
        func result(_ preview: RestorePreviewPresentation, _ plan: CoreRestorePreparation) throws -> TaskDomainPresentation {
            var events: [CoreEvent] = []
            func event(_ type: String, _ data: [String: String]) throws {
                let row: Object = ["protocol_version": 1, "operation_id": "shell-result", "sequence": events.count + 1, "type": type, "data": data]
                events.append(try CoreEvent(line: JSONSerialization.data(withJSONObject: row)))
            }
            for row in plan.plan {
                let skipped = row.itemID == scriptItem.itemID
                let owner = ["domain": row.domain, "item_id": row.itemID]
                var operation = owner
                operation["action"] = row.action
                operation["outcome"] = skipped ? "skipped" : "success"
                if skipped { operation["reason"] = "intentionally_skipped" }
                try event("operation_record", operation)
                if !skipped {
                    let predicate = CoreCaptureInventoryRow.Item.environmentPredicate(row.itemID) ?? "alias_definition"
                    try event("verification_record", owner.merging(["predicate": predicate, "support": "supported",
                        "conformity": row.itemID == variable.itemID ? "mismatch" : "verified"]) { _, v in v })
                }
            }
            let tasks = RestoreTaskPresentation(preview: preview, plan: plan, events: events, executing: true, operationProgress: true)
            return RestoreResultDetails.domains(tasks.automaticDomains).first!
        }
        let settingsResult = try result(settingsPreview, settingsPlan)
        let mixedResult = try result(shellPreview, shellPlan)
        let settingsBranch = settingsResult.rebuildResultChildren
        precondition(settingsBranch.map(\.title) == ["Shell Settings"] && settingsBranch[0].rebuildResultChildren.map(\.items.count) == [2, 2, 1, 1])
        precondition(RestoreFinalDomain.counts(settingsResult).map(\.1) == [6] && settingsResult.items.allSatisfy(RestoreResultDetails.verified))
        let branches = mixedResult.rebuildResultChildren
        precondition(branches.map(\.title) == ["Custom Commands", "Variables & PATH", "Shell Settings"])
        precondition(branches[0].rebuildResultChildren.map(\.title) == ["Aliases & Functions", "Scripts"])
        precondition(RestoreFinalDomain.counts(mixedResult).map(\.1) == [7, 1, 1])
        let resultLeaves = branches.flatMap { $0.rebuildResultChildren.isEmpty ? $0.items : $0.rebuildResultChildren.flatMap(\.items) }
        precondition(resultLeaves.compactMap(\.sourceItemID).sorted() == shellPlan.plan.map(\.itemID).sorted())
        func expandedResult(_ domain: TaskDomainPresentation) -> RestoreFinalDomain {
            let ids = RestoreExecutionCategories.disclosureIDs([domain])
            return RestoreFinalDomain(domain: domain, expansion: .constant(true), treeExpansion: .constant(ids),
                hierarchyStep: CaptureReviewPresentation.hierarchyStep, rebuildResult: true)
        }
        let previewIDs = RestorePreviewHierarchy.disclosureIDs(planned, settings: [])
        let mixedIDs = RestorePreviewHierarchy.disclosureIDs(mixed, settings: [])
        let historyID = ShellSettingGroup.history.disclosureID
        let leaves = planned.flatMap(\.items)
        precondition(leaves.count == 6 && Set(leaves.compactMap(\.sourceItemID)) == Set(items.map(\.itemID)))
        precondition(RestorePreviewMetrics.counts(planned).changes == 6 && RestorePreviewMetrics.counts(mixed).matching == 2)
        let subgroups = ShellSettingGroup.sections(leaves, by: \.item.shellSettingGroup)
        precondition(subgroups.map { $0.items.count } == [2, 2, 1, 1])
        precondition(previewIDs == Set(groups.map(\.id) + [DeveloperSelectionGroup.shell.id, DeveloperSelectionGroup.settingsID]))
        precondition(mixedIDs == previewIDs.subtracting([historyID]))
        func preview(_ domains: [TaskDomainPresentation], _ ids: Set<String>) -> TaskDomainList {
            TaskDomainList(domains: domains, restoreSettingsPreview: true, restorePreviewHierarchy: true, expansion: .constant(ids))
        }
        _ = NSApplication.shared
        let appearance = NSApp.appearance
        defer { NSApp.appearance = appearance }
        func pixels(_ image: CGImage) -> Data {
            // Normalize both representations to the same packed pixels, excluding
            // encoder metadata and uninitialized bitmap row padding.
            let stride = image.width * 4
            let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Data(bytes: context.data!, count: stride * image.height)
        }
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func icon(_ id: String?, symbol: String) -> Data {
                let image = WorkspaceCategoryIcon(symbol: symbol, domainID: id).padding(8)
                    .background(Color.white).environment(\.colorScheme, dark ? .dark : .light)
                return pixels(ImageRenderer(content: image).cgImage!)
            }
            for group in groups {
                let rendered = icon(group.id, symbol: group.symbol)
                precondition(rendered == icon(settings.id, symbol: group.symbol) && rendered != icon(nil, symbol: group.symbol),
                             "Unexpected \(group.id) subgroup icon in \(dark ? "Dark" : "Light")")
            }
            for width in [580, 985] {
                func text<V: View>(_ view: V, snapshot: String? = nil) throws -> String {
                    try lifecycleText(view.environment(\.colorScheme, dark ? .dark : .light), width: width, snapshot: snapshot.map { "\($0)-\(width)-\(dark ? "dark" : "light")" })
                }
                let captured = try text(savedContents)
                precondition(captured.contains("Shell Settings") && captured.contains("Terminal bell") && captured.contains("Saved"), captured)
                if width == 985 && !dark {
                    let warning = RestorePreviewContent(title: "Needs Attention", state: .attention, domains: [],
                        scopeWarnings: RestoreTaskPresentation.scopeWarningMessages(warningPlan), alreadyMatches: true,
                        previewEvaluated: true, prerequisites: .init(conditions: [], ready: true), areas: [], showsActions: false,
                        back: {}, refresh: {}, rebuild: {})
                    precondition(warning.allMatchCount == nil)
                    let rendered = try text(warning)
                    precondition(rendered.contains("category-level warning") && rendered.contains("VS Code Extensions") &&
                        !rendered.contains("Review its details") && !rendered.contains("Everything Already Matches"), rendered)
                }
                let singleResult = try text(expandedResult(settingsResult), snapshot: "result-settings")
                let allResult = try text(expandedResult(mixedResult), snapshot: "result-mixed")
                for title in ["Shell Settings", "Shell Options", "History", "Key Bindings", "Completion", "Initialize", "Verified", "Saved history limit", "Terminal bell", "Editing mode"] {
                    precondition(singleResult.contains(title) && allResult.contains(title), singleResult + " · " + allResult)
                }
                precondition(!singleResult.contains("Custom Commands") && !singleResult.contains("Variables & PATH"))
                precondition(["Custom Commands", "Aliases & Functions", "Scripts", "Variables & PATH", "Skipped"].allSatisfy(allResult.contains), allResult)
                let progressText = try text(RestoreExecutionCategories(domains: settingsProgress))
                let mixedProgressText = try text(RestoreExecutionCategories(domains: mixedProgress))
                precondition(progressText.contains("Shell Settings") && !progressText.contains("Shell Options"), progressText)
                precondition(mixedProgressText.contains("Shell") && !mixedProgressText.contains("Shell Settings"), mixedProgressText)
                let check = try text(EnvironmentComparisonView(result: checked, categoryExpansion: .constant(all)))
                let saved = try text(confirmation(items, expansion: .constant(confirmationIDs)), snapshot: "confirmation")
                precondition(saved.contains("Shell Settings") && check.contains("Shell Settings") && !saved.contains("6 items included") && saved.contains("Initialize") && check.contains("Initialize"), saved)
                let expandedPreview = try text(preview(planned, previewIDs), snapshot: "preview")
                for title in ["Shell Settings", "Shell Options", "History in memory", "Saved history limit", "Key Bindings", "Editing mode", "Terminal bell",
                              "Automatic directory change", "Initialize", "Missing declaration", "Collapse All"] {
                    precondition(expandedPreview.localizedCaseInsensitiveContains(title), expandedPreview)
                }
                let hidden = try text(preview(planned, previewIDs.subtracting([historyID])))
                precondition(hidden.contains("History") && !hidden.contains("Saved history limit") && hidden.contains("Editing mode"), hidden)
                let actionable = try text(preview(mixed, mixedIDs))
                precondition(!actionable.contains("History") && actionable.contains("Terminal bell") && actionable.contains("Editing mode"), actionable)
                let folded = try text(preview(planned, []))
                precondition(folded.contains("Expand All") && !folded.contains("Key Bindings"), folded)
                let partial = try text(confirmation([items[1], items[4]], expansion: .constant(confirmationIDs)))
                precondition(["Shell Options", "History", "Key Bindings", "Automatic", "Terminal bell", "Saved history", "Editing mode", "Match"].allSatisfy { check.contains($0) }, check)
                precondition(["Aliases & Functions", "Scripts", "Shell Options", "History", "Key Bindings", "2 items included", "Automatic directory change", "Terminal bell", "History in memory", "Saved history limit", "Editing mode"].allSatisfy { saved.localizedCaseInsensitiveContains($0) }, saved)
                precondition(["Shell Options", "Key Bindings", "1 item included", "Terminal bell", "Editing mode"].allSatisfy { partial.localizedCaseInsensitiveContains($0) }
                    && !partial.contains("History") && !partial.contains("Automatic"), partial)
                func headerImage(_ header: CaptureGroupHeader) -> Data {
                    let renderer = ImageRenderer(content: header.frame(width: CGFloat(width))
                        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
                    return pixels(renderer.cgImage!)
                }
                for (selected, summary) in [([], "Not Selected"), ([items[0].itemID], "Partially Selected"), (items.map(\.itemID), "All Selected")] {
                    let status = ShellSettingsSelection(items: items, selected: Set(selected), select: { _, _ in }).parentStatus
                    let peer = CaptureGroupHeader(title: "Shell Settings", summary: summary, nested: true, expanded: .constant(false))
                    let setting = CaptureGroupHeader(title: "Shell Settings", statusContent: AnyView(status), nested: true, expanded: .constant(false))
                    precondition(headerImage(setting) == headerImage(peer), "Selection status must render identically to its peers")
                }
                print("PASS: Check, Confirmation parent and children, Preview subgroups and action visibility at \(width) pt in \(dark ? "Dark" : "Light")")
            }
        }
        try await settingsDisclosureChecks(confirmation(items), in: .confirmation)
        try await settingsDisclosureChecks(TaskDomainList(domains: planned, restoreSettingsPreview: true, restorePreviewHierarchy: true), in: .preview)
        try await settingsDisclosureChecks(RestoreExecutionCategories(domains: [settingsResult], resultStatuses: true), in: .result)
        print("PASS: flat Settings-only and mixed Progress, Settings-only and mixed Result, original requirement IDs and outcome counts")
        let manualText = try lifecycleText(EnvironmentComparisonView(result: checked, categoryExpansion: .constant(manual)), width: 985)
        let collapsed = try lifecycleText(EnvironmentComparisonView(result: checked), width: 985)
        precondition(manualText.contains("History") && !manualText.contains("Saved history limit") && manualText.contains("Editing mode"))
        precondition(collapsed.contains("Expand All") && !collapsed.contains("Key Bindings"))
        print("PASS: Settings identities, badges 2/2/1/1, shared selection status, default/manual/all disclosures")
    }

    enum SettingsDisclosureSurface { case confirmation, preview, result }

    @MainActor static func settingsDisclosureChecks<V: View>(_ list: V, in surface: SettingsDisclosureSurface) async throws {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        let host = NSHostingView(rootView: list.padding(12).frame(width: 985))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 985, height: 1100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        func nodes(_ element: AnyObject, depth: Int = 0) -> [AnyObject] {
            guard depth < 40 else { return [] }
            return [element] + (element.accessibilityChildren?() ?? []).flatMap { nodes($0 as AnyObject, depth: depth + 1) }
        }
        func button(_ title: String) -> AnyObject {
            let buttons = nodes(host).filter { [.button, .disclosureTriangle].contains($0.accessibilityRole?()) }
            guard let row = buttons.first(where: { $0.accessibilityLabel?() == title || $0.accessibilityLabel?()?.hasPrefix(title + ",") == true })
            else { preconditionFailure("Missing \(title) in \(buttons.compactMap { $0.accessibilityLabel?() })") }
            return row
        }
        func press(_ title: String) async throws {
            precondition(button(title).accessibilityPerformPress?() == true)
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
        }
        func visible(_ text: String) -> Bool {
            nodes(host).contains { node in
                if node.accessibilityLabel?()?.contains(text) == true { return true }
                let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
                guard let object = node as? NSObject, object.responds(to: selector) else { return false }
                return (object.perform(selector)?.takeUnretainedValue() as? String)?.contains(text) == true
            }
        }
        let rows = ["Shell Options", "History", "Key Bindings", "Completion"]
        let chips = [["Automatic directory change", "Terminal bell"], ["History in memory", "Saved history limit"], ["Editing mode"], ["Initialize"]]
        try await Task.sleep(for: .milliseconds(100))
        if surface != .confirmation {
            // Preview scopes Shell to For Experienced Users. Result has one control for all categories.
            let expand = surface == .preview ? "Expand All For Experienced Users" : "Expand All"
            let collapse = surface == .preview ? "Collapse All For Experienced Users" : "Collapse All"
            try await press(expand)
            for (title, members) in zip(rows, chips) {
                precondition(chips.joined().allSatisfy(visible))
                try await press(title)
                for group in chips { precondition(group.allSatisfy { visible($0) == (group != members) }) }
                try await press(title)
            }
            try await press(collapse)
            precondition(!visible("Shell Options") && !chips.joined().contains(where: visible))
            try await press("Shell")
            try await press("Shell Settings")
            for title in rows { try await press(title) }
            precondition(chips.joined().allSatisfy(visible))
            try await press(collapse)
            precondition(!visible("Shell Options") && !chips.joined().contains(where: visible))
            precondition(button(expand).accessibilityLabel?() == expand)
            print("PASS: \(surface) Shell Settings, individual nested disclosures and \(collapse)")
            return
        }
        try await press("Shell")
        try await press("Custom Commands")
        let parentLabel = button("Shell Settings").accessibilityLabel?() ?? ""
        precondition(parentLabel.contains("Ready to Save") && !parentLabel.contains("items included"), parentLabel)
        try await press("Shell Settings")
        precondition(!chips.joined().contains(where: visible))
        let reference = button("Aliases & Functions").accessibilityFrame!()
        for title in ["Scripts"] + rows {
            let frame = button(title).accessibilityFrame!()
            precondition(abs(reference.minX - frame.minX) < 1 && abs(reference.width - frame.width) < 1 && abs(reference.height - frame.height) < 1,
                "Disclosure geometry for \(title): \(frame), aliases: \(reference)")
        }
        for (title, members) in zip(rows, chips) {
            let count = members.count == 1 ? "1 item included" : "2 items included"
            precondition(button(title).accessibilityLabel?()?.contains(count) == true)
            try await press(title)
            for group in chips { precondition(group.allSatisfy { visible($0) == (group == members) }, "Visible chips after pressing \(title): \(chips.joined().filter(visible))") }
            try await press(title)
            precondition(!chips.joined().contains(where: visible))
        }
        try await press("Expand All For Experienced Users")
        precondition(chips.joined().allSatisfy(visible))
        try await press("History")
        precondition(!visible("Saved history limit") && visible("Terminal bell") && visible("Editing mode"))
        try await press("Shell Settings")
        precondition(!visible("Shell Options") && !chips.joined().contains(where: visible) && visible("Aliases & Functions"))
        try await press("Shell Settings")
        precondition(visible("Terminal bell") && !visible("History in memory") && visible("Editing mode"))
        try await press("Expand All For Experienced Users")
        if let directory = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"],
           let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent("settings-confirmation-peers.png"))
        }
        try await press("Collapse All For Experienced Users")
        precondition(!visible("Shell Options") && !visible("Scripts") && !chips.joined().contains(where: visible))
        print("PASS: Confirmation subgroup button geometry, per-row counts, independent/parent disclosures and Expand/Collapse All")
    }

    @MainActor static func environmentLifecycle(root: URL, repository: URL, source: CoreLocation, tools: URL) async throws {
        let fm = FileManager.default
        let variable = "export MACSEED_B5_GUI_ROOT=\"$HOME/work\"\n"
        let path = "path=(\"$MACSEED_B5_GUI_ROOT/bin\" $path)\n"
        let alias = "alias listing='ls -la'\n"
        // Other provider recipes still support capture with unresolved target prerequisites.
        let provider = "eval \"$(/unqualified/bin/pyenv init --path)\"\n"
        let startup = source.home.appendingPathComponent(".zshrc")
        try write(variable + path + alias, startup)
        try write(provider, source.home.appendingPathComponent(".zprofile"))
        let script = source.home.appendingPathComponent("Scripts/fixture")
        try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write("#!/bin/sh\nexit 7\n", script, executable: true)
        let original = try snapshot(source.home)
        try fm.createDirectory(at: source.root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        for name in ["bin/bs", "scripts/install-bs.sh"] {
            try fm.copyItem(at: repository.appendingPathComponent(name), to: source.root.appendingPathComponent(name))
        }
        try fm.createSymbolicLink(at: tools.appendingPathComponent("bs"), withDestinationURL: source.root.appendingPathComponent("bin/bs"))
        try write("#!/bin/sh\nexit 0\n", tools.appendingPathComponent("sudo"), executable: true)
        if CommandLine.arguments.contains("--completion-only") || CommandLine.arguments.contains("--environment-lifecycle-only") ||
                !CommandLine.arguments.contains(where: { $0.hasSuffix("-only") }) {
            let profile = source.home.appendingPathComponent(".zprofile")
            try write("eval \"$(/unqualified/bin/brew shellenv zsh)\"\n", profile)
            let declarations = "autoload -Uz compinit\ncompinit -D\nzstyle ':completion:*' menu select\n"
            let reviewOnly = CommandLine.arguments.contains("--review-through-confirmation")
            let resultOnly = CommandLine.arguments.contains("--save-complete-only")
            try write(declarations, startup)
            let runtime = CoreRuntime(operationLogs: nil)
            runtime.start(CoreRequest(.capabilities), location: source); await runtime.waitForCompletion()
            precondition(runtime.shellCompletionSupported && runtime.homebrewEnvironmentSupported)
            let capture = CaptureModel(runtime: runtime, location: source)
            capture.scan(); await capture.waitForCompletion()
            precondition(capture.state == .review && capture.environmentItems.isEmpty && capture.settingItems.isEmpty)
            try write("# disposable login profile\n", profile)
            if reviewOnly || resultOnly {
                let isolated = source.home.appendingPathComponent("qa/startup")
                let functions = source.home.appendingPathComponent(".zsh/completions")
                for path in [isolated, functions] { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
                try write("#compdef fixture\n_arguments '1:value:(one two)'\n", functions.appendingPathComponent("_fixture"))
                try write("fpath=(\"$HOME/.zsh/completions\" $fpath)\n" + declarations, isolated.appendingPathComponent(".zshrc"))
                try write("ZDOTDIR=\"$HOME/qa/startup\"\n", source.home.appendingPathComponent(".zshenv"))
            }
            capture.scan(); await capture.waitForCompletion()
            if runtime.latestResult?.data?["shell_functions"]?.object?["codes"] == .array([.string("functions_unavailable")]) {
                print("NOT RUN: Native Completion needs an enforcing parser platform")
            } else {
                let ids = Set(capture.settingItems.map(\.itemID))
                precondition(ids.count == 2 && capture.settingItems.allSatisfy { $0.environment?.settingGroup == .completion },
                    "Completion Scan: \(capture.state) \(String(describing: capture.failure)), \(capture.environmentNotes), \(capture.settingItems.map(\.label)), \(String(describing: runtime.latestResult?.data?["shell_functions"]?.object?["codes"]))")
                for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: false) }
                let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", DeveloperSelectionGroup.settingsID])
                if reviewOnly { try await completionReview(capture, tree: tree, ids: ids) }
                else { clickShellCheckbox("Select Completion", state: .off, model: capture, runtime: runtime, tree: tree) }
                precondition(capture.selectedItems["shell-zsh"] == ids && capture.selectedItemCount == 2)
                if resultOnly {
                    let settings = CaptureView(model: capture, runtime: runtime).shellSettings
                    precondition(capture.shellObservation?.notice?.contains("Functions are excluded") == true)
                    for item in settings.items {
                        let detail = item.environment!
                        let row = settings.row(for: item, detail: detail)
                        precondition(row.provenance?.contains(detail.provenance) == true && row.provenance?.contains("Functions are excluded") == false)
                    }
                }
                let archive = root.appendingPathComponent("completion.mbt")
                capture.prepare(destination: archive); await capture.waitForCompletion()
                precondition(capture.state == .confirmation && capture.confirmationWarnings.isEmpty &&
                    capture.preparation?.summary.selectedItems == 2 && capture.preparation?.summary.selectedDomains == 1)
                if reviewOnly {
                    print("PASS: Completion-only Review, disclosure, consent isolation, exact counts and Confirmation")
                    return
                }
                capture.create(); await capture.waitForCompletion()
                precondition(capture.state == .result && capture.publication?.bundle.requiredFeatures?["shell-state"] == 4)
                if resultOnly {
                    try await savedCompletion(capture)
                    let isolated = source.home.appendingPathComponent("qa/startup/.zshrc")
                    let previous = try String(contentsOf: isolated, encoding: .utf8)
                    try write("alias listing='ls -la'\nexport EDITOR=vi\nsetopt AUTO_CD\n" + previous, isolated)
                    capture.scan(); await capture.waitForCompletion()
                    for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: false) }
                    capture.selectDeveloperGroup(.shell, included: true)
                    precondition(capture.selectedItemCount == 5 && capture.selectedDomainCount == 3 &&
                        capture.shellParentConsent == nil, "Mixed selected requirements: \(capture.selectedItems)")
                    capture.prepare(destination: root.appendingPathComponent("mixed.mbt")); await capture.waitForCompletion()
                    precondition(capture.state == .confirmation)
                    capture.create(); await capture.waitForCompletion()
                    try await savedCompletion(capture, mixed: true)
                    print("PASS: clean Completion and mixed publications show exact counts and Bundle controls without category details")
                    return
                }
                precondition(capture.resultPresentation?.scope == "1 domain · 2 items saved" && capture.resultPresentation?.resultHierarchy.roots.isEmpty == true)
                let target = root.appendingPathComponent("completion-home")
                try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let location = CoreLocation(root: source.root, python: source.python, home: target, temporaryBase: root,
                    toolDirectories: [tools], applicationBundle: source.applicationBundle)
                let restore = RestoreModel(runtime: runtime, location: location)
                restore.choose(archive); await restore.waitForCompletion()
                precondition(restore.state == .review && Set(restore.shellSettingItems.map(\.itemID)) == ids)
                restore.selectShellItems(ids, included: true)
                restore.refreshPreview(); await restore.waitForCompletion()
                precondition(restore.canRebuild)
                restore.requestRebuild(); restore.confirmRebuild(); await restore.waitForCompletion()
                let restored = try String(contentsOf: target.appendingPathComponent(".zshrc"), encoding: .utf8)
                precondition(restore.state == .result && restored == declarations)
                let check = EnvironmentStatusModel(runtime: runtime, location: location)
                check.selectBundle(archive); check.compare(); await check.waitForCompletion()
                precondition(check.state == .result && check.presentation?.counts["matching"] == 2)
                print("PASS: Native Completion selection, v4 Save, Rebuild and independent Check")
            }
            try write(variable + path + alias, startup)
            try write(provider, profile)
            if CommandLine.arguments.contains("--completion-only") { return }
        }
        let colorsOnly = CommandLine.arguments.contains("--settings-colors-only")
        let scanOnly = CommandLine.arguments.contains("--settings-scan-only")
        var scanLocation = source
        if scanOnly {
            let resources = repository.appendingPathComponent("desktop/Macseed/build/Debug/Macseed.app/Contents/Resources")
            let debug = try CoreLocationResolver(resources: resources).resolve()
            precondition(debug.root.standardizedFileURL.path == repository.standardizedFileURL.path && debug.kind == .development)
            scanLocation = CoreLocation(root: debug.root, python: debug.python, home: source.home, temporaryBase: root,
                                        kind: debug.kind, toolDirectories: [tools], applicationBundle: debug.applicationBundle)
        }
        let scenarios = CommandLine.arguments.contains("--environment-function-preview-only")
            ? ["function-conflict"] : (colorsOnly || scanOnly || CommandLine.arguments.contains("--settings-only") ? ["settings"] : ["variables", "mixed", "partial", "function-conflict", "settings"])
        for scenario in scenarios {
            let functionConflict = scenario == "function-conflict"
            let profile = source.home.appendingPathComponent(".zprofile")
            let settings = scenario == "settings"
            let preferences = "setopt AUTO_CD\nunsetopt BEEP\nHISTSIZE=1000000\nSAVEHIST=1000000\nbindkey -e\n"
            if settings {
                try write(variable + path + alias + "setopt interactivecomments\n# MACSEED_B6_QA_BEGIN\n" + preferences + "# MACSEED_B6_QA_END\n", startup)
                try write("# bounded profile\n", profile)
            }
            if functionConflict { try write("greet() { print saved; }\n" + provider, profile) }
            let mixed = scenario != "variables", partial = scenario == "partial"
            let runtime = CoreRuntime(operationLogs: nil)
            runtime.start(CoreRequest(.capabilities), location: scanLocation); await runtime.waitForCompletion()
            precondition(runtime.capabilities?.supportsEnvironmentRecovery == true)
            let capture = CaptureModel(runtime: runtime, location: scanLocation)
            capture.scan(); await capture.waitForCompletion()
            precondition(capture.state == .review, "Scan: \(String(describing: capture.failure))")
            if !scanOnly && capture.environmentItems.isEmpty && runtime.latestResult?.data?["shell_functions"]?.object?["codes"] == .array([.string("functions_unavailable")]) {
                print("NOT RUN: active Variables & PATH on a non-enforcing parser platform"); return
            }
            precondition(capture.environmentItems.count == (settings ? 2 : 3), "Inventory: \(capture.environmentItems.map(\.label)), \(capture.environmentNotes)")
            for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: false) }
            capture.selectEnvironmentItems(included: true)
            if settings {
                let decoded = try runtime.latestResult!.decodeData(CoreCapturePreparation.self)
                let shell = decoded.inventory.first { $0.domain == "shell-zsh" }!
                let ids = Set(shell.items.filter { CoreCaptureInventoryRow.Item.isSettingID($0.itemID) }.map(\.itemID))
                precondition(runtime.shellSettingsSupported && ids.count == 5 && ids == Set(capture.settingItems.map(\.itemID)))
                precondition(Set(capture.settingItems.map(\.label)) == ["AUTO_CD — Enabled", "BEEP — Disabled",
                    "HISTSIZE — 1000000", "SAVEHIST — 1000000", "Keymap — Emacs"])
                let options = capture.settingItems.filter { $0.environment?.settingGroup == .options }
                precondition(options.count == 2)
                try settingsLabels(capture)
                func settingsSelection() -> ShellSettingsSelection {
                    ShellSettingsSelection(items: capture.settingItems, selected: capture.selectedItems["shell-zsh"] ?? [], select: capture.selectDeclarations)
                }
                precondition(settingsSelection().parentStatus.summary == "Not Selected")
                capture.selectDeclarations([options[0].itemID], included: true)
                let group = settingsSelection()
                precondition(group.parentStatus.summary == "Partially Selected" && group.groupStatus(options).title == "1 of 2 selected")
                precondition(group.state(for: options) == .mixed && group.disclosureIDs.count == 4)
                let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh"] + group.disclosureIDs)
                if (scanOnly || CommandLine.arguments.contains("--settings-only")) && !CommandLine.arguments.contains("--no-renders") {
                    clickShellCheckbox("Select Shell Options", state: .mixed, model: capture, runtime: runtime, tree: tree)
                    precondition(Set(options.map(\.itemID)).isSubset(of: capture.selectedItems["shell-zsh"] ?? []))
                    clickShellCheckbox("Select Shell Options", state: .on, model: capture, runtime: runtime, tree: tree)
                    precondition(capture.selectedItemCount == 2 && capture.environmentSelectionState == .all)
                    if scanOnly {
                        let history = capture.settingItems.first { $0.label == "HISTSIZE — 1000000" }!
                        let row = settingsSelection().row(for: history, detail: history.environment!)
                        precondition(row.provenance == "HISTSIZE=1000000\nInteractive shells · .zshrc")
                        clickShellCheckbox(row.title, state: .off, model: capture, runtime: runtime, tree: tree)
                        precondition(capture.selectedItems["shell-zsh"]?.contains(history.itemID) == true)
                        clickShellCheckbox(row.title, state: .on, model: capture, runtime: runtime, tree: tree)
                        precondition(capture.selectedItemCount == 2)
                    }
                }
                capture.selectDeclarations(Set(capture.settingItems.map(\.itemID)), included: true)
                let all = settingsSelection()
                precondition(all.parentStatus.summary == "All Selected")
                precondition([ShellSettingGroup.options, .history, .keymaps].map { group in
                    all.groupStatus(capture.settingItems.filter { $0.environment?.settingGroup == group }).title
                } == ["2 of 2 selected", "2 of 2 selected", "1 of 1 selected"])
            } else if !partial {
                let initializer = capture.environmentItems.first { $0.itemID.hasPrefix("shell-initializer:") }!
                capture.selectItem("shell-zsh", item: initializer.itemID, included: false)
            }
            if mixed { capture.selectShellParent(included: true) }
            if scenario == "mixed" {
                capture.addShellScripts([script]); await capture.waitForCompletion()
                capture.selectCollapsedShellScripts(included: true)
                capture.resolveShellParent(capture.shellParentConsent!, choice: .includeScripts); await capture.waitForCompletion()
            }
            let renderSettings = colorsOnly || (settings && !scanOnly && !CommandLine.arguments.contains("--no-renders"))
            let settingsTree = Binding<Set<String>>.constant([DeveloperSelectionGroup.shell.id, DeveloperSelectionGroup.settingsID])
            if renderSettings {
                try settingsIconColors(CaptureView(model: capture, runtime: runtime, categoryTreeExpansion: settingsTree,
                    experiencedVisibility: .constant(true)), screen: "Capture Selection")
            }
            let count = settings ? 8 : (mixed ? 4 : 2)
            let domains = partial || functionConflict ? 2 : mixed ? 3 : 1
            let archive = root.appendingPathComponent(scenario + ".mbt")
            precondition(capture.selectedItemCount == count && capture.selectedDomainCount == domains)
            capture.prepare(destination: archive); await capture.waitForCompletion()
            precondition(capture.state == .confirmation, "Prepare: \(String(describing: capture.failure))")
            if renderSettings {
                try settingsIconColors(CaptureView(model: capture, runtime: runtime, categoryTreeExpansion: settingsTree),
                    screen: "Capture Confirmation")
            }
            if scanOnly {
                let preparedIDs = Set(capture.preparation?.selection?.items["shell-zsh"] ?? [])
                precondition(Set(capture.settingItems.map(\.itemID)).isSubset(of: preparedIDs))
                // The same physical settings follow initialization in the reported profile.
                let fixture = try String(contentsOf: startup, encoding: .utf8)
                try write("eval \"$(starship init zsh)\"\n" + fixture, startup)
                try write("eval \"$(/opt/homebrew/bin/brew shellenv zsh)\"\n", profile)
                capture.scan(); await capture.waitForCompletion()
                precondition(capture.state == .review && Set(capture.settingItems.map(\.itemID)) ==
                    Set(preparedIDs.filter(CoreCaptureInventoryRow.Item.isSettingID)))
                precondition(!capture.environmentItems.isEmpty && capture.categories.first { $0.id == "shell-zsh" }?.row.items
                    .contains { $0.itemID.hasPrefix("shell-alias:") } == true)
                for category in capture.categories where category.selectable { capture.selectCategory(category.id, included: false) }
                if !CommandLine.arguments.contains("--no-renders") {
                    let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", DeveloperSelectionGroup.settingsID])
                    clickShellCheckbox("Select Shell Options", state: .off, model: capture, runtime: runtime, tree: tree)
                    precondition(capture.selectedItemCount == 2)
                }
                capture.selectDeclarations(Set(capture.settingItems.map(\.itemID)), included: true)
                capture.prepare(destination: archive); await capture.waitForCompletion()
                precondition(capture.state == .confirmation && capture.preparation?.selection?.items["shell-zsh"]?.count == 5)
                try write(fixture + "eval \"$(starship init zsh)\"\n", startup)
                capture.scan(); await capture.waitForCompletion()
                precondition(capture.state == .review && capture.settingItems.isEmpty)
                print("PASS: Native Settings parent states, child counts, five display labels, Item Info, Capture/Rebuild/Check IDs and checkbox selection")
                print("PASS: Debug Native Scan and Prepare select five Settings after initialization; a later evaluator blocks them")
                return
            }
            capture.create(); await capture.waitForCompletion()
            precondition(capture.state == .result && capture.publication?.bundle.functionalDomainCount == domains,
                         "Save: \(String(describing: capture.failure))")
            let target = root.appendingPathComponent(scenario + "-home")
            try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let rc = target.appendingPathComponent(".zshrc")
            if partial { try write("export MACSEED_B5_GUI_ROOT=other\n", rc) }
            if functionConflict { try write("greet() { print existing; }\n", target.appendingPathComponent(".zprofile")) }
            let location = CoreLocation(root: source.root, python: source.python, home: target, temporaryBase: root,
                toolDirectories: [tools], applicationBundle: source.applicationBundle)
            let restore = RestoreModel(runtime: runtime, location: location)
            restore.choose(archive); await restore.waitForCompletion()
            precondition(restore.state == .review && restore.selectedItemCount == 0, "Inspect: \(String(describing: restore.failure))")
            if !mixed {
                var malformed = restore.inspection!
                malformed.shellFunctionalCounts?["variables_path"] = count + 1
                precondition((try? malformed.validate()) == nil)
                for feature in [["shell-state": 3], ["shell-state": 2, "unknown-required": 1]] {
                    malformed = restore.inspection!
                    malformed.requiredFeatures = feature
                    precondition((try? malformed.validate()) == nil)
                }
            }
            let env = restore.shellEnvironmentItems
            precondition(env.count == (partial ? 3 : 2) && env.allSatisfy { $0.environment != nil })
            let ids = Set(env.map(\.id))
            restore.selectShellItems(ids, included: true)
            precondition(restore.selectedAreaCount == 1 && restore.selectedItemCount == env.count && restore.authorizedShellScripts.isEmpty)
            if settings { restore.selectShellItems(Set(restore.shellSettingItems.map(\.itemID)), included: true) }
            if mixed {
                restore.selectShellParent(included: true, commandsOnly: true)
                if scenario == "mixed" {
                    let consent = restore.shellParentConsent!
                    let previous = restore.selection
                    restore.resolveShellParent(consent, choice: .cancel)
                    precondition(restore.selection == previous && restore.authorizedShellScripts.isEmpty)
                    restore.selectShellParent(included: true, commandsOnly: true)
                    restore.resolveShellParent(restore.shellParentConsent!, choice: .includeScripts)
                }
            }
            precondition(restore.selectedAreaCount == domains && restore.selectedItemCount == count)
            let selection = restore.selection
            let pristine = try snapshot(target)
            if renderSettings {
                try settingsIconColors(RestoreView(model: restore, runtime: runtime, selectionExpansion: settingsTree),
                    screen: "Rebuild Selection")
            }
            let check = EnvironmentStatusModel(runtime: runtime, location: colorsOnly ? source : location)
            func compare(renderIcons: Bool) async throws -> [DisplayItem] {
                check.selectBundle(archive); check.compare(); await check.waitForCompletion()
                precondition(check.state == .result, "Check: \(String(describing: check.failure))")
                let result = check.presentation!
                if renderIcons {
                    try settingsIconColors(EnvironmentComparisonView(result: result,
                        categoryExpansion: .constant(EnvironmentComparisonView.disclosureIDs(result))), screen: "Check")
                }
                return result.categories.first { $0.id == "shell-zsh" }!.items
            }
            let initial = try await compare(renderIcons: colorsOnly)
            if colorsOnly { return }
            precondition(initial.contains { $0.status == .missing }, "Initial Check: \(initial.map { ($0.title, $0.status) })")
            if partial {
                precondition(initial.contains { $0.status == .different } && initial.contains { $0.status == .unverified })
            }
            let render = scenario == "mixed" && CommandLine.arguments.contains("--environment-lifecycle-only") && !CommandLine.arguments.contains("--no-renders")
            let tree = DeveloperSelectionGroup.disclosureIDs(["shell-zsh", ShellCommandPresentation.commandsID,
                DeveloperSelectionGroup.environmentID, ShellCommandPresentation.scriptsID])
            if settings && CommandLine.arguments.contains("--settings-only") && !CommandLine.arguments.contains("--no-renders") {
                let groups = ShellSettingGroup.allCases.map(\.disclosureID)
                try renderLifecycle(RestoreSelectionContent(model: restore, expansion: .constant(tree.union(groups + [DeveloperSelectionGroup.settingsID]))), expected: "Key Bindings")
            }
            if render { try renderLifecycle(RestoreSelectionContent(model: restore, expansion: .constant(tree)), expected: "Variables & PATH") }
            restore.refreshPreview(); await restore.waitForCompletion()
            precondition(restore.state == .preview && restore.canRebuild, "Preview \(scenario): \(String(describing: restore.failure)), \(String(describing: restore.preparation?.plan))")
            if functionConflict {
                let plan = restore.preparation!
                let skipped = plan.plan.filter { $0.itemID.hasPrefix("shell-function:") }
                precondition(skipped.count == 1 && plan.shellSkippedItems == [skipped[0].itemID])
                precondition(plan.isItemLocalSkip(skipped[0]) && skipped[0].disposition == "conflict")
                let planned = Set(plan.plan.filter { $0.disposition == "planned" }.map(\.itemID))
                precondition(planned == Set(selection.items["shell-zsh"]!).subtracting([skipped[0].itemID]) && ids.isSubset(of: planned))
                let preview = RestoreTaskPresentation(preview: restore.preview!, plan: plan)
                precondition(preview.domains.flatMap(\.items).contains { $0.sourceItemID == skipped[0].itemID })
                precondition(try! snapshot(target) == pristine)
                try write(provider, profile)
                print("PASS: Core skipped a conflicting Function and Native displayed Preview with independent Variables & PATH planned")
                continue
            }
            if !mixed {
                let intervening = Data("# changed after Preview\n".utf8)
                try intervening.write(to: rc, options: .withoutOverwriting)
                restore.requestRebuild(); restore.confirmRebuild(); await restore.waitForCompletion()
                let protected = try Data(contentsOf: rc)
                precondition(runtime.termination?.terminal?.code == "stale_plan" && protected == intervening)
                precondition(runtime.mutationMayHaveStarted == false)
                try fm.removeItem(at: rc)
            }
            restore.back(); precondition(restore.selection == selection && restore.state == .review)
            restore.refreshPreview(); await restore.waitForCompletion()
            precondition(restore.selection == selection && restore.canRebuild)
            let preview = restore.preview!, plan = restore.preparation!
            if partial { precondition(Set(plan.shellSkippedItems ?? []) == ids) }
            let entry = plan.plan.first { $0.itemID.hasPrefix("shell-variable:") }!
            let unrelated: [String: CoreJSON] = ["domain": .string("shell-zsh"), "item_id": .string(entry.itemID),
                "predicate": .string("script_file"), "conformity": .string("verified"), "support": .string("supported")]
            precondition(!RestoreTaskPresentation.hasVerifiedRequirements(entries: [entry], observations: [unrelated]))
            if render { try renderLifecycle(RestoreView(model: restore, runtime: runtime, categoryExpansion: .constant(true)), expected: "Variables & PATH") }
            restore.requestRebuild(); precondition(restore.state == .confirming)
            restore.cancelRebuildConfirmation(); precondition(restore.state == .preview)
            let beforeExecute = try snapshot(target); precondition(pristine == beforeExecute)
            restore.requestRebuild(); restore.confirmRebuild(); await restore.waitForCompletion()
            precondition(restore.state == .result, "Execute \(scenario): \(String(describing: restore.failure))")
            let result = restore.executionResult!
            let tasks = RestoreTaskPresentation(preview: preview, plan: plan, events: restore.categoryPresentationEvents,
                result: result, executing: true, operationProgress: true)
            let summary = RestoreResultSummary(domains: tasks.automaticDomains, result: result, appStore: tasks.appStore)
            let verified = tasks.domains.flatMap(\.items).filter { $0.resultLabels.contains("Verified") }
            precondition(verified.count == (partial ? 1 : count), "Verified \(scenario): \(verified.map(\.resultLabels))")
            if !partial { precondition(summary.attentionCount == 0 && result.outcome == .clean, "Result \(scenario): \(summary.issues.map(\.id))") }
            else { precondition(summary.attentionCount != 0 && verified.first?.sourceItemID?.hasPrefix("shell-alias:") == true) }
            if render {
                try renderLifecycle(RestoreView(model: restore, runtime: runtime), expected: "Shell")
                let shell = RestoreResultDetails.domains(tasks.automaticDomains, result: result).first { $0.id == "shell-zsh" }!
                let expanded = RestoreExecutionCategories.disclosureIDs([shell])
                try renderLifecycle(RestoreFinalDomain(domain: shell, expansion: .constant(true), treeExpansion: .constant(expanded),
                    hierarchyStep: CaptureReviewPresentation.hierarchyStep, rebuildResult: true), expected: "Variables & PATH")
            }
            let after = try String(contentsOf: rc, encoding: .utf8)
            precondition(partial ? after == "export MACSEED_B5_GUI_ROOT=other\n" + alias : after == variable + path + (mixed ? alias : "") + (settings ? preferences : ""))
            precondition(!fm.fileExists(atPath: target.appendingPathComponent(".zprofile").path))
            let stamp = try fm.attributesOfItem(atPath: rc.path)
            let final = try await compare(renderIcons: renderSettings)
            precondition(final.filter { $0.status == .matching }.count == verified.count)
            if !partial {
                precondition(check.presentation?.needsAttention == false)
                restore.refreshPreview(); await restore.waitForCompletion()
                precondition(restore.state == .preview && !restore.canRebuild && restore.preparation?.hasComparedExecutableChanges == false)
                restore.requestRebuild(); precondition(restore.state == .preview)
            }
            if mixed {
                let section = check.presentation!.sections.flatMap(\.entries).first { $0.id == DeveloperSelectionGroup.shell.id }!
                precondition(section.children.map(\.title) == ["Custom Commands", "Variables & PATH"] + (settings ? ["Shell Settings"] : []))
                precondition(Set(section.children.flatMap(\.items).map(\.id)).count == section.category.items.count)
            }
            if render { try renderLifecycle(EnvironmentComparisonView(result: check.presentation!, categoryExpansion: .constant(EnvironmentComparisonView.disclosureIDs(check.presentation!))), expected: "Variables & PATH") }
            let unchanged = try fm.attributesOfItem(atPath: rc.path)
            for key: FileAttributeKey in [.systemFileNumber, .modificationDate] {
                precondition((unchanged[key] as? NSObject) == (stamp[key] as? NSObject))
            }
            if settings {
                let settingIDs = Set(restore.shellSettingItems.map(\.itemID))
                let plannedIDs = Set(plan.plan.filter { $0.disposition == "planned" }.map(\.itemID))
                precondition(settingIDs.count == 5 && settingIDs.isSubset(of: plannedIDs))
                let projected = tasks.automaticDomains.first { $0.id == "shell-zsh" }!.rebuildResultChildren
                let settingsResult = projected.first { $0.id == DeveloperSelectionGroup.settingsID }
                precondition(Set(settingsResult?.items.compactMap(\.sourceItemID) ?? []) == settingIDs)
                precondition(verified.filter { CoreCaptureInventoryRow.Item.isSettingID($0.sourceItemID ?? "") }.count == 5)
                try write(variable + path + alias, startup)
                try write(provider, profile)
            }
            print("PASS: Native \(scenario) Capture/Bundle/Selection/Preview/Execute/Verified Result/Check, \(domains) functional domains and \(count) selected items")
        }
        let preserved = try snapshot(source.home); precondition(preserved == original)
    }

    @MainActor static func settingsIconColors<V: View>(_ view: V, screen: String) throws {
        _ = NSApplication.shared
        let previous = NSApp.appearance
        defer { NSApp.appearance = previous }
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: view.padding(12).frame(width: 985).fixedSize(horizontal: false, vertical: true)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme))
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let directory = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"] {
                let name = "\(screen)-\(scheme).png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
            let image = bitmap.cgImage!
            let recognition = VNRecognizeTextRequest()
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([recognition])
            let labels = (recognition.results ?? []).compactMap { $0.topCandidates(1).first }
            let accent = NSColor(DeveloperSelectionGroup.accent(scheme)).usingColorSpace(.sRGB)!
            let scale = CGFloat(image.width) / host.bounds.width
            for group in [ShellSettingGroup.options, .history, .keymaps] {
                let boxes = labels.compactMap { label -> CGRect? in
                    guard let range = label.string.range(of: group.title, options: [.caseInsensitive, .anchored, .backwards]) else { return nil }
                    return try? label.boundingBox(for: range)?.boundingBox
                }
                precondition(boxes.count == 1, "\(screen) \(group.title): \(labels.map(\.string))")
                // Sample only the symbol immediately to the left of this subgroup title.
                let box = boxes[0]
                let rect = CGRect(x: box.minX * CGFloat(image.width) - 33 * scale,
                    y: (1 - box.midY) * CGFloat(image.height) - 8 * scale, width: 30 * scale, height: 16 * scale)
                let icon = NSBitmapImageRep(cgImage: image.cropping(to: rect.integral)!)
                let background = icon.colorAt(x: 0, y: 0)!.usingColorSpace(.sRGB)!
                var matching = 0
                for x in 0..<icon.pixelsWide { for y in 0..<icon.pixelsHigh {
                    guard let pixel = icon.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    // Thin SF Symbol strokes blend the accent with the row background.
                    let coverage = (pixel.redComponent - pixel.blueComponent) / (accent.redComponent - accent.blueComponent)
                    guard (0.45...1.05).contains(coverage) else { continue }
                    func matches(_ channel: KeyPath<NSColor, CGFloat>) -> Bool {
                        let base = background[keyPath: channel]
                        return abs(pixel[keyPath: channel] - (base + coverage * (accent[keyPath: channel] - base))) < 0.06
                    }
                    if matches(\.redComponent) && matches(\.greenComponent) && matches(\.blueComponent) { matching += 1 }
                } }
                precondition(matching >= 5, "\(screen) \(scheme) \(group.title) icon at \(rect): \(matching) Shell accent pixels")
            }
            print("PASS: \(screen) \(scheme) — all three rendered subgroup icons use the Shell accent")
        }
    }

    @MainActor static func renderLifecycle<V: View>(_ view: V, expected: String) throws {
        for width in [580, 985] {
            let labels = try lifecycleText(view, width: width)
            precondition(labels.localizedCaseInsensitiveContains(expected), "Rendered \(width) pt: \(labels)")
        }
    }

    @MainActor static func lifecycleText<V: View>(_ view: V, width: Int, snapshot: String? = nil) throws -> String {
        let host = NSHostingView(rootView: view.padding(12).frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let snapshot, let directory = ProcessInfo.processInfo.environment["MACSEED_UI_ARTIFACTS"] {
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(snapshot + ".png"))
        }
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: bitmap.cgImage!, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    @MainActor static func mixedShellCore(root: URL, repository: URL, core: URL, home: URL, bin: URL, python: URL, guiOnly: Bool = false, environmentOnly: Bool = false) async throws {
        let fm = FileManager.default
        // Reuse the prepared, authenticated parser; no user-installed executable.
        let preparedApp = repository.appendingPathComponent("desktop/Macseed/build/Debug/Macseed.app")
        let app = root.appendingPathComponent("Fixture.app")
        let resources = app.appendingPathComponent("Contents/Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try fm.copyItem(at: preparedApp.appendingPathComponent("Contents/Helpers"), to: app.appendingPathComponent("Contents/Helpers"))
        try fm.copyItem(at: preparedApp.appendingPathComponent("Contents/Resources/ThirdPartyNotices"), to: resources.appendingPathComponent("ThirdPartyNotices"))
        var descriptor = try PropertyListSerialization.propertyList(from: Data(contentsOf: preparedApp.appendingPathComponent("Contents/Resources/CoreRuntime.plist")), format: nil) as! [String: Any]
        descriptor["CoreRoot"] = core.path; descriptor["PythonExecutable"] = python.path
        try PropertyListSerialization.data(fromPropertyList: descriptor, format: .xml, options: 0).write(to: resources.appendingPathComponent("CoreRuntime.plist"))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        if environmentOnly {
            try await environmentLifecycle(root: root, repository: repository, source: CoreLocation(root: core, python: python,
                home: home, temporaryBase: root, toolDirectories: [bin], applicationBundle: app), tools: bin)
            return
        }
        var definitions = ["alias listing='ls -la'", "complex() {\n for x in a b; do\n cat <<'EOF'\nprivate literal é\nEOF\n done\n}",
                           "alias location='pwd'", "ordinary() { :; }", "alias platform='uname -s'", "alias who='whoami'", "third() { :; }"]
        if guiOnly {
            definitions = (1...10).map { "alias fixture\($0)='pwd'" }
                + ["alias linked='\"$HOME/bin/Tools/fixture.sh\"'", "alias second='\"$HOME/bin/Tools/second.sh\"'",
                   "complex() {\n for x in a b; do\n : \"$x\"\n done\n}", "ordinary() { :; }"]
            try fm.createDirectory(at: home.appendingPathComponent("bin/Tools"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try write("#!/bin/sh\nprintf 'fixture\\n'\n", home.appendingPathComponent("bin/Tools/fixture.sh"), executable: true)
            try write("#!/bin/sh\nprintf 'second\\n'\n", home.appendingPathComponent("bin/Tools/second.sh"), executable: true)
            let setup = Process(); setup.executableURL = python
            setup.arguments = ["-B", "-c", "import sys; sys.path.insert(0,sys.argv[1]); from workspace_fixture import repository; repository(sys.argv[2])",
                               repository.appendingPathComponent("scripts").path, home.path]
            setup.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path]
            try setup.run(); setup.waitUntilExit(); precondition(setup.terminationStatus == 0)
        }
        let original = "# source preserved\neval \"$(fixture-init)\"\n" + definitions.joined(separator: "\n") + "\nexport PATH=\"$HOME/bin:$PATH\"\nsetopt AUTO_CD\n"
        try write("eval \"$(other-init)\"\n", home.appendingPathComponent(".zprofile"))
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent(".zprofile").path)
        try write(original, home.appendingPathComponent(".zshrc"))
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent(".zshrc").path)
        let runtime = CoreRuntime(operationLogs: nil)
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin], applicationBundle: app)
        let model = CaptureModel(runtime: runtime, location: location)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review, "Mixed Native scan failed: \(String(describing: model.failure))")
        let category = model.categories.first { $0.id == "shell-zsh" }!
        let functions = category.row.items.filter { $0.itemID.hasPrefix("shell-function:") }
        if functions.isEmpty {
            precondition(runtime.latestResult?.data?["shell_functions"]?.object?["codes"] == .array([.string("functions_unavailable")]),
                         "A security failure cannot masquerade as a non-enforcing platform")
            precondition(model.shellObservation?.notice != nil)
            precondition(model.authorizedShellScripts.isEmpty)
            print("PASS: Native mixed workflow unavailable on non-enforcing platform; active transfer NOT RUN")
            return
        }
        if guiOnly {
            precondition(category.row.items.count == 14 && functions.count == 2 && category.notices.isEmpty)
            let sourceBefore = try snapshot(home)
            for row in model.categories where row.selectable { model.selectCategory(row.id, included: false) }
            let script = model.shellScriptCandidates.first { $0.path == "bin/Tools/fixture.sh" }!
            precondition(script.aliasIDs?.count == 1)
            model.selectCategory("shell-zsh", included: true)
            precondition(model.developerGroupState(.shell) == .mixed && model.authorizedShellScripts.isEmpty)
            precondition(CaptureReviewPresentation.selectionLabel(category, model: model) == "14 of 14 selected")
            model.selectCategory("shell-zsh", included: false)
            precondition(model.developerGroupState(.shell) == .none && CaptureReviewPresentation.selectionLabel(category, model: model).isEmpty)
            model.selectItem("shell-zsh", item: functions[0].itemID, included: true)
            precondition(CaptureReviewPresentation.selectionLabel(category, model: model) == "1 of 14 selected")
            model.selectCategory("shell-zsh", included: true)
            model.selectShellScript(script.id, included: true); await model.waitForCompletion()
            precondition(model.developerGroupState(.shell) == .mixed && model.authorizedShellScripts == [script.id])
            let secondScript = model.shellScriptCandidates.first { $0.path == "bin/Tools/second.sh" }!
            model.selectShellScript(secondScript.id, included: true); await model.waitForCompletion()
            precondition(model.developerGroupState(.shell) == .all && model.authorizedShellScripts == [script.id, secondScript.id])
            for domain in ["homebrew-packages", "git-configuration", "git-repositories"] {
                precondition(model.categories.contains { $0.id == domain && $0.selectable })
                model.selectCategory(domain, included: true)
            }
            precondition(model.selectedItems["homebrew-packages"]?.count == 2 && model.selectedItems["git-configuration"]?.count == 1)
            precondition(model.selectedItems["git-repositories"]?.count == 1 && model.selectedItemCount == 20)
            let archive = root.appendingPathComponent("gui-mixed.mbt")
            model.prepare(destination: archive); await model.waitForCompletion()
            precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 20,
                "GUI Prepare: \(model.state), items=\(model.preparation?.summary.selectedItems ?? -1), failure=\(String(describing: model.failure))")
            precondition(!model.confirmationWarnings.contains { $0.id == "shell-zsh" })
            let tasks = CaptureTaskPresentation(categories: model.categories, selection: model.preparation!.publicationSelection!,
                phase: .confirmation, standaloneScripts: model.standaloneShellScripts)
            let shell = tasks.domains.first { $0.id == "shell-zsh" }!
            precondition(shell.state == .planned && shell.items.count == 14 && shell.scopeInformation != nil)
            model.create(); await model.waitForCompletion()
            precondition(model.state == .result, "Real mixed receipt must reach Save Complete: \(String(describing: model.failure))")
            precondition(model.publication?.bundle.typedShell == true && model.publication?.bundle.requiredFeatures?["workspace-topology"] == 1)
            precondition(model.publication?.bundle.selectedItemCounts["shell-zsh"] == 16)
            precondition(model.resultPresentation?.resultHierarchy.roots.contains { $0.id == DeveloperSelectionGroup.shell.id } == false)
            let terminal = runtime.events.filter { $0.type == "result" || $0.type == "completed" || $0.type == "failed"
                || ($0.type == "phase_completed" && $0.data?["phase"]?.string == "bundle_creation") }
            precondition(terminal.map(\.type) == ["phase_completed", "result", "completed"])
            precondition(!model.resultNotices.contains { $0.id == "shell-zsh" })
            let inspection = CoreRuntime(operationLogs: nil)
            inspection.start(CoreRequest(.bundleInspect(path: archive.path)), location: location)
            await inspection.waitForCompletion()
            precondition(inspection.state == .completed)
            let info = try inspection.latestResult!.decodeData(CoreRestoreInspection.self); try info.validate()
            precondition(info.selectedItemCounts["shell-zsh"] == 16 && info.shellScriptCandidates?.count == 2)
            let sourceAfter = try snapshot(home); precondition(sourceAfter == sourceBefore)
            print("PASS: real Native → Core Workspace + 12 Aliases + 2 Functions + 2 v5 Scripts → phase_completed/result/completed → Save Complete; authoritative Bundle inspection, 20 saved items, source unchanged")
            return
        }
        precondition(category.row.items.count == 7 && functions.count == 3, "Expected 4 Aliases and 3 Functions")
        precondition(model.shellObservation?.status == .observed && model.shellObservation?.notice == nil)
        precondition(category.notices.isEmpty && category.informationalShellCoverage && category.shellCoverageMessage.contains("Startup initialization"))
        precondition(category.display.items.prefix(4).allSatisfy { $0.title.hasPrefix("Alias: ") })
        precondition(category.display.items.suffix(3).allSatisfy { $0.title.hasPrefix("Function: ") })
        for row in model.categories where row.selectable { model.selectCategory(row.id, included: false) }
        model.selectCategory("shell-zsh", included: true)
        precondition(model.selectionState(category) == .all && model.selectedItemCount == 7)
        precondition(model.selection.categories.isEmpty && model.selection.items["shell-zsh"]?.count == 7)
        model.selectCategory("shell-zsh", included: false)
        precondition(model.selectionState(category) == .none && model.selectedItemCount == 0)
        model.selectItem("shell-zsh", item: functions[0].itemID, included: true)
        precondition(model.selectionState(category) == .mixed && model.selection.items["shell-zsh"] == [functions[0].itemID])
        model.selectCategory("shell-zsh", included: true)
        precondition(model.authorizedShellScripts.isEmpty && model.selection.items["shell-zsh"]?.count == 7)
        let archive = root.appendingPathComponent("native-mixed.mbt")
        model.prepare(destination: archive); await model.waitForCompletion()
        precondition(model.state == .confirmation, "Mixed Native Prepare failed: \(String(describing: model.failure))")
        precondition(model.preparation?.summary.selectedItems == 7)
        precondition(model.confirmationAreas.first { $0.id == "shell-zsh" }?.content == "4 Aliases · 3 Functions")
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result, "Mixed Native Capture failed: \(String(describing: model.failure))")
        precondition(model.publication?.bundle.selectedItemCounts["shell-zsh"] == 7)
        let targetHome = root.appendingPathComponent("mixed-target")
        try fm.createDirectory(at: targetHome, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let target = targetHome.appendingPathComponent(".zshrc"), before = "# target preserved\nretained() { :; }\n"
        try write(before, target); try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try fm.createDirectory(at: core.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.copyItem(at: repository.appendingPathComponent("bin/bs"), to: core.appendingPathComponent("bin/bs"))
        try fm.copyItem(at: repository.appendingPathComponent("scripts/install-bs.sh"), to: core.appendingPathComponent("scripts/install-bs.sh"))
        try fm.createSymbolicLink(at: bin.appendingPathComponent("bs"), withDestinationURL: core.appendingPathComponent("bin/bs"))
        try write("#!/bin/bash\nexit 0\n", bin.appendingPathComponent("sudo"), executable: true)
        let targetRuntime = CoreRuntime(operationLogs: nil)
        let targetLocation = CoreLocation(root: core, python: python, home: targetHome, temporaryBase: root, toolDirectories: [bin], applicationBundle: app)
        let restore = RestoreModel(runtime: targetRuntime, location: targetLocation)
        restore.choose(archive); await restore.waitForCompletion()
        precondition(restore.state == .review, "Mixed Native inspection failed")
        let area = restore.selectionAreas.first { $0.id == "shell-zsh" }!
        precondition(area.items.count == 7 && area.items.contains { $0.id.hasPrefix("shell-function:") })
        restore.selectArea("shell-zsh", included: true)
        precondition(restore.selection.items["shell-zsh"]?.count == 7 && restore.authorizedShellScripts.isEmpty)
        restore.refreshPreview(); await restore.waitForCompletion()
        precondition(restore.state == .preview && restore.canRebuild, "Mixed Native Preview failed: \(String(describing: restore.failure))")
        let previewBytes = try String(contentsOf: target, encoding: .utf8)
        precondition(previewBytes == before)
        restore.requestRebuild(); precondition(restore.state == .confirming)
        precondition(restore.preparation?.hasBlockedSelectedWork == false && restore.shellScriptConsentReady)
        restore.cancelRebuildConfirmation(); precondition(restore.state == .preview)
        restore.requestRebuild(); restore.confirmRebuild(); await restore.waitForCompletion()
        precondition(restore.state == .result, "Mixed Native Restore failed: \(String(describing: restore.failure))")
        let restoredBytes = try String(contentsOf: target, encoding: .utf8)
        precondition(restoredBytes == before + definitions.joined(separator: "\n") + "\n")
        let check = EnvironmentStatusModel(runtime: targetRuntime, location: targetLocation)
        check.selectBundle(archive); check.compare(); await check.waitForCompletion()
        precondition(check.state == .result, "Mixed Native Check failed: \(String(describing: check.failure))")
        let checked = check.presentation!.categories.first { $0.id == "shell-zsh" }!
        let children = EnvironmentComparisonDomain.shellChildren(checked)
        precondition(checked.title == "Custom Commands")
        precondition(children.first?.title == "Aliases & Functions")
        precondition(checked.items.filter { $0.status == .matching }.count == 7)
        precondition(checked.items.contains { $0.title == "Function: complex" })
        let preservedSource = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
        precondition(preservedSource == original)
        precondition(!fm.fileExists(atPath: home.appendingPathComponent("executed").path))
        print("PASS: active Native → production Core mixed 4 Alias + 3 Function Capture/Bundle/Restore/Verify/Check, parent None/Partial/All, explicit all IDs and separate Scripts consent")
    }

    @MainActor static func realCore(root: URL, repository: URL, python: URL, shellOnly: Bool = false, mixedOnly: Bool = false, guiOnly: Bool = false, environmentOnly: Bool = false) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        defer { print(String(format: "TIMING: CaptureTests.realCore (including Workspace/overlap) %.3f s", ProcessInfo.processInfo.systemUptime - started)) }
        // Automated disposable HOME/tools only; never the real-Mac manual gate.
        let core = root.appendingPathComponent("real-core"), home = root.appendingPathComponent("real-home"), bin = root.appendingPathComponent("real-bin")
        for url in [core.appendingPathComponent("config"), core.appendingPathComponent("scripts"), home, bin] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        for name in ["modules", "bootstrap.sh", "config/toolkit.conf", "scripts/ssh-identity-migrate.sh"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(name), to: core.appendingPathComponent(name))
        }
        let mode = bin.appendingPathComponent("mode"), marker = root.appendingPathComponent("mutation-attempts")
        try write("normal", mode)
        try write("""
        #!/bin/bash
        case "$*" in
          'list --formula'|'list --formula --full-name'|'list --formula --installed-on-request')
            echo one
            if [[ "$(/bin/cat \(quote(mode.path)))" == normal ]]; then echo two; else echo changed; fi;;
          --version) echo 'Homebrew 7.0.7';;
          help\\ *) echo "$2 --formula --cask --full-name --json --appdir";;
          'info --json=v2 --installed --cask') echo '{"casks":[]}';;
          'list --cask') exit 0;;
          --prefix) echo /opt/homebrew;;
          *) echo attempted >> \(quote(marker.path)); exit 99;;
        esac
        """, bin.appendingPathComponent("brew"), executable: true)
        try write("#!/bin/bash\nif [[ \"$1\" == read || \"$1\" == read-type ]]; then echo 'does not exist' >&2; exit 1; fi\necho attempted >> " + quote(marker.path) + "\nexit 99\n", bin.appendingPathComponent("defaults"), executable: true)
        for name in ["sudo", "killall", "age"] { try write("#!/bin/bash\necho attempted >> " + quote(marker.path) + "\nexit 99\n", bin.appendingPathComponent(name), executable: true) }
        for name in ["code", "mas"] { try write("#!/bin/bash\nexit 2\n", bin.appendingPathComponent(name), executable: true) }
        for name in ["curl", "xcode-select"] { try write("#!/bin/bash\nexit 0\n", bin.appendingPathComponent(name), executable: true) }
        try write("#!/bin/bash\necho 99\n", bin.appendingPathComponent("sw_vers"), executable: true)
        try write("[user]\nname = PRIVATE_FIXTURE_NAME\n", home.appendingPathComponent(".gitconfig"))
        try write("export EDITOR=vi\n", home.appendingPathComponent(".zshrc"))
        let generated = core.appendingPathComponent("config/generated")
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        try write("private ordinary state", generated.appendingPathComponent("sentinel"))
        try write("private ordinary selection", core.appendingPathComponent("config/blueprint.conf"))
        let beforeHome = try snapshot(home), beforeConfig = try snapshot(core.appendingPathComponent("config"))
        if mixedOnly || environmentOnly {
            try await mixedShellCore(root: root, repository: repository, core: core, home: home, bin: bin, python: python, guiOnly: guiOnly, environmentOnly: environmentOnly)
            return
        }
        if shellOnly {
            try await shellPrepareCore(root: root, core: core, home: home, bin: bin, python: python)
            return
        }
        if CommandLine.arguments.contains("--workspace-core-only") {
            // Match the category-only baseline's absent Homebrew fixture.
            try FileManager.default.removeItem(at: bin.appendingPathComponent("brew"))
            try await workspacePrepare(root: root, repository: repository, core: core, home: home, bin: bin, python: python)
            return
        }
        if CommandLine.arguments.contains("--overlap-core-only") {
            try await overlapCore(root: root, core: core, home: home, bin: bin, python: python)
            return
        }
        let runtime = CoreRuntime(operationLogs: nil)
        let model = CaptureModel(runtime: runtime, location: CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin]))
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review, "Real scan failed: \(String(describing: model.failure))")
        let packages = model.categories.first { $0.id == "homebrew-packages" }!
        precondition(packages.row.items.map(\.itemID) == ["one", "two"])
        model.toggleAll(); model.selectItem(packages.id, item: "one", included: true)
        let target = root.appendingPathComponent("real-captured.mbt")
        model.prepare(destination: root.appendingPathComponent("real-captured.mbt.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.destination == target)
        model.create(); await model.waitForCompletion()
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("real-captured.mbt.mbt").path))
        precondition(model.state == .result, "Real publication failed: \(String(describing: model.failure))")
        let observed = runtime.events.filter { $0.type == "capture_category" }
        let inventoryDomains = Set(model.inventory.map(\.domain))
        precondition(inventoryDomains.count == model.inventory.count, "Capture inventory domains must be unique")
        let observedDomains = observed.map { event -> String in
            guard let domain = event.data?["domain"]?.string, !domain.isEmpty,
                  inventoryDomains.contains(domain) else {
                preconditionFailure("Capture category event must name an inventory domain")
            }
            return domain
        }
        precondition(observedDomains.count == model.inventory.count, "Each inventory domain must emit one Capture category event")
        precondition(Set(observedDomains).count == observedDomains.count, "Capture category events must not duplicate domains")
        precondition(Set(observedDomains) == inventoryDomains, "Capture category events must cover the inventory exactly")
        precondition(inventoryDomains.contains("vscode-workspaces"), "Capture inventory must include the optional workspace scope")
        precondition(model.publication?.bundle.capturedDomains == Set(["homebrew-packages"]))
        precondition(observed.contains { $0.data?["status"]?.string == "unavailable" })
        precondition(observed.contains { $0.data?["domain"]?.string == "shell-zsh" })
        let file = try target.resourceValues(forKeys: [.isRegularFileKey])
        precondition(file.isRegularFile == true && model.publication?.bundle.selectedItemCounts[packages.id] == 1)
        let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as! NSNumber
        precondition(permissions.intValue & 0o777 == 0o600)
        let inspect = CoreRequest(.bundleInspect(path: target.path))
        runtime.start(inspect, location: CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin]))
        await runtime.waitForCompletion()
        precondition(runtime.state == .completed && runtime.latestResult?.data?["selected_item_counts"]?.object?[packages.id] == .integer(1))
        model.scan(); await model.waitForCompletion()
        model.toggleAll(); model.selectItem(packages.id, item: "one", included: true)
        let staleTarget = root.appendingPathComponent("stale.mbt")
        model.prepare(destination: staleTarget); await model.waitForCompletion()
        try write("changed", mode)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .failed && model.failure == .runtime(.coreFailure("stale_prepared_capture")) && !FileManager.default.fileExists(atPath: staleTarget.path))
        // A real category-only capture must not gain a Homebrew launch/save prerequisite.
        try FileManager.default.removeItem(at: bin.appendingPathComponent("brew"))
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.categories.first { $0.id == packages.id }?.row.status == "unavailable")
        let shell = model.categories.first { $0.id == "shell-zsh" }!
        precondition(shell.selectable && !shell.itemSelectable)
        model.toggleAll(); model.selectCategory(shell.id, included: true)
        let categoryTarget = root.appendingPathComponent("category-only.mbt")
        model.prepare(destination: categoryTarget); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedItems == 0)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.selectedCategories == [shell.id])
        precondition(model.publication?.bundle.itemCount == 0 && model.selection.items.isEmpty)
        let originalBundle = try Data(contentsOf: target)
        model.scan(); await model.waitForCompletion()
        model.toggleAll(); model.selectCategory(shell.id, included: true)
        model.prepare(destination: target); await model.waitForCompletion()
        precondition(model.state == .failed && (try? Data(contentsOf: target)) == originalBundle)
        model.scan(); await model.waitForCompletion()
        model.toggleAll(); model.selectCategory(shell.id, included: true)
        model.prepare(destination: target, replacementConfirmed: true); await model.waitForCompletion()
        precondition(model.state == .confirmation)
        try write("export EDITOR=nano\n", home.appendingPathComponent(".zshrc"))
        model.create(); await model.waitForCompletion()
        precondition(model.state == .failed && (try? Data(contentsOf: target)) == originalBundle)
        try write("export EDITOR=vi\n", home.appendingPathComponent(".zshrc"))
        model.scan(); await model.waitForCompletion()
        model.toggleAll(); model.selectCategory(shell.id, included: true)
        model.prepare(destination: target, replacementConfirmed: true); await model.waitForCompletion()
        precondition(model.state == .confirmation)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publication?.bundle.selectedCategories == [shell.id])
        precondition((try? Data(contentsOf: target)) != originalBundle)
        let safetyScript = root.appendingPathComponent("replacement-safety.py")
        try write("""
        import sys, hashlib
        from pathlib import Path
        from unittest.mock import patch
        sys.path.insert(0, sys.argv[1])
        import bundle
        target, stage, home = map(Path, sys.argv[2:])
        stage.mkdir()
        bundle.unpack(target, stage, str(home))
        original = target.read_bytes()
        fingerprint = hashlib.sha256(original).hexdigest()
        for method, error in [('validate_archive', bundle.Invalid('injected validation failure')), ('os.replace', OSError('injected publication failure'))]:
            with patch('bundle.' + method, side_effect=error):
                try:
                    bundle.pack(stage, target, str(home), replacement_sha256=fingerprint)
                    raise AssertionError('failure injection did not fail')
                except (bundle.Invalid, OSError):
                    pass
            assert target.read_bytes() == original
            assert not list(target.parent.glob('.bundle-*'))
        try:
            bundle.pack(stage, target, str(home), replacement_sha256='0' * 64)
            raise AssertionError('changed destination accepted')
        except bundle.Invalid:
            pass
        assert target.read_bytes() == original
        print('PASS: replacement validation/publication failures preserve original Bundle; changed digest rejected')
        """, safetyScript)
        let safety = Process()
        safety.executableURL = python
        safety.arguments = ["-B", safetyScript.path, core.appendingPathComponent("modules/bundle").path, target.path, root.appendingPathComponent("replacement-stage").path, home.path]
        try safety.run(); safety.waitUntilExit()
        precondition(safety.terminationStatus == 0)
        let afterHome = try snapshot(home), afterConfig = try snapshot(core.appendingPathComponent("config"))
        precondition(beforeHome == afterHome && beforeConfig == afterConfig)
        precondition(!FileManager.default.fileExists(atPath: marker.path) && !FileManager.default.fileExists(atPath: core.appendingPathComponent("logs").path))
        print("PASS: Swift → production Capture → private .mbt → authoritative inspection, real stale rejection and category-only save without Homebrew; HOME/config unchanged")
        try await workspacePrepare(root: root, repository: repository, core: core, home: home, bin: bin, python: python)
        try await overlapCore(root: root, core: core, home: home, bin: bin, python: python)
    }

    @MainActor static func captureTerminalChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventory = core.appendingPathComponent("inventory.json"), mode = core.appendingPathComponent("mode")
        let oldInventory = try Data(contentsOf: inventory), oldMode = try Data(contentsOf: mode)
        defer { try? oldInventory.write(to: inventory); try? oldMode.write(to: mode); model.done() }
        _ = NSApplication.shared
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        func text(_ value: AnyObject, depth: Int = 0) -> String {
            guard depth < 40 else { return "" }
            var values = [value.accessibilityLabel?() ?? ""]
            let selector = NSSelectorFromString("accessibilityValue")
            if let object = value as? NSObject, object.responds(to: selector),
               let content = object.perform(selector)?.takeUnretainedValue() as? String { values.append(content) }
            return (values + (value.accessibilityChildren?() ?? []).map { text($0 as AnyObject, depth: depth + 1) }).joined(separator: " ")
        }
        let logs = OperationLogStore(directory: root.appendingPathComponent("terminal-logs"))
        let logged = CoreRuntime(operationLogs: logs)
        let loggedModel = CaptureModel(runtime: logged, location: CoreLocation(root: core,
            python: URL(fileURLWithPath: CommandLine.arguments[2]), home: root, temporaryBase: root, toolDirectories: []))
        for scenario in ["success", "warning", "execute_failure", "published_failure", "publication_cleanup_failed",
                         "slow_save", "published_cancel", "kill_save", "binding_mismatch"] {
            let (model, runtime) = ["success", "warning"].contains(scenario) ? (model, runtime) : (loggedModel, logged)
            try JSONSerialization.data(withJSONObject: [row("homebrew-packages", mode: "items", items: ["fixture"], reason: scenario == "warning" ? "source_partial" : nil)]).write(to: inventory)
            try write("success", mode); model.scan(); await model.waitForCompletion()
            // A visible destination should not itself supply the internal error code.
            let filename = scenario == "publication_cleanup_failed" ? "cleanup" : scenario
            let destination = root.appendingPathComponent("terminal-" + filename + ".mbt")
            if scenario == "binding_mismatch" { try write("prepare_diagnostics", mode) }
            model.prepare(destination: destination); await model.waitForCompletion()
            precondition(model.state == .confirmation)
            try write(scenario == "warning" ? "success" : scenario, mode); model.create()
            let cancelled = ["slow_save", "published_cancel"].contains(scenario)
            if cancelled {
                await waitUntil(runtime) { $0.events.contains { $0.type == "phase_started" && $0.data?["phase"]?.string == "bundle_creation" } }
                model.cancel()
            }
            await model.waitForCompletion()
            let host = NSHostingView(rootView: CaptureView(model: model, runtime: runtime).frame(width: 985))
            let window = NSWindow(contentRect: .init(x: 100, y: 100, width: 985, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
            defer { window.contentView = nil; window.close() }
            try await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded()
            let shown = text(host)
            let successful = ["success", "warning"].contains(scenario)
            precondition(shown.contains("Save Complete") == successful)
            precondition(shown.contains("Capture Failed") == (!successful && !cancelled))
            precondition(shown.contains("Capture Cancelled") == cancelled)
            precondition(shown.contains("Needs Attention") == (scenario == "warning"))
            if !successful {
                let saved = ["published_failure", "publication_cleanup_failed", "published_cancel"].contains(scenario)
                let unknown = scenario == "kill_save"
                precondition(model.publicationEvidence == (saved ? .occurred : unknown ? .unknown : .notOccurred))
                precondition(shown.contains("Your environment was saved.") == saved)
                precondition(shown.contains("Your environment was not saved.") == (!saved && !unknown))
                precondition(shown.contains("could not confirm whether") == unknown)
                precondition(shown.contains("Destination") == (saved || unknown))
                precondition(shown.contains(destination.lastPathComponent) == (saved || unknown))
                precondition(shown.contains("Reveal Saved Bundle") == saved)
                precondition(shown.contains("Scan Again") && shown.contains("View Log"))
                precondition(!shown.localizedCaseInsensitiveContains("publication"))
                if ["published_failure", "slow_save", "kill_save", "binding_mismatch"].contains(scenario) {
                    for dark in [false, true] {
                        try render(model, runtime, state: "terminal-" + scenario, dark: dark)
                    }
                }
            }
            if scenario == "publication_cleanup_failed" {
                precondition(model.failure?.technicalReason == scenario && shown.contains("cleaning up temporary files"))
                let reference = runtime.operationLogReference(matching: model.operationID)!
                let report = try await DiagnosticReportBuilder.generate(id: reference.id, environment: .current()) { id, cursor in
                    try await logs.page(id, after: cursor)
                }
                precondition(report.text.contains(scenario) && report.text.contains("publication_occurred=true"))
            }
            if scenario == "published_failure" {
                precondition(model.state == .failed && model.failure == .runtime(.coreFailure("capture_failed")) && model.publicationEvidence == .occurred)
                precondition(shown.contains("Check the file before using it") && shown.contains("Reveal Saved Bundle"))
                let preserved = try Data(contentsOf: destination)
                precondition(preserved == Data("preserved publication evidence".utf8))
            }
            if scenario == "binding_mismatch" {
                precondition(shown.contains("A New Scan Is Required") && shown.contains("Macseed could not confirm that your selected environment is unchanged. Scan this Mac again."))
                precondition(model.failure?.technicalReason == "stale_prepared_capture" && model.preparation == nil)
                let reference = runtime.operationLogReference(matching: model.operationID)!
                let page = try await logs.page(reference.id)
                let facts = page.records.first { $0.eventType == "failed" }!.facts!
                precondition(facts.codes["domain"] == "git-repositories" && facts.codes["capture_check"] == "prepared_capture_id")
                precondition(facts.codes["discrepancy"] == "selected_source" && facts.flags["publication_occurred"] == false)
                let report = try await DiagnosticReportBuilder.generate(id: reference.id, environment: .current()) { id, cursor in
                    try await logs.page(id, after: cursor)
                }
                for field in ["stale_prepared_capture", "domain=git-repositories", "capture_check=prepared_capture_id",
                              "discrepancy=selected_source", "publication_occurred=false"] { precondition(report.text.contains(field)) }
                for secret in [destination.path, "private-component-marker"] {
                    precondition(!String(describing: page.records).contains(secret) && !report.text.contains(secret))
                }
                let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
                model.create(); await model.waitForCompletion()
                let after = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
                precondition(requests == after && !FileManager.default.fileExists(atPath: destination.path))
            }
            model.done()
        }
        print("PASS: Native Save Complete, nonfatal warning, Capture Failed, published Core failure and Capture Cancelled retain exact terminal semantics, evidence and recovery controls")
    }

    @MainActor static func captureConsistencyChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventoryPath = core.appendingPathComponent("inventory.json")
        let original = try Data(contentsOf: inventoryPath)
        let modePath = core.appendingPathComponent("mode")
        let originalMode = try Data(contentsOf: modePath)
        defer { try! original.write(to: inventoryPath); try! originalMode.write(to: modePath); model.done() }
        try write("success", modePath)
        let rows = [row("shell-zsh", mode: "items", items: ["shell-alias:fixture"], reason: "source_partial"),
                    row("homebrew-packages", mode: "items", items: ["fixture-package"], reason: "source_partial"),
                    row("homebrew-casks", mode: "items", items: ["clean-app"])]
        try JSONSerialization.data(withJSONObject: rows).write(to: core.appendingPathComponent("inventory.json"))
        model.scan(); await model.waitForCompletion()
        model.selectCategory("shell-zsh", included: true)
        for dark in (CommandLine.arguments.contains("--result-layout-renders") ? [] : [false, true]) {
            try render(model, runtime, state: "consistency-selection",
                tree: [DeveloperSelectionGroup.shell.id, ShellCommandPresentation.commandsID, "shell-zsh"], dark: dark)
        }
        _ = NSApplication.shared
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced)
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        let host = NSHostingView(rootView: CaptureView(model: model, runtime: runtime, showsActions: false, experiencedVisibility: .constant(true)).frame(width: 985))
        let window = NSWindow(contentRect: .init(x: 100, y: 100, width: 985, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        func elements(_ value: AnyObject, depth: Int = 0) -> [AnyObject] {
            guard depth < 40 else { return [] }
            return [value] + (value.accessibilityChildren?() ?? []).flatMap { elements($0 as AnyObject, depth: depth + 1) }
        }
        func visibleText() -> [String] {
            elements(host).flatMap { element -> [String] in
                var values = [element.accessibilityLabel?()].compactMap { $0 }
                if let object = element as? NSObject, object.responds(to: NSSelectorFromString("accessibilityValue")),
                   let value = object.perform(NSSelectorFromString("accessibilityValue"))?.takeUnretainedValue() as? String { values.append(value) }
                return values
            }
        }
        func header(_ title: String) -> AnyObject {
            let nodes = elements(host).filter { $0.accessibilityLabel?() == title || $0.accessibilityLabel?()?.hasPrefix(title + ",") == true }
            guard let node = nodes.first(where: { $0.accessibilityRole?() == .disclosureTriangle })
                ?? nodes.first(where: { $0.accessibilityRole?() == .button }) else {
                preconditionFailure("Missing Capture disclosure: " + title + " in " + visibleText().joined(separator: " | "))
            }
            return node
        }
        func status(_ title: String, attention: Bool) {
            let label = header(title).accessibilityLabel?() ?? ""
            let warningLabels = label.components(separatedBy: "Needs Attention").count - 1
            let countBadge = model.state == .result ? 1 : 0
            precondition(warningLabels == countBadge + (attention ? 1 : 0), "Unexpected warning placement for \(model.state), expected status \(attention): \(visibleText())")
            // Result count badges keep their accessible label; only the repeated status is hidden.
            precondition(!label.contains("Selected · Needs Attention") && !label.contains("Ready to Save · Needs Attention"))
            if attention { precondition(!label.contains("Ready to Save") && !label.contains("All Selected") && !label.contains("Partially Selected")) }
        }
        func click(_ title: String) async throws {
            try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded()
            precondition(header(title).accessibilityPerformPress?() == true)
            try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded()
        }
        try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded()
        let selection = model.selection, itemCount = model.selectedItemCount
        status("Shell", attention: true); status("Applications & Tools", attention: true)
        try await click("Shell"); status("Shell", attention: true); status("Custom Commands", attention: true)
        try await click("Custom Commands"); status("Custom Commands", attention: true)
        _ = header("Aliases & Functions")
        let categoryWarnings = visibleText().filter { $0 == "Needs Attention" }.count
        precondition(categoryWarnings > 0)
        try await click("Aliases & Functions")
        precondition(visibleText().filter { $0 == "Needs Attention" }.count == categoryWarnings,
            "Plain explanatory text keeps the deepest category warning")
        status("Shell", attention: true)
        try await click("Applications & Tools")
        _ = header("Homebrew Packages"); status("Homebrew Applications", attention: false)
        precondition(visibleText().filter { $0 == "Needs Attention" }.count == categoryWarnings + 1,
            "Only the affected Homebrew category adds a warning; the clean sibling does not")
        try await click("Homebrew Packages")
        precondition(visibleText().filter { $0 == "Needs Attention" }.count == categoryWarnings + 1)
        status("Applications & Tools", attention: true)
        precondition(visibleText().contains { $0.contains("1 of 1 selected") })
        precondition(model.selection == selection && model.selectedItemCount == itemCount)
        try await click("Homebrew Packages"); try await click("Applications & Tools")
        try await click("Aliases & Functions"); try await click("Custom Commands"); try await click("Shell")
        model.prepare(destination: root.appendingPathComponent("consistency.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publicationEvidence == .occurred)
        let result = model.resultPresentation!, hierarchy = result.resultHierarchy
        func resultCounters(_ categories: [(String, Bool)]) {
            for (title, showsWarning) in categories {
                let domain = (hierarchy.roots + hierarchy.children.values.flatMap { $0 }).first { $0.title == title }!
                precondition(RestoreFinalDomain.counts(domain).map(\.1) == [1])
                precondition(domain.items.allSatisfy { $0.state == .attention })
                // The native header combines the badge's label separately from
                // the disclosure-aware status; both must remain independently correct.
                status(title, attention: showsWarning)
            }
            precondition(result.affectedCount == 2 && result.attention.flatMap(\.items).count == 2,
                "Hierarchical counters never duplicate underlying issues or summary totals")
        }
        precondition(result.affectedCount == 2 && result.attention.flatMap(\.items).count == 2)
        precondition(hierarchy.roots.map(\.id) == ["homebrew-packages", DeveloperSelectionGroup.shell.id])
        precondition(hierarchy.explanations.count == 2)
        try await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded()
        status("Shell", attention: true)
        resultCounters([("Homebrew Packages", true), ("Shell", true)])
        try await click("Shell"); status("Shell", attention: false); status("Custom Commands", attention: true)
        try await click("Custom Commands"); status("Custom Commands", attention: false)
        status("Aliases & Functions", attention: true)
        try await click("Aliases & Functions"); status("Aliases & Functions", attention: true)
        status("Shell", attention: false)
        resultCounters([("Homebrew Packages", true), ("Shell", false), ("Custom Commands", false), ("Aliases & Functions", true)])
        let shellIssue = hierarchy.roots.first { $0.id == DeveloperSelectionGroup.shell.id }!.items.first!
        let explanation = hierarchy.explanations[shellIssue.id]!
        precondition(!explanation.isEmpty)
        let visibleLabels = visibleText()
        precondition(visibleLabels.filter { $0.contains(explanation) }.count == 1, "Capture Result explanation must appear once: \(visibleLabels)")
        try await click("Custom Commands"); status("Custom Commands", attention: true)
        try await click("Custom Commands"); status("Custom Commands", attention: false)
        status("Aliases & Functions", attention: true)
        try await click("Shell"); status("Shell", attention: true)
        resultCounters([("Homebrew Packages", true), ("Shell", true)])
        precondition(!visibleText().contains { $0.contains(explanation) })
        try await click("Homebrew Packages"); status("Homebrew Packages", attention: true)
        precondition(visibleText().contains { $0.contains("Saved supported state may be incomplete in this category.") })
        let tree = Set(hierarchy.roots.map(\.id) + hierarchy.children.values.flatMap { $0.map(\.id) })
            .union([DeveloperSelectionGroup.shell.id, ShellCommandPresentation.commandsID, "shell-zsh"])
        for dark in (CommandLine.arguments.contains("--result-layout-renders") ? [false] : [false, true]) { try render(model, runtime, state: "consistency-result", tree: tree, dark: dark) }
        print("PASS: production Capture Selection/Result: warning movement, persistent functional categories and parent counters collapsed/expanded/re-collapsed, Homebrew coverage, clean sibling, unchanged selection/counts, unique diagnostics and successful publication")
    }

    @MainActor static func captureResultChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventoryPath = core.appendingPathComponent("inventory.json")
        let extras = core.appendingPathComponent("extra-notices.json")
        let original = try Data(contentsOf: inventoryPath)
        defer { try! original.write(to: inventoryPath); try? FileManager.default.removeItem(at: extras) }
        for variant in ["clean", "warning", "independent", "missing_category_event"] {
            let rows = [row("homebrew-packages", mode: "items", items: (1...6).map { "package-\($0)" }, reason: ["clean", "missing_category_event"].contains(variant) ? nil : "source_partial"),
                        row("macos-finder", mode: "category", reason: variant == "independent" ? "source_partial" : nil),
                        row("vscode-settings", mode: "category"),
                        row("ssh-configuration", mode: "category", reason: "source_partial"),
                        row("shell-zsh", mode: "category", status: "unsupported", reason: "source_excluded"),
                        row("git-repositories", mode: "items", status: "unavailable", reason: "tool_unavailable")]
            try JSONSerialization.data(withJSONObject: rows).write(to: inventoryPath)
            let events: [Object] = variant == "independent" ? [
                ["domain": "homebrew-packages", "status": "present", "reason": "source_partial"],
                ["domain": "homebrew-packages", "status": "present", "reason": "tool_unavailable"],
                ["domain": "homebrew-packages", "status": "present", "reason": "tool_unavailable"]] : []
            try JSONSerialization.data(withJSONObject: events).write(to: extras)
            try write("success", core.appendingPathComponent("mode"))
            model.scan(); await model.waitForCompletion()
            precondition(model.resultPresentation == nil && !model.selection.categories.contains("ssh-configuration"))
            model.prepare(destination: root.appendingPathComponent("result-\(variant).mbt")); await model.waitForCompletion()
            precondition(model.state == .confirmation && model.resultPresentation == nil)
            if variant == "missing_category_event" { try write(variant, core.appendingPathComponent("mode")) }
            model.create(); await model.waitForCompletion()
            precondition(model.state == .result && model.publicationEvidence == .occurred)
            let result = model.resultPresentation!
            precondition(result.scope == "3 domains · 6 items saved" && result.destination == model.destination)
            precondition(model.publication!.bundle.capturedDomains == ["homebrew-packages", "macos-finder", "vscode-settings"])
            precondition(model.resultNotices.allSatisfy { !["ssh-configuration", "shell-zsh", "git-repositories"].contains($0.id) })
            let expectedIssues = variant == "clean" ? 0 : variant == "independent" ? 3 : 1
            precondition(result.attention.flatMap(\.items).count == expectedIssues)
            let resultHierarchy = result.resultHierarchy
            precondition(resultHierarchy.explanations.count == expectedIssues)
            precondition(Set(resultHierarchy.roots.flatMap(\.items).map(\.id)).count == expectedIssues,
                         "Distinct Core diagnostics on the same category keep distinct result identities")
            precondition(result.attention.map(\.id) == (variant == "clean" ? [] : variant == "independent" ? ["homebrew-packages", "macos-finder"] : ["homebrew-packages"]))
            precondition(result.affectedCount == (variant == "clean" ? 0 : variant == "independent" ? 2 : 1))
            precondition(result.attentionSummary == "\(result.affectedCount) affected " + (result.affectedCount == 1 ? "category" : "categories"))
            if variant == "missing_category_event" {
                precondition(result.attention[0].items[0].status == .unverified && model.publicationEvidence == .occurred)
                precondition(CaptureResultPresentation.explanation(result.attention[0].items[0]).contains("could not be confirmed"))
            }
            if variant == "independent" {
                precondition(model.resultNotices.count == 5, "Keep raw selected event evidence; deduplicate only the presentation")
                precondition(result.attention[0].items.map(\.reason) == ["source_partial", "tool_unavailable"])
            }
            try render(model, runtime, state: "closure-result-" + variant)
            try render(model, runtime, state: "closure-result-" + variant, dark: true)
            let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            model.done()
            precondition(model.state == .idle && model.resultPresentation == nil && model.resultNotices.isEmpty
                && model.publication == nil && model.destination == nil && model.preparation == nil && model.operationID == nil)
            precondition((try! Data(contentsOf: core.appendingPathComponent("requests.jsonl"))) == requests)
            model.scan(); await model.waitForCompletion()
            model.prepare(destination: root.appendingPathComponent("again-\(variant).mbt")); await model.waitForCompletion()
            model.create(); await model.waitForCompletion()
            precondition(model.resultPresentation != nil)
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review && model.resultPresentation == nil && model.publication == nil && model.resultNotices.isEmpty && model.destination == nil)
        }
        print("PASS: compact Capture Result uses exact validated publication counts, selected warnings only, independent issues without duplicates; unselected SSH/unsupported/unavailable excluded; Done and Capture Again reset")
    }

    @MainActor static func capturePolicyChecks(model: CaptureModel, runtime: CoreRuntime, core: URL, root: URL) async throws {
        let inventoryPath = core.appendingPathComponent("inventory.json"), mode = core.appendingPathComponent("mode")
        let original = try Data(contentsOf: inventoryPath)
        defer { try! original.write(to: inventoryPath); try! write("success", mode) }
        let groups = WorkspacePresentationTaxonomy.Group.allCases
        let ordinary = groups.filter { [.applicationsTools, .macOSSettings, .vscode].contains($0) }.flatMap(\.domains)
        let advanced = WorkspacePresentationTaxonomy.Group.advanced.domains
        let itemDomains: Set<String> = ["app-store", "homebrew-casks", "homebrew-packages", "vscode-extensions", "git-configuration", "git-repositories", "workspace-folders", "vscode-workspaces"]
        let folderIDs = (1...6).map { "folder-\($0)" }
        let inventory = (ordinary + advanced).map { row($0, mode: itemDomains.contains($0) ? "items" : "category",
            items: $0 == "workspace-folders" ? folderIDs : itemDomains.contains($0) ? ["one", "two"] : [],
            reason: $0 == "git-configuration" ? "source_partial" : nil) }
            + [row("future-eligible", mode: "category"), row("future-unsupported", mode: "future_mode", status: "unsupported")]
        try JSONSerialization.data(withJSONObject: inventory).write(to: inventoryPath)
        try write("success", mode)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.inventory.count == inventory.count)
        precondition(Set(model.selection.categories) == Set(ordinary) && model.selection.items.isEmpty)
        precondition(model.selectedDomainCount == ordinary.count && model.selectedItemCount == ordinary.filter(itemDomains.contains).count * 2)
        precondition(model.bulkState(in: .ordinary) == .all && model.bulkState(in: .advanced) == .none)
        precondition(model.categories(in: .advanced).allSatisfy { model.selectionState($0) == .none })
        precondition(CaptureReviewRow.project(model.categories(in: .advanced)).contains(where: \.needsAttention))
        precondition(!model.selectedCategories.contains("future-eligible"))
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }))
        precondition(CaptureReviewPresentation.attention(model.categories(in: .advanced), model: model) == nil,
            "An unselected optional limitation must not become a Capture warning")
        precondition(CaptureReviewPresentation.summary([], model: model) == "Unavailable")
        precondition(CaptureReviewPresentation.summary(model.categories(in: .ordinary), model: model) == "All Selected")
        precondition(CaptureReviewPresentation.summary(model.categories(in: .advanced), model: model) == "Not Selected")
        precondition(CaptureReviewPresentation.summary(model.categories.filter { $0.id == "future-unsupported" }, model: model) == "Unavailable")
        let initial = model.selection
        let macOS = CaptureReviewPresentation.bulkCategories(model.categories, group: .macOSSettings)
        precondition(Set(macOS.map(\.id)) == Set(CaptureMacOSSettingsGroup.domainIDs))
        model.toggleCategories(macOS)
        precondition(model.macOSSettings.state == .none && model.selection.categories.count == ordinary.count - 6)
        model.toggleCategories(macOS)
        precondition(model.selection == initial)
        model.selectCategory(macOS[0].id, included: false)
        precondition(CaptureReviewPresentation.summary(macOS, model: model) == "Partially Selected")
        precondition(macOS.dropFirst().allSatisfy { model.selectionState($0) == .all })
        model.selectCategory(macOS[0].id, included: true)
        precondition(model.selection == initial)
        let apps = CaptureReviewPresentation.bulkCategories(model.categories, group: .applicationsTools)
        let extras = CaptureReviewPresentation.bulkCategories(model.categories, group: .vscode)
        let advancedControls = CaptureReviewPresentation.bulkCategories(model.categories, group: .advanced)
        precondition(apps.map(\.id) == WorkspacePresentationTaxonomy.Group.applicationsTools.domains)
        precondition(extras.map(\.id) == ["vscode-extensions", "vscode-settings"])
        let displayedAdvanced = CaptureHierarchy.project(CaptureReviewRow.project(model.categories)).first { $0.group == .advanced }!.rows.flatMap(\.categories).filter { $0.id != "ssh-configuration" }
        func assertAdvanced(_ state: SelectionState, _ summary: String, _ action: String) {
            precondition(advancedControls.map(\.id) == displayedAdvanced.map(\.id), "Advanced bulk controls must cover the same domains as the displayed summary, including Workspace Folders")
            precondition(model.bulkState(for: advancedControls) == state && model.bulkState(in: .advanced) == state)
            precondition(CaptureReviewPresentation.summary(displayedAdvanced, model: model) == summary)
            precondition(model.bulkState(for: advancedControls).bulkActionTitle == action)
            let current = model.selection
            precondition(current.categories.filter(CaptureSelectionScope.ordinary.contains) == initial.categories
                && current.items.filter { CaptureSelectionScope.ordinary.contains($0.key) } == initial.items,
                "Advanced bulk actions must preserve ordinary selection exactly")
        }
        assertAdvanced(.none, "Not Selected", "Select All")
        precondition(model.selectedItems["workspace-folders"] == nil)
        model.toggleCategories(advancedControls)
        assertAdvanced(.all, "All Selected", "Deselect All")
        precondition(model.selectedItems["workspace-folders"] == Set(folderIDs), "Explicit Advanced Select All must include all six folders")
        precondition(model.selection.categories.contains("workspace-folders") && model.selection.items["workspace-folders"] == nil,
            "All six stable folder IDs retain compact whole-domain encoding")
        let allAdvanced = model.selection
        model.prepare(destination: root.appendingPathComponent("all-advanced-folders.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.selection == allAdvanced)
        precondition(model.preparation?.inventory.first { $0.domain == "workspace-folders" }?.items.map(\.itemID) == folderIDs)
        model.editSelection(); precondition(model.selection == allAdvanced)
        model.selectItem("workspace-folders", item: folderIDs.last!, included: false)
        assertAdvanced(.mixed, "Partially Selected", "Select All")
        precondition(model.selection.items["workspace-folders"] == Array(folderIDs.dropLast()))
        let request = try JSONSerialization.jsonObject(with: CoreRequest(.capturePrepare(selection: model.selection), operationID: "advanced-folder-subset").encoded()) as! Object
        let encoded = (request["parameters"] as! Object)["selection"] as! Object
        precondition((encoded["items"] as! Object)["workspace-folders"] as? [String] == Array(folderIDs.dropLast()))
        precondition(!(encoded["categories"] as! [String]).contains("workspace-folders"))
        model.toggleCategories(advancedControls)
        assertAdvanced(.all, "All Selected", "Deselect All")
        precondition(model.selectedItems["workspace-folders"] == Set(folderIDs))
        model.toggleCategories(advancedControls)
        assertAdvanced(.none, "Not Selected", "Select All")
        precondition(model.selectedItems["workspace-folders"] == nil)
        // Manually selected folders participate in the same explicit Deselect All.
        for id in folderIDs { model.selectItem("workspace-folders", item: id, included: true) }
        assertAdvanced(.mixed, "Partially Selected", "Select All")
        for category in advancedControls where category.id != "workspace-folders" { model.selectCategory(category.id, included: true) }
        assertAdvanced(.all, "All Selected", "Deselect All")
        model.toggleCategories(advancedControls)
        assertAdvanced(.none, "Not Selected", "Select All")
        precondition(model.selectedItems["workspace-folders"] == nil && model.selection == initial)
        print("PASS: Advanced bulk scope matches summary; six folders selected/cleared, manual folders cleared, partial Select All, ordinary scope preserved and compact/subset Core requests unchanged")
        model.toggleCategories(apps)
        precondition(model.bulkState(for: apps) == .none && model.bulkState(for: extras) == .all && model.macOSSettings.state == .all)
        model.toggleCategories(extras)
        precondition(model.bulkState(for: apps) == .none && model.bulkState(for: extras) == .none && model.macOSSettings.state == .all)
        model.toggleCategories(advancedControls)
        precondition(model.selectedItems["workspace-folders"] == Set(folderIDs), "Advanced Select All deliberately includes its entire eligible scope")
        precondition(CaptureReviewPresentation.attention(advancedControls, model: model) == "Selected Requirements Need Attention")
        model.selectCategory("vscode-workspaces", included: false)
        precondition(model.selectedItems["workspace-folders"] == Set(folderIDs), "Individual descriptor changes preserve explicit folder choices")
        model.selectCategory("vscode-workspaces", included: true)
        model.toggleCategories(advancedControls)
        precondition(model.selectedItems["workspace-folders"] == nil, "Advanced Deselect All also clears folders")
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }))
        model.toggleCategories(apps); model.toggleCategories(extras)
        precondition(model.selection == initial)
        func scopeSelection(_ scope: CaptureSelectionScope) -> CoreCaptureSelection {
            .init(categories: model.selection.categories.filter(scope.contains), items: model.selection.items.filter { scope.contains($0.key) }, secureIdentities: [])
        }
        model.selectItem("git-repositories", item: "one", included: true)
        model.selectItem("vscode-workspaces", item: "two", included: true)
        model.selectCategory("ssh-configuration", included: true)
        let advancedSubset = scopeSelection(.advanced)
        precondition(model.bulkState(in: .advanced) == .mixed && model.selection.items["vscode-workspaces"] == ["two"])
        precondition(model.selection.items["workspace-folders"] == nil && !model.selection.categories.contains("workspace-folders"))
        model.toggleAll()
        precondition(model.bulkState == .none && scopeSelection(.advanced) == advancedSubset && model.canCreate)
        model.toggleAll()
        precondition(model.bulkState == .all && scopeSelection(.advanced) == advancedSubset)
        model.selectItem("vscode-extensions", item: "two", included: false)
        precondition(model.selectedCategories.contains("vscode-settings") && model.selection.items["vscode-extensions"] == ["one"])
        model.selectCategory("vscode-settings", included: false)
        precondition(model.selection.items["vscode-extensions"] == ["one"])
        let ordinarySubset = scopeSelection(.ordinary)
        model.toggleAll(in: .advanced)
        precondition(model.bulkState(in: .advanced) == .all && scopeSelection(.ordinary) == ordinarySubset)
        precondition(Set(scopeSelection(.advanced).categories) == Set(advanced).subtracting(["ssh-configuration"]) && scopeSelection(.advanced).items.isEmpty)
        model.toggleAll(in: .advanced)
        precondition(model.bulkState(in: .advanced) == .none && scopeSelection(.ordinary) == ordinarySubset)
        model.selectItem("vscode-workspaces", item: "two", included: true)
        model.selectItem("workspace-folders", item: folderIDs[0], included: true)
        let requested = model.selection
        let ids = model.categories.map(\.id) + ["macos-settings"]
        let ordinaryIDs = CaptureHierarchy.disclosureIDs(ids, scope: .ordinary)
        let advancedIDs = CaptureHierarchy.disclosureIDs(ids, scope: .advanced)
        var expanded = CaptureHierarchy.toggled([], ids: advancedIDs)
        expanded = CaptureHierarchy.toggled(expanded, ids: ordinaryIDs)
        precondition(advancedIDs.isSubset(of: expanded) && ordinaryIDs.isSubset(of: expanded))
        expanded = CaptureHierarchy.toggled(expanded, ids: ordinaryIDs)
        precondition(expanded == advancedIDs && model.selection == requested)
        expanded = CaptureHierarchy.toggled(expanded, ids: advancedIDs)
        precondition(expanded.isEmpty && model.selection == requested)
        try render(model, runtime, state: "policy-review")
        try render(model, runtime, state: "policy-review-advanced", scrollToBottom: true)
        try render(model, runtime, state: "policy-review-advanced", expanded: true, scrollToBottom: true)
        try render(model, runtime, state: "policy-review", expanded: true)
        model.prepare(destination: root.appendingPathComponent("policy.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.selection == requested && model.preparation?.selection == requested)
        try render(model, runtime, state: "policy-confirmation", expanded: true)
        try render(model, runtime, state: "policy-confirmation", expanded: true, dark: true)
        model.editSelection()
        precondition(model.selection == requested && model.preparation == nil)
        model.selectItem("git-repositories", item: "one", included: true)
        precondition(model.preparation == nil)
        let changed = model.selection
        try write("workspace_dependency_missing", mode)
        model.prepare(destination: root.appendingPathComponent("policy.mbt")); await model.waitForCompletion()
        precondition(model.state == .failed && model.canReviewSelection && model.selection == changed && model.preparation == nil)
        model.editSelection(); precondition(model.state == .review && model.selection == changed)
        try write("success", mode)
        model.prepare(destination: root.appendingPathComponent("policy.mbt")); await model.waitForCompletion()
        precondition(model.preparation?.selection == changed)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .result && model.publicationEvidence == .occurred)
        precondition(model.publication?.bundle.selectedItemCounts["vscode-workspaces"] == 1)
        try render(model, runtime, state: "policy-result", expanded: true)
        try render(model, runtime, state: "policy-result", expanded: true, dark: true)
        model.scan(); await model.waitForCompletion()
        precondition(model.selection == initial && model.bulkState(in: .advanced) == .none)
        let sent = try String(contentsOf: core.appendingPathComponent("requests.jsonl")).split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as! Object
        }
        precondition((sent.last!["parameters"] as! Object)["selection"] is NSNull, "Scan must still inspect the complete inventory")
        let execute = sent.last { $0["operation"] as? String == "capture_execute" }!["parameters"] as! Object
        let executed = try JSONDecoder().decode(CoreCaptureSelection.self, from: JSONSerialization.data(withJSONObject: execute["selection"]!))
        precondition(executed == changed && executed.items["vscode-workspaces"] == ["two"])

        // Advanced-only and unavailable observations remain honest and explicit.
        var advancedOnly = advanced.map { row($0, mode: itemDomains.contains($0) ? "items" : "category", items: itemDomains.contains($0) ? ["one", "two"] : []) }
        advancedOnly += [row("vscode-settings", mode: "category", status: "observation_error", reason: "observation_failed"),
                         row("homebrew-casks", mode: "items", status: "unsupported", items: ["one"], reason: "source_unsupported"),
                         row("future-eligible", mode: "category")]
        try JSONSerialization.data(withJSONObject: advancedOnly).write(to: inventoryPath)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.selectedDomainCount == 0 && !model.canCreate && model.bulkState == .none)
        model.toggleAll(); precondition(model.selectedDomainCount == 0)
        model.toggleAll(in: .advanced)
        precondition(Set(model.selection.categories) == Set(advanced).subtracting(["ssh-configuration"]) && model.canCreate && model.bulkState == .none)
        model.prepare(destination: root.appendingPathComponent("advanced-only.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && Set(model.preparation!.selection!.categories) == Set(advanced).subtracting(["ssh-configuration"]))
        model.editSelection()
        let gitIndex = advancedOnly.firstIndex { $0["domain"] as? String == "git-repositories" }!
        advancedOnly[gitIndex] = row("git-repositories", mode: "items", items: ["one", "two", "three"])
        try JSONSerialization.data(withJSONObject: advancedOnly).write(to: inventoryPath)
        model.prepare(destination: root.appendingPathComponent("advanced-fresh.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.selectedItems["git-repositories"] == ["one", "two", "three"])
        precondition(Set(model.selection.categories) == Set(advanced).subtracting(["ssh-configuration"]), "Fresh whole-domain Prepare must preserve explicit Advanced intent")
        let sshIndex = advancedOnly.firstIndex { $0["domain"] as? String == "ssh-configuration" }!
        advancedOnly[sshIndex] = row("ssh-configuration", mode: "category", status: "unsupported", reason: "source_unsupported")
        let shellIndex = advancedOnly.firstIndex { $0["domain"] as? String == "shell-zsh" }!
        advancedOnly[shellIndex] = row("shell-zsh", mode: "category", status: "unavailable", reason: "source_unavailable")
        try JSONSerialization.data(withJSONObject: advancedOnly).write(to: inventoryPath)
        model.scan(); await model.waitForCompletion()
        precondition(model.selectedDomainCount == 0)
        let eligibleControls = CaptureReviewPresentation.bulkCategories(model.categories, group: .advanced)
        model.toggleCategories(eligibleControls)
        precondition(Set(model.selection.categories) == Set(advanced).subtracting(["ssh-configuration"]).subtracting(["ssh-configuration", "shell-zsh"]))
        precondition(model.bulkState(for: eligibleControls).bulkActionTitle == "Deselect All"
            && CaptureReviewPresentation.summary(model.categories(in: .advanced), model: model) == "All Selected")
        for id in ["ssh-configuration", "shell-zsh"] {
            model.selectCategory(id, included: true)
            precondition(!model.selection.categories.contains(id) && model.selection.items[id] == nil)
        }
        precondition(model.selectionState(model.categories.first { $0.id == "ssh-configuration" }!) == .none)
        precondition(!model.supportsManualScripts && model.inventory.first { $0.domain == "shell-zsh" }?.status == "unavailable")
        precondition(!model.categories.contains { $0.id == "shell-zsh" }, "Unavailable legacy Shell has no selectable presentation row")
        model.toggleCategories(eligibleControls)
        precondition(model.selectedDomainCount == 0 && model.bulkState(for: eligibleControls).bulkActionTitle == "Select All")
        precondition(CaptureReviewPresentation.attention(model.categories(in: .ordinary), model: model) == "Scan Incomplete",
            "Real observation errors remain visible even when unselectable")
        let ordinarySummary = CaptureSummaryPresentation.review(categories: model.categories, domainCount: model.selectedDomainCount,
            itemCount: model.selectedItemCount, selection: model.selection)
        precondition(ordinarySummary.attentionCount == 1 && ordinarySummary.unsupportedCount == 2)
        print("PASS: Capture ordinary/Advanced defaults, independent bulk scopes, exact subsets/compact requests, independent VS Code, expansion, Review/failure preservation, Capture Again and Advanced-only capture")
    }

    @MainActor static func captureVisualChecks(model: CaptureModel, runtime: CoreRuntime, core: URL) async throws {
        let path = core.appendingPathComponent("inventory.json")
        let original = try Data(contentsOf: path)
        defer { try! original.write(to: path) }
        let items: [String: [String]] = [
            "app-store": ["Pages", "An application with a deliberately long name for document editing and collaboration across multiple projects"], "homebrew-casks": ["Firefox", "Rectangle"],
            "homebrew-packages": ["git", "python"], "vscode-extensions": ["ms-python.python", "publisher.a-very-long-extension-name-with-language-support-and-project-navigation"],
            "git-configuration": ["User name", "Default branch"], "git-repositories": ["project-alpha", "a-project-with-a-long-name-that-must-remain-readable"],
            "workspace-folders": ["Projects", "Documents/design"], "vscode-workspaces": ["team.code-workspace", "design.code-workspace"]]
        let settingLabels = Dictionary(uniqueKeysWithValues: CaptureMacOSSettingsGroup.domainIDs.map { domain in
            (domain, WorkspaceSettingLabels.names.filter { $0.key.hasPrefix(domain + ":") }.sorted { $0.key < $1.key }.map(\.value))
        })
        var inventory = WorkspacePresentationTaxonomy.Group.allCases.flatMap(\.domains).map { id -> Object in
            var value = row(id, mode: items[id] == nil ? "category" : "items", items: items[id] ?? [], reason: id == "git-configuration" ? "source_partial" : nil)
            if let labels = settingLabels[id] {
                value["included_settings"] = labels.enumerated().map { ["id": "preference-\($0.offset)", "label": $0.element] }
            }
            return value
        }
        let ssh = inventory.firstIndex { $0["domain"] as? String == "ssh-configuration" }!
        inventory[ssh] = row("ssh-configuration", mode: "category", status: "unsupported", reason: "source_unsupported")
        try JSONSerialization.data(withJSONObject: inventory).write(to: path)
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.bulkState(in: .advanced) == .none)
        precondition(CaptureSettingsPresentation.labels(model.inventory) == settingLabels, "All six domains retain every inventory label in source order")
        let apps = model.categories.first { $0.id == "app-store" }!
        let settings = model.categories.first { $0.id == "vscode-settings" }!
        let folders = model.categories.first { $0.id == "workspace-folders" }!
        precondition(CaptureReviewPresentation.selectionLabel(apps, model: model) == "2 of 2 selected")
        precondition(CaptureReviewPresentation.selectionLabel(settings, model: model) == "Selected")
        precondition(CaptureReviewPresentation.selectionLabel(folders, model: model).isEmpty)
        model.selectItem(apps.id, item: apps.row.items[0].itemID, included: false)
        precondition(CaptureReviewPresentation.selectionLabel(apps, model: model) == "1 of 2 selected")
        model.selectCategory(apps.id, included: false)
        precondition(CaptureReviewPresentation.selectionLabel(apps, model: model).isEmpty)
        model.selectCategory(apps.id, included: true)
        let advanced = CaptureHierarchy.project(CaptureReviewRow.project(model.categories)).first { $0.group == .advanced }!
        precondition(advanced.rows.map(\.id) == ["git-configuration", "git-repositories", "workspace-folders", "ssh-configuration", "shell-zsh", "vscode-workspaces"])
        let defaults = model.selection
        let beforeExpansion = model.selection
        let top = CaptureHierarchy.initialExpansion
        precondition(top.isEmpty, "Every fresh disclosure starts collapsed, including VS Code and nested rows")
        let all = CaptureHierarchy.disclosureIDs(model.categories.map(\.id) + ["macos-settings"], scope: .ordinary)
            .union(DeveloperSelectionGroup.disclosureIDs(model.categories.map(\.id)))
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }))
        precondition(CaptureReviewPresentation.attention(model.categories(in: .advanced), model: model) == nil)
        precondition(CaptureSummaryPresentation.review(categories: model.categories, domainCount: model.selectedDomainCount,
            itemCount: model.selectedItemCount, selection: model.selection).attentionCount == 0)
        for dark in [false, true] {
            try render(model, runtime, state: "2d-default", tree: top, dark: dark)
            try render(model, runtime, state: "2d-expanded", tree: all, dark: dark)
            try render(model, runtime, state: "2d-macos-labels", tree: Set(CaptureMacOSSettingsGroup.domainIDs + ["macos-settings"]), dark: dark)
            try render(model, runtime, state: "2d-macos-labels-bottom", scrollToBottom: true, tree: Set(CaptureMacOSSettingsGroup.domainIDs + ["macos-settings"]), dark: dark)
            try render(model, runtime, state: "2d-developer-rows", scrollToBottom: true, tree: Set(DeveloperSelectionGroup.allCases.map(\.id)), dark: dark)
            try render(model, runtime, state: "2d-application-extras",
                tree: [CaptureHierarchy.Group.vscode.section.id, CaptureHierarchy.Group.vscode.id], dark: dark)
            try render(model, runtime, state: "2d-long-extensions", scrollToBottom: true,
                tree: [CaptureHierarchy.Group.vscode.section.id, CaptureHierarchy.Group.vscode.id, "vscode-extensions"], dark: dark)
            try render(model, runtime, state: "2d-advanced-unselected", scrollToBottom: true, tree: all, dark: dark)
        }
        precondition(model.selection == beforeExpansion)
        try await accordionNativeChecks(model: model, runtime: runtime, core: core)
        model.selectItem("vscode-workspaces", item: "team.code-workspace", included: true)
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }) && model.selectedItems["workspace-folders"] == nil)
        model.selectItem("workspace-folders", item: "Projects", included: true)
        model.selectItem("git-repositories", item: "project-alpha", included: true)
        for dark in [false, true] { try render(model, runtime, state: "2d-folder-requirements", scrollToBottom: true, tree: all, dark: dark) }
        model.selectCategory("vscode-workspaces", included: false)
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }) && model.selectedItems["workspace-folders"] == ["Projects"])
        model.selectCategory("workspace-folders", included: false)
        precondition(CaptureReviewRow.project(model.categories).contains(where: { $0.id == "workspace-folders" }))
        let git = inventory.firstIndex { $0["domain"] as? String == "git-repositories" }!
        inventory[git] = row("git-repositories", mode: "items", status: "observation_error", reason: "observation_failed")
        try JSONSerialization.data(withJSONObject: inventory).write(to: path)
        model.scan(); await model.waitForCompletion()
        precondition(model.selection == defaults && CaptureReviewPresentation.attention(model.categories(in: .advanced), model: model) == "Scan Incomplete")
        try render(model, runtime, state: "2d-scan-incomplete", scrollToBottom: true, tree: top, dark: true)
        guard !CommandLine.arguments.contains("--no-renders") else {
            print("PASS: Capture group selection, explicit folders, neutral optional limitations and retained scan-integrity failures")
            return
        }
        // All real category headers render the same warning status; measuring its
        // orange pixels exercises the actual production rows, not a layout formula.
        inventory = WorkspacePresentationTaxonomy.Group.allCases.flatMap(\.domains).map {
            row($0, mode: items[$0] == nil ? "category" : "items", items: items[$0] ?? [], reason: "source_partial")
        }
        try JSONSerialization.data(withJSONObject: inventory).write(to: path)
        model.scan(); await model.waitForCompletion(); model.toggleAll(in: .advanced)
        // Global developer selection intentionally excludes SSH profiles. Select this
        // fixture explicitly so every measured row actually has a warning.
        model.selectCategory("ssh-configuration", included: true)
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for width: CGFloat in [729, 1329] { // 1000/1600pt window minus the 215pt sidebar and content margins.
                var origins: [Int] = []
                for category in model.categories {
                    let inset = CaptureHierarchy.group(for: category.id) == .vscode ? 2 * CaptureChildRowGrid.leadingInset : CaptureChildRowGrid.leadingInset
                    let view = CaptureCategorySelectionView(model: model, category: category, expansion: .constant(false),
                        displayTitle: category.id == "git-repositories" ? "A deliberately long Git Repositories / Worktrees category label" : CaptureHierarchy.title(category.id, fallback: category.title), leadingInset: inset)
                    origins.append(captureStatusOrigin(view, width: width))
                }
                for child in model.macOSSettings.children {
                    origins.append(captureStatusOrigin(CaptureSettingsSubcategoryView(model: model, category: child, expansion: .constant(false))
                        .padding(.leading, 16 + CaptureChildRowGrid.leadingInset).padding(.trailing, 16), width: width))
                }
                try capturePolishGeometryChecks(model: model, width: width, dark: dark)
                precondition(origins.max()! - origins.min()! <= 2, "Capture status columns must align at every depth: \(origins)")
                print("PASS: Capture status origins \(origins.min()!)…\(origins.max()!) at \(Int(width))pt, \(dark ? "Dark" : "Light")")
            }
        }
        let selection = model.selection
        var open = false
        let host = NSHostingView(rootView: CaptureGroupHeader(title: "Applications & Tools", summary: "All Selected",
            expanded: Binding(get: { open }, set: { open = $0 })).frame(width: 729, height: 60))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 729, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let click = host.convert(NSPoint(x: 110, y: host.bounds.midY), to: nil)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: click, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        precondition(open && model.selection == selection, "Clicking the Applications title must disclose without changing selection")
        window.close()
        print("PASS: Capture unified accordion, title disclosure, direct Advanced folders, selected/scan warning distinction, exact trailing columns at minimum/wide widths, Light/Dark native fixtures")
    }

    @MainActor final class AccordionExpansion: ObservableObject {
        @Published var ids = Set<String>()
    }
    @MainActor static func captureDisclosureChecks(model: CaptureModel, runtime: CoreRuntime, core: URL) async throws {
        // Only injected inventory/prepare responses. Never Execute or read real identities.
        let rows = [row("homebrew-packages", mode: "items", items: (0..<24).map { "fixture-package-\($0)" }),
                    row("macos-finder", mode: "category"), row("vscode-extensions", mode: "items", items: ["fixture.extension"]),
                    row("vscode-settings", mode: "category"), row("git-configuration", mode: "items", items: (0..<12).map { "Fixture setting \($0)" }),
                    row("ssh-configuration", mode: "category")]
        try JSONSerialization.data(withJSONObject: rows).write(to: core.appendingPathComponent("inventory.json"))
        let identities: [Object] = (0..<2).map { index -> Object in
            let id = String(repeating: index == 0 ? "a" : "b", count: 64)
            let name = index == 0 ? "fixture_key" : "fixture_" + String(repeating: "W", count: 72)
            let fingerprint = "SHA256:" + Data(repeating: UInt8(index + 1), count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
            return ["item_id": id, "label": name,
             "key_type": "ssh-ed25519", "validation": "candidate_requires_pair_validation",
             "fingerprint": fingerprint]
        }
        try JSONSerialization.data(withJSONObject: ["status": "present", "items": identities]).write(to: core.appendingPathComponent("secure-inventory.json"))
        model.scan(); await model.waitForCompletion()
        precondition(model.state == .review && model.selectedSecureIdentities.isEmpty)
        _ = NSApplication.shared
        var windows: [NSWindow] = []
        defer { windows.forEach { $0.close() } }
        let output = DesktopTestArtifacts.directory.appendingPathComponent("Stage16HCaptureHeaders")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        struct LiveCapture: View {
            @ObservedObject var expansion: AccordionExpansion
            let model: CaptureModel
            let runtime: CoreRuntime
            var body: some View {
                VStack(spacing: 0) {
                    WorkflowContentViewport(pinned: true) {
                        CaptureView(model: model, runtime: runtime, showsActions: false, categoryTreeExpansion: $expansion.ids,
                            experiencedVisibility: .constant(true))
                            .padding(16)
                    }
                    Divider()
                    CaptureActionsView(model: model, runtime: runtime).modifier(WorkspaceFooterPadding())
                        .background(GeometryReader { Color.clear.preference(key: AccordionFrames.self, value: ["footer": $0.frame(in: .named("capture"))]) })
                }.coordinateSpace(name: "capture")
            }
        }
        func descendants<T: NSView>(_ view: NSView, _: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, T.self) }
        }
        func exercise(width: CGFloat, dark: Bool, phase: String, expectedOrdinary: Bool = true, expectedAdvanced: Bool = true, expectedSecure: Bool = true) async throws {
            let expansion = AccordionExpansion()
            var frames: [String: CGRect] = [:]
            let host = NSHostingView(rootView: LiveCapture(expansion: expansion, model: model, runtime: runtime)
                .onPreferenceChange(AccordionFrames.self) { frames = $0 }
                .frame(width: width, height: 740).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 740), styleMask: [.titled], backing: .buffered, defer: false)
            windows.append(window); window.isReleasedWhenClosed = false; window.contentView = host
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); window.makeKeyAndOrderFront(nil)
            func settle() async {
                try? await Task.sleep(for: .milliseconds(60)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            }
            await settle()
            let scrolls = descendants(host, NSScrollView.self)
            precondition(scrolls.count == 1, "Capture must have one content viewport")
            let scroll = scrolls[0], document = scroll.documentView!
            // Measure the existing header component, then click its actual native
            // control in the document. No test replacement for disclosure actions.
            let headerProbe = NSHostingView(rootView: HStack(alignment: .firstTextBaseline, spacing: 12) {
                WorkspaceSectionHeader(title: "For Experienced Users")
                CaptureExpandButton(ids: ["fixture"], title: "Fixture", expanded: .constant([])).padding(.trailing, 42)
            }.frame(width: width - 32))
            let headerHeight = headerProbe.fittingSize.height
            var expertY = headerHeight / 2
            let ordinaryY = headerHeight / 2
            func scrollTo(_ y: CGFloat) async {
                let limit = max(0, document.frame.height - scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y), limit)))
                scroll.reflectScrolledClipView(scroll.contentView); await settle()
            }
            func click(x: CGFloat, y: CGFloat) async {
                await scrollTo(y - scroll.contentView.bounds.height / 2)
                let point = document.convert(NSPoint(x: x, y: y), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
                }
                await settle()
            }
            func ordinaryAction() async {
                let height = document.frame.height
                await click(x: document.bounds.width - 75, y: ordinaryY)
                expertY += document.frame.height - height
            }
            func experiencedAction() async { await click(x: document.bounds.width - 75, y: expertY) }
            func snapshot(_ suffix: String) throws {
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("\(phase)-\(Int(width))-\(dark ? "dark" : "light")-\(suffix).png"))
            }
            try snapshot("collapsed")
            let selected = model.selection, domainCount = model.selectedDomainCount, itemCount = model.selectedItemCount
            let prepared = model.preparation?.preparedCaptureID, operation = model.operationID
            let requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            let sourceIDs: [String]
            if let preparation = model.preparation, let selection = preparation.publicationSelection {
                let tasks = CaptureTaskPresentation(categories: preparation.inventory.map { CaptureCategory(row: $0) }, selection: selection,
                    phase: .confirmation, secureIdentities: preparation.secureIdentities.items)
                sourceIDs = tasks.domains.map(\.id) + CaptureSettingsPresentation.children(tasks.domains).map(\.id)
                precondition(tasks.domains.contains { $0.id == CaptureHierarchy.secureTransferID } == expectedSecure)
                precondition(tasks.domains.contains { CaptureHierarchy.group(for: $0.id) == .advanced } == expectedAdvanced)
                precondition(tasks.domains.allSatisfy { $0.items.allSatisfy { $0.state == .planned } })
                if expectedSecure {
                    precondition(tasks.domains.first { $0.id == CaptureHierarchy.secureTransferID }!.items.contains { $0.item.title == "fixture_key" })
                }
            } else { sourceIDs = model.categories.map(\.id) + [CaptureHierarchy.secureTransferID] }
            let leaves = model.state == .review ? model.categories.filter { !CaptureCategorySelectionView.hasDisclosure($0) }.map(\.id) : []
            let ordinary = CaptureHierarchy.disclosureIDs(sourceIDs, scope: .ordinary).subtracting(leaves)
            let experienced = (model.state == .review ? DeveloperSelectionGroup.disclosureIDs(sourceIDs)
                : CaptureHierarchy.disclosureIDs(sourceIDs, scope: .advanced)).subtracting(leaves)
            if expectedOrdinary {
                let count = Set(sourceIDs.filter { CaptureSelectionScope.ordinary.contains($0) || $0 == "macos-settings" }.map { CaptureHierarchy.group(for: $0) }).count
                expertY += headerHeight + 24 + CGFloat(count) * 48 + CGFloat(max(0, count - 1)) / window.backingScaleFactor
            }
            if expectedOrdinary {
                await ordinaryAction()
                precondition(expansion.ids == ordinary, "Ordinary native action must open only its tree: \(expansion.ids)")
                // A category chevron changes only its own ID; the mixed scope reopens all.
                let height = document.frame.height
                await click(x: 22, y: ordinaryY + headerHeight / 2 + 12 + 24)
                expertY += document.frame.height - height
                precondition(expansion.ids == ordinary.subtracting([CaptureHierarchy.sectionID(.applicationsTools)]))
                await ordinaryAction(); precondition(expansion.ids == ordinary)
                await ordinaryAction(); precondition(expansion.ids.isEmpty)
            }
            if !experienced.isEmpty {
                await experiencedAction()
                precondition(expansion.ids == experienced, "Experienced native action must include Secure Transfer: \(expansion.ids)")
                let firstGroup = DeveloperSelectionGroup.git.id
                let advancedControl = descendants(host, NSButton.self).first { $0.accessibilityLabel() == (model.state == .review ? "Select Git" : "Select Advanced") }
                let groupY = advancedControl.map { $0.convert($0.bounds, to: document).midY }
                    ?? (expertY + headerHeight / 2 + 12 + 24)
                if expectedAdvanced {
                    await click(x: 22, y: groupY)
                    precondition(expansion.ids == experienced.subtracting([firstGroup]))
                }
                if expectedSecure {
                    await click(x: 22, y: groupY + (expectedAdvanced ? 48 + 1 / window.backingScaleFactor : 0))
                    precondition(!expansion.ids.contains(CaptureHierarchy.sshID) && expansion.ids.contains(CaptureHierarchy.secureTransferID),
                                 "Collapsing SSH preserves its child disclosure state")
                    precondition(!expectedAdvanced || !expansion.ids.contains(firstGroup))
                }
                await experiencedAction(); precondition(expansion.ids == experienced)
                if expectedOrdinary {
                    await ordinaryAction(); precondition(expansion.ids == ordinary.union(experienced))
                    await experiencedAction(); precondition(expansion.ids == ordinary)
                    await experiencedAction(); precondition(expansion.ids == ordinary.union(experienced))
                    await ordinaryAction(); precondition(expansion.ids == experienced)
                }
                await experiencedAction(); precondition(expansion.ids.isEmpty)
            }
            if expectedAdvanced && expectedSecure && model.state == .review {
                let boxes = descendants(host, NSButton.self)
                precondition(boxes.contains { $0.accessibilityLabel() == "Select Git" }
                             && boxes.contains { $0.accessibilityLabel() == "Select SSH" }
                             && !boxes.contains { $0.accessibilityLabel() == "Select SSH Keys" },
                             "Collapsed developer groups retain masters and hide their category controls")
            }
            if expectedOrdinary { await ordinaryAction() }
            if !experienced.isEmpty { await experiencedAction() }
            let footerBefore = frames["footer"]!
            await scrollTo(document.frame.height)
            if expectedOrdinary {
                precondition(abs(scroll.contentView.bounds.minY - max(0, document.frame.height - scroll.contentView.bounds.height)) < 1,
                             "Expanded content is reachable; compact selections need no scrolling")
                // Reaching and clicking the ordinary header after scrolling proves
                // it belongs to the document, not a pinned overlay outside the list.
                await ordinaryAction(); precondition(expansion.ids == experienced)
                await ordinaryAction(); precondition(expansion.ids == ordinary.union(experienced))
                await scrollTo(document.frame.height)
            }
            precondition(frames["footer"] == footerBefore, "Bottom action bar remains fixed")
            let viewport = scroll.convert(scroll.bounds, to: host)
            precondition(viewport.maxY <= footerBefore.minY + 1 && viewport.maxX <= host.bounds.maxX + 1)
            precondition(document.frame.width <= scroll.contentView.bounds.width + 1, "No horizontal clipping")
            if model.state == .confirmation {
                precondition(!descendants(host, NSButton.self).contains { $0.target is NativeSelectionCheckbox.Coordinator })
            }
            precondition(model.selection == selected && model.selectedDomainCount == domainCount && model.selectedItemCount == itemCount)
            precondition(model.preparation?.preparedCaptureID == prepared && model.operationID == operation && !runtime.isActive && runtime.secureChallenge == nil)
            let currentRequests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
            precondition(currentRequests == requests, "Disclosure must never call Core")
            try snapshot("expanded-bottom")
            window.orderOut(nil)
            print("PASS: \(phase) native controls, nested/mixed scopes, selection/preparation unchanged, scrolling and fixed footer at \(Int(width))pt \(dark ? "Dark" : "Light")")
        }
        for (width, dark): (CGFloat, Bool) in [(580, false), (1040, false), (580, true), (1040, true)] {
            try await exercise(width: width, dark: dark, phase: "review")
        }
        model.toggleAll(in: .advanced)
        model.selectAllSecureIdentities(included: true)
        model.prepare(destination: core.appendingPathComponent("disclosure.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation)
        for (width, dark): (CGFloat, Bool) in [(580, false), (1040, false), (580, true), (1040, true)] {
            try await exercise(width: width, dark: dark, phase: "confirmation")
        }
        model.editSelection()
        for category in model.categories { model.selectCategory(category.id, included: false) }
        precondition(model.canCreate && model.selectedDomainCount == 0 && model.selectedItemCount == 0)
        model.prepare(destination: core.appendingPathComponent("secure-only-disclosure.mbt")); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.summary.selectedDomains == 0)
        try await exercise(width: 580, dark: false, phase: "secure-only", expectedOrdinary: false, expectedAdvanced: false)
        model.editSelection(); model.selectAllSecureIdentities(included: false); model.selectCategory("homebrew-packages", included: true)
        model.prepare(destination: core.appendingPathComponent("ordinary-only-disclosure.mbt")); await model.waitForCompletion()
        try await exercise(width: 580, dark: false, phase: "ordinary-only", expectedAdvanced: false, expectedSecure: false)
    }
    private struct AccordionFrames: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
    }
    @MainActor static func accordionNativeChecks(model: CaptureModel, runtime: CoreRuntime, core: URL) async throws {
        guard !CommandLine.arguments.contains("--no-renders") else { return }
        let expansion = AccordionExpansion()
        let binding = Binding(get: { expansion.ids }, set: { expansion.ids = $0 })
        func boxes(_ view: NSView) -> [NSButton] {
            if let button = view as? NSButton, button.target is NativeSelectionCheckbox.Coordinator { return [button] }
            return view.subviews.flatMap(boxes)
        }
        func categories(_ view: NSView) -> [NSButton] {
            let titles = Set(model.categories.filter(\.selectable).map { "Select " + $0.title })
            return boxes(view).filter { titles.contains($0.accessibilityLabel() ?? "") }
        }
        func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
        func flush(_ host: NSView) {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        }
        struct LiveCapture: View {
            @ObservedObject var expansion: AccordionExpansion
            let model: CaptureModel
            let runtime: CoreRuntime
            var body: some View {
                CaptureView(model: model, runtime: runtime, showsActions: false, categoryTreeExpansion: $expansion.ids, experiencedVisibility: .constant(true))
            }
        }
        for size in [CGSize(width: 1000, height: 700), CGSize(width: 1600, height: 1050)] {
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                expansion.ids = []
                var frames: [String: CGRect] = [:]
                let content = HStack(spacing: 0) {
                    Color(nsColor: .controlBackgroundColor).frame(width: 215) // Reserved native sidebar width.
                    VStack(spacing: 0) {
                        WorkflowContentViewport(pinned: true) {
                            VStack(alignment: .leading, spacing: 20) {
                                WorkspaceHeader(title: ProductTask.capture.title, subtitle: ProductTask.capture.subtitle, symbol: ProductTask.capture.symbol)
                                    .background(GeometryReader { Color.clear.preference(key: AccordionFrames.self, value: ["header": $0.frame(in: .named("capture"))]) })
                                LiveCapture(expansion: expansion, model: model, runtime: runtime)
                            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Divider()
                        CaptureActionsView(model: model, runtime: runtime).modifier(WorkspaceFooterPadding())
                            .background(GeometryReader { Color.clear.preference(key: AccordionFrames.self, value: ["footer": $0.frame(in: .named("capture"))]) })
                    }
                }.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).coordinateSpace(name: "capture")
                    .onPreferenceChange(AccordionFrames.self) { frames = $0 }
                let host = NSHostingView(rootView: content)
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil); flush(host)
                precondition(categories(host).isEmpty, "Fresh groups show only aggregate checkboxes; categories remain collapsed")
                let selected = model.selection, requests = try Data(contentsOf: core.appendingPathComponent("requests.jsonl"))
                expansion.ids.insert(CaptureHierarchy.sectionID(.macOSSettings)); flush(host)
                precondition(categories(host).count == 6, "macOS has exactly six independent native category checkboxes")
                let finder = boxes(host).first { $0.accessibilityLabel() == "Select Finder" }!
                finder.performClick(nil); flush(host)
                precondition(model.macOSSettings.state == .mixed && model.macOSSettings.children.filter { model.selectionState($0) == .all }.count == 5)
                boxes(host).first { $0.accessibilityLabel() == "Select Finder" }!.performClick(nil); flush(host)
                precondition(model.selection == selected)
                expansion.ids.formUnion(CaptureMacOSSettingsGroup.domainIDs); flush(host)
                precondition(categories(host).count == 6, "Expanded compact preference labels add no per-setting checkbox")
                expansion.ids.insert(DeveloperSelectionGroup.workspace.id); flush(host)
                precondition(boxes(host).contains { $0.accessibilityLabel() == "Select Workspace Folders" }, "Folders are directly accessible after opening Workspace alone")
                precondition(!boxes(host).contains { ($0.accessibilityLabel() ?? "").contains("Secure Transfer") }, "Secure Transfer has no enabled checkbox")
                expansion.ids.remove(DeveloperSelectionGroup.workspace.id); flush(host)
                expansion.ids.insert(CaptureHierarchy.sectionID(.applicationsTools)); flush(host)
                precondition(categories(host).count == 9, "Opening Applications preserves the independent macOS disclosure")
                expansion.ids.insert(CaptureHierarchy.sectionID(.vscode)); flush(host)
                precondition(categories(host).count == 9, "VS Code remains independently collapsed")
                expansion.ids.insert(CaptureHierarchy.Group.vscode.id); flush(host)
                precondition(categories(host).count == 11, "VS Code adds only its two real Core selectors")
                expansion.ids = CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .ordinary)
                    .union(DeveloperSelectionGroup.disclosureIDs(model.categories.map(\.id))); flush(host)
                precondition(boxes(host).contains { $0.accessibilityLabel() == "Select Workspace Folders" }, "Folder-only Capture has a reachable selector with no descriptor selection")
                precondition(model.selection == selected && (try! Data(contentsOf: core.appendingPathComponent("requests.jsonl"))) == requests)
                let scroll = scrolls(host)
                precondition(scroll.count == 1 && scroll[0].contentView.bounds.height > 100)
                precondition(scroll[0].documentView!.frame.width <= scroll[0].contentView.bounds.width + 1 && !scroll[0].hasHorizontalScroller)
                let fixed = frames
                let bottom = max(0, scroll[0].documentView!.frame.height - scroll[0].contentView.bounds.height)
                scroll[0].contentView.scroll(to: CGPoint(x: 0, y: bottom)); scroll[0].reflectScrolledClipView(scroll[0].contentView); flush(host)
                precondition(frames == fixed && fixed.count == 2 && fixed["footer"]!.maxY <= size.height + 1)
                precondition(abs(scroll[0].contentView.bounds.minY - bottom) < 2)
                // A fresh Scan resets the actual mounted view's disclosure binding.
                model.scan(); await model.waitForCompletion(); flush(host)
                precondition(expansion.ids.isEmpty && categories(host).isEmpty && model.selection == selected)
                // Real read-only Capture rendering never exposes draft checkboxes.
                expansion.ids = CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .ordinary)
                model.toggleAll(in: .advanced)
                let preparedSelection = model.selection
                expansion.ids = CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .ordinary)
                    .union(CaptureHierarchy.disclosureIDs(model.categories.map(\.id), scope: .advanced))
                model.prepare(destination: core.appendingPathComponent("accordion.mbt")); await model.waitForCompletion(); flush(host)
                precondition(model.state == .confirmation && boxes(host).isEmpty && model.preparation?.selection == preparedSelection)
                let confirmationScroll = scrolls(host)
                precondition(confirmationScroll.count == 1 && !confirmationScroll[0].hasHorizontalScroller)
                precondition(confirmationScroll[0].documentView!.frame.width <= confirmationScroll[0].contentView.bounds.width + 1)
                let confirmedFrames = frames
                let last = max(0, confirmationScroll[0].documentView!.frame.height - confirmationScroll[0].contentView.bounds.height)
                confirmationScroll[0].contentView.scroll(to: CGPoint(x: 0, y: last)); confirmationScroll[0].reflectScrolledClipView(confirmationScroll[0].contentView); flush(host)
                precondition(abs(confirmationScroll[0].contentView.bounds.minY - last) < 2 && frames == confirmedFrames)
                confirmationScroll[0].contentView.scroll(to: .zero); confirmationScroll[0].reflectScrolledClipView(confirmationScroll[0].contentView); flush(host)
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("CaptureClosure-confirmation-\(Int(size.width))-\(dark ? "dark" : "light").png"))
                let preparedScope = model.preparation!
                let tasks = CaptureTaskPresentation(categories: preparedScope.inventory.map { CaptureCategory(row: $0) },
                    selection: preparedScope.publicationSelection!, phase: .confirmation)
                let sheet = TaskDomainList(domains: tasks.domains, stateTitles: [.planned: "Ready to Save"], compactReadyItems: true,
                    title: "Included in this capture", captureHierarchy: true, settingsCategories: CaptureSettingsPresentation.children(tasks.domains),
                    settingLabels: CaptureSettingsPresentation.labels(preparedScope.inventory), expansion: .constant(expansion.ids))
                    .padding(28).frame(width: size.width - 215).background(Color(nsColor: .windowBackgroundColor))
                let sheetBitmap = NSBitmapImageRep(cgImage: ImageRenderer(content: sheet).cgImage!)
                try sheetBitmap.representation(using: .png, properties: [:])!.write(to: DesktopTestArtifacts.directory.appendingPathComponent("CaptureClosure-confirmation-sheet-\(Int(size.width))-\(dark ? "dark" : "light").png"))
                let prepared = model.preparation!.preparedCaptureID
                binding.wrappedValue = CaptureHierarchy.toggled(expansion.ids, ids: expansion.ids); flush(host)
                precondition(model.preparation?.preparedCaptureID == prepared && model.selection == preparedSelection)
                model.editSelection(); flush(host)
                precondition(model.state == .review && model.selection == preparedSelection)
                model.scan(); await model.waitForCompletion(); flush(host)
                precondition(model.selection == selected)
                window.close()
                print("PASS: live Capture accordion \(Int(size.width))x\(Int(size.height)) \(dark ? "Dark" : "Light"): six native macOS selectors, independent disclosures, one scroll viewport, fixed footer, fresh Scan reset, read-only preparation")
            }
        }
    }

    @MainActor static func capturePolishGeometryChecks(model: CaptureModel, width: CGFloat, dark: Bool) throws {
        func bitmap<V: View>(_ view: V) -> NSBitmapImageRep {
            let image = ImageRenderer(content: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor))).cgImage!
            return NSBitmapImageRep(cgImage: image)
        }
        func bounds(_ image: NSBitmapImageRep, from: Int, to: Int, blue: Bool, orange: Bool = false) -> CGRect? {
            let background = image.colorAt(x: 0, y: 0)!.usingColorSpace(.sRGB)!
            var xs: [Int] = [], ys: [Int] = []
            for x in from..<to {
                for y in 0..<image.pixelsHigh {
                    guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
                    let matches = orange ? c.redComponent > 0.5 && c.redComponent > c.greenComponent * 1.15 && c.redComponent > c.blueComponent * 1.4 : blue ? c.blueComponent > 0.4 && c.blueComponent > c.redComponent * 1.4 && c.blueComponent > c.greenComponent * 1.1
                        : abs(c.redComponent - background.redComponent) > 0.15
                    if matches { xs.append(x); ys.append(y) }
                }
            }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        let sibling = bitmap(CaptureCategorySelectionView(model: model,
            category: CaptureCategory(row: .init(domain: "ssh-configuration", status: "unavailable", reason: nil,
                selectionMode: "category", items: [], includedSettings: nil)), expansion: .constant(false),
            displayTitle: "Configuration", leadingInset: CaptureChildRowGrid.leadingInset))
        let secure = bitmap(CaptureSecureTransferView(expansion: .constant(false)))
        // Restrict the pixel sample to the icon column: subpixel antialiasing on
        // normal text can also contain warm pixels, especially in Dark Mode.
        let iconEnd = Int(16 + CaptureChildRowGrid.leadingInset + CaptureReviewPresentation.hierarchyStep + 28 + 12 + TaskRowLayout.iconWidth)
        let siblingIcon = bounds(sibling, from: 0, to: iconEnd, blue: false, orange: true)!
        let secureIcon = bounds(secure, from: 0, to: iconEnd, blue: false, orange: true)!
        precondition(abs(siblingIcon.midX - secureIcon.midX) <= 2 && abs(siblingIcon.midY - secureIcon.midY) <= 2,
            "Secure Transfer's icon must share the nested child column and baseline: \(siblingIcon), \(secureIcon)")
        precondition(sibling.pixelsHigh == 48 && secure.pixelsHigh == sibling.pixelsHigh)
        let textStart = Int(width - 16 - 26 - TaskRowLayout.statusWidth + CaptureStatusText.textInset) - 2
        let textEnd = Int(width - 16 - 26)
        let siblingStatus = bounds(sibling, from: textStart, to: textEnd, blue: false)!
        let secureStatus = bounds(secure, from: textStart, to: textEnd, blue: false)!
        precondition(abs(siblingStatus.minX - secureStatus.minX) <= 1 && abs(siblingStatus.minY - secureStatus.minY) <= 1
            && abs(siblingStatus.width - secureStatus.width) <= 1 && abs(siblingStatus.height - secureStatus.height) <= 1,
            "Secure Transfer's Unavailable label must share the exact child status rail: \(siblingStatus), \(secureStatus)")
        for group in CaptureHierarchy.ordinaryGroups {
            let header = bitmap(CaptureGroupHeader(title: CaptureHierarchy.sectionTitle(group), summary: "Not Selected",
                symbol: CaptureHierarchy.symbol(group), expanded: .constant(false)))
            precondition(bounds(header, from: 0, to: Int(width / 2), blue: true) != nil)
        }
        for group in DeveloperSelectionGroup.allCases {
            let header = bitmap(CaptureGroupHeader(title: group.title, symbol: group.symbol,
                tint: DeveloperSelectionGroup.accent(dark ? .dark : .light), expanded: .constant(false)))
            precondition(bounds(header, from: 0, to: Int(width / 2), blue: false, orange: true) != nil)
        }
        let vscode = bitmap(CaptureGroupHeader(title: "VS Code", summary: "All Selected", symbol: "curlybraces", nested: true, expanded: .constant(false)))
        precondition(bounds(vscode, from: 0, to: Int(width / 2), blue: true) != nil)
        print("PASS: ordinary/VS Code blue icons, developer orange icons, SSH Keys 48pt row and exact sibling icon/status rails at \(Int(width))pt \(dark ? "Dark" : "Light")")
    }

    @MainActor static func captureStatusOrigin<V: View>(_ view: V, width: CGFloat) -> Int {
        let renderer = ImageRenderer(content: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)))
        guard let cg = renderer.cgImage else { preconditionFailure("Capture status row render unavailable") }
        let bitmap = NSBitmapImageRep(cgImage: cg)
        // Native selection controls may use the user's accent color too; inspect
        // only the trailing half, where the production status column lives.
        for x in (bitmap.pixelsWide / 2)..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else { continue }
                if color.redComponent > 0.5 && color.greenComponent > 0.15 && color.redComponent > color.greenComponent * 1.1 && color.blueComponent < 0.3 { return x }
            }
        }
        preconditionFailure("Expected selected requirement warning in Capture status column")
    }

    @MainActor static func workspacePrepare(root: URL, repository: URL, core: URL, home: URL, bin: URL, python: URL) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        defer { print(String(format: "TIMING: CaptureTests.workspacePrepare %.3f s", ProcessInfo.processInfo.systemUptime - started)) }
        try focusDiscovery(core, workspace: true)
        let setup = root.appendingPathComponent("workspace-fixture.py")
        try write("""
        import sys
        from pathlib import Path
        sys.path.insert(0, sys.argv[1])
        from workspace_fixture import repository, linked
        home = Path(sys.argv[2])
        if sys.argv[3] == 'initial':
            base, oid = repository(home, 'Projects/base')
            linked(base, home / 'Projects/feature', oid)
            repository(home, 'Projects/ordinary')
        else:
            repository(home, 'standalone')
            repository(home, 'standalone/nested')
        """, setup)
        func fixtures(_ mode: String) throws {
            let process = Process(); process.executableURL = python
            process.arguments = ["-B", setup.path, repository.appendingPathComponent("scripts").path, home.path, mode]
            try process.run(); process.waitUntilExit(); precondition(process.terminationStatus == 0)
        }
        try fixtures("initial")
        try write("#!/bin/bash\necho 26.7.1\n", bin.appendingPathComponent("sw_vers"), executable: true)
        let before = try snapshot(home)
        let runtime = CoreRuntime(operationLogs: OperationLogStore(directory: root.appendingPathComponent("workspace-logs")))
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin])
        let model = CaptureModel(runtime: runtime, location: location)
        let destination = root.appendingPathComponent("workspace-confirmation.mbt")
        func prepare() async {
            model.prepare(destination: destination); await model.waitForCompletion()
            precondition(!model.savingAttempted && model.publication == nil)
            precondition(!FileManager.default.fileExists(atPath: destination.path))
            precondition(runtime.operation == .capturePrepare)
        }
        func scanWithExplicitAdvancedSelection() async {
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review)
            let ordinaryAvailable = model.categories(in: .ordinary).contains(where: \.selectable)
            precondition(model.bulkState == (ordinaryAvailable ? .all : .none))
            precondition(model.bulkState(in: .advanced) == .none)
            // This dependency/role fixture deliberately includes the eligible
            // Advanced baseline before narrowing folders and repositories.
            model.toggleAll(in: .advanced)
            precondition(model.bulkState(in: .advanced) == .all)
        }
        await scanWithExplicitAdvancedSelection()
        let git = model.categories.first { $0.id == "git-repositories" }!
        precondition(git.row.items.count == 3)
        let base = git.row.items.first { $0.label == "base" }!.itemID
        let ordinary = git.row.items.first { $0.label == "ordinary" }!.itemID
        await prepare(); precondition(model.state == .confirmation)
        precondition(model.preparation?.selection?.categories.contains("git-repositories") == true)
        model.editSelection(); model.selectItem(git.id, item: ordinary, included: false)
        await prepare(); precondition(model.state == .confirmation)
        precondition(model.preparation?.selection?.items[git.id]?.count == 2)
        model.editSelection(); model.selectItem(git.id, item: base, included: false)
        let conflictingSelection = model.selection
        await prepare()
        precondition(model.state == .failed && model.failure?.technicalReason == "workspace_dependency_missing")
        precondition(model.failure?.message.contains("base or parent") == true && model.canReviewSelection)
        precondition(model.selection == conflictingSelection)
        model.editSelection(); precondition(model.state == .review && model.failure == nil)
        model.selectCategory(git.id, included: false)
        await prepare(); precondition(model.state == .confirmation)
        precondition(model.preparation?.selection?.categories.contains(git.id) == false && model.preparation?.selection?.items[git.id] == nil)
        let after = try snapshot(home)
        precondition(after == before)
        try fixtures("overlap")
        let beforeOverlap = try snapshot(home)
        for (folders, repositories) in [(true, true), (true, false), (false, true), (false, false)] {
            await scanWithExplicitAdvancedSelection()
            precondition(model.categories.first { $0.id == git.id }?.row.items.count == 5)
            model.selectCategory("workspace-folders", included: folders)
            model.selectCategory(git.id, included: repositories)
            let requested = model.selection
            let target = root.appendingPathComponent("role-\(folders)-\(repositories).mbt")
            model.prepare(destination: target); await model.waitForCompletion()
            precondition(model.state == .confirmation && model.preparation?.selection == requested)
            precondition(!model.savingAttempted && !FileManager.default.fileExists(atPath: target.path))
            model.create(); await model.waitForCompletion()
            precondition(model.state == .result && model.publicationEvidence == .occurred)
            precondition(FileManager.default.fileExists(atPath: target.path))
            runtime.start(CoreRequest(.bundleInspect(path: target.path)), location: location)
            await runtime.waitForCompletion()
            precondition(runtime.state == .completed)
            let counts = runtime.latestResult?.data?["selected_item_counts"]?.object
            precondition(counts?["workspace-folders"] == .integer(folders ? 2 : 0))
            precondition(counts?[git.id] == .integer(repositories ? 5 : 0))
            print("PASS: Workspace/Git roles folders=\(folders), git=\(repositories): Scan → Review → Destination → Prepare → Confirmation → publication → bundle_inspect")
        }
        let afterOverlap = try snapshot(home)
        precondition(afterOverlap == beforeOverlap)
        print("PASS: Workspace/Git role matrix, ordinary/linked/nested checkouts and explicit dependencies; fixture HOME unchanged")
    }

    @MainActor static func overlapCore(root: URL, core: URL, home: URL, bin: URL, python: URL) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        defer { print(String(format: "TIMING: CaptureTests.overlapCore %.3f s", ProcessInfo.processInfo.systemUptime - started)) }
        try focusDiscovery(core, workspace: false)
        // A macOS HOME already has Library. Establish it before Discovery so the
        // first catalog cache write does not change the observed top-level folders.
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library"), withIntermediateDirectories: true)
        let app = home.appendingPathComponent("Applications/Fixture.app/Contents")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "org.example.Fixture", "CFBundleExecutable": "Fixture"],
            format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        try write("#!/bin/sh\n", app.appendingPathComponent("MacOS/Fixture"), executable: true)
        let metadata: Object = ["casks": [
            ["token": "fixture-cask", "installed": "1.0", "tap": "homebrew/cask", "version": "1.0",
             "disabled": false, "sha256": String(repeating: "a", count: 64),
             "url": "https://example.org/fixture.dmg",
             "artifacts": [["app": ["Fixture.app"], "target": app.deletingLastPathComponent().path]]] as Object]]
        let metadataPath = bin.appendingPathComponent("cask.json")
        try JSONSerialization.data(withJSONObject: metadata).write(to: metadataPath)
        try write("""
        #!/bin/bash
        case "$*" in
          'list --formula'|'list --formula --full-name'|'list --formula --installed-on-request') exit 0;;
          --version) echo 'Homebrew 7.0.7';;
          help\\ *) echo "$2 --formula --cask --full-name --json --appdir";;
          'info --json=v2 --installed --cask'|'info --json=v2 --cask fixture-cask') cat \(quote(metadataPath.path));;
          'list --cask') echo fixture-cask;;
          --prefix) echo /opt/homebrew;;
          *) exit 99;;
        esac
        """, bin.appendingPathComponent("brew"), executable: true)
        try write("#!/bin/bash\necho '12345 Fixture (1.0)'\necho '67890 Other (1.0)'\n",
                  bin.appendingPathComponent("mas"), executable: true)
        let catalog = bin.appendingPathComponent("catalog.json")
        let helper = core.appendingPathComponent("modules/apps/application_identity.py")
        // Only external catalog transport is replaced in this disposable Core.
        try write(try String(contentsOf: helper) + "\ndef fetch_catalog(ids):\n    values = json.loads(Path("
                  + String(data: JSONSerialization.data(withJSONObject: catalog.path, options: [.fragmentsAllowed, .withoutEscapingSlashes]), encoding: .utf8)!
                  + ").read_bytes())\n    return {key: value for key, value in values.items() if key in ids}\n", helper)
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin])
        let runtime = CoreRuntime(operationLogs: nil), model = CaptureModel(runtime: CoreRuntime(operationLogs: nil), location: location)
        for (name, confirmed, onlyDuplicate) in [("unresolved", false, false), ("confirmed", true, false), ("only-duplicate", true, true)] {
            try JSONSerialization.data(withJSONObject: confirmed ? ["12345": "org.example.Fixture"] : [:]).write(to: catalog)
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review)
            model.toggleAll()
            model.selectCategory("homebrew-casks", included: true)
            model.selectItem("app-store", item: "12345", included: true)
            if !onlyDuplicate { model.selectItem("app-store", item: "67890", included: true) }
            let requested = model.selection, target = root.appendingPathComponent("overlap-\(name).mbt")
            model.prepare(destination: target); await model.waitForCompletion()
            precondition(model.state == .confirmation, "\(name): \(String(describing: model.failure))")
            let prepared = model.preparation!
            precondition(prepared.selection == requested && model.selection == requested)
            precondition((prepared.effectiveSelection != nil) == confirmed)
            precondition(prepared.summary.selectedItems == (confirmed ? (onlyDuplicate ? 1 : 2) : 3))
            let tasks = CaptureTaskPresentation(categories: prepared.inventory.map { CaptureCategory(row: $0) },
                selection: prepared.publicationSelection!, phase: .confirmation)
            precondition(tasks.domains.flatMap(\.items).count == prepared.summary.selectedItems)
            if confirmed { try overlapContractRejections(prepared) }
            model.create(); await model.waitForCompletion()
            precondition(model.state == .result, "\(name) publication: \(String(describing: model.failure))")
            precondition(model.publication!.bundle.itemCount == prepared.summary.selectedItems)
            let resultTasks = CaptureTaskPresentation(categories: prepared.inventory.map { CaptureCategory(row: $0) },
                selection: prepared.publicationSelection!, phase: .result, publication: model.publication)
            precondition(resultTasks.domains.flatMap(\.items).allSatisfy { $0.state == .completed })
            runtime.start(CoreRequest(.bundleInspect(path: target.path)), location: location)
            await runtime.waitForCompletion()
            precondition(runtime.state == .completed)
            precondition(runtime.latestResult?.data?["selected_item_counts"]?.object?["app-store"]?.integer == (confirmed ? (onlyDuplicate ? 0 : 1) : 2))
            // A publication with the original requested counts must still be rejected.
            if confirmed {
                let invalid: Object = ["publication_occurred": true, "destination": target.path,
                    "prepared_capture_id": prepared.preparedCaptureID,
                    "bundle": ["format_version": 1, "secure_component": false, "selected_categories": [],
                               "selected_item_counts": ["homebrew-casks": 1, "app-store": onlyDuplicate ? 1 : 2]]]
                let publication = try JSONDecoder().decode(CoreCapturePublication.self, from: JSONSerialization.data(withJSONObject: invalid))
                do { try publication.validate(preparation: prepared, destination: target); preconditionFailure("Original counts accepted") }
                catch {}
            }
        }
        model.scan(); await model.waitForCompletion()
        model.toggleAll(); model.selectCategory("homebrew-casks", included: true); model.selectCategory("app-store", included: true)
        let stale = root.appendingPathComponent("overlap-stale.mbt")
        model.prepare(destination: stale); await model.waitForCompletion()
        precondition(model.state == .confirmation && model.preparation?.effectiveSelection != nil)
        try FileManager.default.removeItem(at: home.appendingPathComponent("Library/Application Support/Macseed/ApplicationIdentities/12345.json"))
        try write("{}", catalog)
        model.create(); await model.waitForCompletion()
        precondition(model.state == .failed && model.failure?.technicalReason == "stale_prepared_capture")
        precondition(!FileManager.default.fileExists(atPath: stale.path))
        print("PASS: Swift → production Capture overlap: effective confirmation/publication, unresolved preservation, strict rejection and changed-decision stale protection")
    }

    @MainActor static func secureCaptureChecks(root: URL, repository: URL, python: URL) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        defer { print(String(format: "TIMING: CaptureTests.secureCaptureChecks %.3f s", ProcessInfo.processInfo.systemUptime - started)) }
        // build.sh places this harness beside the app whose authenticated helper
        // it qualifies. Never search external tools or prepare/download age here.
        let builtApplication = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            .deletingLastPathComponent().appendingPathComponent("Macseed.app")
        let base = root.appendingPathComponent("secure-capture"), core = base.appendingPathComponent("core")
        let home = base.appendingPathComponent("home"), bin = base.appendingPathComponent("bin")
        let application = base.appendingPathComponent("Fixture.app")
        let embeddedAge = application.appendingPathComponent("Contents/Helpers/age")
        for directory in [core.appendingPathComponent("config"), core.appendingPathComponent("scripts"), home.appendingPathComponent(".ssh"), bin,
                          embeddedAge.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        for name in ["modules", "bootstrap.sh", "config/toolkit.conf", "scripts/ssh-identity-migrate.sh"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(name), to: core.appendingPathComponent(name))
        }
        // As in the existing Capture API harness, unrelated collectors are inert in
        // this disposable checkout. Capture, secure export, Bundle and Preview stay production.
        let bootstrap = core.appendingPathComponent("bootstrap.sh")
        let source = try String(contentsOf: bootstrap, encoding: .utf8)
        let marker = "source modules/discovery/workspace.sh\n"
        precondition(source.components(separatedBy: marker).count == 2)
        let disabled = ["discover_git", "discover_ssh_configuration", "discover_zsh", "export_vscode_settings", "discover_workspace",
                        "export_finder_settings", "export_dock_settings", "export_windows_settings", "export_keyboard_settings", "export_trackpad_settings", "export_screenshots_settings"]
        try write(source.replacingOccurrences(of: marker, with: marker + disabled.map { "\($0)() { return 1; }\n" }.joined()), bootstrap)
        let brewSource = core.appendingPathComponent("modules/discovery/homebrew.sh")
        try write(try String(contentsOf: brewSource, encoding: .utf8).replacingOccurrences(of: "export_brew_packages()", with: "fixture_export_brew_packages()")
            + "\nexport_brew_packages() { fixture_export_brew_packages || return $?; return 1; }\n", brewSource)
        try write("""
        #!/bin/bash
        case "$*" in
          'list --formula'|'list --formula --full-name'|'list --formula --installed-on-request') echo fixture-formula;;
          --version) echo 'Homebrew 7.0.7';;
          help\\ *) echo "$2 --formula --cask --full-name --json --appdir";;
          'info --json=v2 --installed --cask') echo '{"casks":[]}';;
          'list --cask') exit 0;;
          --prefix) echo /opt/homebrew;;
          *) exit 99;;
        esac
        """, bin.appendingPathComponent("brew"), executable: true)
        for tool in ["code", "mas", "sudo", "defaults", "killall", "curl"] {
            try write("#!/bin/sh\nexit 99\n", bin.appendingPathComponent(tool), executable: true)
        }
        try write("#!/bin/sh\necho 26.7.1\n", bin.appendingPathComponent("sw_vers"), executable: true)
        let location = CoreLocation(root: core, python: python, home: home, temporaryBase: root, toolDirectories: [bin], applicationBundle: application)
        let keySecret = Data(("disposable-key-" + UUID().uuidString).utf8)
        let bundleSecret = Data(("disposable-bundle-" + UUID().uuidString).utf8)
        func tool(_ executable: URL, arguments: [String], input: Data = Data(), applicationBundle: URL? = nil) throws {
            let process = Process(), stdin = Pipe(), stderr = Pipe()
            process.executableURL = executable; process.arguments = arguments
            process.environment = location.environment(temporary: root)
            if let applicationBundle { process.environment?["MACSEED_DESKTOP_BUNDLE"] = applicationBundle.path }
            process.standardInput = stdin; process.standardOutput = FileHandle.nullDevice; process.standardError = stderr
            try process.run(); try stdin.fileHandleForWriting.write(contentsOf: input); try stdin.fileHandleForWriting.close()
            _ = stderr.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            precondition(process.terminationStatus == 0, "Disposable Secure Capture helper failed: \(process.terminationStatus)")
        }
        // Authenticate the original app path before copying; production validates
        // the disposable copy again on every secure operation, including decrypt.
        try tool(python, arguments: ["-B", core.appendingPathComponent("modules/migration/age_runtime.py").path, "--check"],
                 applicationBundle: builtApplication)
        try FileManager.default.copyItem(at: builtApplication.appendingPathComponent("Contents/Helpers/age"), to: embeddedAge)
        try tool(python, arguments: ["-B", "-c", "import shutil; assert shutil.which('age') is None, 'Secure Capture fixture must have no external age on PATH'"])
        let setup = base.appendingPathComponent("keys.py")
        try write("""
        import sys,subprocess
        from pathlib import Path
        sys.path.insert(0,sys.argv[1])
        from secret_input import tool
        ssh=Path(sys.argv[2]);secret=sys.stdin.buffer.read()
        subprocess.run(['/usr/bin/ssh-keygen','-q','-t','ed25519','-N','','-f',str(ssh/'fixture_plain')],check=True)
        status,_,_=tool(['/usr/bin/ssh-keygen','-q','-t','ed25519','-f',str(ssh/'fixture_protected')],secret,secret_repeats=2)
        assert status==0
        """, setup)
        try tool(python, arguments: ["-B", setup.path, core.appendingPathComponent("modules/migration").path, home.appendingPathComponent(".ssh").path], input: keySecret)
        let initialHome = try snapshot(home)
        let logs = OperationLogStore(directory: base.appendingPathComponent("operations"))
        let runtime = CoreRuntime(operationLogs: logs)
        let model = CaptureModel(runtime: runtime, location: location)
        func scan(_ labels: Set<String>, ordinary: Bool = false) async {
            model.scan(); await model.waitForCompletion()
            precondition(model.state == .review && model.secureInventory.items.count == 2 && model.selectedSecureIdentities.isEmpty)
            model.toggleAll(in: .advanced)
            precondition(model.selectedSecureIdentities.isEmpty, "Advanced bulk selection must not opt in identities")
            for category in model.categories where category.selectable { model.selectCategory(category.id, included: ordinary && category.id == "homebrew-packages") }
            model.selectSecureIdentity("unknown", included: true)
            precondition(model.selectedSecureIdentities.isEmpty)
            for identity in model.secureInventory.items where labels.contains(identity.label) { model.selectSecureIdentity(identity.id, included: true) }
            precondition(model.selectedSecureIdentities.count == labels.count)
        }
        func prepare(_ name: String) async -> URL {
            let target = base.appendingPathComponent(name + ".mbt")
            model.prepare(destination: target); await model.waitForCompletion()
            precondition(model.state == .confirmation, "Secure prepare failed: \(String(describing: model.failure))")
            precondition(runtime.secureChallenge == nil && model.preparation?.summary.secureIdentityCount == model.selectedSecureIdentities.count)
            return target
        }
        func execute(_ mode: String = "success") async -> [CoreSecureChallenge] {
            model.create()
            var challenges: [CoreSecureChallenge] = [], seen = Set<String>()
            let deadline = Date().addingTimeInterval(50)
            while model.busy && Date() < deadline {
                if let challenge = runtime.secureChallenge, seen.insert(challenge.id).inserted {
                    challenges.append(challenge)
                    if let previous = challenges.dropLast().last {
                        precondition(!runtime.respond(to: previous, with: .secret(bundleSecret)), "Stale UI response accepted")
                    }
                    let response: CoreSecureResponse
                    if mode == "cancel" { response = .cancel }
                    else if challenge.kind == .sshKeyUnlock {
                        response = .secret(mode == "wrong-limit" || (mode == "retry" && challenge.attempt == 1) ? Data("wrong-disposable-input".utf8) : keySecret)
                    } else { precondition(challenge.kind == .bundleEncrypt); response = .secret(bundleSecret) }
                    precondition(runtime.respond(to: challenge, with: response))
                    precondition(runtime.secureChallenge == nil)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            if model.busy { model.cancel(); await model.waitForCompletion(); preconditionFailure("Secure Capture exceeded fixture deadline") }
            await model.waitForCompletion()
            precondition(runtime.secureChallenge == nil)
            if let last = challenges.last { precondition(!runtime.respond(to: last, with: .secret(bundleSecret))) }
            return challenges
        }
        await scan(["fixture_protected"], ordinary: true)
        let publishedTarget = await prepare("protected")
        let prepared = model.preparation!
        let prepareData = try JSONEncoder().encode(runtime.latestResult!.fields["data"]!)
        try secureCaptureContractChecks(prepareData, expected: prepared.selection!)
        let challenges = await execute("retry")
        precondition(challenges.map(\.kind) == [.sshKeyUnlock, .sshKeyUnlock, .bundleEncrypt] && challenges.map(\.attempt) == [1, 2, 1])
        precondition(model.state == .result && model.publication?.bundle.secureComponent == true && model.publicationEvidence == .occurred)
        precondition(model.resultPresentation?.scope.contains("1 SSH identity encrypted") == true)
        precondition(model.resultPresentation?.attention.map(\.id) == ["homebrew-packages"], "Partial ordinary coverage must remain visible")
        let publicationData = try JSONEncoder().encode(runtime.latestResult!.fields["data"]!)
        var wrongPublication = try JSONSerialization.jsonObject(with: publicationData) as! Object
        var wrongBundle = wrongPublication["bundle"] as! Object; wrongBundle["secure_component"] = false; wrongPublication["bundle"] = wrongBundle
        let invalidPublication = try JSONDecoder().decode(CoreCapturePublication.self, from: JSONSerialization.data(withJSONObject: wrongPublication))
        do { try invalidPublication.validate(preparation: prepared, destination: publishedTarget); preconditionFailure("Missing secure publication accepted") } catch {}
        let verify = base.appendingPathComponent("verify-export.py")
        try write("""
        import os,sys,tarfile,tempfile
        from pathlib import Path
        sys.path.insert(0,sys.argv[1]);import bundle
        sys.path.insert(0,sys.argv[2]);from secret_input import decrypt
        source=Path(sys.argv[3]);home=Path(sys.argv[4]);secret=sys.stdin.buffer.read()
        class Input:
            def ask(self,kind,attempt):
                assert kind=='bundle_unlock';return secret
        with tempfile.TemporaryDirectory(dir=source.parent) as temporary:
            stage=Path(temporary)/'stage';stage.mkdir(mode=0o700)
            bundle.unpack(source,stage,str(home))
            with (stage/'secure.age').open('rb') as encrypted,tempfile.TemporaryFile(dir=temporary) as plain:
                decrypt(encrypted.fileno(),plain,Input());plain.seek(0)
                with tarfile.open(fileobj=plain) as archive:
                    assert set(archive.getnames())=={'manifest','keys/fixture_protected','keys/fixture_protected.pub'}
                    for suffix in ('','.pub'):
                        assert archive.extractfile('keys/fixture_protected'+suffix).read()==(home/'.ssh'/('fixture_protected'+suffix)).read_bytes()
        """, verify)
        try tool(python, arguments: ["-B", verify.path, core.appendingPathComponent("modules/bundle").path,
                                     core.appendingPathComponent("modules/migration").path, publishedTarget.path, home.path], input: bundleSecret)
        let homeAfterExport = try snapshot(home)
        precondition(homeAfterExport == initialHome)
        print("PASS: Native Secure Capture → real protected-key retry → age export → validated publication; decrypted fixture contains only the explicitly selected pair; partial ordinary coverage retained")

        await scan(["fixture_plain"])
        _ = await prepare("secure-only")
        precondition(model.canCreate == false && model.preparation?.summary.selectedDomains == 0)
        let plainChallenges = await execute()
        precondition(plainChallenges.map(\.kind) == [.bundleEncrypt] && model.state == .result)
        await scan([] , ordinary: true)
        _ = await prepare("ordinary")
        let ordinaryChallenges = await execute()
        precondition(ordinaryChallenges.isEmpty && model.state == .result && model.publication?.bundle.secureComponent == false)
        for mode in ["cancel", "wrong-limit"] {
            await scan(["fixture_protected"])
            let target = await prepare(mode)
            let values = await execute(mode)
            precondition(!FileManager.default.fileExists(atPath: target.path) && model.publicationEvidence == .notOccurred)
            if mode == "cancel" { precondition(model.state == .cancelled && values.count == 1) }
            else { precondition(model.state == .failed && values.map(\.attempt) == [1, 2, 3] && model.failure?.technicalReason == "secure_key_unlock_rejected") }
        }
        await scan(["fixture_plain"])
        let stale = await prepare("stale")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: home.appendingPathComponent(".ssh/fixture_plain").path)
        let staleChallenges = await execute()
        precondition(staleChallenges.isEmpty && model.failure?.technicalReason == "stale_prepared_capture" && !FileManager.default.fileExists(atPath: stale.path))
        await scan(["fixture_plain"])
        let occupied = await prepare("occupied")
        try write("retained fixture", occupied)
        let occupiedChallenges = await execute()
        precondition(occupiedChallenges.isEmpty && model.failure?.technicalReason == "invalid_destination")
        let occupiedBytes = try String(contentsOf: occupied, encoding: .utf8); precondition(occupiedBytes == "retained fixture")
        await scan(["fixture_plain"])
        model.prepare(destination: occupied, replacementConfirmed: true); await model.waitForCompletion()
        precondition(model.state == .confirmation)
        try write("changed fixture", occupied)
        model.create(); precondition(model.failure == .invalidDestination)
        for failure in ["missing", "corrupt", "symlink"] {
            await scan(["fixture_plain"])
            let target = await prepare("age-" + failure)
            try FileManager.default.removeItem(at: embeddedAge)
            if failure == "corrupt" {
                try write("corrupt bundled age", embeddedAge)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: embeddedAge.path)
            } else if failure == "symlink" {
                try FileManager.default.createSymbolicLink(at: embeddedAge, withDestinationURL: builtApplication.appendingPathComponent("Contents/Helpers/age"))
            }
            let noAgeChallenges = await execute()
            precondition(noAgeChallenges.isEmpty && model.failure?.technicalReason == "age_unavailable")
            precondition(model.publicationEvidence == .notOccurred && !FileManager.default.fileExists(atPath: target.path))
            if failure != "missing" { try FileManager.default.removeItem(at: embeddedAge) }
            try FileManager.default.copyItem(at: builtApplication.appendingPathComponent("Contents/Helpers/age"), to: embeddedAge)
        }
        let homeAfterChecks = try snapshot(home)
        precondition(homeAfterChecks == initialHome, "Capture must preserve disposable source key bytes")
        let history = try await logs.history()
        precondition(!history.isEmpty && history.allSatisfy { $0.finish != nil })
        let privateValues = [keySecret, bundleSecret] + prepared.secureIdentities.items.flatMap { [Data($0.label.utf8), Data($0.fingerprint.utf8)] }
        for bytes in try snapshot(logs.directory).values { precondition(privateValues.allSatisfy { bytes.range(of: $0) == nil }) }
        for entry in history {
            let report = try await DiagnosticReportBuilder.generate(id: entry.id, environment: .current()) { id, cursor in try await logs.page(id, after: cursor) }
            precondition(privateValues.allSatisfy { report.utf8.range(of: $0) == nil })
        }
        print("PASS: Secure-only and ordinary Capture without external age; default-off/bulk isolation, cancellation, three wrong attempts, stale source, destination/no-clobber and missing/corrupt/linked bundled age; no secrets/names/fingerprints in persisted logs or reports")
        try await secureCaptureInvalidationCheck(root: base, repository: repository, python: python)
    }

    static func secureCaptureContractChecks(_ data: Data, expected: CoreCaptureSelection) throws {
        let original = try JSONSerialization.jsonObject(with: data) as! Object
        for scenario in ["count", "duplicate", "label", "type", "fingerprint", "validation", "empty"] {
            var value = original, secure = original["secure_identities"] as! Object
            var items = secure["items"] as! [Object]
            switch scenario {
            case "count": var summary = value["summary"] as! Object; summary["secure_identity_count"] = 0; value["summary"] = summary
            case "duplicate": items.append(items[0])
            case "label": items[0]["label"] = "unsafe\n"
            case "type": items[0]["key_type"] = "unsupported"
            case "fingerprint": items[0]["fingerprint"] = "not-a-public-fingerprint"
            case "validation": items[0]["validation"] = "verified"
            default: items = []
            }
            secure["items"] = items; value["secure_identities"] = secure
            do {
                let decoded = try JSONDecoder().decode(CoreCapturePreparation.self, from: JSONSerialization.data(withJSONObject: value))
                try decoded.validate(expected: expected); preconditionFailure("Invalid secure inventory accepted: \(scenario)")
            } catch {}
        }
    }

    @MainActor static func secureCaptureInvalidationCheck(root: URL, repository: URL, python: URL) async throws {
        let core = root.appendingPathComponent("timeout-core"), adapter = core.appendingPathComponent("modules/core/application-interface")
        try FileManager.default.createDirectory(at: adapter, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: core.appendingPathComponent("config"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repository.appendingPathComponent("modules/core/application-interface/core.sh"), to: adapter.appendingPathComponent("core.sh"))
        for name in ["secret_input.py", "age_runtime.py"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent("modules/migration/" + name), to: adapter.appendingPathComponent(name))
        }
        try write("TOOLKIT_VERSION=fixture\n", core.appendingPathComponent("config/toolkit.conf"))
        try write("", core.appendingPathComponent("bootstrap.sh"))
        try write("""
        import json,sys,time,uuid
        from secret_input import inherited_socket,metadata
        request=json.load(sys.stdin);channel=inherited_socket(int(sys.argv[3]))
        def emit(sequence,kind,data=None):
            print(json.dumps(dict(protocol_version=1,operation_id=request['operation_id'],sequence=sequence,type=kind,**({'data':data} if data else {}))),flush=True)
        restore=request['operation']=='restore_execute'
        emit(1,'started');emit(2,'phase_started',{'phase':'secure_import' if restore else 'secure_packaging'})
        metadata(channel,dict(type='challenge',protocol_version=1,operation_id=request['operation_id'],challenge_id=uuid.uuid4().hex,kind='bundle_unlock' if restore else 'bundle_encrypt',attempt=1))
        time.sleep(.2)
        emit(3,'failed',dict(code='secure_channel_timeout',publication_occurred=False));channel.close();sys.exit(2)
        """, adapter.appendingPathComponent("core.py"))
        let runtime = CoreRuntime(operationLogs: nil)
        let capture = CoreRequest(.captureExecute(selection: .init(categories: [], items: [:], secureIdentities: [String(repeating: "a", count: 64)]),
            destination: root.appendingPathComponent("unused.mbt").path, preparedID: String(repeating: "b", count: 64)))
        let restore = CoreRequest(.restoreExecute(path: root.appendingPathComponent("unused.mbt").path, disabledGroups: [], includeSecure: true,
            preparedID: String(repeating: "a", count: 64)))
        var previousChallenge: CoreSecureChallenge?
        for request in [capture, restore] {
            runtime.start(request, location: CoreLocation(root: core, python: python, home: root, temporaryBase: root, toolDirectories: []))
            await waitUntil(runtime) { $0.secureChallenge != nil }
            let challenge = runtime.secureChallenge!
            precondition(challenge.operationID == request.operationID)
            precondition(challenge.kind == (request.command.operation == .restoreExecute ? .bundleUnlock : .bundleEncrypt))
            if let previousChallenge {
                precondition(!runtime.respond(to: previousChallenge, with: .secret(Data("late".utf8))),
                    "A timed-out Capture reply must not answer the following Restore challenge")
                precondition(runtime.secureChallenge == challenge)
            }
            await runtime.waitForCompletion()
            precondition(runtime.state == .failed && runtime.secureChallenge == nil && runtime.publicationOccurred == false)
            precondition(runtime.error == .coreFailure("secure_channel_timeout"))
            precondition(!runtime.respond(to: challenge, with: .secret(Data("late".utf8))))
            previousChallenge = challenge
        }
        print("PASS: Capture/Restore timeout invalidates native input; late replies cannot cross operation boundaries")
    }

    static func overlapContractRejections(_ prepared: CoreCapturePreparation) throws {
        var invalid = prepared
        invalid.effectiveSelection = nil
        do { try invalid.validate(expected: prepared.selection); preconditionFailure("Missing effective scope accepted") } catch {}
        invalid = prepared; invalid.applicationDuplicates = nil
        do { try invalid.validate(expected: prepared.selection); preconditionFailure("Missing duplicate evidence accepted") } catch {}
        invalid = prepared; invalid.applicationDuplicates = []
        do { try invalid.validate(expected: prepared.selection); preconditionFailure("Empty duplicate evidence accepted") } catch {}
        invalid = prepared
        invalid.effectiveSelection = CoreCaptureSelection(categories: [], items: [:], secureIdentities: [])
        do { try invalid.validate(expected: prepared.selection); preconditionFailure("Unrelated reduction accepted") } catch {}
    }
}
