import AppKit
import WebKit

enum MarkdownLinkRouting {
    static func imageReadRoot(baseURL: URL?, selectedFolder: URL?,
                              canRead: (String) -> Bool = FileManager.default.isReadableFile(atPath:)) -> URL? {
        guard let base = baseURL?.standardizedFileURL, base.isFileURL else { return nil }
        if let root = selectedFolder?.standardizedFileURL,
           base.pathComponents.starts(with: root.pathComponents), canRead(root.path) {
            return root
        }
        return canRead(base.path) ? base : nil
    }

    static func folderToRequest(for target: URL, storeBuild: Bool,
                                canRead: (String) -> Bool = FileManager.default.isReadableFile(atPath:)) -> URL? {
        guard storeBuild, target.isFileURL, MarkdownDocument.isSupported(url: target) else { return nil }
        let file = target.standardizedFileURL
        let folder = file.deletingLastPathComponent()
        // A missing file in an accessible folder should still use the normal reader error.
        guard !canRead(file.path), !canRead(folder.path) else { return nil }
        return folder
    }

    static func internalFragment(in url: URL, currentDocument: URL) -> String? {
        guard let fragment = url.fragment?.removingPercentEncoding else { return nil }
        let destination = url.standardizedFileURL.path
        let document = currentDocument.standardizedFileURL.path
        let directory = currentDocument.deletingLastPathComponent().standardizedFileURL.path
        return destination == document || destination == directory ? fragment : nil
    }
}

enum SidebarSizing {
    private struct Policy: Decodable {
        let defaultWidth: CGFloat
        let minimumWidth: CGFloat
        let maximumFraction: CGFloat
        let rowHeight: CGFloat
        let fontSize: CGFloat
        let indentation: CGFloat
        let expandAllLimit: Int
        let navigatorWidth: CGFloat
    }
    private static let policy = try! JSONDecoder().decode(Policy.self, from: Data(ResourceLoader.sidebarPolicyJSON.utf8))
    static var minimumWidth: CGFloat { policy.minimumWidth }
    static var defaultWidth: CGFloat { policy.defaultWidth }
    static var rowHeight: CGFloat { policy.rowHeight }
    static var fontSize: CGFloat { policy.fontSize }
    static var indentation: CGFloat { policy.indentation }
    static var expandAllLimit: Int { policy.expandAllLimit }
    static var navigatorWidth: CGFloat { policy.navigatorWidth }
    static func widths(splitWidth: CGFloat) -> (suggested: CGFloat, maximum: CGFloat) {
        let maximum = max(minimumWidth, floor(splitWidth * policy.maximumFraction))
        return (min(defaultWidth, maximum), maximum)
    }
}

enum ToolbarVisibilityPolicy {
    static let zoomPriority = NSToolbarItem.VisibilityPriority(rawValue: -2_000)

    static func priorities(sidebarVisible: Bool) -> (sidebar: NSToolbarItem.VisibilityPriority, fullWidth: NSToolbarItem.VisibilityPriority, zoom: NSToolbarItem.VisibilityPriority) {
        if sidebarVisible {
            return (
                NSToolbarItem.VisibilityPriority(rawValue: 1_500),
                .high,
                zoomPriority
            )
        }
        return (
            .low,
            NSToolbarItem.VisibilityPriority(rawValue: -500),
            zoomPriority
        )
    }
}
