import Foundation
import Testing
import WebKit
@testable import mdvu

@MainActor struct DiagramRenderingTests {
    @Test func onlyLeadingUncachedDiagramsPrepareTheRenderer() {
        let pending = #"<figure class="diagram diagram-pending" data-renderer="mermaid">"#
        let cached = pending.replacingOccurrences(of: "diagram-pending", with: "diagram-rendered")
        #expect(DiagramRenderingService.leadingRenderer(in: "<p>text</p>") == nil)
        #expect(DiagramRenderingService.leadingRenderer(in: cached) == nil)
        #expect(DiagramRenderingService.leadingRenderer(in: cached + pending) == "mermaid")
        #expect(DiagramRenderingService.leadingRenderer(in: pending.replacingOccurrences(of: "mermaid", with: "plantuml")) == "plantuml")
        #expect(DiagramRenderingService.leadingRenderer(in: String(repeating: "文", count: 800) + pending) == nil)
    }

    @Test func unusedPreparedRendererExpires() async throws {
        let service = DiagramRenderingService(idleDelay: 0.05)
        service.prepare("mermaid")
        #expect(service.hasRenderer)
        for _ in 0..<100 where service.hasRenderer { try await Task.sleep(for: .milliseconds(25)) }
        #expect(!service.hasRenderer)
    }

    @Test func aDifferentFirstJobUsesItsOwnEngine() async throws {
        let service = DiagramRenderingService(idleDelay: 0.05), owner = UUID()
        defer { service.cancel(owner: owner) }
        service.prepare("plantuml")
        var reply: [String: Any]?
        service.submit(owner: owner, request: ["id": "first", "renderer": "mermaid", "source": "graph TD; A-->B"]) { reply = $0 }
        for _ in 0..<400 where reply == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(reply?["error"] == nil)
        #expect((reply?["svg"] as? String)?.contains("<svg") == true)
    }

    @Test func diagramVisibilityUsesIntersectionSnapshotAndBatchesRetentionGeometry() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.observers=[];
            window.IntersectionObserver=class {
                constructor(callback,options){this.callback=callback;this.margin=options?.rootMargin;this.root=options?.root;window.observers.push(this)}
                observe(){} unobserve(){} disconnect(){}
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let figure = "<figure class='diagram diagram-rendered' style='margin:0;padding:0;height:50px'><svg xmlns='http://www.w3.org/2000/svg' width='100' viewBox='0 0 100 50'><text>Diagram</text></svg></figure>"
        let html = HTMLDocument.make(body: figure + figure, title: "Visibility", theme: .light)
            .replacingOccurrences(of: "<article>", with: "<main id='mdvu-main-content' style='height:600px;overflow:auto'><article>")
            .replacingOccurrences(of: "</article>", with: "</article></main>")
        view.loadHTMLString(html, baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("document.querySelectorAll('.diagram-content').length===2") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("observers.every(o=>o.root===document.getElementById('mdvu-main-content'))") as? Bool == true)
        _ = try await view.evaluateJavaScriptValue("""
            window.operations=[];
            const bounds=Element.prototype.getBoundingClientRect;
            Element.prototype.getBoundingClientRect=function(){if(this.matches('figure'))operations.push('read');return bounds.call(this)};
            const html=Object.getOwnPropertyDescriptor(ShadowRoot.prototype,'innerHTML');
            Object.defineProperty(ShadowRoot.prototype,'innerHTML',{get:html.get,set(value){operations.push('mount');html.set.call(this,value)}});
            const replace=ShadowRoot.prototype.replaceChildren;
            ShadowRoot.prototype.replaceChildren=function(...nodes){operations.push('unmount');return replace.apply(this,nodes)};
            const entries=[...document.querySelectorAll('figure')].map(target=>({target,isIntersecting:true}));
            observers.find(o=>o.margin==='400px 0px').callback(entries);true
            """)
        #expect(try await view.evaluateJavaScriptValue("operations.join(',')") as? String == "mount,mount")
        _ = try await view.evaluateJavaScriptValue("operations=[];observers.find(o=>o.margin==='400px 0px').callback(entries);true")
        #expect(try await view.evaluateJavaScriptValue("operations.length") as? Int == 0)
        // Stale leave notifications must not remove a diagram which moved back into view.
        _ = try await view.evaluateJavaScriptValue("operations=[];entries.forEach(e=>e.isIntersecting=false);observers.find(o=>o.margin==='800px 0px').callback(entries);true")
        #expect(try await view.evaluateJavaScriptValue("operations.join(',')") as? String == "read,read")
        _ = try await view.evaluateJavaScriptValue("operations=[];document.querySelector('article').style.marginTop='10000px';observers.find(o=>o.margin==='800px 0px').callback(entries);true")
        #expect(try await view.evaluateJavaScriptValue("operations.join(',')") as? String == "read,read,unmount,unmount")
        #expect(try await view.evaluateJavaScriptValue("[...document.querySelectorAll('.diagram-content')].every(n=>!n.shadowRoot.firstChild)") as? Bool == true)
        _ = try await view.evaluateJavaScriptValue("operations=[];observers.find(o=>o.margin==='800px 0px').callback(entries);true")
        #expect(try await view.evaluateJavaScriptValue("operations.length") as? Int == 0)
    }

    private func controlledIntersections() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.observers=[];
            window.IntersectionObserver=class {
                constructor(callback){this.callback=callback;this.targets=new Set;observers.push(this)}
                observe(target){this.targets.add(target)} unobserve(target){this.targets.delete(target)} disconnect(){this.targets.clear()}
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        return configuration
    }

    @Test func pendingDiagramDoesNotDiscardItsIntersectionNotification() async throws {
        let configuration = controlledIntersections()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.jobs=[];
            window.__mdvuNativeDiagramTransport={post:job=>jobs.push(job),cancel:()=>{}};
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString(HTMLDocument.make(body: "<figure class='diagram diagram-pending' data-renderer='mermaid'><pre>graph TD; A--&gt;B</pre></figure>", title: "Intersection", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("typeof window.__mdvuRenderDiagrams==='function'&&observers.some(o=>o.targets.has(document.querySelector('figure')))") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        _ = try await view.evaluateJavaScriptValue("""
            const target=document.querySelector('figure');
            target.getBoundingClientRect=()=>{throw Error('Deferred layout invalidated the enter notification')};
            // The old article's key still belongs to light while a dark reload is in flight.
            target.dataset.diagramTheme='light';
            document.documentElement.dataset.theme='dark';
            observers.find(o=>o.targets.has(target)).callback([{target,isIntersecting:true}]);true
            """)
        #expect(try await view.evaluateJavaScriptValue("jobs.length") as? Int == 1)
        #expect(try await view.evaluateJavaScriptValue("jobs[0].dark") as? Bool == false)
    }

    @Test func snapshotWaitsForVisibleDiagramEvenWithoutIntersectionDelivery() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.IntersectionObserver=class { observe(){} unobserve(){} disconnect(){} };
            window.requestAnimationFrame=callback=>setTimeout(callback, 0);
            window.__mdvuNativeDiagramTransport={
                post:({id})=>setTimeout(()=>window.__mdvuDiagramResult({
                    id, svg:"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 50'><text>Ready</text></svg>"
                }), 50),
                cancel:()=>{}
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let figure = "<figure class='diagram diagram-pending' data-renderer='mermaid'><pre>A--&gt;B</pre></figure>"
        let changingLayout = "<div id='layout' style='height:8000px'><img id='late' src='data:image/svg+xml,%3Csvg%20xmlns=%22http://www.w3.org/2000/svg%22/%3E' width='10' height='10' loading='lazy' style='position:absolute;top:7500px'></div>"
        view.loadHTMLString(HTMLDocument.make(
            body: changingLayout + figure + "<div style='height:10000px'></div>" + figure,
            title: "Snapshot", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScriptValue("typeof window.__mdvuPrepareSnapshot==='function'")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let result = try await view.callAsyncJavaScript("""
            const image = document.getElementById('late');
            image.decode = () => new Promise(resolve => setTimeout(() => {
                document.getElementById('layout').style.height = '10px';
                resolve();
            }, 50));
            const remote = document.createElement('img');
            remote.loading = 'lazy';
            remote.src = 'https://example.invalid/snapshot.png';
            remote.style.cssText = 'position:absolute;top:20000px';
            let decodedRemote = false;
            remote.decode = () => { decodedRemote = true; return Promise.resolve(); };
            const stalled = document.createElement('img');
            stalled.src = image.src;
            stalled.decode = () => new Promise(() => {});
            document.querySelector('article').append(remote, stalled);

            await window.__mdvuPrepareSnapshot();
            const [visible, offscreen] = document.querySelectorAll('figure');
            return visible.querySelector('.diagram-content').shadowRoot.querySelector('svg').textContent === 'Ready'
                && offscreen.classList.contains('diagram-pending')
                && !decodedRemote && remote.loading === 'lazy';
            """, arguments: [:], in: nil, contentWorld: .page)
        #expect(result as? Bool == true)
    }

    @Test func articleInitializationDefersDiagramGeometryUntilIntersection() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.__mdvuNativeDiagramTransport={post:()=>{},cancel:()=>{}};
            const measure=Element.prototype.getBoundingClientRect;
            let initializing=false;
            Element.prototype.getBoundingClientRect=function(...args){
                if(initializing)window.initializationGeometryReads++;
                return measure.apply(this,args);
            };
            document.addEventListener('DOMContentLoaded',()=>{
                window.initializationGeometryReads=0;initializing=true;
                try{window.__mdvuInitArticle()}finally{initializing=false}
            });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let diagrams = String(repeating: "<figure class='diagram diagram-pending' data-renderer='mermaid'><pre>graph TD; A--&gt;B</pre></figure>", count: 20)
        view.loadHTMLString(HTMLDocument.make(body: "<h1>Reading</h1><div style='height:10000px'></div>" + diagrams, title: "Deferred geometry", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("typeof window.initializationGeometryReads==='number'") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("window.initializationGeometryReads") as? Int == 0)
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.diagram-pending').length") as? Int == 20)
    }

    @Test func headingContainmentPreservesMarkupLinksAndRepeatedInitialization() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.loadHTMLString(HTMLDocument.make(body: "<h2 id='reading'>Read <em id='original'>Åä 中文</em> <code>needle</code></h2>", title: "Heading", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("!!document.querySelector('.mdvu-heading-content')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('.mdvu-heading-content').textContent") as? String == "Read Åä 中文 needle")
        _ = try await view.evaluateJavaScriptValue("window.originalHeadingChild=document.getElementById('original');window.__mdvuInitArticle();window.__mdvuInitArticle();true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-heading-content').length") as? Int == 1)
        #expect(try await view.evaluateJavaScriptValue("document.getElementById('original')===window.originalHeadingChild") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('h2>.heading-anchor').getAttribute('href')") as? String == "#reading")
        #expect(try await view.evaluateJavaScriptValue("(() => {const a=document.querySelector('.heading-anchor'),r=a.getBoundingClientRect();return document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)===a})()") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("window.__mdvuFind.search('needle').count") as? Int == 1)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear();true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('.mdvu-heading-content').textContent") as? String == "Read Åä 中文 needle")
    }

    @Test func windowsTOCTreeMatchesNativeOutlineKeyboardAndExpansion() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: ResourceLoader.tocTreeJavaScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString("<html><body><nav id='tree'></nav></body></html>", baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 where view.isLoading { try await Task.sleep(for: .milliseconds(25)) }
        _ = try await view.evaluateJavaScriptValue("""
            window.selected=[];
            window.__mdvuBuildTOCTree(document.getElementById('tree'),[
              {id:'root',title:'Root',level:1},{id:'child',title:'Child',level:2},
              {id:'grandchild',title:'<img src=x onerror=alert(1)>',level:3},{id:'sibling',title:'Sibling',level:1}
            ],{indentation:16,expandAllLimit:2},id=>selected.push(id));
            window.key=(id,key)=>document.querySelector('[data-id="'+id+'"]').dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));true
            """)
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('[data-id=child]').getAttribute('aria-expanded')") as? String == "false")
        #expect(try await view.evaluateJavaScriptValue("!!document.querySelector('img')") as? Bool == false)
        _ = try await view.evaluateJavaScriptValue("key('root','ArrowLeft');true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('[data-id=root]').getAttribute('aria-expanded')") as? String == "false")
        _ = try await view.evaluateJavaScriptValue("key('root','ArrowRight');key('root','ArrowDown');key('child','ArrowRight');key('child','ArrowRight');true")
        #expect(try await view.evaluateJavaScriptValue("selected.at(-1)") as? String == "grandchild")
        _ = try await view.evaluateJavaScriptValue("""
            const toggle=document.querySelector('[data-id=root] .toc-expander');
            toggle.click();true
            """)
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('[tabindex=\"0\"]').dataset.id") as? String == "root")
        #expect(try await view.evaluateJavaScriptValue("selected.at(-1)") as? String == "grandchild")
        _ = try await view.evaluateJavaScriptValue("toggle.click();true")
        _ = try await view.evaluateJavaScriptValue("key('grandchild','ArrowLeft');key('child','Home');key('root','End');true")
        #expect(try await view.evaluateJavaScriptValue("selected.at(-1)") as? String == "sibling")
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('[tabindex=\"0\"]').length") as? Int == 1)
    }

    @Test func deferredSyntaxColoringPreservesCurrentAndFutureFindHits() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: controlledIntersections())
        let block = "<pre><code class='language-js'>const needle = 3;</code></pre>"
        let body = "<div style='height:5000px'></div>" + block + "<p>" + String(repeating: "needle ", count: 128) + "</p>" + block
        view.loadHTMLString(HTMLDocument.make(body: body, title: "Find", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("!!window.observers?.some(o=>o.targets.has(document.querySelector('code')))") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        _ = try await view.evaluateJavaScriptValue("""
            const [code,later]=document.querySelectorAll('code');
            const observer=observers.find(o=>o.targets.has(code));
            const enter=()=>observer.callback([...observer.targets].map(target=>({target,isIntersecting:true})));
            window.__mdvuFind.search('needle');enter();true
            """)
        #expect(try await view.evaluateJavaScriptValue("code.querySelector('.find-current')?.textContent") as? String == "needle")
        #expect(try await view.evaluateJavaScriptValue("window.__mdvuFind.previous();later.querySelector('.find-current')?.textContent") as? String == "needle")
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear();enter();true")
        #expect(try await view.evaluateJavaScriptValue("code.querySelector('.tok-keyword')?.textContent") as? String == "const")
        #expect(try await view.evaluateJavaScriptValue("code.textContent") as? String == "const needle = 3;")
    }

    @Test func clearingFindReleasesCodeThatLeftTheViewportDuringSearch() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: controlledIntersections())
        let source = String(repeating: "line of code\n", count: 5200) + "needle"
        let body = "<pre><code class='language-text'>\(source)</code></pre>"
        view.loadHTMLString(HTMLDocument.make(body: body, title: "Virtual code", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("!!document.querySelector('.mdvu-code-virtual')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        _ = try await view.evaluateJavaScriptValue("""
            window.__mdvuFind.search('needle');
            const chunk=document.querySelector('.find-current').closest('.mdvu-code-virtual');
            const observer=observers.find(o=>o.targets.has(chunk));
            const outside=[{target:chunk,isIntersecting:false}];
            observer.callback(outside);
            // An unchanged intersection only produces a fresh snapshot after re-observing.
            const observe=observer.observe.bind(observer);
            let rearmed=false;
            observer.observe=target=>{if(target===chunk&&!observer.targets.has(target))rearmed=true;observe(target)};
            true
            """)
        #expect(try await view.evaluateJavaScriptValue("chunk.firstElementChild.hidden") as? Bool == false)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear();if(rearmed)observer.callback(outside);true")
        #expect(try await view.evaluateJavaScriptValue("chunk.firstElementChild.hidden") as? Bool == true)
    }

    @Test func largeCodePreservesTextSelectionAndSearchAcrossLineGroups() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=callback=>setTimeout(callback,16)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let source = (0..<2000).map { "line \($0): Åä 中文 العربية 😀 const text = 'needle';\n" }.joined()
        view.loadHTMLString(HTMLDocument.make(body: "<pre><code class='language-text'>\(HTML.escape(source))</code></pre>", title: "Large code", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("!!document.querySelector('.mdvu-chunked')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('code').textContent") as? String == source)
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-chunk').length") as? Int == 63)
        #expect(try await view.evaluateJavaScriptValue("(() => {const range=document.createRange();range.selectNodeContents(document.querySelector('code'));return range.toString()})()") as? String == source)
        let matches = try await view.evaluateJavaScriptValue("window.__mdvuFind.search('needle').count") as? Int
        #expect(matches == 2000)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear();window.__mdvuInitArticle();true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('code').textContent") as? String == source)
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-chunk').length") as? Int == 63)
    }

    @Test func codeVisibilityPreservesFindAndNativeSelectionText() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=callback=>setTimeout(callback,16)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let source = (0..<2000).map { "line \($0): Åä 中文 العربية 😀 const text = 'needle';\n" }.joined()
        let html = HTMLDocument.make(body: "<div style='height:5000px'></div><pre contenteditable='false'><code class='language-text'>\(HTML.escape(source))</code></pre><pre id='wrapped' style='white-space:pre-wrap'><code class='language-text'>\(HTML.escape(source))</code></pre>", title: "Legacy code", theme: .light)
        let nonce = html.components(separatedBy: "name=\"mdvu-script-nonce\" content=\"")[1].components(separatedBy: "\"")[0]
        // Run while the parser is still in the article, before DOMContentLoaded.
        let probe = "<script nonce=\"\(nonce)\">window.codeBeforeReadyHidden=getComputedStyle(document.querySelector('code')).display==='none'</script>"
        view.loadHTMLString(html.replacingOccurrences(of: "</article>", with: probe + "</article>"), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<200 {
            if try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length>50") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length>50") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("window.codeBeforeReadyHidden") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("document.querySelector('code').textContent") as? String == source)
        _ = try await view.evaluateJavaScriptValue("const field=document.createElement('input');document.body.append(field);field.dispatchEvent(new Event('selectstart',{bubbles:true}));field.dispatchEvent(new Event('copy',{bubbles:true}));true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length>50") as? Bool == true)
        let matches = try await view.evaluateJavaScriptValue("window.__mdvuFind.search('needle').count") as? Int
        #expect(matches == 4000)
        #expect(try await view.evaluateJavaScriptValue("!document.querySelector('#wrapped .mdvu-code-virtual')") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("!document.querySelector('.find-current').closest('.mdvu-code-content').hidden") as? Bool == true)
        _ = try await view.evaluateJavaScriptValue("window.__mdvuFind.clear();document.querySelector('code').dispatchEvent(new Event('selectstart',{bubbles:true}));const range=document.createRange();range.selectNodeContents(document.querySelector('code'));getSelection().removeAllRanges();getSelection().addRange(range);true")
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length") as? Int == 0)
        let selected = try await view.evaluateJavaScriptValue("getSelection().toString()") as? String
        #expect(selected?.count == source.count)
        #expect(selected == source)
        _ = try await view.evaluateJavaScriptValue("getSelection().removeAllRanges();window.scrollTo(0,0);true")
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length>50") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("document.querySelectorAll('.mdvu-code-content[hidden]').length>50") as? Bool == true)
    }

    @Test func nativeTransportCanArriveAfterTheReaderScript() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=callback=>setTimeout(callback,16)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString(HTMLDocument.make(body: "<figure id='late' class='diagram diagram-pending' data-renderer='mermaid'><pre>graph TD; A-->B</pre></figure>", title: "Late bridge", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("typeof window.__mdvuRenderDiagrams==='function'") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        _ = try await view.evaluateJavaScriptValue("""
            window.__mdvuNativeDiagramTransport={post:job=>setTimeout(()=>window.__mdvuDiagramResult({id:job.id,svg:'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 10"><text>A</text></svg>'}),0),cancel:()=>{}};
            window.__mdvuRenderDiagrams({all:true});true
            """)
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("document.getElementById('late').classList.contains('diagram-rendered')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("!!window.__mdvuHasDiagramSVG(document.getElementById('late')) && !window.mermaid") as? Bool == true)
    }

    @Test func invalidRequestsNeverStartAWebProcess() {
        let service = DiagramRenderingService()
        var reply: [String: Any]?
        service.submit(owner: UUID(), request: ["id": "invalid", "renderer": "unknown", "source": "A"]) { reply = $0 }
        #expect(reply?["error"] as? String == "Invalid diagram request")
        let tooLong = String(repeating: "界", count: 333_334)
        service.submit(owner: UUID(), request: ["id": "large", "renderer": "mermaid", "source": tooLong]) { reply = $0 }
        #expect(reply?["error"] as? String == "Diagram source exceeds 1 MB")
        #expect(!service.hasRenderer)
    }

    @Test func cancellationDiscardsObsoleteJobsButPreservesOtherOwners() async throws {
        let service = DiagramRenderingService(idleDelay: 0.05), obsolete = UUID(), current = UUID()
        var obsoleteCompleted = false
        var reply: [String: Any]?
        service.submit(owner: obsolete, request: ["id": "reused-id", "renderer": "mermaid", "source": "graph TD; Obsolete-->Wrong"]) { _ in obsoleteCompleted = true }
        service.submit(owner: current, request: ["id": "reused-id", "renderer": "mermaid", "source": "graph TD; Current-->Correct"]) { reply = $0 }
        service.cancel(owner: obsolete)
        defer { service.cancel(owner: current) }
        for _ in 0..<600 where reply == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(!obsoleteCompleted)
        #expect((reply?["svg"] as? String)?.contains("Current") == true)
        #expect((reply?["svg"] as? String)?.contains("Obsolete") == false)
        #expect(reply?["id"] as? String == "reused-id")
        #expect((reply?["svg"] as? String)?.contains("<svg") == true)
        for _ in 0..<100 where service.hasRenderer { try await Task.sleep(for: .milliseconds(25)) }
        #expect(!service.hasRenderer)
    }

    @Test func zenumlRendersInAnOfflineOriginWithoutEnteringTheReader() async throws {
        let service = DiagramRenderingService(idleDelay: 0.05), owner = UUID()
        var reply: [String: Any]?
        service.submit(owner: owner, request: ["id": "zenuml", "renderer": "mermaid", "source": "zenuml\n  A->B: Hello"]) { reply = $0 }
        defer { service.cancel(owner: owner) }
        for _ in 0..<600 where reply == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(reply?["error"] == nil)
        #expect((reply?["svg"] as? String)?.contains("<svg") == true)
    }

    @Test func upgradedElkRendersCompoundGraphsWithFiniteGeometry() async throws {
        let service = DiagramRenderingService(idleDelay: 0.05), owner = UUID()
        var reply: [String: Any]?
        let source = """
            ---
            config:
              layout: elk
            ---
            flowchart LR
              subgraph Reader
                Open --> Parse
              end
              subgraph Worker
                Queue --> SVG
              end
              Parse --> Queue
              SVG --> Open
            """
        service.submit(owner: owner, request: ["id": "elk-upgrade", "renderer": "mermaid", "source": source]) { reply = $0 }
        defer { service.cancel(owner: owner) }
        for _ in 0..<600 where reply == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(reply?["error"] == nil)
        let svg = try #require(reply?["svg"] as? String)
        #expect(svg.contains("<svg"))
        #expect(svg.contains("Reader"))
        #expect(svg.contains("Worker"))
        #expect(!svg.contains("NaN"))
        #expect(!svg.contains("Infinity"))
    }

    @Test func offscreenDiagramsReleaseTheirDOMAndRemainSearchable() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(source: "window.requestAnimationFrame=callback=>setTimeout(callback,0)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString(HTMLDocument.make(body: """
            <h1>Document</h1><div style="height:10000px"></div>
            <figure id="far" class="diagram diagram-rendered"><svg xmlns="http://www.w3.org/2000/svg" width="200" viewBox="0 0 200 100"><text>ς &amp; needle</text></svg></figure>
            """, title: "Offscreen", theme: .light), baseURL: nil)
        defer { view.stopLoading() }
        for _ in 0..<100 {
            if try await view.evaluateJavaScriptValue("!!window.__mdvuHasDiagramSVG?.(document.getElementById('far'))") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try await view.evaluateJavaScriptValue("!!window.__mdvuHasDiagramSVG?.(document.getElementById('far'))") as? Bool == true)
        #expect(try await view.evaluateJavaScriptValue("document.getElementById('far').querySelector('.diagram-content').shadowRoot.childElementCount") as? Int == 0)
        for query in ["needle", "&", "σ"] {
            let literal = String(data: try JSONSerialization.data(withJSONObject: query, options: .fragmentsAllowed), encoding: .utf8)!
            #expect(try await view.evaluateJavaScriptValue("window.__mdvuFind.search(\(literal)).count") as? Int == 1)
            _ = try await view.evaluateJavaScriptValue("window.dispatchEvent(new KeyboardEvent('keydown',{key:'Home',bubbles:true,cancelable:true}));window.__mdvuFind.clear();true")
            #expect(try await view.evaluateJavaScriptValue("document.getElementById('far').querySelector('.diagram-content').shadowRoot.childElementCount") as? Int == 0)
        }
    }
}
