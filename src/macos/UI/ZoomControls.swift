import AppKit
import WebKit

enum ZoomPolicy {
    static let minimum: CGFloat = 0.10
    static let maximum: CGFloat = 5.00
    static let step: CGFloat = 0.10

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minimum), maximum)
    }

    private static func stepped(_ value: CGFloat, direction: CGFloat) -> CGFloat {
        let scaled = clamp(value) / step
        let tick = scaled.rounded()
        let next = abs(scaled - tick) < 0.0001 ? tick + direction : (direction > 0 ? ceil(scaled) : floor(scaled))
        return clamp(next / 10)
    }

    static func nextStep(from current: CGFloat) -> CGFloat { stepped(current, direction: 1) }
    static func previousStep(from current: CGFloat) -> CGFloat { stepped(current, direction: -1) }

    static func parseManualInput(_ input: String, fallback: CGFloat) -> CGFloat {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = (trimmed.hasSuffix("%") ? String(trimmed.dropLast()) : trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let percent = Double(cleaned), !percent.isNaN && !percent.isInfinite else {
            return clamp(fallback)
        }
        return clamp(CGFloat(percent / 100.0))
    }

    static func formatPercentage(_ magnification: CGFloat) -> String {
        let rawPercent = clamp(magnification) * 100.0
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
