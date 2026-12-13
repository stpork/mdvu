import AppKit
import UniformTypeIdentifiers
import WebKit

private struct TOCHeading {
    let level: Int
    let title: String
    let id: String
}

private final class TOCNode: NSObject {
    let heading: TOCHeading
    var children: [TOCNode] = []
    init(_ heading: TOCHeading) { self.heading = heading }
}

enum MarkdownLinkRouting {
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

enum ZoomPolicy {
    static let minimum: CGFloat = 0.10
    static let maximum: CGFloat = 5.00
    static let step: CGFloat = 0.10

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minimum), maximum)
    }

    static func nextStep(from current: CGFloat) -> CGFloat {
        let currentPercent = (current * 100.0).rounded()
        let nextPercent = floor(currentPercent / 10.0) * 10.0 + 10.0
        return clamp(CGFloat(nextPercent / 100.0))
    }

    static func previousStep(from current: CGFloat) -> CGFloat {
        let currentPercent = (current * 100.0).rounded()
        let prevPercent = ceil(currentPercent / 10.0) * 10.0 - 10.0
        return clamp(CGFloat(prevPercent / 100.0))
    }

    static func parseManualInput(_ input: String, fallback: CGFloat) -> CGFloat {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let percent = Double(cleaned), !percent.isNaN && !percent.isInfinite else {
            return fallback
        }
        return clamp(CGFloat(percent / 100.0))
    }

    static func formatPercentage(_ magnification: CGFloat) -> String {
        let rawPercent = magnification * 100.0
        let roundedTo10 = (rawPercent / 10.0).rounded() * 10.0
        let finalPercent: Int
        if abs(rawPercent - roundedTo10) <= 2.5 {
            finalPercent = Int(roundedTo10)
        } else {
            finalPercent = Int(rawPercent.rounded())
        }
        return "\(finalPercent)%"
    }
}

final class ZoomLevelTextField: NSTextField {
    var onDoubleClick: (() -> Void)?
    var onCommit: ((String) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.makeFirstResponder(nil)
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onCommit?(stringValue)
    }
}

struct NavigationEntry: Equatable {
    let url: URL
    let fragment: String?
    var scrollRatio: Double?
    var scrollY: Double?

    static func == (lhs: NavigationEntry, rhs: NavigationEntry) -> Bool {
        lhs.url.standardizedFileURL == rhs.url.standardizedFileURL && lhs.fragment == rhs.fragment
    }
}

final class NavigationHistory {
    private(set) var entries: [NavigationEntry] = []
    private(set) var currentIndex: Int = -1

    var currentEntry: NavigationEntry? {
        guard entries.indices.contains(currentIndex) else { return nil }
        return entries[currentIndex]
    }

    var canGoBack: Bool {
        currentIndex > 0
    }

    var canGoForward: Bool {
        currentIndex >= 0 && currentIndex < entries.count - 1
    }

    func recordScrollRatio(_ ratio: Double?, at index: Int, y: Double? = nil) {
        if let ratio, entries.indices.contains(index) {
            entries[index].scrollRatio = ratio
            entries[index].scrollY = y
        }
    }

    private func updateScrollRatio(_ ratio: Double?) {
        if let ratio, entries.indices.contains(currentIndex) {
            entries[currentIndex].scrollRatio = ratio
        }
    }

    func push(url: URL, fragment: String? = nil, currentScrollRatio: Double? = nil) {
        let entry = NavigationEntry(url: url.standardizedFileURL, fragment: fragment, scrollRatio: nil)
        if entries.indices.contains(currentIndex) {
            if entries[currentIndex] == entry { return }
            updateScrollRatio(currentScrollRatio)
        }
        if currentIndex >= 0 && currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)...)
        }
        entries.append(entry)
        currentIndex = entries.count - 1
    }

    func goBack(currentScrollRatio: Double? = nil) -> NavigationEntry? {
        guard canGoBack else { return nil }
        updateScrollRatio(currentScrollRatio)
        currentIndex -= 1
        return entries[currentIndex]
    }

    func goForward(currentScrollRatio: Double? = nil) -> NavigationEntry? {
        guard canGoForward else { return nil }
        updateScrollRatio(currentScrollRatio)
        currentIndex += 1
        return entries[currentIndex]
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var handler: WKScriptMessageHandler?
    init(_ handler: WKScriptMessageHandler) { self.handler = handler }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        handler?.userContentController(userContentController, didReceive: message)
    }
}

private final class TOCOutlineView: NSOutlineView {
    var onRepeatedSelection: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let previousRow = selectedRow
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
        if clicked >= 0, clicked == previousRow, selectedRow == clicked {
            onRepeatedSelection?()
        }
    }
}

enum UIAudit {
    static var reportOnly: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["MDVU_UI_REPORT_ONLY"] == "1" &&
            environment["MDVU_UI_SCRIPT"] != nil && environment["MDVU_UI_RESULT_FILE"] != nil
    }

    static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }
}

final class DocumentWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler, NSOutlineViewDataSource, NSOutlineViewDelegate, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation, NSSearchFieldDelegate, NSSplitViewDelegate {
    var onOpenURL: ((URL) -> Void)?
    var onDocumentChange: ((URL) -> Void)?
    var onClose: (() -> Void)?
    private let webView: WKWebView
    private let tocOutline = TOCOutlineView()
    private let sidebarContainer = NSView()
    private let split = NSSplitView()
    private var currentURL: URL?
    private var tocRoots: [TOCNode] = []
    private var watcher: FileWatcher?
    private let options: CLIOptions
    private let profiler: StartupProfiler
    private let pipeline: MarkdownPipeline
    private var userSelectedDialect: MarkdownDialect?
    private(set) var currentDialect: MarkdownDialect
    private var hasShown = false
    private let frameAutosaveName: String
    private var auditFullScreenTransitioning = false
    private var scheduledSnapshotGeneration: Int?
    private(set) var finishedSnapshotRun = false
    private(set) var isFullWidth: Bool
    private(set) var isSidebarVisible: Bool = false
    private(set) var isFileNavigatorVisible: Bool = false
    private var lastSidebarWidth = SidebarSizing.defaultWidth
    private var lastNavigatorWidth = SidebarSizing.navigatorWidth
    private var hasUserResizedSidebar = false
    private var hasUserResizedNavigator = false
    private var isApplyingSidebarPosition = false
    private var vaultNavigatorView: VaultNavigatorView?
    private weak var fullWidthToolbarItem: NSToolbarItem?
    private weak var sidebarToolbarItem: NSToolbarItem?
    private weak var sidebarButton: NSButton?
    private weak var fileNavigatorToolbarItem: NSToolbarItem?
    private weak var fileNavigatorButton: NSButton?
    private weak var backForwardToolbarItem: NSToolbarItem?
    private weak var backForwardControl: NSSegmentedControl?
    private weak var zoomToolbarItem: NSToolbarItem?
    private weak var zoomMinusButton: NSButton?
    private weak var zoomField: ZoomLevelTextField?
    private weak var zoomPlusButton: NSButton?
    private var targetPageZoom: CGFloat = 1.0
    private var isApplyingPageZoom = false
    private var isRestoringDocumentZoom: Bool = false

    var effectiveZoom: CGFloat {
        if isApplyingPageZoom { return targetPageZoom }
        let rawMag = webView.magnification
        let currentMag: CGFloat
        if abs(rawMag - 1.0) <= 0.025 {
            currentMag = 1.0
        } else if abs(rawMag - 2.0) <= 0.025 {
            currentMag = 2.0
        } else {
            currentMag = rawMag
        }
        return targetPageZoom * currentMag
    }

    var currentMagnificationLevel: CGFloat { effectiveZoom }
    private weak var searchToolbarItem: NSSearchToolbarItem?
    private weak var searchField: NSSearchField?
    private let searchCountLabel = NSTextField(labelWithString: "")
    private var findWorkItem: DispatchWorkItem?
    private var findRevision = 0
    private var pendingFragment: String?
    private let navigationHistory = NavigationHistory()
    private var isNavigatingHistory = false
    private let renderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.mdvu.render"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private var renderOperation: Operation?
    private var isTornDown = false
    private var renderGeneration = 0
    private var navigationGeneration = 0
    private var needsDocumentRefresh = false
    private var pendingFullLoad: (navigation: WKNavigation, generation: Int)?
    private var failedLoadGeneration: Int?
    private var currentRenderFileURL: URL?
    private let auditScript = ProcessInfo.processInfo.environment["MDVU_UI_SCRIPT"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
    private var auditFinished = false
    private var hasLoadedDocument = false
    private var loadedRuntimes: Set<String> = []
    private var pendingScrollRatio: Double?
    private var pendingScrollY: Double?
    private var systemAppearanceIsDark: Bool?
    private var magnificationObservation: NSKeyValueObservation?

    private static let backForwardItem = NSToolbarItem.Identifier("mdvu.backForward")
    private static let sidebarItem = NSToolbarItem.Identifier("mdvu.contents")
    private static let searchItem = NSToolbarItem.Identifier("mdvu.search")
    private static let zoomItem = NSToolbarItem.Identifier("mdvu.zoom")
    private static let fullWidthItem = NSToolbarItem.Identifier("mdvu.fullWidth")
    private static let navigatorItem = NSToolbarItem.Identifier("mdvu.navigator")
    private let diagramOwner = UUID()
    private var contentReadyGeneration = -1
    private static let scriptHandlerNames = ["documentReady", "uiControl", "diagramRender", "diagramCancel", "diagramCache", "tableOfContents", "navigationHistory", "uiTest"]
    private static let measureScrollJS = "({y:scrollY,h:Math.max(1,document.documentElement.scrollHeight-innerHeight)})"

    private static func restoreScrollJS(ratio: Double, y: Double? = nil) -> String {
        // Offscreen paragraphs have estimated heights until WebKit lays them out.
        let top = y.map { String($0) } ?? "Math.max(1, document.documentElement.scrollHeight - innerHeight) * \(ratio)"
        return "scrollTo({top: \(top), behavior: 'instant'})"
    }

    private func jsLiteral(for string: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: string, options: .fragmentsAllowed),
              let literal = String(data: data, encoding: .utf8) else { return nil }
        return literal
    }

    init(url: URL, directoryMode: Bool, options: CLIOptions, profiler: StartupProfiler, frameAutosaveName: String = "mdvu.mainWindow") {
        self.options = options; self.profiler = profiler
        self.frameAutosaveName = frameAutosaveName
        self.pipeline = MarkdownPipeline(dialect: options.dialect, mermaid: options.mermaid, isDialectExplicit: options.isDialectExplicit)
        self.currentDialect = options.dialect
        self.isFullWidth = options.fullWidth ?? (options.snapshotPath != nil ? false : UserDefaults.standard.bool(forKey: "layout.fullWidth"))
        self.isSidebarVisible = options.snapshotPath != nil ? true : (UserDefaults.standard.object(forKey: "layout.sidebarVisible") as? Bool ?? false)
        self.isFileNavigatorVisible = directoryMode || (options.navigator ?? false)
        if let prewarmed = WebKitPrewarmer.takePrewarmedWebView() {
            webView = prewarmed
        } else {
            let config = WKWebViewConfiguration()
            config.defaultWebpagePreferences.allowsContentJavaScript = true
            config.userContentController = WKUserContentController()
            if auditScript != nil, #available(macOS 14.0, *) { config.preferences.inactiveSchedulingPolicy = .none }
            webView = WKWebView(frame: .zero, configuration: config)
        }
        profiler.mark("webview.created")
        webView.configuration.userContentController.addUserScript(WKUserScript(source: "window.__mdvuNativeDiagramTransport={post:job=>window.webkit.messageHandlers.diagramRender.postMessage(job),cancel:()=>window.webkit.messageHandlers.diagramCancel.postMessage(true)};", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView.configuration.userContentController.addUserScript(WKUserScript(source: """
            const generation = document.querySelector('meta[name="mdvu-generation"]')?.content;
            if (generation !== undefined) window.webkit.messageHandlers.documentReady.postMessage(Number(generation));
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView.allowsMagnification = true
        let window = DocumentWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        if auditScript != nil {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        window.controller = self
        window.delegate = self; window.titlebarAppearsTransparent = false; window.titleVisibility = .visible; window.tabbingMode = .automatic
        systemAppearanceIsDark = effectiveAppearanceIsDark
        if isFileNavigatorVisible { createFileNavigator() }
        window.contentMinSize = NSSize(width: 460, height: 360)
        configureToolbar()
        magnificationObservation = webView.observe(\.magnification, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            if self.isRestoringDocumentZoom { return }
            self.updateZoomControls()
        }
        webView.navigationDelegate = self
        Self.scriptHandlerNames.forEach { webView.configuration.userContentController.add(WeakScriptMessageHandler(self), name: $0) }
        configureLayout()
        if options.snapshotPath == nil {
            window.setFrameAutosaveName(frameAutosaveName)
        }
        if directoryMode { loadDirectory(url) } else { openDocument(url) }
        profiler.mark("window.created")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        tearDown()
    }

    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        DiagramRenderingService.shared.cancel(owner: diagramOwner)
        renderGeneration += 1
        findWorkItem?.cancel()
        findWorkItem = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        magnificationObservation?.invalidate()
        magnificationObservation = nil
        renderOperation?.cancel()
        renderOperation = nil
        renderQueue.cancelAllOperations()
        watcher?.invalidate()
        watcher = nil
        vaultNavigatorView?.onFileSelected = nil
        vaultNavigatorView?.onCloseRequested = nil
        vaultNavigatorView?.removeFromSuperview()
        vaultNavigatorView = nil
        if let currentRenderFileURL {
            try? FileManager.default.removeItem(at: currentRenderFileURL)
            self.currentRenderFileURL = nil
        }
        unregisterScriptMessageHandlers()
    }

    override func close() {
        tearDown()
        super.close()
    }

    private func unregisterScriptMessageHandlers() {
        Self.scriptHandlerNames.forEach { webView.configuration.userContentController.removeScriptMessageHandler(forName: $0) }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if options.snapshotPath != nil, let window, let screen = NSScreen.screens.first {
            // Keep screenshot rasterization stable when the active display changes.
            let bounds = screen.visibleFrame
            // AppKit's toolbar height differs across releases. Snapshots include it.
            window.setFrame(NSRect(x: bounds.midX - 540, y: bounds.midY - 416,
                                   width: 1080, height: 832), display: true)
        } else if !hasShown, let window {
            // First presentation applies AppKit's autosaved geometry. Rebuild
            // the native zoom user state only after that restoration finishes.
            if !WindowFramePersistence.restore(window, usingName: frameAutosaveName) { window.center() }
        }
        if UIAudit.reportOnly { window?.orderFront(sender) }
        else { window?.makeKeyAndOrderFront(sender) }
        if !hasShown { hasShown = true; profiler.mark("window.visible") }
    }
    func windowWillClose(_ notification: Notification) {
        tearDown()
        onClose?()
    }
    func windowDidEnterFullScreen(_ notification: Notification) { auditFullScreenTransitioning = false }
    func windowDidExitFullScreen(_ notification: Notification) { auditFullScreenTransitioning = false }
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        if options.snapshotPath == nil {
            WindowFramePersistence.saveUserFrameBeforeZoom(window, usingName: frameAutosaveName)
        }
        return true
    }

    private func configureLayout() {
        split.isVertical = true; split.dividerStyle = .thin; split.delegate = self
        let tocColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("toc")); tocColumn.title = "Table of Contents"
        tocOutline.addTableColumn(tocColumn); tocOutline.outlineTableColumn = tocColumn; tocOutline.headerView = nil
        tocOutline.onRepeatedSelection = { [weak self] in self?.activateSelectedTOCHeading() }
        tocOutline.delegate = self; tocOutline.dataSource = self; tocOutline.rowHeight = SidebarSizing.rowHeight; tocOutline.indentationPerLevel = SidebarSizing.indentation
        let tocScroll = NSScrollView(); tocScroll.documentView = tocOutline; tocScroll.hasVerticalScroller = true; tocScroll.drawsBackground = false

        let header = SidebarHeader.make(title: NSTextField(labelWithString: "Table of Contents"),
                                        symbol: "list.bullet", target: self,
                                        action: #selector(toggleContents(_:)), help: "Hide Table of Contents (⌃⌘S)")
        let content = NSView(); content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tocScroll); tocScroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([tocScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), tocScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor), tocScroll.topAnchor.constraint(equalTo: content.topAnchor), tocScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)])

        sidebarContainer.addSubview(header); sidebarContainer.addSubview(content)
        NSLayoutConstraint.activate([header.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor), header.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor), header.topAnchor.constraint(equalTo: sidebarContainer.topAnchor), content.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor), content.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor), content.topAnchor.constraint(equalTo: header.bottomAnchor), content.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor)])
        sidebarContainer.frame.size.width = lastSidebarWidth
        let dropView = DropView(frame: window?.contentLayoutRect ?? NSRect(x: 0, y: 0, width: 1080, height: 760), handler: { [weak self] in self?.handleDrop($0) })
        dropView.autoresizingMask = [.width, .height]
        dropView.appearanceHandler = { [weak self] in self?.appearanceDidChange() }
        window?.contentView = dropView
        split.frame = dropView.bounds
        split.autoresizingMask = [.width, .height]
        dropView.addSubview(split)
        rebuildSplitSubviews()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyAllDividerPositions()
        }
    }

    private func configureToolbar() {
        let toolbar = NSToolbar(identifier: "mdvu.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbarStyle = .unifiedCompact
        window?.toolbar = toolbar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.backForwardItem, Self.sidebarItem, .flexibleSpace, Self.searchItem, Self.zoomItem, Self.fullWidthItem, Self.navigatorItem] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.backForwardItem, Self.sidebarItem, .flexibleSpace, Self.searchItem, Self.zoomItem, Self.fullWidthItem, Self.navigatorItem] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case Self.backForwardItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Back/Forward"
            item.paletteLabel = "Back/Forward"
            item.isNavigational = true
            let control = NSSegmentedControl()
            control.segmentCount = 2
            control.trackingMode = .momentary
            control.segmentStyle = .separated
            control.setImage(NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back")!, forSegment: 0)
            control.setImage(NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: "Forward")!, forSegment: 1)
            control.setToolTip("Go back (⌘[)", forSegment: 0)
            control.setToolTip("Go forward (⌘])", forSegment: 1)
            control.target = self
            control.action = #selector(backForwardAction(_:))
            control.setEnabled(navigationHistory.canGoBack, forSegment: 0)
            control.setEnabled(navigationHistory.canGoForward, forSegment: 1)
            item.view = control
            backForwardToolbarItem = item
            backForwardControl = control
            updateBackForwardControls()
            return item
        case Self.sidebarItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Contents"
            item.paletteLabel = "Contents"
            item.isNavigational = true
            let button = NSButton()
            button.bezelStyle = .texturedRounded
            button.setButtonType(.pushOnPushOff)
            button.image = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: "Toggle table of contents")
            button.target = self
            button.action = #selector(toggleContents(_:))
            button.state = isSidebarVisible ? .on : .off
            button.toolTip = isSidebarVisible ? "Hide table of contents" : "Show table of contents"
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 38),
                button.heightAnchor.constraint(equalToConstant: 26)
            ])
            item.view = button
            sidebarToolbarItem = item
            sidebarButton = button
            updateSidebarControl()
            return item
        case Self.zoomItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 2
            stack.distribution = .fill

            let minus = NSButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: "Zoom Out")!, target: self, action: #selector(zoomOut(_:)))
            minus.bezelStyle = .texturedRounded
            minus.controlSize = .small
            minus.isBordered = true
            minus.toolTip = "Zoom Out (⌘-)"
            minus.translatesAutoresizingMaskIntoConstraints = false

            let field = ZoomLevelTextField()
            field.isEditable = true
            field.isSelectable = true
            field.isBordered = true
            field.bezelStyle = .roundedBezel
            field.controlSize = .small
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.alignment = .center
            field.toolTip = "Zoom level. Click to edit, double-click to reset (⌘0)"
            field.stringValue = ZoomPolicy.formatPercentage(effectiveZoom)
            field.target = self
            field.action = #selector(zoomFieldAction(_:))
            field.onCommit = { [weak self] raw in
                guard let self else { return }
                let newZoom = ZoomPolicy.parseManualInput(raw, fallback: self.effectiveZoom)
                self.applyPageZoom(newZoom, resetMagnification: true)
            }
            field.onDoubleClick = { [weak self] in
                self?.resetZoom(nil)
            }
            field.translatesAutoresizingMaskIntoConstraints = false

            let plus = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "Zoom In")!, target: self, action: #selector(zoomIn(_:)))
            plus.bezelStyle = .texturedRounded
            plus.controlSize = .small
            plus.isBordered = true
            plus.toolTip = "Zoom In (⌘+)"
            plus.translatesAutoresizingMaskIntoConstraints = false

            NSLayoutConstraint.activate([
                minus.widthAnchor.constraint(equalToConstant: 24),
                minus.heightAnchor.constraint(equalToConstant: 22),
                field.widthAnchor.constraint(equalToConstant: 50),
                field.heightAnchor.constraint(equalToConstant: 22),
                plus.widthAnchor.constraint(equalToConstant: 24),
                plus.heightAnchor.constraint(equalToConstant: 22)
            ])

            stack.addArrangedSubview(minus)
            stack.addArrangedSubview(field)
            stack.addArrangedSubview(plus)

            item.view = stack
            item.label = "Zoom"
            item.paletteLabel = "Zoom"
            item.toolTip = "Zoom"
            zoomToolbarItem = item
            zoomMinusButton = minus
            zoomField = field
            zoomPlusButton = plus
            updateToolbarVisibilityPriorities()
            updateZoomControls()
            return item
        case Self.fullWidthItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.target = self; item.action = #selector(toggleFullWidth(_:)); item.isBordered = true
            fullWidthToolbarItem = item; updateFullWidthControl()
            return item
        case Self.searchItem:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            let field = NSSearchField()
            field.placeholderString = "Find"; field.delegate = self
            field.target = self; field.action = #selector(findFromSearchField(_:))

            searchCountLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            searchCountLabel.textColor = .secondaryLabelColor
            searchCountLabel.alignment = .right
            searchCountLabel.isSelectable = false
            searchCountLabel.isEditable = false
            searchCountLabel.drawsBackground = false
            searchCountLabel.isBezeled = false
            searchCountLabel.wantsLayer = true
            searchCountLabel.layer?.zPosition = 100
            searchCountLabel.translatesAutoresizingMaskIntoConstraints = false
            field.addSubview(searchCountLabel)
            NSLayoutConstraint.activate([
                searchCountLabel.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -24),
                searchCountLabel.centerYAnchor.constraint(equalTo: field.centerYAnchor)
            ])

            item.searchField = field
            item.preferredWidthForSearchField = 300
            item.resignsFirstResponderWithCancel = true
            item.label = "Find"; item.paletteLabel = "Find"
            searchToolbarItem = item
            searchField = field
            updateToolbarVisibilityPriorities()
            return item
        case Self.navigatorItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Navigator"
            item.paletteLabel = "Navigator"
            let button = NSButton()
            button.bezelStyle = .texturedRounded
            button.setButtonType(.pushOnPushOff)
            let image = NSImage(systemSymbolName: "sidebar.trailing", accessibilityDescription: "Toggle File Navigator")
                ?? NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Toggle File Navigator")
            button.image = image
            button.target = self
            button.action = #selector(toggleFileNavigator(_:))
            button.state = isFileNavigatorVisible ? .on : .off
            button.toolTip = isFileNavigatorVisible ? "Hide File Navigator (⌥⌘D)" : "Show File Navigator (⌥⌘D)"
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 38),
                button.heightAnchor.constraint(equalToConstant: 26)
            ])
            item.view = button
            fileNavigatorToolbarItem = item
            fileNavigatorButton = button
            updateFileNavigatorControl()
            return item
        default:
            return nil
        }
    }

    private func updateSidebarControl() {
        sidebarToolbarItem?.label = isSidebarVisible ? "Hide Contents" : "Show Contents"
        sidebarToolbarItem?.toolTip = isSidebarVisible ? "Hide table of contents" : "Show table of contents"
        sidebarButton?.state = isSidebarVisible ? .on : .off
        sidebarButton?.toolTip = isSidebarVisible ? "Hide table of contents" : "Show table of contents"
        updateToolbarVisibilityPriorities()
    }

    private func updateFileNavigatorControl() {
        fileNavigatorToolbarItem?.label = isFileNavigatorVisible ? "Hide Navigator" : "Show Navigator"
        fileNavigatorToolbarItem?.toolTip = isFileNavigatorVisible ? "Hide File Navigator (⌥⌘D)" : "Show File Navigator (⌥⌘D)"
        fileNavigatorButton?.state = isFileNavigatorVisible ? .on : .off
        fileNavigatorButton?.toolTip = isFileNavigatorVisible ? "Hide File Navigator (⌥⌘D)" : "Show File Navigator (⌥⌘D)"
        updateToolbarVisibilityPriorities()
    }

    private func updateFullWidthControl() {
        fullWidthToolbarItem?.label = isFullWidth ? "Readable Width" : "Full Width"
        fullWidthToolbarItem?.toolTip = isFullWidth ? "Use readable document width" : "Use the full window width"
        fullWidthToolbarItem?.image = NSImage(systemSymbolName: isFullWidth ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Toggle full width")
        updateToolbarVisibilityPriorities()
    }

    private func updateToolbarVisibilityPriorities() {
        searchToolbarItem?.visibilityPriority = .user
        backForwardToolbarItem?.visibilityPriority = .high
        let priorities = ToolbarVisibilityPolicy.priorities(sidebarVisible: isSidebarVisible)
        sidebarToolbarItem?.visibilityPriority = priorities.sidebar
        fullWidthToolbarItem?.visibilityPriority = priorities.fullWidth
        zoomToolbarItem?.visibilityPriority = priorities.zoom
    }

    private func createFileNavigator() {
        let navigator = VaultNavigatorView()
        navigator.onFileSelected = { [weak self] url in
            guard let self, self.currentURL != url else { return }
            self.openDocument(url)
        }
        navigator.onCloseRequested = { [weak self] in self?.toggleFileNavigator(nil) }
        vaultNavigatorView = navigator
    }

    private func loadDirectory(_ directory: URL) {
        if !isFileNavigatorVisible { toggleFileNavigator(nil) }
        navigationGeneration += 1
        let navigation = navigationGeneration
        vaultNavigatorView?.openDirectory(directory) { [weak self] first in
            guard let self, !self.isTornDown, self.navigationGeneration == navigation else { return }
            if let first { self.openDocument(first) }
            else {
                self.watcher?.invalidate()
                self.watcher = nil
                self.renderOperation?.cancel()
                self.renderGeneration += 1
                DiagramRenderingService.shared.cancel(owner: self.diagramOwner)
                self.currentURL = nil
                self.needsDocumentRefresh = false
                self.pendingFragment = nil
                self.pendingScrollRatio = nil
                self.pendingScrollY = nil
                self.tocRoots = []
                self.tocOutline.reloadData()
                self.window?.representedURL = directory
                self.window?.title = directory.lastPathComponent
                self.onDocumentChange?(directory)
                self.showMessage("No Markdown files found", detail: directory.path)
            }
        }
    }

    func openDocument(_ url: URL, preserveScroll: Bool = false, restoring entry: NavigationEntry? = nil) {
        guard !isTornDown else { return }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let urlFragment = components?.fragment
        components?.fragment = nil
        let documentURL = (components?.url ?? url).standardizedFileURL
        guard MarkdownDocument.isSupported(url: documentURL) else { return }
        let changedDocument = documentURL.path != currentURL?.path
        var restoredEntry = entry
        if preserveScroll {
            guard !changedDocument else { return }
            if failedLoadGeneration == renderGeneration {
                restoredEntry = NavigationEntry(
                    url: documentURL, fragment: pendingFragment,
                    scrollRatio: pendingScrollRatio, scrollY: pendingScrollY)
                needsDocumentRefresh = false
            } else if contentReadyGeneration != renderGeneration {
                needsDocumentRefresh = true
                return
            }
        } else {
            navigationGeneration += 1
            needsDocumentRefresh = false
        }
        let fragment = restoredEntry?.fragment ?? urlFragment
        pendingFragment = fragment
        pendingScrollRatio = nil
        pendingScrollY = restoredEntry?.scrollY
        currentURL = documentURL; window?.representedURL = documentURL; window?.title = documentURL.lastPathComponent
        if changedDocument {
            tocRoots = []; tocOutline.reloadData()
            onDocumentChange?(documentURL)
            if !options.isDialectExplicit {
                userSelectedDialect = nil
            }
            if isFileNavigatorVisible {
                vaultNavigatorView?.setRoot(documentURL: documentURL)
            }
        }

        if !preserveScroll && entry == nil && !isNavigatingHistory {
            let previousIndex = navigationHistory.currentIndex
            self.navigationHistory.push(url: documentURL, fragment: fragment, currentScrollRatio: nil)
            self.updateBackForwardControls()
            if contentReadyGeneration == renderGeneration {
                recordPosition(at: previousIndex)
            }
        }

        let scrollScript = preserveScroll && restoredEntry == nil ? Self.measureScrollJS : nil
        renderGeneration += 1
        let generation = renderGeneration
        let render: (Any?) -> Void = { [weak self] position in
            guard let self, self.renderGeneration == generation else { return }
            self.render(documentURL, position: position, restoring: restoredEntry)
        }
        if let scrollScript { webView.evaluateJavaScript(scrollScript) { position, _ in render(position) } } else { render(nil) }
        watcher?.invalidate()
        watcher = FileWatcher(url: documentURL) { [weak self] in self?.openDocument(documentURL, preserveScroll: true) }
    }

    private func render(_ url: URL, position: Any?, restoring entry: NavigationEntry?) {
        guard !isTornDown, currentURL == url else { return }
        DiagramRenderingService.shared.cancel(owner: diagramOwner)
        let generation = renderGeneration
        let theme = options.theme, fullWidth = isFullWidth
        let diagramTheme: String = {
            if theme != .system { return theme.rawValue }
            return window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
        }()
        let scrollRatio: Double? = {
            if let entry { return entry.fragment == nil ? entry.scrollRatio ?? 0 : nil }
            guard let dictionary = position as? [String: Any], let y = dictionary["y"] as? Double, let h = dictionary["h"] as? Double, h > 0 else { return 0 }
            return y / h
        }()
        renderOperation?.cancel()

        if position == nil, let eagerTask = EagerDocumentLoader.take(for: url) {
            Task { @MainActor [weak self] in
                guard self?.renderGeneration == generation else { return }
                do {
                    let rendered = try await eagerTask.value
                    guard let self, self.renderGeneration == generation else { return }
                    self.currentDialect = rendered.dialect
                    let html = HTMLDocument.make(body: rendered.body, title: rendered.title ?? url.lastPathComponent, theme: theme, fullWidth: fullWidth, baseURL: url.deletingLastPathComponent(), generation: generation)
                    self.isRestoringDocumentZoom = true
                    self.pendingScrollRatio = scrollRatio
                    self.profiler.mark("markdown.ready")
                    self.loadRenderedHTML(html, baseURL: url.deletingLastPathComponent())
                    self.profiler.mark("html.loaded")
                } catch {
                    guard let self, self.renderGeneration == generation else { return }
                    self.isRestoringDocumentZoom = false
                    self.showDocumentReadFailure(error)
                }
            }
            return
        }

        let operation = BlockOperation()
        let userDialect = self.userSelectedDialect
        let basePipeline = self.pipeline
        let options = self.options
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard !operation.isCancelled else { return }
                let source = MarkdownDocument.prepareSource(String(decoding: data, as: UTF8.self), for: url)
                let pipeline: MarkdownPipeline = {
                    if let userDialect {
                        return MarkdownPipeline(dialect: userDialect, mermaid: options.mermaid, isDialectExplicit: true)
                    }
                    return basePipeline
                }()
                let rendered = autoreleasepool { pipeline.render(source, diagramTheme: diagramTheme) }
                guard !operation.isCancelled else { return }
                let html = HTMLDocument.make(body: rendered.body, title: rendered.title ?? url.lastPathComponent, theme: theme, fullWidth: fullWidth, baseURL: url.deletingLastPathComponent(), generation: generation)
                let renderedDialect = rendered.dialect
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.renderGeneration == generation else { return }
                    self.currentDialect = renderedDialect
                    self.isRestoringDocumentZoom = true
                    self.pendingScrollRatio = scrollRatio
                    self.profiler.mark("markdown.ready")
                    self.loadRenderedHTML(html, baseURL: url.deletingLastPathComponent())
                    self.profiler.mark("html.loaded")
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.renderGeneration == generation else { return }
                    self.isRestoringDocumentZoom = false
                    self.showDocumentReadFailure(error)
                }
            }
        }
        renderOperation = operation
        renderQueue.addOperation(operation)
    }

    private func loadRenderedHTML(_ html: String, baseURL: URL?) {
        if hasLoadedDocument && !webView.isLoading {
            let generation = renderGeneration
            webView.callAsyncJavaScript("""
                const next = new DOMParser().parseFromString(html, 'text/html');
                window.__mdvuDisposeArticle?.();
                const range = next.createRange();
                range.selectNodeContents(next.querySelector('article'));
                const contents = range.extractContents();
                document.title = next.title;
                document.documentElement.className = next.documentElement.className;
                document.documentElement.dataset.theme = next.documentElement.dataset.theme;
                let base = document.querySelector('head base');
                const meta = document.querySelector('meta[name="mdvu-generation"]');
                if (meta) meta.content = next.querySelector('meta[name="mdvu-generation"]').content;
                const nextBase = next.querySelector('head base');
                if (nextBase) { if (!base) { base = document.createElement('base'); document.head.prepend(base); } base.href = nextBase.href; }
                else { base?.remove(); }
                document.querySelector('article').replaceChildren(contents);
                window.__mdvuInitArticle?.();
                """, arguments: ["html": html], in: nil, in: .page) { [weak self] result in
                    guard let self, self.renderGeneration == generation else { return }
                    switch result {
                    case .success: self.documentContentReady(generation: generation)
                    case .failure:
                        self.hasLoadedDocument = false
                        self.loadRenderedHTML(html, baseURL: baseURL)
                    }
                }
            return
        }
        loadedRuntimes.removeAll()
        let generation = renderGeneration
        let navigation: WKNavigation?

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mdvu-renders-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempFile = tempDir.appendingPathComponent("render-\(UUID().uuidString).html")
        do {
            try html.write(to: tempFile, atomically: true, encoding: .utf8)
            if let old = currentRenderFileURL {
                try? FileManager.default.removeItem(at: old)
            }
            currentRenderFileURL = tempFile
            navigation = webView.loadFileURL(tempFile, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        } catch {
            navigation = webView.loadHTMLString(html, baseURL: baseURL)
        }
        if let navigation {
            pendingFullLoad = (navigation, generation)
        } else {
            pendingFullLoad = nil
            fullLoadFailed(generation: generation)
        }
    }

    private func fullLoadFailed(generation: Int) {
        guard !isTornDown, generation == renderGeneration else { return }
        if options.snapshotPath != nil { fail("unable to display document for snapshot") }
        failedLoadGeneration = generation
        hasLoadedDocument = false
        if needsDocumentRefresh, let currentURL {
            openDocument(currentURL, preserveScroll: true)
        } else {
            window?.title = "Unable to display document"
        }
    }

    private func showDocumentReadFailure(_ error: Error) {
        if options.snapshotPath != nil {
            fail("unable to open document for snapshot: \(error.localizedDescription)")
        }
        showMessage("Unable to open document", detail: error.localizedDescription)
    }

    private func showMessage(_ title: String, detail: String) {
        isRestoringDocumentZoom = false
        loadRenderedHTML(HTMLDocument.make(body: "<div class=\"empty\"><h1>\(HTML.escape(title))</h1><p>\(HTML.escape(detail))</p></div>", title: title, theme: options.theme, fullWidth: isFullWidth, generation: renderGeneration), baseURL: nil)
    }
    private func handleDrop(_ urls: [URL]) { urls.forEach { onOpenURL?($0) } }
    private var effectiveAppearanceIsDark: Bool { window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func appearanceDidChange() {
        guard options.theme == .system else { return }
        let isDark = effectiveAppearanceIsDark
        guard systemAppearanceIsDark != isDark else { return }
        systemAppearanceIsDark = isDark
        if let currentURL { openDocument(currentURL, preserveScroll: true) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? TOCNode)?.children.count ?? tocRoots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? TOCNode)?.children[index] ?? tocRoots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? TOCNode)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TOCNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("tocCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? NSTableCellView()
        if cell.textField == nil {
            let field = NSTextField(labelWithString: "")
            field.font = .systemFont(ofSize: SidebarSizing.fontSize); field.lineBreakMode = .byTruncatingTail
            cell.addSubview(field); field.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4), field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            cell.textField = field; cell.identifier = id
        }
        cell.textField?.stringValue = node.heading.title
        cell.toolTip = node.heading.title
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        activateSelectedTOCHeading()
    }

    private func activateSelectedTOCHeading() {
        let row = tocOutline.selectedRow
        guard row >= 0, let node = tocOutline.item(atRow: row) as? TOCNode else { return }
        scrollToFragment(node.heading.id, updateHistory: true)
    }

    private func updateTableOfContents(_ headings: [TOCHeading]) {
        var roots: [TOCNode] = []
        var stack: [TOCNode] = []
        for heading in headings {
            let node = TOCNode(heading)
            while let parent = stack.last, parent.heading.level >= heading.level { stack.removeLast() }
            if let parent = stack.last { parent.children.append(node) } else { roots.append(node) }
            stack.append(node)
        }
        tocRoots = roots
        tocOutline.reloadData()
        if headings.count <= SidebarSizing.expandAllLimit {
            tocOutline.expandItem(nil, expandChildren: true)
        } else {
            for root in roots {
                tocOutline.expandItem(root)
            }
        }
        applySidebarSizing()
    }

    private func scrollToFragment(_ fragment: String, updateHistory: Bool) {
        guard let literal = jsLiteral(for: fragment) else { return }
        webView.evaluateJavaScript("window.__mdvuScrollToFragment?.(\(literal), \(updateHistory ? "true" : "false"))")
    }

    private func updateSplitHoldingPriorities() {
        for (index, subview) in split.arrangedSubviews.enumerated() {
            if subview === webView {
                split.setHoldingPriority(.defaultLow, forSubviewAt: index)
            } else {
                split.setHoldingPriority(.defaultHigh, forSubviewAt: index)
            }
        }
    }

    private func rebuildSplitSubviews() {
        isApplyingSidebarPosition = true
        defer { isApplyingSidebarPosition = false }

        if isSidebarVisible {
            sidebarContainer.frame.size.width = lastSidebarWidth
        }
        if isFileNavigatorVisible, let nav = vaultNavigatorView {
            nav.frame.size.width = lastNavigatorWidth
        }

        var desiredSubviews: [NSView] = []
        if isSidebarVisible {
            desiredSubviews.append(sidebarContainer)
        }
        desiredSubviews.append(webView)
        if isFileNavigatorVisible, let nav = vaultNavigatorView {
            desiredSubviews.append(nav)
        }

        if split.arrangedSubviews != desiredSubviews {
            for subview in split.arrangedSubviews where !desiredSubviews.contains(subview) {
                split.removeArrangedSubview(subview)
                subview.removeFromSuperview()
            }
            for (i, desired) in desiredSubviews.enumerated() {
                if i < split.arrangedSubviews.count {
                    if split.arrangedSubviews[i] !== desired {
                        split.insertArrangedSubview(desired, at: i)
                    }
                } else {
                    split.addArrangedSubview(desired)
                }
            }
            split.adjustSubviews()
        }

        updateSplitHoldingPriorities()
        applyAllDividerPositions()
    }

    private func applyAllDividerPositions() {
        guard split.bounds.width > 0 else { return }
        isApplyingSidebarPosition = true
        defer { isApplyingSidebarPosition = false }

        let totalWidth = split.bounds.width
        var leftWidth: CGFloat = 0
        if isSidebarVisible {
            leftWidth = max(SidebarSizing.minimumWidth, min(lastSidebarWidth, maximumSidebarWidth(in: split)))
        }

        if isSidebarVisible && isFileNavigatorVisible {
            let maxNavForAvailable = max(180, totalWidth - leftWidth - 200)
            let maxNavWidth = min(450, min(maxNavForAvailable, max(240, floor(totalWidth * 0.45))))
            let clampedNavWidth = max(180, min(lastNavigatorWidth, maxNavWidth))

            split.setPosition(leftWidth, ofDividerAt: 0)
            let rightCoord = totalWidth - clampedNavWidth
            split.setPosition(rightCoord, ofDividerAt: 1)
            lastSidebarWidth = leftWidth
            lastNavigatorWidth = clampedNavWidth
        } else if isSidebarVisible {
            split.setPosition(leftWidth, ofDividerAt: 0)
            lastSidebarWidth = leftWidth
        } else if isFileNavigatorVisible {
            let maxNavForAvailable = max(180, totalWidth - 200)
            let maxNavWidth = min(450, min(maxNavForAvailable, max(240, floor(totalWidth * 0.45))))
            let clampedNavWidth = max(180, min(lastNavigatorWidth, maxNavWidth))

            let rightCoord = totalWidth - clampedNavWidth
            split.setPosition(rightCoord, ofDividerAt: 0)
            lastNavigatorWidth = clampedNavWidth
        }
    }

    @objc func toggleContents(_ sender: Any?) {
        if isSidebarVisible {
            lastSidebarWidth = max(SidebarSizing.minimumWidth, sidebarContainer.frame.width)
        }
        isSidebarVisible.toggle()
        UserDefaults.standard.set(isSidebarVisible, forKey: "layout.sidebarVisible")
        preserveReadingAnchor("panes") { [weak self] in self?.rebuildSplitSubviews() }
        updateSidebarControl()
    }

    @objc func toggleFileNavigator(_ sender: Any?) {
        if isFileNavigatorVisible, let nav = vaultNavigatorView {
            lastNavigatorWidth = max(180, nav.frame.width)
        }
        isFileNavigatorVisible.toggle()
        UserDefaults.standard.set(isFileNavigatorVisible, forKey: "layout.fileNavigatorVisible")
        if isFileNavigatorVisible {
            if vaultNavigatorView == nil { createFileNavigator() }
            if let docURL = currentURL {
                vaultNavigatorView?.setRoot(documentURL: docURL)
            }
        }
        preserveReadingAnchor("panes") { [weak self] in self?.rebuildSplitSubviews() }
        updateFileNavigatorControl()
    }

    private func applySidebarSizing() {
        guard isSidebarVisible, sidebarContainer.superview === split else { return }
        let sizing = SidebarSizing.widths(splitWidth: split.bounds.width)
        applySidebarPosition(hasUserResizedSidebar ? min(lastSidebarWidth, sizing.maximum) : sizing.suggested)
    }

    private func maximumSidebarWidth(in splitView: NSSplitView) -> CGFloat {
        SidebarSizing.widths(splitWidth: splitView.bounds.width).maximum
    }

    private func applySidebarPosition(_ width: CGFloat) {
        let constrained = max(SidebarSizing.minimumWidth, min(width, maximumSidebarWidth(in: split)))
        lastSidebarWidth = constrained
        applyAllDividerPositions()
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let totalWidth = splitView.bounds.width
        let maxNavWidth = min(450, max(240, floor(totalWidth * 0.45)))
        if isSidebarVisible && isFileNavigatorVisible {
            if dividerIndex == 0 {
                return max(SidebarSizing.minimumWidth, proposedMinimumPosition)
            } else {
                let minXForWebView = sidebarContainer.frame.width + 200
                let minXForNav = totalWidth - maxNavWidth
                return max(max(minXForWebView, minXForNav), proposedMinimumPosition)
            }
        } else if isSidebarVisible {
            return dividerIndex == 0 ? max(SidebarSizing.minimumWidth, proposedMinimumPosition) : proposedMinimumPosition
        } else if isFileNavigatorVisible {
            let minXForWebView: CGFloat = 200
            let minXForNav = totalWidth - maxNavWidth
            return max(max(minXForWebView, minXForNav), proposedMinimumPosition)
        }
        return proposedMinimumPosition
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let totalWidth = splitView.bounds.width
        if isSidebarVisible && isFileNavigatorVisible {
            if dividerIndex == 0 {
                return min(maximumSidebarWidth(in: splitView), proposedMaximumPosition)
            } else {
                let rightLimit = totalWidth - 180
                return min(rightLimit, proposedMaximumPosition)
            }
        } else if isSidebarVisible {
            return dividerIndex == 0 ? min(maximumSidebarWidth(in: splitView), proposedMaximumPosition) : proposedMaximumPosition
        } else if isFileNavigatorVisible {
            let rightLimit = totalWidth - 180
            return min(rightLimit, proposedMaximumPosition)
        }
        return proposedMaximumPosition
    }

    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        view === webView
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !isApplyingSidebarPosition else { return }
        if isSidebarVisible, sidebarContainer.superview === split, sidebarContainer.frame.width >= SidebarSizing.minimumWidth {
            let maximum = maximumSidebarWidth(in: split)
            if sidebarContainer.frame.width > maximum + 0.5 {
                applySidebarPosition(maximum)
                return
            }
            lastSidebarWidth = sidebarContainer.frame.width
            if NSApp.currentEvent?.type == .leftMouseDragged {
                hasUserResizedSidebar = true
            }
        }
        if isFileNavigatorVisible, let nav = vaultNavigatorView, nav.superview === split, nav.frame.width >= 180 {
            lastNavigatorWidth = nav.frame.width
            if NSApp.currentEvent?.type == .leftMouseDragged {
                hasUserResizedNavigator = true
            }
        }
    }

    private func documentContentReady(generation: Int) {
        guard !isTornDown, generation == renderGeneration, contentReadyGeneration != generation else { return }
        contentReadyGeneration = generation
        pendingFullLoad = nil
        failedLoadGeneration = nil
        hasLoadedDocument = true
        profiler.mark("webview.firstContent")
        if abs(webView.pageZoom - targetPageZoom) > 0.001 {
            webView.pageZoom = targetPageZoom
        }
        if abs(webView.magnification - 1.0) > 0.001 {
            webView.setMagnification(1.0, centeredAt: CGPoint.zero)
        }
        isRestoringDocumentZoom = false
        updateZoomControls()
        // The TOC notification can be deduplicated when two files have the same headings.
        if let fragment = pendingFragment {
            pendingFragment = nil
            scrollToFragment(fragment, updateHistory: false)
        } else if let ratio = pendingScrollRatio {
            pendingScrollRatio = nil
            webView.evaluateJavaScript(Self.restoreScrollJS(ratio: ratio, y: pendingScrollY))
        }
        pendingScrollY = nil
        if needsDocumentRefresh, let currentURL {
            needsDocumentRefresh = false
            openDocument(currentURL, preserveScroll: true)
            return
        }
        if let auditScript {
            if !UIAudit.reportOnly {
                window?.orderFrontRegardless()
                NSApp.activate(ignoringOtherApps: true)
            }
            webView.evaluateJavaScript(auditScript, completionHandler: nil)
        }
        if let query = searchField?.stringValue, !query.isEmpty { performFind(query) }
        if options.snapshotPath != nil, auditScript == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.renderGeneration == generation,
                      self.scheduledSnapshotGeneration != generation else { return }
                self.profiler.mark("snapshot.preparationDeadline")
                self.captureSnapshotIfRequested()
            }
        }
        webView.evaluateJavaScript("!!document.querySelector('.math-inline,.math-display')") { [weak self] value, _ in
            guard let self, self.renderGeneration == generation else { return }
            if value as? Bool == true, !self.loadedRuntimes.contains("katex") {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let script = ResourceLoader.katexJavaScript
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.renderGeneration == generation else { return }
                        self.webView.evaluateJavaScript(script) { [weak self] _, error in
                            guard let self, self.renderGeneration == generation else { return }
                            if error == nil { self.loadedRuntimes.insert("katex") }
                            self.finishInitialRender(generation: generation)
                        }
                    }
                }
            } else { self.finishInitialRender(generation: generation) }
        }
    }

    private func finishInitialRender(generation: Int) {
        let takeSnapshot = options.snapshotPath != nil && auditScript == nil
        let imagePreparation = takeSnapshot
            ? """
              if (window.__mdvuPrepareSnapshot) await window.__mdvuPrepareSnapshot();
              else await window.__mdvuRenderDiagrams?.();
              """
            : "await window.__mdvuRenderDiagrams?.();"
        webView.callAsyncJavaScript("window.__mdvuRenderMath?.(); \(imagePreparation) return true;", arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self, self.renderGeneration == generation else { return }
            if takeSnapshot, self.scheduledSnapshotGeneration != generation,
               case .failure(let error) = result {
                fail("could not prepare the snapshot: \(error.localizedDescription)")
            }
            self.profiler.mark("render.complete")
            self.captureSnapshotIfRequested()
        }
    }

    private func captureSnapshotIfRequested() {
        let generation = renderGeneration
        guard scheduledSnapshotGeneration != generation, let path = options.snapshotPath,
              auditScript == nil || auditFinished else { return }
        scheduledSnapshotGeneration = generation
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self, !self.isTornDown, self.renderGeneration == generation else { return }
            self.writeSnapshot(to: path)
        }
    }

    private func writeSnapshot(to path: String) {
        if UIAudit.screenIsLocked { fail("cannot capture a snapshot while the screen is locked") }
        guard let number = window?.windowNumber,
              let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(number), [.boundsIgnoreFraming, .nominalResolution]),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            fail("could not capture snapshot for '\(path)'")
        }
        do {
            try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            fail("could not write snapshot '\(path)': \(error.localizedDescription)")
        }
        finishedSnapshotRun = true
        NSApp.terminate(nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let load = pendingFullLoad, load.navigation === navigation else { return }
        documentContentReady(generation: load.generation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failPendingLoad(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failPendingLoad(navigation)
    }

    private func failPendingLoad(_ navigation: WKNavigation!) {
        guard let load = pendingFullLoad, load.navigation === navigation else { return }
        pendingFullLoad = nil
        fullLoadFailed(generation: load.generation)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let load = pendingFullLoad { failPendingLoad(load.navigation) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if navigationAction.targetFrame?.isMainFrame == false, url.absoluteString == "about:srcdoc" {
            decisionHandler(.allow); return
        }
        if navigationAction.navigationType != .linkActivated {
            let ownDocument = currentRenderFileURL?.standardizedFileURL == url.standardizedFileURL
            decisionHandler(ownDocument || url.absoluteString == "about:blank" ? .allow : .cancel)
            return
        }
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url); decisionHandler(.cancel); return }
        if let currentURL, let fragment = MarkdownLinkRouting.internalFragment(in: url, currentDocument: currentURL) {
            scrollToFragment(fragment, updateHistory: true); decisionHandler(.cancel); return
        }
        if url.isFileURL, MarkdownDocument.isSupported(url: url) {
            openDocument(url); decisionHandler(.cancel)
            return
        }
        if url.scheme == "file" { NSWorkspace.shared.open(url); decisionHandler(.cancel); return }
        // Markdown is untrusted: unknown, data, and javascript schemes never load.
        decisionHandler(.cancel)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "documentReady" {
            if message.frameInfo.isMainFrame, let generation = message.body as? Int {
                documentContentReady(generation: generation)
            }
            return
        }
        if message.name == "uiControl", auditScript != nil {
            if message.body as? String == "auditFrame" {
                // Inactive WebKit windows can clamp JS timers to one second.
                // Only the correctness runner uses this clock.
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
                    self?.webView.evaluateJavaScript("window.__mdvuAuditFrame?.()")
                }
                return
            }
            if let request = message.body as? [String: Any], let checkpoint = request["checkpoint"] as? String {
                FileHandle.standardError.write(Data(("mdvu.audit " + checkpoint + "\n").utf8))
                return
            }
            if message.body as? String == "zoomIn" { zoomIn(nil) }
            if message.body as? String == "zoomOut" { zoomOut(nil) }
            if let request = message.body as? [String: Any], let id = request["id"] as? Int {
                let action = request["action"] as? String ?? "state"
                switch action {
                case "zoomIn": zoomIn(nil)
                case "zoomOut": zoomOut(nil)
                case "zoomReset": resetZoom(nil)
                case "zoomSet": applyPageZoom(ZoomPolicy.parseManualInput(request["value"] as? String ?? "", fallback: effectiveZoom), resetMagnification: true)
                case "toc": toggleContents(nil)
                case "navigator": toggleFileNavigator(nil)
                case "fullWidth": toggleFullWidth(nil)
                case "fullscreen":
                    // Basic audits stay above RDP; fullscreen uses a regular
                    // primary window, as in an ordinary application launch.
                    window?.level = .normal
                    window?.collectionBehavior = [.fullScreenPrimary, .managed]
                    NSApp.activate(ignoringOtherApps: true)
                    window?.makeKeyAndOrderFront(nil)
                    auditFullScreenTransitioning = true
                    window?.toggleFullScreen(nil)
                case "navTree": vaultNavigatorView?.setMode(.tree)
                case "navList": vaultNavigatorView?.setMode(.list)
                default: break
                }
                let branch = (0..<tocOutline.numberOfRows).lazy.compactMap { self.tocOutline.item(atRow: $0) }.first { tocOutline.isExpandable($0) }
                if let branch {
                    if action == "tocCollapse" { tocOutline.collapseItem(branch) }
                    if action == "tocExpand" { tocOutline.expandItem(branch) }
                }
                let state: [String: Any] = ["id": id, "zoom": effectiveZoom, "toc": isSidebarVisible,
                    "navigator": isFileNavigatorVisible, "fullWidth": isFullWidth,
                    "fullscreen": window?.styleMask.contains(.fullScreen) ?? false,
                    "fullscreenTransitioning": auditFullScreenTransitioning,
                    "tocRows": tocOutline.numberOfRows, "tocBranch": branch.map { tocOutline.isItemExpanded($0) as Any } ?? NSNull(),
                    "nav": vaultNavigatorView?.auditOutline(action: action) ?? [:]]
                if let data = try? JSONSerialization.data(withJSONObject: state), let json = String(data: data, encoding: .utf8) {
                    webView.evaluateJavaScript("window.__mdvuAuditNative=\(json);void 0", completionHandler: nil)
                }
            }
            return
        }
        if message.name == "diagramCancel" { DiagramRenderingService.shared.cancel(owner: diagramOwner); return }
        if message.name == "diagramRender", !isTornDown, message.frameInfo.isMainFrame, let request = message.body as? [String: Any] {
            let generation = renderGeneration
            DiagramRenderingService.shared.submit(owner: diagramOwner, request: request) { [weak self] result in
                guard let self, !self.isTornDown, self.renderGeneration == generation,
                      let data = try? JSONSerialization.data(withJSONObject: result), let json = String(data: data, encoding: .utf8) else { return }
                self.webView.evaluateJavaScript("window.__mdvuDiagramResult?.(\(json)); void 0", completionHandler: nil)
            }
            return
        }
        if message.name == "uiTest", auditScript != nil, var result = message.body as? [String: Any] {
            var checks = result["checks"] as? [String: Bool] ?? [:]
            if isSidebarVisible, !hasUserResizedSidebar {
                let sizing = SidebarSizing.widths(splitWidth: split.bounds.width)
                checks["nativeTOCInitialWidth"] = abs(sidebarContainer.frame.width - sizing.suggested) < 2
                result["sidebarWidth"] = sidebarContainer.frame.width
            }
            if result["idleProbe"] as? Bool == true { checks["rendererReleased"] = !DiagramRenderingService.shared.hasRenderer }
            result["checks"] = checks
            result["passed"] = (result["passed"] as? Bool == true) && checks.values.allSatisfy { $0 }
            if let path = ProcessInfo.processInfo.environment["MDVU_UI_RESULT_FILE"] {
                do {
                    let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                } catch {
                    fail("could not write UI audit result ‘\(path)’: \(error.localizedDescription)")
                }
            }
            if UIAudit.reportOnly {
                finishedSnapshotRun = true
                NSApp.terminate(nil)
                return
            }
            auditFinished = true
            profiler.mark("ui.checked")
            captureSnapshotIfRequested()
            return
        }
        if message.name == "diagramCache", let body = message.body as? [String: Any], let key = body["key"] as? String, let svg = body["svg"] as? String {
            DiagramCache.enqueueWrite(key: key, svg: svg)
            return
        }
        if message.name == "tableOfContents", message.frameInfo.isMainFrame {
            let entries: [[String: Any]]
            if let body = message.body as? [String: Any], body["generation"] as? Int == renderGeneration,
               let headings = body["entries"] as? [[String: Any]] {
                entries = headings
            } else if !MdvuCoreBridge.shared.supportsFastTOC, let headings = message.body as? [[String: Any]] {
                entries = headings
            } else {
                return
            }
            let headings = entries.compactMap { item -> TOCHeading? in
                guard let level = (item["level"] as? NSNumber)?.intValue, let title = item["title"] as? String, let id = item["id"] as? String else { return nil }
                return TOCHeading(level: level, title: title, id: id)
            }
            updateTableOfContents(headings)
            return
        }
        if message.name == "navigationHistory", let body = message.body as? [String: Any], let fragment = body["fragment"] as? String {
            let matchesGeneration = body["generation"] as? Int == renderGeneration
            let legacyMessage = !MdvuCoreBridge.shared.supportsFastTOC && contentReadyGeneration == renderGeneration
            guard message.frameInfo.isMainFrame, matchesGeneration || legacyMessage,
                  !isNavigatingHistory, let url = currentURL else { return }
            let previousIndex = navigationHistory.currentIndex
            if let y = body["previousY"] as? Double, let height = body["previousHeight"] as? Double, height > 0 {
                navigationHistory.recordScrollRatio(y / height, at: previousIndex, y: y)
            }
            navigationHistory.push(url: url, fragment: fragment)
            updateBackForwardControls()
            return
        }
    }

    @objc func reload(_ sender: Any?) { if let currentURL { openDocument(currentURL, preserveScroll: true) } }
    @objc func toggleFullWidth(_ sender: Any?) {
        isFullWidth.toggle()
        UserDefaults.standard.set(isFullWidth, forKey: "layout.fullWidth")
        updateFullWidthControl()
        preserveReadingAnchor("width") { [weak self] in
            guard let self else { return }
            self.webView.evaluateJavaScript("document.documentElement.classList.toggle('full-width', \(self.isFullWidth ? "true" : "false"))")
        }
    }

    @objc private func backForwardAction(_ sender: Any?) {
        if let control = sender as? NSSegmentedControl {
            if control.selectedSegment == 0 {
                goBack(sender)
            } else if control.selectedSegment == 1 {
                goForward(sender)
            }
        } else if let group = sender as? NSToolbarItemGroup {
            if group.selectedIndex == 0 {
                goBack(sender)
            } else if group.selectedIndex == 1 {
                goForward(sender)
            }
        }
    }

    var canGoBack: Bool { navigationHistory.canGoBack }
    var canGoForward: Bool { navigationHistory.canGoForward }

    private func navigateHistory(step: @escaping (Double?) -> NavigationEntry?) {
        let index = navigationHistory.currentIndex
        guard let target = step(nil) else { return }
        if contentReadyGeneration == renderGeneration {
            recordPosition(at: index)
        }
        self.restoreNavigationEntry(target)
        self.updateBackForwardControls()
    }

    @objc func goBack(_ sender: Any? = nil) {
        guard navigationHistory.canGoBack else { return }
        navigateHistory { [navigationHistory] in navigationHistory.goBack(currentScrollRatio: $0) }
    }

    @objc func goForward(_ sender: Any? = nil) {
        guard navigationHistory.canGoForward else { return }
        navigateHistory { [navigationHistory] in navigationHistory.goForward(currentScrollRatio: $0) }
    }

    private func restoreNavigationEntry(_ entry: NavigationEntry) {
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }

        if contentReadyGeneration == renderGeneration, entry.url.standardizedFileURL == currentURL?.standardizedFileURL {
            navigationGeneration += 1
            if let fragment = entry.fragment {
                scrollToFragment(fragment, updateHistory: false)
            } else if let ratio = entry.scrollRatio {
                webView.evaluateJavaScript(Self.restoreScrollJS(ratio: ratio, y: entry.scrollY))
            } else {
                webView.evaluateJavaScript("scrollTo(0, 0)")
            }
        } else {
            openDocument(entry.url, restoring: entry)
        }
    }

    private func recordPosition(at index: Int) {
        guard navigationHistory.entries.indices.contains(index) else { return }
        let entry = navigationHistory.entries[index]
        webView.evaluateJavaScript(Self.measureScrollJS) { [weak self] result, _ in
            guard let history = self?.navigationHistory, history.entries.indices.contains(index),
                  history.entries[index] == entry, let metrics = result as? [String: Any],
                  let y = metrics["y"] as? Double, let height = metrics["h"] as? Double, height > 0 else { return }
            history.recordScrollRatio(y / height, at: index, y: y)
        }
    }

    private func updateBackForwardControls() {
        backForwardControl?.setEnabled(navigationHistory.canGoBack, forSegment: 0)
        backForwardControl?.setEnabled(navigationHistory.canGoForward, forSegment: 1)
        if let group = backForwardToolbarItem as? NSToolbarItemGroup, group.subitems.count >= 2 {
            group.subitems[0].isEnabled = navigationHistory.canGoBack
            group.subitems[1].isEnabled = navigationHistory.canGoForward
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == Self.backForwardItem {
            updateBackForwardControls()
            return navigationHistory.canGoBack || navigationHistory.canGoForward
        }
        return true
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(goBack(_:)) { return navigationHistory.canGoBack }
        if menuItem.action == #selector(goForward(_:)) { return navigationHistory.canGoForward }
        if menuItem.action == #selector(toggleFullWidth(_:)) { menuItem.state = isFullWidth ? .on : .off }
        if menuItem.action == #selector(toggleContents(_:)) {
            menuItem.state = isSidebarVisible ? .on : .off
            menuItem.title = isSidebarVisible ? "Hide Table of Contents" : "Show Table of Contents"
        }
        if menuItem.action == #selector(toggleFileNavigator(_:)) {
            menuItem.state = isFileNavigatorVisible ? .on : .off
            menuItem.title = isFileNavigatorVisible ? "Hide File Navigator" : "Show File Navigator"
            return true
        }
        if menuItem.action == #selector(selectDialectAuto(_:)) {
            menuItem.state = userSelectedDialect == nil ? .on : .off
            return true
        }
        if menuItem.action == #selector(selectDialect(_:)) {
            menuItem.state = menuItem.representedObject as? String == currentDialect.rawValue ? .on : .off
            return true
        }
        if menuItem.action == #selector(zoomIn(_:)) { return effectiveZoom < (ZoomPolicy.maximum - 0.005) }
        if menuItem.action == #selector(zoomOut(_:)) { return effectiveZoom > (ZoomPolicy.minimum + 0.005) }
        if menuItem.action == #selector(resetZoom(_:)) {
            return abs(effectiveZoom - 1.0) > 0.005
        }
        return true
    }

    @objc func selectDialectAuto(_ sender: Any?) {
        guard userSelectedDialect != nil else { return }
        userSelectedDialect = nil
        if let currentURL {
            openDocument(currentURL, preserveScroll: true)
        }
    }

    @objc func selectDialect(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let dialect = MarkdownDialect.from(string: raw) {
            setDialect(dialect)
        }
    }

    func setDialect(_ newDialect: MarkdownDialect) {
        guard userSelectedDialect != newDialect else { return }
        userSelectedDialect = newDialect
        currentDialect = newDialect
        if let currentURL {
            openDocument(currentURL, preserveScroll: true)
        }
    }

    @objc func zoomIn(_ sender: Any?) {
        let current = effectiveZoom
        let next = ZoomPolicy.nextStep(from: current)
        applyPageZoom(next)
    }

    @objc func zoomOut(_ sender: Any?) {
        let current = effectiveZoom
        let prev = ZoomPolicy.previousStep(from: current)
        applyPageZoom(prev)
    }

    @objc func resetZoom(_ sender: Any?) {
        applyPageZoom(1.0, resetMagnification: true)
    }

    @objc private func zoomFieldAction(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    private var pendingLayoutChanges: [String: () -> Void] = [:]
    private var isCapturingReadingAnchor = false

    private func preserveReadingAnchor(_ kind: String, _ mutate: @escaping () -> Void) {
        if kind == "panes", !hasLoadedDocument { mutate(); return }
        pendingLayoutChanges[kind] = mutate
        guard !isCapturingReadingAnchor else { return }
        isCapturingReadingAnchor = true
        webView.evaluateJavaScript("window.__mdvuCaptureReadingAnchor?.()") { [weak self] token, _ in
            guard let self else { return }
            let changes = self.pendingLayoutChanges
            self.pendingLayoutChanges.removeAll(keepingCapacity: true)
            self.isCapturingReadingAnchor = false
            let oldZoom = self.webView.pageZoom
            changes.values.forEach { $0() }
            if let token = token as? NSNumber {
                let viewportScale = oldZoom == self.webView.pageZoom ? "null" : String(Double(oldZoom / self.webView.pageZoom))
                self.webView.evaluateJavaScript("window.__mdvuRestoreReadingAnchor?.(\(token.intValue), \(viewportScale))")
            }
        }
    }

    func applyPageZoom(_ zoom: CGFloat, resetMagnification: Bool = false) {
        let clamped = ZoomPolicy.clamp(zoom)
        targetPageZoom = clamped
        isApplyingPageZoom = true
        preserveReadingAnchor("zoom") { [weak self] in
            guard let self else { return }
            if resetMagnification || abs(self.webView.magnification - 1.0) > 0.005 {
                self.webView.setMagnification(1.0, centeredAt: CGPoint.zero)
            }
            self.webView.pageZoom = self.targetPageZoom
            self.isApplyingPageZoom = false
            self.updateZoomControls()
        }
        updateZoomControls()
    }

    func setUnifiedMagnification(_ magnification: CGFloat, centeredAt centerPoint: CGPoint? = nil) {
        applyPageZoom(magnification, resetMagnification: true)
    }

    func updateZoomControls() {
        let current = effectiveZoom
        if auditScript != nil {
            webView.evaluateJavaScript("window.__mdvuAuditZoom=\(Double(webView.pageZoom)); void 0", completionHandler: nil)
        }
        zoomMinusButton?.isEnabled = current > (ZoomPolicy.minimum + 0.005)
        zoomPlusButton?.isEnabled = current < (ZoomPolicy.maximum - 0.005)

        let formatted = ZoomPolicy.formatPercentage(current)
        if zoomField?.stringValue != formatted {
            zoomField?.stringValue = formatted
            if let editor = zoomField?.currentEditor() as? NSTextView, window?.firstResponder === editor {
                editor.string = formatted
                editor.selectAll(nil)
            }
        }
    }

    func syncLiveMagnification(ended: Bool = false) {
        updateZoomControls()
        if ended {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.settleMagnification()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.settleMagnification()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
                self?.settleMagnification(final: true)
            }
        }
    }

    private func settleMagnification(final: Bool = false) {
        if abs(webView.magnification - 1.0) <= 0.03 {
            if final && webView.magnification != 1.0 {
                webView.setMagnification(1.0, centeredAt: CGPoint.zero)
            }
        } else if abs(webView.magnification - 2.0) <= 0.03 {
            if final && webView.magnification != 2.0 {
                webView.setMagnification(2.0, centeredAt: CGPoint.zero)
            }
        }
        updateZoomControls()
    }

    func handleSmartMagnifyAnimation() {
        let start = CACurrentMediaTime()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.updateZoomControls()
            if CACurrentMediaTime() - start > 0.35 {
                t.invalidate()
                self.settleMagnification(final: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func isPointInWebView(_ pointInWindow: NSPoint) -> Bool {
        let pointInWebView = webView.convert(pointInWindow, from: nil)
        return webView.bounds.contains(pointInWebView)
    }

    func handleZoomScroll(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
        guard rawDelta != 0 else { return }
        let delta = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 0.005 : 0.08
        let scale = max(0.2, 1.0 + delta * factor)
        let curMag = webView.magnification
        let newMagnification = ZoomPolicy.clamp(curMag * scale)
        guard abs(newMagnification - curMag) > 0.0005 else { return }

        let mouseInWindow = event.locationInWindow
        let mouseInWebView = webView.convert(mouseInWindow, from: nil)
        let centerPoint = webView.bounds.contains(mouseInWebView) ? mouseInWebView : CGPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        applyMagnification(newMagnification, centeredAt: centerPoint)
    }

    func applyMagnification(_ newMag: CGFloat, centeredAt mousePoint: CGPoint) {
        let curMag = webView.magnification
        let clamped = ZoomPolicy.clamp(newMag)
        guard abs(clamped - curMag) > 0.0005 else { return }

        let mx = Double(mousePoint.x)
        let my = Double(mousePoint.y)
        let deltaX = mx * (1.0 / Double(curMag) - 1.0 / Double(clamped))
        let deltaY = my * (1.0 / Double(curMag) - 1.0 / Double(clamped))

        webView.setMagnification(clamped, centeredAt: CGPoint.zero)
        webView.evaluateJavaScript("window.scrollBy(\(deltaX), \(deltaY))")
        updateZoomControls()
    }

    @objc func openFileDialog(_ sender: Any? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Open Markdown, Diagram or Folder"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.folder] + MarkdownDocument.supportedDocumentExtensions.compactMap { UTType(filenameExtension: $0) } + [UTType(importedAs: "com.mdvu.diagram-source")]
        panel.directoryURL = currentURL?.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.loadTargetURL(url)
        }
    }

    func loadTargetURL(_ url: URL) {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            loadDirectory(standardized)
        } else if MarkdownDocument.isSupported(url: standardized) {
            openDocument(standardized)
        }
    }

    @objc func findText(_ sender: Any?) {
        if let searchToolbarItem { searchToolbarItem.beginSearchInteraction() }
        else if let searchField { window?.makeFirstResponder(searchField) }
    }

    @objc func findNextText(_ sender: Any?) { findNext() }
    @objc func findPreviousText(_ sender: Any?) { findPrevious() }

    @objc private func findFromSearchField(_ sender: NSSearchField) {
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            findPrevious()
        } else {
            findNext()
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField, field === searchField else { return }
        findWorkItem?.cancel()
        findRevision += 1
        let query = field.stringValue
        if query.isEmpty {
            clearFind()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.performFind(query) }
        findWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func performFind(_ query: String) {
        findWorkItem?.cancel()
        findWorkItem = nil
        guard !query.isEmpty else {
            clearFind()
            return
        }
        guard let literal = jsLiteral(for: query) else { return }
        findRevision += 1
        let revision = findRevision
        webView.evaluateJavaScript("window.__mdvuFind?.search(\(literal))") { [weak self] result, _ in
            guard let self, self.findRevision == revision, self.searchField?.stringValue == query else { return }
            self.updateFindCounter(result, query: query)
        }
    }

    private func stepFind(_ method: String) {
        guard let query = searchField?.stringValue, !query.isEmpty else { return }
        if findWorkItem != nil {
            performFind(query)
            return
        }
        findRevision += 1
        let revision = findRevision
        webView.evaluateJavaScript("window.__mdvuFind?.\(method)()") { [weak self] result, _ in
            guard let self, self.findRevision == revision, self.searchField?.stringValue == query else { return }
            self.updateFindCounter(result, query: query)
        }
    }

    private func findNext() { stepFind("next") }
    private func findPrevious() { stepFind("previous") }

    private func clearFind() {
        findWorkItem?.cancel()
        findWorkItem = nil
        findRevision += 1
        searchCountLabel.stringValue = ""
        webView.evaluateJavaScript("window.__mdvuFind?.clear()")
    }

    private func updateFindCounter(_ result: Any?, query: String) {
        guard let dict = result as? [String: Any],
              let count = dict["count"] as? Int,
              let current = dict["current"] as? Int else {
            searchCountLabel.stringValue = ""
            return
        }
        if query.isEmpty {
            searchCountLabel.stringValue = ""
        } else if count == 0 {
            searchCountLabel.stringValue = "0/0"
            searchCountLabel.textColor = .systemRed
        } else {
            searchCountLabel.stringValue = "\(current)/\(count)"
            searchCountLabel.textColor = .secondaryLabelColor
        }
    }
}

final class DropView: NSView {
    private let handler: ([URL]) -> Void
    var appearanceHandler: (() -> Void)?
    init(frame: NSRect, handler: @escaping ([URL]) -> Void) { self.handler = handler; super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); appearanceHandler?() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let objects = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] else { return false }; handler(objects); return true
    }
}

enum WindowFramePersistence {
    static func saveUserFrameBeforeZoom(_ window: NSWindow, usingName name: String) {
        if !window.isZoomed { window.saveFrame(usingName: name + ".unzoomed") }
    }

    @discardableResult
    static func restore(_ window: NSWindow, usingName name: String) -> Bool {
        let initialSize = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 1080, height: 760)).size
        guard window.setFrameUsingName(name) else { return false }
        guard window.isZoomed else { return true }

        // AppKit's frame autosave does not preserve the user state of zoom().
        // Restoring the expanded rectangle alone leaves nothing to zoom back to.
        // Re-enter zoom from the saved normal frame so AppKit owns both states.
        let screen = window.screen ?? NSScreen.main
        if !window.setFrameUsingName(name + ".unzoomed") || window.isZoomed {
            let visible = screen?.visibleFrame ?? window.frame
            let size = NSSize(width: min(initialSize.width, visible.width * 0.8),
                              height: min(initialSize.height, visible.height * 0.8))
            window.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                   width: size.width, height: size.height), display: false)
        }
        window.zoom(nil)
        return true
    }
}

final class DocumentWindow: NSWindow {
    weak var controller: DocumentWindowController?
    private var isZoomingWithScroll = false
    private let delayedTitlebarOpen = DelayedTitlebarOpen(interval: NSEvent.doubleClickInterval)
    private var titleClick: (screenPoint: NSPoint, filename: Bool)?
    private var nativeTitlebarActionHandled = false

    override func close() {
        delayedTitlebarOpen.cancel()
        if !isVisible {
            controller?.tearDown()
        }
        super.close()
    }

    override func resignKey() {
        delayedTitlebarOpen.cancel()
        titleClick = nil
        super.resignKey()
    }

    private func filenameField(in view: NSView) -> NSTextField? {
        guard view !== contentView else { return nil }
        if let field = view as? NSTextField, !title.isEmpty, field.stringValue == title { return field }
        for child in view.subviews {
            if let field = filenameField(in: child) { return field }
        }
        return nil
    }

    private func titlebarTarget(at point: NSPoint) -> Bool? {
        guard !styleMask.contains(.fullScreen), point.y >= contentLayoutRect.maxY,
              let frameView = contentView?.superview else { return nil }
        if let field = filenameField(in: frameView), field.convert(field.bounds, to: nil).contains(point) {
            return true
        }
        // Toolbar controls and their custom views keep their own click behavior.
        for item in toolbar?.items ?? [] {
            if let view = item.view, view.convert(view.bounds, to: nil).contains(point) { return nil }
        }
        var hit = frameView.hitTest(point)
        while let view = hit, view !== frameView {
            if view is NSControl || view is NSImageView { return nil }
            hit = view.superview
        }
        return false
    }

    private func handleTitlebarEvent(_ event: NSEvent) -> Bool {
        let hasModifier = !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if event.type == .leftMouseDown {
            delayedTitlebarOpen.cancel()
            titleClick = nil
            guard !hasModifier, attachedSheet == nil, let target = titlebarTarget(at: event.locationInWindow) else { return false }
            titleClick = (convertPoint(toScreen: event.locationInWindow), target)
            nativeTitlebarActionHandled = false
            if event.clickCount > 1 && event.clickCount.isMultiple(of: 2) {
                let before = frame
                super.sendEvent(event)
                nativeTitlebarActionHandled = frame != before || isMiniaturized
                return true
            }
        } else if event.type == .leftMouseDragged, let start = titleClick {
            let point = convertPoint(toScreen: event.locationInWindow)
            if hypot(point.x - start.screenPoint.x, point.y - start.screenPoint.y) > 4 {
                titleClick = nil
                delayedTitlebarOpen.cancel()
            }
        } else if event.type == .leftMouseUp {
            defer { titleClick = nil }
            guard !hasModifier, let start = titleClick, let target = titlebarTarget(at: event.locationInWindow) else { return false }
            let point = convertPoint(toScreen: event.locationInWindow)
            guard hypot(point.x - start.screenPoint.x, point.y - start.screenPoint.y) <= 4 else { return false }
            if event.clickCount > 1 && event.clickCount.isMultiple(of: 2) {
                let before = frame
                super.sendEvent(event)
                // Unified toolbars can consume the double-click without invoking
                // an action. Route it to AppKit once, avoiding a second toggle
                // on systems where AppKit already handled mouse-down or mouse-up.
                if !nativeTitlebarActionHandled, frame == before, !isMiniaturized {
                    let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                    if start.filename || action == "Maximize" { performZoom(nil) }
                    else if action == "Minimize" { performMiniaturize(nil) }
                }
                return true
            }
            if event.clickCount == 1, start.filename, target {
                let clickedTitle = title
                delayedTitlebarOpen.schedule { [weak self] in
                    guard let self, self.isVisible, self.isKeyWindow, self.title == clickedTitle else { return }
                    self.controller?.openFileDialog()
                }
            }
        }
        return false
    }

    private enum SwipeState {
        case idle
        case tracking(isBack: Bool)
        case cancelled
    }

    private var swipeState: SwipeState = .idle
    private var swipeAccumulatorX: CGFloat = 0
    private var swipeTotalAbsY: CGFloat = 0
    private var swipeStartTime: TimeInterval = 0

    private static let commitThreshold: CGFloat = 100.0
    private static let flickVelocityThreshold: CGFloat = 500.0
    private static let activationThreshold: CGFloat = 15.0

    override func sendEvent(_ event: NSEvent) {
        if handleTitlebarEvent(event) { return }
        if event.type == .otherMouseDown || event.type == .otherMouseUp {
            if event.buttonNumber == 3 {
                if event.type == .otherMouseUp { controller?.goBack() }
                return
            } else if event.buttonNumber == 4 {
                if event.type == .otherMouseUp { controller?.goForward() }
                return
            }
        }
        if event.type == .keyDown && event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.shift) && !event.modifierFlags.contains(.control) && !event.modifierFlags.contains(.option) {
            let isEditingText = firstResponder is NSTextView || firstResponder is NSTextField
            if !isEditingText {
                if event.keyCode == 123 { // Left Arrow
                    controller?.goBack()
                    return
                } else if event.keyCode == 124 { // Right Arrow
                    controller?.goForward()
                    return
                }
            }
        }
        if event.type == .scrollWheel {
            let isCmd = event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.control)
            let mouseInWindow = event.locationInWindow

            if isCmd && (isZoomingWithScroll || (controller?.isPointInWebView(mouseInWindow) == true)) {
                if event.hasPreciseScrollingDeltas {
                    if event.phase == .began {
                        isZoomingWithScroll = true
                    }
                    if event.momentumPhase.isEmpty {
                        controller?.handleZoomScroll(with: event)
                    }
                    if event.phase == .ended || event.phase == .cancelled {
                        if event.momentumPhase.isEmpty {
                            isZoomingWithScroll = false
                        }
                    }
                    if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                        isZoomingWithScroll = false
                    }
                } else {
                    controller?.handleZoomScroll(with: event)
                }
                return
            } else if isZoomingWithScroll {
                if event.momentumPhase == .ended || event.momentumPhase == .cancelled || event.phase == .ended || event.phase == .cancelled {
                    isZoomingWithScroll = false
                }
                return
            }

            if event.hasPreciseScrollingDeltas {
                handleScrollWheelSwipe(event)
            }
        }
        if event.type == .magnify {
            super.sendEvent(event)
            controller?.syncLiveMagnification(ended: event.phase == .ended || event.phase == .cancelled)
            return
        }
        if event.type == .smartMagnify {
            super.sendEvent(event)
            controller?.handleSmartMagnifyAnimation()
            return
        }
        super.sendEvent(event)
    }

    private func handleScrollWheelSwipe(_ event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }

        let canBack = controller?.canGoBack ?? false
        let canForward = controller?.canGoForward ?? false
        if !canBack && !canForward {
            swipeState = .idle
            swipeAccumulatorX = 0
            swipeTotalAbsY = 0
            return
        }

        if (controller?.currentMagnificationLevel ?? 1.0) > 1.05 {
            swipeState = .idle
            swipeAccumulatorX = 0
            swipeTotalAbsY = 0
            return
        }

        let physicalDeltaX = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        let physicalDeltaY = event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY

        switch event.phase {
        case .began:
            swipeAccumulatorX = 0
            swipeTotalAbsY = 0
            swipeStartTime = event.timestamp
            swipeState = .idle

        case .changed:
            if case .cancelled = swipeState { return }

            swipeAccumulatorX += physicalDeltaX
            swipeTotalAbsY += abs(physicalDeltaY)

            if swipeTotalAbsY > 2.0 * abs(swipeAccumulatorX) && swipeTotalAbsY > 20.0 {
                swipeState = .cancelled
                return
            }
            if swipeTotalAbsY > 40.0 && abs(swipeAccumulatorX) < Self.activationThreshold {
                swipeState = .cancelled
                return
            }

            if case .idle = swipeState {
                if abs(swipeAccumulatorX) >= Self.activationThreshold {
                    let isBack = swipeAccumulatorX > 0
                    let canNavigate = isBack ? (controller?.canGoBack ?? false) : (controller?.canGoForward ?? false)
                    if canNavigate {
                        swipeState = .tracking(isBack: isBack)
                    } else {
                        swipeState = .cancelled
                    }
                }
            } else if case .tracking(let isBack) = swipeState {
                if isBack && swipeAccumulatorX < -Self.activationThreshold {
                    swipeState = .cancelled
                } else if !isBack && swipeAccumulatorX > Self.activationThreshold {
                    swipeState = .cancelled
                }
            }

        case .ended:
            if case .tracking(let isBack) = swipeState {
                let duration = max(0.01, event.timestamp - swipeStartTime)
                let distance = abs(swipeAccumulatorX)
                let velocity = distance / duration

                let reachedThreshold = distance >= Self.commitThreshold || (distance >= 70.0 && velocity >= Self.flickVelocityThreshold)
                let correctDirection = isBack ? (swipeAccumulatorX > 0) : (swipeAccumulatorX < 0)

                if reachedThreshold && correctDirection {
                    if isBack {
                        controller?.goBack()
                    } else {
                        controller?.goForward()
                    }
                }
            }
            swipeState = .idle
            swipeAccumulatorX = 0
            swipeTotalAbsY = 0

        case .cancelled:
            swipeState = .idle
            swipeAccumulatorX = 0
            swipeTotalAbsY = 0

        default:
            break
        }
    }

    override func swipe(with event: NSEvent) {
        if (controller?.currentMagnificationLevel ?? 1.0) > 1.05 {
            super.swipe(with: event)
            return
        }
        if event.deltaX > 0 {
            if controller?.canGoBack == true { controller?.goBack() }
        } else if event.deltaX < 0 {
            if controller?.canGoForward == true { controller?.goForward() }
        } else {
            super.swipe(with: event)
        }
    }
}

enum WebKitPrewarmer {
    private static var prewarmedView: WKWebView?

    static func prewarm() {
        guard prewarmedView == nil else { return }
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.userContentController = WKUserContentController()
        if ProcessInfo.processInfo.environment["MDVU_UI_SCRIPT"] != nil, #available(macOS 14.0, *) { config.preferences.inactiveSchedulingPolicy = .none }
        let prewarmed = WKWebView(frame: .zero, configuration: config)
        prewarmed.allowsMagnification = true
        prewarmed.loadHTMLString("", baseURL: nil)
        prewarmedView = prewarmed
    }

    static func takePrewarmedWebView() -> WKWebView? {
        defer { prewarmedView = nil }
        return prewarmedView
    }
}
