import WebKit

/// The directory lookup and the rendered article have independent lifetimes.
/// Only the current render may finish a load or change the reader's availability.
struct DocumentLoadState {
    private(set) var render = 0
    private(set) var navigation = 0
    private var readyRender: Int?
    private var failedRender: Int?
    private var lastRecovery: TimeInterval?
    var refreshRequested = false
    var shellAvailable = false
    var pending: (navigation: WKNavigation, generation: Int)?
    var isReady: Bool { readyRender == render && !failed }
    var failed: Bool { failedRender == render }

    @discardableResult
    mutating func beginNavigation() -> Int {
        navigation += 1
        refreshRequested = false
        return navigation
    }

    @discardableResult
    mutating func beginRender() -> Int {
        render += 1
        pending = nil
        return render
    }

    func accepts(_ generation: Int) -> Bool {
        generation == render && !failed
    }

    mutating func finish(_ generation: Int) -> Bool {
        guard accepts(generation), !isReady else { return false }
        readyRender = generation
        pending = nil
        shellAvailable = true
        return true
    }

    mutating func fail(_ generation: Int) -> Bool {
        guard generation == render else { return false }
        failedRender = generation
        pending = nil
        shellAvailable = false
        return true
    }

    mutating func resetRecovery() { lastRecovery = nil }

    mutating func recoverProcess(at time: TimeInterval) -> Bool {
        refreshRequested = false
        if let lastRecovery, time - lastRecovery < 30 { return false }
        lastRecovery = time
        return true
    }
}
