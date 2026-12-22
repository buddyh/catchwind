/// Mixes a microphone's channels into one.
public enum MonoMix {
    /// The average of the channels that carry sound. Channels far quieter than
    /// the loudest, such as the unused inputs of an audio interface, are left
    /// out, so they don't lower the level.
    public static func mix(_ channels: [[Float]]) -> [Float] {
        guard channels.count > 1 else { return channels.first ?? [] }
        let energies = channels.map { $0.reduce(0) { $0 + $1 * $1 } }
        // 20 dB below the loudest is a hundredth of its energy.
        let threshold = (energies.max() ?? 0) / 100
        let live = zip(channels, energies).filter { $1 >= threshold }.map(\.0)
        var sum = live[0]
        for channel in live.dropFirst() {
            for i in sum.indices { sum[i] += channel[i] }
        }
        let scale = 1 / Float(live.count)
        for i in sum.indices { sum[i] *= scale }
        return sum
    }
}
