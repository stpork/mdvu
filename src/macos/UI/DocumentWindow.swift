import AppKit
import WebKit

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
