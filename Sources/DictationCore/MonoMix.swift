/// Mixes a microphone's channels into one.
public enum MonoMix {
    /// The average of the channels that carry sound. Channels that are all zero,
    /// such as the unused inputs of an audio interface, don't lower the level.
    public static func mix(_ channels: [[Float]]) -> [Float] {
        let live = channels.filter { $0.contains { $0 != 0 } }
        guard var sum = live.first else { return channels.first ?? [] }
        guard live.count > 1 else { return sum }
        for channel in live.dropFirst() {
            for i in sum.indices { sum[i] += channel[i] }
        }
        let scale = 1 / Float(live.count)
        for i in sum.indices { sum[i] *= scale }
        return sum
    }
}
