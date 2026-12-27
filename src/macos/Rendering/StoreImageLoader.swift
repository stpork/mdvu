import Darwin
import UniformTypeIdentifiers
import WebKit

// The Store sandbox gives the host access to selected folders. WebKit can
// only read the temporary render directory, so supply missing local images
// in an isolated content world without exposing a file API to the page.
@MainActor
final class StoreImageLoader: NSObject, WKScriptMessageHandlerWithReply {
    var root: URL?
    private let queue = DispatchQueue(label: "com.mdvu.store-images", qos: .userInitiated)

    func install(in controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: "localImage")
        controller.addUserScript(WKUserScript(source: """
            document.addEventListener('error', async event => {
                const img = event.target;
                if (!(img instanceof HTMLImageElement)) return;
                const src = img.currentSrc || img.src;
                if (!src.startsWith('file:')) return;
                const data = await webkit.messageHandlers.localImage.postMessage(src);
                if (data && img.isConnected && (img.currentSrc || img.src) === src) {
                    img.removeAttribute('srcset');
                    img.src = data + new URL(src).hash;
                }
            }, true);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let root, let path = message.body as? String,
              let url = URL(string: path), url.isFileURL else { replyHandler(nil, nil); return }
        queue.async {
            let data = Self.imageData(url, in: root)
            DispatchQueue.main.async { replyHandler(data, nil) }
        }
    }

    nonisolated private static func canonicalFile(_ url: URL) -> URL? {
        // Foundation shortens /private/var to /var, which is itself a symlink.
        guard url.isFileURL, let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }

    nonisolated static func imageData(_ url: URL, in root: URL) -> String? {
        guard let file = canonicalFile(url), let folder = canonicalFile(root),
              file.pathComponents.starts(with: folder.pathComponents),
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              let mime = type.preferredMIMEType else { return nil }
        let parts = file.pathComponents.dropFirst(folder.pathComponents.count)
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        // A path component may have changed since symlink resolution. Never
        // follow a replacement link or reopen the file after checking its size.
        let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK
        let directory = open(folder.path, flags | O_DIRECTORY)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        let descriptor = openat(directory, parts.joined(separator: "/"), flags)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        let limit = 32 * 1024 * 1024
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= limit, let bytes = try? handle.read(upToCount: limit + 1),
              bytes.count <= limit else { return nil }
        return "data:\(mime);base64," + bytes.base64EncodedString()
    }
}
