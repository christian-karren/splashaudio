import AppKit

// Native adaptation of Chánh Đại's MIT-licensed https://chanhdai.com/components/shimmering-text.
enum ShimmerTiming {
    static func highlight(at elapsed: TimeInterval, index: Int, count: Int) -> Double {
        guard count > 0, (0..<count).contains(index), elapsed.isFinite else { return 0 }
        let duration = 1.0
        let delay = Double(index) * duration / Double(count)
        guard elapsed >= delay else { return 0 }
        let repeatDelay = Double(count) * 0.05
        let phase = (elapsed - delay).truncatingRemainder(dividingBy: duration + repeatDelay) / duration
        guard phase < 1 else { return 0 }
        return easeInOut(1 - abs(2 * phase - 1))
    }

    static func interpolate(from muted: CGFloat, to foreground: CGFloat, highlight: Double) -> CGFloat {
        muted + (foreground - muted) * highlight
    }

    private static func easeInOut(_ progress: Double) -> Double {
        guard progress > 0, progress < 1 else { return progress }
        var low = 0.0
        var high = 1.0
        for _ in 0..<20 {
            let t = (low + high) / 2
            let inverse = 1 - t
            let x = 3 * inverse * inverse * t * 0.42 + 3 * inverse * t * t * 0.58 + t * t * t
            if x < progress { low = t } else { high = t }
        }
        let t = (low + high) / 2
        return t * t * (3 - 2 * t)
    }
}

@MainActor
final class ShimmeringText: NSTextField {
    private var text = ""
    private var shimmers = false
    private var timer: Timer?
    private var startedAt: TimeInterval = 0

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        usesSingleLineMode = true
    }

    required init?(coder: NSCoder) { nil }

    func update(text: String, shimmers: Bool) {
        self.text = text
        self.shimmers = shimmers
        stringValue = text
        setAccessibilityValue(text)
        textColor = shimmers ? .secondaryLabelColor : .labelColor
        updateTimer()
    }

    func stop() {
        shimmers = false
        updateTimer()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimer()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateTimer()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTimer()
    }

    private func updateTimer() {
        guard shimmers, !text.isEmpty, !isHiddenOrHasHiddenAncestor, window != nil else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        startedAt = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.render(at: ProcessInfo.processInfo.systemUptime - self.startedAt)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func render(at elapsed: TimeInterval) {
        guard let font else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let muted = NSColor.secondaryLabelColor.usingColorSpace(.sRGB),
                  let foreground = NSColor.labelColor.usingColorSpace(.sRGB) else { return }
            let result = NSMutableAttributedString(string: text, attributes: [.font: font])
            let count = text.count
            var offset = 0
            for (index, character) in text.enumerated() {
                let highlight = ShimmerTiming.highlight(at: elapsed, index: index, count: count)
                let mix = ShimmerTiming.interpolate
                let color = NSColor(srgbRed: mix(muted.redComponent, foreground.redComponent, highlight),
                                    green: mix(muted.greenComponent, foreground.greenComponent, highlight),
                                    blue: mix(muted.blueComponent, foreground.blueComponent, highlight),
                                    alpha: mix(muted.alphaComponent, foreground.alphaComponent, highlight))
                let length = character.utf16.count
                result.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset, length: length))
                offset += length
            }
            attributedStringValue = result
        }
    }
}
