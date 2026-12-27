import Foundation

// A command installed in ~/.local/bin can point into the app. Foundation's main
// bundle then describes the symlink location, so resolve the real app once.
enum AppBundle {
    static let isStoreBuild = main.object(forInfoDictionaryKey: "MDVuStoreBuild") as? Bool == true

    // Import once, leaving the old installation's preferences intact.
    static func importLayoutPreferences(_ defaults: UserDefaults = .standard,
                                        from previous: String = "com.mdvu.viewer") {
        let marker = "layout.didImportViewerPreferences"
        guard !defaults.bool(forKey: marker),
              let old = defaults.persistentDomain(forName: previous) else { return }
        for key in ["layout.fullWidth", "layout.sidebarVisible", "layout.fileNavigatorVisible"] {
            if defaults.object(forKey: key) == nil, let value = old[key] as? Bool {
                defaults.set(value, forKey: key)
            }
        }
        for key in ["NSWindow Frame mdvu.mainWindow", "NSWindow Frame mdvu.mainWindow.unzoomed"] {
            if defaults.object(forKey: key) == nil, let frame = old[key] as? String {
                defaults.set(frame, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    static var version: String {
        if let version = main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !version.isEmpty {
            return version
        }
        return MdvuCoreBridge.shared.version ?? "unknown"
    }

    static let main: Bundle = {
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let application = executable.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard application.pathExtension == "app", let bundle = Bundle(url: application) else { return Bundle.main }
        return bundle
    }()
}
