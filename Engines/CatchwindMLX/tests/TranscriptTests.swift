@main
enum TranscriptTests {
    static func main() throws {
        for (language, first, second, expected) in [
            ("Chinese", "打开", "窗口", "打开窗口"),
            ("Japanese", "窓を", "開けて", "窓を開けて"),
            ("Thai", "เปิด", "หน้าต่าง", "เปิดหน้าต่าง"),
            ("English", "Open the", "window.", "Open the window."),
            ("Korean", "창문을", "열어", "창문을 열어"),
            ("Japanese", "Swift UI", "の設定", "Swift UIの設定"),
        ] {
            let segments = [" \(first)\n", " ", "", "\t\(second) "]
            let text = try completeTranscript(segments, language: language, split: { _ in nil }) { ($0, $1 - 1) }
            precondition(text == expected, "Wrong boundary for \(language)")
        }
        let silent = try completeTranscript([" "], language: "English", split: { _ in nil }) { text, _ in (text, 0) }
        precondition(silent.isEmpty)

        // A capped middle segment must be replaced in order, including a nested retry.
        var calls: [String] = []
        let text = try completeTranscript(["first", "middle", "last"], language: "English", tokenLimit: 5,
            split: { window in
                switch window {
                case "middle": ("left", "right")
                case "right": ("one", "two")
                default: nil
                }
            }) { window, limit in
                calls.append(window)
                if window == "middle" || window == "right" { return ("discard me", limit) }
                return (window, limit - 1)
            }
        precondition(text == "first left one two last")
        precondition(calls == ["first", "middle", "left", "right", "one", "two", "last"])
        do {
            _ = try completeTranscript(["first", "capped"], language: "English", split: { _ in nil }) {
                ($0, $0 == "first" ? 1 : $1)
            }
            preconditionFailure("Unsplittable capped audio produced a partial transcript")
        } catch TranscriptError.outputTruncated {
            // The caller must fail the whole request without returning the first window.
        }
        print("PASS. Segment spacing, empty chunks, nested retries and terminal exhaustion.")
    }
}
