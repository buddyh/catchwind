import DictationCore
import Foundation

extension AppModel {
    /// Scores describe the original family. Size, memory requirements and Mac
    /// timings belong to the exact file selected by the catalog.
    struct LeaderboardRow: Identifiable, Equatable {
        let id: String
        let averageWER: Double
        let bytes: Int64
        var rtfx: Double?
        var minimumMemoryGiB: Int?
        var macSample: String?
    }
}

extension AppModel.LeaderboardRow {
    init(file: CatalogModel, entry: RadarManifest.Entry, speeds: MacSpeeds?) {
        self.init(id: file.id, averageWER: entry.averageWER, bytes: file.bytes)
        minimumMemoryGiB = file.minimumMemoryGiB
        if let rate = entry.rtfx, rate.isFinite && rate > 0 { rtfx = rate }
        if let machines = speeds?.machines {
            for chip in machines.keys.sorted() {
                guard let ms = machines[chip]?[file.id], ms.isFinite, ms > 0 else { continue }
                macSample = String(format: "%.0f ms on %@", ms, chip)
                break
            }
        }
    }
}

enum LeaderboardOrder: String, CaseIterable {
    case accuracy = "Accuracy"
    case speed = "ASR speed"
    case size = "File size"

    /// The original order is by word error rate. Preserve that order for ties.
    func sorted(_ rows: [AppModel.LeaderboardRow]) -> [AppModel.LeaderboardRow] {
        switch self {
        case .accuracy: rows
        case .speed: rows.sorted { ($0.rtfx ?? 0) > ($1.rtfx ?? 0) }
        case .size: rows.sorted { $0.bytes < $1.bytes }
        }
    }
}

/// Recompute the speed/accuracy frontier for compatible models only. Open ASR's
/// combined badge also includes parameters and checkpoint size. Neither is RAM.
struct LeaderboardHighlights {
    typealias Row = AppModel.LeaderboardRow
    let fastest: Double?
    let smallest: Int64?
    let lowestError: Double?
    let frontier: Set<String>

    init(_ rows: [Row]) {
        let rates = rows.compactMap(\.rtfx)
        fastest = Set(rates).count > 1 ? rates.max() : nil
        smallest = Set(rows.map(\.bytes)).count > 1 ? rows.map(\.bytes).min() : nil
        lowestError = Set(rows.map(\.averageWER)).count > 1 ? rows.map(\.averageWER).min() : nil
        frontier = Set(rows.compactMap { row in
            guard let rate = row.rtfx, rates.count > 1 else { return nil }
            let dominated = rows.contains { other in
                guard let speed = other.rtfx else { return false }
                return other.averageWER <= row.averageWER && speed >= rate
                    && (other.averageWER < row.averageWER || speed > rate)
            }
            return dominated ? nil : row.id
        })
    }

    func label(for row: Row) -> String? {
        if let fastest, row.rtfx == fastest, frontier.contains(row.id) { return "Top ASR speed" }
        if row.averageWER == lowestError { return "Lowest error" }
        if frontier.contains(row.id) { return "Speed / accuracy frontier" }
        if row.bytes == smallest { return "Smallest file" }
        return nil
    }
}
