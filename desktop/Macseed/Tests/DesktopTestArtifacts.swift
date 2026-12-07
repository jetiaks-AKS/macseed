import Foundation

/// Generated renders belong to the requested export directory or this test invocation.
enum DesktopTestArtifacts {
    private static let environment = ProcessInfo.processInfo.environment
    private static let scratch = environment["MACSEED_DESKTOP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.temporaryDirectory
    private static let temporary = scratch
        .appendingPathComponent("macseed-renders-" + UUID().uuidString, isDirectory: true)
    static let directory: URL = {
        let path = environment["MACSEED_UI_ARTIFACTS"]
        let root = path.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? temporary
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }()

    static func finish() {
        if environment["MACSEED_UI_ARTIFACTS"] == nil && FileManager.default.fileExists(atPath: temporary.path) {
            try! FileManager.default.removeItem(at: temporary)
        }
    }
}
