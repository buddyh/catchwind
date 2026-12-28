import Foundation
import Testing
@testable import DictationCore

@Suite struct CustomShortcutTests {
    private func problem(_ keyCode: Int64?, _ modifiers: ShortcutModifiers) -> CustomShortcut.Problem? {
        CustomShortcut(keyCode: keyCode, modifiers: modifiers).problem()
    }

    @Test func practicalShortcutsAreAllowed() {
        #expect(problem(2, [.control, .option]) == nil)
        #expect(problem(2, [.control, .option, .shift, .command]) == nil)
        #expect(problem(49, [.option]) == nil)
        #expect(problem(96, []) == nil)
        #expect(problem(105, [.shift]) == nil)
        #expect(problem(nil, [.control, .option]) == nil)
        #expect(problem(nil, [.fn, .control]) == nil)
    }

    @Test func typingIsNeverCaptured() {
        for key in ShortcutKeys.ansiKeys.keys {
            #expect(problem(key, []) == .needsModifier)
            #expect(problem(key, [.shift]) == .needsModifier)
            #expect(problem(key, [.option]) == .needsMoreModifiers) // types special characters
            #expect(problem(key, [.option, .shift]) == .needsMoreModifiers)
            #expect(problem(key, [.command]) == .needsMoreModifiers)
            #expect(problem(key, [.control]) == .needsMoreModifiers)
        }
        #expect(problem(49, []) == .needsModifier)
        #expect(problem(49, [.shift]) == .needsModifier)
        #expect(problem(123, [.option]) == .needsMoreModifiers)
    }

    @Test func unsupportedBindings() {
        #expect(problem(nil, []) == .empty)
        #expect(problem(nil, [.option]) == .singleModifier)
        #expect(problem(nil, [.option, .shift]) == .singleModifier)
        #expect(problem(53, [.control, .option]) == .escape)
        #expect(problem(57, [.control, .option]) == .capsLock)
        #expect(problem(58, [.control, .option]) == .unsupportedKey)
        #expect(problem(-1, [.control, .option]) == .unsupportedKey)
        #expect(problem(12, [.control, .command]) == .usedByApps)
    }

    @Test func systemShortcutsConflict() {
        // Carbon form of Control-Option-Space, and of F11 with its Fn bit.
        let system: Set<CustomShortcut> = [
            CustomShortcut(keyCode: 49, modifiers: ShortcutModifiers(carbon: 0x1800)),
            CustomShortcut(keyCode: 103, modifiers: ShortcutModifiers(carbon: 0x20000)),
        ]
        #expect(CustomShortcut(keyCode: 49, modifiers: [.control, .option]).problem(system: system) == .usedByMacOS)
        #expect(CustomShortcut(keyCode: 103, modifiers: []).problem(system: system) == .usedByMacOS)
        #expect(CustomShortcut(keyCode: 49, modifiers: [.option]).problem(system: system) == nil)
    }

    @Test func display() {
        #expect(CustomShortcut(keyCode: 2, modifiers: [.command, .option, .control]).displayName() == "⌃⌥⌘D")
        #expect(CustomShortcut(keyCode: 49, modifiers: [.control, .option]).displayName() == "⌃⌥ Space")
        #expect(CustomShortcut(keyCode: nil, modifiers: [.fn, .control]).displayName() == "fn ⌃")
        #expect(CustomShortcut(keyCode: 96, modifiers: []).displayName() == "F5")
        #expect(CustomShortcut(keyCode: 2, modifiers: [.control, .option]).spokenName() == "Control Option D")
        #expect(CustomShortcut(keyCode: 0, modifiers: [.control, .option]).displayName { _ in "Q" } == "⌃⌥Q")
    }
}

@Suite struct HotkeyPreferenceTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "HotkeyPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        body(defaults)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func oldSavedPresetsStillLoad() {
        for name in ["rightOption", "rightCommand", "rightControl", "fn"] {
            withDefaults { defaults in
                defaults.set(name, forKey: "Hotkey")
                let preference = HotkeyPreference(defaults: defaults)
                #expect(preference.hotkey == .preset(HotkeyChoice(rawValue: name)!))
                #expect(preference.custom == nil)
                preference.save(to: defaults)
                #expect(defaults.string(forKey: "Hotkey") == name) // an older version can still read it
            }
        }
    }

    @Test func missingOrBadValuesFallBackToRightOption() {
        for bad in [nil, "", "leftShift", "custom", "custom::2", "custom:shift:2", "custom:control+option:53",
                    "custom:hyper:2", "custom:control+option:x", "custom:option:-"] {
            withDefaults { defaults in
                defaults.set(bad, forKey: "Hotkey")
                #expect(HotkeyPreference(defaults: defaults).hotkey == .preset(.rightOption))
            }
        }
    }

    @Test func customShortcutsRoundTrip() {
        for shortcut in [CustomShortcut(keyCode: 2, modifiers: [.control, .option]),
                         CustomShortcut(keyCode: nil, modifiers: [.fn, .control, .command]),
                         CustomShortcut(keyCode: 96, modifiers: [])] {
            withDefaults { defaults in
                var preference = HotkeyPreference()
                preference.select(.custom(shortcut))
                preference.save(to: defaults)
                #expect(HotkeyPreference(defaults: defaults) == preference)
                #expect(preference.hotkey == .custom(shortcut))
            }
        }
        #expect(Hotkey.custom(.init(keyCode: 2, modifiers: [.control, .option])).rawValue == "custom:control+option:2")
    }

    @Test func presetKeepsTheCustomShortcutAndResetForgetsIt() {
        withDefaults { defaults in
            let shortcut = CustomShortcut(keyCode: 2, modifiers: [.control, .option])
            var preference = HotkeyPreference(hotkey: .custom(shortcut))
            preference.select(.preset(.fn))
            preference.save(to: defaults)
            #expect(HotkeyPreference(defaults: defaults).custom == shortcut)
            #expect(HotkeyPreference(defaults: defaults).hotkey == .preset(.fn))
            preference.reset()
            preference.save(to: defaults)
            #expect(HotkeyPreference(defaults: defaults) == HotkeyPreference())
            #expect(defaults.object(forKey: "CustomHotkey") == nil)
        }
    }
}

@Suite struct ShortcutRecorderTests {
    private let ctrl = ModifierFlags.control
    private let ctrlOpt = ModifierFlags.control | ModifierFlags.option

    @Test func capturesModifiersAndKey() {
        var r = ShortcutRecorder()
        #expect(r.flagsChanged(keyCode: 59, flags: ctrl) == .waiting)
        #expect(r.flagsChanged(keyCode: 58, flags: ctrlOpt) == .waiting)
        #expect(r.held == [.control, .option])
        #expect(r.keyDown(keyCode: 2, flags: ctrlOpt) == .captured(.custom(.init(keyCode: 2, modifiers: [.control, .option]))))
    }

    @Test func capturesModifiersAloneOnRelease() {
        var r = ShortcutRecorder()
        _ = r.flagsChanged(keyCode: 59, flags: ctrl)
        _ = r.flagsChanged(keyCode: 58, flags: ctrlOpt)
        #expect(r.flagsChanged(keyCode: 58, flags: ctrl) == .waiting)
        #expect(r.flagsChanged(keyCode: 59, flags: 0) == .captured(.custom(.init(keyCode: nil, modifiers: [.control, .option]))))
    }

    @Test func aPresetKeyAloneSelectsThePreset() {
        for choice in HotkeyChoice.allCases {
            var r = ShortcutRecorder()
            _ = r.flagsChanged(keyCode: choice.keyCode, flags: choice.genericFlag)
            #expect(r.flagsChanged(keyCode: choice.keyCode, flags: 0) == .captured(.preset(choice)))
        }
        var left = ShortcutRecorder()
        _ = left.flagsChanged(keyCode: 58, flags: ModifierFlags.option)
        #expect(left.flagsChanged(keyCode: 58, flags: 0) == .rejected(.singleModifier))
    }

    @Test func rejectionKeepsListening() {
        var r = ShortcutRecorder()
        #expect(r.keyDown(keyCode: 2, flags: 0) == .rejected(.needsModifier))
        _ = r.flagsChanged(keyCode: 59, flags: ctrl)
        #expect(r.keyDown(keyCode: 2, flags: ctrl) == .rejected(.needsMoreModifiers))
        // Letting go after a rejected key doesn't hide the reason.
        #expect(r.flagsChanged(keyCode: 59, flags: 0) == .waiting)
        #expect(r.flagsChanged(keyCode: 57, flags: 0x0001_0000) == .rejected(.capsLock))
        #expect(r.keyDown(keyCode: 2, flags: ctrlOpt) == .captured(.custom(.init(keyCode: 2, modifiers: [.control, .option]))))
    }

    @Test func rejectsSystemShortcuts() {
        var r = ShortcutRecorder(system: [CustomShortcut(keyCode: 49, modifiers: [.command])])
        #expect(r.keyDown(keyCode: 49, flags: ModifierFlags.command) == .rejected(.usedByMacOS))
    }

    @Test func escapeCancels() {
        var r = ShortcutRecorder()
        #expect(r.keyDown(keyCode: 53, flags: 0) == .cancelled)
        #expect(r.keyDown(keyCode: 53, flags: ctrlOpt) == .rejected(.escape))
    }

    @Test func keysHeldAtTheStartDoNotCount() {
        var r = ShortcutRecorder(heldFlags: ctrlOpt)
        _ = r.flagsChanged(keyCode: 58, flags: ctrl)
        #expect(r.flagsChanged(keyCode: 59, flags: 0) == .waiting)
        #expect(r.keyDown(keyCode: 2, flags: ctrlOpt, isRepeat: true) == .waiting)
    }
}
