import AppKit
import Foundation
import Testing
@testable import mdvu

struct AuditRegressionTests {
    @Test func outOfOrderLoadsCannotReplaceTheCurrentDocument() {
        var state = DocumentLoadState()
        let first = state.beginRender()
        let second = state.beginRender()
        #expect(!state.accepts(first) && state.accepts(second))
        let completed = state.finish(second)
        let staleCompletion = state.finish(first)
        let staleFailure = state.fail(first)
        #expect(completed && !staleCompletion && !staleFailure)
        #expect(state.shellAvailable && state.isReady)
        let recover = state.recoverProcess(at: 100)
        let failed = state.fail(second)
        #expect(recover && failed)
        #expect(!state.shellAvailable && state.failed)
        #expect(!state.accepts(second))
        let lateCompletion = state.finish(second)
        #expect(!lateCompletion)
        let retry = state.beginRender()
        #expect(state.accepts(retry))
        let retried = state.finish(retry)
        let repeated = state.recoverProcess(at: 110)
        let later = state.recoverProcess(at: 131)
        #expect(retried && !repeated && later)
    }

    @MainActor @Test func expandingAnUnloadedFolderKeepsItSelected() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = directory.appendingPathComponent("Notes")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("a.md")
        for file in [first, nested.appendingPathComponent("b.md")] {
            try "# Note".write(to: file, atomically: true, encoding: .utf8)
        }
        let nav = VaultNavigatorView()
        let outlines = nav.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }
        let outline = try #require(outlines.first)
        var opened: [URL] = []
        nav.onFileSelected = { opened.append($0) }
        nav.openDirectory(directory) { _ in }
        nav.setRoot(documentURL: first)
        nav.setMode(.tree)
        for _ in 0..<200 where outline.selectedRow < 0 { try await Task.sleep(for: .milliseconds(10)) }
        let folder = try #require(nav.rootItem?.children?.first(where: { $0.isDirectory }))
        #expect(folder.children == nil)
        let row = outline.row(forItem: folder)
        try #require(row >= 0)
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.expandItem(folder)
        for _ in 0..<200 where folder.children == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(folder.children?.count == 1)
        #expect(outline.selectedRow == outline.row(forItem: folder))
        #expect(opened.isEmpty)
    }

    @MainActor @Test func unifiedNavigatorModesPreserveRootAndSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = directory.appendingPathComponent("Notes")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("a.md")
        let second = nested.appendingPathComponent("b.markdown")
        let diagram = directory.appendingPathComponent("0.dot")
        for url in [first, second] { try "# Heading".write(to: url, atomically: true, encoding: .utf8) }
        try "digraph { A -> B }".write(to: diagram, atomically: true, encoding: .utf8)
        let limited = VaultScanner.scanFiles(in: directory, limit: 1)
        #expect(limited.count == 1)
        #expect(limited.allSatisfy(MarkdownDocument.isMarkdown))
        let nav = VaultNavigatorView()
        let outlines = nav.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }
        let outline = try #require(outlines.first)
        var initial: URL?
        var opened: [URL] = []
        nav.onFileSelected = { opened.append($0) }
        nav.openDirectory(directory) { initial = $0 }
        for _ in 0..<200 where initial == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(initial == first)
        #expect(outline.numberOfRows == 3)
        nav.setRoot(documentURL: second)
        #expect(nav.rootItem?.url.path == directory.path)
        #expect((outline.item(atRow: outline.selectedRow) as? VaultItem)?.url == second)
        #expect(nav.rootItem?.children == nil)
        let cell = nav.outlineView(outline, viewFor: nil, item: outline.item(atRow: outline.selectedRow)!) as? NSTableCellView
        #expect(cell?.textField?.stringValue == "Notes/b.markdown")
        nav.setMode(.tree)
        for _ in 0..<200 where outline.selectedRow < 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect((outline.item(atRow: outline.selectedRow) as? VaultItem)?.url == second)
        weak var oldTreeChild = nav.rootItem?.children?.first
        nav.setMode(.list)
        for _ in 0..<200 where outline.numberOfRows != 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect((outline.item(atRow: outline.selectedRow) as? VaultItem)?.url == second)
        #expect(oldTreeChild == nil)
        #expect(opened.isEmpty) // Changing presentation must not reopen the document.
        let firstRow = try #require((0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? VaultItem)?.url == first })
        outline.selectRowIndexes(IndexSet(integer: firstRow), byExtendingSelection: false)
        #expect(opened == [first])
    }

    @MainActor @Test func navigatorCancelsObsoleteRootsAndReleasesDuringScan() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let other = directory.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let note = other.appendingPathComponent("only.dot")
        try "digraph { A -> B }".write(to: note, atomically: true, encoding: .utf8)
        var nav: VaultNavigatorView? = VaultNavigatorView()
        var obsolete = false
        var selected: URL?
        nav?.openDirectory(directory) { _ in obsolete = true }
        nav?.openDirectory(other) { selected = $0 }
        nav?.setMode(.tree) // Initial open must still finish if the user switches immediately.
        for _ in 0..<200 where selected == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(selected == note)
        #expect(!obsolete)
        #expect(nav?.rootItem?.url.path == other.path)
        nav?.openDirectory(directory) { _ in obsolete = true }
        weak var released = nav
        nav = nil
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(released == nil)
        #expect(!obsolete)
    }

    @Test func flatNavigatorScanFiltersAndCancels() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for folder in ["Notes", "node_modules", ".hidden", "Example.app"] {
            let subdirectory = directory.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: subdirectory, withIntermediateDirectories: true)
            try "# Note".write(to: subdirectory.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("Loop"), withDestinationURL: directory)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("alias.dot"), withDestinationURL: directory.appendingPathComponent("Notes/a.md"))
        #expect(VaultScanner.scanFiles(in: directory).map { $0.path } == [directory.appendingPathComponent("Notes/a.md").path])
        #expect(VaultScanner.scanFiles(in: directory, isCancelled: { true }).isEmpty)
        let root = VaultItem(url: directory, isDirectory: true)
        #expect(VaultScanner.scanChildren(of: root).map(\.name) == ["Notes"])
    }

    @Test func tocMarkersInsideFencesStayLiteral() {
        let body = MarkdownPipeline(dialect: .github, mermaid: false)
            .render("```text\n[TOC]\n[[_TOC_]]\n```\n\n[TOC]").body
        #expect(body.contains("[TOC]\n[[_TOC_]]"))
        #expect(body.components(separatedBy: "toc-placeholder").count == 2)
    }

    @Test func lateScrollCaptureDoesNotPushAnOldDocument() {
        let history = NavigationHistory()
        let a = URL(fileURLWithPath: "/a.md")
        let b = URL(fileURLWithPath: "/b.md")
        let c = URL(fileURLWithPath: "/c.md")
        history.push(url: a)
        let previousIndex = history.currentIndex
        history.push(url: b)
        history.push(url: c)
        history.recordScrollRatio(0.7, at: previousIndex)
        #expect(history.entries.count == 3)
        #expect(history.currentEntry?.url == c)
        #expect(history.goBack()?.url == b)
        #expect(history.goBack()?.scrollRatio == 0.7)
    }

    @MainActor @Test func watcherSurvivesDelayedReplacementAndStopsAfterInvalidation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("note.md")
        try "first".write(to: file, atomically: false, encoding: .utf8)
        var count = 0
        let watcher = try #require(FileWatcher(url: file) { count += 1 })
        defer { watcher.invalidate() }
        try FileManager.default.removeItem(at: file)
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect(count == 0)
        try "replacement".write(to: file, atomically: false, encoding: .utf8)
        for _ in 0..<30 {
            if count > 0 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(count > 0)
        let afterReplacement = count
        try "changed".write(to: file, atomically: false, encoding: .utf8)
        for _ in 0..<20 {
            if count > afterReplacement { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(count > afterReplacement)
        watcher.invalidate()
        let stopped = count
        try "ignored".write(to: file, atomically: false, encoding: .utf8)
        try await Task.sleep(nanoseconds: 350_000_000)
        #expect(count == stopped)
    }
}

// Exercise the actual DOM runtime, rather than testing for JavaScript substrings.
import WebKit

extension AuditRegressionTests {
    @MainActor @Test func webRuntimePreservesTextAndUniqueHeadingTargets() async throws {
        let configuration = WKWebViewConfiguration()
        // Offscreen WebViews throttle animation frames. This test verifies DOM
        // correctness, not frame timing; make scheduling deterministic.
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.requestAnimationFrame = callback => setTimeout(callback, 0)",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString(HTMLDocument.make(
            body: "<h1>A</h1><h2>A</h2><h2>A-1</h2><p id='text'>İstanbul target a.b a+b [x]</p><p id='fold'>Kelvin ſigma 𐐀x ]-^\\ ß ẞ µ Μ ᾀ ᾈ</p>",
            title: "Audit", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        var ready = false
        for _ in 0..<100 {
            if let value = try? await view.evaluateJavaScriptValue("typeof window.__mdvuFind === 'object' && document.querySelectorAll('.heading-anchor').length === 3"), value as? Bool == true {
                ready = true
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(ready)
        guard ready else { return }
        let unique = try await view.evaluateJavaScriptValue("new Set([...document.querySelectorAll('h1,h2')].map(h=>h.id)).size")
        #expect(unique as? Int == 3)
        for query in ["target", "a.b", "a+b", "[x]"] {
            let literal = String(data: try JSONSerialization.data(withJSONObject: query, options: .fragmentsAllowed), encoding: .utf8)!
            let matched = try await view.evaluateJavaScriptValue("window.__mdvuFind.search(\(literal)); (document.querySelector('#text mark')?.textContent ?? '')")
            #expect(matched as? String == query)
            _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear(); true")
            let text = try await view.evaluateJavaScriptValue("document.getElementById('text').textContent")
            #expect(text as? String == "İstanbul target a.b a+b [x]")
        }
        for (query, expected) in [("kelvin", "Kelvin"), ("sigma 𐐨x", "ſigma 𐐀x"), ("𐐨x", "𐐀x"), ("]-^\\", "]-^\\"), ("ẞ", "ß"), ("μ", "µ"), ("ᾈ", "ᾀ")] {
            let literal = String(data: try JSONSerialization.data(withJSONObject: query, options: .fragmentsAllowed), encoding: .utf8)!
            let matched = try await view.evaluateJavaScriptValue("window.__mdvuFind.search(\(literal)); document.querySelector('#fold mark')?.textContent")
            #expect(matched as? String == expected)
            _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear(); true")
        }
        let fullFold = try await view.evaluateJavaScriptValue("window.__mdvuFind.search('ss').count") as? Int
        #expect(fullFold == 0, "Simple folding must not expand ß into ss")
        let turkicFold = try await view.evaluateJavaScriptValue("window.__mdvuFind.search('ı').count") as? Int
        #expect(turkicFold == 0, "Default folding must not apply the Turkic I mapping")
    }

    @MainActor @Test func scrollToFragmentWorksOnFileURL() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.requestAnimationFrame = callback => setTimeout(callback, 0)",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let html = HTMLDocument.make(
            body: "<h1>Top</h1>" + String(repeating: "<p>filler</p>", count: 80) + "<h2>Target</h2>" + String(repeating: "<p>tail</p>", count: 30),
            title: "Scroll", theme: .light)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("scroll-\(UUID().uuidString).html")
        try html.write(to: temp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: temp) }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadFileURL(temp, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        defer { view.stopLoading() }
        var ready = false
        for _ in 0..<100 {
            if let ok = try? await view.evaluateJavaScriptValue("typeof window.__mdvuScrollToFragment === 'function' && document.getElementById('target') !== null"), ok as? Bool == true {
                ready = true; break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(ready)
        guard ready else { return }
        // A boolean alone does not prove the requested heading was reached.
        _ = try await view.evaluateJavaScriptValue("document.documentElement.style.scrollBehavior='auto'; true")
        for push in [true, false] {
            _ = try await view.evaluateJavaScriptValue("scrollTo(0,0); true")
            let result = try await view.evaluateJavaScriptValue("window.__mdvuScrollToFragment('target', \(push))")
            #expect(result as? Bool == true)
            let reached = try await view.evaluateJavaScriptValue("scrollY > 0 && Math.abs(document.getElementById('target').getBoundingClientRect().top) < 2")
            #expect(reached as? Bool == true)
        }
        let missing = try await view.evaluateJavaScriptValue("window.__mdvuScrollToFragment('missing')")
        #expect(missing as? Bool == false)
    }
}

extension AuditRegressionTests {
    @MainActor @Test func rapidDocumentSwitchKeepsEachWindowOnItsOwnDocument() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = directory.appendingPathComponent("a.md")
        let b = directory.appendingPathComponent("b.md")
        let text = String(repeating: "Paragraph for scrolling.\n\n", count: 100)
        try ("# Alpha\n\n" + text + "## Target\n\n" + text).write(to: a, atomically: true, encoding: .utf8)
        try ("# Beta\n\n" + text).write(to: b, atomically: true, encoding: .utf8)
        let first = DocumentWindowController(url: a, directoryMode: false, options: .default, profiler: StartupProfiler())
        let second = DocumentWindowController(url: b, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { first.close(); second.close() }

        func findWebView(_ view: NSView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap(findWebView).first
        }
        let firstView = try #require(first.window?.contentView.flatMap(findWebView))
        let secondView = try #require(second.window?.contentView.flatMap(findWebView))
        func wait(_ view: WKWebView, for heading: String, scroll: (Int) -> Bool = { _ in true }) async throws {
            for _ in 0..<120 {
                let state = try? await view.evaluateJavaScriptValue("""
                    [document.querySelector('article h1')?.id ?? '', Math.round(window.scrollY)]
                    """) as? [Any]
                if let state, state.first as? String == heading, let y = state.last as? Int, scroll(y) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("WebView did not settle on \(heading)")
        }

        try await wait(firstView, for: "alpha")
        try await wait(secondView, for: "beta")
        _ = try await firstView.evaluateJavaScriptValue("scrollTo({top:1200,behavior:'instant'}); true")
        first.openDocument(b)
        try await wait(firstView, for: "beta", scroll: { $0 == 0 })
        first.goBack()
        try await wait(firstView, for: "alpha", scroll: { abs($0 - 1200) < 100 })

        let anchored = try #require(URL(string: a.absoluteString + "#target"))
        first.openDocument(anchored)
        first.openDocument(b)
        first.goBack()
        try await wait(firstView, for: "alpha", scroll: { $0 > 2500 })
        first.goForward()
        try await wait(firstView, for: "beta", scroll: { $0 == 0 })
        try await wait(secondView, for: "beta", scroll: { $0 == 0 })
        #expect(first.window?.representedURL == b)
        #expect(second.window?.representedURL == b)
        #expect(first.window?.title == b.lastPathComponent)
        #expect(second.window?.title == b.lastPathComponent)

        let folder = directory.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let c = folder.appendingPathComponent("c.md")
        try "# Gamma".write(to: c, atomically: true, encoding: .utf8)
        first.loadTargetURL(folder)
        first.openDocument(b, preserveScroll: true)
        try await wait(firstView, for: "gamma")
        #expect(first.window?.representedURL == c)
        #expect(first.window?.title == c.lastPathComponent)
    }
}
