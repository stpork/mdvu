import AppKit
import Foundation
import Testing
import WebKit
@testable import mdvu

struct SharedRegressionTests {
    @Test func importsPreviousViewerLayoutOnlyOnce() throws {
        let previous = UUID().uuidString
        let current = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: current))
        defer {
            defaults.removePersistentDomain(forName: current)
            defaults.removePersistentDomain(forName: previous)
        }
        let frame = "NSWindow Frame mdvu.mainWindow.unzoomed"
        defaults.setPersistentDomain(["layout.fullWidth": true, "layout.sidebarVisible": true,
                                      "layout.fileNavigatorVisible": false, "other": true,
                                      frame: "20 40 800 600 0 0 1440 900 "], forName: previous)
        defaults.set(false, forKey: "layout.fullWidth")
        AppBundle.importLayoutPreferences(defaults, from: previous)
        #expect(!defaults.bool(forKey: "layout.fullWidth"))
        #expect(defaults.bool(forKey: "layout.sidebarVisible"))
        #expect(defaults.object(forKey: "layout.fileNavigatorVisible") as? Bool == false)
        #expect(defaults.string(forKey: frame) == "20 40 800 600 0 0 1440 900 ")
        #expect(defaults.object(forKey: "other") == nil)
        defaults.removeObject(forKey: "layout.sidebarVisible")
        AppBundle.importLayoutPreferences(defaults, from: previous)
        #expect(defaults.object(forKey: "layout.sidebarVisible") == nil)
        #expect(defaults.persistentDomain(forName: previous)?["layout.fullWidth"] as? Bool == true)
    }

    @Test func crlfFrontmatterAndTruncatedHeader() {
        for nl in ["\n", "\r\n"] {
            let source = "---\(nl)dialect: obsidian\(nl)---\(nl)[[Target]]"
            #expect(MarkdownPipeline(dialect: .generic, mermaid: false).render(source).dialect == .obsidian)
            #expect(MarkdownPipeline(dialect: .generic, mermaid: false).render(source).body.contains("Target.md"))
            #expect(!MarkdownPipeline(dialect: .generic, mermaid: false).render("---\(nl)").body.isEmpty)
        }
    }
    @Test func protectedRegionsAndWikiDestinations() {
        let pipeline = MarkdownPipeline(dialect: .obsidian, mermaid: false)
        let code = pipeline.render("`[[Target]]` and `{++literal++}`\n\n    $x$\n\n> ```text\n> [[Target]] $x$\n> ```").body
        #expect(code.contains("<code>[[Target]]</code>"))
        #expect(code.contains("{++literal++}"))
        #expect(!code.contains("math-inline"))
        let links = pipeline.render("[[Architecture Overview|Design]]\n\n![[assets/diagram light.png]]").body
        #expect(links.contains("href=\"Architecture%20Overview.md\""))
        #expect(links.contains("src=\"assets/diagram%20light.png\""))
        let math = pipeline.render("$a^b+c^d$ and $H~2~O$").body
        #expect(math.contains("a^b+c^d"))
        #expect(math.contains("H~2~O"))
        let html = pipeline.render("<a href=\"https://example.org/$a$\">link</a>").body
        #expect(html.contains("https://example.org/$a$"))
    }
    @Test func unmatchedMathIsBounded() {
        let source = String(repeating: "$a ", count: 32_000)
        let start = ContinuousClock.now
        let doc = MarkdownPipeline(dialect: .generic, mermaid: false).render(source)
        #expect(!doc.body.contains("math-inline"))
        #expect(start.duration(to: .now) < .seconds(5))
    }
    @Test func bridgePreservesNulAndOptions() throws {
        let bridge = MdvuCoreBridge.shared
        #expect(bridge.isAvailable)
        let source = "---\ndialect: obsidian\n---\n[[Target]]\n\0\n# After\n```mermaid\ngraph TD\nA-->B\n```"
        let result = try #require(bridge.renderBody(source: source, dialect: "generic", isDialectExplicit: false, enableDiagrams: false))
        #expect(result.body.contains("Target.md"))
        #expect(result.body.contains("After"))
        #expect(!result.body.contains("diagram-pending"))
    }
    @MainActor private func ready(_ view: WKWebView) async throws {
        for _ in 0..<100 {
            if let ok = try? await view.evaluateJavaScriptValue("typeof window.__mdvuInitArticle === 'function'"), ok as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        Issue.record("Document runtime failed to load")
    }
    @MainActor @Test func cspBlocksActiveMarkdownAndKeepsRuntime() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=cb=>setTimeout(cb,0)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        let html = HTMLDocument.make(body: "<link rel='stylesheet' href='data:text/css,%23audit-style%7Bcolor%3Argb(1%2C2%2C3)%7D'><p id='audit-style'>Styled</p><img src='data:,bad' onerror='window.auditExecuted=true'><svg onload='window.auditExecuted=true'></svg><iframe srcdoc=\"&lt;script&gt;parent.auditExecuted=true&lt;/script&gt;\"></iframe><script>window.auditExecuted=true</script><h1>Safe</h1>", title: "CSP", theme: .light)
        view.loadHTMLString(html, baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        try await Task.sleep(for: .milliseconds(100))
        let safe = try await view.evaluateJavaScriptValue("window.auditExecuted !== true && typeof window.__mdvuFind === 'object'")
        #expect(safe as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("getComputedStyle(document.getElementById('audit-style')).color") as? String == "rgb(1, 2, 3)")
    }
    @MainActor @Test func headingFragmentsAndBoundedSearchSurviveRepeatedEdits() async throws {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 600))
        let body = """
        <h1>İSTANBUL</h1><h1>ΟΣ</h1><h1>A<sup class="footnote-reference">1</sup></h1>
        <h1 id="percent%20id">Exact</h1><h2>My Header</h2>
        <a id="encoded" href="#percent%2520id">exact</a>
        <p>cross <em>format</em></p><p id="repeated">\(String(repeating: "row ", count: 10000))</p>
        """
        view.loadHTMLString(HTMLDocument.make(body: body, title: "Links", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        let result = try await view.evaluateJavaScriptValue("""
        (() => {
          const ids = [...document.querySelectorAll('h1,h2')].map(h=>h.id);
          const click = new MouseEvent('click',{bubbles:true,cancelable:true});
          document.getElementById('encoded').dispatchEvent(click);
          const exact = click.defaultPrevented && document.querySelector('#encoded').hash==='#percent%2520id';
          const fallback = window.__mdvuScrollToFragment('My Header',false);
          const find = window.__mdvuFind;
          const hits = find.search('row');
          const bounded = document.querySelectorAll('.find-match').length<=128;
          const last = find.previous().current;
          const first = find.next().current;
          const split = find.search('cross format').count;
          find.clear();
          const restored = document.querySelector('#repeated').textContent==='row '.repeat(10000);
          document.querySelector('#repeated').textContent='updated';
          const refreshed = find.search('updated').count;
          find.clear();
          return [ids.join('|'),exact,fallback,hits.count,bounded,last,first,split,restored,refreshed].join(',');
        })()
        """) as? String
        #expect(result == "istanbul|ος|a|percent%20id|my-header,true,true,10000,true,10000,1,1,true,1")
    }

    @MainActor @Test func findKeepsLongMixedTextIntactAroundTemporaryMarks() async throws {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        view.loadHTMLString(HTMLDocument.make(body: "<p id='mixed'>Search</p>", title: "Find", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        let intact = try await view.evaluateJavaScriptValue("""
        (()=>{
          const p=document.getElementById('mixed');
          const gap='a'.repeat(2047)+'🦊'+' αβ привет '.repeat(4000);
          const text='hit'+gap+'hit'+gap;
          p.textContent=text;
          const original=p.firstChild, find=window.__mdvuFind;
          const hits=find.search('hit');
          const pieces=[...p.childNodes].filter(n=>n.nodeType===Node.TEXT_NODE);
          const bounded=pieces.every(n=>n.length<=2048 && !/[\\uD800-\\uDFFF]/u.test(n.data));
          const current=find.previous().current;
          const highlighted=p.querySelector('.find-current')===p.querySelectorAll('mark')[1];
          const same=p.textContent===text;
          find.clear();
          return hits.count===2 && current===2 && highlighted && bounded && same
            && p.childNodes.length===1 && p.firstChild===original && original.data===text;
        })()
        """)
        #expect(intact as? Bool == true)
    }

    @MainActor @Test func articleReplacementReleasesObserversAndPreservesIDs() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(source: """
            window.requestAnimationFrame=cb=>setTimeout(cb,0);
            window.auditObservers=[];
            const NativeIO=window.IntersectionObserver;
            window.IntersectionObserver=class extends NativeIO {
                constructor(cb,o){super(cb,o);this.targets=new Set;window.auditObservers.push(this)}
                observe(t){this.targets.add(t);super.observe(t)}
                unobserve(t){this.targets.delete(t);super.unobserve(t)}
                disconnect(){this.targets.clear();super.disconnect()}
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.loadHTMLString(HTMLDocument.make(body: "<h1>Start</h1>", title: "Replace", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        let result = try await view.evaluateJavaScriptValue("""
            (()=>{
                for(let i=0;i<20;i++){
                    window.__mdvuDisposeArticle();
                    document.querySelector('article').innerHTML='<h1 id="custom">A</h1><h2>foo -</h2><h2><img alt="alt"></h2><div style="height:100000px"></div><pre><code>text</code></pre>';
                    window.__mdvuInitArticle();
                }
                window.__mdvuInitArticle();
                return {custom:document.getElementById('custom')!==null,foo:document.getElementById('foo--')!==null,alt:document.getElementById('alt')!==null,leaks:window.auditObservers.flatMap(o=>[...o.targets]).filter(t=>!t.isConnected).length,ids:[...document.querySelectorAll('article h1,article h2')].map(h=>h.id)};
            })()
            """)
        let facts = try #require(result as? [String: Any])
        #expect(facts["custom"] as? Bool == true)
        #expect(facts["foo"] as? Bool == true)
        #expect(facts["alt"] as? Bool == true)
        #expect(facts["leaks"] as? Int == 0)
    }
    @MainActor @Test func standaloneIncludesWorkingMathRuntime() async throws {
        let pipeline = MarkdownPipeline(dialect: .github, mermaid: false)
        let body = pipeline.render("$x^2$\n\n<div style='height:6000px'></div>\n\n$$\\int_0^1 x^2 dx$$").body
        let html = HTMLDocument.make(body: body, title: "Math", theme: .light, embedEngines: true)
        #expect(html.utf8.count > 200_000)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.loadHTMLString(html, baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuRenderMath(); true")
        let rendered = try await view.evaluateJavaScriptValue("document.querySelector('.math-rendered math') !== null")
        #expect(rendered as? Bool == true)
        let visible = try await view.evaluateJavaScriptValue("""
            (()=>{
                const block=document.querySelector('.math-display'),math=block.querySelector('math'),text=math.textContent;
                block.id='far-math';
                window.__mdvuScrollToFragment('far-math',false);
                document.documentElement.style.fontSize='32px';
                block.scrollIntoView({block:'center',behavior:'instant'});
                const rect=math.getBoundingClientRect(),box=block.getBoundingClientRect();
                return math===block.querySelector('math')&&math.textContent===text&&rect.width>0&&rect.height>0&&rect.bottom>0&&rect.top<innerHeight&&box.height>=rect.height-1;
            })()
            """)
        #expect(visible as? Bool == true)
    }
}

extension SharedRegressionTests {
    @MainActor @Test(arguments: [false, true])
    func mathRenderingRecoversAfterAnErrorPage(previouslyLoadedMath: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first.md"), second = directory.appendingPathComponent("second.md")
        let missing = directory.appendingPathComponent("missing.md")
        try "# First\n\n$x^2$".write(to: first, atomically: true, encoding: .utf8)
        try "# Second\n\n$y^2$".write(to: second, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController(url: previouslyLoadedMath ? first : missing, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { controller.close() }
        func findWebView(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            return view.subviews.lazy.compactMap(findWebView).first
        }
        let web = try #require(controller.window?.contentView.flatMap(findWebView))
        func waitFor(_ script: String) async throws -> Bool {
            for _ in 0..<200 {
                if (try? await web.evaluateJavaScriptValue(script)) as? Bool == true { return true }
                try await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        if previouslyLoadedMath {
            #expect(try await waitFor("!!document.querySelector('.math-rendered math')"))
            _ = try await web.evaluateJavaScriptValue("window.auditKatex = window.katex; true")
            controller.openDocument(missing)
        }
        #expect(try await waitFor("document.querySelector('h1')?.textContent.includes('Unable to open document') === true"))
        controller.openDocument(second)
        #expect(try await waitFor("document.querySelector('h1')?.textContent.includes('Second') === true && !!document.querySelector('.math-rendered math')"))
        if previouslyLoadedMath {
            #expect(try await web.evaluateJavaScriptValue("!!window.auditKatex && window.katex === window.auditKatex") as? Bool == true)
        }
    }

    @MainActor @Test func documentNavigationReusesRuntimeAndBlocksScriptNavigation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first.md"), second = directory.appendingPathComponent("second.md")
        try "# First".write(to: first, atomically: true, encoding: .utf8)
        try "# Second".write(to: second, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController(url: first, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { controller.close() }
        func findWebView(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            return view.subviews.lazy.compactMap(findWebView).first
        }
        let web = try #require(controller.window?.contentView.flatMap(findWebView))
        for _ in 0..<150 {
            if !web.isLoading, let text = try? await web.evaluateJavaScriptValue("document.querySelector('article h1')?.textContent"), (text as? String)?.contains("First") == true { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        _ = try await web.evaluateJavaScriptValue("window.auditRetained = 42; true")
        controller.openDocument(second)
        var changed = false
        for _ in 0..<150 {
            if let text = try? await web.evaluateJavaScriptValue("document.querySelector('article h1')?.textContent"), (text as? String)?.contains("Second") == true { changed = true; break }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(changed)
        #expect(try await web.evaluateJavaScriptValue("window.auditRetained") as? Int == 42)
        let original = web.url
        _ = try? await web.evaluateJavaScriptValue("location.href='data:text/html,<h1>Untrusted navigation</h1>'; true")
        try await Task.sleep(for: .milliseconds(100))
        #expect(web.url == original)
    }
}

extension SharedRegressionTests {
    @MainActor @Test func offlineDiagramEnginesWorkUnderDocumentPolicy() async throws {
        let markdown = """
        ```mermaid
        graph TD
        A-->B
        ```

        ```plantuml
        Alice -> Bob: Hello
        ```

        ```plantuml
        @startuml
        !include <C4/C4_Context>
        Person(reader, "Reader")
        System(viewer, "Viewer")
        Rel(reader, viewer, "Opens")
        @enduml
        ```

        ```puml
        @startuml
        !include <archimate/Archimate>
        Application_Component(app, "MDVu")
        @enduml
        ```

        ```plantuml
        ' Preamble before the DOT block.
        @startdot
        digraph G {
          a [label=<
            <TABLE><TR><TD>DOT label</TD></TR></TABLE>
        >];
        }
        @enddot
        ' Comment after the DOT block.
        ```

        ```zenuml
        Viewer.open() { Parser.parse() }
        ```
        """
        let body = MarkdownPipeline(dialect: .github, mermaid: true).render(markdown).body
        let html = HTMLDocument.make(body: body, title: "Offline engines", theme: .light, embedEngines: true)
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=cb=>setTimeout(cb,0)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(WKUserScript(source: "window.scriptErrors=[];addEventListener('error',e=>scriptErrors.push(e.message));", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0,y: 0,width: 900,height: 700), configuration: configuration)
        // Exported standalone HTML has a file origin. A nil base gives WebKit an
        // opaque origin where ZenUML's localStorage access is forbidden.
        view.loadHTMLString(html, baseURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
        defer { view.stopLoading() }
        try await ready(view)
        _ = try await view.callAsyncJavaScript("await Promise.all([window.__mdvuRenderDiagrams({all:true}),window.__mdvuRenderDiagrams({all:true}),window.__mdvuRenderDiagrams({all:true})]); return true", arguments: [:], in: nil, contentWorld: .page)
        var count = 0
        for _ in 0..<200 {
            count = (try? await view.evaluateJavaScriptValue("[...document.querySelectorAll('figure.diagram')].filter(n=>window.__mdvuHasDiagramSVG?.(n)).length")) as? Int ?? 0
            if count == 6 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let diagnostics = try? await view.evaluateJavaScriptValue("JSON.stringify({scriptErrors:window.scriptErrors,runtime:!!window.mermaid,plantuml:typeof PlantUML,plantumlRender:typeof window.PlantUML?.renderToString,pending:[...document.querySelectorAll('figure.diagram')].map(n=>({renderer:n.dataset.renderer,classes:n.className})),error:window.__mdvuMermaidError,frames:[...document.querySelectorAll('iframe')].map(f=>({src:f.srcdoc.length,url:f.contentDocument?.URL}))})")
        #expect(count == 6, "\(String(describing: diagnostics))")
        let errors = try await view.evaluateJavaScriptValue("[...document.querySelectorAll('.diagram-error')].map(n=>n.textContent).join(' | ')")
        #expect(errors as? String == "")
        let found = try await view.evaluateJavaScriptValue("window.__mdvuFind.search('Hello').count")
        #expect(found as? Int == 1)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear(); true")
    }
}

extension SharedRegressionTests {
    @MainActor @Test func readingAnchorMeasuresAfterLayoutWithoutAResize() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            // Drive the two rendering phases explicitly; detached test WebViews
            // have no display clock. DOM geometry still comes from real WebKit.
            window.anchorFrames=[];window.observers=[];window.beforeLayoutReads=0;let inFrame=false;
            Object.defineProperty(document,'visibilityState',{get:()=> 'visible'});
            window.requestAnimationFrame=callback=>anchorFrames.push(callback);
            window.flushFrames=()=>{inFrame=true;try{anchorFrames.splice(0).forEach(cb=>cb(performance.now()))}finally{inFrame=false}};
            window.ResizeObserver=class {
                constructor(callback){this.callback=callback;this.targets=new Set();observers.push(this)}
                observe(target){this.targets.add(target)} unobserve(target){this.targets.delete(target)} disconnect(){this.targets.clear()}
            };
            window.flushLayout=()=>observers.forEach(observer=>{const entries=[...observer.targets].map(target=>({target,contentRect:{width:target.clientWidth,height:target.clientHeight}}));if(entries.length)observer.callback(entries)});
            const bounds=Element.prototype.getBoundingClientRect;
            Element.prototype.getBoundingClientRect=function(...args){if(inFrame)beforeLayoutReads++;return bounds.apply(this,args)};
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString(HTMLDocument.make(body: "<div id='mdvu-main-content' style='height:500px;overflow:auto'><article><h2>Reading</h2><p style='height:4000px'>Keep this paragraph in view</p></article></div>", title: "Post-layout anchor", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        try await ready(view)
        let facts = try await view.evaluateJavaScriptValue("""
            (()=>{
                const scroller=document.getElementById('mdvu-main-content'),article=scroller.querySelector('article'),paragraph=article.querySelector('p');
                scroller.scrollTop=250;
                const before=paragraph.getBoundingClientRect().top,height=scroller.clientHeight,token=window.__mdvuCaptureReadingAnchor();
                article.style.paddingTop='200px';window.__mdvuRestoreReadingAnchor(token);
                flushFrames();flushLayout();const firstDrift=Math.abs(paragraph.getBoundingClientRect().top-before);
                article.style.paddingTop='350px';flushFrames();flushLayout();const secondDrift=Math.abs(paragraph.getBoundingClientRect().top-before);
                window.dispatchEvent(new WheelEvent('wheel'));flushFrames();
                return {reads:beforeLayoutReads,unchangedSize:scroller.clientHeight===height,firstDrift,secondDrift,pending:observers.some(observer=>observer.targets.has(scroller))};
            })()
            """)
        let payload = try #require(facts as? [String: Any])
        #expect(payload["reads"] as? Int == 0, "\(payload)")
        #expect(payload["unchangedSize"] as? Bool == true)
        #expect(payload["pending"] as? Bool == false)
        #expect((payload["firstDrift"] as? Double ?? 100) < 2, "\(payload)")
        #expect((payload["secondDrift"] as? Double ?? 100) < 2, "\(payload)")
    }

    @MainActor @Test func readingShortcutsAndLayoutAnchorUseTheActiveScroller() async throws {
        let configuration = WKWebViewConfiguration()
        if #available(macOS 14.0, *) { configuration.preferences.inactiveSchedulingPolicy = .none }
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=cb=>setTimeout(cb,0)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        view.loadHTMLString(HTMLDocument.make(body: "<h1>Start</h1><p style='height:4000px'>Long content</p><h2>End</h2><input id='editor'>", title: "Reading controls", theme: .light), baseURL: nil)
        defer { view.stopLoading(); window.close() }
        try await ready(view)
        let facts = try await view.callAsyncJavaScript("""
            const pause=()=>new Promise(r=>setTimeout(r,50));
            const settle=async token=>{for(let n=0;n<100&&window.__mdvuReadingAnchorSettled!==token;n++)await pause()};
            const key=(target,name)=>target.dispatchEvent(new KeyboardEvent('keydown',{key:name,bubbles:true,cancelable:true}));
            // End follows deferred layout over several frames. A fixed timer can
            // expire before those frames run on a busy/background CI WebView.
            const reachEnd=async change=>{
                const previous=window.__mdvuReadingEdgeSettled;
                key(window,'End');if(change)requestAnimationFrame(change);
                for(let n=0;n<100&&window.__mdvuReadingEdgeSettled===previous;n++)await pause();
                if(window.__mdvuReadingEdgeSettled===previous)throw new Error('End did not finish following layout');
            };
            const result={};
            await reachEnd();
            result.documentEnd=document.scrollingElement.scrollHeight-innerHeight-scrollY<3;
            key(window,'Home');await pause();result.documentHome=scrollY<2;
            await reachEnd(()=>document.querySelector('article>p').style.height='5500px');
            result.endFollowsLayout=document.scrollingElement.scrollHeight-innerHeight-scrollY<3;
            key(window,'Home');await pause();
            const scroller=document.createElement('div');scroller.id='mdvu-main-content';scroller.style.cssText='height:500px;overflow:auto';
            const article=document.querySelector('article');article.replaceWith(scroller);scroller.append(article);
            await reachEnd();result.nestedEnd=scroller.scrollHeight-scroller.clientHeight-scroller.scrollTop<3;
            key(document.getElementById('editor'),'Home');await pause();result.editorUnaffected=scroller.scrollTop>3000;
            key(window,'Home');await pause();result.nestedHome=scroller.scrollTop<2;
            scroller.scrollTop=250;
            const token=window.__mdvuCaptureReadingAnchor();
            const paragraph=article.querySelector('p'),before=paragraph.getBoundingClientRect().top;
            article.style.paddingTop='200px';window.__mdvuRestoreReadingAnchor(token);await settle(token);
            result.anchorStable=Math.abs(paragraph.getBoundingClientRect().top-before)<2;
            const deferred=window.__mdvuCaptureReadingAnchor(),started=performance.now();let shifted;const capturedTop=paragraph.getBoundingClientRect().top;
            // Use the same frame scheduler as deferred layout. A background timer
            // can fire after the anchor's bounded observation period on CI WebKit.
            requestAnimationFrame(()=>requestAnimationFrame(()=>{article.style.paddingTop='350px';shifted=performance.now()-started}));window.__mdvuRestoreReadingAnchor(deferred);
            await settle(deferred);
            result.anchorFollowsDeferredLayout=Math.abs(paragraph.getBoundingClientRect().top-before)<2;
            const deferredState={top:paragraph.getBoundingClientRect().top,scroll:scroller.scrollTop,elapsed:performance.now()-started,settled:window.__mdvuReadingAnchorSettled,overflow:getComputedStyle(scroller).overflowAnchor};
            const interrupted=window.__mdvuCaptureReadingAnchor();
            article.style.paddingTop='400px';
            window.dispatchEvent(new WheelEvent('wheel'));scroller.scrollTop=800;
            window.__mdvuRestoreReadingAnchor(interrupted);await pause();
            result.userScrollCancelsAnchor=Math.abs(scroller.scrollTop-800)<2;
            return {checks:result,diagnostic:{before,capturedTop,deferredState,after:paragraph.getBoundingClientRect().top,elapsed:performance.now()-started,shifted,deferred,settled:window.__mdvuReadingAnchorSettled,scroll:scroller.scrollTop,overflow:getComputedStyle(scroller).overflowAnchor}};
            """, arguments: [:], in: nil, contentWorld: .page)
        let payload = try #require(facts as? [String: Any])
        let checks = try #require(payload["checks"] as? [String: Bool])
        #expect(checks.count == 9)
        #expect(checks.values.allSatisfy { $0 }, "\(payload)")
    }
}

extension SharedRegressionTests {
    @MainActor @Test func nativeZoomAppliesTheLatestValueAndKeepsTheReadingPosition() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try (0..<100).map { "## Section \($0)\n\nA paragraph to keep in view.\n\n" }.joined().write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let controller = DocumentWindowController(url: file, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { controller.close() }
        func webView(in view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            return view.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        controller.showWindow(nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let web = try #require(controller.window?.contentView.flatMap { webView(in: $0) })
        for _ in 0..<150 {
            if !web.isLoading, let ready = try? await web.evaluateJavaScriptValue("!!window.__mdvuCaptureReadingAnchor"), ready as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        _ = try await web.evaluateJavaScriptValue("""
            window.requestAnimationFrame = cb => setTimeout(() => cb(performance.now()), 16);
            document.documentElement.style.scrollBehavior = 'auto';
            window.auditRuntime = 42;
            window.auditTarget = document.querySelectorAll('h2')[20];
            window.auditTarget.scrollIntoView({block: 'center', behavior: 'instant'});
            true
            """)
        // A hit test may still see the pre-layout position of a lazy block.
        // Require two centred samples of this heading, without changing its ID
        // or running a second hit test inside the native capture operation.
        var centeredSamples = 0
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(20))
            let centered = try await web.evaluateJavaScriptValue("""
                (() => {
                    const el = window.auditTarget;
                    const rect = el.getBoundingClientRect();
                    if (Math.abs(rect.top + rect.height / 2 - innerHeight / 2) <= 2 &&
                        document.elementFromPoint(innerWidth / 2, innerHeight / 2)?.closest('h2') === el) {
                        return true;
                    }
                    el.scrollIntoView({block: 'center', behavior: 'instant'});
                    return false;
                })()
                """)
            centeredSamples = centered as? Bool == true ? centeredSamples + 1 : 0
            if centeredSamples == 2 { break }
        }
        try #require(centeredSamples == 2)
        let position = "window.auditTarget.getBoundingClientRect().top / innerHeight"
        let before = try #require(try await web.evaluateJavaScriptValue(position) as? Double)
        let previousToken = try #require(try await web.evaluateJavaScriptValue("window.__mdvuReadingAnchorSettled || 0") as? Int)
        controller.applyPageZoom(1.1)
        controller.applyPageZoom(1.2)
        controller.applyPageZoom(1.5)
        for _ in 0..<100 where abs(web.pageZoom - 1.5) > 0.001 { try await Task.sleep(for: .milliseconds(20)) }
        var restored = false
        for _ in 0..<100 {
            if try await web.evaluateJavaScriptValue("window.__mdvuReadingAnchorSettled > \(previousToken)") as? Bool == true {
                restored = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(restored)
        #expect(abs(web.pageZoom - 1.5) < 0.001)
        #expect(abs(controller.effectiveZoom - 1.5) < 0.001)
        let after = try #require(try await web.evaluateJavaScriptValue(position) as? Double)
        #expect(abs(after - before) < 0.02, "Heading moved from \(before) to \(after)")
        #expect(try await web.evaluateJavaScriptValue("window.auditRuntime") as? Int == 42)
    }
}

extension SharedRegressionTests {
    @MainActor @Test func consumingTheStartupWebViewDoesNotKeepAnotherHiddenRenderer() async throws {
        WebKitPrewarmer.prewarm()
        let view = try #require(WebKitPrewarmer.takePrewarmedWebView())
        defer { view.stopLoading() }
        await Task.yield()
        #expect(WebKitPrewarmer.takePrewarmedWebView() == nil)
    }
}

extension SharedRegressionTests {
    @MainActor @Test func fileDocumentKeepsRelativeAndParentImages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdvu-images-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = "<svg xmlns='http://www.w3.org/2000/svg' width='12' height='12'><rect width='12' height='12' fill='red'/></svg>"
        try image.write(to: root.appendingPathComponent("parent.svg"), atomically: true, encoding: .utf8)
        try image.write(to: folder.appendingPathComponent("local.svg"), atomically: true, encoding: .utf8)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        // loadHTMLString cannot grant file access to local/parent images.
        let page = root.appendingPathComponent("render.html")
        try HTMLDocument.make(body: "<img src='local.svg'><img src='../parent.svg'>", title: "Images", theme: .light, baseURL: folder).write(to: page, atomically: true, encoding: .utf8)
        view.loadFileURL(page, allowingReadAccessTo: root)
        defer { view.stopLoading() }
        var loaded = false
        for _ in 0..<100 {
            loaded = (try? await view.evaluateJavaScriptValue("document.images.length===2 && [...document.images].every(i=>i.complete&&i.naturalWidth===12)")) as? Bool == true
            if loaded { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(loaded)
    }
}

extension SharedRegressionTests {
    @MainActor @Test func resizingTheWindowKeepsSidebarWidths() async throws {
        let sidebarPreference = UserDefaults.standard.object(forKey: "layout.sidebarVisible")
        defer { UserDefaults.standard.set(sidebarPreference, forKey: "layout.sidebarVisible") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try "# Sidebar\n\nContent".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let controller = DocumentWindowController(url: file, directoryMode: false, options: .default, profiler: StartupProfiler())
        defer { controller.close() }
        controller.showWindow(nil)
        if !controller.isSidebarVisible { controller.toggleContents(nil) }
        let window = try #require(controller.window)
        let split = try #require(window.contentView?.subviews.compactMap { $0 as? NSSplitView }.first)
        try await Task.sleep(for: .milliseconds(300))
        let initial = split.arrangedSubviews[0].frame.width
        for width: CGFloat in [1440, 900, 1280] {
            window.setContentSize(NSSize(width: width, height: 760))
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
            #expect(abs(split.arrangedSubviews[0].frame.width - initial) < 2)
        }
    }
}
