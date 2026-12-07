import AVFoundation

/// Fire-and-forget sound effects for the Arena (files from Resources/Audio, see the Effects tab). Which sound belongs to which game event is a guess from the file names
/// (the exe's sound ids are not mapped yet). Players are cached per file; a finished player is rewound and reused.
enum Sfx {
    static var enabled = true
    private static var cache: [String: AVAudioPlayer] = [:]
    private static var sessionReady = false

    static func play(_ file: String) {
        guard enabled else { return }
        if !sessionReady {
            // .playback plays through the hardware silent switch (volume buttons control the level); mixWithOthers keeps music apps playing
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            sessionReady = true
        }
        let name = file.hasSuffix(".flac") ? file : file + ".flac"
        if let p = cache[name] {
            p.currentTime = 0; p.play(); return
        }
        guard let url = Library.audioURL(name), let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.prepareToPlay(); cache[name] = p; p.play()
    }
}
