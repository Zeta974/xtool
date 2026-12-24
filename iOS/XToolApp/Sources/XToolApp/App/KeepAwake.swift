import AVFoundation

/// Keeps the app running while another one is on the screen: iOS stops apps in the background after
/// half a minute, unless they play something. This plays silence, next to any other sound.
@MainActor
final class KeepAwake {
    private var player: AVAudioPlayer?
    /// How many of these play
    private static var players = 0

    func start() {
        guard player == nil else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.play()
            self.player = player
            Self.players += 1
        } catch {
            // It then runs for half a minute in the background.
        }
    }

    func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        Self.players -= 1
        guard Self.players < 1 else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// A second of silence as a WAV file: 8000 samples of 16 bits
    private static let silence: Data = {
        func bytes(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(count: 16_000)
        var file = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        file += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
        file += bytes(UInt32(8000)) + bytes(UInt32(16_000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        return file + Data("data".utf8) + bytes(UInt32(samples.count)) + samples
    }()
}
