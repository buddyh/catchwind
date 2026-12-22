/// Mixes a microphone's channels into one.
public enum MonoMix {
    /// The average of the channels that carry sound. Channels far quieter than
    /// the loudest, such as the unused inputs of an audio interface, are left
    /// out, so they don't lower the level.
    public static func mix(_ channels: [[Float]]) -> [Float] {
        guard channels.count > 1 else { return channels.first ?? [] }
        // A faulty driver can deliver samples that aren't numbers.
        let energies = channels.map { $0.reduce(Float(0)) { $0 + $1 * $1 } }.map { $0.isFinite ? $0 : -1 }
        // 20 dB below the loudest is a hundredth of its energy.
        let threshold = max(0, energies.max() ?? 0) / 100
        let live = zip(channels, energies).filter { $1 >= threshold }.map(\.0)
        guard var sum = live.first else { return channels[0].map { $0.isFinite ? $0 : 0 } }
        for channel in live.dropFirst() {
            for i in sum.indices { sum[i] += channel[i] }
        }
        let scale = 1 / Float(live.count)
        for i in sum.indices { sum[i] *= scale }
        return sum
    }
}
