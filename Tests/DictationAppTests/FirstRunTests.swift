import Foundation
import Testing
@testable import DictationRadar

@MainActor @Suite struct FirstRunTests {
    @Test func aComparisonCannotCoverActiveRecordingControls() {
        let name = "Catchwind.Compare.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        #expect(model.canStartVoiceSample)
        model.comparing = true
        #expect(!model.canStartVoiceSample)
        model.comparing = false
        model.canChangeModel = false
        #expect(!model.canStartVoiceSample)
        model.canChangeModel = true
        model.voiceRecordingPrompt = 0
        #expect(!model.canPresentComparison)
        model.voiceRecordingPrompt = nil
        #expect(model.canPresentComparison)
    }

    @Test func fileUsersNeedOnlyAModelAndDictationWaitsForBothPermissions() {
        let name = "Catchwind.FirstRun.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        func row(_ status: AppModel.ModelStatus) -> AppModel.ModelRow {
            .init(id: "test", displayName: "Test", detail: "", sizeText: "1 MB",
                  status: status, isDefault: true, averageWER: nil)
        }
        model.accessibility = .denied
        model.microphone = .notAsked
        model.models = [row(.notInstalled)]
        #expect(model.notices == [.noModel, .setup])
        model.models = [row(.active)]
        #expect(model.notices == [.setup])
        #expect(!model.readyToDictate)
        model.microphone = .granted
        #expect(model.notices == [.accessibility])
        #expect(!model.readyToDictate)
        model.accessibility = .granted
        #expect(model.notices.isEmpty && model.readyToDictate)
        model.microphone = .denied
        #expect(model.notices == [.microphone])
        #expect(!model.readyToDictate)
    }
}
