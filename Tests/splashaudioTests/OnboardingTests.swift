import AppKit
import XCTest
@testable import splashaudio

final class OnboardingTests: XCTestCase {
    func testFirstLaunchPermissionOrderAndCopy() {
        let microphone = OnboardingStep(microphone: .notDetermined, accessibilityGranted: false)
        XCTAssertEqual(microphone, .microphone)
        XCTAssertEqual(microphone.title, "Allow Microphone")
        XCTAssertEqual(microphone.firstLine, "So Talkbot can hear you")
        XCTAssertEqual(microphone.secondLine, "Click Allow on the macOS prompt")
        XCTAssertFalse(microphone.shimmers)
        XCTAssertNil(microphone.settingsURL)

        let accessibility = OnboardingStep(microphone: .authorized, accessibilityGranted: false, previous: microphone)
        XCTAssertEqual(accessibility, .accessibility(settingsOpened: false))
        XCTAssertEqual(accessibility.title, "Allow Accessibility")

        let ready = OnboardingStep(microphone: .authorized, accessibilityGranted: true, previous: accessibility)
        XCTAssertEqual(ready, .ready)
        XCTAssertEqual(ready.title, "Talkbot is ready")
        XCTAssertEqual(ready.secondLine, "Tap again when you're done")
        XCTAssertNil(ready.firstLine)
        XCTAssertFalse(ready.shimmers)
        XCTAssertNil(ready.settingsURL)
    }

    func testDeniedAndRestrictedMicrophoneTakePriorityOverAccessibility() {
        let denied = OnboardingStep(microphone: .denied, accessibilityGranted: false, previous: .microphone)
        XCTAssertEqual(denied, .microphoneOff(settingsOpened: false))
        XCTAssertEqual(denied.title, "Microphone is off")
        XCTAssertEqual(OnboardingStep(microphone: .restricted, accessibilityGranted: true), denied)
        XCTAssertEqual(OnboardingStep(microphone: .authorized, accessibilityGranted: true, previous: denied), .ready)
    }

    func testSettingsCopyChangesOnlyAfterOpeningAndResetsForTheNextPermission() {
        let denied = OnboardingStep.microphoneOff(settingsOpened: false)
        let accessibility = OnboardingStep.accessibility(settingsOpened: false)
        for (step, pane) in [(denied, "Privacy_Microphone"), (accessibility, "Privacy_Accessibility")] {
            XCTAssertEqual(step.settingsURL?.absoluteString, "x-apple.systempreferences:com.apple.preference.security?\(pane)")
            XCTAssertEqual(step.firstLine, "Click here to open Settings")
            XCTAssertNil(step.secondLine)
            XCTAssertTrue(step.shimmers)
            XCTAssertEqual(step.openingSettings(succeeded: false), step)

            let opened = step.openingSettings(succeeded: true)
            XCTAssertEqual(opened.firstLine, "Turn on Talkbot")
            XCTAssertNil(opened.secondLine)
            XCTAssertFalse(opened.shimmers)
            XCTAssertEqual(opened.settingsURL, step.settingsURL)
            XCTAssertEqual(opened.openingSettings(succeeded: true), opened)
        }

        let microphoneOpened = denied.openingSettings(succeeded: true)
        XCTAssertEqual(OnboardingStep(microphone: .denied, accessibilityGranted: false, previous: microphoneOpened), microphoneOpened)
        XCTAssertEqual(OnboardingStep(microphone: .authorized, accessibilityGranted: false, previous: microphoneOpened), accessibility)
        let accessibilityOpened = accessibility.openingSettings(succeeded: true)
        XCTAssertEqual(OnboardingStep(microphone: .authorized, accessibilityGranted: false, previous: accessibilityOpened), accessibilityOpened)
        XCTAssertEqual(OnboardingStep(microphone: .denied, accessibilityGranted: false, previous: accessibilityOpened), denied)
    }

    @MainActor
    func testPermissionCopyReplacesReadyInstructionsInTheSameButtonlessView() {
        _ = NSApplication.shared
        let tip = TipContentController(shortcut: .standard)
        let surface = tip.view
        func labels(in view: NSView) -> [String] {
            guard !view.isHidden else { return [] }
            XCTAssertFalse(view is NSButton)
            if let field = view as? NSTextField { return [field.stringValue] }
            return view.subviews.flatMap { labels(in: $0) }
        }

        tip.update(step: .microphone)
        XCTAssertEqual(labels(in: surface), ["Allow Microphone", "So Talkbot can hear you", "Click Allow on the macOS prompt"])
        tip.update(step: .microphoneOff(settingsOpened: false))
        XCTAssertEqual(labels(in: surface), ["Microphone is off", "Click here to open Settings"])
        tip.update(step: .accessibility(settingsOpened: true))
        XCTAssertEqual(labels(in: surface), ["Allow Accessibility", "Turn on Talkbot"])
        tip.update(step: .ready)
        XCTAssertTrue(tip.view === surface)
        XCTAssertEqual(labels(in: surface), ["Talkbot is ready", "Tap", "⌥ Option", "to dictate", "Tap again when you're done"])
    }

    @MainActor
    func testPermissionSurfaceSupportsAccessibilityPressAndKeyboardActivation() throws {
        _ = NSApplication.shared
        let tip = TipContentController(shortcut: .standard)
        let surface = tip.view
        var activations = 0
        tip.onPermissionClick = { activations += 1 }

        XCTAssertFalse(surface.isAccessibilityElement())
        XCTAssertFalse(surface.acceptsFirstResponder)
        XCTAssertFalse(surface.accessibilityPerformPress())

        tip.update(step: .accessibility(settingsOpened: false))
        XCTAssertTrue(surface.isAccessibilityElement())
        XCTAssertTrue(surface.acceptsFirstResponder)
        XCTAssertEqual(surface.accessibilityRole(), .button)
        XCTAssertEqual(surface.accessibilityLabel(), "Allow Accessibility. Click here to open Settings")
        XCTAssertTrue(surface.accessibilityPerformPress())

        for (characters, keyCode, isRepeat) in [("\r", 36, false), ("\u{3}", 76, false), (" ", 49, false), (" ", 49, true), ("a", 0, false)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                     timestamp: 0, windowNumber: 0, context: nil,
                                                     characters: characters, charactersIgnoringModifiers: characters,
                                                     isARepeat: isRepeat, keyCode: UInt16(keyCode)))
            surface.keyDown(with: event)
        }
        XCTAssertEqual(activations, 4)

        tip.update(step: .ready)
        XCTAssertFalse(surface.isAccessibilityElement())
        XCTAssertFalse(surface.acceptsFirstResponder)
        XCTAssertFalse(surface.accessibilityPerformPress())
        XCTAssertEqual(activations, 4)
    }

    func testShimmerStaggersCharactersAndHoldsMutedBetweenCycles() {
        func highlight(_ time: Double, index: Int = 0) -> Double {
            ShimmerTiming.highlight(at: time, index: index, count: 4)
        }
        XCTAssertEqual(highlight(0), 0)
        XCTAssertEqual(highlight(0.125), 0.12916, accuracy: 0.00001)
        XCTAssertEqual(highlight(0.25), 0.5, accuracy: 0.00001)
        XCTAssertEqual(highlight(0.5), 1)
        XCTAssertEqual(highlight(0.875), highlight(0.125), accuracy: 0.00001)
        XCTAssertEqual(highlight(1), 0)
        XCTAssertEqual(highlight(1.1), 0)
        XCTAssertEqual(highlight(1.7), 1)
        XCTAssertEqual(highlight(0.24, index: 1), 0)
        XCTAssertEqual(highlight(0.75, index: 1), 1)
        XCTAssertEqual(highlight(1.95, index: 1), 1)
    }

    @MainActor
    func testShimmerUsesReadableLabelColorAtRestInLightAndDark() throws {
        _ = NSApplication.shared
        let field = ShimmeringText()
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            field.appearance = appearance
            field.update(text: "Click here to open Settings", shimmers: true)
            appearance.performAsCurrentDrawingAppearance {
                let labelColor = NSColor.labelColor.withAlphaComponent(0.65).usingColorSpace(.sRGB)
                let restingColor = field.textColor?.usingColorSpace(.sRGB)
                XCTAssertNotNil(restingColor)
                XCTAssertEqual(restingColor, labelColor)
            }
            field.update(text: "Turn on Talkbot", shimmers: false)
            XCTAssertEqual(field.textColor, .labelColor)
        }
    }

    func testShimmerColorInterpolationAndInvalidTiming() {
        XCTAssertEqual(ShimmerTiming.interpolate(from: 0.2, to: 1, highlight: 0), 0.2)
        XCTAssertEqual(ShimmerTiming.interpolate(from: 0.2, to: 1, highlight: 0.5), 0.6, accuracy: 0.00001)
        XCTAssertEqual(ShimmerTiming.interpolate(from: 1, to: 0.2, highlight: 1), 0.2, accuracy: 0.00001)
        XCTAssertEqual(ShimmerTiming.highlight(at: 0.5, index: 0, count: 0), 0)
        XCTAssertEqual(ShimmerTiming.highlight(at: 0.5, index: -1, count: 4), 0)
        XCTAssertEqual(ShimmerTiming.highlight(at: 0.5, index: 4, count: 4), 0)
        XCTAssertEqual(ShimmerTiming.highlight(at: .infinity, index: 0, count: 4), 0)
    }
}
