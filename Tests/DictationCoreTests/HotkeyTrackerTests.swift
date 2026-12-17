import Foundation
import Testing
@testable import DictationCore

@Suite struct HotkeyTrackerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let opt = ModifierFlags.option
    let rOpt = ModifierFlags.option | ModifierFlags.rightOptionDevice
    let lOpt = ModifierFlags.option | 0x20 // NX_DEVICELALTKEYMASK

    // MARK: Down/up detection

    @Test func deviceFlagMeansDown() {
        #expect(HotkeyTracker.isDown(.rightOption, flags: rOpt, wasDown: false))
        #expect(HotkeyTracker.isDown(.rightCommand, flags: ModifierFlags.command | ModifierFlags.rightCommandDevice, wasDown: false))
        #expect(HotkeyTracker.isDown(.rightControl, flags: ModifierFlags.control | ModifierFlags.rightControlDevice, wasDown: false))
    }

    @Test func genericFlagClearMeansUp() {
        for choice in HotkeyChoice.allCases {
            #expect(!HotkeyTracker.isDown(choice, flags: 0, wasDown: true))
        }
    }

    @Test func fnUsesSecondaryFn() {
        #expect(HotkeyTracker.isDown(.fn, flags: ModifierFlags.secondaryFn, wasDown: false))
        #expect(!HotkeyTracker.isDown(.fn, flags: ModifierFlags.option, wasDown: true))
    }

    @Test func otherSideHeldReleaseIsDetected() {
        // Left Option held; right Option released: generic flag stays, device bit clears.
        #expect(!HotkeyTracker.isDown(.rightOption, flags: lOpt, wasDown: true))
    }

    @Test func keyboardWithoutDeviceFlagsFallsBackToToggling() {
        #expect(HotkeyTracker.isDown(.rightOption, flags: opt, wasDown: false))
        #expect(!HotkeyTracker.isDown(.rightOption, flags: opt, wasDown: true))
    }

    // MARK: Hold mode

    @Test func holdPressAndRelease() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        #expect(t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0) == .press)
        #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: true, now: t0 + 1.5) == .release(heldFor: 1.5))
    }

    @Test func otherKeyCodesAreIgnored() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        // Left Option has key code 58.
        #expect(t.flagsChanged(keyCode: 58, flags: lOpt, isRecording: false, now: t0) == .none)
        #expect(!t.isKeyDown)
    }

    @Test func releaseWhileLeftOptionHeld() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        _ = t.flagsChanged(keyCode: 58, flags: lOpt, isRecording: false, now: t0)
        #expect(t.flagsChanged(keyCode: 61, flags: lOpt | rOpt, isRecording: false, now: t0) == .press)
        #expect(t.flagsChanged(keyCode: 61, flags: lOpt, isRecording: true, now: t0 + 1) == .release(heldFor: 1))
    }

    @Test func repeatedDownEventIsIgnored() {
        var t = HotkeyTracker(choice: .rightCommand, mode: .hold)
        let flags = ModifierFlags.command | ModifierFlags.rightCommandDevice
        #expect(t.flagsChanged(keyCode: 54, flags: flags, isRecording: false, now: t0) == .press)
        #expect(t.flagsChanged(keyCode: 54, flags: flags, isRecording: true, now: t0 + 0.1) == .none)
    }

    @Test func chordCancelsInHoldMode() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        let r = t.keyDown(keyCode: 14, isDictating: true) // E
        #expect(r.action == .cancel)
        #expect(!r.swallow)
        // The release after a chord does nothing.
        #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: false, now: t0 + 1) == .none)
    }

    @Test func escapeCancelsAndIsSwallowed() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        let r = t.keyDown(keyCode: HotkeyTracker.escapeKeyCode, isDictating: true)
        #expect(r.action == .cancel)
        #expect(r.swallow)
    }

    @Test func escapePassesThroughWhenIdle() {
        var t = HotkeyTracker()
        let r = t.keyDown(keyCode: HotkeyTracker.escapeKeyCode, isDictating: false)
        #expect(r.action == .none)
        #expect(!r.swallow)
    }

    @Test func typingWhenNotHoldingDoesNothing() {
        var t = HotkeyTracker()
        #expect(t.keyDown(keyCode: 14, isDictating: false).action == .none)
    }

    // MARK: Toggle mode

    @Test func toggleStartsAndStopsOnPresses() {
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        #expect(t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0) == .press)
        #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: true, now: t0 + 0.1) == .none)
        #expect(t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: true, now: t0 + 4) == .release(heldFor: 4))
        #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: false, now: t0 + 4.1) == .none)
    }

    @Test func toggleQuickStopStillTranscribes() {
        var t = HotkeyTracker(choice: .fn, mode: .toggle)
        let fn = ModifierFlags.secondaryFn
        _ = t.flagsChanged(keyCode: 63, flags: fn, isRecording: false, now: t0)
        _ = t.flagsChanged(keyCode: 63, flags: 0, isRecording: true, now: t0 + 0.05)
        let action = t.flagsChanged(keyCode: 63, flags: fn, isRecording: true, now: t0 + 0.1)
        guard case let .release(held) = action else { Issue.record("expected release"); return }
        #expect(held > DictationStateMachine.minimumHold)
    }

    @Test func toggleStartsAgainWhenNothingIsRecording() {
        // The first press failed to start (e.g. no model): the next press starts, not stops.
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        _ = t.flagsChanged(keyCode: 61, flags: 0, isRecording: false, now: t0 + 0.1)
        #expect(t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0 + 1) == .press)
    }

    @Test func toggleChordWhileStartPressHeldCancels() {
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        #expect(t.keyDown(keyCode: 14, isDictating: true).action == .cancel)
    }

    @Test func toggleTypingAfterReleaseDoesNotCancel() {
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        _ = t.flagsChanged(keyCode: 61, flags: 0, isRecording: true, now: t0 + 0.1)
        #expect(t.keyDown(keyCode: 14, isDictating: true).action == .none)
        // Escape still cancels.
        #expect(t.keyDown(keyCode: HotkeyTracker.escapeKeyCode, isDictating: true) == (.cancel, true))
    }

    // MARK: Live changes

    @Test func configureSwitchesKeyAndForgetsPress() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        _ = t.flagsChanged(keyCode: 61, flags: rOpt, isRecording: false, now: t0)
        t.configure(choice: .rightControl, mode: .toggle)
        #expect(!t.isKeyDown)
        #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: true, now: t0 + 1) == .none)
        let ctl = ModifierFlags.control | ModifierFlags.rightControlDevice
        #expect(t.flagsChanged(keyCode: 62, flags: ctl, isRecording: false, now: t0 + 2) == .press)
    }
}

@Suite struct HotkeyTrackerReviewFixTests {
    let now = Date(timeIntervalSince1970: 1_000)

    @Test func releaseWithLeftTwinHeldAfterReconfigureIsNotAPress() {
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        t.configure(choice: .rightOption, mode: .hold) // forgets that the key was down
        // Right Option released, Left Option still held: the keyboard reports the left device bit.
        let flags = ModifierFlags.option | ModifierFlags.leftOptionDevice
        #expect(t.flagsChanged(keyCode: 61, flags: flags, isRecording: false, now: now) == .none)
        #expect(!t.isKeyDown)
    }

    @Test func leftTwinDeviceFlagMeansOurKeyIsUp() {
        for choice in [HotkeyChoice.rightOption, .rightCommand, .rightControl] {
            let flags = choice.genericFlag | choice.twinDeviceFlag!
            #expect(!HotkeyTracker.isDown(choice, flags: flags, wasDown: false))
            #expect(!HotkeyTracker.isDown(choice, flags: flags, wasDown: true))
        }
    }

    @Test func noDeviceFlagsStillFlips() {
        #expect(HotkeyTracker.isDown(.rightOption, flags: ModifierFlags.option, wasDown: false))
        #expect(!HotkeyTracker.isDown(.rightOption, flags: ModifierFlags.option, wasDown: true))
    }

    @Test func pressWhileTranscribingDoesNotArmChordCancel() {
        var t = HotkeyTracker(choice: .rightCommand, mode: .hold)
        let down = ModifierFlags.command | ModifierFlags.rightCommandDevice
        #expect(t.flagsChanged(keyCode: 54, flags: down, isRecording: false, isDictating: true, now: now) == .none)
        // Command-C during transcription must not cancel it.
        #expect(t.keyDown(keyCode: 8, isDictating: true) == (.none, false))
        #expect(t.flagsChanged(keyCode: 54, flags: 0, isRecording: false, isDictating: true, now: now) == .none)
    }
}

@Suite struct HotkeyTrackerReconfigureTests {
    let now = Date(timeIntervalSince1970: 2_000)

    @Test func genericOnlyKeyboardIgnoresKeysHeldAcrossAReconfigure() {
        var t = HotkeyTracker(choice: .rightOption, mode: .toggle)
        t.configure(choice: .rightOption, mode: .hold, currentFlags: ModifierFlags.option)
        // No device flags: Right Option released while Left Option is held.
        #expect(t.flagsChanged(keyCode: 61, flags: ModifierFlags.option, isRecording: false, now: now) == .none)
        // Left Option released.
        #expect(t.flagsChanged(keyCode: 58, flags: 0, isRecording: false, now: now) == .none)
        #expect(!t.isKeyDown)
        // The next real press works.
        #expect(t.flagsChanged(keyCode: 61, flags: ModifierFlags.option, isRecording: false, now: now) == .press)
    }

    @Test func pressWorksAfterReconfigureWhenNothingWasHeld() {
        var t = HotkeyTracker(choice: .rightOption, mode: .hold)
        t.configure(choice: .fn, mode: .hold, currentFlags: 0)
        #expect(t.flagsChanged(keyCode: 63, flags: ModifierFlags.secondaryFn, isRecording: false, now: now) == .press)
    }
}
