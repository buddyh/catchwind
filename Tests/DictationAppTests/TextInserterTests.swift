import AppKit
import DictationCore
import Testing
@testable import DictationRadar

/// No global pasteboard, keyboard events, microphone access or user preferences.
@MainActor
@Suite struct TextInserterTests {
    private let start = FocusSnapshot(processID: 23, elementID: 2, isSecureField: false, windowID: 7)

    private func fixture(_ check: (SettingsStore, NSPasteboard) async -> Void) async {
        let name = "Catchwind.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: name)
        }
        board.clearContents()
        board.setString("original", forType: .string)
        let settings = SettingsStore(defaults: defaults)
        settings.restoreClipboard = true
        await check(settings, board)
    }

    @Test func pastesIntoTheOriginalTextViewThenRestores() async {
        await fixture { settings, board in
            _ = NSApplication.shared
            let field = NSTextView(frame: .zero)
            field.string = "insert here"
            field.setSelectedRange(NSRange(location: 7, length: 4))
            var history = 0
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { process in
                #expect(process == start.processID)
                return field.readSelection(from: board, type: .string)
            })
            let result = await inserter.insert("a bracket", startedIn: start) { history += 1 }
            #expect(result == .pasted)
            #expect(field.string == "insert a bracket")
            #expect(board.string(forType: .string) == "original")
            #expect(history == 1)
        }
    }

    @Test func overlappingManualAndLivePasteRestoreTheOriginal() async {
        await fixture { settings, board in
            var pasted: [String] = []
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { _ in
                pasted.append(board.string(forType: .string) ?? "")
                return true
            })
            var next: Task<TextInserter.Outcome, Never>?
            let first = await inserter.insert("manual", startedIn: start, explicitPaste: true) {
                next = Task { await inserter.insert("live", startedIn: start) }
            }
            let second = await next?.value
            #expect(first == .pasted && second == .pasted)
            #expect(pasted == ["manual", "live"])
            #expect(board.string(forType: .string) == "original")
        }
    }

    @Test func focusMovesDuringClipboardRead() async {
        await fixture { settings, board in
            var reads = 0
            var other = start
            other.windowID = 8
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: {
                reads += 1
                return reads == 1 ? start : other
            }, secureInput: { false }, postPaste: { _ in Issue.record("sent to the next window"); return true })
            let result = await inserter.insert("manual paste", startedIn: start)
            if case .leftOnClipboard = result {} else { Issue.record("expected clipboard fallback") }
            #expect(board.string(forType: .string) == "manual paste")
        }
    }

    @Test func copyOnlyNeverSendsKeysAndStillRefusesPasswords() async {
        await fixture { settings, board in
            #expect(!settings.copyOnly)
            settings.copyOnly = true
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { _ in
                Issue.record("Sent a keystroke with Copy only on")
                return false
            })
            let result = await inserter.insert("new words", startedIn: start)
            #expect(result == .leftOnClipboard("Copied to the clipboard."))
            #expect(board.string(forType: .string) == "new words")
            var password = start
            password.isSecureField = true
            let blocked = await inserter.insert("private", startedIn: password)
            guard case .refused = blocked else { Issue.record("Accepted secure text"); return }
            #expect(board.string(forType: .string) == "new words")
        }
    }

    @Test func requestedPasteOverridesCopyOnlyButNeverAFocusChange() async {
        await fixture { settings, board in
            settings.copyOnly = true
            settings.restoreClipboard = false
            var pasted = 0
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { _ in pasted += 1; return true })
            let ok = await inserter.insert("again", startedIn: start, explicitPaste: true)
            #expect(ok == .pasted)
            var previous = start
            previous.elementID = 98
            let moved = await inserter.insert("different", startedIn: previous, explicitPaste: true)
            guard case .leftOnClipboard = moved else { Issue.record("Pasted after focus changed"); return }
            #expect(pasted == 1)
        }
    }

    @Test(arguments: [true, false]) func secureInputSurvivesAMissingFocusSnapshot(secureAtStart: Bool) async {
        await fixture { settings, board in
            @MainActor final class Access {
                var secure = false
                var target: FocusSnapshot?
            }
            let access = Access()
            access.secure = secureAtStart
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: {
                if access.target == nil { access.secure = true }
                return access.target
            }, secureInput: { access.secure }, postPaste: { _ in Issue.record("Sent protected words"); return false })
            let snapshot = inserter.snapshotFocus()
            #expect(snapshot?.isSecureField == true)
            access.secure = false
            access.target = start
            let result = await inserter.insert("protected words", startedIn: snapshot, interrupted: true) {
                Issue.record("Protected words entered history")
            }
            guard case .refused = result else { Issue.record("Accepted secure input"); return }
            #expect(board.string(forType: .string) == "original")
        }
    }

    @Test func newlySecureDestinationDoesNotWriteHistoryOrClipboard() async {
        await fixture { settings, board in
            var reads = 0
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start }, secureInput: {
                reads += 1
                return reads > 1
            }, postPaste: { _ in Issue.record("posted into secure input"); return true })
            let result = await inserter.insert("private", startedIn: start) { Issue.record("accepted secure text") }
            if case .refused = result {} else { Issue.record("expected refusal") }
            #expect(board.string(forType: .string) == "original")
        }
    }

    @Test func laterCopyWins() async {
        await fixture { settings, board in
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { _ in
                board.clearContents()
                board.setString("next copy", forType: .string)
                return true
            })
            let result = await inserter.insert("dictation", startedIn: start)
            #expect(result == .pasted)
            #expect(board.string(forType: .string) == "next copy")
        }
    }

    @Test func unavailablePasteKeepsText() async {
        await fixture { settings, board in
            let inserter = TextInserter(settings: settings, pasteboard: board, readFocus: { start },
                                        secureInput: { false }, postPaste: { _ in false })
            let result = await inserter.insert("retry this", startedIn: start)
            if case .leftOnClipboard = result {} else { Issue.record("expected clipboard fallback") }
            #expect(board.string(forType: .string) == "retry this")
        }
    }
}
