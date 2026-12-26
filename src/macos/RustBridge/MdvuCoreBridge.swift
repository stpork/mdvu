import Foundation

public final class MdvuCoreBridge: @unchecked Sendable {
    public static let shared = MdvuCoreBridge()

    private typealias VersionFunc = @convention(c) () -> UnsafePointer<CChar>
    private typealias AssetStrFunc = @convention(c) () -> UnsafePointer<CChar>?
    private typealias CacheWriteFunc = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
    private typealias RenderBodyFunc = @convention(c) (
        UnsafePointer<CChar>,
        Int,
        UnsafePointer<CChar>?,
        CBool,
        UnsafePointer<CChar>?,
        CBool
    ) -> OpaquePointer?
    private typealias RenderFunc = @convention(c) (
        UnsafePointer<CChar>,
        Int,
        UnsafePointer<CChar>?,
        UnsafePointer<CChar>?,
        UnsafePointer<CChar>?,
        CBool,
        UnsafePointer<CChar>?,
        CBool,
        CBool,
        CBool
    ) -> OpaquePointer?
    private typealias GetStrFunc = @convention(c) (OpaquePointer) -> UnsafePointer<CChar>?
    private typealias FreeDocFunc = @convention(c) (OpaquePointer) -> Void

    private var handle: UnsafeMutableRawPointer?
    private var fnVersion: VersionFunc?
    private var fnGetMarkdownCss: AssetStrFunc?
    private var fnGetAppJs: AssetStrFunc?
    private var fnGetMermaidSource: AssetStrFunc?
    private var fnGetMermaidJs: AssetStrFunc?
    private var fnGetPlantumlJs: AssetStrFunc?
    private var fnGetKatexJs: AssetStrFunc?
    private var fnCacheWrite: CacheWriteFunc?
    private typealias TocFunc = @convention(c) (UnsafePointer<CChar>, Int, UnsafePointer<CChar>, CBool) -> OpaquePointer?
    private var fnToc: TocFunc?
    private var fnRenderBody: RenderBodyFunc?
    private var fnRender: RenderFunc?
    private var fnExport: RenderFunc?
    private var fnGetHtml: GetStrFunc?
    private var fnGetBody: GetStrFunc?
    private var fnGetTitle: GetStrFunc?
    private var fnGetDialect: GetStrFunc?
    private var fnGetToc: GetStrFunc?
    private var fnFreeDoc: FreeDocFunc?

    public private(set) var isAvailable: Bool = false

    private init() {
        loadLibrary()
    }

    private func loadLibrary() {
        let candidates: [String]
        if let override = ProcessInfo.processInfo.environment["MDVU_CORE_LIB"] {
            candidates = [override]
        } else {
            let root = FileManager.default.currentDirectoryPath
            #if DEBUG
            let profiles = ["debug", "release"]
            #else
            let profiles = ["release", "debug"]
            #endif
            candidates = [AppBundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/libmdvu_core.dylib").path]
                + profiles.map { "\(root)/target/\($0)/libmdvu_core.dylib" }
        }

        for path in candidates where !path.isEmpty && FileManager.default.fileExists(atPath: path) {
            if let h = dlopen(path, RTLD_LAZY | RTLD_LOCAL) {
                if bindSymbols(handle: h) { return }
                dlclose(h)
            }
        }
    }

    @inline(__always)
    private func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        if let string = string {
            return string.withCString { body($0) }
        } else {
            return body(nil)
        }
    }

    @discardableResult
    private func bindSymbols(handle: UnsafeMutableRawPointer) -> Bool {
        guard let symVersion = dlsym(handle, "mdvu_version"),
              let symRender = dlsym(handle, "mdvu_render_to_html_bytes"),
              let symGetHtml = dlsym(handle, "mdvu_document_get_html"),
              let symGetBody = dlsym(handle, "mdvu_document_get_body"),
              let symGetTitle = dlsym(handle, "mdvu_document_get_title"),
              let symGetToc = dlsym(handle, "mdvu_document_get_toc_json"),
              let symRenderBody = dlsym(handle, "mdvu_render_body_bytes"),
              let symGetDialect = dlsym(handle, "mdvu_document_get_dialect"),
              let symFreeDoc = dlsym(handle, "mdvu_document_free") else {
            return false
        }

        self.handle = handle
        self.fnVersion = unsafeBitCast(symVersion, to: VersionFunc.self)
        if let sym = dlsym(handle, "mdvu_export_html_bytes") {
            self.fnExport = unsafeBitCast(sym, to: RenderFunc.self)
        }
        self.fnRender = unsafeBitCast(symRender, to: RenderFunc.self)
        self.fnGetHtml = unsafeBitCast(symGetHtml, to: GetStrFunc.self)
        self.fnGetBody = unsafeBitCast(symGetBody, to: GetStrFunc.self)
        self.fnGetTitle = unsafeBitCast(symGetTitle, to: GetStrFunc.self)
        self.fnGetToc = unsafeBitCast(symGetToc, to: GetStrFunc.self)
        self.fnFreeDoc = unsafeBitCast(symFreeDoc, to: FreeDocFunc.self)

        if let symToc = dlsym(handle, "mdvu_toc_bytes") {
            self.fnToc = unsafeBitCast(symToc, to: TocFunc.self)
        }
        self.fnRenderBody = unsafeBitCast(symRenderBody, to: RenderBodyFunc.self)
        self.fnGetDialect = unsafeBitCast(symGetDialect, to: GetStrFunc.self)
        if let sym = dlsym(handle, "mdvu_get_markdown_css") {
            self.fnGetMarkdownCss = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_get_app_js") {
            self.fnGetAppJs = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_get_mermaid_source") {
            self.fnGetMermaidSource = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_get_mermaid_js") {
            self.fnGetMermaidJs = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_get_plantuml_js") {
            self.fnGetPlantumlJs = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_get_katex_js") {
            self.fnGetKatexJs = unsafeBitCast(sym, to: AssetStrFunc.self)
        }
        if let sym = dlsym(handle, "mdvu_diagram_cache_write") {
            self.fnCacheWrite = unsafeBitCast(sym, to: CacheWriteFunc.self)
        }

        self.isAvailable = true
        return true
    }

    public var version: String? {
        guard isAvailable, let fn = fnVersion else { return nil }
        return String(cString: fn())
    }

    public var markdownCSS: String? {
        guard isAvailable, let fn = fnGetMarkdownCss, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public var appJavaScript: String? {
        guard isAvailable, let fn = fnGetAppJs, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public var mermaidRuntime: String? {
        guard isAvailable, let fn = fnGetMermaidSource, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public var mermaidJavaScript: String? {
        guard isAvailable, let fn = fnGetMermaidJs, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public var plantumlJavaScript: String? {
        guard isAvailable, let fn = fnGetPlantumlJs, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public var katexJavaScript: String? {
        guard isAvailable, let fn = fnGetKatexJs, let ptr = fn() else { return nil }
        return String(cString: ptr)
    }

    public func writeDiagramCache(key: String, svg: String) {
        guard isAvailable, let fn = fnCacheWrite else { return }
        key.withCString { cKey in
            svg.withCString { cSvg in
                fn(cKey, cSvg)
            }
        }
    }

    var supportsFastTOC: Bool { fnToc != nil }

    func tocJSON(source: String, dialect: String, explicit: Bool) -> String? {
        guard let fnToc else {
            // Libraries with the previous ABI still expose the TOC on a rendered document.
            return render(source: source, dialect: dialect, isDialectExplicit: explicit)?.tocJSON
        }
        guard let fnGetToc, let fnFreeDoc else { return nil }
        return source.withCString { input in
            dialect.withCString { name in
                guard let doc = fnToc(input, source.utf8.count, name, explicit) else { return nil }
                defer { fnFreeDoc(doc) }
                return fnGetToc(doc).map { String(cString: $0) }
            }
        }
    }

    public func renderBody(
        source: String,
        dialect: String,
        isDialectExplicit: Bool = false,
        theme: String = "light",
        enableDiagrams: Bool = true
    ) -> (body: String, title: String?, dialect: String)? {
        guard isAvailable,
              let fnRenderBody = fnRenderBody,
              let fnGetBody = fnGetBody,
              let fnGetTitle = fnGetTitle,
              let fnGetDialect = fnGetDialect,
              let fnFreeDoc = fnFreeDoc else {
            return nil
        }

        return source.withCString { cSource in
            dialect.withCString { cDialect in
                theme.withCString { cTheme in
                    guard let doc = fnRenderBody(
                        cSource,
                        source.utf8.count,
                        cDialect,
                        isDialectExplicit,
                        cTheme,
                        enableDiagrams
                    ) else {
                        return nil
                    }
                    defer { fnFreeDoc(doc) }

                    let body = fnGetBody(doc).map { String(cString: $0) } ?? ""
                    let docTitle = fnGetTitle(doc).map { String(cString: $0) }
                    let effDialect = fnGetDialect(doc).map { String(cString: $0) } ?? dialect

                    return (body: body, title: docTitle, dialect: effDialect)
                }
            }
        }
    }

    public func render(
        source: String,
        title: String? = nil,
        dialect: String? = nil,
        theme: String = "system",
        fullWidth: Bool = false,
        baseURL: URL? = nil,
        embedEngines: Bool = false,
        isDialectExplicit: Bool = false,
        enableDiagrams: Bool = true
    ) -> (html: String, tocJSON: String)? {
        withRenderedDocument(source: source, title: title, dialect: dialect, theme: theme,
                             fullWidth: fullWidth, baseURL: baseURL, embedEngines: embedEngines,
                             isDialectExplicit: isDialectExplicit, enableDiagrams: enableDiagrams,
                             htmlOnly: false) { html, toc in
            (html: String(cString: html), tocJSON: toc)
        }
    }

    /// Synchronously consume the borrowed Rust buffer before freeing its document.
    /// No Swift String or second UTF-8 allocation is needed for file or stdout.
    func exportHTML(
        source: String, title: String, dialect: String, theme: String, fullWidth: Bool,
        baseURL: URL?, embedEngines: Bool, isDialectExplicit: Bool, enableDiagrams: Bool,
        output: URL?
    ) -> Result<Void, Error>? {
        withRenderedDocument(source: source, title: title, dialect: dialect, theme: theme,
                             fullWidth: fullWidth, baseURL: baseURL, embedEngines: embedEngines,
                             isDialectExplicit: isDialectExplicit, enableDiagrams: enableDiagrams,
                             htmlOnly: true) { html, _ in
            let bytes = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: html),
                             count: strlen(html), deallocator: .none)
            return Result {
                if let output { try bytes.write(to: output, options: .atomic) }
                else { try FileHandle.standardOutput.write(contentsOf: bytes) }
            }
        }
    }

    private func withRenderedDocument<T>(
        source: String, title: String?, dialect: String?, theme: String, fullWidth: Bool,
        baseURL: URL?, embedEngines: Bool, isDialectExplicit: Bool, enableDiagrams: Bool,
        htmlOnly: Bool, consume: (UnsafePointer<CChar>, String) -> T
    ) -> T? {
        guard isAvailable,
              let fnRender = htmlOnly ? (fnExport ?? fnRender) : fnRender,
              let fnGetHtml = fnGetHtml,
              let fnGetToc = fnGetToc,
              let fnFreeDoc = fnFreeDoc else {
            return nil
        }

        return source.withCString { cSource in
            theme.withCString { cTheme in
                withOptionalCString(title) { cTitle in
                    withOptionalCString(dialect) { cDialect in
                        withOptionalCString(baseURL?.absoluteString) { cBaseUrl in
                            guard let doc = fnRender(
                                cSource,
                                source.utf8.count,
                                cTitle,
                                cDialect,
                                cTheme,
                                fullWidth,
                                cBaseUrl,
                                embedEngines,
                                isDialectExplicit,
                                enableDiagrams
                            ) else {
                                return nil
                            }
                            defer { fnFreeDoc(doc) }

                            guard let html = fnGetHtml(doc) else { return nil }
                            let toc = htmlOnly ? "[]" : (fnGetToc(doc).map { String(cString: $0) } ?? "[]")

                            return consume(html, toc)
                        }
                    }
                }
            }
        }
    }
}
