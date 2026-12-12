import AVFoundation
import Foundation

/// CD-audio music (the exe plays CD tracks with cdPlay(track); tracks 2..18 of the original CD image, converted to Resources/Audio/BGM/tNN.m4a).
/// Stage tracks loop; the level-up jingles (track 8 = CPU, 9 = FAN, ~7.5 s) play once.
enum Bgm {
    static var enabled = true { didSet { if !enabled { stop() } } }
    /// v4.152: OPTION music volume. The exe's MusicVolume (DS:0x6bae) runs
    /// 0...0xc0 in steps of 3 (optionScreen, file 0x64BD0) and POPPLE.CFG ships
    /// 0xa2 = 162, so the default here is 162/192; persisted like Library.hd.
    static var volume: Float = {
        let v = UserDefaults.standard.object(forKey: "musicVolume") as? Float
        return v ?? Float(162) / Float(192)
    }() {
        didSet {
            UserDefaults.standard.set(volume, forKey: "musicVolume")
            player?.volume = volume
        }
    }
    /// exe cdPlay arguments per stage loop: playStage0/1 = 3, Stage2 = 4, Boss1 = 5, Stage3 = 6, Stage4 = 7, Boss2 = 12, Stage6 = 13, Boss4 = 14, Stage7 = 15, BossOck = 16.
    /// Boss3 = 10 on entry, silence during the intro dialog, 11 for the fight (v4.230, ArenaScene.boss3MusicPhase). Stage3Event/SpecialEvent store track 1 = no music.
    static let stageTrack: [String: Int] = ["MAP000": 3, "MAP001": 3, "MAP002": 4, "MAPBOSS1": 5, "MAP003": 6, "MAP004": 7, "MAPBOSS3": 10,
                                            "MAPBOSS2": 12, "MAP006": 13, "MAPBOSS4": 14, "MAP007": 15, "MAPOCK": 16]
    private static var player: AVAudioPlayer?
    private static var current = 0
    private static var sessionReady = false

    static func available(_ track: Int) -> Bool { Library.audioURL(String(format: "BGM/t%02d.m4a", track)) != nil }

    static func play(_ track: Int, loop: Bool = true) {
        guard enabled else { return }
        if loop, current == track, player?.isPlaying == true { return }
        if !sessionReady {
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            sessionReady = true
        }
        player?.stop(); player = nil; current = 0
        guard let url = Library.audioURL(String(format: "BGM/t%02d.m4a", track)), let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.numberOfLoops = loop ? -1 : 0; p.volume = volume; p.prepareToPlay(); p.play()
        player = p; current = track
    }

    static func stop() { player?.stop(); player = nil; current = 0 }
}
