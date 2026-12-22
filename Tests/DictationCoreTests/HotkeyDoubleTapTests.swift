import Foundation
import Testing
@testable import DictationCore

/// Runs the tracker and the state machine together, the way the app does:
/// the tap wait expires first, then the event is handled.
private struct Rig {
    var tracker: HotkeyTracker
    var machine = DictationStateMachine()
    var effects: [DictationStateMachine.Effect] = []
    var latches = 0
    /// Whether the last key event was hidden from other apps.
    var swallowed = false
    static let t0 = Date(timeIntervalSinceReferenceDate: 5_000)

    init(_ hotkey: Hotkey = .standard, mode: HotkeyMode = .hold) {
        tracker = HotkeyTracker(hotkey: hotkey, mode: mode)
    }

    var isRecording: Bool { if case .recording = machine.state { return true } else { return false } }
    var starts: Int { effects.filter { if case .startRecording = $0 { return true } else { return false } }.count }
    var stops: Int { effects.filter { if case .stopRecordingAndTranscribe = $0 { return true } else { return false } }.count }
    var discards: Int { effects.filter { if case .discardRecording = $0 { return true } else { return false } }.count }

    mutating func perform(_ action: HotkeyTracker.Action) {
        switch action {
        case .none: return
        case .latch: latches += 1
        case .press: effects.append(machine.handle(.hotkeyDown))
        case let .release(held): effects.append(machine.handle(.hotkeyUp(heldFor: held)))
        case .cancel: effects.append(machine.handle(.cancel))
        }
    }

    mutating func wait(until t: Double) { perform(tracker.expireTap(now: Self.t0 + t)) }

    mutating func flags(_ flags: UInt64, code: Int64, at t: Double) {
        wait(until: t)
        perform(tracker.flagsChanged(keyCode: code, flags: flags, isRecording: isRecording,
                                     isDictating: machine.state != .idle, now: Self.t0 + t))
    }

    mutating func keyDown(_ code: Int64, flags: UInt64 = 0, isRepeat: Bool = false, at t: Double) {
        wait(until: t)
        let r = tracker.keyDown(keyCode: code, flags: flags, isRepeat: isRepeat, isRecording: isRecording,
                                isDictating: machine.state != .idle, now: Self.t0 + t)
        swallowed = r.swallow
        perform(r.action)
    }

    mutating func keyUp(_ code: Int64, at t: Double) {
        wait(until: t)
        let r = tracker.keyUp(keyCode: code, isRecording: isRecording, now: Self.t0 + t)
        swallowed = r.swallow
        perform(r.action)
    }

    // Right Option
    static let rOpt = ModifierFlags.option | ModifierFlags.rightOptionDevice
    mutating func down(_ t: Double) { flags(Self.rOpt, code: 61, at: t) }
    mutating func up(_ t: Double) { flags(0, code: 61, at: t) }

    mutating func latch() { down(0); up(0.1); down(0.2); up(0.3) }
}

private let ctrlOpt = ModifierFlags.control | ModifierFlags.option
private let ctrlOptD = Hotkey.custom(CustomShortcut(keyCode: 2, modifiers: [.control, .option]))
private let ctrlOptOnly = Hotkey.custom(CustomShortcut(keyCode: nil, modifiers: [.control, .option]))

@Suite struct HotkeyDoubleTapTests {
    @Test func doubleTapLatchesAfterTheSecondRelease() {
        var r = Rig()
        r.down(0); r.up(0.1); r.down(0.3)
        #expect(!r.tracker.isHandsFree)
        r.up(0.4)
        #expect(r.tracker.isHandsFree)
        #expect(r.latches == 1)
        // One recording, running since the first press, so nothing is lost.
        #expect(r.starts == 1 && r.discards == 0 && r.isRecording)
        r.wait(until: 600)
        #expect(r.isRecording)
    }

    @Test func nextPressStopsOnce() {
        var r = Rig()
        r.latch()
        r.down(10); r.up(10.1)
        #expect(r.stops == 1 && r.starts == 1 && r.discards == 0)
        #expect(!r.tracker.isHandsFree)
        r.wait(until: 20)
        #expect(r.stops == 1)
        guard case let .transcribing(session) = r.machine.state else { Issue.record("expected transcribing"); return }
        #expect(r.machine.handle(.transcriptReady(session: session, text: "hi")) == .insert(session: session, text: "hi"))
        #expect(r.machine.handle(.transcriptReady(session: session, text: "hi")) == .none)
    }

    @Test func singleTapIsDiscardedWhenTheWindowEnds() {
        var r = Rig()
        r.down(0); r.up(0.1)
        #expect(r.isRecording)
        #expect(r.tracker.tapDeadline == Rig.t0 + 0.1 + HotkeyTracker.doubleTapWindow)
        r.wait(until: 0.44)
        #expect(r.isRecording)
        r.wait(until: 0.46)
        #expect(!r.isRecording && r.discards == 1 && r.stops == 0)
        #expect(r.tracker.tapDeadline == nil)
    }

    // Binary fractions, so sums at the boundary are exact.
    @Test func windowBoundary() {
        for (gap, latches) in [(HotkeyTracker.doubleTapWindow - 0.001, 1), (HotkeyTracker.doubleTapWindow, 0)] {
            var r = Rig()
            let up = 0.125
            r.down(0); r.up(up)
            r.wait(until: up) // no time has passed
            r.down(up + gap); r.up(up + gap + 0.125)
            #expect(r.latches == latches)
            #expect(r.starts == (latches == 1 ? 1 : 2)) // too late: a new recording
        }
    }

    @Test func tapLengthBoundary() {
        // Exactly the limit is a hold, as before.
        var hold = Rig()
        hold.down(0); hold.up(0.25)
        #expect(hold.stops == 1)
        var tap = Rig()
        tap.down(0); tap.up(0.249)
        #expect(tap.stops == 0 && tap.isRecording)
        // The second press must be a tap too.
        var second = Rig()
        second.down(0); second.up(0.125); second.down(0.25); second.up(0.5)
        #expect(second.latches == 0 && second.stops == 1 && second.starts == 1)
    }

    @Test func tapThenHoldIsANormalHold() {
        var r = Rig()
        r.down(0); r.up(0.1); r.down(0.2); r.up(3)
        #expect(r.stops == 1 && r.latches == 0 && r.starts == 1)
    }

    @Test func normalHoldIsUnchanged() {
        var r = Rig()
        r.down(0); r.up(2)
        #expect(r.starts == 1 && r.stops == 1 && r.discards == 0)
        #expect(r.tracker.tapDeadline == nil)
    }

    @Test func thirdQuickTapDoesNotStop() {
        var r = Rig()
        r.latch() // latched at 0.3
        r.down(0.4); r.up(0.5)
        #expect(r.isRecording && r.tracker.isHandsFree)
        r.down(1); r.up(1.1)
        #expect(r.stops == 1)
    }

    @Test func escapeCancelsInEveryPhase() {
        for phase in 0..<4 {
            var r = Rig()
            r.down(0)
            if phase > 0 { r.up(0.1) }
            if phase > 1 { r.down(0.2) }
            if phase > 2 { r.up(0.3) }
            r.keyDown(53, at: 0.35)
            #expect(r.swallowed)
            #expect(!r.isRecording && r.discards == 1 && r.stops == 0)
            r.up(0.4); r.wait(until: 5)
            #expect(r.discards == 1 && r.stops == 0 && r.starts == 1)
        }
    }

    @Test func typingAfterOneTapCancelsAndPassesThrough() {
        var r = Rig()
        r.down(0); r.up(0.1)
        r.keyDown(14, at: 0.2)
        #expect(!r.isRecording && !r.swallowed && r.discards == 1)
        // The next tap is a first tap again.
        r.down(0.3); r.up(0.4)
        #expect(r.latches == 0)
    }

    @Test func twoChordsAreNotADoubleTap() {
        var r = Rig()
        for start in [0.0, 0.3] {
            r.down(start); r.keyDown(14, flags: Rig.rOpt, at: start + 0.05); r.up(start + 0.1)
        }
        r.wait(until: 2)
        #expect(r.latches == 0 && r.stops == 0 && !r.isRecording)
    }

    @Test func tapWithAnotherModifierIsNotATap() {
        var r = Rig()
        r.down(0)
        r.flags(Rig.rOpt | ModifierFlags.shift, code: 56, at: 0.05)
        r.flags(ModifierFlags.shift, code: 61, at: 0.1)
        #expect(!r.isRecording && r.discards == 1)
    }

    @Test func otherModifierAfterATapEndsTheWait() {
        var r = Rig()
        r.down(0); r.up(0.1)
        r.flags(ModifierFlags.command, code: 55, at: 0.15)
        #expect(!r.isRecording && r.discards == 1)
    }

    @Test func otherModifierDuringALongHoldKeepsTheSpeech() {
        var r = Rig()
        r.down(0)
        r.flags(Rig.rOpt | ModifierFlags.shift, code: 56, at: 1)
        r.flags(Rig.rOpt, code: 56, at: 1.1)
        r.up(3)
        #expect(r.stops == 1)
    }

    @Test func typingAndChordsDoNotEndHandsFree() {
        var r = Rig()
        r.latch()
        r.keyDown(14, at: 2)
        r.down(3); r.keyDown(14, flags: Rig.rOpt, at: 3.1); r.up(3.2) // Option-E
        #expect(r.isRecording && r.tracker.isHandsFree)
        #expect(!r.swallowed)
        r.down(4); r.up(4.1)
        #expect(r.stops == 1)
    }

    @Test func modifierClicksAreNotTapsAndDoNotEndHandsFree() {
        var click = Rig()
        for start in [0.0, 0.2] {
            click.down(start); click.tracker.mouseClicked(); click.up(start + 0.1)
        }
        #expect(click.latches == 0 && !click.isRecording && click.stops == 0)

        var r = Rig()
        r.latch()
        r.down(2); r.tracker.mouseClicked(); r.up(2.1)
        #expect(r.isRecording && r.tracker.isHandsFree)
        r.down(3); r.up(3.1)
        #expect(r.stops == 1)
    }

    @Test func globeKeyEventsAreNotTyping() {
        var r = Rig(.preset(.fn))
        for start in [0.0, 0.2] {
            r.flags(ModifierFlags.secondaryFn, code: 63, at: start)
            r.flags(0, code: 63, at: start + 0.05)
            r.keyDown(179, at: start + 0.06)
        }
        #expect(r.latches == 1)
    }

    @Test func resumingAfterTheLockScreenMakesTheFirstPressWork() {
        var r = Rig()
        r.down(0)
        r.perform(r.tracker.finish(now: Rig.t0 + 1, currentFlags: Rig.rOpt))
        _ = r.machine.handle(.cancel) // the interrupted transcription is over
        // The release went to the lock screen. Unlocking resets the tracker.
        r.tracker.reset(currentFlags: 0)
        r.down(60)
        #expect(r.starts == 2)
    }

    @Test func doubleTapWithNoRecordingRunningDoesNotLatch() {
        // Recording fails to start, for example because no model is loaded.
        var t = HotkeyTracker()
        let t0 = Rig.t0
        for start in [0.0, 0.2] {
            #expect(t.flagsChanged(keyCode: 61, flags: Rig.rOpt, isRecording: false, now: t0 + start) == .press)
            #expect(t.flagsChanged(keyCode: 61, flags: 0, isRecording: false, now: t0 + start + 0.1) != .latch)
        }
        #expect(!t.isHandsFree)
    }

    @Test func pressWhileTranscribingDoesNothing() {
        var r = Rig()
        r.down(0); r.up(1)
        r.down(1.1); r.up(1.2); r.down(1.3); r.up(1.4)
        #expect(r.starts == 1 && r.stops == 1 && r.latches == 0)
    }

    @Test func toggleModeHasNoDoubleTap() {
        var r = Rig(mode: .toggle)
        r.down(0); r.up(0.1)
        #expect(r.tracker.tapDeadline == nil)
        r.down(0.2)
        #expect(r.stops == 1)
        r.up(0.3)
        #expect(r.latches == 0 && r.starts == 1 && !r.tracker.isHandsFree)
    }
}

@Suite struct HotkeyInterruptionTests {
    let t0 = Rig.t0

    @Test func finishStopsHandsFree() {
        var r = Rig()
        r.latch()
        r.perform(r.tracker.finish(now: t0 + 5))
        #expect(r.stops == 1 && !r.tracker.isHandsFree)
        r.perform(r.tracker.finish(now: t0 + 6))
        #expect(r.stops == 1)
    }

    @Test func finishKeepsAHoldAndDiscardsATap() {
        var hold = Rig()
        hold.down(0)
        hold.perform(hold.tracker.finish(now: t0 + 2, currentFlags: Rig.rOpt))
        #expect(hold.stops == 1)
        hold.up(3) // the late release does nothing
        #expect(hold.stops == 1 && hold.starts == 1)

        var tap = Rig()
        tap.down(0); tap.up(0.1)
        tap.perform(tap.tracker.finish(now: t0 + 0.2))
        #expect(tap.stops == 0 && tap.discards == 1)
        #expect(tap.tracker.tapDeadline == nil)
    }

    @Test func finishStopsToggleMode() {
        var r = Rig(mode: .toggle)
        r.down(0); r.up(0.1)
        r.perform(r.tracker.finish(now: t0 + 5))
        #expect(r.stops == 1)
    }

    @Test func missedReleaseEndsAHold() {
        var r = Rig()
        #expect(!r.tracker.needsRelease)
        r.down(0)
        #expect(r.tracker.needsRelease)
        r.perform(r.tracker.releaseWasMissed(isRecording: true, now: t0 + 2))
        #expect(r.stops == 1 && !r.tracker.needsRelease)
        r.up(2.1)
        #expect(r.stops == 1)
    }

    @Test func missedReleaseIsNeverATap() {
        var r = Rig()
        r.down(0)
        r.perform(r.tracker.releaseWasMissed(isRecording: true, now: t0 + 0.1))
        #expect(!r.isRecording && r.discards == 1)
    }

    @Test func handsFreeDoesNotWaitForARelease() {
        var r = Rig()
        r.latch()
        #expect(!r.tracker.needsRelease)
    }

    @Test func changingTheHotkeyForgetsHandsFree() {
        var r = Rig()
        r.latch()
        r.tracker.configure(hotkey: ctrlOptD, mode: .hold)
        #expect(!r.tracker.isHandsFree)
    }
}

@Suite struct CustomHotkeyTrackerTests {
    @Test func holdWithAKey() {
        var r = Rig(ctrlOptD)
        r.flags(ModifierFlags.control, code: 59, at: 0)
        r.flags(ctrlOpt, code: 58, at: 0.1)
        #expect(r.starts == 0) // part of the shortcut isn't the shortcut
        r.keyDown(2, flags: ctrlOpt, at: 0.2)
        #expect(r.starts == 1 && r.swallowed)
        for i in 0..<10 {
            r.keyDown(2, flags: ctrlOpt, isRepeat: true, at: 0.6 + Double(i) * 0.08)
            #expect(r.swallowed)
        }
        #expect(r.starts == 1 && r.isRecording)
        r.keyUp(2, at: 2)
        #expect(r.swallowed && r.stops == 1)
        r.flags(0, code: 58, at: 2.1)
        #expect(r.starts == 1 && r.stops == 1)
    }

    @Test func releasingAModifierFirstEndsTheHoldAndHidesTheKey() {
        var r = Rig(ctrlOptD)
        r.keyDown(2, flags: ctrlOpt, at: 0)
        r.flags(ModifierFlags.option, code: 59, at: 2)
        #expect(r.stops == 1)
        r.keyDown(2, flags: 0, isRepeat: true, at: 2.1)
        #expect(r.swallowed) // no stray "d" in the document
        r.keyUp(2, at: 2.2)
        #expect(r.swallowed && r.stops == 1)
    }

    @Test func onlyTheExactModifiersMatch() {
        for flags in [0, ModifierFlags.control, ModifierFlags.option, ctrlOpt | ModifierFlags.shift, ctrlOpt | ModifierFlags.command] {
            var r = Rig(ctrlOptD)
            r.keyDown(2, flags: flags, at: 0)
            #expect(r.starts == 0 && !r.swallowed)
            r.keyUp(2, at: 0.1)
            #expect(!r.swallowed)
        }
    }

    @Test func capsLockDoesNotMatter() {
        var r = Rig(ctrlOptD)
        r.keyDown(2, flags: ctrlOpt | 0x0001_0000, at: 0)
        #expect(r.starts == 1)
    }

    @Test func doubleTapWithModifiersHeld() {
        var r = Rig(ctrlOptD)
        r.flags(ctrlOpt, code: 58, at: 0)
        r.keyDown(2, flags: ctrlOpt, at: 0.1); r.keyUp(2, at: 0.2)
        r.keyDown(2, flags: ctrlOpt, at: 0.3); r.keyUp(2, at: 0.4)
        #expect(r.latches == 1 && r.isRecording)
        r.keyDown(2, flags: ctrlOpt, at: 5)
        #expect(r.stops == 1 && r.swallowed) // stops as the key goes down
        r.keyUp(2, at: 5.1)
        #expect(r.swallowed && r.stops == 1 && r.starts == 1)
    }

    @Test func doubleTapOfTheWholeShortcut() {
        var r = Rig(ctrlOptD)
        for start in [0.0, 0.3] {
            r.flags(ctrlOpt, code: 58, at: start)
            r.keyDown(2, flags: ctrlOpt, at: start + 0.02); r.keyUp(2, at: start + 0.1)
            r.flags(0, code: 58, at: start + 0.12)
        }
        #expect(r.latches == 1 && r.starts == 1)
    }

    @Test func repeatsNeverCountAsTaps() {
        var r = Rig(ctrlOptD)
        r.keyDown(2, flags: ctrlOpt, isRepeat: true, at: 0) // held since before, for example while recording the shortcut
        #expect(r.starts == 0 && r.swallowed)
    }

    @Test func missedKeyUpDoesNotStickOrStartTwice() {
        var hold = Rig(ctrlOptD)
        hold.keyDown(2, flags: ctrlOpt, at: 0)
        hold.keyDown(2, flags: ctrlOpt, at: 3) // a new press, no key-up between
        #expect(hold.stops == 1 && hold.starts == 1 && hold.swallowed)

        var toggle = Rig(ctrlOptD, mode: .toggle)
        toggle.keyDown(2, flags: ctrlOpt, at: 0)
        toggle.keyDown(2, flags: ctrlOpt, at: 3)
        #expect(toggle.stops == 1 && toggle.starts == 1)
    }

    @Test func toggleWithAKey() {
        var r = Rig(ctrlOptD, mode: .toggle)
        r.keyDown(2, flags: ctrlOpt, at: 0); r.keyUp(2, at: 0.1)
        #expect(r.isRecording)
        r.keyDown(2, flags: ctrlOpt, at: 4); r.keyUp(2, at: 4.1)
        #expect(r.stops == 1 && r.starts == 1)
    }

    @Test func functionKeyAloneIgnoresItsFnFlag() {
        var r = Rig(.custom(CustomShortcut(keyCode: 96, modifiers: [])))
        r.keyDown(96, flags: ModifierFlags.secondaryFn, at: 0)
        #expect(r.starts == 1 && r.swallowed)
        r.keyUp(96, at: 1)
        #expect(r.stops == 1)
    }

    @Test func functionKeyDoubleTapWithFnReleasedBetween() {
        let fn = ModifierFlags.secondaryFn
        var r = Rig(.custom(CustomShortcut(keyCode: 96, modifiers: [])))
        for start in [0.0, 0.3] {
            r.flags(fn, code: 63, at: start)
            r.keyDown(96, flags: fn, at: start + 0.02); r.keyUp(96, at: start + 0.1)
            r.flags(0, code: 63, at: start + 0.12)
        }
        #expect(r.latches == 1 && r.starts == 1)
    }

    @Test func missedKeyUpDoesNotHideLaterTyping() {
        var r = Rig(ctrlOptD)
        r.keyDown(2, flags: ctrlOpt, at: 0) // its key-up is never seen
        r.tracker.configure(hotkey: .standard, mode: .hold)
        r.keyDown(2, at: 5)
        #expect(!r.swallowed)
        r.keyUp(2, at: 5.1)
        #expect(!r.swallowed)
    }

    @Test func modifiersAloneNeedTheExactSet() {
        var r = Rig(ctrlOptOnly)
        r.flags(ModifierFlags.control, code: 59, at: 0)
        #expect(r.starts == 0)
        r.flags(ctrlOpt, code: 58, at: 0.1)
        #expect(r.starts == 1)
        r.flags(ModifierFlags.control, code: 58, at: 2)
        #expect(r.stops == 1)
        r.flags(0, code: 59, at: 2.1)
        #expect(r.starts == 1)
    }

    @Test func modifiersFromABiggerShortcutDoNotStart() {
        var r = Rig(ctrlOptOnly)
        r.flags(ModifierFlags.command, code: 55, at: 0)
        r.flags(ModifierFlags.command | ctrlOpt, code: 58, at: 0.1)
        #expect(r.starts == 0)

        // The extra modifier is released first.
        r.flags(ctrlOpt, code: 55, at: 0.2)
        r.flags(0, code: 58, at: 1)
        #expect(r.starts == 0)
        r.flags(ctrlOpt, code: 58, at: 1.1); r.flags(0, code: 58, at: 1.2)
        r.flags(ctrlOpt, code: 58, at: 1.3); r.flags(0, code: 58, at: 1.4)
        #expect(r.latches == 1)
        r.flags(ctrlOpt | ModifierFlags.command, code: 58, at: 3)
        r.flags(ctrlOpt, code: 55, at: 3.1); r.flags(0, code: 58, at: 3.2)
        #expect(r.isRecording && r.tracker.isHandsFree)

        // Control-C, then Option joins while Control is still down.
        var used = Rig(ctrlOptOnly)
        used.flags(ModifierFlags.control, code: 59, at: 0)
        used.keyDown(8, flags: ModifierFlags.control, at: 0.1)
        used.flags(ctrlOpt, code: 58, at: 0.2)
        #expect(used.starts == 0)
        used.flags(0, code: 59, at: 0.3)
        used.flags(ctrlOpt, code: 58, at: 0.4)
        #expect(used.starts == 1)
    }

    @Test func arrowKeysDoNotBlockAModifierCombination() {
        // Arrows carry the Fn flag although no modifier is held.
        var r = Rig(ctrlOptOnly)
        r.keyDown(123, flags: ModifierFlags.secondaryFn, at: 0)
        r.flags(ctrlOpt, code: 58, at: 1)
        #expect(r.starts == 1)
    }

    @Test func modifierCombinationChordCancelsAndDoubleTapLatches() {
        var chord = Rig(ctrlOptOnly)
        chord.flags(ctrlOpt, code: 58, at: 0)
        chord.keyDown(123, flags: ctrlOpt, at: 0.5) // window manager shortcut
        #expect(!chord.isRecording && !chord.swallowed && chord.discards == 1)

        var tap = Rig(ctrlOptOnly)
        for start in [0.0, 0.3] {
            tap.flags(ModifierFlags.control, code: 59, at: start)
            tap.flags(ctrlOpt, code: 58, at: start + 0.02)
            tap.flags(ModifierFlags.option, code: 59, at: start + 0.1)
            tap.flags(0, code: 58, at: start + 0.12)
        }
        #expect(tap.latches == 1 && tap.starts == 1)
        tap.flags(ctrlOpt, code: 58, at: 5); tap.flags(0, code: 58, at: 5.1)
        #expect(tap.stops == 1)
    }

    @Test func modifiersHeldAcrossAChangeAreIgnoredUntilReleased() {
        var r = Rig()
        r.tracker.configure(hotkey: ctrlOptOnly, mode: .hold, currentFlags: ModifierFlags.control)
        r.flags(ctrlOpt, code: 58, at: 0)
        #expect(r.starts == 0)
        r.flags(0, code: 58, at: 0.1)
        r.flags(ctrlOpt, code: 58, at: 0.2)
        #expect(r.starts == 1)
    }
}
