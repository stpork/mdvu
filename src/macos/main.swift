import AppKit
import Darwin

let arguments = Array(CommandLine.arguments.dropFirst())
let options = CLIOptions.parse(arguments)
func fail(_ error: String) -> Never {
    fputs("mdvu: \(error)\n", stderr)
    exit(EXIT_FAILURE)
}
if let error = options.argumentError { fail(error) }
if options.showHelp {
    print(CLIOptions.usage)
    exit(EXIT_SUCCESS)
}
if options.showVersion {
    print("mdvu \(AppBundle.version)")
    exit(EXIT_SUCCESS)
}
if (options.isHeadless || options.benchmark) && options.paths.count > 1 {
    fail("headless commands accept only one input file")
}
if [options.benchmark, options.outputTOC, options.outputPath != nil, options.forceStdout].filter({ $0 }).count > 1 {
    fail("choose only one of --benchmark, --toc, --output and --stdout")
}
if options.snapshotPath != nil && (options.paths.count != 1 || options.isHeadless || options.benchmark) {
    fail("--snapshot requires one input file and cannot be combined with headless export")
}
if options.snapshotPath != nil, let path = options.paths.first {
    let url = URL(fileURLWithPath: path)
    if !url.hasDirectoryPath && !MarkdownDocument.isSupported(url: url) {
        fail("unsupported input for --snapshot: '\(path)'")
    }
}
if let output = options.outputPath ?? options.snapshotPath {
    for input in options.paths where input != "-" && CLIOptions.sameFile(input, output) {
        fail("output would overwrite the input document")
    }
}
if let snapshot = options.snapshotPath, !UIAudit.reportOnly {
    // Reject invalid destinations before launching AppKit or rendering a document.
    let parent = URL(fileURLWithPath: snapshot).deletingLastPathComponent().path
    var directory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: parent, isDirectory: &directory), directory.boolValue else {
        fail("snapshot directory does not exist or is not a directory: '\(parent)'")
    }
    if FileManager.default.fileExists(atPath: snapshot, isDirectory: &directory), directory.boolValue {
        fail("snapshot destination is a directory: '\(snapshot)'")
    }
    if UIAudit.screenIsLocked { fail("cannot capture a snapshot while the screen is locked") }
}
guard MdvuCoreBridge.shared.isAvailable else {
    let message = "mdvu-core is missing or incompatible. Rebuild or reinstall mdvu."
    if options.isHeadless || options.benchmark {
        fputs("mdvu: \(message)\n", stderr)
    } else {
        _ = NSApplication.shared
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Unable to start mdvu"
        alert.informativeText = message
        alert.runModal()
    }
    exit(EXIT_FAILURE)
}
if let status = BenchmarkRunner.runIfRequested(options: options) { exit(status) }

// Headless CLI execution (no GUI window)
if options.isHeadless {
    // A closed consumer should terminate a Unix pipeline, not raise an Objective-C exception.
    signal(SIGPIPE, SIG_DFL)
    let inputContent: String
    let baseURL: URL?
    let defaultTitle: String

    if let path = options.paths.first, path != "-" {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        baseURL = fileURL
        defaultTitle = fileURL.deletingPathExtension().lastPathComponent
        do {
            inputContent = try MarkdownDocument.prepareSource(String(contentsOf: fileURL, encoding: .utf8), for: fileURL)
        } catch {
            fputs("mdvu: error reading file '\(path)': \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    } else {
        baseURL = nil
        defaultTitle = "Document"
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let source = String(data: data, encoding: .utf8) else { fail("stdin is not valid UTF-8") }
        inputContent = source
    }

    let docTitle = options.title ?? defaultTitle
    let dialectStr = options.dialect.rawValue

    if options.outputTOC {
        guard let json = MdvuCoreBridge.shared.tocJSON(source: inputContent, dialect: dialectStr, explicit: options.isDialectExplicit) else {
            fail("could not generate table of contents")
        }
        print(json)
        exit(EXIT_SUCCESS)
    }

    guard let result = MdvuCoreBridge.shared.exportHTML(
        source: inputContent, title: docTitle, dialect: dialectStr, theme: options.theme.rawValue,
        fullWidth: options.fullWidth ?? false, baseURL: baseURL, embedEngines: options.standalone,
        isDialectExplicit: options.isDialectExplicit, enableDiagrams: options.mermaid,
        output: options.outputPath.map { URL(fileURLWithPath: $0) }
    ) else {
        fail("could not export HTML. Check the input and required offline engine resources")
    }
    do {
        try result.get()
        exit(EXIT_SUCCESS)
    } catch {
        fail("error writing output to '\(options.outputPath ?? "stdout")': \(error.localizedDescription)")
    }
}

if AppBundle.main.bundleIdentifier == "com.st.mdvu" && options.snapshotPath == nil && !UIAudit.reportOnly {
    AppBundle.importLayoutPreferences()
}
let app = NSApplication.shared
WebKitPrewarmer.prewarm()
let delegate = AppDelegate(options: options)
app.delegate = delegate
app.setActivationPolicy(UIAudit.reportOnly ? .accessory : .regular)
app.run()
