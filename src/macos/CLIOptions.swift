import Foundation

enum MarkdownDialect: String, CaseIterable {
    case generic, github, obsidian, mkdocs, docusaurus, commonmark, hugo

    var menuTitle: String {
        switch self {
        case .generic: "Generic (CommonMark)"
        case .github: "GitHub (GFM)"
        case .obsidian: "Obsidian"
        case .mkdocs: "MkDocs"
        case .docusaurus: "Docusaurus"
        case .commonmark: "CommonMark"
        case .hugo: "Hugo"
        }
    }

    fileprivate static func normalized(_ string: String) -> String {
        string.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
            .lowercased()
    }

    static func from(string: String) -> MarkdownDialect? {
        let clean = normalized(string)
        switch clean {
        case "obsidian": return .obsidian
        case "github", "gfm": return .github
        case "generic", "default", "auto", "automatic": return .generic
        case "cm": return .commonmark
        default: return MarkdownDialect(rawValue: clean)
        }
    }
}
enum ThemeChoice: String { case system, light, dark }

enum MarkdownDocument {
    static let supportedExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static let diagramLanguages = [
        "mmd": "mermaid", "mermaid": "mermaid",
        "puml": "plantuml", "plantuml": "plantuml", "pu": "plantuml", "iuml": "plantuml", "wsd": "plantuml",
        "zenuml": "zenuml", "dot": "dot", "gv": "dot"
    ]

    static var supportedDocumentExtensions: [String] {
        (Array(supportedExtensions) + Array(diagramLanguages.keys)).sorted()
    }

    static func isSupported(url: URL) -> Bool {
        isMarkdown(url: url) || diagramLanguages[url.pathExtension.lowercased()] != nil
    }

    static func prepareSource(_ source: String, for url: URL) -> String {
        guard let language = diagramLanguages[url.pathExtension.lowercased()] else { return source }
        let source = source.first == "\u{FEFF}" ? String(source.dropFirst()) : source
        var width = 0, run = 0
        for byte in source.utf8 {
            run = byte == 126 ? run + 1 : 0
            width = max(width, run)
        }
        let fence = String(repeating: "~", count: max(3, width + 1))
        return "\(fence)\(language)\n\(source)\n\(fence)\n"
    }
    static func isMarkdown(url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }
}

struct CLIOptions {
    static let usage = """
    Usage: mdvu [OPTIONS] [FILE]

    Ultra-fast native Markdown viewer & headless renderer.

    Arguments:
      [FILE]                   Markdown file, diagram file or folder (reads Markdown from stdin with "-" or no path in export mode)

    Headless / Export Options:
      -o, --output <OUTPUT>    Render to HTML file instead of opening GUI
          --stdout             Render HTML to stdout instead of opening GUI
          --toc                Output Table of Contents (JSON) to stdout and exit
      -s, --standalone         Embed the offline diagram and math engines needed by the exported HTML
          --title <TITLE>      Override document title

    Display & Dialect Options:
      -d, --dialect <DIALECT>  generic, github (gfm), obsidian, mkdocs, docusaurus, commonmark, hugo
      -t, --theme <THEME>      system, light, dark [default: system]
          --full-width         Enable full-width article view
          --navigator          Open with directory navigator sidebar
          --no-mermaid         Show diagram source for Mermaid, ZenUML, PlantUML and Graphviz

    Diagnostic Options:
          --benchmark          Run Markdown parsing benchmarks
          --snapshot <PNG>     Capture offscreen window snapshot to PNG
      -v, --version            Show version information
      -h, --help               Show this help message
    """

    var paths: [String] = []
    var outputPath: String?
    var forceStdout: Bool = false
    var outputTOC: Bool = false
    var standalone: Bool = false
    var title: String?
    var dialect: MarkdownDialect = .generic
    var isDialectExplicit = false
    var theme: ThemeChoice = .system
    var mermaid = true
    var fullWidth: Bool?
    var navigator: Bool?
    var snapshotPath: String?
    var showHelp = false
    var showVersion = false
    var benchmark = false
    var argumentError: String?

    // Compare the actual files as well as the paths. stat follows symlinks
    // and detects hard links and case variants on case-insensitive volumes.
    static func sameFile(_ input: String, _ output: String) -> Bool {
        var a = stat(), b = stat()
        return input == output || (stat(input, &a) == 0 && stat(output, &b) == 0 &&
            a.st_dev == b.st_dev && a.st_ino == b.st_ino)
    }

    var isHeadless: Bool {
        return outputPath != nil || forceStdout || outputTOC || paths.contains("-")
    }

    static let `default` = CLIOptions()

    static func parse(_ arguments: [String]) -> CLIOptions {
        var result = CLIOptions()
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            func value() -> String? {
                guard let next = iterator.next(), !next.isEmpty, !next.hasPrefix("-") || next == "-" else {
                    result.argumentError = "missing value for \(argument)"
                    return nil
                }
                return next
            }
            switch argument {
            case "--":
                result.paths.append(contentsOf: iterator)
                return result
            case "-o", "--output":
                result.outputPath = value()
            case "--stdout":
                result.forceStdout = true
            case "--toc":
                result.outputTOC = true
            case "-s", "--standalone":
                result.standalone = true
            case "--title":
                result.title = value()
            case "-d", "--dialect":
                if let value = value() {
                    guard let dialect = MarkdownDialect.from(string: value) else {
                        result.argumentError = "unknown dialect \(value)"
                        return result
                    }
                    result.dialect = dialect
                    result.isDialectExplicit = !["auto", "automatic"].contains(MarkdownDialect.normalized(value))
                }
            case "-t", "--theme":
                if let value = value() {
                    guard let theme = ThemeChoice(rawValue: value) else {
                        result.argumentError = "unknown theme \(value)"
                        return result
                    }
                    result.theme = theme
                }
            case "--no-mermaid":
                result.mermaid = false
            case "--full-width":
                result.fullWidth = true
            case "--navigator":
                result.navigator = true
            case "--snapshot":
                result.snapshotPath = value()
            case "--help", "-h": result.showHelp = true
            case "--version", "-v": result.showVersion = true
            case "--benchmark": result.benchmark = true
            case let flag where flag.hasPrefix("-psn_"): break // Launch Services
            case "-NSDocumentRevisionsDebugMode", "-ApplePersistenceIgnoreState", "-AppleLanguages", "-AppleLocale":
                _ = iterator.next()
            default:
                if argument == "-" || !argument.hasPrefix("-") {
                    result.paths.append(argument)
                } else {
                    result.argumentError = "unknown option \(argument)"
                }
            }
            if result.argumentError != nil { break }
        }
        return result
    }
}
