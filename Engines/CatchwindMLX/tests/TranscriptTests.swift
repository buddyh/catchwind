@main
enum TranscriptTests {
    static func main() {
        for (language, first, second, expected) in [
            ("Chinese", "打开", "窗口", "打开窗口"),
            ("Japanese", "窓を", "開けて", "窓を開けて"),
            ("Thai", "เปิด", "หน้าต่าง", "เปิดหน้าต่าง"),
            ("English", "Open the", "window.", "Open the window."),
            ("Korean", "창문을", "열어", "창문을 열어"),
            ("Japanese", "Swift UI", "の設定", "Swift UIの設定"),
        ] {
            let segments = [["text": " \(first)\n"], ["text": " "], ["text": ""], ["text": "\t\(second) "]]
            let text = joinedTranscript(segments: segments, fallback: "unjoined", language: language)
            precondition(text == expected, "Wrong boundary for \(language)")
        }
        for segments: [[String: Any]]? in [nil, [], [["text": "partial"], ["start": 1]]] {
            let text = joinedTranscript(segments: segments, fallback: " Complete.\n", language: "English")
            precondition(text == "Complete.")
        }
        let silent = joinedTranscript(segments: [["text": " "]], fallback: "", language: "English")
        precondition(silent.isEmpty)
        print("PASS. Segment spacing, empty chunks and fallback.")
    }
}
