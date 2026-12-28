import AppKit

final class AboutWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            close()
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class AboutIconButton: NSButton {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class AboutTextView: NSTextView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
        guard let textStorage, let layoutManager, let textContainer else { return }
        textStorage.enumerateAttribute(.link, in: NSRange(location: 0, length: textStorage.length), options: []) { value, range, _ in
            if value != nil {
                let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                layoutManager.enumerateEnclosingRects(
                    forGlyphRange: glyphRange,
                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                    in: textContainer
                ) { rect, _ in
                    self.addCursorRect(rect, cursor: .pointingHand)
                }
            }
        }
    }
}

@MainActor
final class AboutPanelController: NSObject, NSTextViewDelegate {
    static let shared = AboutPanelController()
    private static let website = URL(string: "https://stpork.github.io/mdvu/")!

    @objc private func openWebsite(_ sender: NSButton) {
        _ = urlOpener(Self.website)
    }

    var urlOpener: (URL) -> Bool = { url in
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
           ProcessInfo.processInfo.environment["SWIFT_TESTING_ENTRY_POINT"] != nil ||
           ProcessInfo.processInfo.processName.contains("Test") ||
           ProcessInfo.processInfo.arguments.contains(where: { $0.contains("xctest") || $0.contains("Testing") }) {
            return true
        }
        return NSWorkspace.shared.open(url)
    }
    private(set) var window: AboutWindow?

    static func makeAttributedString(version: String) -> NSAttributedString {
        let mas = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.alignment = .center
        titleStyle.paragraphSpacing = 4
        mas.append(NSAttributedString(string: "MDVu\n", attributes: [
            .font: NSFont.systemFont(ofSize: 26, weight: .bold),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .link: website,
            .paragraphStyle: titleStyle,
            .toolTip: website.absoluteString
        ]))

        // 2. Markdown and Mermaid Viewer
        let subtitleStyle = NSMutableParagraphStyle()
        subtitleStyle.alignment = .center
        subtitleStyle.paragraphSpacing = 12
        mas.append(NSAttributedString(string: "Markdown and Mermaid Viewer\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: subtitleStyle
        ]))

        let releaseURL = URL(string: "https://github.com/stpork/mdvu/releases/tag/v\(version)")!
        let versionStyle = NSMutableParagraphStyle()
        versionStyle.alignment = .center
        versionStyle.paragraphSpacing = 12
        mas.append(NSAttributedString(string: "Version: ", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .link: releaseURL,
            .paragraphStyle: versionStyle,
            .toolTip: releaseURL.absoluteString
        ]))
        mas.append(NSAttributedString(string: "\(version)\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .link: releaseURL,
            .paragraphStyle: versionStyle,
            .toolTip: releaseURL.absoluteString
        ]))

        // 4. Copyright © 2026 Finn de Bear (Finn de Bear clickable -> mailto)
        let emailURL = URL(string: "mailto:finndebear@gmail.com")!
        let copyStyle = NSMutableParagraphStyle()
        copyStyle.alignment = .center
        mas.append(NSAttributedString(string: "Copyright © 2026 ", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: copyStyle
        ]))
        mas.append(NSAttributedString(string: "Finn de Bear", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .link: emailURL,
            .paragraphStyle: copyStyle,
            .toolTip: "mailto:finndebear@gmail.com"
        ]))

        return mas
    }

    func show() {
        if let window {
            if !window.isVisible {
                window.center()
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = AboutWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 320),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.center()

        let content = NSView()
        win.contentView = content

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20)
        ])

        let icon: NSImage = {
            if let path = AppBundle.main.path(forResource: "mdvu", ofType: "icns"),
               let img = NSImage(contentsOfFile: path) {
                return img
            }
            let devPath = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // UI
                .deletingLastPathComponent() // mdvu
                .deletingLastPathComponent() // Sources
                .appendingPathComponent("packaging/macos/mdvu.icns").path
            if let img = NSImage(contentsOfFile: devPath) {
                return img
            }
            if let img = NSImage(named: NSImage.applicationIconName) {
                return img
            }
            return NSWorkspace.shared.icon(forFile: AppBundle.main.bundlePath)
        }()
        let iconButton = AboutIconButton(image: icon, target: self, action: #selector(openWebsite(_:)))
        iconButton.isBordered = false
        iconButton.toolTip = Self.website.absoluteString
        iconButton.setAccessibilityLabel("Open MDVu website")
        iconButton.imageScaling = .scaleProportionallyUpOrDown
        iconButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconButton.widthAnchor.constraint(equalToConstant: 128),
            iconButton.heightAnchor.constraint(equalToConstant: 128)
        ])
        stack.addArrangedSubview(iconButton)
        stack.setCustomSpacing(16, after: iconButton)

        let mas = Self.makeAttributedString(version: AppBundle.version)

        let textContainer = NSTextContainer(containerSize: NSSize(width: 312, height: CGFloat.greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)

        let textStorage = NSTextStorage(attributedString: mas)
        textStorage.addLayoutManager(layoutManager)

        let textView = AboutTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.focusRingType = .none
        textView.delegate = self
        textView.linkTextAttributes = [
            .cursor: NSCursor.pointingHand
        ]
        textView.translatesAutoresizingMaskIntoConstraints = false

        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        NSLayoutConstraint.activate([
            textView.widthAnchor.constraint(equalToConstant: 312),
            textView.heightAnchor.constraint(equalToConstant: ceil(usedRect.height) + 4)
        ])
        stack.addArrangedSubview(textView)

        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL {
            return urlOpener(url)
        } else if let str = link as? String, let url = URL(string: str) {
            return urlOpener(url)
        }
        return false
    }
}
