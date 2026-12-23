import AVFoundation

/// Something to drag around when nothing else is playing. This app plays it itself, so it needs no
/// permission.
@MainActor
final class SampleTune {
    private var player: AVAudioPlayer?
    private var speaker: Speaker.ID?

    func play(_ sound: TuneSound?) {
        guard let sound else {
            player?.stop()
            player = nil
            speaker = nil
            return
        }
        if speaker != sound.speaker { move(to: sound.speaker) }
        player?.volume = min(1, sound.gain)
    }

    private func move(to speaker: Speaker.ID) {
        guard let file = Bundle.main.url(forResource: "Tune", withExtension: "m4a"),
              let next = try? AVAudioPlayer(contentsOf: file) else { return }
        next.currentDevice = speaker
        next.numberOfLoops = -1
        next.currentTime = player?.currentTime ?? 0
        next.play()
        player?.stop()
        player = next
        self.speaker = speaker
    }
}
