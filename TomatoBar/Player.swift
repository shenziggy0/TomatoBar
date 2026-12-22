import AVFoundation
import SwiftUI

final class TBPlayer: ObservableObject {
    enum Sound: String, CaseIterable, Identifiable {
        case windup, ding, ticking
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self {
            case .windup: return "SoundsView.isWindupEnabled.label"
            case .ding: return "SoundsView.isDingEnabled.label"
            case .ticking: return "SoundsView.isTickingEnabled.label"
            }
        }
    }

    @AppStorage("windupVolume") var windupVolume: Double = 1 { didSet { updateVolumes() } }
    @AppStorage("dingVolume") var dingVolume: Double = 1 { didSet { updateVolumes() } }
    @AppStorage("tickingVolume") var tickingVolume: Double = 1 { didSet { updateVolumes() } }
    @AppStorage("soundsMuted") var muted = false { didSet { updateVolumes() } }

    private var players: [Sound: AVAudioPlayer] = [:]
    private var preview: AVAudioPlayer?

    init() {
        // The old sliders allowed values up to 2. AVAudioPlayer accepts 0...1.
        if windupVolume > 1 { windupVolume = 1 }
        if dingVolume > 1 { dingVolume = 1 }
        if tickingVolume > 1 { tickingVolume = 1 }
        for sound in Sound.allCases {
            guard let player = makePlayer(sound) else { continue }
            player.numberOfLoops = sound == .ticking ? -1 : 0
            player.prepareToPlay()
            players[sound] = player
        }
        updateVolumes()
    }

    private func makePlayer(_ sound: Sound) -> AVAudioPlayer? {
        guard let asset = NSDataAsset(name: sound.rawValue) else { return nil }
        return try? AVAudioPlayer(data: asset.data, fileTypeHint: AVFileType.wav.rawValue)
    }

    func available(_ sound: Sound) -> Bool { players[sound] != nil }

    private func updateVolumes() {
        objectWillChange.send()
        preview?.stop()
        players[.windup]?.volume = muted ? 0 : Float(windupVolume)
        players[.ding]?.volume = muted ? 0 : Float(dingVolume)
        players[.ticking]?.volume = muted ? 0 : Float(tickingVolume)
    }

    func audition(_ sound: Sound) {
        guard !muted, let volume = players[sound]?.volume else { return }
        preview?.stop()
        preview = makePlayer(sound)
        preview?.volume = volume
        preview?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak preview] in preview?.stop() }
    }

    func playWindup() { players[.windup]?.play() }
    func playDing() { players[.ding]?.play() }
    func startTicking() { players[.ticking]?.play() }
    func stopTicking() { players[.ticking]?.stop() }
}
