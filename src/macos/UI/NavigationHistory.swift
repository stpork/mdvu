import AppKit
import WebKit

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
