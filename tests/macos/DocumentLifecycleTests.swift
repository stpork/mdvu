import AppKit
import Testing
import WebKit
@testable import mdvu

@MainActor struct DocumentLifecycleTests {
    private func view(_ controller: DocumentWindowController) throws -> WKWebView {
        func find(_ v: NSView) -> WKWebView? {
            (v as? WKWebView) ?? v.subviews.lazy.compactMap(find).first
        }
        return try #require(controller.window?.contentView.flatMap(find))
    }

    private func wait(_ web: WKWebView, for condition: String) async throws {
        for _ in 0..<150 {
            if (try? await web.evaluateJavaScriptValue(condition)) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        Issue.record("WebView did not satisfy \(condition)")
    }

    private func note(_ text: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    @Test func layoutPreferencesRespectSnapshots() throws {
        let url = try note("# Layout")
        defer { try? FileManager.default.removeItem(at: url) }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let keys = ["layout.fileNavigatorVisible", "layout.sidebarVisible", "layout.fullWidth"]
        for key in keys { defaults.set(true, forKey: key) }
        let controller = DocumentWindowController(url: url, directoryMode: false, options: .default,
                                                  profiler: StartupProfiler(), defaults: defaults)
        defer { controller.close() }
        #expect(controller.isFileNavigatorVisible)
        #expect(controller.isSidebarVisible)
        #expect(controller.isFullWidth)
        controller.toggleContents(nil)
        controller.toggleFileNavigator(nil)
        controller.toggleFullWidth(nil)
        #expect(keys.allSatisfy { defaults.object(forKey: $0) as? Bool == false })
        let explicit = DocumentWindowController(url: url, directoryMode: false, options: .parse(["--navigator"]),
                                                profiler: StartupProfiler(), defaults: defaults)
        defer { explicit.close() }
        #expect(explicit.isFileNavigatorVisible)
        for key in keys { defaults.removeObject(forKey: key) }
        var snapshot = CLIOptions.default
        snapshot.snapshotPath = url.appendingPathExtension("png").path
        let audit = DocumentWindowController(url: url, directoryMode: false, options: snapshot,
                                             profiler: StartupProfiler(), defaults: defaults)
        defer { audit.close() }
        #expect(!audit.isFileNavigatorVisible && audit.isSidebarVisible && !audit.isFullWidth)
        audit.toggleContents(nil)
        audit.toggleFileNavigator(nil)
        audit.toggleFullWidth(nil)
        #expect(keys.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test func reloadDuringReplacementKeepsWatcher() async throws {
        let file = try note("# First")
        defer { try? FileManager.default.removeItem(at: file) }
        let controller = DocumentWindowController(url: file, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { controller.close() }
        let web = try view(controller)
        try await wait(web, for: "document.querySelector('h1')?.id === 'first'")
        try FileManager.default.removeItem(at: file)
        controller.reload(nil)
        try await wait(web, for: "document.querySelector('.empty h1')?.textContent.includes('Unable to open document')")
        try "# Replaced".write(to: file, atomically: true, encoding: .utf8)
        try await wait(web, for: "document.querySelector('h1')?.id === 'replaced'")
        try "# Edited".write(to: file, atomically: false, encoding: .utf8)
        try await wait(web, for: "document.querySelector('h1')?.id === 'edited'")
    }

    @Test func automaticDialectAfterExplicitCLI() async throws {
        let file = try note("---\ndialect: obsidian\n---\n# Note\n\n[[Target]]")
        defer { try? FileManager.default.removeItem(at: file) }
        let options = CLIOptions.parse(["--dialect", "generic"])
        let controller = DocumentWindowController(url: file, directoryMode: false, options: options, profiler: StartupProfiler())
        defer { controller.close() }
        let web = try view(controller)
        try await wait(web, for: "document.querySelector('h1')?.id === 'note'")
        let auto = NSMenuItem(title: "Automatic", action: #selector(DocumentWindowController.selectDialectAuto(_:)), keyEquivalent: "")
        _ = controller.validateMenuItem(auto)
        #expect(auto.state == .off)
        #expect(controller.currentDialect == .generic)
        controller.selectDialectAuto(nil)
        try await wait(web, for: "!!document.querySelector('article a[href=\"Target.md\"]')")
        _ = controller.validateMenuItem(auto)
        #expect(auto.state == .on)
        #expect(controller.currentDialect == .obsidian)
    }

    @Test func widthDuringPendingLoad() async throws {
        let file = try note("# First"), other = try note("# Second")
        defer { for f in [file, other] { try? FileManager.default.removeItem(at: f) } }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var options = CLIOptions.default
        options.fullWidth = false
        let controller = DocumentWindowController(url: file, directoryMode: false, options: options,
                                                  profiler: StartupProfiler(), defaults: defaults)
        defer { controller.close() }
        let web = try view(controller)
        try await wait(web, for: "document.querySelector('h1')?.id === 'first'")
        let queue = controller.renderQueue
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        controller.openDocument(other)
        controller.toggleFullWidth(nil)
        try await wait(web, for: "document.documentElement.classList.contains('full-width')")
        queue.isSuspended = false
        try await wait(web, for: "document.querySelector('h1')?.id === 'second'")
        #expect(controller.isFullWidth)
        try await wait(web, for: "document.documentElement.classList.contains('full-width')")
    }
}
