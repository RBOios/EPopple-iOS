import Foundation

/// v4.132/v4.133: iOS save — auto-save slots (v4.133: two slots).
///
/// DOS reference (POPPLE01~10.SAV, 434-byte SAVEDATA, 10 slots; see ARENA.md v4.132):
/// the exe stores two 20-byte player records (CPU +0x04, FAN +0x18: level index,
/// +0x36 field, gems, stage code at +0x14/+0x28), 6 key kinds (0x20-0x25), items,
/// and ~300 bytes of stage/event progress flags (7 x 40-byte arrays). `setLoadData`
/// restores level/gems/keys/items only — HP, position, lives and score are NOT
/// restored (the stage loader spawns the player fresh). The iOS save keeps the same
/// restore semantics (stage entry = fresh spawn, full HP) but stores the port's own
/// run state as versioned JSON instead of the 434-byte DOS layout: the port has no
/// DOS save-zone UI; of the 300-byte progress blob (v4.166 decode: warp-active
/// bytes + Stage1..7SAVE event-flag arrays) it persists the equivalents it tracks
/// (warpActive, specialRoomDone, snowBomb1/2Done, pickedKeyDisks).
///
/// Storage is JSON files in Documents (not UserDefaults): a structured game state,
/// not a setting; files sit next to launch.log for inspection, are versioned via
/// `schemaVersion`, and can be deleted from the Files app if they ever corrupt.
///
/// Slot rules (v4.133, user decision 2026-12-10 — no confirm dialog):
/// - Two slots, one JSON file each: EPoppleSave1.json / EPoppleSave2.json.
/// - Auto-save always writes to the current run's slot (ArenaScene.activeSlot).
/// - A new game uses a free slot; when both are full it overwrites the oldest
///   save (by savedAt). The title says so when both slots are full.
/// - CONTINUE lists every saved slot (character/Lv/stage/lives); one save means
///   one CONTINUE button, two saves mean two (CONTINUE 1 / CONTINUE 2).
/// - Migration: a v4.132 single-slot file (EPoppleSave.json) is moved to slot 1
///   (slot 2 if slot 1 is already occupied, discarded if both are full), so an
///   existing continue is never lost by the upgrade. The legacy file is deleted
///   after the move. Migration runs once, on the first loadAll().
struct SaveData: Codable, Equatable {
    var schemaVersion: Int = 1
    var savedAt: Date = Date()
    /// Which slot this run lives in (1 or 2). Defaults to 1 so v4.132 files
    /// (which have no slot field) still decode; the filename is authoritative —
    /// load(slot:) overwrites this with the slot it read from.
    var slot: Int = 1
    var character: String       // "CPU" / "FAN"
    var level: String           // "1".."5" / "Sp"
    var stage: String           // "MAP000" etc.; never "" (the flat arena is not saved)
    var lives: Int              // spare lives (DOS does not store lives; port extension)
    var gems: Int
    var score: Int = 0          // v4.225: score system removed; field kept (always 0) so old saves decode and a rollback build still finds it
    var specialKey: Int
    var cards: Int
    var bombs: Int
    var mines: Int
    var rockets: Int
    var specialRoomDone: Bool   // exe DS:0x7bb1 (v4.127 H1) = Stage6SAVE+0x15, so DOS does store it (save +0x11d, v4.166)
    /// v4.139: warp destinations (1..6) whose stage the player has visited — the DOS
    /// warp screen's active flags (WarpStage +0, saved at DOS save +0x2c). Default []
    /// so v4.132–v4.138 saves still decode.
    var warpActive: [Int] = []
    /// v4.166: MAP006 SnowBomb completion — exe DS:0x7baa (SnowBomb1) /
    /// DS:0x7bad..0x7baf (SnowBomb2 stacks) are Stage6SAVE+0x0e / +0x11..+0x13,
    /// snapshotted to save +0x116 / +0x119..+0x11b by initSaveZone (file
    /// 0x10C893..0x10C981) and restored by playLoadScreen1P (file 0x68E18..).
    /// Inverted here (true = done; exe flag 1 = pending, 0 = done). Defaults
    /// false so pre-v4.166 saves still decode (their MAP006 re-walls once).
    var snowBomb1Done: Bool = false
    var snowBomb2Done: Bool = false
    /// v4.168: KeyDisk ids (55, 56, 59-65) already picked. In DOS each disk has a
    /// spawn-gate byte and (except 61) an arrow byte in its Stage*SAVE snapshot:
    /// KeyDisk::process (file 0x7AE40) clears the spawn gate on pickup, KeyProcess
    /// (file 0xC4B60) clears the arrow byte on key use, and createObjects1/2/3/7
    /// respawn disk/arrow/elevator from those bytes on stage re-entry. The port
    /// collapses pickup and key use (no A_UseKey), so one picked-id set is the
    /// equivalent: no disk respawn, quest elevator starts active, no arrow.
    /// Default [] so pre-v4.168 saves still decode.
    var pickedKeyDisks: [Int] = []
    /// v4.178: MAP007 Speaker progress — exe Stage7SAVE bytes DS:0x7bd5 (password
    /// pending), DS:0x7bc9 (auxiliary power off), DS:0x7bc6 (Piano_WAY bridge
    /// pending), inverted here (true = done). Defaults false so older saves decode.
    var speakerPasswordSolved: Bool = false
    var speakerPowerOn: Bool = false
    var speakerBridgeDone: Bool = false
    /// v4.188: MAP003 cutscene chain (exe DS:0x7b2c/0x7b2d/0x7b2f/0x7b30):
    /// 0 Event3_1 pending, 1 Event3_2, 2 disk 62/door, 3 Event3_3, 4 disk 63.
    /// Default 0 so older saves decode (picked disks raise it on restore).
    var map003EventStage: Int = 0
    /// v4.190: MAP002 electric-wall arena cleared — exe DS:0x7b18
    /// (Stage2SAVE+0x28, snapshotted to save +0x86), inverted here (true =
    /// done; exe flag 1 = pending, 0 = done, cleared by Control2Stage2
    /// state 7, file 0xB8C13). Default false so older saves decode.
    var map002ArenaDone: Bool = false
    /// v4.191: MAP004 HighQuality/statue event (Control8Stage4/Control9Stage4):
    /// 0 = dialog pending (exe DS:0x7b58 = Stage4SAVE+0x0c), 1 = statue fight
    /// pending (DS:0x7b59 = Stage4SAVE+0x0d), 2 = both clear (plain spawns).
    /// Default 0 so older saves decode (the event replays once).
    var map004HQStage: Int = 0
    /// v4.193: MAP000 ControlEvent3 (Condens guards): 0 = dialog pending
    /// (exe DS:0x7ae0/0x7ae1 = Stage1SAVE+0x1c/+0x1d, both 1), 1 = dialog
    /// done, fight pending (DS:0x7ae1 cleared, file 0xB5A99), 2 = both clear
    /// (DS:0x7ae0 cleared, file 0xB5AEA; plain ControlCondens pair).
    /// Default 0 so older saves decode (the event replays once).
    var map000Event3Stage: Int = 0
    /// v4.193: MAP000 ControlEvent4 (E1_MOTOR rescue dialog) done — exe
    /// DS:0x7ad9 (Stage1SAVE+0x15, cleared file 0xB67EF), inverted here.
    /// map000CondenserDone = DS:0x7ad8 (Stage1SAVE+0x14) cleared by the
    /// ExpCondenser explosion (file 0x5D47D). Defaults false so older saves
    /// decode (the event replays once).
    var map000Event4Done: Bool = false
    var map000CondenserDone: Bool = false
    /// v4.194: MAP002 LittleKid chain (ControlStage2Event1): 0 = dialog
    /// pending (exe DS:0x7aff = Stage2SAVE+0x0f), 1 = dialog done, key
    /// available (DS:0x7aff clear; the exe then needs the Event2 item-use
    /// handover, DS:0x7b00 = +0x10, which the port collapses), 2 = key
    /// picked (DS:0x7b01 = +0x11 cleared by the SpecialKey flagPtr).
    /// map002PlatDone = Event4 ExpCondenser exploded (DS:0x7b03 =
    /// Stage2SAVE+0x13 cleared), so the platform stays sunk. Defaults
    /// 0/false so older saves decode (both events replay once).
    var map002KidStage: Int = 0
    var map002PlatDone: Bool = false
    /// v4.195: MAP004 Control3 TelephoneCard chain: 0 = release pending
    /// (exe DS:0x7b4d = Stage4SAVE+0x01, cleared file 0xEC799 when the
    /// player crosses x > 1240), 1 = card out (DS:0x7b4e = +0x02), 2 =
    /// picked (flagPtr cleared). map004PuzzleDone = Control5 letter
    /// puzzle complete (DS:0x7b51 = Stage4SAVE+0x05 cleared, file
    /// 0xED2F0; the SunkBlock pair then exists). Defaults 0/false so
    /// older saves decode (card/puzzle replay once; a card already
    /// picked pre-v4.195 can be picked one duplicate time).
    var map004CardStage: Int = 0
    var map004PuzzleDone: Bool = false
    /// v4.196: MAP001 OldMan/Jail chain (ControlEvent2): 0 = KeyOldman item
    /// out, old man jailed (exe DS:0x7ace = Stage1SAVE+0x0a and DS:0x7ad2 =
    /// +0x0e both 1), 1 = key picked (DS:0x7ace cleared by the KeyOldman
    /// pickup, file 0x7B66A; the exe then needs the A_UseKey item use,
    /// KeyProcess type 0x3a file 0xC4CAE sets DS:0x7ad2 = 2, which the port
    /// collapses into the cutscene-zone trigger), 2 = rescue dialog done,
    /// SpecialKey available (DS:0x7ad2 cleared file 0xB509E, DS:0x7ad3 =
    /// +0x0f still 1), 3 = SpecialKey picked (flagPtr DS:0x7ad3 cleared).
    /// Default 0 so older saves decode (the chain replays once; a SpecialKey
    /// already picked pre-v4.196 can be picked one duplicate time).
    var map001OldStage: Int = 0
    /// v4.283: jail Tracer gem dropped — exe DS:0x7aca (Stage1SAVE+6), inverted. Default false so older saves decode.
    var jailGemDone: Bool = false
    /// v4.197: MAP006 Stage6Control flags (Stage6SAVE base DS:0x7b9c, inverted
    /// here, true = done): map006PunchDone = DS:0x7ba2 (+0x06, cleared by the
    /// first Stage6Control1 ledge drop), map006BonusDone = DS:0x7bac (+0x10,
    /// Stage6Control5 ItemBonus flagPtr), map006Rock280Done / map006Rock264Done
    /// = DS:0x7b9f / DS:0x7ba0 (+0x03/+0x04, the gate BigRocks at (280,1688) /
    /// (264,1712) whose breaking starts the snowfall via Stage6Control6).
    /// Defaults false so older saves decode (the controls replay once; a bonus
    /// already picked pre-v4.197 can be picked one duplicate time).
    var map006PunchDone: Bool = false
    var map006BonusDone: Bool = false
    var map006Rock280Done: Bool = false
    var map006Rock264Done: Bool = false
    /// v4.198: remaining ExpCondensers exploded, by port id (0 = MAP000
    /// (2735,928) DS:0x7adf, 1 = MAP002 (343,1328) DS:0x7af1, 2 = MAP002
    /// (423,1328) DS:0x7af2, 3 = MAP002 (1190,1248) DS:0x7b02; inverted,
    /// true = done). Default [] so older saves decode (they replay once).
    var extraCondensersDone: [Int] = []
    /// v4.200: MAP004 Control10Stage4 statue exploded — exe DS:0x7b4f
    /// (Stage4SAVE+0x03, cleared file 0xEFE57), inverted here. Default
    /// false so older saves decode (the statue replays once).
    var map004Statue10Done: Bool = false
    /// v4.206: inactive character's level/gems for Android-style swap
    /// (per-character level/popple count in Android MainStatus; HP/items
    /// shared). Defaults Lv1/0 so older saves decode (the other character
    /// starts fresh, exactly like a first swap).
    var otherLevel: String = "1"
    var otherGems: Int = 0
    /// v4.239: separate HP per character (TagTeam). -1 = pre-v4.239
    /// save (full-HP CONTINUE for both, the old behaviour).
    var hp: Int = -1
    var otherHP: Int = -1
    /// v4.225: boss-completion flags for the conditional MAP002/MAP003 gates
    /// — exe pending bytes DS:0x7b19 (Boss1), DS:0x7b2b (Boss2), DS:0x7b2a
    /// (Boss3), inverted here (true = done). map004KeyDone = the MAP004
    /// BigRock SpecialKey has been taken (no respawn/re-grant). Defaults
    /// false so older saves decode (their boss gates simply re-arm; no
    /// soft-lock — Boss1/Boss3/Boss2 can be fought again on the way).
    var boss1Done: Bool = false
    var boss2Done: Bool = false
    var boss3Done: Bool = false
    var map004KeyDone: Bool = false
    /// v4.226: timed-consumable inventory counts (PowerGlove / SpeedGlove /
    /// Roller / JumpShoes; rockets already above). Active timers are not
    /// saved — a continue starts with no timer running, like HP/position.
    /// Defaults 0 so older saves decode (their permanent glove/speedMul
    /// state is simply gone).
    var powerGloves: Int = 0
    var speedGloves: Int = 0
    var rollers: Int = 0
    var jumpShoes: Int = 0
    /// v4.228: one-time stage items already taken, "STAGE:Cls:x,y" (map coords).
    /// DOS flag-gates most stage items in the Stage*SAVE blob; re-entry farming
    /// of consumables is removed. Default [] so older saves decode (their items
    /// are available one more time).
    var pickedItems: [String] = []
    /// v4.263: MAP004 small Rock flag (0 intact / 1 cracked / 2 broken,
    /// DOS flag byte 1/2/0) and MAP003 ExpIronPost broken flag.
    var map004SmallRockStage: Int = 0
    var map003IronPostDone: Bool = false
    /// Short stage label for the title screen ("Stage 6" etc.); falls back to the raw code.
    var stageLabel: String {
        switch stage {
        case "MAP000": return "Stage 0"
        case "MAP001": return "Stage 1"
        case "MAP002": return "Stage 2"
        case "MAP003": return "Stage 3"
        case "MAP004": return "Stage 4"
        case "MAP006": return "Stage 6"
        case "MAP007": return "Stage 7"
        case "MAPSPCL": return "Special Room"
        case "MAPBOSS1": return "Boss 1 (HDD)"
        case "MAPBOSS2": return "Boss 2 (Motor)"
        case "MAPBOSS3": return "Boss 3 (Roach run)"
        case "MAPBOSS4": return "Boss 4 (Megatron)"
        case "MAPOCK": return "Final: Ock"
        default: return stage
        }
    }
}

/// v4.225: tolerant decoding. Swift's synthesised Decodable ignores property
/// default values (a missing key throws), so every field added after v4.132
/// would have made older saves fail to decode despite the defaults above.
/// This decoder treats every missing key as its default; unknown keys (e.g.
/// a future field read by this build) are ignored as usual. Encoding stays
/// synthesised and writes every field. The memberwise initializer is kept
/// because this lives in an extension.
extension SaveData {
    // Internal (not private): the synthesised encode(to:) in the main declaration must see it.
    enum CodingKeys: String, CodingKey {
        case schemaVersion, savedAt, slot, character, level, stage, lives, gems, score, specialKey, cards, bombs, mines, rockets, specialRoomDone, warpActive, snowBomb1Done, snowBomb2Done, pickedKeyDisks, speakerPasswordSolved, speakerPowerOn, speakerBridgeDone, map003EventStage, map002ArenaDone, map004HQStage, map000Event3Stage, map000Event4Done, map000CondenserDone, map002KidStage, map002PlatDone, map004CardStage, map004PuzzleDone, map001OldStage, map006PunchDone, map006BonusDone, map006Rock280Done, map006Rock264Done, extraCondensersDone, map004Statue10Done, otherLevel, otherGems, hp, otherHP, boss1Done, boss2Done, boss3Done, map004KeyDone, powerGloves, speedGloves, rollers, jumpShoes, pickedItems, map004SmallRockStage, map003IronPostDone
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date()
        slot = try c.decodeIfPresent(Int.self, forKey: .slot) ?? 1
        character = try c.decodeIfPresent(String.self, forKey: .character) ?? "CPU"
        level = try c.decodeIfPresent(String.self, forKey: .level) ?? "1"
        stage = try c.decodeIfPresent(String.self, forKey: .stage) ?? ""
        lives = try c.decodeIfPresent(Int.self, forKey: .lives) ?? 2
        gems = try c.decodeIfPresent(Int.self, forKey: .gems) ?? 0
        score = try c.decodeIfPresent(Int.self, forKey: .score) ?? 0
        specialKey = try c.decodeIfPresent(Int.self, forKey: .specialKey) ?? 0
        cards = try c.decodeIfPresent(Int.self, forKey: .cards) ?? 0
        bombs = try c.decodeIfPresent(Int.self, forKey: .bombs) ?? 0
        mines = try c.decodeIfPresent(Int.self, forKey: .mines) ?? 0
        rockets = try c.decodeIfPresent(Int.self, forKey: .rockets) ?? 0
        specialRoomDone = try c.decodeIfPresent(Bool.self, forKey: .specialRoomDone) ?? false
        warpActive = try c.decodeIfPresent([Int].self, forKey: .warpActive) ?? []
        snowBomb1Done = try c.decodeIfPresent(Bool.self, forKey: .snowBomb1Done) ?? false
        snowBomb2Done = try c.decodeIfPresent(Bool.self, forKey: .snowBomb2Done) ?? false
        pickedKeyDisks = try c.decodeIfPresent([Int].self, forKey: .pickedKeyDisks) ?? []
        speakerPasswordSolved = try c.decodeIfPresent(Bool.self, forKey: .speakerPasswordSolved) ?? false
        speakerPowerOn = try c.decodeIfPresent(Bool.self, forKey: .speakerPowerOn) ?? false
        speakerBridgeDone = try c.decodeIfPresent(Bool.self, forKey: .speakerBridgeDone) ?? false
        map003EventStage = try c.decodeIfPresent(Int.self, forKey: .map003EventStage) ?? 0
        map002ArenaDone = try c.decodeIfPresent(Bool.self, forKey: .map002ArenaDone) ?? false
        map004HQStage = try c.decodeIfPresent(Int.self, forKey: .map004HQStage) ?? 0
        map000Event3Stage = try c.decodeIfPresent(Int.self, forKey: .map000Event3Stage) ?? 0
        map000Event4Done = try c.decodeIfPresent(Bool.self, forKey: .map000Event4Done) ?? false
        map000CondenserDone = try c.decodeIfPresent(Bool.self, forKey: .map000CondenserDone) ?? false
        map002KidStage = try c.decodeIfPresent(Int.self, forKey: .map002KidStage) ?? 0
        map002PlatDone = try c.decodeIfPresent(Bool.self, forKey: .map002PlatDone) ?? false
        map004CardStage = try c.decodeIfPresent(Int.self, forKey: .map004CardStage) ?? 0
        map004PuzzleDone = try c.decodeIfPresent(Bool.self, forKey: .map004PuzzleDone) ?? false
        map001OldStage = try c.decodeIfPresent(Int.self, forKey: .map001OldStage) ?? 0
        map006PunchDone = try c.decodeIfPresent(Bool.self, forKey: .map006PunchDone) ?? false
        map006BonusDone = try c.decodeIfPresent(Bool.self, forKey: .map006BonusDone) ?? false
        map006Rock280Done = try c.decodeIfPresent(Bool.self, forKey: .map006Rock280Done) ?? false
        map006Rock264Done = try c.decodeIfPresent(Bool.self, forKey: .map006Rock264Done) ?? false
        extraCondensersDone = try c.decodeIfPresent([Int].self, forKey: .extraCondensersDone) ?? []
        map004Statue10Done = try c.decodeIfPresent(Bool.self, forKey: .map004Statue10Done) ?? false
        otherLevel = try c.decodeIfPresent(String.self, forKey: .otherLevel) ?? "1"
        otherGems = try c.decodeIfPresent(Int.self, forKey: .otherGems) ?? 0
        hp = try c.decodeIfPresent(Int.self, forKey: .hp) ?? -1
        otherHP = try c.decodeIfPresent(Int.self, forKey: .otherHP) ?? -1
        boss1Done = try c.decodeIfPresent(Bool.self, forKey: .boss1Done) ?? false
        boss2Done = try c.decodeIfPresent(Bool.self, forKey: .boss2Done) ?? false
        boss3Done = try c.decodeIfPresent(Bool.self, forKey: .boss3Done) ?? false
        map004KeyDone = try c.decodeIfPresent(Bool.self, forKey: .map004KeyDone) ?? false
        powerGloves = try c.decodeIfPresent(Int.self, forKey: .powerGloves) ?? 0
        speedGloves = try c.decodeIfPresent(Int.self, forKey: .speedGloves) ?? 0
        rollers = try c.decodeIfPresent(Int.self, forKey: .rollers) ?? 0
        jumpShoes = try c.decodeIfPresent(Int.self, forKey: .jumpShoes) ?? 0
        pickedItems = try c.decodeIfPresent([String].self, forKey: .pickedItems) ?? []
        map004SmallRockStage = try c.decodeIfPresent(Int.self, forKey: .map004SmallRockStage) ?? 0
        map003IronPostDone = try c.decodeIfPresent(Bool.self, forKey: .map003IronPostDone) ?? false
    }
}

enum SaveStore {
    static let slotCount = 2
    static let legacyFileName = "EPoppleSave.json"   // v4.132 single slot; migrated to slot 1 on first loadAll()
    static func fileName(slot: Int) -> String { "EPoppleSave\(slot).json" }
    private static func url(slot: Int) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(fileName(slot: slot))
    }
    private static func legacyURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(legacyFileName)
    }
    /// The saved run in one slot, or nil when there is no save or it fails to decode
    /// (a corrupt save is ignored, never crashes the title).
    static func load(slot: Int) -> SaveData? {
        guard (1...slotCount).contains(slot), let url = url(slot: slot),
              let data = try? Data(contentsOf: url) else { return nil }
        guard var s = try? JSONDecoder().decode(SaveData.self, from: data), s.schemaVersion == 1, !s.stage.isEmpty else {
            GameLog.log("SAVE load ignored slot=\(slot) (bad version/empty stage)")
            return nil
        }
        s.slot = slot   // the filename is authoritative, not the stored field
        return s
    }
    /// All saved runs, slot order (1 then 2). Runs the legacy migration first.
    static func loadAll() -> [SaveData] {
        migrateLegacyIfNeeded()
        return (1...slotCount).compactMap { load(slot: $0) }
    }
    static func save(_ s: SaveData, slot: Int) {
        guard (1...slotCount).contains(slot), let url = url(slot: slot) else { return }
        var s = s
        s.slot = slot
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? data.write(to: url, options: .atomic)
    }
    static func clear(slot: Int) {
        guard (1...slotCount).contains(slot), let url = url(slot: slot) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    /// Slot for a new game: the first free slot, or the oldest save's slot when
    /// both are full (the title warns about the overwrite in that case).
    static func slotForNewGame() -> Int {
        let saves = loadAll()
        for slot in 1...slotCount where !saves.contains(where: { $0.slot == slot }) { return slot }
        return saves.min(by: { $0.savedAt < $1.savedAt })?.slot ?? 1
    }
    /// v4.132 -> v4.133 migration (once): move the old single-slot file into the
    /// first free slot (slot 1, else slot 2); if both slots are already full the
    /// legacy save is discarded. The legacy file is deleted afterwards either way.
    static func migrateLegacyIfNeeded() {
        guard let legacy = legacyURL(), FileManager.default.fileExists(atPath: legacy.path),
              let data = try? Data(contentsOf: legacy),
              let s = try? JSONDecoder().decode(SaveData.self, from: data),
              s.schemaVersion == 1, !s.stage.isEmpty else {
            // No legacy file, or it is unreadable: drop it so it never blocks a future load.
            if let legacy = legacyURL() { try? FileManager.default.removeItem(at: legacy) }
            return
        }
        let occupied = Set((1...slotCount).compactMap { load(slot: $0)?.slot })
        if let free = (1...slotCount).first(where: { !occupied.contains($0) }) {
            save(s, slot: free)
            GameLog.log("SAVE migrate legacy -> slot \(free) char=\(s.character) stage=\(s.stage)")
        } else {
            GameLog.log("SAVE migrate legacy discarded (both slots full)")
        }
        try? FileManager.default.removeItem(at: legacy)
    }
}
