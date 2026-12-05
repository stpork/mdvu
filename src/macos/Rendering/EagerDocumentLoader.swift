import Foundation

final class EagerDocumentLoader: @unchecked Sendable {
    static let shared = EagerDocumentLoader()
    private let lock = NSLock()
    private var pendingURL: URL?
    private var pendingTask: Task<RenderedDocument, Error>?

    static func start(path: String, options: CLIOptions, diagramTheme: String) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return }
        guard MarkdownDocument.isSupported(url: url) else { return }
        shared.begin(url: url, options: options, diagramTheme: diagramTheme)
    }

    private func begin(url: URL, options: CLIOptions, diagramTheme: String) {
        lock.lock()
        defer { lock.unlock() }
        pendingURL = url
        pendingTask = Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let source = MarkdownDocument.prepareSource(String(decoding: data, as: UTF8.self), for: url)
            let pipeline = MarkdownPipeline(dialect: options.dialect, mermaid: options.mermaid, isDialectExplicit: options.isDialectExplicit)
            return autoreleasepool { pipeline.render(source, diagramTheme: options.theme == .system ? diagramTheme : options.theme.rawValue) }
        }
    }

    static func take(for url: URL) -> Task<RenderedDocument, Error>? {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        guard let pendingURL = shared.pendingURL, pendingURL.standardizedFileURL.path == url.standardizedFileURL.path else {
            return nil
        }
        defer {
            shared.pendingURL = nil
            shared.pendingTask = nil
        }
        return shared.pendingTask
    }
}
