import AVFoundation
import Foundation

/// Fire-and-forget sound effects for the Arena (files from Resources/Audio, see the Effects tab). Players are cached per file; a finished player is rewound and reused.
enum Sfx {
    static var enabled = true
    /// v4.152: OPTION sound volume. The exe's SoundVolume (DS:0x6bac) runs
    /// 0...0xc0 in steps of 3 (optionScreen, file 0x64BD0) and POPPLE.CFG ships
    /// 0xa2 = 162, so the default here is 162/192; persisted like Library.hd.
    static var volume: Float = {
        let v = UserDefaults.standard.object(forKey: "soundVolume") as? Float
        return v ?? Float(162) / Float(192)
    }() {
        didSet { UserDefaults.standard.set(volume, forKey: "soundVolume") }
    }
    // v4.230: per-file player pool (4 voices) so a retrigger does not chop
    // the previous instance (DOS SBPLAY mixes voices), plus dedicated loop
    // players for rain/fan/fire loops and stopAll() for SBSTOP points
    // (level-up start, stage load, game over).
    private static var cache: [String: [AVAudioPlayer]] = [:]
    private static var poolNext: [String: Int] = [:]
    private static var loopCache: [String: AVAudioPlayer] = [:]
    private static var sessionReady = false

    private static func session() {
        if !sessionReady {
            // .playback plays through the hardware silent switch (volume buttons control the level); mixWithOthers keeps music apps playing
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            sessionReady = true
        }
    }

    private static func makePlayer(_ name: String) -> AVAudioPlayer? {
        guard let url = Library.audioURL(name), let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.prepareToPlay()
        return p
    }

    /// pan -1...1 (stereo position), volumeScale multiplies the OPTION volume.
    static func play(_ file: String, pan: Float = 0, volumeScale: Float = 1) {
        guard enabled else { return }
        session()
        let name = file.hasSuffix(".flac") ? file : file + ".flac"
        var pool = cache[name] ?? []
        // Prefer an idle voice; grow the pool to 4 before stealing the oldest.
        var player = pool.first(where: { !$0.isPlaying })
        if player == nil, pool.count < 4 {
            player = makePlayer(name)
            if let player { pool.append(player); cache[name] = pool }
        }
        if player == nil, !pool.isEmpty {
            let i = (poolNext[name] ?? 0) % pool.count
            poolNext[name] = i + 1
            player = pool[i]
        }
        guard let p = player else { return }
        p.numberOfLoops = 0
        p.pan = max(-1, min(1, pan))
        p.volume = volume * max(0, min(1, volumeScale))
        p.currentTime = 0; p.play()
    }

    /// Looping sample (rain 60/61, cooler fan 86, ending FIRE). Idempotent:
    /// starting an already-playing loop only refreshes pan/volume.
    static func startLoop(_ file: String, pan: Float = 0, volumeScale: Float = 1) {
        guard enabled else { return }
        session()
        let name = file.hasSuffix(".flac") ? file : file + ".flac"
        if loopCache[name] == nil { loopCache[name] = makePlayer(name) }
        guard let p = loopCache[name] else { return }
        p.numberOfLoops = -1
        p.pan = max(-1, min(1, pan))
        p.volume = volume * max(0, min(1, volumeScale))
        if !p.isPlaying { p.currentTime = 0; p.play() }
    }

    static func stopLoop(_ file: String) {
        let name = file.hasSuffix(".flac") ? file : file + ".flac"
        loopCache[name]?.stop()
    }

    static func isLooping(_ file: String) -> Bool {
        let name = file.hasSuffix(".flac") ? file : file + ".flac"
        return loopCache[name]?.isPlaying == true
    }

    /// SBSTOP: silence every effect voice and loop at once.
    static func stopAll() {
        for pool in cache.values { for p in pool { p.stop() } }
        for p in loopCache.values { p.stop() }
    }

    // MARK: - exe sound ids (v4.129, confirmed from Popple.exe)
    /// exe sound id (WavSlot index) -> da2 WAV file (without extension).
    /// How it was confirmed: `playSound(i)` (exe VA 0x7ee70) plays `WavSlot[i]`,
    /// and `main` (0x10380) + the `loadStage*` / `loadBoss*Stage` functions fill
    /// WavSlot[0x8350 + 4*i] by loading a da2 entry (e5c60/e5c90 + SB register 0x11e1f8).
    /// Every store in the exe was read, so each id below names the exact da2 entry
    /// loaded into that slot. `playSound(id:)` below is the id-based API; `play(file:)`
    /// stays for files with no exe id (e.g. the LEVELUP stand-in).
    static let byId: [Int: String] = [
        0: "JUMPS1", 1: "JUMPR1", 2: "JUMPS2", 3: "JUMPR2",
        4: "HITS", 5: "HITM", 6: "HITB", 7: "HITH", 8: "THROW1",
        // 9: never loaded (see unloadedIds) -> sample 0 fallback
        10: "POWER1", 11: "POWER2", 12: "POWERATT",
        13: "THUNDER1", 14: "THUNDER2", 15: "MINEDROP", 16: "MINEBEEP",
        17: "EXPLODE", 18: "BOMBTHR1", 19: "BOMBTHR2", 20: "BOMBBOND",
        21: "FALL1", 22: "FALL2", 23: "KEYOPEN", 24: "WARPST", 25: "WARPEND",
        26: "ROCKET",
        // 27, 28: never loaded (see unloadedIds)
        29: "DIE1P", 30: "DIE2P", 31: "FALLDIE1", 32: "FALLDIE2",
        33: "ITEMSCUP", 34: "ITEMSCDN", 35: "ITEMSELC", 36: "ITEMCHAN",
        37: "ITEMKEY", 38: "ITEMCARD", 39: "PICKITEM", 40: "PICKGEM",
        41: "ENEMYDIE", 42: "OPENMOUS",
        // 43: never loaded (see unloadedIds)
        44: "HQSWORD", 45: "HQSHIELD", 46: "ELECSM", 47: "ELECBG",
        48: "DIOD", 49: "KEYOLD",
        // 50: never loaded (see unloadedIds)
        51: "KEYCOVER", 52: "ELEFENCE", 53: "BUTTON", 54: "ELECSAW",
        55: "BREAKDN", 56: "DISKDOWN", 57: "DRUMROLL", 58: "DRUMBOUN",
        // 59: never loaded (see unloadedIds)
        60: "RAIN2", 61: "RAIN3", 62: "BANANA", 63: "ROCKHIT", 64: "ROCKBREK",
        65: "GHOST",
        // 66: stage-dependent (see byIdStage)
        67: "SNOWSTEP", 68: "SNOWMAN",
        // 69: never loaded (see unloadedIds)
        70: "TOUCHBOM", 71: "GROWBOMB", 72: "WHIP",
        73: "PIANO1", 74: "PIANO2", 75: "PIANO_DO", 76: "KEYBOARD",
        77: "B1FALL", 78: "B1BREAK",   // v4.230: slot 78 is B1BREAK (was B1FALL duplicate)
        // 79: never loaded (see unloadedIds)
        80: "MOTOR1", 81: "PROP", 82: "ROADANCE", 83: "ROAHIT",
        84: "PWBEEP", 85: "PWFAN1", 86: "PWFAN2", 87: "PWFAN3",
        88: "PWLGATH", 89: "PWLSHOOT", 90: "WATERDRO",
        91: "TELEST", 92: "TELEEND", 93: "MSSHOOT", 94: "MSBLOW",
        95: "POPSHOOT",
        // 96: never loaded (see unloadedIds)
        97: "BOSSDASH",
        // 98: stage-dependent (see byIdStage)
    ]

    /// Slots whose file depends on which stage loader ran last (two loaders
    /// write the same slot with different WAVs — confirmed by the stores):
    /// - 66 (0x42, the door sound): loadStage4 (MAP004) loads IRONDOOR.WAV,
    ///   loadStage6 (MAP006) loads SPDOOR.WAV.
    /// - 98 (0x62): loadStage3Event loads FLOOR.WAV, loadBossOckStage (MAPOCK)
    ///   loads BOSSLAGH.WAV.
    static let byIdStage: [Int: [String: String]] = [
        66: ["MAP004": "IRONDOOR", "MAP006": "SPDOOR"],
        98: ["MAPOCK": "BOSSLAGH"],
    ]

    /// Slots the exe never loads into WavSlot (no store to the slot anywhere in
    /// the exe; the slot stays 0). Playing such an id in the original reads
    /// sample-table index 0, i.e. the first sample registered by `main`
    /// (JUMPS1) — the table is zero-initialised by the SB driver init, so this
    /// fallback is what the DOS game actually plays. Only 9 and 69 are ever
    /// played (FAN A_Attack2/A_Catch play 9; Snow_Punch plays 69 every 60 ticks).
    static let unloadedIds: Set<Int> = [9, 27, 28, 43, 50, 59, 69, 79, 96]

    /// File for an exe sound id, honouring the stage-dependent slots.
    /// `stage` is the port's map name (e.g. "MAP004"); pass nil to take the
    /// default for stage-dependent slots (SPDOOR for 66, FLOOR for 98).
    /// Returns nil only for ids outside 0...98.
    static func fileFor(id: Int, stage: String? = nil) -> String? {
        guard (0...98).contains(id) else { return nil }
        if let perStage = byIdStage[id] {
            if let stage, let f = perStage[stage] { return f }
            return id == 66 ? "SPDOOR" : "FLOOR"
        }
        if let f = byId[id] { return f }
        if unloadedIds.contains(id) { return "JUMPS1" }  // sample-0 fallback, see above
        return nil
    }

    /// Play by exe sound id, e.g. `Sfx.playSound(0x18)` for the warp sound
    /// (WARPST). Silent when the id has no file (out of range) or the file is
    /// not in the bundle (Library logs the miss). Prefer this over `play(file:)`
    /// for in-arena sounds so the mapping stays in one place.
    static func playSound(_ id: Int, stage: String? = nil, pan: Float = 0, volumeScale: Float = 1) {
        guard let file = fileFor(id: id, stage: stage) else { return }
        play(file, pan: pan, volumeScale: volumeScale)
    }

    static func startLoopSound(_ id: Int, stage: String? = nil, pan: Float = 0, volumeScale: Float = 1) {
        guard let file = fileFor(id: id, stage: stage) else { return }
        startLoop(file, pan: pan, volumeScale: volumeScale)
    }

    static func stopLoopSound(_ id: Int, stage: String? = nil) {
        guard let file = fileFor(id: id, stage: stage) else { return }
        stopLoop(file)
    }
}
