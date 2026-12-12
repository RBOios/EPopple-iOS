import SpriteKit
import UIKit

/// Draws one frame (a list of sprite parts) of a sprite set and exposes the engine's attack hit point.
final class ActorNode: SKNode {
    let setName: String
    private let data: FrameSetJSON?
    private var cache: [Int: (SKTexture, CGSize)] = [:]
    /// v4.201: pooled part sprites. show() used to removeAllChildren() and allocate a
    /// fresh SKSpriteNode per part on every frame change (the hottest node churn in
    /// the game: player + every enemy, several parts each, up to 30x/s). The pool
    /// keeps the largest part count seen; surplus parts are hidden, not removed.
    /// Reused parts get texture/size/position/zPosition rewritten and the flash/dim
    /// colour blend reset, which is exactly the state a fresh node started in
    /// (anchorPoint is set once at creation and never changes).
    private var partNodes: [SKSpriteNode] = []
    private func partNode(_ i: Int) -> SKSpriteNode {
        while partNodes.count <= i {
            let n = SKSpriteNode()
            n.anchorPoint = CGPoint(x: 0, y: 1)
            partNodes.append(n); addChild(n)
        }
        return partNodes[i]
    }
    private func hideParts(from start: Int) { var i = start
        while i < partNodes.count { partNodes[i].isHidden = true; i += 1 }
    }
    private(set) var frameIndex = -1
    var facingLeft = false { didSet { xScale = facingLeft ? -1 : 1 } }

    // v4.216: part-offset interpolation (attack/walk limb smoothness at
    // display rate; logic/frame timing stays 30Hz ticks). Frame part slots
    // are DRAW ORDER, not body-part identity — slots reorder between frames
    // (verified in CPULV1X walk 62->63), so parts are matched across frames
    // by sprite index + proximity, never by slot. Unmatched parts (new
    // part, >40px jump, count mismatch) snap. Textures swap at the tick
    // boundary in show(); only offsets lerp, no crossfade ghosting.
    // Enabled by the scene for player/enemy nodes only; scenery/item/
    // dialogue ActorNodes keep exact v4.215 behaviour.
    var partInterpEnabled = false
    private var shownPartIdx: [Int] = []
    private var shownPartPos: [CGPoint] = []
    private var prevPartIdx: [Int] = []
    private var prevPartPos: [CGPoint] = []
    private var partMatch: [Int] = []   // per shown part: prev index, -1 = snap
    private var matchUsed: [Bool] = []
    private static let partSnapDist2: CGFloat = 40 * 40
    private static let partIdxMismatchPenalty: CGFloat = 12 * 12

    /// Record the just-shown frame and match its parts to the previous
    /// tick's frame. Called at the end of show()/showSprite().
    private func recordShownParts() {
        guard partInterpEnabled else { return }
        partMatch.removeAll(keepingCapacity: true)
        while matchUsed.count < prevPartPos.count { matchUsed.append(false) }
        for j in prevPartPos.indices { matchUsed[j] = false }
        for i in shownPartPos.indices {
            var best = -1
            var bestCost = CGFloat.greatestFiniteMagnitude
            for j in prevPartPos.indices where !matchUsed[j] {
                let dx = shownPartPos[i].x - prevPartPos[j].x
                let dy = shownPartPos[i].y - prevPartPos[j].y
                let d2 = dx * dx + dy * dy
                guard d2 <= Self.partSnapDist2 else { continue }
                let cost = d2 + (shownPartIdx[i] == prevPartIdx[j] ? 0 : Self.partIdxMismatchPenalty)
                if cost < bestCost { bestCost = cost; best = j }
            }
            partMatch.append(best)
            if best >= 0 { matchUsed[best] = true }
        }
    }

    /// Before a logic tick: undo lerped part positions and roll the shown
    /// frame into prev, so show() during the tick matches against it.
    func partInterpBeginTick() {
        guard partInterpEnabled else { return }
        for i in shownPartPos.indices where i < partNodes.count { partNodes[i].position = shownPartPos[i] }
        prevPartIdx.removeAll(keepingCapacity: true); prevPartIdx.append(contentsOf: shownPartIdx)
        prevPartPos.removeAll(keepingCapacity: true); prevPartPos.append(contentsOf: shownPartPos)
        partMatch.removeAll(keepingCapacity: true)
        for i in shownPartPos.indices { partMatch.append(i) }
    }

    /// Teleport/stage-load/swap snap: no part sliding this tick.
    func partInterpSnap() {
        guard partInterpEnabled else { return }
        prevPartIdx.removeAll(keepingCapacity: true); prevPartIdx.append(contentsOf: shownPartIdx)
        prevPartPos.removeAll(keepingCapacity: true); prevPartPos.append(contentsOf: shownPartPos)
        partMatch.removeAll(keepingCapacity: true)
        for i in shownPartPos.indices { partMatch.append(i) }
        for i in shownPartPos.indices where i < partNodes.count { partNodes[i].position = shownPartPos[i] }
    }

    /// Stage load: forget the previous frame entirely so the first show()
    /// on the new stage cannot match against the old stage's pose.
    func partInterpClear() {
        guard partInterpEnabled else { return }
        prevPartIdx.removeAll(keepingCapacity: true)
        prevPartPos.removeAll(keepingCapacity: true)
        partMatch.removeAll(keepingCapacity: true)
        for _ in shownPartPos.indices { partMatch.append(-1) }
    }

    /// Place matched parts between prev and shown offsets (same alpha as
    /// the v4.215 node-position interpolation).
    func applyPartInterp(_ alpha: CGFloat) {
        guard partInterpEnabled else { return }
        for i in shownPartPos.indices where i < partNodes.count {
            let c = shownPartPos[i]
            let m = i < partMatch.count ? partMatch[i] : -1
            guard alpha < 1, m >= 0, m < prevPartPos.count else { partNodes[i].position = c; continue }
            let p = prevPartPos[m]
            if p.x == c.x && p.y == c.y { partNodes[i].position = c; continue }
            partNodes[i].position = CGPoint(x: p.x + (c.x - p.x) * alpha, y: p.y + (c.y - p.y) * alpha)
        }
    }

    init(set: String) {
        setName = set
        data = Library.frameSet(set)
        super.init()
    }
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    func show(_ f: Int) {
        guard let d = data, f >= 0, f < d.frames.count, f != frameIndex else { return }
        frameIndex = f
        let p = d.frames[f].p
        if partInterpEnabled {
            shownPartIdx.removeAll(keepingCapacity: true)
            shownPartPos.removeAll(keepingCapacity: true)
        }
        var shown = 0
        for i in 0..<(p.count / 3) {
            let idx = p[i * 3]
            var entry = cache[idx]
            if entry == nil, let t = Library.partTexture(set: setName, index: idx) { cache[idx] = t; entry = t }
            guard let e = entry else { continue }
            let n = partNode(shown)
            n.texture = e.0; n.size = e.1
            n.position = CGPoint(x: p[i * 3 + 1], y: -p[i * 3 + 2])
            n.zPosition = CGFloat(i)
            n.colorBlendFactor = 0; n.isHidden = false
            if partInterpEnabled { shownPartIdx.append(idx); shownPartPos.append(n.position) }
            shown += 1
        }
        hideParts(from: shown)
        recordShownParts()
    }

    /// v4.175: draw one PSP sprite directly (exe putSprite slot/frame), top-left at the node origin.
    /// Used for B3BACK, whose cooler/laser indices are sprite numbers, not NFS frames.
    func showSprite(_ idx: Int) {
        guard idx != frameIndex else { return }
        frameIndex = idx
        var entry = cache[idx]
        if entry == nil, let t = Library.partTexture(set: setName, index: idx) { cache[idx] = t; entry = t }
        guard let e = entry else {
            hideParts(from: 0)
            if partInterpEnabled {
                shownPartIdx.removeAll(keepingCapacity: true)
                shownPartPos.removeAll(keepingCapacity: true)
                recordShownParts()
            }
            return
        }
        let n = partNode(0)
        n.texture = e.0; n.size = e.1; n.position = .zero; n.zPosition = 0
        n.colorBlendFactor = 0; n.isHidden = false
        hideParts(from: 1)
        if partInterpEnabled {
            shownPartIdx.removeAll(keepingCapacity: true); shownPartIdx.append(idx)
            shownPartPos.removeAll(keepingCapacity: true); shownPartPos.append(.zero)
            recordShownParts()
        }
    }

    /// Hit point = (x,y) of the LAST part of the current frame (docs/HITBOX.md), in actor space with the flip applied.
    func hitPoint() -> CGPoint? {
        guard let d = data, frameIndex >= 0, frameIndex < d.frames.count else { return nil }
        let p = d.frames[frameIndex].p
        guard p.count >= 3 else { return nil }
        let x = CGFloat(p[p.count - 2]), y = CGFloat(p[p.count - 1])
        return CGPoint(x: facingLeft ? -x : x, y: -y)
    }

    /// v4.227: frame-record x velocity (byte +5 = JSON e[2], signed px/tick,
    /// docs/ENEMIES.md) for the given frame of this set; 0 when absent.
    func frameVelX(_ f: Int) -> Int {
        guard let d = data, f >= 0, f < d.frames.count, let e = d.frames[f].e, e.count > 2 else { return 0 }
        return e[2] > 127 ? e[2] - 256 : e[2]
    }

    func flash() {
        for case let s as SKSpriteNode in children { s.color = .red; s.colorBlendFactor = 0.7 }
        run(SKAction.sequence([SKAction.wait(forDuration: 0.12), SKAction.run { [weak self] in
            for case let s as SKSpriteNode in self?.children ?? [] { s.colorBlendFactor = 0 }
        }]), withKey: "flash")
    }

    /// Darken all sprite parts with a black color blend (v4.148: the special-room palette dim).
    /// Re-apply after show(), which rebuilds the children.
    func dim(_ v: CGFloat) {
        for case let s as SKSpriteNode in children { s.color = .black; s.colorBlendFactor = v }
    }
}

struct ArenaConfig: Codable {
    struct Attack: Codable { let base: Int; let table: String; let maxOff: Int; let cap: Int? }
    struct Char: Codable {
        let set: String; let idle: Int; let walkBase: Int; let walkMod: Int
        let hurtBase: Int; let deadFrame: Int; let attacks: [Attack]
    }
    struct EnemyKind: Codable {
        let set: String; let walkBase: Int; let walkMod: Int; let still: Bool?
        let hp: [Int]; let contact: [Int]; let guess: [String]
    }
    let chars: [String: Char]
    var enemies: [String: EnemyKind]   // v4.198: var so Bolt1/SummonBolt can be injected (absent from _arena.json)
}

/// v4.206: snapshot the SwiftUI overlay needs (swap button + item button).
struct ArenaControlState: Equatable {
    var character = "CPU"
    var level = "1"   // v4.207: attack/jump button sprites use the current form's set
    var otherLevel = "1"   // v4.209: swap button sprite uses the inactive character's stored form
    var partnerDown = false   // v4.240: inactive character down -> manual tag blocked, swap button dimmed/off
    var bombs = 0, mines = 0, rockets = 0, cards = 0
    // v4.226: timed consumables (inventory count + active timer seconds)
    var powerGloves = 0, speedGloves = 0, rollers = 0, jumpShoes = 0
    var powerGloveTimerSec = 0, speedGloveTimerSec = 0, rollerTimerSec = 0, rocketTimerSec = 0, jumpShoesTimerSec = 0   // seconds left (ceil), so publish-on-change fires 1/s not 60/s (v4.233)
    var selectedItem = 0   // 0 bomb, 1 mine, 2 rocket, 3 card, 4 power glove, 5 speed glove, 6 roller, 7 jump shoes
}

final class ArenaScene: SKScene {
    // ---- tuning ----
    // v4.233: user-directed 60 ticks/sec (DOS logic was 30Hz). Per-tick
    // constants are unchanged, so movement/animation/gameplay timers all
    // run at twice the real-time speed — a deliberate deviation from the
    // original timing at the user's request (the game felt slow). Input
    // windows and presentation sequences below are scaled x2 / half-rate
    // so their real-time feel is preserved; see ARENA.md v4.233.
    private let tickRate = 60.0
    private let floorMin: CGFloat = 50, floorMax: CGFloat = 190

    // ---- public controls ----
    /// v4.217: touch joystick and physical gamepad feed separate vectors
    /// and `move` is their clamped sum (OR semantics): releasing one
    /// source never clears a direction the other is still holding, and
    /// opposite directions cancel. All gameplay/dialogue/warp code keeps
    /// reading the single combined `move` exactly as before.
    var touchMove = CGVector(dx: 0, dy: 0)
    var controllerMove = CGVector(dx: 0, dy: 0)
    var move: CGVector {
        var v = CGVector(dx: touchMove.dx + controllerMove.dx,
                         dy: touchMove.dy + controllerMove.dy)
        let magnitude = hypot(v.dx, v.dy)
        if magnitude > 1 { v.dx /= magnitude; v.dy /= magnitude }
        return v
    }
    /// v4.217: set by ArenaView when a touch merely reveals the hidden
    /// virtual pad, so that same touch cannot also tap a warp marker.
    var warpTapSuppressedUntil = Date.distantPast
    var level = "1" { didSet { if oldValue != level { rebuildPlayer() } } }
    var showDebug = false { didSet { debugLayer.isHidden = !showDebug } }
    /// "CPU" or "FAN"; changing it rebuilds the player and restarts, except
    /// during an in-place v4.206 character swap (swapPressed sets the flag).
    var character = "CPU" { didSet { if oldValue != character { rebuildPlayer(); if !swappingCharacter { reset() } } } }
    private var swappingCharacter = false
    /// v4.206 Android-style swap: each character keeps its own level/gems
    /// (Android MainStatus _player1/2Level + _player1/2PoppleCount); HP,
    /// lives and item counts are shared (_playerHealth, _item*Count).
    private var otherLevel = "1", otherGems = 0
    // v4.239: TagTeam-style separate HP (Mega Man X8 16-bit TagTeam
    // Mod): each character has its own current/max HP; the inactive
    // partner's HP is stored here, the active one's in pHP/maxHP.
    // partnerDown = inactive HP reached 0 (forced tag already happened);
    // reviveCharge counts enemy hits/kills toward the mod's revive
    // (CharSwitchRevive: 36 charges, min 0.2 s apart -> revive at 2 HP).
    private var otherHP = 56
    private var otherHeat = 0, otherHeatPending = 0
    private var otherHeatCool = 0   // v4.252: inactive cooling counter (ticks)
    private var partnerDown = false
    private var reviveCharge = 0, reviveLastChargeTick = -100
    private var tagCooldown = 0          // mod switch_cooldown_duration 0.3 s
    private var tagT = -1                // >=0: tag warp presentation running (v4.243: world keeps running, player locked + invulnerable)
    private var tagForced = false        // forced tag after death -> 0.75 s invulnerability (mod switch_invulnerability_duration)
    private var tagAlpha: CGFloat = 1    // v4.247: incoming character materialize alpha (0 until beam lands)
    private var tagGhost: ActorNode?     // outgoing character beam-out node
    private var tagBeam: SKSpriteNode?   // beam column effect
    static func maxHPForLevel(_ lv: String) -> Int { ["1": 56, "2": 76, "3": 108, "4": 164, "5": 216, "Sp": 216][lv] ?? 56 }
    private var otherMaxHP: Int { Self.maxHPForLevel(otherLevel) }
    private var otherCharacter: String { character == "FAN" ? "CPU" : "FAN" }
    private(set) var selectedItem = 0
    var onControlState: ((ArenaControlState) -> Void)?
    private var lastControlState: ArenaControlState?
    func publishControlState(force: Bool = false) {
        let st = ArenaControlState(character: character, level: level, otherLevel: otherLevel, partnerDown: partnerDown, bombs: bombs, mines: mines, rockets: rockets, cards: cards, powerGloves: powerGloves, speedGloves: speedGloves, rollers: rollers, jumpShoes: jumpShoes, powerGloveTimerSec: (powerGloveTimer + 59) / 60, speedGloveTimerSec: (speedGloveTimer + 59) / 60, rollerTimerSec: (rollerTimer + 59) / 60, rocketTimerSec: (rocketTimer + 59) / 60, jumpShoesTimerSec: (jumpShoesTimer + 59) / 60, selectedItem: selectedItem)
        if force || st != lastControlState { lastControlState = st; onControlState?(st) }
    }
    /// Stage name ("MAP001"...) whose spawn list weights the enemy mix; "" = all kinds equally.
    var stageMix = "" { didSet { if oldValue != stageMix { buildPool(); reset() } } }
    var onStatus: ((String) -> Void)?
    var onStageChange: ((String) -> Void)?

    /// v4.238: feed one cheat letter (DOS processCheatKey appends the
    /// typed letter to the 10-byte CheatBuffer and checkCheat compares
    /// the suffix against each CheatCode row). Returns the effect label
    /// when a code completes, nil otherwise. DOS has no feedback at all;
    /// the port returns a label so ArenaView can toast it.
    func cheatLetter(_ ch: Character) -> String? {
        cheatBuffer.append(ch)
        if cheatBuffer.count > 10 { cheatBuffer.removeFirst(cheatBuffer.count - 10) }
        let codes = ["EPQKQ", "EPEK", "EPWHAEJ", "EPANWJR", "EPRHDWK", "EPAHWHFL"]
        guard let idx = codes.firstIndex(where: { cheatBuffer.hasSuffix($0) }) else { return nil }
        cheatBuffer = ""
        let label = applyCheat(idx)
        GameLog.log("CHEAT \(codes[idx]) applied stage=\(stage) hp=\(pHP)/\(maxHP) lives=\(lives) bombs=\(bombs) mines=\(mines) rockets=\(rockets) power=\(powerGloves) speed=\(speedGloves) roller=\(rollers) god=\(godTimer)")
        onStatus?("CHEAT \(codes[idx])")
        publishControlState(force: true)
        return label
    }

    private func applyCheat(_ idx: Int) -> String {
        func heal() {   // exe: pending energy delta +0x3a += 300, heat pending +0x9a -= 200
            pHP = min(maxHP, pHP + 300)
            heatPending -= 200
        }
        func gloves() {   // exe: addItem 0x23/0x22/0x24/0x25 x10 (cap 99 in addItem)
            speedGloves = min(99, speedGloves + 10)
            powerGloves = min(99, powerGloves + 10)
            rockets = min(99, rockets + 10)
            rollers = min(99, rollers + 10)
        }
        func bombsMines() {   // exe: addItem 0x20/0x21 x10
            bombs = min(99, bombs + 10)
            mines = min(99, mines + 10)
        }
        func god() { godTimer = 8400 }   // exe 4200 ticks at DOS 30 Hz; x2 for the port's 60 tickRate = same ~140 s
        func life() { lives = min(99, lives + 1) }   // exe: PlayerNumber (DS:0x7F9C)++
        switch idx {
        case 0: heal(); return "체력 회복 + 히트 초기화"
        case 1: gloves(); autoSave(); return "글러브/로켓/롤러 10개씩"
        case 2: bombsMines(); autoSave(); return "폭탄/지뢰 10개씩"
        case 3: god(); return "무적 (약 140초)"
        case 4: life(); autoSave(); return "잔기 +1"
        default: heal(); gloves(); bombsMines(); god(); life(); autoSave(); return "전부 적용!"
        }
    }
    /// v4.131: fired once when the final boss (Ock, MAPOCK) is cleared, after the
    /// MAPOCK_END dialog has finished (finishBoss is only reached when
    /// bossClearTimer > 240 && !dialogActive). The app shows the ending, then the title.
    var onEnding: (() -> Void)?
    /// v4.132: fired once when the player is dead and ATTACK is pressed with no lives left
    /// (DOS gameOver -> loadLogo -> title). The app returns to the title; when no handler
    /// is set (Arena tab used standalone) the scene resets as before. The save is NOT
    /// cleared on game over (DOS keeps its saves) — CONTINUE resumes at the saved stage entry.
    var onGameOver: (() -> Void)?
    /// "" = flat arena; "MAP001".. = stage mode (scrolling map, FLOOR collision, spawn list).
    var stage = "" { didSet {
        if oldValue != stage {
            GameLog.log("STAGE \(oldValue.isEmpty ? "flat" : oldValue) -> \(stage.isEmpty ? "flat" : stage) char=\(character) level=\(level) code=\(arrivedFromCode)")
            markWarpVisited()   // v4.139: entering a stage marks its warp destination visited (DOS stage-loader epilogue sets WarpStage[N].active)
            buildStage(); reset(); syncBgm(); autoSave()
        }
    } }

    private enum PState { case idle, attack(Int, Int), hurt(Int), shock(Int, CGFloat), dead, item(Int, Int), tired(Int, Int), slip(Int), thunder(Int), powering(Int), catchHold(Int, Int) }  // item(0 bomb | 1 mine | 2 rocket, tick); slip/thunder = v4.199; v4.227 powering(charge), catchHold(enemyId, tick)
    // (pstate itself is declared below; its didSet zeroes deadT on entering .dead)
    private struct HitboxFile: Codable {
        struct Box: Codable { let halfW: Int; let h: Int; let depth: Int? }
        let body: [String: Box]
    }
    private struct Enemy {
        let id: Int
        let kind: String
        let node: ActorNode
        var dead = false
        var state: Combat.State
        var x: CGFloat, y: CGFloat
        var strong: Bool
        var stun = 0
        var cooldown = 0
        var anim = 0
        var dying = 0
        var s60 = 0, s64 = 0   // exe ctor speeds (+0x60, +0x64)
        var bs = 0, bt = 0     // generic enemy sub-state/tick (MotorBoss uses bState/bTick since v4.171)
        var age = 0            // ticks since spawn (exe +0x10 object counter; Piano attack gate)
        var hq8b = 0           // HighQuality +0x8b counter (state-1 timeouts)
        var fr: Int? = nil     // frame override
        var p2 = false         // Ock phase 2 (exe +0x84)
        var lockX: CGFloat = 0 // Diod dash target x
        var lift: CGFloat = 0  // height above groundZ (drawn as a y offset); kept in sync with eZ - groundZ (v4.180)
        var eZ: CGFloat = 300        // v4.180: absolute z (exe +0x2d)
        var groundZ: CGFloat = 300   // v4.180: ground/base z (exe +0x31)
        var baseHeight: CGFloat = 300 // v4.180: exe BaseHeight (DS:0x7a64, inferred 300)
        var half = 7                 // v4.180: sample half-width (exe +0x7b, per-kind ctor value)
        var sampleL = 300, sampleC = 300, sampleR = 300 // v4.180: floor samples at x-half/x/x+half (exe +0x68/+0x6a/+0x6c)
        var fallT = -1               // v4.181: ticks in fall state 0x0b; -1 = not falling
        var fallRet = 0              // v4.181: landing return state (exe +0xb1)
        var fallVX: CGFloat = 0      // v4.181: x drift while falling (exe +0xa9, fixed point)
        var fallSpeed = 0            // v4.181: fall speed (exe +0x90, +1 per tick)
        var fallPit = false          // v4.270: fall started over a pit cell (centre sample == 1); same-height floor across the pit is not a landing
        var kbVX: CGFloat = 0        // v4.181: generic knockback slide velocity during stun
        var mHold = 0          // Motor hit-reaction hold/shake counter (exe +0x6e): while > 0 the reaction frame is frozen and the sprite shakes
        var m7a = 0            // Motor hit-reaction shake amplitude in px (exe +0x7a): 1 light, 2 medium/heavy
        var mB7 = 10           // Motor heavy-hit damage threshold (exe +0xb7): 10 normal, 11 MAP004 variant
        var react = 0          // v4.199: general hit-reaction exe state (0 = none); overlay separate from bs (multiAttack/simpleAttack/Piano/HQ meanings)
        var reactT = 0         // v4.199: reaction counter (exe +0x43); frozen while mHold > 0
        var reactDur = 0       // v4.199: reaction duration in counter ticks
        var reactBase = 0      // v4.199: reaction frame base (frame = base + (t/div) % mod, mod 0 = no wrap)
        var reactDiv = 1
        var reactMod = 0
        var reactUnhitFrom = -1 // v4.199: counter tick from which the reaction is unhittable (exe +0x35 = 0/4); -1 = hittable throughout
        var reactAir = false   // v4.199: airborne reaction (exe +0x40 = 1): frame-record z bounce, canFall only at the end
        var reactRoll: CGFloat = 0 // v4.199: WalkBomb bounce roll velocity (state 9)
        var throwT = -1        // v4.251: catch-throw flight tick; -1 = not thrown
        var throwDur = 0       // v4.251: flight length in ticks
        var throwVX: CGFloat = 0 // v4.251: flight x velocity (decays per tick)
        var throwDmg = 0       // v4.251: damage dealt to other enemies mid-flight
        var throwHitIds: Set<Int> = [] // v4.251: enemies already hit by this throw
        var downT = 0          // v4.251: landed get-up/down ticks (no AI/contact/catch)
        var beltVX: CGFloat = 0, beltVY: CGFloat = 0   // v4.269: last conveyor velocity while down-carried (scene coords)
        var beltMomentumT = 0  // v4.269: ticks of belt momentum left after the belt attr ends
        var beltMomentumAge = 0 // v4.269: momentum ticks spent on a pit lip (support < 3), capped
        var catchGraceT = 0    // v4.251: post-get-up ticks where re-catch is blocked
        var gem = 0            // gem-value override (exe ctor +0x53); 0 = use the gemValue table
        var tag = 0            // v4.156: scripted-ambush marker (1 = ControlKey1Stage2 pair, MAP002); v4.169: 2 = guard Snow
        var patrolLo: CGFloat = 0, patrolHi: CGFloat = 0   // v4.170: Trans1 +0xab/+0xaf player-y activation band (map-y); 0/0 = none
        var contactDmg = 0     // v4.228: per-spawn contact/attack damage override (Trans1 variant); 0 = cfg table
        var rangeX: CGFloat = 0, rangeY: CGFloat = 0   // v4.228: Trans1 activation range (ctor range selector); 0 = none
        var patrolXLo: CGFloat = 0, patrolXHi: CGFloat = 0   // v4.228: Chip1 patrol x bounds (spawn x +- ecx)
        var waitT = 0          // v4.228: Monitor pre-attack wait (50 ticks)
        var bState = 1, bTick = 0   // v4.163: Boss1 exe state (+0x42) and its counter (+0x83, or +0x43 in reactions)
        var bHitCount = 0      // Boss1 +0x8b: reactions since the last reset; == 2 (pre-transform) / == 1 (post) arms the state-0x13 counterattack
        var bHitFlag = false   // Boss1 +0x98: set when an attack scan connects, cleared on attack entry
        var bHold = 0          // Boss1 +0x6e: hit-reaction hold ticks
        var bFallRet = 0       // Boss1 +0x97: fall return state (0x0d suppresses the +0x8b increment)
        var bTransformed = false   // v4.167: Boss1 +0x99 (set by the HP<30 state-0x14 transform, file 0xA68D8)
        var bFrameOff = 0      // v4.167: Boss1 +0x87 frame offset (0 pre-transform, 1100 after, file 0xA68C8)
        var bArea = 0, bPhase = 0   // v4.171: MotorBoss IsInArea result (+0x86) and state-105 phase (+0x87)
        var bTargetX: CGFloat = 246, bTargetY: CGFloat = 357   // v4.171: MotorBoss target (+0x98/+0x9c, map coords)
        var bZ: CGFloat = 0    // v4.171: MotorBoss absolute z (+0x2d); lift is derived against the floor
        var ockVX: CGFloat = 0 // v4.229: Ock flight-patrol x velocity (accel 200/256 px/tick^2, cap +-16, turn at x=224; file 0x13A8A8)
        var paraT = 0          // v4.283: Diod parachute descent ticks left (ControlKey2Stage1 prebuilt wave)
        var ockNext = 1        // v4.229: Ock preselected post-flight state (bs 1 volley / 3 taunt / 4 rest), chosen when flight starts (file 0x13A821)
        var ockGround = 0      // v4.229: Ock ground-attack repeats in the current chain (max 4 phase 1 / 6 phase 2 via reposition state 9, file 0x13AB52)
        var wbStage = 0        // v4.286: WalkBomb growth stage 0..3 (exe +0xa0 frame offset 0/214/429/655)
        var wbAccelX = 4, wbAccelY = 4   // v4.286: WalkBomb accel fields (exe +0x90/+0x94, 0..74, neutral 35)
        var wbVariant = 0      // v4.286: WalkBomb target-offset selector (ctor stack arg, spawns.json)
        var wbGoDown = false   // v4.286: WalkBomb canGoDown flag (ctor stack arg; south group 1, north 0)
        var wbBounce = 9       // v4.286: WalkBomb roll bounce parameter (exe +0xa5)
        var wbGrav = 0         // v4.286: WalkBomb roll gravity counter (exe +0xa9)
        var wbInit = false     // v4.286: WalkBomb ctor values rolled once at spawn
        var diodType = 0       // v4.286: Diod variant 0 Red / 1 Purple / 2 Blue / 3 Grey (ctor type arg)
    }
    private static let speedTable: [String: (Int, Int)] = ["Stander1": (32, 40), "Tracer1": (40, 50), "Disc1": (40, 40), "Trans1": (128, 64), "Key2": (170, 80), "Chip1": (30, 40), "Nut1": (64, 40), "Snow": (64, 40), "Enter": (64, 40), "Condens": (128, 64), "Motor": (128, 64), "Roach": (64, 32), "Mouse": (128, 192), "Monitor": (200, 80), "Diod": (128, 64), "Banana": (256, 64), "Bolt1": (192, 90), "SummonBolt": (192, 90)]   // v4.198: commander/summon speeds (ctor +0x60/+0x64)
    private func speeds(_ kind: String, _ sp: [Int]?) -> (Int, Int) {
        if let sp = sp, sp.count >= 2 { return (sp[0], sp[1]) }
        return Self.speedTable[kind] ?? (64, 40)
    }
    private var nextID = 0
    /// v4.228: per-spawn ctor args exported from docs/analysis/spawns.json (code-side table;
    /// packs unchanged — safer than regenerating game1.pack for spawn metadata).
    /// (speeds, hp, gem, patrolYLo, patrolYHi, rangeX, rangeY, strong, patrolXLo, patrolXHi);
    /// gem -1 = drops nothing (MAP002 Condens). Trans1: patrol band = ecx..stack[0],
    /// range selector stack[1] (0:256/220 1:128/170 2:96/130 3:64/100), speed byte stack[2]
    /// (0:90/32 1:128/64 2:160/96 3:192/128) — stage counts 128/64 x15, 160/96 x7, 192/128 x1.
    /// Stander1: last ctor arg = strong flag (MAP004 x11 strong HP60/gem3, early HP16/gem1).
    /// Nut1/Snow/Enter: s60 = ctor arg 0, s64 = 40 (HP/gem 94/4, 86/3, 200/8).
    private static let spawnArgs: [String: ([Int], Int, Int, CGFloat, CGFloat, CGFloat, CGFloat, Bool, CGFloat, CGFloat)] = [
        "MAP000:Trans1:1735,1116": ([160, 96], 40, 2, 1024, 1200, 128, 170, false, 0, 0),
        "MAP000:Trans1:2722,996": ([160, 96], 40, 2, 1024, 1068, 128, 170, false, 0, 0),
        "MAP000:Trans1:2844,997": ([128, 64], 40, 2, 1024, 1068, 128, 170, false, 0, 0),
        "MAP000:Stander1:2780,1004": ([64, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Stander1:471,1176": ([64, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Stander1:1172,1103": ([34, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Stander1:1226,1135": ([64, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Stander1:126,848": ([54, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Trans1:144,929": ([128, 64], 40, 2, 800, 1000, 64, 100, false, 0, 0),
        "MAP001:Stander1:634,819": ([60, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP001:Chip1:1195,747": ([30, 40], 50, 8, 0, 0, 0, 0, false, 1105, 1285),
        "MAP001:Chip1:1201,787": ([30, 40], 50, 8, 0, 0, 0, 0, false, 1111, 1291),
        "MAP001:Trans1:1274,700": ([128, 64], 40, 2, 600, 800, 96, 130, false, 0, 0),
        "MAP002:Trans1:150,1290": ([128, 64], 40, 2, 1200, 1400, 128, 170, false, 0, 0),
        "MAP002:Trans1:394,1292": ([160, 96], 40, 2, 1200, 1400, 128, 170, false, 0, 0),
        "MAP002:Stander1:1216,1094": ([34, 40], 16, 1, 0, 0, 0, 0, false, 0, 0),
        "MAP002:Condens:1362,1124": ([128, 64], 32, -1, 0, 0, 0, 0, false, 0, 0),
        "MAP002:Trans1:1580,1072": ([160, 96], 40, 2, 800, 1200, 64, 100, false, 0, 0),
        "MAP002:Trans1:1436,1060": ([128, 64], 40, 2, 800, 1200, 64, 100, false, 0, 0),
        "MAP002:Trans1:917,1043": ([128, 64], 40, 2, 900, 1120, 64, 100, false, 0, 0),
        "MAP002:Trans1:909,1061": ([160, 96], 40, 2, 900, 1120, 64, 100, false, 0, 0),
        "MAP003:Nut1:428,1096": ([64, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:856,983": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:1224,1000": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Trans1:698,1022": ([128, 64], 40, 2, 800, 1100, 64, 100, false, 0, 0),
        "MAP003:Trans1:634,992": ([160, 96], 40, 2, 800, 1100, 96, 130, false, 0, 0),
        "MAP003:Nut1:728,922": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:1163,917": ([96, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:1742,928": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:1862,900": ([112, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:2042,1072": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:2074,1096": ([96, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP003:Nut1:2281,938": ([128, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP004:Trans1:293,2350": ([128, 64], 40, 2, 2100, 2400, 64, 100, false, 0, 0),
        "MAP004:Trans1:560,2360": ([128, 64], 40, 2, 2100, 2400, 64, 100, false, 0, 0),
        "MAP004:Stander1:642,2315": ([34, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:789,2243": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Trans1:1005,2314": ([128, 64], 40, 2, 2100, 2400, 96, 130, false, 0, 0),
        "MAP004:Trans1:920,2288": ([192, 128], 40, 2, 2100, 2400, 128, 170, false, 0, 0),
        "MAP004:Trans1:906,2312": ([160, 96], 40, 2, 2100, 2400, 64, 100, false, 0, 0),
        "MAP004:Stander1:708,2305": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:1043,2190": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:795,2051": ([20, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Trans1:880,2060": ([128, 64], 40, 2, 1900, 2400, 128, 170, false, 0, 0),
        "MAP004:Trans1:424,2040": ([128, 64], 40, 2, 1900, 2400, 128, 170, false, 0, 0),
        "MAP004:Stander1:145,2038": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:217,1974": ([20, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:575,1952": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Stander1:637,1910": ([30, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Trans1:420,1900": ([128, 64], 40, 2, 1800, 2400, 128, 170, false, 0, 0),
        "MAP004:Trans1:256,1764": ([128, 64], 40, 2, 1700, 2400, 128, 170, false, 0, 0),
        "MAP004:Stander1:167,1698": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP004:Trans1:825,897": ([128, 64], 40, 2, 800, 1000, 128, 170, false, 0, 0),
        "MAP004:Stander1:779,964": ([32, 40], 60, 3, 0, 0, 0, 0, true, 0, 0),
        "MAP006:Nut1:1000,1737": ([64, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:467,1725": ([34, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:329,1731": ([64, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:626,1617": ([34, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:320,1592": ([64, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:858,1659": ([54, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Nut1:70,1606": ([64, 40], 94, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:561,1360": ([124, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:608,1378": ([64, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:668,1399": ([90, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:705,1423": ([100, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:1180,1255": ([60, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:1284,1290": ([80, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:796,1250": ([50, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:425,1236": ([50, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP006:Snow:489,1203": ([40, 40], 86, 3, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1102,1092": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1425,1087": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1336,1134": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:780,1155": ([60, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:568,1167": ([80, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:225,1152": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:294,1110": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:552,1070": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:893,1082": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:465,1020": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:330,1075": ([70, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:817,934": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1316,1024": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1414,968": ([90, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1250,968": ([60, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1408,1010": ([70, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1498,1032": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1285,990": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:810,840": ([60, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1010,832": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:714,872": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:734,902": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1090,722": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1416,740": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1452,776": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1958,1090": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:1912,1094": ([70, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:2042,1024": ([50, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Enter:2412,1046": ([70, 40], 200, 8, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:2330,1098": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1832,1024": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
        "MAP007:Key2:1892,1026": ([170, 80], 115, 4, 0, 0, 0, 0, false, 0, 0),
    ]

    // v4.198: Bolt1/SummonBolt are missing from _arena.json (so the MAP003
    // ControlSummonBoltCommander spawns were filtered out and never appeared);
    // inject them here instead of regenerating game1.pack for two entries.
    // Bolt1 ctor file 0xCFB40: HP 40, gems 2, speeds 192/90, walk frame 30+counter.
    // SummonBolt ctor file 0xD2DB0: HP 1, gems 0, speeds 192/90, frame base 30.
    // Contact damage is a guess (scanAttack not decoded).
    private let cfg: ArenaConfig? = {
        guard var c = Library.load(ArenaConfig.self, "Data/_arena.json") else { return nil }
        // v4.228: Bolt1/SummonBolt contact damage 5/5 (scanAttack); trigger |dx|<35, |dy|<30 in stepEnemies.
        c.enemies["Bolt1"] = ArenaConfig.EnemyKind(set: "BOLTX", walkBase: 30, walkMod: 60, still: nil, hp: [40, 40], contact: [5, 5], guess: [])
        c.enemies["SummonBolt"] = ArenaConfig.EnemyKind(set: "BOLTX", walkBase: 30, walkMod: 60, still: nil, hp: [1, 1], contact: [5, 5], guess: [])
        // v4.228: Key2 (MAP007 x17) and Chip1 (MAP001 x2) were missing from _arena.json, so their
        // stage spawns were filtered out and they never appeared. Code-side cfg (pack unchanged):
        // Key2 ctor file 0x12BDA0 HP 115, gems 4, speeds 170/80, halfW 18, h 36, depth 5 (bodies
        // already in _hitboxes.json); attacks dmg 4 t22-29 / dmg 8 t43-49 (scanAttack file
        // 0x12DBB0) via multiAttack — walk/attack frame bases are not decoded (0/30 guess).
        // Chip1 ctor file 0x49950 HP 50, gems 8, halfW 9, h 5, depth 8; melee-invulnerable
        // (base setAttacked returns 0), contact dmg 3 ground / 6 air (scanAttack file 0x4AEA0),
        // patrol x +- ecx (90) from the spawn args; walk frame 470+%4 (enemy_states.json).
        c.enemies["Key2"] = ArenaConfig.EnemyKind(set: "KEY2X", walkBase: 0, walkMod: 30, still: nil, hp: [115, 115], contact: [4, 4], guess: ["walk/attack frames"])
        c.enemies["Chip1"] = ArenaConfig.EnemyKind(set: "CHIPX", walkBase: 470, walkMod: 4, still: nil, hp: [50, 50], contact: [3, 6], guess: ["speeds 30/40 from spawn args"])
        // v4.228: stage Trans1 are all variant 0 (HP 40, gems 2, dmg 4); _arena.json carried the
        // variant-1 HP 90. Variants: v0 HP40/gem2/dmg4, v1 HP90/gem4/dmg5, v2 HP64/gem3/dmg4.
        c.enemies["Trans1"] = ArenaConfig.EnemyKind(set: "TRANSX", walkBase: 141, walkMod: 25, still: nil, hp: [40, 40], contact: [4, 4], guess: [])
        // v4.286: WalkBomb walk state 0x1e frame = growthOffset + 75 + t%20 (process
        // VA 0xF1890); the pack's 41/33 is the pose/thunder frame. HP 60 is the ctor
        // field only — setAttacked subtracts nothing (Combat.hit). Contact 3 is
        // scanTouch (VA 0xF1510); explosion 13 is state 10 (VA 0xF2131).
        if var wb = c.enemies["WalkBomb"] {
            wb = ArenaConfig.EnemyKind(set: wb.set, walkBase: 75, walkMod: 20, still: wb.still, hp: [60, 60], contact: [3, 3], guess: [])
            c.enemies["WalkBomb"] = wb
        }
        return c
    }()
    private let atr: [String: [Int]] = Library.load([String: [Int]].self, "Data/_atr_tables.json") ?? [:]
    private let bodies: [String: HitboxFile.Box] = Library.load(HitboxFile.self, "Data/_hitboxes.json")?.body ?? [:]
    private var player = ActorNode(set: "CPULV1X")
    private let debugLayer = SKNode()
    private let hud = SKLabelNode(fontNamed: "Menlo")
    // v4.268: run-jump hint at the MAP000 ? sign (x~2450, gap x2536..2670).
    // The crossing is the DOS long run jump (double-tap direction to run,
    // run counter >= 17, jump at the edge: 136px reach vs ~112px gap), but
    // nothing in-game explained the double-tap, so show it once per entry.
    private var runJumpHintShown = false
    private var runJumpHintNode: SKNode?
    private var runJumpHintT = 0
    private var hudText = ""   // v4.201: last assigned HUD string (SKLabelNode.text re-rasterises on assignment)
    // v4.222: DOS-style bottom-left HUD cluster (see layoutViewport):
    // character icon + lives number, framed blue energy (HP) bar, red
    // heat gauge below it, gem/LV text above the bars. DOS exe:
    // energy bar at screen (44,182) 108px segments x3 (putEnergyBar
    // file 0x7E1E0, EnergyBarOffsetY row 182, border y 180), heat
    // gauge at (44,192) width = heat 0..108 (putHeatGauge file
    // 0x7E240, row 192, border y 190), lives digits at x 20/28 y 180
    // (CharNumProcessShow file 0x84DC0, PlayerNumber), gem count +
    // level at top-left (4,4) (Gemstatus::initPosition file 0x7DB60).
    // v4.223: exact DOS proportions (user: PC HUD close-up). No backing
    // band, no big text row. Bar fill width is the DOS 108px segment;
    // the metallic rounded frame is recreated with shape nodes because
    // DOS draws it from STATUS.PAT gradient rows (da5[29], 108x15:
    // putEnergyBar file 0x7E1E0 copies 4 rows, putHeatGauge 0x7E240
    // copies 3) plus end-cap sprites, not a frame sprite. Lives digits
    // ARE original sprites: CharNumProcessShow (file 0x84DC0) draws
    // ITEM17 PSP sprite 0x121+digit at x 20/28, y 180.
    private let hudIcon = SKSpriteNode(color: .clear, size: CGSize(width: 20, height: 20))
    private var hudIconSig = ""
    // v4.239: inactive partner behind the active HUD cluster (mod HUD:
    // two gauges, active in front, inactive greyed behind; user: the
    // inactive character static behind the animated active icon).
    private let hudOtherIcon = SKSpriteNode(color: .clear, size: CGSize(width: 20, height: 20))
    private var hudOtherIconSig = ""
    // v4.246: one shared bar geometry for all three HUD bars. DOS
    // putEnergyBar (file 0x7E1E0) and putHeatGauge (file 0x7E240) are
    // both 108px wide at the same screen x (44), so the active HP bar,
    // inactive gauge and heat bar must share frame width, fill width
    // and left edge. The inactive gauge previously sat 8 units left
    // of the other two, so its right edge ended short (user crop:
    // blue bar visibly shorter than the red heat bar).
    private static let hudBarFrameW: CGFloat = 116   // 108 fill + 4 padding each side
    private static let hudBarFillW: CGFloat = 108    // DOS segment width
    private let hudOtherFrame = SKShapeNode()
    private let hudOtherFill = SKSpriteNode(color: SKColor(red: 0.35, green: 0.45, blue: 0.65, alpha: 1), size: CGSize(width: ArenaScene.hudBarFillW, height: 3))
    private let hudLives1 = SKSpriteNode(color: .clear, size: CGSize(width: 12, height: 11))
    private let hudLives2 = SKSpriteNode(color: .clear, size: CGSize(width: 12, height: 11))
    private var hudLivesShown = -1
    // v4.230 (P3): DOS sprite gem/level HUD (Gemstatus/LevelShow):
    // animated gem icon ITEM17 0x171+((counter>>3)%10), digit sprites
    // 0x117+digit, slash 0x223, level glyphs 0x1BF (L) / 0x1C1 (V) +
    // level digit. The old Menlo text row is gone; `hud` now only
    // carries minimal timer/flag suffixes under the sprite row.
    private let hudGemIcon = SKSpriteNode(color: .clear, size: CGSize(width: 12, height: 12))
    private var hudGemDigits: [SKSpriteNode] = (0..<7).map { _ in SKSpriteNode(color: .clear, size: CGSize(width: 8, height: 10)) }
    private var hudLvNodes: [SKSpriteNode] = (0..<3).map { _ in SKSpriteNode(color: .clear, size: CGSize(width: 8, height: 10)) }
    private var hudGemSig = ""
    private var hudTick = 0
    private var hpDisplay: CGFloat = -1   // v4.230: displayed HP drains 1/tick toward pHP (processEnergyBar file 0x84F50)
    private let hpSeg2 = SKSpriteNode(color: SKColor(red: 0.1, green: 0.85, blue: 0.9, alpha: 1), size: CGSize(width: ArenaScene.hudBarFillW, height: 2))
    private let hpSeg3 = SKSpriteNode(color: SKColor(red: 0.3, green: 1, blue: 0.4, alpha: 1), size: CGSize(width: ArenaScene.hudBarFillW, height: 2))
    private let hpFrame = SKShapeNode()
    private let hpBarFill = SKSpriteNode(color: SKColor(red: 0.1, green: 0.45, blue: 1, alpha: 1), size: CGSize(width: ArenaScene.hudBarFillW, height: 4))
    private let hpShine = SKSpriteNode(color: SKColor(red: 0.65, green: 0.85, blue: 1, alpha: 0.9), size: CGSize(width: ArenaScene.hudBarFillW, height: 1))
    private let heatFrame = SKShapeNode()
    private let heatBarFill = SKSpriteNode(color: SKColor(red: 0.95, green: 0.15, blue: 0.1, alpha: 1), size: CGSize(width: ArenaScene.hudBarFillW, height: 3))
    private let heatShine = SKSpriteNode(color: SKColor(red: 1, green: 0.6, blue: 0.45, alpha: 0.9), size: CGSize(width: ArenaScene.hudBarFillW, height: 1))
    private var readyT = -1   // v4.221: Effect_READY counter, -1 = off
    /// v4.244: cancellation token for background stage warm-up; a new
    /// stage entry cancels the previous stage's deferred jobs.
    private final class WarmupToken {
        private let lock = NSLock(); private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }
    private var warmupToken: WarmupToken?
    private var entryFadeT = -1   // v4.230 (P4): stage-entry fade-in from black, -1 = off
    private var cutscenePanTarget: CGPoint?   // v4.230 (P6): MAP003/MAP003EV 2px/tick pan
    private var rainActive = false   // v4.230 (P6): EffectRainServer after Event3_3
    private var rainNodes: [SKSpriteNode] = []
    private var entryFadeNode: SKSpriteNode?
    private var readyNodes: [SKSpriteNode] = []
    private var enemies: [Enemy] = []
    private var pool: [String] = ["Stander1"]
    private var rng = SplitMix64(seed: 2024)
    private var pstate: PState = .idle {
        didSet {   // v4.225: restart the death timer on entering .dead (all death sites assign .dead)
            if case .dead = pstate, case .dead = oldValue {} else if case .dead = pstate { deadT = 0 }
        }
    }
    private var queuedNext = false
    private var hitThisAttack = Set<Int>()   // v4.227: per-scan hit set (cleared each scan tick; multi-scan moves hit twice, no blanket once-per-swing)
    // v4.227 player-combat state (DOS audit): button hold (Powering/tired
    // gate/thunder), combo connection flag (chain presses only count when
    // the current stage connected), hitstop freeze counter, stored charge
    // for PowerAttack damage, caught enemy, airborne attack move id
    // (-1 = none; jump physics keep running under .idle), hurt tier/duration.
    private(set) var attackHeld = false
    private(set) var jumpHeld = false
    private var comboConnected = false
    private var hitstopT = 0
    private var chargeStored = 0
    private var catchEnemyId = -1
    private var pstateIsCatchHold: Bool { if case .catchHold = pstate { return true }; return false }   // v4.251
    private var airAttackMove = -1
    private var airAttackT = 0
    private var hurtDur = 20
    private var hurtTier = 1
    private var coolerSeen = false
    private var px: CGFloat = 120, py: CGFloat = 110
    // jump (A_Jump tables at DS 0x4408 / 0x43e8): z delta per tick, 32 ticks, peak 48 px, symmetric
    private static let jumpDZ: [CGFloat] = [0,0,5,4,6,6,3,5,2,4,2,2,2,3,0,4,0,0,-4,0,-3,-2,-2,-2,-4,-2,-5,-3,-6,-6,-4,-5]
    private static let jumpFrame: [Int] = [148,149,150,151,152,153,153,154,154,155,155,156,156,157,157,158,158,158,157,157,156,156,155,155,154,154,153,153,152,151,150,150]
    private var jumpT = -1, pz: CGFloat = 0
    private var playerVisualZ: CGFloat = 0   // v4.272: MAP000 east terrace draw offset (see refreshPlayer)
    private var lastVisualZTick = -1
    /// Running jump (exe A_LongRunJump: horizontal 0x400/256 = 4 px/tick vs short 3 px/tick).
    private var jumpRun = false, jumpLen = 32
    /// 0 = standing/walk jump, 1 = short run jump (exe state 0x21), 2 = long run jump (state 0x20). See ARENA.md v4.124/v4.125.
    private var jumpKind = 0
    private var jumpPeakZ: CGFloat = 0   // v4.273: highest pz this jump (terrace landing guard)
    private var jumpFromH = 0   // v4.277: floor height at jump take-off (terrace return exemption)
    private var fallFromH = 300   // v4.278: floor height the pit fall started from (descent landing on lower floor)
    private var fallSlideVX: CGFloat = 0   // v4.279: decaying run-jump momentum carried into a pit fall (was fixed 4 px/tick forever via jumpKind)
    private var fallWasRunJump = false     // v4.279: fall landing after a run jump gets the landing-End stiffness
    private var jumpHigh = false   // v4.226: JumpShoes A_JumpHigh table (peak 83) instead of A_Jump (peak 48)
    private var runT = 0           // v4.226: ticks in the Run/RunFast state (exe state counter; >= 17 = long run jump)
    private var jumpDirX: CGFloat = 1
    // v4.226: DOS ground-movement state machine (audit of A_Stand file
    // 0x8CA80 / A_Walk 0x8D000 / A_WalkFast 0x92930; file = addr + 0x36600).
    // Walk vx 1.0, vy 0.75 CPU / 0.625 FAN (ctor +0x60/+0x64); Run is entered
    // only by double-tapping a horizontal direction (press, release to
    // Stand, press the same direction again within 20 ticks of Stand (v4.233: 10 ticks at 30Hz = 20 at 60Hz, same real-time window)):
    // vx 3.0 CPU / 2.5 FAN, diagonal vy = walk vy / 2. Pure vertical input
    // never runs. Running into the opposite direction drops to Stand for
    // one tick, then Walk (run counter reset). Under Roller (1000 ticks)
    // WalkFast is vx 3.0 / vy 1.5 CPU, 1.25 FAN and RunFast is vx 4.0 with
    // diagonal vy 0.75 CPU / 0.625 FAN. Input is 8-way digital: the analog
    // stick / gamepad vector is quantised per axis (press threshold 0.35,
    // release hysteresis 0.18 — a flick across the threshold is a direction
    // press edge, exactly like a dpad/keyboard tap; magnitude beyond the
    // threshold does not change speed). Diagonal movement is full speed on
    // both axes (walk diagonal 1.0 / 0.75), as in DOS.
    private enum MoveState { case stand, walk, run }
    private var moveState: MoveState = .stand
    private var moveQX = 0, moveQY = 0       // quantised input this tick (scene y: +1 = up)
    private var prevQX = 0, prevQY = 0       // quantised input last tick (press-edge detection)
    private var walkUp = false               // pure-vertical-up walk (WalkUp frames/footprints)
    private var idleTick = 0                 // ticks in Stand (idle/bored animation counter)
    private var lastReleaseDirX = 0          // horizontal direction last released into Stand
    private var lastReleaseTick = -1000      // tickNow when that Stand began (double-tap window)
    private var landingEndT = 0              // v4.226: A_Long/ShortRunJumpEnd ticks left (16; input ignored)
    private var landingSlideDir: CGFloat = 1
    private var walkVY: CGFloat { character == "FAN" ? 0.625 : 0.75 }
    /// Ground velocity for the current state/input (px/tick, scene coords).
    private func groundVelocity() -> (CGFloat, CGFloat) {
        let qx = CGFloat(moveQX), qy = CGFloat(moveQY)
        if rollerTimer > 0 {
            switch moveState {
            case .run: return (qx * 4.0, qy * walkVY)                 // RunFast diag vy 0.75 / 0.625
            case .walk: return (qx * 3.0, qy * walkVY * 2)            // WalkFast vy 1.5 / 1.25
            case .stand: return (0, 0)
            }
        }
        switch moveState {
        case .run: return (qx * (character == "FAN" ? 2.5 : 3.0), qy * walkVY / 2)
        case .walk: return (qx * 1.0, qy * walkVY)
        case .stand: return (0, 0)
        }
    }
    /// Quantise one analog axis to -1/0/1 with press/release hysteresis.
    private func quantiseAxis(_ v: CGFloat, prev: Int) -> Int {
        if v > 0.35 { return 1 }
        if v < -0.35 { return -1 }
        if prev > 0, v > 0.18 { return 1 }
        if prev < 0, v < -0.18 { return -1 }
        return 0
    }
    /// Sample + quantise the combined input once per logic tick. Press
    /// edges are (moveQX != prevQX) after this call; the caller copies
    /// moveQ* into prevQ* at the end of its tick handling.
    private func sampleMoveInput() {
        let m = move
        moveQX = quantiseAxis(m.dx, prev: prevQX)
        moveQY = quantiseAxis(m.dy, prev: prevQY)
    }
    private func enterStand() {
        moveState = .stand; runT = 0; walkTick = 0; walkUp = false
    }
    // exe tables: short = DS 0x4944 (z per tick, FAN 0x4dcc identical); long = frame byte +6 of frames 0x10a+k (z -= byte): +3 x5, +2 x5, +1 x5, 0 x4, -1 x5, -2 x5, -3 x5
    private static let shortDZ: [CGFloat] = [0,0,0,0,0,3,3,3,3,2,2,1,2,1,1,0,1,0,0,-1,0,-1,-1,-2,-1,-2,-2,-3,-3,-3,-3]
    private static let longDZ: [CGFloat] = [0,0,0,0,0, 3,3,3,3,3, 2,2,2,2,2, 1,1,1,1,1, 0,0,0,0, -1,-1,-1,-1,-1, -2,-2,-2,-2,-2, -3,-3,-3,-3,-3]
    private static let shortFrames: [Int] = [266,267,268,269,270,271,272,273,274,275,276,277,278,280,282,284,285,286,288,289,290,292,293,294,296,297,298,300,301,303,304]
    private var runJumpFrameOffset: Int { character == "FAN" ? 5 : 0 }
    // v4.226: ActCPUJUMPHIGHZ (DS 0x4428, file 0x154A28), extracted from
    // Popple.exe: 32 signed bytes right after the normal jump table
    // (DS 0x4408, file 0x154A08 = jumpDZ above). Peak 83 px (normal 48);
    // the table ends 7 px above take-off, so in heights mode the fall
    // state covers the rest and in flat mode pz snaps the last 7 px.
    private static let jumpHighDZ: [CGFloat] = [0,7,8,8,7,7,7,6,6,5,5,4,5,4,0,4,0,0,-4,0,-3,-4,-5,-5,-6,-6,-7,-7,-7,-8,-7,-7]
    private func jumpDz() -> CGFloat {
        switch jumpKind {
        case 1: return Self.shortDZ[min(jumpT, Self.shortDZ.count - 1)]
        case 2: return Self.longDZ[min(jumpT, Self.longDZ.count - 1)]
        default: return jumpHigh ? Self.jumpHighDZ[jumpIdx] : Self.jumpDZ[jumpIdx] * 32 / CGFloat(jumpLen)
        }
    }
    /// exe: vx = 0 for the first 5 ticks, then 3 (short) / 4 (long) px per tick in the facing direction, no steering, no y motion.
    private func jumpVX() -> CGFloat { jumpT >= 0 && jumpT < 5 ? 0 : (jumpKind == 1 ? 3 : 4) }   // v4.226: heights fall after the table keeps the run-jump vx (jumpT == -1)
    private var jumpDescendFrom: Int { jumpKind == 1 ? 17 : jumpKind == 2 ? 24 : jumpLen * 18 / 32 }
    private var jumpIdx: Int { min(31, max(0, jumpT) * 32 / jumpLen) }
    /// Height model (exe: actor z +0x2d vs FLOOR heights; move needs z+6 >= floor, fall table DS 0x44b8). Off = old flat stage mode.
    var heights = false { didSet { jumpT = -1; fallT = -1; pz = 0; if let f = floorMap { let h = f.z(Int(px), Int(mapH - py)); zAbs = f.isReal(h) ? CGFloat(h) : 0 } } }
    private var zAbs: CGFloat = 0, fallT = -1, lastGoodZ: CGFloat = 0
    private var pitDeadT = -1   // v4.232: A_DeadFall 30-tick wait after falling below the screen (see startDeadFall)
    private var pitLiftT = -1   // v4.275: A_Lift rise after a survived pit fall (the rescued helicopter's help)
    private var lastGood = CGPoint(x: 120, y: 110)
    private var lastFootClear = CGPoint(x: 120, y: 110)   // v4.250: last grounded spot whose whole foot box was off the pit
    private var dropT = -1, dropZ: CGFloat = 0    // revive drop-in (state 0x41): z starts above the screen top, falls 1,2,3.. (cap 35) per tick until grounded
    private var dropHalf = false                 // v4.147: stage-entry drop (state 0x42): half-speed fall table[counter/2] + entrance frames, vs revive (0x41) full-speed + frame 0
    // v4.151: EffectQuake (ctor file 0x58C70, process file 0x58CD0). The exe's blit (bltViewPagePTR, file
    // 0x16AE0) copies the 320x200 view starting at buffer row EffectViewX, so the whole screen shifts UP
    // by the table value (0..3 px) and the quake's process pre-paints the exposed bottom rows with
    // palette index 0x68 — near-black #040404 in every stage palette (STAGE*.PAL / MAPOCK.PAL /
    // BOSS*.PAL all read (1,1,1)). Type 0: 7 ticks, type 1: 13, type 2: 17; the last value is 0, so
    // the view is back to normal when the effect despawns. The port's scene units are DOS map units
    // (1:1), so the table values are used as-is for the camera shift and the band height.
    private static let quakeTables: [[Int]] = [
        [0, 0, 1, 0, 2, 1, 0],
        [0, 0, 0, 0, 2, 2, 0, 0, 2, 1, 0, 1, 0],
        [0, 0, 1, 0, 2, 3, 3, 0, 0, 2, 2, 0, 2, 1, 0, 1, 0],
    ]
    private var quakeT = -1            // -1 = no quake; else the tick index into quakeTables[quakeType]
    private var quakeType = 1
    private var quakeShift: CGFloat = 0   // current upward shift in scene px (table value)
    private var quakeBand: SKSpriteNode?   // near-black band at the bottom edge, height = quakeShift
    private var camBase = CGPoint(x: 240, y: 135)   // camera position before the quake shift (refreshPlayer writes it)
    private var quakeCustom: [Int]? = nil   // v4.159: EffectQuake2 table [0, shift, shift, 0] when set (quakeType 3)
    // v4.159: game-over sequence (exe gameOver, file 0x6D880). Phase 1 = the letters drop/bounce
    // (integer physics mirrored from the exe), phase 2 = hold with sparkles until ATTACK.
    private var gameOverPhase = 0, gameOverT = 0
    private var goX = -30, goVX = 10, goDir = 1, goC = 0, goY = -120, goVY = 0, goG = 0, goBounce = 0
    private var goNodes: [SKSpriteNode] = []   // sprites 0..7 + character + 2 sparkles, cam children
    private var spawnPoint = CGPoint(x: 120, y: 110)    // exe Player +0x8a/+0x8e: the position the player was created at; A_DecideDead respawns there
    private var pHP = 56, maxHP = 56   // v4.225: Lv1 max energy (loadMaxHP table)
    private var invuln = 0
    private var walkTick = 0
    private var deadT = 0   // v4.225: ticks in .dead (auto-advance; see stepPlayer)
    // v4.225: boss-completion flags (persisted in SaveData). DOS keeps them as
    // pending bytes: DS:0x7b19 (Boss1, createObjects2 file 0x54190), DS:0x7b2a
    // (Boss3) / DS:0x7b2b (Boss2) (createObjects3 file 0x55A60); inverted here
    // (true = done). They decide the MAP002/MAP003 gate destinations in stepGates.
    private var boss1Done = false, boss2Done = false, boss3Done = false
    private var map004KeyDone = false   // v4.225: MAP004 BigRock SpecialKey already taken (persisted; no respawn/re-grant)
    private var map004SmallRockStage = 0   // v4.263: 0 intact / 1 cracked / 2 broken (DOS flag 1/2/0)
    private var map003IronPostDone = false   // v4.263: ExpIronPost exploded (flag cleared)
    private var spawnTimer = 30
    private var acc = 0.0, last = 0.0
    // v4.233: presentation sequences (game-over letters, level-up
    // animation/banner/gem) step every other tick so their real-time
    // duration matches the 30Hz originals at 60 ticks/sec.
    private var halfRateTick = 0
    private var halfRate: Bool { halfRateTick % 2 == 0 }
    // v4.215: render interpolation between logic ticks (30Hz then, 60Hz since v4.233; user
    // request: smooth 60fps). Logic/timing stays tick-based; only node
    // positions are lerped between the last two tick states. Tracking is
    // generic over scene children: every world-space mover (player,
    // camera, enemies, projectiles, elevators, parallax, effects) is a
    // direct scene child, while screen-space HUD/dialogue/boss-bar/warp
    // nodes are camera children and stay tick-rate. Buffers are reused
    // (removeAll keepingCapacity / in-place compaction), so the hot path
    // does not allocate per frame.
    private var interpNodes: [SKNode] = []
    private var interpPrev: [CGPoint] = []
    private var interpCurr: [CGPoint] = []
    private var interpSnap: [Bool] = []
    private var interpSnapAll = true   // stage load / reset / viewport change: no sliding
    private var interpRestoreOnSnap = false   // viewport change only: logic positions were not rewritten, so restore curr before re-tracking (reset/buildStage rewrite them, restoring would undo that)
    private static let interpSnapDist2: CGFloat = 40 * 40   // >40px in one tick = teleport/cut, not motion (fastest legit mover is the 35px/tick entry drop)
    // stage mode
    private let cam = SKCameraNode()
    private var bg: SKSpriteNode?
    private var backdropNodes: [SKSpriteNode] = []   // v4.223: DOS back-scroll PCX layer (ST*BACK) behind the tile image
    private var edgeFillNodes: [SKSpriteNode] = []   // v4.230 (U1): mirrored foreground beyond the stage art bounds
    private var backdropH: CGFloat = 435
    private var ockBackNodes: [(n: SKSpriteNode, dx: CGFloat, dy: CGFloat)] = []   // v4.200: MAPOCK parallax back layer (OCKBACK.PCX) behind bg; v4.214: 3x3 tiling so the expanded viewport never runs off the 656x400 layer
    private var floorMap: FloorMap?
    private var mapW: CGFloat = 480, mapH: CGFloat = 270
    private var stageSpawns: [(cls: String, x: CGFloat, y: CGFloat, done: Bool, sp: [Int]?, tag: Int)] = []
    private var arenaFloor: SKShapeNode?
    private static let eventGroups = Library.load([String: [EventGroupJSON]].self, "Data/_event_groups.json") ?? [:]
    private var eventDone: [Bool] = []
    private var pending: [(t: Int, cls: String, x: CGFloat, y: CGFloat, sp: [Int]?, hp: Int?, gem: Int, tag: Int, patrolLo: CGFloat, patrolHi: CGFloat, respawn: Bool)] = []
    /// v4.170: Trans1/Condens respawn chain timers. A Trans1 (ctor file 0x46AA0) or Condens
    /// (ctor file 0xC5130) built with EnemyInfo index 0 creates its own ControlTrans1 /
    /// ControlCondens at construction with counter 0 (stored at +0x7f, added to the control
    /// list when the enemy dies/despawns, e.g. Trans1 process file 0x47D4C); the control
    /// (process files 0x81160 / 0x81530) drops the pang warning at counter 14975 and spawns
    /// the replacement at counter 15001, which creates the next control — the Motor pattern
    /// (v4.145), NOT death-triggered. Scripted enemies with a nonzero EnemyInfo index
    /// (ControlKey1Stage2 pair 6/7, Boss1 pairs) have no self-chain.
    private var respawnTimers: [(cls: String, x: CGFloat, y: CGFloat, sp: [Int]?, hp: Int?, gem: Int, patrolLo: CGFloat, patrolHi: CGFloat, t: Int)] = []
    /// v4.154: EffectItemPang spawn warnings (exe EffectPang ctor file 0x57870 / process file 0x578B0 /
    /// show file 0x578F0): ITEM17 frame 556 + t/4, alive while t <= 28. ControlTrans1 (process file
    /// 0x81160) creates one at timer 14975, 26 ticks before the Trans1 itself spawns at timer 15001.
    private var pangs: [(node: ActorNode, t: Int)] = []
    /// v4.156: ControlKey1Stage2 (ctor file 0xB6ED0 / process file 0xB6F20, MAP002) state:
    /// 0 = waiting for the camera trigger, 1 = ambush pair armed/alive, 2 = KeyPlace release counting, 3 = done.
    private var key1Stage2State = 0
    private var key1ReleaseT = 0
    /// v4.145: Motor respawn timers (ControlMotor, process file 0x81720). Every Motor built with index 0
    /// (all stage-load Motors) creates a ControlMotor at construction with counter 0; it spawns a
    /// replacement Motor (variant 0, HP 147) at the same spot when the counter passes 15000, then deletes
    /// itself, and the replacement creates its own ControlMotor, so the chain repeats. The respawn is NOT
    /// on death — the counter runs from construction regardless of whether the Motor lives or dies.
    /// One timer per stage-load Motor, restarted in reset(); event-group Motors add theirs when they spawn.
    private var motorTimers: [(x: CGFloat, y: CGFloat, t: Int)] = []
    // pickups: ItemEnergy1/2/3 heal 25/100/50 % of max HP (process code: maxHP*pct/100 added to HP)
    private static let energyPct = ["ItemEnergy1": 25, "ItemEnergy2": 100, "ItemEnergy3": 50]
    // ItemPowerGlove1 -> inventory type 0x22 (power glove), ItemGod -> status object, +0x13e = 0x4b0 (1200 ticks) on the player
    private static let godTicks = 1200
    private var godTimer = 0
    // v4.238: DOS cheat codes (CheatCode DS:0x4394, CheatLength
    // DS:0x43d0, processCheatKey file 0x83030). In the original they are
    // typed on the keyboard DURING a stage (every playStage* loop calls
    // processCheatKey; initCheatBuffer file 0x82F90 clears the buffer on
    // stage entry) — no title/option entry. The port feeds the same
    // letters from ArenaView's cheat pad. Effects (jump table
    // CS:0x4CA0C): EPQKQ energy delta +300 / heat pending -200,
    // EPEK SpeedGlove+PowerGlove+RocketPunch+Roller x10,
    // EPWHAEJ Bomb+Mine x10, EPANWJR God 4200 ticks,
    // EPRHDWK lives +1, EPAHWHFL all of the above.
    private var cheatBuffer = ""
    // heat gauge (exe: player +0x96 gauge 0..108, +0x9a pending delta, see docs/HEAT.md)
    private var heat = 0, heatPending = 0, heatCool = 0
    private(set) var lives = 2           // spare lives (exe ds 0x7f9c, init 2 in addPlayerCPU, cap 99); ItemBonus = +1UP, A_Dead decrements
    private var freezeTimer = 0            // TimeWatch1 (exe: player +0xf7 = 1000 ticks; "enemies frozen" is a guess)
    // frames from the exe: Energy1 = 14 + t%14, Energy2 = 5 + t%8, Energy3 = 29 + t%14 (set ITEM17)
    private static let itemAnim: [String: (base: Int, n: Int)] = ["ItemEnergy1": (14, 14), "ItemEnergy2": (5, 8), "ItemEnergy3": (29, 14), "ItemPowerGlove1": (245, 25), "ItemGod": (229, 16), "ItemBomb": (224, 1), "ItemMine1": (193, 4),
        // v4.43: frame bases/counts from the items' process (ITEM17): SpeedGlove1 0x10f/20, Roller1 0x70/8, JumpShoes 0x79/12, TimeWatch1 0x86/44
        "ItemSpeedGlove1": (271, 20), "ItemRoller1": (112, 8), "ItemJumpShoes": (121, 12), "ItemTimeWatch1": (134, 44), "ItemDrink": (44, 33), "ItemDrinkHot": (78, 33), "ItemBonus": (51, 25), "ItemRocketPunch": (219, 1), "TelephoneCard": (323, 24),
        // v4.127: SpecialKey (ITEM17 frames 1491/1505/1519/1533/1547 by keys held, 13 frames; 4 keys = 1 frame). The base depends on
        // specialKey, so rebuildItems/stepItems use specialKeyAnim, not this entry's base (kept so the spawn is listed).
        // v4.196: KeyOldman (ctor file 0x7B560 / process file 0x7B5C0): ITEM17 frame 1327 + (t/3) % 16, item type 0x3a.
        "KeyOldman": (1327, 16),
        "SpecialKey": (1491, 13)]
    /// SpecialKey appearance by keys held (ITEM17 NFS frames, verified against Popple.da3 ITEM17.NFS + the pack's ITEM17.json).
    private var specialKeyAnim: (base: Int, n: Int) { let k = min(specialKey, 4); return ([1547, 1533, 1491, 1505, 1519][k], k == 4 ? 1 : 13) }   // v4.228: field sprite order by keys held
    /// v4.143: KeyDisk quest (MAP001) — exe KeyDisk ctor (file 0x7ACD0) frame base/count by disk id (55: 565/12, 56: 578/12);
    /// arrow centre (ax,ay) from KeyDisk::process (file 0x7AE40) + EffectArrowSign::show (file 0x58F20) — the show draws at
    /// (edx,ecx), not the actor position (edx,ebx); elevator (ex,ey) from KeyProcess (file 0xC4B60). The arrow is four
    /// ITEM17 triangle sprites (177 down, 178 right, 179 up, 180 left) pointing inward at (ax,ay).
    /// v4.144: MAP002/003 added. ax/ay/ex/ey are nil when the exe has none: disk 61 has no arrow and no KeyProcess branch
    /// (pickup only clears DS:0x7b12); disks 62/63 have arrows but no elevator branch (63 only clears DS:0x7b33).
    /// v4.149: MAP007 added. Disks 64/65 have no stage-start spawn — the Speaker_OPEN/KEY panels release them
    /// (Speaker_OPEN ctor file 0x136040: KeyPlace (1196,1086) holding key 64, disk at (1196,1080); Speaker_KEY ctor
    /// file 0x1353C0: KeyPlace (1036,764) holding key 65, disk at (1036,758); KeyPlace::process file 0xC4FC0
    /// releases the disk 60 ticks after activation). The port has no speaker dialog/password/switches, so walking up
    /// to the panel PlayButton (1264,1080)/(936,760) runs the Speaker dialog (v4.177, stepSpeakers),
    /// whose completion starts the 60-tick KeyPlace release;
    /// the disk then uses this table's pickup path. Frames from the KeyDisk ctor (file 0x7ACD0): 64: 1550/8, 65: 1558/8.
    /// Adding the MAP007 rows also gates their elevators (248,1072)/(656,920) to inactive at stage setup (below).
    private struct KeyDiskQuest { let x: CGFloat; let y: CGFloat; let id: Int; let base: Int; let n: Int; let ax: CGFloat?; let ay: CGFloat?; let ex: CGFloat?; let ey: CGFloat? }
    private static let keyDiskQuests: [String: [KeyDiskQuest]] = [
        "MAP001": [
            KeyDiskQuest(x: 300, y: 1160, id: 55, base: 565, n: 12, ax: 475, ay: 1012, ex: 448, ey: 1080),
            KeyDiskQuest(x: 836, y: 662, id: 56, base: 578, n: 12, ax: 171, ay: 482, ex: 144, ey: 736),
        ],
        "MAP002": [
            KeyDiskQuest(x: 1965, y: 854, id: 59, base: 1355, n: 12, ax: 1036, ay: 551, ex: 1008, ey: 1016),
            KeyDiskQuest(x: 1124, y: 957, id: 60, base: 1370, n: 6, ax: 40, ay: 341, ex: 616, ey: 896),
            KeyDiskQuest(x: 947, y: 1010, id: 61, base: 1377, n: 28, ax: nil, ay: nil, ex: nil, ey: nil),
        ],
        "MAP003": [
            KeyDiskQuest(x: 1467, y: 865, id: 62, base: 1452, n: 12, ax: 1095, ay: 913, ex: nil, ey: nil),
            KeyDiskQuest(x: 1091, y: 1067, id: 63, base: 1465, n: 16, ax: 2441, ay: 556, ex: nil, ey: nil),
        ],
        "MAP007": [
            KeyDiskQuest(x: 1196, y: 1080, id: 64, base: 1550, n: 8, ax: 267, ay: 923, ex: 248, ey: 1072),
            KeyDiskQuest(x: 1036, y: 758, id: 65, base: 1558, n: 8, ax: 675, ay: 475, ex: 656, ey: 920),
        ],
    ]
    private func keyDiskQuest(atX x: CGFloat, y: CGFloat) -> KeyDiskQuest? {
        Self.keyDiskQuests[stage]?.first { $0.x == x && $0.y == y }
    }
    /// ArrowMove table (exe DS:0x2c18, file 0x153218): the arrow's bobbing offset, ArrowMove[(t/2) % 12].
    private static let arrowMove: [Int] = [0, 1, 2, 3, 4, 5, 5, 4, 3, 2, 1, 0]
    private struct ArrowSign { let cx: CGFloat; let cy: CGFloat; var nodes: [SKSpriteNode]; var t: Int }
    private var arrowSigns: [ArrowSign] = []
    /// v4.149: Speaker KeyPlace release state (exe KeyPlace::process, file 0xC4FC0) — the MAP007 disks are not
    /// stage-start spawns, so they are not built by rebuildItems; stepSpeakers() releases them after the
    /// Speaker dialog, on the exe's 60-tick KeyPlace timer. Reset per stage entry in reset().
    private var speakerTimers: [Int: Int] = [:]   // disk id -> ticks left until the KeyPlace releases it
    private var speakerDone: Set<Int> = []        // disk ids already released this stage session
    // v4.177: Speaker dialog/cutscene state (ControlSpeaker_ST7 process file 0x134AE0).
    private var speakerPhase = 0        // 0 idle, 1 pan+eye-open, 3/4/5/6 OPEN cliff pan/wait/pan-back/wait
    private var speakerPanel = ""       // "OPEN" / "KEY" / "PASSWD"
    private var speakerT = 0
    private var speakerTick = 0
    private var speakerDialogDone: Set<String> = []
    private var speakerPasswdRepeat = false
    private var speakerEyeNodes: [ActorNode] = []
    // v4.285: Speaker face animation state (ControlSpeaker_ST7 process file 0x134AE0):
    // per-panel blink counter +0x3B, face tick for the mouth blink (+0x10), and the
    // non-locking eye-close run (state 5) after a dialog ends.
    private var speakerBlinkT = [0, 0, 0]
    private var speakerFaceTick = 0
    private var speakerClosePanel = ""
    private var speakerCloseT = -1
    // v4.178: password keypad / power switches / Piano_WAY bridge (persisted progress).
    private var speakerPasswordSolved = false   // exe DS:0x7bd5 == 0
    private var speakerPowerOn = false          // exe DS:0x7bc9 == 0
    private var speakerBridgeDone = false       // exe DS:0x7bc6 == 0
    private var keypadEntry: [Int] = []
    private var keypadState = 0                 // exe ControlKeyScreen +0x1d: 0 input, 1 fail wait, 2 solved
    private var keypadT = 0
    private var keypadPressed: Set<Int> = []    // button indices currently stood on (edge trigger)
    private var keypadNodes: [ActorNode] = []   // v4.285: world display (panel + blink + symbols + status), exe show coords
    private var powerSwitches: [Bool] = [false, false, false]
    private var powerSwitchNodes: [ActorNode] = []
    private var bridgeKeysShown = 0
    private var bridgeNodes: [ActorNode] = []
    /// v4.168: KeyDisk ids already picked this run (persisted in SaveData). DOS keeps a
    /// spawn-gate + arrow byte per disk in Stage1/2/3/7SAVE (KeyDisk::process file
    /// 0x7AE40 clears the gate; KeyProcess file 0xC4B60 clears the arrow byte on use;
    /// createObjects1/2/3/7 rebuild disk/arrow/elevator from them). The port's pickup
    /// already does the key-use half (arrow + elevator start, v4.143), so picked ==
    /// used here: on re-entry the disk and arrow stay gone and the elevator is active.
    private var pickedKeyDisks: Set<Int> = []
    private var itemTick = 0
    // inventory (player +0xa0 list, count cap 99): bombs = type 0x20, mines = type 0x21
    private(set) var bombs = 0, mines = 0
    private(set) var rockets = 0         // type 0x24 (ItemRocketPunch) inventory
    // v4.226: timed consumables. DOS model (audit): pickups add inventory
    // count, activating consumes 1 and runs a 1000-tick timer — PowerGlove
    // (0x22, damage fields 0x161-0x167 + 0x16b-0x16e and the rocket +0x89
    // doubled; catch/thunder not), SpeedGlove (0x23, attack speed, NOT
    // move speed), Roller (0x25, WalkFast/RunFast speeds), RocketPunch
    // (0x24, fist can be fired while the timer runs), JumpShoes (A_JumpHigh
    // table; pickup also starts a 400-tick timer, re-pickup while active
    // sets 1000). The old permanent glove flag and speedMul are gone.
    private(set) var powerGloves = 0, speedGloves = 0, rollers = 0, jumpShoes = 0
    private var powerGloveTimer = 0, speedGloveTimer = 0, rollerTimer = 0, rocketTimer = 0, jumpShoesTimer = 0
    private static let timedItemTicks = 1000
    private struct Rocket { let node: ActorNode; var x: CGFloat; let y: CGFloat; let dir: CGFloat; var t = 0; var vx: CGFloat = 0; var returning = false; var hitIds: Set<Int> = [] }   // v4.227: accelerates +-6/tick^2, returns, hits both ways
    private var rocketFlying: [Rocket] = []
    // PlayerCPU/FAN A_ThrowBomb / A_DropMine: frame base, release tick, last tick (from the exe)
    private static let useAnim: [String: [(base: Int, release: Int, end: Int)]] = [
        "CPU": [(1622, 23, 32), (1709, 20, 29), (1657, 30, 50)],
        "FAN": [(1618, 27, 46), (1720, 20, 33), (1667, 30, 51)]]
    private struct Planted { let node: ActorNode; var x: CGFloat; var y: CGFloat; var t: Int; let kind: Int; var dir: CGFloat; var z: CGFloat = 0; var vz: CGFloat = 0; var settled = false; var apex = 9; var grav = 0; var airT = 0; var speed: CGFloat = 3; var floorZ: CGFloat = 0 }   // v4.227: bomb z-throw/bounce, mine z test; v4.286: kind 2 = exe ItemBomb bounce fields (+0x3d/+0x49/+0x45/+0x39)
    private var planted: [Planted] = []
    private struct Missile { var node: SKShapeNode; var x: CGFloat, y: CGFloat; var vx: CGFloat, vy: CGFloat; var ex: Int, ey: Int; var t = 0 }
    private var missiles: [Missile] = []
    // v4.229: Ock ground-attack Popple projectile (scanAttack file
    // 0x13C810): vx +-8, spawned at z +34, 11 damage. Drawn as a shape
    // node like Miss (no sprite identified).
    private struct PoppleShot { var node: SKShapeNode; var x: CGFloat, y: CGFloat; var vx: CGFloat; var t = 0 }
    private var poppleShots: [PoppleShot] = []
    private var items: [(cls: String, x: CGFloat, y: CGFloat, node: ActorNode?, n: Int, key: String)] = []   // v4.228: key = one-time stage-item id ("" = drop, respawns freely)
    private var pickedItems: Set<String> = []   // v4.228: one-time stage items taken (persisted in SaveData.pickedItems)
    private var eventItems: [(cls: String, x: CGFloat, y: CGFloat, n: Int, key: String)] = []   // v4.228: ev:true items, dropped on proximity (see rebuildItems)
    private var armedMines: [(x: CGFloat, y: CGFloat, node: ActorNode)] = []   // v4.228: MAP007 placed mines (n=0) are armed hazards, not pickups
    private var diodCtrlT = -1, diodCtrlCount = 0   // v4.228: MAP001 ControlKey2Stage1 Diod spawner counter/count
    // v4.286: ControlKey2Stage1 exact state (process VA 0x8B3A0): state 1 releases
    // the 7 prebuilt Diods every 70 ticks; state 2 runs three death-gated waves
    // (A +0x1c=3 timer +0x04, B +0x1d=3 timer +0x18, C flags +0x1e..+0x20).
    private var diodState286 = 0, diodT286 = 0
    private var diodWaveA286 = 3, diodTimerA286 = 0, diodWaveB286 = 3, diodTimerB286 = 0
    private var diodWaveC286 = [true, true, true]
    private var diodSlotIds286: [Int] = Array(repeating: -1, count: 16)   // EnemyInfo slots start..start+15
    // v4.286: MotorBoss Prop boomerang (Prop process VA 0xC17F0, state 102 spawn).
    private struct Prop286 { let node: ActorNode; var x: CGFloat; let y: CGFloat; var z: CGFloat; let left: Bool; var state = 100; var t = 0 }
    private var props286: [Prop286] = []
    // v4.283 state (tags: 25 MAP003 Bolt pair, 30 jail Tracer pair, 31 MAP000 Disc,
    // 32-34 MAP000 Stander trio, 35 MAP000 Trans wave, 36 MAP000 final wave, 37 MAPBOSS3 Roaches)
    private var wave3State = 0, wave4State = 0
    private var jailTracerSeen = false
    private var jailGemDone = false   // persisted: exe DS:0x7aca (Stage1SAVE+6) cleared by Control2Stage1
    private var effectFx: [(node: ActorNode, t: Int, x: CGFloat, y: CGFloat)] = []
    private var goArrowState = 0, goArrowT = 0
    private var goArrowNodes: [ActorNode] = []
    private var goArrowX: CGFloat = 0, goArrowVX: CGFloat = 0
    private var diodBoardNodes: [ActorNode] = []
    private var diodWaveDone = false
    private var inStage: Bool { floorMap != nil }
    private var worldW: CGFloat { inStage ? mapW : size.width }

    private var chr: ArenaConfig.Char? { cfg?.chars[character] }

    /// Session line for the diagnostic log (v4.128): who is playing, with which toggles.
    private func logSession(_ why: String) {
        GameLog.log("SESSION \(why) v4.290 char=\(character) level=\(level) stage=\(stage.isEmpty ? "flat" : stage) powerGloves=\(powerGloves) heights=\(heights) sfx=\(Sfx.enabled) bgm=\(Bgm.enabled)")
    }

    override init(size: CGSize) {
        super.init(size: size)
        Breadcrumb.log("ArenaScene init start cfg=\(cfg != nil)")
        // v4.214: the viewport size is set from the display aspect
        // (setViewport, driven by ArenaView's GeometryReader) and matches
        // it, so aspectFit fills the screen with no bars and no distortion;
        // only past the caps (ultra-wide / portrait) does it letterbox the
        // capped viewport instead of cropping below 480x270.
        scaleMode = .aspectFit
        backgroundColor = .black   // v4.203: bars / beyond-map fill are black, like the original
        rebuildPlayer()
        Breadcrumb.log("ArenaScene player built")
        addChild(debugLayer); debugLayer.zPosition = 5000; debugLayer.isHidden = true
        hud.fontSize = 8; hud.fontColor = .white; hud.horizontalAlignmentMode = .left; hud.verticalAlignmentMode = .top; hud.zPosition = 6000
        addChild(hud)
        let floor = SKShapeNode(rect: CGRect(x: 0, y: floorMin - 8, width: size.width, height: floorMax - floorMin + 60))
        floor.fillColor = SKColor(white: 0.25, alpha: 1); floor.strokeColor = .clear; floor.zPosition = -10
        addChild(floor); arenaFloor = floor
        addChild(cam); camera = cam
        cam.position = CGPoint(x: size.width / 2, y: size.height / 2)   // flat arena at launch used to render with the camera at (0,0)
        hud.removeFromParent(); cam.addChild(hud)
        // v4.222: DOS bottom-left cluster; positions set in layoutViewport.
        hudIcon.zPosition = 6000; cam.addChild(hudIcon)
        hudOtherIcon.zPosition = 5997; hudOtherIcon.alpha = 0.75; cam.addChild(hudOtherIcon)   // v4.239: behind the active icon
        hudOtherFrame.path = CGPath(roundedRect: CGRect(x: 0, y: -4, width: ArenaScene.hudBarFrameW, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil)
        hudOtherFrame.fillColor = SKColor(white: 0.08, alpha: 0.85)
        hudOtherFrame.strokeColor = SKColor(white: 0.55, alpha: 1); hudOtherFrame.lineWidth = 1.2
        hudOtherFrame.zPosition = 5996; cam.addChild(hudOtherFrame)
        hudOtherFill.anchorPoint = CGPoint(x: 0, y: 0.5); hudOtherFill.zPosition = 5997; cam.addChild(hudOtherFill)
        // v4.230: sprite gem/level row, top-left anchored (layoutViewport)
        hudGemIcon.anchorPoint = CGPoint(x: 0, y: 1); hudGemIcon.zPosition = 6000; cam.addChild(hudGemIcon)
        for n in hudGemDigits + hudLvNodes { n.anchorPoint = CGPoint(x: 0, y: 1); n.zPosition = 6000; cam.addChild(n) }
        for n in [hudLives1, hudLives2] { n.anchorPoint = CGPoint(x: 0, y: 0.5); n.zPosition = 6000; cam.addChild(n) }
        // metallic rounded frames: silver border, dark track (DOS look)
        for (f, h) in [(hpFrame, CGFloat(10)), (heatFrame, CGFloat(8))] {
            f.path = CGPath(roundedRect: CGRect(x: 0, y: -h / 2, width: ArenaScene.hudBarFrameW, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
            f.fillColor = SKColor(white: 0.08, alpha: 0.92)
            f.strokeColor = SKColor(white: 0.82, alpha: 1); f.lineWidth = 1.6
            f.zPosition = 5999; cam.addChild(f)
        }
        for n in [hpBarFill, hpShine, heatBarFill, heatShine, hpSeg2, hpSeg3] {
            n.anchorPoint = CGPoint(x: 0, y: 0.5); n.zPosition = 6000; cam.addChild(n)
        }
        layoutViewport()
        buildPool()
        Breadcrumb.log("ArenaScene pool built")
        reset()
        logSession("init")
        Breadcrumb.log("ArenaScene init done")
    }
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    // MARK: v4.214 dynamic viewport (expand the visible map to the device aspect)
    //
    // User request: instead of black bars, show more of the map. The viewport
    // never shows less than the old 480x270. Phone and pad layouts are
    // separate presets (EPoppleLayout in ArenaView.swift):
    // - Phone landscape (aspect >= 16:9, ~19.5:9): height 270,
    //   width = 270 * aspect (~585), capped at 640 (ultra-wide).
    //   Phone portrait keeps 480x270 letterboxed (no tall-slit expansion).
    // - Pad landscape (4:3): width 480, height = 480 / aspect = 360.
    //   Pad portrait: height capped at 480 (480x480, top/bottom bars).
    // The map itself runs full-bleed under the notch/Dynamic Island; HUD,
    // boss bar, keypad and dialogue anchoring are inset by the safe area
    // converted to scene units (safeInsetsScene), and the overlay controls
    // respect the safe area in ArenaView.
    // DOS view was 320x200 and the port's 480x270 already deviated; the
    // expanded view is a further documented deviation (ARENA.md v4.214).
    // Scripted camera targets/triggers keep their 480x270-reference framing:
    // pan targets are absolute centres (clamped into the map in
    // refreshPlayer) and view-edge triggers read refViewX/refViewTop, so
    // event timing does not shift with the device aspect.
    /// Safe-area insets in scene units (converted in setViewport): how much
    /// of each viewport edge is under the notch/Dynamic Island/home
    /// indicator. HUD-class anchoring adds these; the map ignores them.
    private var safeInsetsScene: (left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat) = (0, 0, 0, 0)
    override func didMove(to view: SKView) {
        super.didMove(to: view)
        refreshSafeInsetsFromView()
    }

    /// v4.230 (U2): cross-check the SwiftUI-reported safe area against
    /// the SKView's own safeAreaInsets (the measuring GeometryReader
    /// ignores the safe area, so its reported insets are not trusted
    /// alone — GEM/LV was clipped by the notch/rounded corner on
    /// device). Takes the per-edge maximum, converted to scene units
    /// through the aspect-fit presentation like setViewport.
    private var refreshingSafeInsets = false
    private func refreshSafeInsetsFromView() {
        guard !refreshingSafeInsets, let v = view, v.bounds.width > 0, v.bounds.height > 0 else { return }
        let fit = min(v.bounds.width / size.width, v.bounds.height / size.height)
        guard fit > 0 else { return }
        let barX = (v.bounds.width - size.width * fit) / 2
        let barY = (v.bounds.height - size.height * fit) / 2
        let sa = v.safeAreaInsets
        let merged = (left: max(safeInsetsScene.left, max(0, (sa.left - barX) / fit)),
                      right: max(safeInsetsScene.right, max(0, (sa.right - barX) / fit)),
                      top: max(safeInsetsScene.top, max(0, (sa.top - barY) / fit)),
                      bottom: max(safeInsetsScene.bottom, max(0, (sa.bottom - barY) / fit)))
        if abs(merged.left - safeInsetsScene.left) > 0.5 || abs(merged.right - safeInsetsScene.right) > 0.5
            || abs(merged.top - safeInsetsScene.top) > 0.5 || abs(merged.bottom - safeInsetsScene.bottom) > 0.5 {
            safeInsetsScene = merged
            refreshingSafeInsets = true
            layoutViewport()
            refreshingSafeInsets = false
            GameLog.log("SAFE scene=(\(Int(merged.left)),\(Int(merged.right)),\(Int(merged.top)),\(Int(merged.bottom))) view=(\(Int(sa.left)),\(Int(sa.right)),\(Int(sa.top)),\(Int(sa.bottom)))")
        }
    }

    func setViewport(for viewSize: CGSize, safeArea: (left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat) = (0, 0, 0, 0)) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let layout = EPoppleLayout.current
        let aspect = viewSize.width / viewSize.height
        let target: CGSize
        if aspect >= 480.0 / 270.0 {
            target = CGSize(width: min(layout.maxViewportWidth, 270 * aspect), height: 270)
        } else if aspect < 1 && layout.portraitLetterbox {
            target = CGSize(width: 480, height: 270)   // phone portrait: letterboxed, controls below the game
        } else {
            target = CGSize(width: 480, height: min(layout.maxViewportHeight, 480 / aspect))
        }
        // Convert the pt safe-area insets to scene units through the
        // aspect-fit presentation (accounting for letterbox bars when a cap
        // or phone-portrait letterbox leaves some).
        let fit = min(viewSize.width / target.width, viewSize.height / target.height)
        let barX = (viewSize.width - target.width * fit) / 2
        let barY = (viewSize.height - target.height * fit) / 2
        let insets = (left: max(0, (safeArea.left - barX) / fit),
                      right: max(0, (safeArea.right - barX) / fit),
                      top: max(0, (safeArea.top - barY) / fit),
                      bottom: max(0, (safeArea.bottom - barY) / fit))
        let sizeChanged = abs(target.width - size.width) > 0.5 || abs(target.height - size.height) > 0.5
        let insetsChanged = abs(insets.left - safeInsetsScene.left) > 0.5 || abs(insets.right - safeInsetsScene.right) > 0.5
            || abs(insets.top - safeInsetsScene.top) > 0.5 || abs(insets.bottom - safeInsetsScene.bottom) > 0.5
        guard sizeChanged || insetsChanged else { return }
        interpSnapAll = true; interpRestoreOnSnap = true   // v4.215: rotation/resize reframes the camera; do not slide into it
        safeInsetsScene = insets
        if sizeChanged {
            size = target   // didChangeSize -> layoutViewport
            GameLog.log("VIEWPORT scene=\(Int(target.width))x\(Int(target.height)) view=\(Int(viewSize.width))x\(Int(viewSize.height)) safeScene=(\(Int(insets.left)),\(Int(insets.right)),\(Int(insets.top)),\(Int(insets.bottom)))")
        } else {
            layoutViewport()   // notch side flipped (180 rotation), same size
        }
        refreshSafeInsetsFromView()   // v4.230 (U2)
        refreshPlayer()
    }
    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        layoutViewport()
    }
    /// Re-anchor every screen-space node to the current viewport. Safe to
    /// call before the stage/HUD children exist (didChangeSize can fire
    /// from the superclass initialiser): every node touched is optional or
    /// a stored property with a default.
    private func layoutViewport() {
        // v4.243: HUD cluster moved top-left under the GEM/LV row
        // (user request; the v4.222 bottom-left cluster sat offset
        // right of the joystick, which put the 116-wide bars near
        // screen centre on a 585-wide phone viewport and the icons
        // far from the bars). Bar/icon sizes are unchanged native
        // scene units (HP frame 116x10, fill 108) at any viewport.
        // Cluster width 160 from the safe-left edge ends at x=-78 on
        // phone (585 wide, safe-left 40) / x=-66 on pad (480 wide),
        // clear of the centred boss bar (x -58..62).
        // v4.223: DOS layout at native scale: gem/LV small top-left
        // (Gemstatus at screen (4,4)); bottom-left icon + orange lives
        // digits, 108px energy bar above 108px heat gauge.
        // v4.230 (U2/P3): sprite gem/level row inset by the safe area
        // plus a rounded-corner margin on both landscape orientations
        // (notch left or right); the timer suffix label sits under it.
        // v4.236: spacing from the actual ITEM17 sprite sizes (gem icon
        // 16x12, digits 8x8 in 8px cells, L 8x12, V 12x12): the old 14px
        // digit start overlapped the 16px icon and the 8px LV spacing
        // overlapped the 12px V into the level digit (garbled glyphs in
        // the user screenshot). Extra top/left margin clears the rounded
        // corner even if the safe-area report lags a rotation.
        let gemX = -size.width / 2 + safeInsetsScene.left + 16
        let gemY = size.height / 2 - safeInsetsScene.top - 16   // v4.243: extra top margin (GEM row sat against the top black band in the user screenshot)
        hudGemIcon.position = CGPoint(x: gemX, y: gemY)
        for (i, n) in hudGemDigits.enumerated() { n.position = CGPoint(x: gemX + 18 + CGFloat(i) * 8, y: gemY) }
        let lvX = gemX + 18 + 7 * 8 + 6
        hudLvNodes[0].position = CGPoint(x: lvX, y: gemY)          // L (8 wide)
        hudLvNodes[1].position = CGPoint(x: lvX + 8, y: gemY)      // V (12 wide)
        hudLvNodes[2].position = CGPoint(x: lvX + 20, y: gemY)     // level digit
        // v4.243: cluster under GEM/LV (gem row is 12 tall, top-anchored
        // at gemY): inactive gauge, active HP bar, heat bar stacked
        // downward; icons + lives at the left of the bars; the suffix
        // label under the cluster.
        hud.position = CGPoint(x: gemX, y: gemY - 62)
        hudOtherIcon.position = CGPoint(x: gemX + 2, y: gemY - 27)   // v4.239: inactive, up-left behind the active icon
        hudOtherFrame.position = CGPoint(x: gemX + 44, y: gemY - 20) // v4.246: same left edge as HP/heat (was +36, right edge ended 8 short)
        hudOtherFill.position = CGPoint(x: gemX + 48, y: gemY - 20)
        hudIcon.position = CGPoint(x: gemX + 10, y: gemY - 36)
        hudLives2.position = CGPoint(x: gemX + 22, y: gemY - 36)   // tens (DOS x20)
        hudLives1.position = CGPoint(x: gemX + 22, y: gemY - 36)   // ones; shifted right in update when tens shown
        hpFrame.position = CGPoint(x: gemX + 44, y: gemY - 30)
        hpBarFill.position = CGPoint(x: gemX + 48, y: gemY - 30)
        hpShine.position = CGPoint(x: gemX + 48, y: gemY - 28.5)
        hpSeg2.position = CGPoint(x: gemX + 48, y: gemY - 26.5)   // v4.230: 2nd 108px segment row
        hpSeg3.position = CGPoint(x: gemX + 48, y: gemY - 33.5)   // v4.230: 3rd segment row
        heatFrame.position = CGPoint(x: gemX + 44, y: gemY - 42)
        heatBarFill.position = CGPoint(x: gemX + 48, y: gemY - 42)
        heatShine.position = CGPoint(x: gemX + 48, y: gemY - 41)
        if let floor = arenaFloor {
            floor.path = CGPath(rect: CGRect(x: 0, y: floorMin - 8, width: size.width, height: floorMax - floorMin + 60), transform: nil)
        }
        if !inStage {
            camBase = CGPoint(x: size.width / 2, y: size.height / 2)
            cam.position = camBase
            px = min(max(px, 10), max(10, size.width - 10))
        }
        updateBackdrop()
        layoutBossBar()
        layoutWarpTransit()
        spclOverlay?.size = size
        entryFadeNode?.size = size   // v4.230 (P4)
        updateQuakeBand()
        if dialogActive { positionDialogBubble() }   // v4.285: keypad display is world-anchored, no layout pass
        for (i, n) in readyNodes.enumerated() { n.position = dosScreenPoint(i == 0 ? 130 : 162, 80) }   // v4.221: READY fixed-screen anchor
        if let n = hqDlgNode, !n.isHidden { positionHQBubble() }   // v4.273
    }
    /// DOS 320x200 screen coords -> camera-space point at the same native
    /// offset from the view centre (dialogue bubbles). v4.221: was the
    /// same screen FRACTION of the viewport (v4.214), which drifted the
    /// bubble away from its speaker whenever the viewport outgrew the
    /// 320-wide DOS view — bubble sprites are native-size and actors sit
    /// at native scene-unit offsets from the scripted camera centre, so
    /// the anchor must too (Event3: guard at centre-54, bubble anchor
    /// centre-22; fraction scaling put it at centre-40 on a 585-wide
    /// phone view while the map-edge camera clamp had shifted the guard
    /// to centre+77).
    private func dosScreenPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        // Clamped into the safe rect so a bubble origin never sits under the
        // notch/Dynamic Island (compromise: the bubble sprite is native-size
        // and extends right/down from its origin, so exact safe framing of
        // the whole sprite is not possible without moving it off the
        // speaker; origin clamping keeps its anchor visible).
        let px = x - 160
        let py = 100 - y
        return CGPoint(x: min(max(px, -size.width / 2 + safeInsetsScene.left), size.width / 2 - safeInsetsScene.right),
                       y: min(max(py, -size.height / 2 + safeInsetsScene.bottom), size.height / 2 - safeInsetsScene.top))
    }
    /// v4.273: speech-bubble sprite geometry relative to the TalkBox
    /// origin, from the frame's first part (the bubble outline; the
    /// rest are glyphs). ActorNode places parts top-left anchored at
    /// (ox, -oy), so the outline bounds in scene (y-up) coords are
    /// x ox...ox+w, y -oy-h...-oy. Tail-tip offsets measured offline
    /// from the TALK*X sprite alpha: standard left-tail bubbles
    /// (first part ox >= 0, e.g. TALK1X 194) tip at about (2, 38);
    /// right-tail bubbles (ox < 0, e.g. 195) tip at about (77, 42);
    /// tall shout bubbles (156x148) spike down at about
    /// (ox + w - 58, -oy - h + 45). Used to clamp the whole bubble
    /// (not just its origin) into the safe area and to anchor the
    /// tail at the speaker in follow-camera dialogues.
    private func bubbleGeometry(set: String, frame: Int) -> (bounds: CGRect, tail: CGPoint, tailRight: Bool) {
        guard let fs = Library.frameSet(set), frame >= 0, frame < fs.frames.count,
              fs.frames[frame].p.count >= 3,
              let part = Library.partTexture(set: set, index: fs.frames[frame].p[0]) else {
            return (CGRect(x: 0, y: 0, width: 140, height: 98), CGPoint(x: 2, y: 38), false)
        }
        let ox = CGFloat(fs.frames[frame].p[1]), oy = CGFloat(fs.frames[frame].p[2])
        let w = part.1.width, h = part.1.height
        let bounds = CGRect(x: ox, y: -oy - h, width: w, height: h)
        if h >= 140 {
            let tail = CGPoint(x: ox + w - 58, y: -oy - h + 45)
            return (bounds, tail, tail.x > ox + w / 2)
        }
        if ox < -10 { return (bounds, CGPoint(x: min(79, ox + w - 5), y: 42), true) }
        if w > 100 { return (bounds, CGPoint(x: ox + 2, y: 38), false) }
        return (bounds, CGPoint(x: ox + w / 2, y: 0), false)
    }
    /// v4.273: shift a bubble origin the minimum amount that puts the
    /// whole outline inside the safe rect (notch/Dynamic Island and
    /// rounded corners clear on phone 585x270 and pad 480x360). The
    /// tail moves with the bubble, so it keeps pointing at the
    /// speaker as closely as the safe area allows.
    private func clampBubble(_ origin: CGPoint, _ bounds: CGRect) -> CGPoint {
        var o = origin
        let minX = -size.width / 2 + safeInsetsScene.left + 2
        let maxX = size.width / 2 - safeInsetsScene.right - 2
        let minY = -size.height / 2 + safeInsetsScene.bottom + 2
        let maxY = size.height / 2 - safeInsetsScene.top - 2
        if bounds.width <= maxX - minX {
            o.x = min(max(o.x, minX - bounds.minX), maxX - bounds.maxX)
        } else { o.x = (minX + maxX) / 2 - (bounds.minX + bounds.maxX) / 2 }
        if bounds.height <= maxY - minY {
            o.y = min(max(o.y, minY - bounds.minY), maxY - bounds.maxY)
        } else { o.y = (minY + maxY) / 2 - (bounds.minY + bounds.maxY) / 2 }
        return o
    }
    /// v4.273: authored DOS bubble origin in camera space, shifted by
    /// the composition-centre offset (raw DOS framing centre minus
    /// the actual camera centre). This world-anchors the bubble:
    /// when the v4.271 pan clamp or a centred small map moves the
    /// camera away from the DOS framing, actors and bubble shift
    /// together and the tail keeps its authored relation to the
    /// speaker (HQ page 4: bubble origin DOS (120,135), player at
    /// DOS screen x 102; clamped phone camera centre 2903 vs raw
    /// 3038 shifted the player +135 right of the unshifted bubble,
    /// tail pointing at empty space — user screenshot).
    private func compositionBubblePoint(x: CGFloat, y: CGFloat, centre: CGPoint?) -> CGPoint {
        var p = CGPoint(x: x - 160, y: 100 - y)
        if let c = centre { p.x += c.x - camBase.x; p.y += c.y - camBase.y }
        return p
    }
    /// 480x270-reference view edges for scripted triggers: event timing was
    /// tuned against these, so they must not move with the device aspect.
    private var refViewX: CGFloat { camBase.x - 240 }
    private var refViewTop: CGFloat { sceneY(camBase.y + 135) }
    /// v4.230 (P1/U1): DOS view-edge bounds. The exe clamps ViewX to
    /// 0...MapX*16-324 (view right edge <= mapW-4) with per-stage
    /// exceptions (Stage0 ViewX min 1112 — the spawn platform art is
    /// cut at x1104 and DOS never shows the cut; Boss2 ViewX max 184).
    /// Adapted to the wide viewport by clamping the view EDGES to the
    /// DOS bounds (not the centre), so a 585-wide phone view anchored
    /// at Stage0's left bound keeps the platform floor running to the
    /// screen edge exactly like DOS, player off-centre. Bounds whose
    /// span is narrower than the viewport (boss rooms, special room)
    /// centre, and the mirrored edge fill (buildEdgeFill) covers the
    /// overscroll. MAPBOSS4/MAP003EV bounds are their entry-view /
    /// opaque-art edges (interpretation, see ARENA.md v4.230).
    private var dosViewLeftBound: CGFloat {
        switch stage {
        case "MAP000": return 1112
        case "MAPBOSS4": return 132
        default: return 0
        }
    }
    private var dosViewRightBound: CGFloat {
        switch stage {
        case "MAPBOSS2": return 184 + 320
        case "MAP003EV": return 1400
        default: return mapW - 4
        }
    }
    /// Clamp a camera centre so the viewport edges stay inside the DOS
    /// view bounds (maps/bounds narrower than the viewport centre,
    /// mirrored edge fill around).
    private func clampedCamera(_ p: CGPoint) -> CGPoint {
        guard inStage else { return CGPoint(x: size.width / 2, y: size.height / 2) }
        let lo = dosViewLeftBound, hi = dosViewRightBound
        let x = hi - lo <= size.width ? (lo + hi) / 2 : min(max(p.x, lo + size.width / 2), hi - size.width / 2)
        let y = mapH <= size.height ? mapH / 2 : min(max(p.y, size.height / 2), mapH - size.height / 2)
        return CGPoint(x: x, y: y)
    }

    /// v4.230 (P1): DOS follow camera (Player::processViewXY, file
    /// 0x3DF10). Player screen x 100...220 of the 320-wide DOS view:
    /// camera still; outside, it moves 1/2/3/4 px/tick by distance
    /// bands (x<100/<90/<80/<40, x>220/>230/>240/>280). Vertical:
    /// y<85/75/55/30 or y>H-40/-30/-20/-10 (H=200). Adapted to the
    /// expanded viewport by centring the DOS deadzone in it: the
    /// bands are measured from the viewport centre with the DOS
    /// offsets (deadzone half-width 60 around centre, band edges at
    /// 60/70/80/120 px from centre; vertical deadzone 15 above to
    /// 60 below the DOS centre line, bands beyond). The camera state
    /// is camBase itself, so entry framing (dosViewCentre) seeds it
    /// and the deadzone takes over with no snap jump (the v4.222
    /// hold-then-snap is removed). Speed cap 4 px/tick is DOS; a
    /// teleport/respawn far from the camera re-seeds via reset/
    /// refreshPlayer snap paths, not here.
    private var lastFollowTick = -1
    private func stepFollowCamera() {
        guard tickNow != lastFollowTick else { return }   // once per logic tick (refreshPlayer has other callers)
        lastFollowTick = tickNow
        // v4.290: in the MAP000 east visual-z area the sprite is
        // drawn at py + playerVisualZ (up to +175 on the canister
        // top / gate shelf); follow the drawn row or the player
        // walks off the top of the view there.
        let effPy = py + ((stage == "MAP000" && px > 2550) ? playerVisualZ : 0)
        // Teleport/respawn far outside the view: re-seed on the player
        // (DOS scroll logic snaps in this case too), no long pan.
        if abs(px - camBase.x) > size.width / 2 + 80 || abs(effPy - camBase.y) > size.height / 2 + 80 {
            camBase = clampedCamera(CGPoint(x: px, y: effPy + 40))
            return
        }
        let dx = px - camBase.x   // player offset from view centre
        let speedX: CGFloat
        switch abs(dx) {
        case ..<60: speedX = 0
        case ..<70: speedX = 1
        case ..<80: speedX = 2
        case ..<120: speedX = 3
        default: speedX = 4
        }
        if speedX > 0 { camBase.x += dx > 0 ? speedX : -speedX }
        // Vertical: DOS screen y from top; player py is scene y (up).
        // DOS centre line y=100; deadzone top 85 (15 above centre),
        // bottom 160 (60 below). Bands above: 75/55/30 (25/45/70
        // above centre); below: 170/180/190 (70/80/90 below centre).
        let dy = effPy - camBase.y   // + = player above centre (v4.290: drawn row)
        let speedY: CGFloat
        if dy > 15 {
            speedY = dy < 25 ? 1 : dy < 45 ? 2 : dy < 70 ? 3 : 4
            camBase.y += speedY
        } else if dy < -60 {
            let below = -dy
            speedY = below < 70 ? 1 : below < 80 ? 2 : below < 90 ? 3 : 4
            camBase.y -= speedY
        }
        camBase = clampedCamera(camBase)
    }

    private func rebuildPlayer() {
        player.removeFromParent()
        // level sets (CPULV1X..5X, CPULVSPX) share frame numbering and hit points with LV1; only decoration parts differ
        let levelSet = character + "LV" + (level == "Sp" ? "SP" : level) + "X"
        let useSet = Library.frameSet(levelSet) != nil ? levelSet : (chr?.set ?? "CPULV1X")
        player = ActorNode(set: useSet)
        player.partInterpEnabled = true   // v4.216: fresh node, prev empty -> first frame snaps (swap/level-up)
        player.position = CGPoint(x: px, y: py + pz)   // v4.215: swap/level rebuild between ticks must not render one frame at the origin
        addChild(player)
    }

    /// Enemy kinds available in the arena, weighted by how often the stage's spawn list contains them.
    private func buildPool() {
        let kinds = (cfg.map { Array($0.enemies.keys) } ?? ["Stander1"]).sorted()
        var p: [String] = []
        if stageMix.isEmpty {
            // boss dummies stand still in the flat arena (their fights live in the boss stages), so keep them out of the random pool
            p = kinds.filter { cfg?.enemies[$0]?.still != true }
        } else {
            for s in Library.spawns(stageMix) where kinds.contains(s.cls) { p.append(s.cls) }
        }
        pool = p.isEmpty ? ["Stander1"] : p
    }

    /// Maps a stage-map pixel (y down) to scene coordinates (y up).
    private func sceneY(_ mapY: CGFloat) -> CGFloat { mapH - mapY }
    /// Airborne passability: a pit cell (value 1 inside the map) can be crossed; walls/markers/outside still block.
    private func airOK(_ x: CGFloat, _ y: CGFloat) -> Bool {
        if !rocks.isEmpty && rockBlocks(x, y) { return false }
        guard let f = floorMap else { return true }
        let mx = Int(x), my = Int(mapH - y)
        return f.walkable(mx, my) || (f.z(mx, my) == 1 && mx >= 0 && mx < f.w * 8)
    }
    private func walkable(_ x: CGFloat, _ y: CGFloat) -> Bool {
        if !rocks.isEmpty && rockBlocks(x, y) { return false }
        guard let f = floorMap else { return true }
        return f.walkable(Int(x), Int(mapH - y))
    }

    // v4.224: cliff-edge support. DOS samples the floor at (x-half, y), (x, y),
    // (x+half, y) into +0x68/+0x6a/+0x6c (Player::setHeight file 0x3DE90, half = 8;
    // Enemy::getHeight file 0x3E440, half = ctor dword +0x7b). Player movement
    // (canGoLTRT 0x3DC90 / canGoUPDN 0x3DB90 / canGoDIAGONAL 0x3DA70) only refuses
    // samples above z+6, so a pit (value 1) is passable and canFall (0x3DD90) starts
    // once z-6 exceeds ALL three samples — the centre can pass the edge by ~8px,
    // then the player falls; standing/walking floating over a gap never happens.
    // Generic enemies mostly move through canMoveNotFall (0x3E7B0, 217 call sites:
    // Snow/Tracer1/Nut1/Piano/Enter/Bolt1/...), which requires ALL three samples
    // within z+-6, so they stop with the centre `half` px inside the edge;
    // canMoveLeft/RightNotFall (0x3E690/0x3E720, Trans1/Key2/Motor/Monitor) require
    // the leading sample in range. The port instead tested only the centre cell
    // plus bridgeGap (pit cells with floor on both sides within 48px counted
    // walkable), so player and enemies could stand and walk across the whole gap
    // floating over the void (user screenshot, MAP000 start cliff).
    /// Count of DOS support samples (x-half, x, x+half) on real floor.
    private func supportCount(_ x: CGFloat, _ y: CGFloat, half: Int) -> Int {
        guard let f = floorMap else { return 3 }
        let my = Int(mapH - y)
        return [Int(x) - half, Int(x), Int(x) + half].filter { f.isReal(f.z($0, my)) }.count
    }
    /// v4.278: heights of the real-floor support samples (descent landing).
    private func supportHeights(_ x: CGFloat, _ y: CGFloat) -> [Int] {
        guard let f = floorMap else { return [] }
        let my = Int(mapH - y)
        return [Int(x) - 8, Int(x), Int(x) + 8].map { f.z($0, my) }.filter { f.isReal($0) }
    }
    /// v4.278: MAP000 east terrace front face. East of the terrace is a
    /// pit strip (y1048..1079) then a 999 wall strip (y1080..1095)
    /// before the 300 black floor south (y1096+). airOK refuses wall
    /// cells, so jumping/falling east off the terrace and steering
    /// south stuck on the front face and was judged a pit death with
    /// the black floor visible below (user video). Descending from
    /// terrace height, crossing the front face toward a lower real
    /// floor within 48px in the steering direction is allowed; the
    /// fall then lands on that floor (stepPitFall clamps the sink at
    /// its level while crossing). Scoped to this authored step.
    private func frontFaceFloor(_ x: CGFloat, _ y: CGFloat, dx: CGFloat, dy: CGFloat, fromH: Int) -> Int? {
        guard stage == "MAP000", x > 2550, fromH >= 360, dx != 0 || dy != 0 else { return nil }
        for d in [8, 16, 24, 32, 40, 48] {
            let hs = supportHeights(x + dx * CGFloat(d), y + dy * CGFloat(d)).filter { $0 < fromH }
            if let h = hs.min() { return h }
        }
        return nil
    }
    // v4.250: no feet over the void (user request — player and enemies
    // alike). DOS support samples (half 8 player / 6-10 enemies) let the
    // centre sit at/past the edge while the sprite feet (idle/walk alpha
    // extent roughly x -20..+22 around the logical point, measured from
    // the CPULV1X/FANLV1X part data) hang over the pit. The gate now
    // tests a foot box (player 16x6 half-extents, enemies 12-16x6):
    // no sample inside the box may be a pit cell (value 1). Wall markers
    // (999 etc.) are NOT forbidden — eroding by walls too disconnects
    // doorways/narrow passages in the offline BFS, while pit-only
    // erosion at 16x6 keeps every gate reachable exactly as the old
    // centre-walkable BFS did (MAP003EV glass puzzle exempt, as before).
    // MAP004 bridgeGap cells count as floor (longBridgeCrossing route).
    private static let playerFootHalfX = 16
    private static let footHalfY = 6
    private func footPitCount(_ x: CGFloat, _ y: CGFloat, halfX: Int) -> Int {
        guard let f = floorMap else { return 0 }
        var n = 0
        for dx in stride(from: -halfX, through: halfX, by: 4) {
            for dy in [-Self.footHalfY, 0, Self.footHalfY] {
                let sx = Int(x) + dx, sy = Int(mapH - y) - dy
                if f.z(sx, sy) == 1 && !(f.bridgeGap > 48 && f.walkable(sx, sy)) { n += 1 }
            }
        }
        return n
    }
    private func footClear(_ x: CGFloat, _ y: CGFloat, halfX: Int) -> Bool {
        footPitCount(x, y, halfX: halfX) == 0
    }
    /// v4.250: after an edge landing (1 support sample still lands, DOS
    /// canStandGround) pull the player to the nearest foot-clear spot so
    /// they do not stand with feet over the pit. Search radius 20x12,
    /// nearest first; no clear spot (narrow ledge) keeps the landing.
    private func snapFootClearAfterLanding() {
        guard inStage, stage != "MAP003EV", stage != "MAPSPCL", floorMap != nil else { return }
        if footClear(px, py, halfX: Self.playerFootHalfX) { lastFootClear = CGPoint(x: px, y: py); return }
        var best: (x: CGFloat, y: CGFloat, d: CGFloat)? = nil
        for dx in stride(from: -20, through: 20, by: 2) {
            for dy in stride(from: -12, through: 12, by: 2) {
                let nx = px + CGFloat(dx), ny = py + CGFloat(dy)
                guard supportCount(nx, ny, half: 8) > 0, footClear(nx, ny, halfX: Self.playerFootHalfX), !terraceWallBlocks(nx, ny) else { continue }   // v4.277: foot-clear snap must not pull the player up the terrace wall
                let d = CGFloat(dx * dx + dy * dy)
                if best == nil || d < best!.d { best = (nx, ny, d) }
            }
        }
        if let b = best { px = b.x; py = b.y; lastFootClear = CGPoint(x: px, y: py) }
    }
    /// v4.236: the one intentional flat-mode bridge crossing. MAP004 is
    /// the only stage configured with bridgeGap 100 (its start room is
    /// ringed by a 96px pit the DOS height/elevator routes cross); a pit
    /// cell there that bridgeGap counts walkable (real floor both sides
    /// within 100px) stays walkable/landable. Every other pit is a real
    /// abyss: the old generic "long pit run" exception (run > 72 H /
    /// > 56 V) matched almost every pit in the game, because pit areas
    /// extend hundreds of px vertically (MAP000 start gap: run H 48 but
    /// run V 112), so playerOverPit never fired and a deliberate jump
    /// into the chasm teleported back to take-off instead of falling
    /// (user report, v4.235).
    private func longBridgeCrossing(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let f = floorMap, f.bridgeGap > 48 else { return false }
        let mx = Int(x), my = Int(mapH - y)
        return f.z(mx, my) == 1 && f.walkable(mx, my)
    }
    /// Player grounded move (flat mode), DOS canGo + canFall: pit cells
    /// (value 1) are passable, wall markers (0/999/1999/3333/9999) block.
    /// A step keeping a support sample on real floor always passes (the
    /// centre may overhang the edge by ~8px, exactly the DOS sample
    /// geometry). A step that loses all support over a pit passes only
    /// for idle ground movement (allowPitEntry) — walking/running off a
    /// cliff — and the caller starts the pit fall the same tick, so the
    /// gap can never be walked across. Attack lunge / landing-End slide
    /// pass allowPitEntry false and stop at the edge. Long bridgeGap
    /// crossings (MAP004) stay walkable. v4.224 instead required the
    /// centre cell walkable, which put an invisible wall at the edge:
    /// the MAP000 gap centre is not bridgeable at bridgeGap 48
    /// (floor-to-floor 49px, sampled distances sum to 52), so walking
    /// toward the abyss stopped dead and never fell (user report).
    /// v4.273: MAP000 east terrace front wall (user video: jumping at
    /// the red terrace edge floated/climbed up the front face and
    /// stuck mid-air). Flat mode has no general height-step gate
    /// (v4.262 BFS: authored routes elsewhere step >48), and airOK
    /// admits real floor at any height, so the player could walk or
    /// air-steer from the 300 ground into 364 terrace cells; the
    /// v4.272 visual-z offset then snapped +64 the tick the centre
    /// cell changed, drawing the sprite up the wall face. Scoped
    /// gate for this one authored step (DOS canGo refuses samples
    /// above z+6): entering a >=360 cell from <=308 ground is
    /// refused unless (a) it is the HQ pedestal step entered from
    /// the south ground strip or already on the pedestal, or
    /// (b) airborne high enough to land on top (JumpShoes peak 83
    /// clears the 64 step; normal jump peak 48 does not). Centre
    /// cell only, so walking parallel along the front wall and
    /// stepping back down stay free.
    /// v4.274: two entries remained (user video, terrace east edge).
    /// (1) The pedestal exception tested only map y >= 1092, so the
    /// 300 ground EAST of the terrace (x >= 2896, y1096..) also
    /// counted as the south strip and jumping/walking west entered
    /// the pedestal footprint. The south strip is now also bounded
    /// to the pedestal x range. (2) A centre cell over the pit/wall
    /// markers east/north of the terrace is not real floor, so the
    /// cur <= 308 guard returned "no block" and air-steering from
    /// over the chasm entered terrace cells, sticking on the wall
    /// face. Non-real current cells now count as the 300 low ground
    /// (visual-z carried from a terrace take-off still exempts a
    /// descending return). Offline sweep of every 1px approach
    /// (x2550..3200, y1000..1200, pz 0/24/48): illegitimate entries
    /// 1111 (3px-step sweep) -> 0; pedestal south step, JumpShoes,
    /// descending and parallel movement unaffected.
    private func terraceWallBlocks(_ nx: CGFloat, _ ny: CGFloat) -> Bool {
        guard stage == "MAP000", px > 2550 || nx > 2550, let f = floorMap else { return false }
        let cand = f.z(Int(nx), Int(mapH - ny))
        guard f.isReal(cand), cand >= 360 else { return false }
        let cur = f.z(Int(px), Int(mapH - py))
        if f.isReal(cur), cur > 308, cand - cur <= 58 { return false }   // already high / authored ramp step
        // v4.277: the pedestal step is only the Backobj structure
        // itself (sprites 39..44 at x2767..2830, y1048..1100), not
        // the whole 240px-wide override footprint. The v4.273/274
        // exception let any south approach at x2656..2896 walk or
        // jump up the terrace front wall (user video: jump at the
        // south edge west of the structure, climb onto the terrace).
        // Step zone = structure x range with a small margin; both
        // the candidate and the current position must be inside it
        // (current may still be on the south ground strip).
        func inStepZone(_ x: CGFloat) -> Bool { x >= 2767 && x < 2831 }   // v4.278: structure sprites x2767..2830 exactly — the v4.277 margin (2752..2844) let the player climb beside the pedestal without stepping on it (user video)
        if onHQPedestal(nx, ny), inStepZone(nx), inStepZone(px),
           onHQPedestal(px, py) || (mapH - py) >= 1092 { return false }
        // v4.277: jump height alone must clear the step. The old
        // eff added decaying playerVisualZ, so descending from the
        // terrace and immediately jumping from the ground reached
        // pz 48 + visualZ >= 58 and climbed back up the wall.
        // A jump that took off from the terrace itself may still
        // steer back over it (jumpFromH).
        let base = f.isReal(cur) ? cur : 300
        if jumpT >= 0, jumpFromH >= 360 || pz >= CGFloat(cand - base - 6) { return false }
        return true
    }
    private func playerGroundGate(_ nx: CGFloat, _ ny: CGFloat, axisX: Bool, allowPitEntry: Bool = false) -> Bool {
        guard let f = floorMap else { return true }
        if terraceWallBlocks(nx, ny) { return false }   // v4.273
        let cz = f.z(Int(nx), Int(mapH - ny))
        if !f.isReal(cz) && cz != 1 { return false }   // wall/empty marker blocks
        // v4.262: tall terrain objects (transformer box, canister —
        // user screenshots: player overlapping/climbing onto them).
        // DOS canGoLTRT/UPDN (0x3DC90/0x3DB90) refuse any of the three
        // support samples (x-8, x, x+8) above z+6, so the object
        // footprint (wall-marker cells) blocks entry; flat mode only
        // tested the centre cell, so the sprite walked into the
        // footprint and stood inside/on the baked object. Block a step
        // whose side samples enter wall markers. Escape clause: from an already-overlapping
        // spot a step that does not increase wall samples passes.
        // Moving-platform overrides (elevator/SunkBlock) exempt.
        if stage != "MAP003EV", stage != "MAPSPCL", !overrideSupport(nx, ny) {
            let my = Int(mapH - ny)
            func wallSamples(_ x: CGFloat, _ yy: Int) -> Int {
                [Int(x) - 8, Int(x) + 8].filter { let v = f.z($0, yy); return !f.isReal(v) && v != 1 }.count
            }
            let candWall = wallSamples(nx, my)
            if candWall > 0, candWall > wallSamples(px, Int(mapH - py)) { return false }
            // No height-step gate: offline BFS showed legit terrain
            // (MAP006 snow / MAP007 rock platforms) has >48 height
            // steps on the authored route, so height alone cannot
            // distinguish object tops from terrain in flat mode.
        }
        if stage == "MAP003EV" || stage == "MAPSPCL" {
            // Glass puzzle / special room keep the v4.236 gate exactly.
            if supportCount(nx, ny, half: 8) > 0 { return true }
            return longBridgeCrossing(nx, ny)
        }
        // v4.250: standing/walking/attack-lunge positions must keep the
        // whole foot box off the pit. Escape clause: from an already
        // protruding spot (spawn/landing/knockback) a step that does not
        // increase the pit-sample count and keeps DOS support passes, so
        // the player can always walk back onto solid floor.
        let cand = footPitCount(nx, ny, halfX: Self.playerFootHalfX)
        if cand == 0 { return true }
        if longBridgeCrossing(nx, ny) { return true }
        let cur = footPitCount(px, py, halfX: Self.playerFootHalfX)
        if cur > 0 && cand < cur && supportCount(nx, ny, half: 8) > 0 { return true }   // v4.271: strict — <= let the player walk along a pit edge floating (pedestal fight)
        // Deliberate pit entry (idle walk/run, knockback/slide, conveyor):
        // the step may cross the foot-clear line toward the pit; the fall
        // starts when DOS support is lost (playerOverPit), as in v4.236.
        // Releasing the stick mid-crossing snaps back (stepPlayer idle).
        guard allowPitEntry else { return false }
        let my = Int(mapH - ny)
        return [Int(nx) - 8, Int(nx), Int(nx) + 8].contains { f.z($0, my) == 1 }
            || cand > cur || supportCount(nx, ny, half: 8) == 0
    }
    /// Jump landing (flat mode): any support sample on real floor lands
    /// (DOS canStandGround), even with the centre over the pit near the
    /// edge; a long bridgeGap crossing (MAP004) also lands. Otherwise
    /// the caller falls (playerOverPit) or returns to take-off (wall
    /// markers / glass puzzle). v4.224 required the centre walkable, so
    /// an edge landing with support teleported back to take-off.
    private func playerLandingOK() -> Bool {
        guard let f = floorMap else { return true }
        // v4.273: a jump that never rose within 6 of the MAP000 east
        // terrace top (364) cannot land on it from the 300 ground —
        // steering is already gated, this covers fixed-velocity
        // entries (run jump / air-attack lunge). Pedestal step exempt.
        if stage == "MAP000", px > 2550, !(onHQPedestal(px, py) && px >= 2767 && px < 2831) {   // v4.277: pedestal landing exempt only over the structure
            let cand = f.z(Int(px), Int(mapH - py))
            let from = f.z(Int(lastGood.x), Int(mapH - lastGood.y))
            if f.isReal(cand), cand >= 360, f.isReal(from), from <= 308,
               jumpPeakZ < CGFloat(cand - from - 6) { return false }
        }
        if supportCount(px, py, half: 8) > 0 { return true }
        return longBridgeCrossing(px, py)
    }
    // v4.232: pit falling in flat mode. DOS A_Fall (CPU file 0x8FB20 / FAN
    // 0x99BD0) drops z by the ActCPUFALLZ table (DS 0x44b8: -1,-2,-3,...)
    // with directional steering; canStandGround (file 0x3DDD0: any of the
    // three samples >= z, z snaps to the median) lands on floor, otherwise
    // once the screen row passes ViewY + SCRHeight + 60 the state becomes
    // 0x3d A_DeadFall (CPU file 0x94C50 / FAN 0x9F010): sound 31/32, pending
    // HP delta -= maxHP (+0x103) * pct (+0x107: Lv1 30, Lv2 25, Lv3 20,
    // Lv4 15, Lv5 10, Sp 5) / 100 — or HP zeroed outright while DS:0x7ad9
    // == 1 (the MAP000 ExpCondenser event still pending, map000CondenserDone
    // false). After 30 ticks: HP <= 0 -> lives-- (game over below 0) and
    // state 0x3e A_DecideDead (respawn at the stage-entry spawnPoint, entry
    // drop); HP > 0 -> state 0x51 A_Lift (file 0x94D60, rises off-screen)
    // then A_DecideDead, no life lost. The port previously teleported a
    // short jump back to take-off (v4.224 playerLandingOK), so the player
    // hovered/bounced over the chasm and could re-jump from the void
    // (user video, MAP000 start gap).
    /// True when the player is over a real pit with no support: centre or a
    /// support sample on a pit cell (value 1), no sample on real floor, and
    /// not the MAP004 long bridgeGap crossing. MAP003EV (glass puzzle) and
    /// MAPSPCL keep the old return-to-take-off landing. v4.236: the old
    /// pit-run length condition (H <= 72 AND V <= 56) excluded nearly
    /// every real pit — pit areas run hundreds of px vertically — so the
    /// fall never started on a jump landing (teleport to take-off =
    /// the bouncing-in-the-chasm symptom) or a knockback.
    private func playerOverPit() -> Bool {
        guard inStage, stage != "MAP003EV", stage != "MAPSPCL", let f = floorMap else { return false }
        if supportCount(px, py, half: 8) > 0 { return false }
        if longBridgeCrossing(px, py) { return false }
        let my = Int(mapH - py)
        return [Int(px) - 8, Int(px), Int(px) + 8].contains { f.z($0, my) == 1 }
    }
    private func startPitFall() {
        fallT = 0; airAttackMove = -1; enterStand(); lastReleaseDirX = 0
        // v4.279: capture run-jump momentum as a decaying slide and
        // clear jumpKind. airVelocity gave jumpKind priority over the
        // fall branch, so a run jump ending over a pit kept its fixed
        // 4 px/tick velocity for the whole fall (and jumpKind survived
        // the fall landing, ready to re-slide on the next fall).
        fallSlideVX = jumpKind != 0 ? jumpDirX * jumpVX() : 0
        fallWasRunJump = jumpKind != 0
        jumpKind = 0
        // v4.278: remember the height fallen from (highest real support
        // sample, else the jump take-off height) so a descent from the
        // 364 terrace can land on the 300 floor below instead of being
        // judged a pit death mid-air (user video).
        let sampleH = supportHeights(px, py)
        fallFromH = sampleH.max() ?? (jumpFromH > 0 ? jumpFromH : 300)
        bufferedJumpUntil = .distantPast   // v4.234: no buffered jump out of a pit fall
        GameLog.log("FALL start player pos=(\(Int(px)),\(Int(py))) stage=\(stage)")
    }
    /// v4.234: support from a moving-platform override (Elevator/SunkBlock
    /// box) at a sample point. A platform that moves under a falling player
    /// may still catch them; static floor may not (see stepPitFall).
    /// v4.271: standing on the HQ-event pedestal structure (MAP000
    /// Backobjs x2656..2896, map y1040..1100). Knockback/slip/shock
    /// slides stop at its edge instead of sliding off into the pit
    /// mid-fight (user video: sudden fall death); deliberate walking
    /// off still falls as before.
    private func onHQPedestal(_ x: CGFloat, _ y: CGFloat) -> Bool {
        stage == "MAP000" && !hqFloorOverrides.isEmpty && x >= 2656 && x < 2896 && (mapH - y) >= 1040 && (mapH - y) < 1100
    }
    private func overrideSupport(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let f = floorMap, !f.overrides.isEmpty else { return false }
        let my = Int(mapH - y)
        return [Int(x) - 8, Int(x), Int(x) + 8].contains { sx in
            f.overrides.contains { sx >= $0.x0 && sx < $0.x1 && my >= $0.y0 && my < $0.y1 }
        }
    }
    /// Flat-mode A_Fall: accelerating drop (pz goes negative), walk-speed
    /// steering, land the tick a support sample reaches real floor while
    /// still within the DOS z tolerance, DeadFall once below the screen.
    /// v4.234: the z condition was missing. DOS movement (canGoLTRT file
    /// 0x3DC90 / canGoUPDN 0x3DB90) refuses a step whose floor sample is
    /// above z+6, so once the player has fallen more than 6 below floor
    /// level they cannot steer back over the platform — the edge is a
    /// wall, and canStandGround (0x3DDD0) never gets a sample to snap to.
    /// The port steered with airOK (pit and floor cells both passable at
    /// any depth) and landed on any support sample at any pz, so from the
    /// MAP000 gap centre (pit x1280..1327) steering 1px/tick reached the
    /// edge sample in 17 ticks at pz=-153 and "landed" 153px below the
    /// platform, then walked/jumped back out (user video, v4.233). The
    /// DeadFall depth (~195px below the view centre) was never reached.
    /// Now: below pz=-6 a step that would put a support sample on static
    /// floor is refused and landing requires pz >= -6, leaving only the
    /// DOS edge-grab window (fall ticks 1-3, pz -1/-3/-6, ~3px of steer)
    /// plus the jump-landing support check that runs before the fall.
    private func stepPitFall() {
        fallT += 1
        pz -= CGFloat(min(fallT, 35))
        // v4.278: current z relative to the floor heights. The old
        // pz >= -6 landing/steering tolerance assumed every fall starts
        // at the landing floor's level, so dropping from the 364
        // terrace toward the 300 black floor below was refused landing
        // once pz < -6 and judged DeadFall without ever touching the
        // floor (user video). DOS canGo/canStandGround compare samples
        // against the actor z: a sample at or below z+6 is passable /
        // landable once z reaches it, a sample above z+6 is a wall.
        // Same-level falls keep the v4.234 behaviour exactly (floor 300,
        // z 290: sample 300 > 296, wall; landing only within pz -6).
        var zNow = CGFloat(fallFromH) + pz
        func steerOK(_ x: CGFloat, _ y: CGFloat) -> Bool {
            if overrideSupport(x, y) { return true }   // moving platform may catch (v4.234)
            return supportHeights(x, y).allSatisfy { CGFloat($0) <= zNow + 6 }
        }
        let (vx, vy) = airVelocity()   // fall branch: walk-speed steering
        let nx = max(10, min(worldW - 10, px + vx)), ny = py + vy
        // v4.278: front-face crossing toward the lower black floor.
        let crossH = frontFaceFloor(px, py, dx: vx == 0 ? 0 : (vx > 0 ? 1 : -1),
                                    dy: vy == 0 ? 0 : (vy > 0 ? 1 : -1), fromH: fallFromH)
        if crossH != nil, zNow < CGFloat(crossH!) { pz = CGFloat(crossH! - fallFromH); zNow = CGFloat(crossH!) }   // sink no deeper than the floor being crossed to
        if (airOK(nx, py) || crossH != nil), !terraceWallBlocks(nx, py), steerOK(nx, py) { px = nx }   // v4.273/v4.278
        if (airOK(px, ny) || crossH != nil), !terraceWallBlocks(px, ny), steerOK(px, ny) { py = ny }
        fallSlideVX *= 0.7; if abs(fallSlideVX) < 0.1 { fallSlideVX = 0 }   // v4.279: friction
        stepAirAttack()
        // Land when z reaches a real sample (within the fall step's
        // overshoot), or a moving platform catches the player.
        let landed = overrideSupport(px, py)
            || supportHeights(px, py).contains { CGFloat($0) <= zNow + 6 && CGFloat($0) >= zNow - 40 }
        if landed {
            fallT = -1; pz = 0; airAttackMove = -1; snapFootClearAfterLanding()
            // v4.279: a run jump that fell short and edge-grabbed still
            // ends with the DOS landing-End stiffness (input ignored,
            // 1 px/tick slide 4 ticks), not a free slide; other falls
            // stand. Cutscene triggers wait for landingEndT == 0.
            if fallWasRunJump { startLandingEnd() } else { enterStand() }
            fallSlideVX = 0; fallWasRunJump = false
            GameLog.log("FALL land player pos=(\(Int(px)),\(Int(py))) stage=\(stage)")
            return
        }
        // v4.278: do not judge DeadFall while a lower real floor is
        // still below within reach of the descent — the player lands
        // on it first. True pit (no real sample below) is unchanged.
        let floorBelow = crossH != nil
            || supportHeights(px, py).contains { $0 < fallFromH && pz > -CGFloat(fallFromH - $0) - 90 }
        if !floorBelow, py + pz < cam.position.y - size.height / 2 - 60 { startDeadFall() }
    }
    private func startDeadFall() {
        guard pitDeadT < 0 else { return }
        pitDeadT = 30; airAttackMove = -1; enterStand(); lastReleaseDirX = 0
        let pct = ["1": 30, "2": 25, "3": 20, "4": 15, "5": 10, "Sp": 5][level] ?? 30
        let dmg = map000Ev4Done ? maxHP * pct / 100 : pHP   // v4.275: DS:0x7ad9 (cleared only at the rescue dialogue end, file 0xB67EF) pending: HP zeroed — breaking the condenser (DS:0x7ad8) alone does not earn the help yet
        pHP -= dmg
        Sfx.play(character == "FAN" ? "FALLDIE2" : "FALLDIE1"); onStatus?("fell")
        GameLog.log("DEADFALL dmg=\(dmg) pct=\(pct) hp=\(pHP)/\(maxHP) lives=\(lives) pos=(\(Int(px)),\(Int(py))) stage=\(stage)")
    }
    private func stepDeadFall() {
        pitDeadT -= 1; pz -= 8   // keep sinking off-screen during the 30-tick wait
        guard pitDeadT <= 0 else { return }
        pitDeadT = -1; fallT = -1
        if pHP <= 0 {
            pHP = 0; pz = 0; pstate = .dead; invuln = 0
            GameLog.log("DEAD cause=fall lives=\(lives) stage=\(stage)")
        } else {
            // v4.275: A_Lift (state 0x51, file 0x94D60) — the help the
            // rescued E1_MOTOR promised ("만약 떨어지면 내가 구해줄께"):
            // z is set 250 below the fall row and rises by counter/10
            // per tick with Lift frame base+counter%24 (v4.276: idiv
            // remainder) until above the screen, then A_DecideDead
            // respawns at the stage-entry spawn. No helicopter actor
            // is spawned by the exe handler; the helicopter+rotor are
            // parts of the player Lift frame itself. Port previously
            // teleported straight to the spawn drop-in.
            pitLiftT = 0; pz = -250
            GameLog.log("FALL lift start hp=\(pHP) stage=\(stage)")
        }
    }
    /// v4.275: A_Lift rise (see stepDeadFall). 60 ticks, so the DOS
    /// counter/10 z gain runs at half rate; ends above the screen top,
    /// then the stage-entry spawn drop-in (A_DecideDead), HP/lives kept.
    private func stepPitLift() {
        pitLiftT += 1
        pz += CGFloat(pitLiftT) / 20
        guard py + pz > cam.position.y + size.height / 2 + 40 else { return }
        pitLiftT = -1
        px = spawnPoint.x; py = spawnPoint.y; lastGood = spawnPoint; jumpT = -1; pz = 0; resetPoseForRevive()
        dropZ = max(0, cam.position.y + size.height / 2 - py) + 30; dropT = 0
        if let f = floorMap { let h = f.z(Int(px), Int(mapH - py)); zAbs = f.isReal(h) ? CGFloat(h) : 0 }; lastGoodZ = zAbs
        GameLog.log("FALL respawn hp=\(pHP) spawn=(\(Int(spawnPoint.x)),\(Int(spawnPoint.y))) stage=\(stage)")
    }
    /// Enemy grounded move: DOS canMoveNotFall equivalent — all three support
    /// samples on real floor (no bridgeGap), centre stops `half` px inside the
    /// edge. Escape clause: a candidate with more support than the current spot
    /// is allowed, so an enemy knocked toward an edge can walk back. Bosses and
    /// airborne enemies keep the old centre test (scripted arena movement).
    private func enemyGroundGate(_ i: Int, _ nx: CGFloat, _ ny: CGFloat) -> Bool {
        if !rocks.isEmpty && rockBlocks(nx, ny) { return false }
        guard floorMap != nil, enemies[i].lift == 0, enemies[i].fallT < 0,
              !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler"].contains(enemies[i].kind)
        else { return walkable(nx, ny) }
        // v4.272: DOS height-step gate. canMoveNotFall (file 0x3E7B0,
        // most ground kinds) needs every candidate sample within
        // z+-6, so an enemy on the MAP000 east terrace (364) cannot
        // walk south onto the ground (300) or north up the next step
        // (475) — it stays on its level. Trans1/Key2/Monitor use
        // canMoveLeft/RightNotFall (file 0x3E690/0x3E720, leading
        // sample only), so their southward move to a lower floor
        // passes and the canFall tail drops them (refreshEnemyZ
        // step-down fall below) instead of the port's old glide:
        // supportCount counted any real floor at any height, so
        // terrace enemies slid smoothly down to the ground fight.
        if let f = floorMap {
            let my = Int(mapH - ny), h = enemies[i].half
            let hs = [Int(nx) - h, Int(nx), Int(nx) + h].map { f.z($0, my) }.filter { f.isReal($0) }
            if let hi = hs.max(), CGFloat(hi) > enemies[i].eZ + 6,
               !overrideSupport(nx, ny) { return false }   // step up: blocked (DOS canMove)
            if hs.count == 3 {
                let med = hs.sorted()[1]
                if CGFloat(med) < enemies[i].eZ - 12,
                   !["Trans1", "Key2", "Monitor"].contains(enemies[i].kind),
                   !overrideSupport(nx, ny) { return false }   // step down: canMoveNotFall kinds stay
            }
        }
        let cand = supportCount(nx, ny, half: enemies[i].half)
        // v4.250: foot box (12-16x6 by kind) must also stay off the pit,
        // so enemy feet do not hang over the edge; escape clause mirrors
        // the player gate (never increase pit samples from a bad spot,
        // and a step back toward clear floor always passes).
        let fh = min(16, max(12, enemies[i].half + 6))
        let candPit = footPitCount(nx, ny, halfX: fh)
        if cand == 3 && candPit == 0 { return true }
        let curPit = footPitCount(enemies[i].x, enemies[i].y, halfX: fh)
        if candPit < curPit && cand == 3 { return true }   // v4.271: escape only onto full support, no floating along the edge
        return cand > supportCount(enemies[i].x, enemies[i].y, half: enemies[i].half) && candPit <= curPit
    }

    /// v4.281: would the v4.272 height-step gate refuse this candidate
    /// (step up for every ground kind, step down for canMoveNotFall
    /// kinds)? Terrace enemies whose chase target is on the lower
    /// floor used to walk in place at the edge — the generic chase
    /// advanced `anim` every tick even when both axis gates refused
    /// the move, and the free axis let them pace/oscillate along the
    /// lip in a descending pose (user screenshot: feet on the red
    /// terrace edge, trying to come down). Callers freeze the enemy
    /// in its idle frame facing the player instead. Trans1/Key2/
    /// Monitor step-down stays allowed (they fall, v4.272), and
    /// elevator/SunkBlock override support exempts the candidate,
    /// mirroring enemyGroundGate.
    private func enemyHeightStepBlocked(_ i: Int, _ nx: CGFloat, _ ny: CGFloat) -> Bool {
        guard let f = floorMap, enemies[i].lift == 0, enemies[i].fallT < 0,
              !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler"].contains(enemies[i].kind),
              !overrideSupport(nx, ny) else { return false }
        let my = Int(mapH - ny), h = enemies[i].half
        let hs = [Int(nx) - h, Int(nx), Int(nx) + h].map { f.z($0, my) }.filter { f.isReal($0) }
        if let hi = hs.max(), CGFloat(hi) > enemies[i].eZ + 6 { return true }
        if hs.count == 3 {
            let med = hs.sorted()[1]
            if CGFloat(med) < enemies[i].eZ - 12,
               !["Trans1", "Key2", "Monitor"].contains(enemies[i].kind) { return true }
        }
        return false
    }

    // v4.250: pit-separated aggro gate (user request — at MAP000 start
    // the Disc1 pair across the 48px chasm immediately swarmed to the
    // cliff edge; they should come only after the player crosses).
    // DOS activation is view/player-y-band based (Trans1 patrol band
    // v4.170, range selector v4.228) with no floor-connectivity test,
    // so this is a deliberate deviation. Ground chasers only: if the
    // straight segment enemy->player crosses pit cells (value 1,
    // MAP004 bridge cells excepted) and the player is not already
    // close (<=56px, same-platform fights unchanged), the enemy waits
    // on its side facing the player. Once the player lands on the
    // enemy's side the segment is pit-free and normal chase resumes;
    // retreating back across the pit re-arms the wait, and the foot
    // gate (above) keeps them from falling in after the player.
    // Bosses, ranged/scripted kinds (Piano/HighQuality/Monitor/Diod/
    // Bolt1/Banana/WalkBomb) and attacks already in progress are
    // untouched. Offline check, MAP000: player spawn (1180,1132),
    // Disc1 (1411,1124)/(1516,1156), pit x1280..1327 — segment crosses
    // pit, distance >56, so both wait; player landing x>=1328 makes
    // the segment pit-free and they chase.
    private static let pitAggroKinds: Set<String> = ["Stander1", "Tracer1", "Trans1", "Chip1", "Chip2",
        "Disc1", "Condens", "Nut1", "SummonBolt", "Roach", "Mouse", "Enter", "Key2", "Motor"]
    private func pitBetweenPlayer(_ i: Int) -> Bool {
        guard inStage, let f = floorMap, Self.pitAggroKinds.contains(enemies[i].kind),
              enemies[i].lift == 0, enemies[i].fallT < 0 else { return false }
        let dx = px - enemies[i].x, dy = py - enemies[i].y
        let dist = hypot(dx, dy)
        guard dist > 56 else { return false }
        let steps = Int(dist / 8)
        guard steps > 4 else { return false }
        for k in 2..<(steps - 1) {
            let t = CGFloat(k) / CGFloat(steps)
            let sx = Int(enemies[i].x + dx * t), sy = Int(mapH - (enemies[i].y + dy * t))
            if f.z(sx, sy) == 1 && !(f.bridgeGap > 48 && f.walkable(sx, sy)) { return true }
        }
        return false
    }

    // v4.180: enemy z foundation. Exe model (file offsets): Enemy::getHeight (0x3E440)
    // samples the floor at (x-half, y), (x, y), (x+half, y) into +0x68/+0x6a/+0x6c, half
    // being the ctor-written dword +0x7b; canMove (0x3E480) needs z+6 >= every sample,
    // canFall (0x3E500) needs z-6 > every sample, canStandGround/setCurHeight
    // (0x3E540/0x3E640) snap z (+0x2d) and ground z (+0x31) to the sample median.
    // Most ctors spawn with z = ground z = getZHeight(x, y) (0x3D310); Boss1 spawns at
    // BaseHeight, Ocking at BaseHeight+64 over ground BaseHeight, Cooler stores
    // BaseHeight+zArg at +0x2a instead. BaseHeight (DS:0x7a64) has no direct writer in
    // the exe; 300 is inferred (FLOOR header/base value, Boss1 grounded on floor 300).
    // Drawing in the exe is screen row y - z + BaseHeight; the port draws map row +
    // lift, so lift is kept as eZ - groundZ and synchronised here — behaviour-neutral.
    // Heights-OFF policy: enemy z is always tracked (the toggle is a player-only port
    // option; the exe has no such switch), but nothing reads it for behaviour yet.
    private static let enemyHalf: [String: Int] = ["Stander1": 7, "Tracer1": 7, "Trans1": 10, "Chip1": 9, "Chip2": 9, "Disc1": 6, "HighQuality": 7, "Diod": 10, "Condens": 8, "Nut1": 7, "Bolt1": 7, "SummonBolt": 7, "Motor": 10, "Roach": 6, "Piano": 7, "Monitor": 6, "Snow": 7, "WalkBomb": 4, "Mouse": 10, "Enter": 8, "Key2": 18, "Boss1": 20, "MotorBoss": 7, "Megatron": 7, "Ocking2": 8, "Banana": 0, "Cooler": 0]
    private func refreshEnemySamples(_ i: Int) {
        let e = enemies[i]
        guard let f = floorMap else { enemies[i].sampleL = 300; enemies[i].sampleC = 300; enemies[i].sampleR = 300; return }
        let my = Int(mapH - e.y)
        enemies[i].sampleL = f.z(Int(e.x) - e.half, my)
        enemies[i].sampleC = f.z(Int(e.x), my)
        enemies[i].sampleR = f.z(Int(e.x) + e.half, my)
    }
    private func medianRealSample(_ i: Int) -> CGFloat? {
        guard let f = floorMap else { return 300 }
        // v4.201: allocation-free form of filter(isReal).sorted()[count/2] over the
        // three samples (called up to twice per enemy per tick via refreshEnemyZ):
        // 3 real -> the median, 2 real -> the larger (sorted[1]), 1 real -> itself.
        let a = enemies[i].sampleL, b = enemies[i].sampleC, c = enemies[i].sampleR
        let ra = f.isReal(a), rb = f.isReal(b), rc = f.isReal(c)
        if ra && rb && rc { return CGFloat(a + b + c - min(a, b, c) - max(a, b, c)) }
        if ra && rb { return CGFloat(max(a, b)) }
        if ra && rc { return CGFloat(max(a, c)) }
        if rb && rc { return CGFloat(max(b, c)) }
        if ra { return CGFloat(a) }
        if rb { return CGFloat(b) }
        if rc { return CGFloat(c) }
        return nil
    }
    /// Spawn init for the z foundation; call once after every enemies.append.
    private func initEnemyZ(_ i: Int) {
        enemies[i].half = Self.enemyHalf[enemies[i].kind] ?? 7
        enemies[i].baseHeight = 300
        refreshEnemySamples(i)
        if enemies[i].kind == "Boss1" || enemies[i].kind == "Ocking2" { enemies[i].groundZ = 300 }
        else { enemies[i].groundZ = medianRealSample(i) ?? 300 }
        // Ocking's exe spawn z is 364 (lift 64); the port deliberately starts it grounded
        // for the intro dialog geometry, so eZ follows lift here (documented deviation).
        enemies[i].eZ = enemies[i].kind == "MotorBoss" && enemies[i].bZ > 0 ? enemies[i].bZ : enemies[i].groundZ + enemies[i].lift
        if enemies[i].kind == "WalkBomb" && !enemies[i].wbInit { initWalkBomb286(i) }   // v4.286
    }

    /// v4.286: WalkBomb ctor (VA 0xF1030): HP field 60, gem 2, state 0x1e walk,
    /// speeds s60 = 30 + (rand & 31), s64 = 16 + (rand & 7), accel 4/4, growth
    /// offset 0, bounce +0xa5 = 9. Variant/goDown are the ctor stack args from
    /// docs/analysis/spawns.json (MAP006 only; the five at (1208,1664) carry
    /// variants 0..4 in spawn order, assigned by same-spot count).
    private func initWalkBomb286(_ i: Int) {
        enemies[i].wbInit = true
        enemies[i].bs = 0x1e; enemies[i].bt = 0
        enemies[i].s60 = 30 + Int.random(in: 0..<32, using: &rng)
        enemies[i].s64 = 16 + Int.random(in: 0..<8, using: &rng)
        enemies[i].wbStage = 0; enemies[i].wbAccelX = 4; enemies[i].wbAccelY = 4
        enemies[i].wbBounce = 9; enemies[i].wbGrav = 0
        let my = Int(sceneY(enemies[i].y)), mx = Int(enemies[i].x)
        let table: [String: (Int, Bool)] = [
            "1167,1726": (0, true), "1107,1726": (1, true), "907,1737": (0, true),
            "366,1713": (0, true), "677,1563": (0, true), "231,1633": (2, true),
            "525,1590": (3, true), "615,1184": (0, false), "700,1190": (1, false),
            "670,1162": (2, false), "544,1166": (3, false), "612,1318": (4, false),
            "470,1270": (0, false), "474,1290": (1, false), "591,1238": (2, false),
            "722,1224": (3, false)]
        if mx == 1208 && my == 1664 {
            enemies[i].wbVariant = enemies.filter { $0.kind == "WalkBomb" && Int($0.x) == 1208 && Int(sceneY($0.y)) == 1664 && $0.id < enemies[i].id }.count % 5
            enemies[i].wbGoDown = true
        } else if let v = table["\(mx),\(my)"] {
            enemies[i].wbVariant = v.0; enemies[i].wbGoDown = v.1
        }
        GameLog.log("WALKBOMB init pos=(\(mx),\(my)) s60=\(enemies[i].s60) s64=\(enemies[i].s64) variant=\(enemies[i].wbVariant) goDown=\(enemies[i].wbGoDown)")
    }
    /// Per-tick z sync: samples follow x/y; a grounded enemy's ground z follows the
    /// median real sample (elevator/SunkBlock overrides included, so riding a platform
    /// carries z); airborne, ground z stays at takeoff and eZ = groundZ + lift.
    private func refreshEnemyZ(_ i: Int) {
        refreshEnemySamples(i)
        if enemies[i].fallT >= 0 { enemies[i].lift = enemies[i].eZ - enemies[i].groundZ; return }   // v4.181: falling, z is authoritative
        if enemies[i].kind == "Cooler" { return }   // fixed +0x2a height, set at spawn
        if enemies[i].kind == "MotorBoss" {
            if let g = medianRealSample(i) { enemies[i].groundZ = g }
            enemies[i].eZ = enemies[i].bZ
            return
        }
        if enemies[i].lift == 0, let g = medianRealSample(i) {
            // v4.272: step-down fall. Walking from a terrace to a
            // substantially lower floor (MAP000 east 364 -> ground
            // 300) used to snap groundZ to the new median, so the
            // enemy glided down at walk speed. DOS: the move passes
            // (canMove samples <= z+6) and the canFall tail
            // (z-6 above every sample) enters fall state 0x0b,
            // accelerating down to the lower floor. Keep the old
            // groundZ/eZ and start that fall; landing snaps to the
            // lower median in stepEnemyFall. Elevator/SunkBlock
            // overrides carry the rider down instead (exempt), and
            // gradual slopes (<=12) still snap as before.
            if g < enemies[i].groundZ - 12, enemies[i].fallT < 0, !enemies[i].dead,
               enemies[i].state.hp > 0, enemies[i].throwT < 0, enemies[i].downT == 0,
               Self.fallKinds.contains(enemies[i].kind),
               !overrideSupport(enemies[i].x, enemies[i].y) {
                startEnemyFall(i, ret: 0, vx: 0)
                enemies[i].lift = enemies[i].eZ - enemies[i].groundZ
                return
            }
            enemies[i].groundZ = g
        }
        enemies[i].eZ = enemies[i].groundZ + enemies[i].lift
    }

    // v4.181: enemy falling. Motor::process state 0x0b (handler file 0xD92DF): each tick
    // z -= fallSpeed (+0x90), x velocity = +0xa9 (getHeightX file 0x3E340; if
    // canMoveinAir file 0x3E4C0 fails the x velocity zeroes), then canStandGround
    // (file 0x3E540) -> setCurHeight (file 0x3E640), +0xa9/+0xbb cleared, and landing
    // returns to state +0xb1 when HP > 0; HP <= 0 returns only to 0x51 (death),
    // otherwise the enemy is removed with an effect and no gems (file 0xD76E0).
    // Still falling: x < ViewX-20 or screen row y-z+BaseHeight > ViewY+220 deletes it
    // without gems (file 0xD7785/0xD77E4); otherwise fallSpeed++. No fall damage.
    // Fall entry (every Motor state tail, e.g. file 0xD7FC0, and frame 1298 of the
    // heavy/death sequence, file 0xD9066): getHeight + canFall (file 0x3E500) ->
    // state 0x0b, +0xb1 = current state, +0x90 = 0; heavy/death also set the x drift
    // +0xa9 = +-0x200 (2 px/tick away from the player). Ctor also starts in 0x0b with
    // return 0x0a (file 0xD71B2), landing at once on flat spawns.
    private func enemyCanFall(_ i: Int) -> Bool {
        guard inStage, enemies[i].fallT < 0 else { return false }
        refreshEnemySamples(i)
        let z = enemies[i].eZ - 6
        return z > CGFloat(enemies[i].sampleL) && z > CGFloat(enemies[i].sampleC) && z > CGFloat(enemies[i].sampleR)
    }
    /// v4.182: exe movement gate for Motor/Boss1 — canMove (file 0x3E480: every
    /// candidate sample <= z+6) plus the canMoveLeft/RightNotFall support check
    /// (file 0x3E690/0x3E720: the leading sample >= z-6; canMoveNotFall file 0x3E7B0
    /// uses the centre). No bridgeGap: a pit sample (1) fails the support check, so
    /// they stop at an edge instead of walking over it, but knockback can still
    /// push them past it into canFall. Rocks still block.
    private func enemyCanMoveGate(_ i: Int, _ nx: CGFloat, _ ny: CGFloat) -> Bool {
        if !rocks.isEmpty && rockBlocks(nx, ny) { return false }
        guard let f = floorMap else { return true }
        let my = Int(mapH - ny), h = enemies[i].half, z = enemies[i].eZ
        let sl = f.z(Int(nx) - h, my), sc = f.z(Int(nx), my), sr = f.z(Int(nx) + h, my)
        guard CGFloat(sl) <= z + 6, CGFloat(sc) <= z + 6, CGFloat(sr) <= z + 6 else { return false }
        let support = nx < enemies[i].x ? sl : (nx > enemies[i].x ? sr : sc)
        guard CGFloat(support) >= z - 6 else { return false }
        // v4.250: Motor feet off the pit too (Boss1 arena floor has no
        // pit cells in normal play, so its walk is unchanged).
        let fh = min(16, max(12, h + 6))
        return footPitCount(nx, ny, halfX: fh) <= footPitCount(enemies[i].x, enemies[i].y, halfX: fh)
    }
    private func startEnemyFall(_ i: Int, ret: Int, vx: CGFloat, counter: Int = 0) {
        refreshEnemySamples(i)
        // v4.270: a fall whose centre is over a pit cell is a cliff fall,
        // not a step down: it may only land on a substantially lower
        // terrace (ground < takeoff groundZ - 40), never on the
        // same-height floor across the pit, and it is deleted sooner
        // (below) so the sinking sprite does not come to rest looking
        // alive on the lower floor art (user: carried off the MAP000
        // conveyor, fell to the south-east floor and did not die).
        // DOS state 0x0b deletes off-screen without gems (file
        // 0xD7785/0xD77E4, see above); a short drop onto a lower floor
        // still lands via canStandGround, as in the exe.
        enemies[i].fallPit = enemies[i].sampleC == 1
        enemies[i].fallT = 0; enemies[i].fallRet = ret; enemies[i].fallVX = vx; enemies[i].fallSpeed = counter
        enemies[i].kbVX = 0; enemies[i].stun = 0
        enemies[i].beltMomentumT = 0; enemies[i].beltVX = 0; enemies[i].beltVY = 0   // v4.269
        GameLog.log("FALL start \(enemies[i].kind) ret=\(ret) pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y)))) z=\(Int(enemies[i].eZ))")
    }
    private static let fallKinds: Set<String> = ["Stander1", "Tracer1", "Trans1", "Chip1", "Chip2", "Disc1", "Condens", "Nut1", "Bolt1", "SummonBolt", "Roach", "Monitor", "Snow", "WalkBomb", "Mouse", "Enter", "Key2"]
    private func maybeStartGenericFall(_ i: Int) {
        guard Self.fallKinds.contains(enemies[i].kind), enemies[i].state.hp > 0, enemies[i].lift == 0, !enemies[i].reactAir, enemyCanFall(i) else { return }   // v4.199: airborne reactions fall at their end instead
        startEnemyFall(i, ret: 0, vx: 0)
    }
    // v4.182: Boss1 fall state 0x0b (handler file 0xA65DE) uses the MovZEnemyFALL
    // table (DS:0x1490, file 0x151A90): z += table[counter] (+0x93), counter++ while
    // still falling; landing (canStandGround) returns to state +0x97 and fires
    // EffectQuake(2) when counter < 14, else sets Boss1Badak state 3. Entries are
    // -1,-1,-2,-2,...,-20,-20 (40 entries; the port caps the index there).
    private static let movZEnemyFall: [Int] = (0..<40).map { -(($0 / 2) + 1) }
    private func stepEnemyFall(_ i: Int) {
        enemies[i].fallT += 1
        if enemies[i].kind == "Boss1" {
            enemies[i].eZ += CGFloat(Self.movZEnemyFall[min(enemies[i].fallSpeed, 39)])
        } else {
            enemies[i].eZ -= CGFloat(enemies[i].fallSpeed)
        }
        if enemies[i].fallVX != 0 {
            // canMoveinAir at the candidate x: every sample <= z, else drift stops.
            let nx = enemies[i].x + enemies[i].fallVX
            if let f = floorMap {
                let my = Int(mapH - enemies[i].y), h = enemies[i].half
                let ok = [Int(nx) - h, Int(nx), Int(nx) + h].allSatisfy { CGFloat(f.z($0, my)) <= enemies[i].eZ }
                if ok { enemies[i].x = nx } else { enemies[i].fallVX = 0 }
            } else { enemies[i].x = nx }
        }
        refreshEnemySamples(i)
        let samples = [enemies[i].sampleL, enemies[i].sampleC, enemies[i].sampleR]
        if samples.contains(where: { CGFloat($0) >= enemies[i].eZ }), let g = medianRealSample(i), g <= enemies[i].eZ + 6, g >= enemies[i].eZ - 40, !(enemies[i].fallPit && g >= enemies[i].groundZ - 40) {   // v4.270: pit fall does not land on same-height floor across the pit
            // canStandGround -> setCurHeight (median); port snaps to the median real
            // sample so a wall marker (9999) can never become the ground.
            enemies[i].groundZ = g; enemies[i].eZ = g; enemies[i].lift = 0
            let ret = enemies[i].fallRet
            let counter = enemies[i].fallSpeed
            enemies[i].fallT = -1; enemies[i].fallVX = 0; enemies[i].fallSpeed = 0; enemies[i].fallPit = false
            if enemies[i].kind == "Boss1" {
                // v4.182: landing counter < 14 -> EffectQuake(2), else Badak 3.
                if counter < 14 { startQuake(2) } else { startBadak(3) }
                enemies[i].bState = ret
                if ret == 0x0d { enemies[i].bFallRet = 0x0b; boss1StartAttack(i, 3) }   // #4 resumes; suppress its t0 slam quake/Badak
                else if ret == 0x36 { boss1StartAttack(i, 2) }                          // #3 resumes
                else { boss1Idle(i) }
            }
            else if enemies[i].kind == "Motor" { enemies[i].bs = ret == 0 ? 0 : ret; if ret == 0 { enemies[i].fr = nil } }
            else if enemies[i].react != 0 { /* v4.199: landing resumes the hit reaction (exe return state) */ }
            else { enemies[i].bs = 0; enemies[i].fr = nil }
            GameLog.log("FALL land \(enemies[i].kind) ret=\(ret) ground=\(Int(g))")
            return
        }
        let camL = cam.position.x - size.width / 2
        if enemies[i].kind != "Boss1" && (enemies[i].x < camL - 20 || enemies[i].eZ < enemies[i].groundZ - (enemies[i].fallPit ? 180 : 280)) {
            // Off-screen deletion, no gems (exe ViewX-20 / ViewY+220; the port's
            // 280-below-ground bound approximates the 220-row view check).
            // v4.270: pit falls delete at 180 below ground so the body does
            // not sink across the lower floor art looking alive; a lower
            // terrace within reach still lands first (landing check above).
            GameLog.log("FALL delete \(enemies[i].kind) pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y)))) z=\(Int(enemies[i].eZ))")
            enemies[i].fallT = -1; enemies[i].fallPit = false; enemies[i].dead = true; enemies[i].dying = 0
            return
        }
        enemies[i].fallSpeed += 1
        enemies[i].lift = enemies[i].eZ - enemies[i].groundZ
    }

    /// v4.230 (A7): spatial SFX — pan by world x vs camera centre,
    /// volume falls off beyond the viewport edge. Throttled per id
    /// so periodic emitters (mine beep, saw) cannot stack.
    private var lastSfxTick: [Int: Int] = [:]
    private func sfxAt(_ id: Int, x: CGFloat, throttle: Int = 0, volumeScale: Float = 1) {
        if throttle > 0 {
            if tickNow - (lastSfxTick[id] ?? -10000) < throttle * 2 { return }   // v4.233: throttle is a real-time anti-stack window, scaled for 60Hz
            lastSfxTick[id] = tickNow
        }
        let dx = x - camBase.x
        let half = max(1, size.width / 2)
        let pan = Float(max(-1, min(1, dx / half))) * 0.7
        let vol = volumeScale * Float(max(0.15, min(1, 1.2 - abs(dx) / (half * 2))))
        Sfx.playSound(id, stage: stage, pan: pan, volumeScale: vol)
    }

    /// Stage music: the exe calls cdPlay(track) when a stage loop starts (see Bgm.stageTrack); the flat arena and the special room stay silent.
    /// v4.230 (A1): Boss3 is three-phase (Control2Boss3 files
    /// 0xDD0BE/0xDD808): track 10 briefly on entry, silence during
    /// the intro dialog, track 11 for the fight.
    private var boss3MusicPhase = 0   // 0 entry(10) 1 dialog(silent) 2 fight(11)
    func syncBgm() {
        if stage == "MAPBOSS3" {
            switch boss3MusicPhase {
            case 1: Bgm.stop()
            case 2: Bgm.play(11)
            default: Bgm.play(10)
            }
            return
        }
        if let t = Bgm.stageTrack[stage] { Bgm.play(t) } else { Bgm.stop() }
    }

    private func buildStage() {
        runJumpHintShown = false; runJumpHintNode?.removeFromParent(); runJumpHintNode = nil; runJumpHintT = 0   // v4.268
        interpSnapAll = true   // v4.215: stage load — reused nodes (player/camera) must not slide across maps
        bg?.removeFromParent(); bg = nil; for n in backdropNodes { n.removeFromParent() }; backdropNodes = []; for n in edgeFillNodes { n.removeFromParent() }; edgeFillNodes = []; for t in ockBackNodes { t.n.removeFromParent() }; ockBackNodes = []; floorMap = nil; stageSpawns = []
        for e in elevs { e.node?.removeFromParent(); e.actor?.removeFromParent() }; elevs = []
        for s in sunks { s.node?.removeFromParent() }; sunks = []
        for it in items { it.node?.removeFromParent() }; items = []
        arenaFloor?.isHidden = false
        cam.position = CGPoint(x: size.width / 2, y: size.height / 2)
        arenaPhase = stage == "MAP002" && !arenaDone ? 0 : -1   // v4.190: before applyOverrides — the SW seal reads it
        kidPhase = stage == "MAP002" && map002KidStage == 0 ? 0 : (stage == "MAP002" ? 5 : -1); kidT = 0; kidState = map002KidStage == 0 ? 2 : (map002KidStage == 1 ? 3 : 4); kidAnimT = 0   // v4.194: Event1/LittleKid state from the Stage2SAVE bytes
        oldPhase = stage == "MAP001" ? (map001OldStage < 2 ? 0 : 9) : -1; oldT = 0   // v4.196: ControlEvent2 armed while the old man is jailed/key held
        platPhase = stage == "MAP002" ? (map002PlatDone ? 2 : 0) : -1; platT = 0; platHeight = 407; platCondenserHP = 50   // v4.194: Event4 while DS:0x7b03 pending
        bridgePhase = stage == "MAP002" ? 0 : -1; bridgeT = 0   // v4.194: Event5 ctor is unconditional — bridge restored per entry
        statueNode?.removeFromParent(); statueNode = nil   // v4.191: reset() recreates it on a MAP004 entry while the fight is pending
        hq4Phase = stage == "MAP004" && map004HQStage < 2 ? 0 : -1; hq4T = 0; hq4FightSpawned = false
        ev3Phase = stage == "MAP000" ? 0 : -1; ev3T = 0; ev3Spawned = false   // v4.193: ControlEvent3 recreated per MAP000 load while DS:0x7ae0 pending; plain pair after
        ev4Phase = stage == "MAP000" && !map000Ev4Done ? (map000CondenserDone ? 1 : 0) : -1; ev4T = 0   // v4.193: ControlEvent4 while DS:0x7ad9 pending
        guard !stage.isEmpty else { return }
        // MAP000..MAP007 -> FLOOR0..FLOOR7 (no leading zeros), MAPBOSSn -> FLOORBSn, MAPOCK -> FLOOROCK
        let tail = String(stage.dropFirst(3))
        let n: String
        if stage.hasPrefix("MAPBOSS") { n = "FLOORBS" + String(stage.dropFirst(7)) }
        else if stage == "MAPSPCL" { n = "FLOORSP" }   // special room: MAPSPCL.png + FLOORSP.DAT (336x240)
        else if stage == "MAP003EV" { n = "FLOORE3" }   // v4.186: loadStage3Event (file 0xF3090) loadMap(0x12)=MAP003EV.DAT + loadTile(0x22)=MAP003EV.PTL; floor is FLOORE3.DAT (240x50 cells, base 600)
        else if let k = Int(tail) { n = "FLOOR\(k)" }
        else { n = "FLOOR" + tail }
        guard let f = FloorMap(name: n) else { return }
        f.bridgeGap = stage.hasPrefix("MAPBOSS") || stage == "MAPOCK" || stage == "MAP003EV" ? 0 : (stage == "MAP004" ? 100 : 48)   // v4.186: MAP003EV pits are the glass puzzle — no bridgeGap crossing   // MAP004: rooms are 96 px apart (guess: SunkBlock/jump route)
        // v4.183: ConveyerController belt strips (ctor file 0x5EBC0 args from the
        // createObjects0/1/2 call sites; changeAttrConvey file 0x3D660, dir 3 = +x+y).
        // The exe clears the strip in the ctor and rewrites it after 70 in-view
        // ticks; the port writes it at stage build (always active).
        switch stage {
        case "MAP000": f.setConveyStrip(x: 1696, y: 1092, dir: 3, speed: 2); f.setConveyStrip(x: 2016, y: 1092, dir: 3, speed: 3)
        case "MAP001": f.setConveyStrip(x: 496, y: 772, dir: 3, speed: 4); f.setConveyStrip(x: 1032, y: 660, dir: 3, speed: 2)
        case "MAP002": f.setConveyStrip(x: 965, y: 1252, dir: 3, speed: 5); f.setConveyStrip(x: 1561, y: 996, dir: 3, speed: 5)
        default: break   // MAP003 belts are baked into FLOOR3.DAT only (ConveyArrow_St3 markers)
        }
        guard let (ui, _) = Library.stageImage(stage) else { return }
        let img = SKTexture(image: ui)
        floorMap = f
        elevs = Library.elevators(stage).map { j in
            let isE3 = stage == "MAP007" && j.frame == 57 && j.x == 424
            // extra rows drawn: Elevator2 +27 (MAP007, and MAP001 by the KeyProcess inline-ctor evidence), basic Elevator +23 elsewhere (MAP002 unconfirmed).
            // v4.143: a quest elevator starts inactive — it stays put until its KeyDisk is picked (exe: it is not spawned at
            // all until the key is used — createObjects1 skips it while DS:0x7ac6 != 0 and KeyProcess spawns it on use).
            let quest = Self.keyDiskQuests[stage]?.first { $0.ex == CGFloat(j.x) && $0.ey == CGFloat(j.y) }
            // v4.168: a picked disk's elevator starts active on re-entry (exe: createObjects
            // builds it once the arrow byte is clear; port pickup == key use, see pickedKeyDisks).
            // v4.178: Elevator3 (424,968) is created by ControlKeyScreen on password success
            // (file 0x134770) or at load once DS:0x7bd5 is clear (createObjects7 file 0x10A0D4).
            let active = isE3 ? speakerPasswordSolved : (quest == nil || pickedKeyDisks.contains(quest!.id))
            return Elev(x: j.x, y: j.y, lo: j.lo, hi: j.hi, period: max(1, j.period), h: j.lo, dir: 1, t: 0, frame: j.frame, base: j.base ?? j.y + j.hi, set: Self.backSetFor(stage), extra: isE3 ? 0 : (stage == "MAP007" || stage == "MAP001" ? 27 : 23), node: nil, actor: nil, active: active)
        }
        sunks = Library.sunk(stage).filter { !(stage == "MAP004" && !map004PuzzleDone && $0.y == 1656 && ($0.x == 368 || $0.x == 440)) }   // v4.195: Control5 creates this pair only when the letter puzzle completes (DS:0x7b51)
            .map { j in Sunk(x: j.x, y: j.y, lo: j.lo, hi: j.hi, h: j.cur, frame: j.frame ?? (stage == "MAP007" ? 109 : 13), base: j.base ?? j.y + (stage == "MAP007" ? 306 : 302), set: Self.backSetFor(stage), node: nil) }
        applyOverrides()
        mapW = CGFloat(f.w * 8); mapH = CGFloat(f.h * 8)
        buildElevSunkNodes()
        let node = SKSpriteNode(texture: img)
        node.anchorPoint = .zero; node.size = CGSize(width: mapW, height: mapH)
        node.zPosition = -100; addChild(node); bg = node
        buildEdgeFill(texture: img)   // v4.230 (U1): mirrored foreground beyond the art bounds
        if stage == "MAPOCK" { buildOckBack() }   // v4.200: BadakControl parallax layer behind the tile border
        buildBackdrop()   // v4.223: DOS ST*BACK back-scroll layer (red sky / city) behind transparent tiles
        arenaFloor?.isHidden = true
        let kinds = Set(cfg?.enemies.keys.map { $0 } ?? [])
        eventDone = Array(repeating: false, count: Self.eventGroups[stage]?.count ?? 0)
        pending = []
        stageSpawns = Library.spawns(stage).filter { kinds.contains($0.cls) || $0.cls == "ControlSummonBoltCommander" }   // v4.198: commander spawns become Bolt1 below
            .filter { s in
                // v4.190: MAP002 arena spots — the ev copies are Control2Stage2's
                // waves (stepArena spawns them) and the plain Diod x4 exist only
                // once DS:0x7b18 is clear (createObjects2 else-branch, file 0x55738).
                // v4.228: Banana ev copies are the respawn chain, not extra spawns (10 -> 5);
                // MAP001 ev Diod x9 belong to ControlKey2Stage1's timed spawner (stepDiodControl).
                if s.ev == true, s.cls == "Banana" || (stage == "MAP001" && s.cls == "Diod") { return false }
                if stage == "MAP004" {
                    // v4.191: createObjects4 (file 0xE9C00) branches on DS:0x7b58/0x7b59:
                    // Control8 (dialog, HQ posed) -> Control9 (statue + fight) -> plain
                    // Trans1(825,897)/Stander1(779,964)/Motor(520,998). The plain copies
                    // and the proximity HQ exist only in the branch that owns them;
                    // stepMap004HQ spawns the event HQ/fight itself.
                    if s.cls == "HighQuality" { return false }
                    if map004HQStage < 2, (s.cls == "Trans1" && s.x == 825 && s.y == 897) || (s.cls == "Stander1" && s.x == 779 && s.y == 964) || (s.cls == "Motor" && s.x == 520 && s.y == 998) { return false }
                    return true
                }
                guard stage == "MAP002", Self.arenaSpots.contains(where: { Int($0.0) == s.x && Int($0.1) == s.y }) else { return true }
                if s.ev == true { return false }
                return !(s.cls == "Diod" && !arenaDone)
            }
            .map { (cls: $0.cls == "ControlSummonBoltCommander" ? "Bolt1" : $0.cls, x: CGFloat($0.x), y: sceneY(CGFloat($0.y)), done: false, sp: $0.sp, tag: stage == "MAP004" && !map004Statue10Done && $0.cls == "Stander1" && $0.x == 708 && $0.y == 2305 ? 16 : (stage == "MAPBOSS3" && $0.cls == "Roach" && $0.ev == true ? 37 : ($0.ev == true ? 3 : 0))) }   // v4.283: tag 37 = Control1Boss3 corridor Roaches (GO-arrow gate); v4.184: tag 3 = event-spawned (EnemyInfo != 0, no respawn chain); v4.198: ControlSummonBoltCommander (ctor file 0xBDDB0) builds its Bolt1 at the spawn point; v4.200: tag 16 = Control10Stage4's Stander1 (EnemyInfo 20), its death activates the statue
        // v4.169: Stage6Control3 guard Snow x7 (ctor file 0x11F990) — created with SnowBomb1
        // while DS:0x7baa is pending, so absent on a MAP006 entry after completion. Snow ctor
        // (file 0x113190): HP 86, gems 3, speeds (+0x60/+0x64) and facing (+0x14) per guard,
        // initial state 0x67 (last ctor arg 1); tag 2 marks them for stepEnemies.
        if stage == "MAP006", !snowBomb1Done {
            let guards: [(CGFloat, CGFloat, [Int])] = [(1092, 1460, [128, 80, 0]), (1269, 1448, [192, 124, 1]),
                (1368, 1464, [100, 64, 1]), (991, 1504, [140, 90, 0]), (1202, 1589, [110, 100, 1]),
                (1390, 1536, [170, 70, 0]), (638, 1505, [170, 70, 0])]
            for g in guards { stageSpawns.append((cls: "Snow", x: g.0, y: sceneY(g.1), done: false, sp: g.2, tag: 2)) }
        }
    }


    /// v4.243: stage-entry warm-up, called by ArenaView on the next
    /// run-loop tick after a stage load, while the NOW LOADING screen
    /// is up and the scene is paused. First-use costs (HD texture
    /// upload, per-part PNG decode + halo-strip, HUD run-cycle
    /// composition, HD-miss log writes) used to land in the READY
    /// seconds and stutter; v4.243 moved them into the loading pause.
    /// v4.244: that synchronous warm-up blocked the main thread, so
    /// the 0.9 s NOW LOADING timer (scheduled before warm-up) could
    /// not fire until warm-up finished — loading visibly lengthened.
    /// Warm-up now snapshots what it needs on the main thread, then
    /// decodes/composes on background queues (Library caches are
    /// lock-guarded, decode outside the lock) and GPU-uploads via
    /// SKTexture.preload's async completion, so NOW LOADING keeps its
    /// ~0.9 s and the work overlaps it. Priority set (stage/backdrop/
    /// READY textures, HUD row, active character run cycle + parts,
    /// near-spawn enemy kinds) runs user-initiated in parallel;
    /// the rest (inactive character cycle/parts, item-button images,
    /// far enemy kinds) is deferred to a 2-wide utility queue after
    /// stage start, throttled so it cannot contend with gameplay,
    /// and cancelled if another stage loads first. WARM log lines
    /// carry the measured durations.
    func warmUpStageAssets() {
        warmupToken?.cancel()
        let token = WarmupToken()
        warmupToken = token
        let stageName = stage.isEmpty ? "flat" : stage
        let hd = Library.hd
        let t0 = Date()
        // Already-created node textures: async decode/upload only.
        var nodeTextures: [SKTexture] = []
        var seen = Set<ObjectIdentifier>()
        var nodes: [SKSpriteNode] = backdropNodes + edgeFillNodes + readyNodes
        if let bg { nodes.append(bg) }
        for n in nodes {
            if let t = n.texture, seen.insert(ObjectIdentifier(t)).inserted { nodeTextures.append(t) }
        }
        Library.preloadTextures(nodeTextures) {
            GameLog.log("WARM stage=\(stageName) nodeTextures=\(nodeTextures.count) ms=\(Int(Date().timeIntervalSince(t0) * 1000)) hd=\(hd)")
        }
        // Build decode/compose jobs from a main-thread snapshot.
        var priority: [() -> SKTexture?] = []
        var deferred: [() -> SKTexture?] = []
        // HUD sprite row: gem animation, digits, slash, LV, lives, READY.
        for idx in Array(0x171...0x17A) + Array(0x117...0x120) + [0x223, 0x1BF, 0x1C1]
            + Array(0x121...0x12A) + [455, 456] {
            priority.append { Library.partTexture(set: "ITEM17", index: idx)?.0 }
        }
        // Item-button pickup sprites (ArenaView frames): only needed
        // once an item is held/selected, so deferred.
        for f in [224, 193, 219, 323, 245, 271, 112, 121] {
            deferred.append { _ = Library.frameImage(set: "ITEM17", frame: f); return nil }
        }
        // Characters at their stored forms. Active: HUD run cycle +
        // idle, attack/jump button images, idle/walk/run/attack parts
        // (all reachable during READY). Inactive: idle only up front
        // (HUD static icon + swap button); its run cycle, button
        // images and parts are deferred — a tag in the first seconds
        // may compose a few frames on demand, cached thereafter.
        for (ch, lv, active) in [(character, level, true), (otherCharacter, otherLevel, false)] {
            let set = ch + "LV" + (lv == "Sp" ? "SP" : lv) + "X"
            let runBase = ch == "FAN" ? 120 : 124
            let runCount = ch == "FAN" ? 32 : 23
            let idleFrame = ch == "FAN" ? 30 : 62
            priority.append { Library.frameTexture(set: set, frame: idleFrame)?.0 }
            for f in runBase..<(runBase + runCount) {
                let job: () -> SKTexture? = { Library.frameTexture(set: set, frame: f)?.0 }
                if active { priority.append(job) } else { deferred.append(job) }
            }
            for f in [ch == "FAN" ? 1550 : 1559, 158] {
                let job: () -> SKTexture? = { _ = Library.frameImage(set: set, frame: f); return nil }
                if active { priority.append(job) } else { deferred.append(job) }
            }
            if let c = cfg?.chars[ch] {
                var frames = Set<Int>([c.idle, c.hurtBase])
                for f in c.walkBase..<(c.walkBase + max(1, c.walkMod)) { frames.insert(f) }
                for f in runBase..<(runBase + runCount) { frames.insert(f) }
                for a in c.attacks { for f in a.base..<(a.base + 24) { frames.insert(f) } }
                let frameList = Array(frames)
                let job: () -> SKTexture? = {
                    guard let fs = Library.frameSet(set) else { return nil }
                    var parts = Set<Int>()
                    for f in frameList where f >= 0 && f < fs.frames.count {
                        let p = fs.frames[f].p
                        for i in stride(from: 0, to: p.count - 2, by: 3) { parts.insert(p[i]) }
                    }
                    for idx in parts { _ = Library.partTexture(set: set, index: idx) }
                    return nil
                }
                if active { priority.append(job) } else { deferred.append(job) }
            }
        }
        // Enemy kinds placed in this stage: walk-cycle part textures.
        // Kinds spawning near the entry point are priority; the rest
        // cannot be seen in the first seconds and are deferred.
        var nearKinds = Set<String>(), farKinds = Set<String>()
        for sp in stageSpawns {
            if abs(sp.x - px) < 700, abs(sp.y - py) < 400 { nearKinds.insert(sp.cls) }
            else { farKinds.insert(sp.cls) }
        }
        farKinds.subtract(nearKinds)
        for (kinds, isNear) in [(nearKinds, true), (farKinds, false)] {
            for kind in kinds {
                guard let k = cfg?.enemies[kind] else { continue }
                let set = k.set, walkBase = k.walkBase, walkMod = max(1, k.walkMod)
                let job: () -> SKTexture? = {
                    guard let fs = Library.frameSet(set) else { return nil }
                    var parts = Set<Int>()
                    for f in walkBase..<(walkBase + walkMod) where f >= 0 && f < fs.frames.count {
                        let p = fs.frames[f].p
                        for i in stride(from: 0, to: p.count - 2, by: 3) { parts.insert(p[i]) }
                    }
                    for idx in parts { _ = Library.partTexture(set: set, index: idx) }
                    return nil
                }
                if isNear { priority.append(job) } else { deferred.append(job) }
            }
        }
        // Priority: parallel decode/compose off the main thread, then
        // async GPU upload. NOW LOADING's 0.9 s timer is no longer
        // blocked by any of this.
        let priorityJobs = priority, deferredJobs = deferred
        DispatchQueue.global(qos: .userInitiated).async {
            let collectLock = NSLock()
            var textures: [SKTexture] = []
            DispatchQueue.concurrentPerform(iterations: priorityJobs.count) { i in
                if token.isCancelled { return }
                if let t = priorityJobs[i]() {
                    collectLock.lock(); textures.append(t); collectLock.unlock()
                }
            }
            Library.preloadTextures(textures) {
                GameLog.log("WARM stage=\(stageName) priority=\(priorityJobs.count) textures=\(textures.count) ms=\(Int(Date().timeIntervalSince(t0) * 1000)) hd=\(hd) cancelled=\(token.isCancelled)")
            }
            // Deferred: 2-wide utility queue, after priority, so the
            // tail of the working set fills in during early gameplay
            // without competing with it for cores.
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 2
            queue.qualityOfService = .utility
            for job in deferredJobs {
                queue.addOperation {
                    if !token.isCancelled { _ = job() }
                }
            }
            queue.addOperation {
                GameLog.log("WARM stage=\(stageName) deferred=\(deferredJobs.count) ms=\(Int(Date().timeIntervalSince(t0) * 1000)) cancelled=\(token.isCancelled)")
            }
        }
    }

    // DiskSaw floor trap (exe 0x379F0 ctor / 0x37A60 process / 0x37BC0 scan; set KEY2X, frames 0xa2e..0xa44). Cycle: hidden (wait) -> emerge (frames 0xa2e+t/div,
    // dangerous from 0xa33) -> spin (0xa38 + t/4 % 3) -> retract (0xa3b+t/div, dangerous until 0xa40). Contact box x +-10, depth ~ -6..+10, damage call with arg 4.
    // The three ctor timings (wait/spin/anim divisor) are not in the spawn data: 90 / 90 / 3 are guesses, as is the damage value.
    private struct Saw { let x: CGFloat, y: CGFloat; let node: ActorNode; var state = 0; var t = 0; var phase = 0 }
    private var saws: [Saw] = []
    private var sparkFx: [(node: ActorNode, t: Int)] = []   // v4.265: EffectSpark (ctor file 0x58BD0, ITEM17 frames 0..10, life 22 ticks)
    private var trash: [(node: ActorNode, v: Int, k: Int)] = []   // v4.201: v/k were read back out of node.userData (dictionary + NSNumber bridging) every tick
    private var trashT = 0
    // ---- BigRock (process 0x365F0 / setAttacked 0x367F0): breakable rock drawn from the stage Back set (BACKST4 / BACKST6). ----
    // HP/stage table from the exe: variant A (ctor flag +0x4c = 1, MAP004): 60 -> 40 -> 40 -> 0 and the last stage only breaks on a hit > 20;
    // variant B (flag 0, MAP006): 25 -> 20 -> 15 -> 10 -> break. Frame = base + 2*stage; breaking plays base+8+t/2 for ~98 ticks.
    // Not ported: dropped items (types 0x33/0x21/0x20/0xe are not implemented), the "crush" of objects of type 0x21, floor update (changeHeight).
    private struct Rock { let x: CGFloat, y: CGFloat; let node: ActorNode; let base: Int; let variantA: Bool; var hp: Int; var stage = 0; var shake = 0; var brk = -1; var drop: (cls: String, n: Int)? = nil }
    private var rocks: [Rock] = []
    // v4.263: the two breakable terrain objects that were missing entirely.
    // Small Rock MAP004 (592,1192) frame BACKST4 14, item type 0x0d
    // (ItemEnergy3) x1 hidden inside; ExpIronPost MAP003 (312,952) frame
    // BACKST3 41, HP 100, explodes with no item. See ARENA v4.263.
    private struct SmallRock { let node: ActorNode; var hp: Int; var cracked: Bool; var shake = 0; var brk = -1; var dropped = false }
    private var smallRock: SmallRock? = nil
    private struct IronPost { let node: ActorNode; var hp = 100; var shake = 0; var brk = -1 }
    private var ironPost: IronPost? = nil
    private func rebuildRocks() {
        for r in rocks { r.node.removeFromParent() }
        rocks = []
        smallRock?.node.removeFromParent(); smallRock = nil
        ironPost?.node.removeFromParent(); ironPost = nil
        guard inStage else { return }
        if stage == "MAP004", map004SmallRockStage < 2 {
            let n = ActorNode(set: "BACKST4"); n.show(map004SmallRockStage == 1 ? 16 : 14)
            let y = sceneY(1192); n.position = CGPoint(x: 592, y: y); n.zPosition = 2000 - y; addChild(n)
            smallRock = SmallRock(node: n, hp: 60, cracked: map004SmallRockStage == 1)
        }
        if stage == "MAP003", !map003IronPostDone {
            let n = ActorNode(set: "BACKST3"); n.show(41)
            let y = sceneY(952); n.position = CGPoint(x: 312, y: y); n.zPosition = 2000 - y; addChild(n)
            ironPost = IronPost(node: n)
        }
        let c: (set: String, base: Int, a: Bool)
        if stage == "MAP004" { c = (set: "BACKST4", base: 63, a: true) }
        else if stage == "MAP006" { c = (set: "BACKST6", base: 4, a: false) }
        else { return }
        for sp in Library.spawns(stage) where sp.cls == "BigRock" {
            if stage == "MAP004", map004KeyDone { continue }   // v4.225: the key rock does not respawn once its SpecialKey is taken (was farmable every entry)
            if stage == "MAP006", (sp.x == 280 && sp.y == 1688 && map006Rock280Done) || (sp.x == 264 && sp.y == 1712 && map006Rock264Done) { continue }   // v4.197: DS:0x7b9f/0x7ba0 cleared — createObjects6 skips the broken gate rocks
            let n = ActorNode(set: c.set); n.show(c.base)
            let x = CGFloat(sp.x), y = sceneY(CGFloat(sp.y))
            n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y; addChild(n)
            var r = Rock(x: x, y: y, node: n, base: c.base, variantA: c.a, hp: c.a ? 60 : 25)
            r.drop = Self.rockDrops["\(stage):\(sp.x),\(sp.y)"]
            rocks.append(r)
        }
    }
    /// Items hidden in the MAP006 rocks (ctor args at the BigRock call sites: type +0x4e, count +0x4f). Types 0x21 = Mine, 0x20 = Bomb;
    /// 0xe = Drink (-80 heat); MAP004's 0x33 (SpecialKey) is granted by breakRock, not a rock drop.
    private static let rockDrops: [String: (cls: String, n: Int)] = [
        "MAP006:1352,1728": ("ItemMine1", 10), "MAP006:264,1712": ("ItemBomb", 5), "MAP006:192,1552": ("ItemMine1", 12), "MAP006:280,1688": ("ItemDrink", 1)]
    private func dropItem(_ cls: String, n: Int, x: CGFloat, y: CGFloat, key: String = "") {
        guard let a = Self.itemAnim[cls] else { return }
        let node = ActorNode(set: "ITEM17"); node.show(a.base)
        node.position = CGPoint(x: x, y: y); node.zPosition = 2000 - y; addChild(node)
        items.append((cls, x, y, node, n, key))
    }
    private func rockBlocks(_ x: CGFloat, _ y: CGFloat) -> Bool {
        for r in rocks where r.brk < 0 && abs(x - r.x) < 26 && abs(y - r.y) < 8 { return true }
        if let sr = smallRock, sr.brk < 0, abs(x - 592) < 26, abs(y - sceneY(1192)) < 8 { return true }
        if let ip = ironPost, ip.brk < 0, abs(x - 312) < 14, abs(y - sceneY(952)) < 6 { return true }
        return false
    }
    private func hitRocks(hx: CGFloat, hy: CGFloat, dmg: Int, scanKey: Int = 0) {
        hitBreakables263(hx: hx, hy: hy, dmg: dmg, scanKey: scanKey)   // v4.263
        for i in rocks.indices where rocks[i].brk < 0 && !hitThisAttack.contains((1_000_000 + i) * 10 + scanKey) {
            guard abs(rocks[i].x - hx) <= 42, abs(rocks[i].y - py) <= 18, hy >= rocks[i].y - 24, hy <= rocks[i].y + 60 else { continue }
            hitThisAttack.insert((1_000_000 + i) * 10 + scanKey)
            sfxAt(63, x: rocks[i].x, throttle: 8)   // v4.230 (A6): ROCKHIT
            rocks[i].hp -= dmg; rocks[i].shake = 1
            rocks[i].node.flash()
            guard rocks[i].hp <= 0 else { continue }
            if rocks[i].variantA {
                switch rocks[i].stage {
                case 0: rocks[i].stage = 1; rocks[i].hp = 40
                case 1: rocks[i].stage = 2; rocks[i].hp = 40
                case 2: rocks[i].stage = 3; rocks[i].hp = 0
                default: if dmg > 20 { breakRock(i) } else { rocks[i].hp = 0 }
                }
            } else {
                switch rocks[i].stage {
                case 0: rocks[i].stage = 1; rocks[i].hp = 20
                case 1: rocks[i].stage = 2; rocks[i].hp = 15
                case 2: rocks[i].stage = 3; rocks[i].hp = 10
                default: breakRock(i)
                }
            }
        }
    }
    /// v4.263: small Rock / ExpIronPost hits, called from hitRocks so every
    /// attack scan (melee, jump, rocket fist via applyPlayerHits) reaches them.
    private func hitBreakables263(hx: CGFloat, hy: CGFloat, dmg: Int, scanKey: Int) {
        if var sr = smallRock, sr.brk < 0, !hitThisAttack.contains(2_000_000 * 10 + scanKey),
           abs(592 - hx) <= 40, abs(sceneY(1192) - py) <= 18, hy >= sceneY(1192) - 24, hy <= sceneY(1192) + 60 {
            hitThisAttack.insert(2_000_000 * 10 + scanKey)
            Sfx.playSound(6)   // Rock setAttacked (file 0x5C8E0): playSound(6) every hit
            sr.hp -= dmg; sr.shake = 1; sr.node.flash()
            if sr.hp <= 0 {
                if !sr.cracked {
                    sr.cracked = true; sr.hp = 40; map004SmallRockStage = 1; autoSave()
                    GameLog.log("ROCK small cracked stage=MAP004")
                } else {
                    sr.brk = 0; map004SmallRockStage = 2; autoSave()
                    GameLog.log("ROCK small broken stage=MAP004 item=ItemEnergy3")
                }
            }
            smallRock = sr
        }
        if var ip = ironPost, ip.brk < 0, !hitThisAttack.contains(2_000_001 * 10 + scanKey),
           abs(312 - hx) <= 34, abs(sceneY(952) - py) <= 18, hy >= sceneY(952) - 24, hy <= sceneY(952) + 60 {
            hitThisAttack.insert(2_000_001 * 10 + scanKey)
            ip.hp -= dmg; ip.shake = 1; ip.node.flash()
            if ip.hp < 0 {
                ip.brk = 0; map003IronPostDone = true; autoSave()
                Sfx.playSound(0x11)   // ExpIronPost process state 2 (file 0x5DBA0)
                for (pxx, pyy) in [(304, 979), (317, 965)] { let pn = ActorNode(set: "ITEM17"); pn.show(604); pn.position = CGPoint(x: CGFloat(pxx), y: sceneY(CGFloat(pyy))); pn.zPosition = 2000 - sceneY(CGFloat(pyy)); addChild(pn); pangs.append((pn, 0)) }
                GameLog.log("IRONPOST exploded stage=MAP003")
            } else {
                Sfx.playSound(4)   // surviving hit: HITS (setAttacked file 0x5DDE0)
            }
            ironPost = ip
        }
    }
    // ---- Snow_Punch + ControlEvent6_SnowBomb1/2 (MAP006, v4.161) ----
    // Exe evidence (file = symbols.json addr + 0x36600): createObjects6 (file 0xF1880) branches on the
    // persistent flag bytes DS:0x7baa / 0x7bad..0x7baf. Flag set (event pending): ControlEvent6_SnowBomb1
    // (ctor file 0x11E3F0) / SnowBomb2 (ctor file 0x11E830) are created; their ctors spawn the Snow_Punch
    // stacks (ctor file 0x11DBE0) with segment counts 9 / 5,7,6 and a pointer to the flag byte, and wall
    // off floor cells with changeBlockZHeight (999 / 1999). Flag clear (event done): createObjects6 spawns
    // a remnant 2-segment Snow_Punch directly (count 2, no flag pointer) and no control, so the floor
    // keeps its FLOOR6 default (the opened path). Snow_Punch is a Backactor stack: show (file 0x11DEE0)
    // draws an ITEM17 shadow sprite 247/248 (slot 4) plus BACKST6 frames 0 (body) / 1 or 2 (top) every
    // 17 px; setAttacked (file 0x11E2C0) plays sound 0x44 and, only for a PowerAttack (player state
    // 0x0a, set by A_Powering), enters state 3 which drops one segment after 33 ticks (process file
    // 0x11DCB0); at count 2 a jump attack (player state 0x15, set by A_Jump) enters state 4, which clears
    // *flagPtr; any other hit enters state 2, a 200-tick shake playing sound 69 every 60 ticks (an
    // unloaded slot, Sfx sample-0 fallback). SnowBomb1 process (file 0x11E4C0): flag clear -> EffectQuake(1)
    // + sound 0x11, then quakes at counters 20/27/30/34/38/50 (sounds 2/1/2/1/2/1), fadeInOutWhite
    // (file 0x38B60) 4*counter up to counter 25 then back down, DS:0x8d14 (snowfall) = 2 at counter 50,
    // and the next tick the four cells (560,1496)..(536,1520) drop 999 -> 644 and the control deletes
    // itself. SnowBomb2 process (file 0x11EBC0): all three flags clear -> quake + sound 0x11 x2 + three
    // EffectPang (ctor file 0x57870, frame 604 + t/2, life t <= 12); quakes at counters 5/10/15/20/30
    // (counter 25 is sound + pangs only), pang bursts at every counter step, and after counter 31 the
    // 27 cells around (760..856, 1328..1360) drop 1999 -> 916/896. Port deviations: the port has no
    // PowerAttack / jump-attack states, so a grounded ATTACK hit shrinks (count > 2) or kills (count 2)
    // and hits during the shrink/shake are ignored; the remnant shake keeps the exe 200 ticks / sound 69;
    // completion flags persist in the save (v4.166; exe Stage6SAVE+0x0e/+0x11..+0x13); snowfall intensity (DS:0x8d14),
    // the Stage6Control3 guard Snow and the per-segment shake offsets are ported in v4.169 (see below). Pang map-y = exe visual y + 582 (the punches'
    // z 884 minus the 302 screen-row constant), matching the port's flat map-row drawing.
    private struct SnowPunch {
        let x: CGFloat, y: CGFloat          // scene coords (y = sceneY(mapY))
        let event: Int                      // 1 = SnowBomb1 stack, 2 = SnowBomb2 stack
        var count: Int                      // exe +0x40 segment count
        var topFrame: Int                   // exe +0x71 (1 while event pending, 2 for the remnant)
        var state = 1, t = 0                // exe +0x1d / +0x41
        var faceLeft = false                // exe +0x14 (attacker facing)
        var dead = false                    // state 4 reached (flag cleared)
        var nodes: [ActorNode] = []
        var shadow: SKSpriteNode?
    }
    private var snowPunches: [SnowPunch] = []
    private var snowBomb1Done = false, snowBomb2Done = false   // exe DS:0x7baa / 0x7bad..0x7baf inverted; persisted v4.166 (SaveData.snowBomb1/2Done)
    private var sb1T = -1, sb2T = -1                          // event counters; -1 = not running, 0 = trigger tick
    private var snowPangs: [(node: ActorNode, t: Int)] = []
    /// v4.169 snowfall: Snow_Control (ctor file 0x11D830, arg 0 from createObjects6 file
    /// 0xF18E3) owns DS:0x8d14 intensity; SnowBomb1 sets it to 2 at counter 50 (file
    /// 0x11E67B), then Snow_Control::process (file 0x11D870) re-rolls it to
    /// (counter % 3) + 1 every 200 ticks with 1/20 probability while DS:0x7baa is clear,
    /// and spawns a Snow_St6 flake (ctor file 0x11CA80) every 30 ticks at intensity 1,
    /// else every 5. Flake process (file 0x11CB20): intensity 1 drifts down slowly,
    /// 2 blows left 1-3 px/tick by type, 3 blows right; show (file 0x11CCB0) plots
    /// pixels (slot 14). Port: white dots around the camera with the same rates/motion.
    private var snowIntensity = 0, snowT = 0
    private var snowFlakes: [(node: SKShapeNode, x: CGFloat, y: CGFloat, type: Int, t: Int)] = []
    private var snowFlakePool: [Int: [SKShapeNode]] = [:]   // v4.201: retired flakes by type (radius is baked into the shape path); hidden while pooled, drained with snowFlakes on stage exit
    private var snowFloorOverrides: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
    /// changeBlockZHeight cells: (x, y, height while pending, height after the event).
    private static let sb1Cells: [(Int, Int, Int, Int)] = [(560, 1496, 999, 644), (552, 1504, 999, 644), (544, 1512, 999, 644), (536, 1520, 999, 644)]
    private static let sb2Cells: [(Int, Int, Int, Int)] = [
        (768, 1360, 1999, 916), (776, 1360, 1999, 916), (784, 1360, 1999, 916), (792, 1360, 1999, 896),
        (800, 1360, 1999, 896), (808, 1360, 1999, 896), (816, 1360, 1999, 896), (824, 1352, 1999, 896),
        (832, 1344, 1999, 896), (840, 1336, 1999, 896), (760, 1360, 1999, 916), (768, 1352, 1999, 916),
        (776, 1344, 1999, 916), (784, 1336, 1999, 916), (792, 1328, 1999, 916), (800, 1328, 1999, 916),
        (808, 1328, 1999, 916), (816, 1328, 1999, 916), (824, 1328, 1999, 916), (832, 1328, 1999, 916),
        (840, 1328, 1999, 916), (848, 1328, 1999, 916), (856, 1328, 1999, 916), (832, 1360, 1999, 896),
        (840, 1352, 1999, 896), (848, 1344, 1999, 896), (856, 1336, 1999, 896)]
    /// EffectPang bursts by SnowBomb2 counter (0 = trigger tick): (x, exe visual y).
    private static let sb2Pangs: [Int: [(CGFloat, CGFloat)]] = [
        0: [(790, 760), (775, 800), (812, 740)],
        5: [(795, 745), (765, 775), (850, 845), (830, 800), (800, 780)],
        10: [(790, 760), (775, 800), (822, 740)],
        15: [(825, 845), (775, 815), (850, 800), (800, 780)],
        20: [(800, 780), (830, 760), (782, 792)],
        25: [(795, 765), (775, 779), (812, 815)],
        30: [(795, 745), (765, 775), (825, 845), (810, 800), (800, 780)]]
    private func rebuildSnowPunches() {
        for p in snowPunches { for n in p.nodes { n.removeFromParent() }; p.shadow?.removeFromParent() }
        snowPunches = []; sb1T = -1; sb2T = -1
        for p in snowPangs { p.node.removeFromParent() }; snowPangs = []
        for f in snowFlakes { f.node.removeFromParent() }; snowFlakes = []; for pool in snowFlakePool.values { for n in pool { n.removeFromParent() } }; snowFlakePool = [:]; snowIntensity = 0; snowT = 0
        snowFloorOverrides = []
        guard stage == "MAP006" else { applyOverrides(); return }
        // (mapX, mapY, event, pending segment count) — SnowBomb1/2 ctor call sites.
        let defs: [(CGFloat, CGFloat, Int, Int)] = [(1193, 1450, 1, 9), (879, 1467, 2, 5), (903, 1380, 2, 7), (999, 1428, 2, 6)]
        for d in defs {
            let done = d.2 == 1 ? snowBomb1Done : snowBomb2Done
            var p = SnowPunch(x: d.0, y: sceneY(d.1), event: d.2, count: done ? 2 : d.3, topFrame: done ? 2 : 1)
            for _ in 0..<10 { let n = ActorNode(set: "BACKST6"); n.zPosition = 2000 - p.y; addChild(n); p.nodes.append(n) }
            if let (tex, size) = Library.partTexture(set: "ITEM17", index: 247) {
                let s = SKSpriteNode(texture: tex, size: size); s.anchorPoint = CGPoint(x: 0, y: 1)
                s.position = CGPoint(x: p.x - 15, y: p.y + 2); s.zPosition = 1999 - p.y; addChild(s); p.shadow = s
            }
            snowPunches.append(p)
        }
        updateSnowFloorOverrides()
        layoutSnowPunches()
        GameLog.log("SNOWBOMB rebuild stage=MAP006 sb1Done=\(snowBomb1Done) sb2Done=\(snowBomb2Done)")
    }
    private func updateSnowFloorOverrides() {
        guard stage == "MAP006" else { snowFloorOverrides = []; applyOverrides(); return }
        snowFloorOverrides = Self.sb1Cells.map { (x0: $0.0, y0: $0.1, x1: $0.0 + 8, y1: $0.1 + 8, h: snowBomb1Done && sb1T < 0 ? $0.3 : $0.2, mask: false) }
            + Self.sb2Cells.map { (x0: $0.0, y0: $0.1, x1: $0.0 + 8, y1: $0.1 + 8, h: snowBomb2Done && sb2T < 0 ? $0.3 : $0.2, mask: false) }
        applyOverrides()
    }
    private func layoutSnowPunches() {
        for p in snowPunches {
            // State 3 (shrink): the exe shifts segments above the second by the counter for t < 17 and
            // drops the old top segment. State 2 (shake, process file 0x11DCF9): each segment i has a
            // fixed-point offset accumulated per tick at rates +60i,-60i,+50i,-50i,+40i,-40i,+30i,
            // -30i,+20i,-20i in 20-tick phases (200 total, net zero); show (file 0x11DF5B) draws it at
            // x +/- offset/256 (sign flips with +0x75 per phase pair and the attacker facing +0x14)
            // and y + offset/(5*256), so the stack bends, top segment up to ~37 px.
            for i in p.nodes.indices {
                let n = p.nodes[i]
                if i < p.count {
                    n.isHidden = false
                    n.show(i == p.count - 1 ? p.topFrame : 0)
                    var dx: CGFloat = 0, dy: CGFloat = 0
                    if p.state == 2 {
                        let rates = [60, -60, 50, -50, 40, -40, 30, -30, 20, -20]
                        var raw = 0, left = min(p.t, 200)
                        for r in rates { let take = min(left, 20); raw += r * take; left -= take; if left <= 0 { break } }
                        let phasePair = min(p.t, 199) / 40
                        let sign: CGFloat = (phasePair % 2 == 0) != p.faceLeft ? 1 : -1
                        dx = sign * CGFloat(raw * i) / 256; dy = CGFloat(raw * i) / 1280
                    }
                    if p.state == 3 && p.t < 17 && i > 1 { dx += CGFloat(p.t) * (p.faceLeft ? -1 : 1) }
                    n.position = CGPoint(x: p.x + dx, y: p.y + CGFloat(i * 17) + dy)
                } else if i == p.count, p.state == 3, p.t < 33 {
                    n.isHidden = false; n.show(0)   // the falling segment
                    n.position = CGPoint(x: p.x + CGFloat(p.t) * (p.faceLeft ? -1 : 1), y: p.y + CGFloat(p.count * 17) - CGFloat(p.t * p.t) / 8)
                } else { n.isHidden = true }
            }
            if let s = p.shadow, let (tex, _) = Library.partTexture(set: "ITEM17", index: 247 + (p.t % 2)) { s.texture = tex }
        }
    }
    private func hitSnowPunches(hx: CGFloat, hy: CGFloat, scanKey: Int = 0) {
        for i in snowPunches.indices where snowPunches[i].state == 1 && !hitThisAttack.contains((2_000_000 + i) * 10 + scanKey) {
            let p = snowPunches[i]
            guard abs(p.x - hx) <= 42, abs(p.y - py) <= 18, hy >= p.y - 24, hy <= p.y + CGFloat(p.count * 17) + 24 else { continue }
            hitThisAttack.insert((2_000_000 + i) * 10 + scanKey)
            Sfx.playSound(0x44)   // Snow_Punch setAttacked sound (file 0x11E2C0)
            snowPunches[i].faceLeft = player.facingLeft
            snowPunches[i].t = 0
            if p.count > 2 {
                snowPunches[i].state = 3
                GameLog.log("SNOWPUNCH shrink event=\(p.event) count=\(p.count)->\(p.count - 1) pos=(\(Int(p.x)),\(Int(sceneY(p.y))))")
            } else if !p.dead && !(p.event == 1 ? snowBomb1Done : snowBomb2Done) {
                snowPunches[i].state = 4; snowPunches[i].dead = true; snowPunches[i].topFrame = 2
                GameLog.log("SNOWPUNCH dead event=\(p.event) pos=(\(Int(p.x)),\(Int(sceneY(p.y))))")
                if p.event == 1 { sb1T = 0 }
                else if snowPunches.filter({ $0.event == 2 }).allSatisfy({ $0.dead }) { sb2T = 0 }
            } else {
                snowPunches[i].state = 2   // remnant: exe state 2 shake
            }
            layoutSnowPunches()
        }
    }
    private func stepSnowPunches() {
        guard stage == "MAP006" else { return }
        for i in snowPunches.indices {
            snowPunches[i].t += 1
            switch snowPunches[i].state {
            case 2:   // shake: 200 ticks, sound 69 every 60 (process file 0x11DCB0)
                if snowPunches[i].t % 60 == 1 { Sfx.playSound(69) }   // exe counter 0/60/120/180; port t starts at 1
                if snowPunches[i].t >= 200 { snowPunches[i].state = 1; snowPunches[i].t = 0 }
            case 3:   // shrink: one segment drops after counter > 32
                if snowPunches[i].t > 32 { snowPunches[i].count -= 1; snowPunches[i].state = 1; snowPunches[i].t = 0 }
            case 4:   // death flag already cleared at the hit; back to idle remnant
                snowPunches[i].state = 1; snowPunches[i].t = 0
            default: break
            }
        }
        layoutSnowPunches()
        stepSnowBomb1(); stepSnowBomb2(); stepSnowfall()
        for i in snowPangs.indices { snowPangs[i].t += 1; snowPangs[i].node.show(604 + snowPangs[i].t / 2) }
        snowPangs.removeAll { if $0.t > 12 { $0.node.removeFromParent(); return true }; return false }
    }
    private func stepSnowBomb1() {
        guard sb1T >= 0 else { return }
        if sb1T == 0 {   // trigger tick: flag clear -> quake + EXPLODE, counter starts at 1
            startQuake(1); Sfx.playSound(0x11); sb1T = 1
            GameLog.log("SNOWBOMB1 start"); return
        }
        if sb1T > 50 {   // state 2: floor drops, control deletes itself
            snowBomb1Done = true; sb1T = -1; overlay(.white, 0); updateSnowFloorOverrides()
            GameLog.log("SNOWBOMB1 done floor 999->644 cells=(560,1496)..(536,1520)")
            autoSave()   // v4.166: persist completion immediately (DOS Stage6SAVE+0x0e in the save blob)
            return
        }
        let c = sb1T; sb1T += 1
        if [20, 27, 30, 34, 38, 50].contains(c) { startQuake(1) }
        let sounds = [20: 2, 27: 1, 30: 2, 34: 1, 38: 2, 50: 1][c] ?? 0
        for _ in 0..<sounds { Sfx.playSound(0x11) }
        if c == 50 { snowIntensity = 2; GameLog.log("SNOWFALL intensity=2 (SnowBomb1 counter 50)") }   // v4.169: DS:0x8d14 = 2 (file 0x11E67B)
        if c < 25 { overlay(.white, CGFloat(4 * c) / 100) }              // fadeInOutWhite(4c)
        else if c < 50 { overlay(.white, CGFloat(100 - 4 * (c - 25)) / 100) }
    }
    private func stepSnowBomb2() {
        guard sb2T >= 0 else { return }
        if sb2T == 0 {
            startQuake(1); Sfx.playSound(0x11); Sfx.playSound(0x11); spawnSnowPangs(0); sb2T = 1
            GameLog.log("SNOWBOMB2 start"); return
        }
        if sb2T > 31 {
            snowBomb2Done = true; sb2T = -1; updateSnowFloorOverrides()
            GameLog.log("SNOWBOMB2 done floor 1999->916/896 cells=(760..856,1328..1360)")
            autoSave()   // v4.166: persist completion immediately (DOS Stage6SAVE+0x11..+0x13 in the save blob)
            return
        }
        let c = sb2T; sb2T += 1
        if [5, 10, 15, 20, 30].contains(c) { startQuake(1) }
        let sounds = [5: 1, 10: 3, 15: 2, 20: 1, 25: 1, 30: 2][c] ?? 0
        for _ in 0..<sounds { Sfx.playSound(0x11) }
        spawnSnowPangs(c)
    }
    /// v4.169: Snow_Control + Snow_St6 (see snowIntensity). Spawn position mirrors the exe:
    /// around the view centre / player, direction cycling every spawn; type 0-2 by height.
    private func stepSnowfall() {
        guard stage == "MAP006", snowIntensity > 0 else { return }
        snowT += 1
        if snowBomb1Done, snowT % 200 == 0, Int.random(in: 0..<20, using: &rng) == 0 {
            snowIntensity = snowT % 3 + 1
            GameLog.log("SNOWFALL intensity=\(snowIntensity) t=\(snowT)")
        }
        let interval = snowIntensity == 1 ? 30 : 5
        if snowT % interval == 0 {
            let dir = (snowT / interval) % 4
            let ox = CGFloat(Int.random(in: 0..<50, using: &rng)) * (size.width / 2 + 60) / 50 * (dir % 2 == 0 ? -1 : 1)   // v4.214: was *6 (max 294) around the 480-wide view
            let oy = CGFloat(Int.random(in: 0..<25, using: &rng) * 2) * (dir < 2 ? 1 : -1)
            let x = camBase.x + ox, y = camBase.y + size.height / 2 - 55 + oy   // v4.214: was py+120, near the old view top
            let type = oy > 15 ? 2 : (oy < -8 ? 0 : 1)
            let n: SKShapeNode
            if var pool = snowFlakePool[type], let reused = pool.popLast() { snowFlakePool[type] = pool; n = reused }
            else { n = SKShapeNode(circleOfRadius: CGFloat(type + 1)); addChild(n) }
            n.fillColor = .white; n.strokeColor = .clear; n.alpha = 0.85; n.isHidden = false
            n.position = CGPoint(x: x, y: y); n.zPosition = 3000
            snowFlakes.append((n, x, y, type, 0))
        }
        for i in snowFlakes.indices {
            snowFlakes[i].t += 1
            let type = snowFlakes[i].type
            switch snowIntensity {
            case 1: if snowFlakes[i].t % (3 - type) == 0 { snowFlakes[i].y -= 1 }
            case 2: snowFlakes[i].x -= CGFloat(type + 1); snowFlakes[i].y -= CGFloat(type + 1)
            default: snowFlakes[i].x += CGFloat(type + 1); snowFlakes[i].y -= CGFloat(type + 1)
            }
            snowFlakes[i].node.position = CGPoint(x: snowFlakes[i].x, y: snowFlakes[i].y)
        }
        snowFlakes.removeAll { f in
            if f.y < camBase.y - size.height / 2 - 25 || abs(f.x - camBase.x) > size.width / 2 + 80 {   // v4.214: was -160 / 320 at 480x270
                f.node.isHidden = true
                if (snowFlakePool[f.type]?.count ?? 0) < 64 { snowFlakePool[f.type, default: []].append(f.node) } else { f.node.removeFromParent() }
                return true
            }
            return false
        }
    }
    private func spawnSnowPangs(_ c: Int) {
        for (x, vy) in Self.sb2Pangs[c] ?? [] {
            let n = ActorNode(set: "ITEM17"); n.show(604)
            let y = sceneY(vy + 582)
            n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y; addChild(n)
            snowPangs.append((n, 0))
        }
    }
    // ---- Stage6Control1/2/5/6 + Snow_StepPrints (MAP006, v4.197) ----
    // Exe evidence (file = symbols.json addr + 0x36600): createObjects6 (file 0xF1880)
    // builds these inline (vtable stores, no ctor call): Control1 only while
    // DS:0x7ba2 == 1 (check file 0xF20C3, vtable 0xbc980 file 0xF20DB, count +4 = 0,
    // latches +0xc/+0xd = 1); Control6 unconditionally (vtable 0xbc950 file 0xF210B);
    // Control2 unconditionally (vtable 0xbc970 file 0xF212C, EnemyInfo index +0xc = 1,
    // state +4 = 0); Control5 only while DS:0x7bac == 1 (check file 0xF2943, vtable
    // 0xbc960 file 0xF295B). The flags are Stage6SAVE bytes (base DS:0x7b9c, v4.166):
    // 0x7b9f/0x7ba0 = +0x03/+0x04 (the BigRocks at (280,1688)/(264,1712), ctor calls
    // file 0xF1EBF/0xF1F08 with the flag pointer), 0x7ba2 = +0x06, 0x7bac = +0x10.
    // Control1 process (file 0x11F790): per player, Stand (state 1) sets the latch;
    // Attack1 (state 100 = 0x64, CPU_Attack1 via initCurStateFuncPTR file 0x8A3C0)
    // with latch set, x < 32 and y >= 1710 fires processItemCreate(65, 1689, 4) +
    // playSoundStereo(41 = ENEMYDIE, 65, 1689), clears DS:0x7ba2 and the latch, and
    // counts up; the control deletes itself once the count passes 19 (20 drops max,
    // and only on the visit where the flag was still pending). Control2 process
    // (file 0x11F8B0): state 0 waits for the view origin DS:0x5d72 > 350 and
    // DS:0x5d76 < 1420, then builds ControlMouse (ctor file 0x82A90) at (610,1610)
    // counter 14975 / EnemyInfo index 1 and marks slot DS:0x7d34+6; state 1 waits
    // for the slot to clear (Mouse killed/despawned) and drops ItemPowerGlove1 at
    // (762,1665), then deletes. Control5 process (file 0x11FD80): the player inside
    // x 1096..1116, y 1452..1460 spawns ItemBonus at (1098,1453) with flag pointer
    // DS:0x7bac (pickup clears it) and deletes — a hidden 1UP spot; the data-driven
    // ev copies in _spawns.json are its two player branches, not stage-start items.
    // Control6 process (file 0x11FE70): while both rock flags are still 1 it waits;
    // once either is 0 it sets DS:0x8d14 = 1 (snowfall intensity, Snow_Control
    // process file 0x11D870) and deletes. Footprints: createObjects6 builds a
    // Snow_StepPrints_Control per player (ctor file 0x11FF90, calls file
    // 0xF189D/0xF18C2; +0xc = 0 for 1P, 1 for 2P); its process (file 0x11FFB0, 1P
    // branch) spawns a Snow_StepPrints (ctor file 0x11FEA0) at the player x,
    // y+2 / y-2 on action-counter (+0x12e) residues: Walk (2) / WalkItem (76)
    // counter % 30 == 6 / 22, WalkUp (3) % 30 == 6 / 20, Run (18) % 23 == 11 / 0.
    // The print ctor plays sound 67 (SNOWSTEP) always, but getAttrWarp (file
    // 0x3D840, attr byte >> 2) == 60 makes frame +0x15 = 0 (no print, deleted next
    // tick); otherwise frame = 20 + facing (+0x14, 0 right / 1 left), ageing to
    // 22 + facing at t >= 100 and 24 + facing at t >= 120, deleted at t >= 140
    // (process file 0x11FF00); show (file 0x11FF60) putSprite(x - 9, visualY,
    // frame, slot 14) — slot 14 on MAP006 is BACKST6.PSP (loadStage6 file
    // 0xF0DD0: loadSprite(10, 14) call file 0xF0E3A, da4[10] = BACKST6.PSP; sprites 20..25 are the
    // 18x7/18x5 prints, already in game1.pack; no HD copy, partTexture falls back to SD).
    // Deviations: 1P only (the 2P branches use different residues); WalkItem has
    // no port state (same residues as Walk, so it is covered by Walk); Run is
    // the real Run state since v4.226 (runT is its counter); the Control2
    // camera trigger keeps the port
    // viewport edges plus a proximity fallback (v4.156 precedent) so the Mouse
    // and glove stay reachable; the two Control6 rocks persist broken (their
    // Stage6SAVE flags) while other MAP006 rocks still rebuild per entry.
    private var map006PunchDone = false    // DS:0x7ba2 cleared (Stage6SAVE+0x06), persisted
    private var map006BonusDone = false    // DS:0x7bac cleared (Stage6SAVE+0x10), persisted
    private var map006Rock280Done = false  // DS:0x7b9f cleared (Stage6SAVE+0x03), persisted
    private var map006Rock264Done = false  // DS:0x7ba0 cleared (Stage6SAVE+0x04), persisted
    private var s6c1Armed = false, s6c1Latch = true, s6c1Count = 0
    private var s6c2State = 0              // 0 wait camera, 1 Mouse out, 2 done
    private var s6c5Armed = false, s6c6Done = false
    private var footprints: [(node: SKSpriteNode, y: CGFloat, t: Int, left: Bool)] = []
    private func stepStage6Controls() {
        guard stage == "MAP006" else { return }
        let mapY = sceneY(py)
        // Control6: either gate rock broken -> snowfall intensity 1, once per entry.
        if !s6c6Done, map006Rock280Done || map006Rock264Done {
            s6c6Done = true
            if snowIntensity == 0 { snowIntensity = 1; GameLog.log("STAGE6 Control6 rock broken -> snowfall intensity=1") }
        }
        // Control1: Stand re-arms the latch; Attack1 on the left ledge drops.
        if s6c1Armed {
            if case .idle = pstate, walkTick == 0, jumpT < 0, fallT < 0 { s6c1Latch = true }
            if s6c1Latch, case .attack(let m, _) = pstate, m == 0, px < 32, mapY >= 1710 {
                s6c1Latch = false; s6c1Count += 1
                if Int.random(in: 0..<100, using: &rng) < 33 { dropRandomItem(65, sceneY(1689)) } else { addGem(65, sceneY(1689), 4) }
                Sfx.playSound(41)   // exe playSoundStereo(0x29, 65, 1689, 0) = ENEMYDIE
                if !map006PunchDone { map006PunchDone = true; autoSave() }   // DS:0x7ba2 = 0 on the first drop
                GameLog.log("STAGE6 Control1 drop count=\(s6c1Count)/20 pos=(65,1689)")
                if s6c1Count > 19 { s6c1Armed = false }
            }
        }
        // Control2: camera trigger -> ControlMouse (610,1610); slot clear -> glove.
        if s6c2State == 0 {
            let viewX = refViewX, viewY = mapH - camBase.y - 135   // v4.214: reference edges, trigger timing unchanged
            if (viewX > 350 && viewY < 1420) || (abs(px - 610) < 300 && abs(mapY - 1610) < 220) {
                s6c2State = 1
                let n = ActorNode(set: "ITEM17"); n.show(556)
                n.position = CGPoint(x: 610, y: sceneY(1610)); n.zPosition = 2000 - sceneY(1610); addChild(n)
                pangs.append((n, 0))   // EffectPang warning, ControlMouse counter 14975
                pending.append((26, "Mouse", 610, sceneY(1610), nil, nil, 0, 15, 0, 0, false))
                GameLog.log("STAGE6 Control2 camera view=(\(Int(viewX)),\(Int(viewY))) -> Mouse (610,1610)")
            }
        } else if s6c2State == 1, !pending.contains(where: { $0.tag == 15 }), !enemies.contains(where: { $0.tag == 15 && !$0.dead }) {
            s6c2State = 2
            dropItem("ItemPowerGlove1", n: 1, x: 762, y: sceneY(1665))
            GameLog.log("STAGE6 Control2 Mouse slot clear -> ItemPowerGlove1 (762,1665)")
        }
        // Control5: hidden ItemBonus spot.
        if s6c5Armed, px > 1095, px < 1117, mapY > 1451, mapY < 1461 {
            s6c5Armed = false
            dropItem("ItemBonus", n: 1, x: 1098, y: sceneY(1453))
            GameLog.log("STAGE6 Control5 bonus spot -> ItemBonus (1098,1453)")
        }
        stepFootprints(mapY: mapY)
    }
    private func stepFootprints(mapY: CGFloat) {
        for i in footprints.indices {
            footprints[i].t += 1
            let f = footprints[i], base = f.t < 100 ? 20 : (f.t < 120 ? 22 : 24)
            // v4.201: the frame only changes at t == 100 / 120 (spawn sets base 20);
            // was a partTexture lookup + texture/size assignment every tick per print.
            if f.t == 100 || f.t == 120, let (tex, size) = Library.partTexture(set: "BACKST6", index: base + (f.left ? 1 : 0)) {
                f.node.texture = tex; f.node.size = size
            }
        }
        footprints.removeAll { if $0.t >= 140 { $0.node.removeFromParent(); return true }; return false }
        guard case .idle = pstate, jumpT < 0, fallT < 0, walkTick > 0, !playerDead else { return }
        var dyMap: CGFloat? = nil   // +2 / -2 in map rows, by counter residue
        if moveState == .run {       // Run (18): counter % 23 == 11 -> y+2, == 0 -> y-2
            let r = (runT - 1) % 23
            if r == 11 { dyMap = 2 } else if r == 0 { dyMap = -2 }
        } else if walkUp {   // WalkUp (3): % 30 == 6 -> y+2, == 20 -> y-2 (scene up = map up)
            let r = (walkTick - 1) % 30
            if r == 6 { dyMap = 2 } else if r == 20 { dyMap = -2 }
        } else {                     // Walk (2) / WalkItem (76): % 30 == 6 -> y+2, == 22 -> y-2
            let r = (walkTick - 1) % 30
            if r == 6 { dyMap = 2 } else if r == 22 { dyMap = -2 }
        }
        guard let dy = dyMap else { return }
        Sfx.playSound(67)   // SNOWSTEP: the ctor plays it even when no print is left
        if let f = floorMap, (f.attr(Int(px), Int(mapY)) >> 2) == 60 { return }   // getAttrWarp == 60: frame 0
        let left = player.facingLeft
        guard let (tex, size) = Library.partTexture(set: "BACKST6", index: 20 + (left ? 1 : 0)) else { return }
        let n = SKSpriteNode(texture: tex, size: size); n.anchorPoint = CGPoint(x: 0, y: 1)
        let y = py - dy   // mapY+2 is scene py-2
        n.position = CGPoint(x: px - 9, y: y); n.zPosition = 1999 - py; addChild(n)
        footprints.append((n, y, 0, left))
    }
    // MARK: gems (exe: processItemCreate 0x4e920, Gem 0x4f670/0x4f770, level-up check in Player::process 0x5e2fd)
    /// Gem value of each enemy (ctor field +0x53). v4.228: Trans1 variant 0 = 2 (v1 4 / v2 3 via
    /// per-spawn override), HighQuality 5, Stander1 1 (strong 3 via override).
    private static let gemValue: [String: Int] = ["Disc1": 1, "Stander1": 1, "Bolt1": 2, "Condens": 2, "Tracer1": 2, "WalkBomb": 2, "Trans1": 2, "Monitor": 3, "Roach": 3, "Snow": 3,
        "Key2": 4, "Nut1": 4, "Piano": 5, "HighQuality": 5, "Motor": 6, "Mouse": 7, "Chip1": 8, "Chip2": 8, "Enter": 8, "MotorBoss": 7, "Megatron": 7]   // v4.173: MegatronBoss ctor +0x7b = 7 (file 0x121B6F)   // v4.171: MotorBoss ctor +0x7b = 7 (file 0xE3E8F)
    /// v4.228: only these classes call processItemCreate on death (DOS caller whitelist).
    /// Stander1/Diod/Banana/HighQuality/Boss1/Ocking drop nothing generic; boss scripted
    /// rewards use force: true and are separate (next version).
    private static let dropWhitelist: Set<String> = ["Tracer1", "Trans1", "Chip1", "Chip2", "Disc1", "Condens", "Nut1", "Bolt1", "Motor", "Roach", "Piano", "Monitor", "Snow", "WalkBomb", "Mouse", "Key2", "Enter"]
    /// Gems needed per level (initLevel +0x84): Lv1 50, Lv2 130, Lv3 280, Lv4 500; Lv5/Sp 100000 (never).
    private static let gemNeed: [String: Int] = ["1": 50, "2": 130, "3": 280, "4": 500, "5": 100000, "Sp": 100000]
    private static let gemOffsets: [(Int, Int)] = [(-5, 4), (3, 5), (-3, -4), (5, 3), (-2, -1), (2, 1), (1, -5), (-1, 3)]
    private var gems = 0
    private var gemDrops: [(x: CGFloat, y: CGFloat, v: Int, age: Int, node: ActorNode)] = []
    var onLevelChange: ((String) -> Void)?
    private func addGem(_ x: CGFloat, _ y: CGFloat, _ v: Int) {
        // Gem sprite (ITEM17 NFS frames 319..368: base 319 + kind*10, kind = value-1, 10 frames over the 80-tick rest).
        let kind = max(0, min(4, v - 1))
        let n = ActorNode(set: "ITEM17"); n.show(319 + kind * 10)
        n.position = CGPoint(x: x, y: y + 6); n.zPosition = 2000 - y; addChild(n)
        gemDrops.append((x, y, v, 0, n))
    }
    /// processItemCreate: 33% a random item (cascade below), else gems worth the enemy's value.
    private func dropGems(_ i: Int, force: Bool = false) {
        if !force && !Self.dropWhitelist.contains(enemies[i].kind) { return }   // v4.228: no generic drop (incl. SummonBolt gem 0)
        if enemies[i].gem < 0 { return }   // v4.228: MAP002 Condens (1362,1124) gem 0
        // Motor gem variant (ctor +0x53): MAP004's HP-100 variant drops 4 gems, the normal HP-147 one drops 6 (v4.129)
        let g = enemies[i].gem > 0 ? enemies[i].gem : (enemies[i].kind == "Motor" && stage == "MAP004" ? 4 : (Self.gemValue[enemies[i].kind] ?? 2)), x = enemies[i].x, y = enemies[i].y
        if g <= 0 { return }
        if !force && Int.random(in: 0..<100, using: &rng) < 33 { dropRandomItem(x, y); return }
        if g < 5 { addGem(x, y, g); return }
        // v4.228: processItemCreate (file 0x74F20) split — value >= 8 is total 8
        // (one 4-gem + one extra 4-gem), not 4 + 8x4 = 36 as before.
        addGem(x, y, 4)
        var spots = Self.gemOffsets.map { CGPoint(x: x + CGFloat($0.0), y: y - CGFloat($0.1)) }
        if inStage { spots = spots.filter { walkable($0.x, $0.y) } }
        if g >= 8 { if let p = spots.first { addGem(p.x, p.y, 4) } }
        else { for p in spots.prefix(g - 4) { addGem(p.x, p.y, 1) } }
    }
    /// Random item cascade of processItemCreate: r = rand & 0x7f against the upper bounds below (names from the vtable each branch installs).
    private static let itemCascade: [(upTo: Int, cls: String)] = [(2, "ItemEnergy3"), (9, "ItemEnergy1"), (0x1e, "ItemDrink"), (0x2f, "ItemDrinkHot"), (0x43, "ItemBomb"),
        (0x57, "ItemMine1"), (0x62, "ItemPowerGlove1"), (0x6d, "ItemSpeedGlove1"), (0x78, "ItemRocketPunch"), (0x80, "ItemRoller1")]
    private func dropRandomItem(_ x: CGFloat, _ y: CGFloat) {
        let r = Int.random(in: 0..<128, using: &rng)
        guard let c = Self.itemCascade.first(where: { r < $0.upTo }) else { return }
        dropItem(c.cls, n: 1, x: x, y: y)
    }
    private func stepGems() {
        for i in gemDrops.indices.reversed() {
            gemDrops[i].age += 1
            let g = gemDrops[i]
            let kind = max(0, min(4, g.v - 1)); g.node.show(319 + kind * 10 + g.age / 8 % 10)   // 10-frame gem cycle, 8 ticks/frame over the 80-tick rest
            // exe Gem::process: rests 80 ticks (state 0xb, timer +0x2c), then 22 ticks of the break animation (state 0xc, flicker) and is deleted
            if g.v < 10, g.age > 102 { g.node.removeFromParent(); gemDrops.remove(at: i); continue }   // v4.229: scripted value-10 boss gems never expire (Boss1 pickup gates the fade; expiry would soft-lock)
            g.node.alpha = g.v < 10 && g.age > 80 && g.age / 2 % 2 == 0 ? 0.25 : 1
            guard g.age > 8, !playerDead, abs(g.x - px) < 16, abs(g.y - py) < 12 else { continue }   // pickable after 8 ticks (Gem +0x2c > 7), also while breaking (guess)
            gems += g.v; heatPending -= 10                                                              // each pickup: gauge +0x9a -= 10
            pHP = min(maxHP, pHP + min(4, max(1, g.v)) + 2)   // v4.225: Gem::process (file 0x75D70) also grants HP +3/+4/+5/+6 by gem value 1/2/3/4 (exe pending delta; port applies at once like energy items)
            GameLog.log("GEM pickup v=\(g.v) total=\(gems)/\(Self.gemNeed[level] ?? 0) stage=\(stage.isEmpty ? "flat" : stage)", key: "gem")
            Sfx.playSound(40)   // exe: gem pickup -> PICKGEM (0x28); item pickup -> PICKITEM (0x27)
            g.node.removeFromParent(); gemDrops.remove(at: i)
        }
        if levelUpT == 0, jumpT < 0, fallT < 0, case .idle = pstate, let need = Self.gemNeed[level], gems >= need, let n = Int(level), n < 5 {
            gems = 0; levelUpT = 1; levelUpTarget = levelUpDestination(); startLevelUpMusic(); onStatus?("LEVEL UP -> \(levelUpTarget ?? "?")")   // exe: state 0x3f (A_LevelUpStart), gems reset on entry; DS:0x7bb1==0 -> Sp, ==1 -> next level
            GameLog.log("LEVELUP trigger=gem level=\(level) gems=\(need)/\(need) dest=\(levelUpTarget ?? "?") specialRoomDone=\(specialRoomDone)")
        }
    }
    // MARK: Stage 6 key door -> special room -> level up -> back (exe: ControlSpecialOpenDoor 0xF9ED0, playStage6 flag 0x7cf5 -> stage 14, ControlSpecialRoomEvent 0x116ed0)
    private var doorT = 0, spclT = 0, warpT = 0
    private var spclDlg1Done = false, spclDlg2Done = false   // v4.142: pre-/post-level-up special-room dialog played
    private var spclReturn: CGPoint?
    private var spclOverlay: SKSpriteNode?
    private var spclEvent: ActorNode?   // v4.148: special-room background event frame (SPECIAL set), drawn at DOS map (159,180)
    private var spclEventMissing = false
    private var locked: Bool { levelUpT > 0 || doorT > 0 || spclT > 0 || warpT > 0 || dropT >= 0 || warpTransitActive || hqEventActive || speakerPhase != 0 || arenaPhase == 1 || arenaPhase == 2 || (hq4Phase >= 1 && hq4Phase <= 9) || (ev3Phase >= 1 && ev3Phase <= 5) || (ev4Phase >= 3 && ev4Phase <= 8) || (kidPhase >= 1 && kidPhase <= 4) || (oldPhase >= 1 && oldPhase <= 7) || caveWait >= 0 || victoryLock || ockDissolveT >= 0 }   // v4.287: Ock intro dissolve locks input (exe boss pending 0x10)   // v4.229: boss victory pose   // v4.196: MAP001 old-man cutscene   // v4.194: MAP002 kid cutscene   // v4.193: MAP000 Event3/4 cutscenes   // v4.191: MAP004 HQ cutscene; v4.192: CaveGate state 5 wait   // v4.177: speaker camera pans lock input; v4.190: arena walk/dialog
    /// Door states (exe): record players, 100 ticks wait, sound 0x42 + 60 ticks, walk to (303,1550) (we are already beside it), +30 ticks -> flag 0x7cf5.
    private func stepDoor() {
        doorT += 1
        invuln = max(invuln, 2)
        if doorT == 101 { Sfx.playSound(66, stage: stage) }   // exe playSound(0x42) = door sound: IRONDOOR on MAP004, SPDOOR on MAP006 (this door is MAP006 -> SPDOOR)
        if doorT >= 190 {
            doorT = 0; arrivedFromCode = 10; arrivedStartPoint = 0; carry = true
            stage = "MAPSPCL"; onStageChange?("MAPSPCL")
            GameLog.log("DOOR MAP006 -> MAPSPCL keys=\(specialKey)")
        }
    }
    /// Megatron warp pad (exe ControlWarp_Megatron 0xFA130 + A_Warp 0x6E190): standing on floor height 1311 inside x 590..635, map y 1145..1165 starts the
    /// warp state; A_Warp runs the dematerialise frames (0x7bd + 2t/3) until 2t/3 > 0x39 (~88 ticks) and sets next-stage code 0xd (= Boss 4, MAPBOSS4) since player +0xa6 = 100.
    /// v4.139: the destination is no longer hardcoded — stepGates (pad) sets
    /// warpTarget/warpTargetCode before starting warpT (booth transit: v4.284).
    private func stepWarp() {
        warpT += 1
        invuln = max(invuln, 2)
        if warpT == 2 { Sfx.playSound(0x18) }             // exe A_Warp playSound(0x18) = WARPST (0x6E1A3 CPU / 0x78543 FAN)
        if warpT > 58 { overlay(.black, CGFloat(warpT - 58) / 30) }   // fade length is a guess; the exe's frame animation is not drawn
        if warpT >= 88 {
            warpT = 0; arrivedFromCode = warpTargetCode; arrivedStartPoint = warpStartPoint; carry = true
            closeWarpTransit()   // safety: no transit overlay survives a pad warp
            stage = warpTarget; onStageChange?(warpTarget)
            Sfx.playSound(25)   // v4.230 (A5): WARPEND at arrival (warp screen and Megatron pad alike)
            GameLog.log("WARP -> \(warpTarget) fromCode=\(warpTargetCode)")
        }
    }
    // MARK: warp transit (v4.284) — TelephoneCard on a warp cell -> star-sky pan -> linked booth.
    // User decision 2026-12-12 ("전화부스 워프 원작대로 바꿔줘") after the clear-video audit
    // (51:53): no destination select screen — the WARPMAP1 star-sky art (da1[73], loadWarp
    // file 0x6E8E0) pans across with the destination's WARPK label (da3[111]) and travel to
    // the linked booth is immediate. The v4.139 select screen (DOS playWarp neighbour graph,
    // file 0x6EAF0) is removed; its graph survives as the link table below (3 = MAP003 hub:
    // 1/2/4/5 link back to the hub, 3 links on to 4, 6 links to 5; MAP000 links to 1).
    // Active = visited still applies (WarpStage flags, DOS save +0x2c): an unvisited linked
    // destination refuses the card (kept). Arrival StartPoint 2 (playWarp), WARPEND at arrival.
    // ATTACK / tap skips the pan. The Megatron pad still bypasses straight to Boss 4.

    /// Warp destinations: warp number, stage, marker centre on the 640x400 star-sky map
    /// (y down from top), WARPK label width (for centring), marker sprite height.
    private static let warpDests: [(num: Int, stage: String, mx: CGFloat, my: CGFloat, labelW: CGFloat, sprH: CGFloat)] = [
        (1, "MAP001", 250, 300, 76, 127),
        (2, "MAP002", 480, 190, 76, 227),
        (3, "MAP003", 250, 180, 76, 230),
        (4, "MAP004", 120, 300, 76, 236),
        (5, "MAP006", 250, 60, 95, 185),
        (6, "MAP007", 130, 70, 94, 215),
    ]
    /// Linked booth per warp number (from the DOS neighbour graph, hub = 3).
    private static let warpLink: [Int: Int] = [1: 3, 2: 3, 3: 4, 4: 3, 5: 3, 6: 5]
    /// Stage -> warp number (nil for boss stages, MAP000, MAPSPCL, the flat arena).
    private static func warpNumber(for stage: String) -> Int? {
        switch stage { case "MAP001": return 1; case "MAP002": return 2; case "MAP003": return 3; case "MAP004": return 4; case "MAP006": return 5; case "MAP007": return 6; default: return nil }
    }
    /// Warp destinations the player has visited (persisted in SaveData.warpActive).
    private var warpActive: [Int] = []
    private var warpTransitActive = false
    private var warpDestNum = 3
    private var warpFromNum = 3
    private var warpNode: SKNode?
    private var warpMapNode: SKNode?
    private var warpDimNode: SKSpriteNode?
    private var warpLabelNode: ActorNode?
    private var warpTransitT = 0
    private static let warpTransitTicks = 170   // ~2.8 s at 60 ticks: fade in, pan, hold, fade out
    /// The warp fade's destination (stepWarp generalised from the hardcoded MAPBOSS4):
    /// set by the Megatron pad (MAPBOSS4, code 10) or the telephone-booth transit.
    private var warpTarget = "MAPBOSS4"
    private var warpTargetCode = 10

    /// DOS stage-loader epilogue: entering a stage marks its warp destination visited.
    private func markWarpVisited() {
        guard let n = Self.warpNumber(for: stage), !warpActive.contains(n) else { return }
        warpActive.append(n)
        GameLog.log("WARP visited dest=\(n) stage=\(stage)")
    }

    /// The player stands on a warp cell: floor-cell attr byte (cell offset +6) >> 2 == 1
    /// (exe getAttrWarp 0x17240; ARENA.md:285). Warp cells (map coords, ARENA.md v4.103):
    /// MAP000/001 x232-264 y1080-1088, MAP002 x1376-1408 y992, MAP003 x752-784 y872,
    /// MAP004 x544-576 y1656, MAP006 x1240-1272 y1312-1320, MAP007 x24-56 y1104.
    private var onWarpCell: Bool {
        guard inStage, let f = floorMap else { return false }
        return (f.attr(Int(px), Int(mapH - py)) >> 2) == 1
    }

    /// Use a TelephoneCard (item 0x34): only on a warp cell, and only when the linked
    /// destination has been visited; anywhere else nothing happens and the card is NOT
    /// consumed. On success the star-sky transit starts at once (no select screen).
    func cardPressed() {
        if warpTransitActive || dialogActive || bossWalk || locked || landingEndT > 0 { return }
        guard inStage else { onStatus?("No warp here"); return }
        guard cards > 0 else { onStatus?("No TelephoneCard"); return }
        guard onWarpCell else { onStatus?("No warp signal here"); return }
        markWarpVisited()
        let from = Self.warpNumber(for: stage)
        let destNum = from.flatMap { Self.warpLink[$0] } ?? 1   // MAP000 booth links to MAP001
        guard warpActive.contains(destNum),
              let d = Self.warpDests.first(where: { $0.num == destNum }) else {
            onStatus?("No warp destination yet"); return
        }
        cards -= 1
        Sfx.playSound(38)   // card use ITEMCARD; the transit itself opens silent
        warpFromNum = from ?? destNum
        warpDestNum = destNum
        warpTarget = d.stage
        warpStartPoint = 2   // playWarp writes StartPoint 2 for every destination
        warpTargetCode = Self.codeToMap.first(where: { $0.value == stage })?.key ?? 1
        openWarpTransit()
        onStatus?("WARP -> \(d.stage)")
        GameLog.log("WARP transit from=\(stage) dest=\(destNum) stage=\(d.stage) active=\(warpActive)")
    }

    /// Build the star-sky transit overlay: WARPMAP1.png filling the viewport height,
    /// the destination marker, and its WARPK label centred near the bottom.
    private func openWarpTransit() {
        closeWarpTransit()
        warpTransitT = 0
        let root = SKNode(); root.zPosition = 8000; cam.addChild(root); warpNode = root
        let map = SKNode(); root.addChild(map); warpMapNode = map
        if let (tex, size) = Library.textureWithSize("Stages/WARPMAP1.png") {
            let bg = SKSpriteNode(texture: tex); bg.size = size; bg.position = .zero; map.addChild(bg)
        }
        if let d = Self.warpDests.first(where: { $0.num == warpDestNum }),
           let (tex, size) = Library.partTexture(set: "WARP", index: d.num * 2 - 2) {
            let m = SKSpriteNode(texture: tex)
            m.size = CGSize(width: size.width * 0.5, height: size.height * 0.5)
            m.position = CGPoint(x: d.mx - 320, y: 200 - d.my); m.zPosition = 1
            map.addChild(m)
        }
        let lab = ActorNode(set: "WARPK"); lab.show((warpDestNum - 1) * 9); lab.zPosition = 2
        root.addChild(lab); warpLabelNode = lab
        let dim = SKSpriteNode(color: .black, size: size); dim.zPosition = 10
        root.addChild(dim); warpDimNode = dim
        layoutWarpTransit()
        warpTransitActive = true
    }

    /// Map-node x for a marker centre: centre it, clamped so the 640-wide art
    /// (scaled to fill the viewport height) never exposes an edge.
    private func warpMapX(markerX: CGFloat, scale: CGFloat) -> CGFloat {
        let want = -(markerX - 320) * scale
        let slack = max(0, 320 * scale - size.width / 2)
        return min(max(want, -slack), slack)
    }

    /// Fit the star-sky art to the viewport height and place the label; the pan
    /// position follows the transit clock (also on rotation mid-transit).
    private func layoutWarpTransit() {
        guard warpMapNode != nil else { return }
        let scale = size.height / 400
        warpMapNode?.xScale = scale; warpMapNode?.yScale = scale
        warpDimNode?.size = size
        if let d = Self.warpDests.first(where: { $0.num == warpDestNum }) {
            warpLabelNode?.position = CGPoint(x: -d.labelW / 2, y: -size.height / 2 + 56)
        }
        positionWarpPan(scale: scale)
    }

    private func positionWarpPan(scale: CGFloat) {
        guard let from = Self.warpDests.first(where: { $0.num == warpFromNum }),
              let dest = Self.warpDests.first(where: { $0.num == warpDestNum }) else { return }
        let t = min(max(CGFloat(warpTransitT - 20) / 110, 0), 1)   // pan ticks 20..130
        let e = t * t * (3 - 2 * t)                                 // smoothstep
        let x0 = warpMapX(markerX: from.mx, scale: scale)
        let x1 = warpMapX(markerX: dest.mx, scale: scale)
        warpMapNode?.position = CGPoint(x: x0 + (x1 - x0) * e, y: 0)
    }

    private func closeWarpTransit() {
        warpNode?.removeFromParent(); warpNode = nil
        warpMapNode = nil; warpDimNode = nil; warpLabelNode = nil
        warpTransitActive = false
    }

    /// Transit tick: fade in (0..20), pan (20..130), hold, fade out (140..170),
    /// label bobbing through its 8 frames. The world is paused throughout.
    private func stepWarpTransit() {
        warpTransitT += 1
        invuln = max(invuln, 2)
        positionWarpPan(scale: size.height / 400)
        if warpTransitT % 6 == 0 {
            warpLabelNode?.show((warpDestNum - 1) * 9 + (warpTransitT / 6) % 8)
        }
        let t = warpTransitT
        warpDimNode?.alpha = t < 20 ? 1 - CGFloat(t) / 20
            : t > 140 ? min(1, CGFloat(t - 140) / 30) : 0
        if t >= Self.warpTransitTicks { finishWarpTransit() }
    }

    /// Arrive at the linked booth (also the ATTACK / tap skip path).
    private func finishWarpTransit() {
        guard warpTransitActive else { return }
        closeWarpTransit()
        arrivedFromCode = warpTargetCode; arrivedStartPoint = warpStartPoint; carry = true
        stage = warpTarget; onStageChange?(warpTarget)
        Sfx.playSound(25)   // WARPEND at arrival
        GameLog.log("WARP arrived -> \(warpTarget) fromCode=\(warpTargetCode)")
    }

    /// Tap skips the pan (DOS has no pointer; ATTACK does the same).
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard warpTransitActive, Date() >= warpTapSuppressedUntil else { return }
        finishWarpTransit()
    }

    private func overlay(_ color: SKColor, _ alpha: CGFloat) {
        if spclOverlay == nil { let o = SKSpriteNode(color: .black, size: size); o.zPosition = 9000; cam.addChild(o); spclOverlay = o }   // v4.214: full viewport (layoutViewport resizes on rotation)
        spclOverlay?.color = color; spclOverlay?.alpha = max(0, min(1, alpha))
    }
    /// ControlSpecialRoomEvent timeline (state numbers/lengths from the exe): gather + wait, event-frame animation
    /// (state 8 sub 1, frames 150..298) with the palette dim (setSpecialRoomPalette 100->50 in state 8 sub 0, 50->100
    /// in state 9 sub 1) while the player is forced into state 0x3f (level-up), closing wait 100, fade 98, back to Stage 6.
    /// The exe's states 8-9 run ~700 ticks; the port compresses them into t=160..360, so the full 150..298 frame range is
    /// scaled onto those 200 ticks and the dim (0->0.5, 0.5->0) onto the two 100-tick halves. The dim is a black blend on
    /// the event node, not the white full-screen flash the port used before: setSpecialRoomPalette only scales
    /// SPECIAL.PAL entries 226..244 (the machines' light greys), and during both palette phases the event frame holds
    /// only machine sprites, so darkening the whole node matches the exe's effect on the visible art.
    /// Dialog (v4.142): exe states 7 (5 pages, pre-level-up) and 12 (2 pages, post-level-up) show TALKSPX frames at (106,190)
    /// and wait for Enter; the port's dialog machinery (stepDialog typewriter + advanceDialog, ATTACK to advance) matches
    /// the exe (frame = base + counter/5, Enter fast-forwards then advances). While a dialog is up step() returns early,
    /// so spclT freezes — the room timeline pauses exactly like the exe's state machine waiting for Enter.
    /// If the TALKSPX set is missing from the packs the dialog is skipped silently (room proceeds) rather than stalling.
    private func stepSpecialRoom() {
        spclT += 1; invuln = max(invuln, 2)
        let t = spclT
        updateSpecialEventFrame(t)
        if t <= 60 { overlay(.black, 1 - CGFloat(t) / 60) }                       // fade in (guess)
        else if t < 160 {                                                          // players gather + dialog (exe state 7, 5 pages)
            if !spclDlg1Done {
                if !dialogActive, !dlgSeen.contains("MAPSPCL") { startDialog("MAPSPCL") }
                if dialogActive { return }
                if dlgSeen.contains("MAPSPCL") || Library.frameSet("TALKSPX") == nil { spclDlg1Done = true } else { return }
            }
            overlay(.black, 0)
        }
        else if t == 160 { levelUpT = 1; levelUpTarget = levelUpDestination(); startLevelUpMusic(); onStatus?("LEVEL UP (special room) -> \(levelUpTarget ?? "?")"); GameLog.log("LEVELUP trigger=special-room level=\(level) dest=\(levelUpTarget ?? "?") specialRoomDone=\(specialRoomDone)") }
        if t >= 360, levelUpT == 0 {
            if !spclDlg2Done {                                                     // post-level-up dialog (exe state 12, 2 pages)
                if !dialogActive, !dlgSeen.contains("MAPSPCL2") { startDialog("MAPSPCL2") }
                if dialogActive { return }
                if dlgSeen.contains("MAPSPCL2") || Library.frameSet("TALKSPX") == nil { spclDlg2Done = true } else { return }
            }
            let f = CGFloat(t - 360) / 98                                          // 98-tick fade (state 15)
            overlay(.black, f)
            if t >= 360 + 98 { spclT = 0; specialRoomDone = true; arrivedFromCode = 14; arrivedStartPoint = 3; carry = true; stage = "MAP006"; onStageChange?("MAP006"); GameLog.log("SPCL done flag=1 return=MAP006") }   // exe state 16 writes DS:0x7bb1 = 1
        }
    }
    /// Special-room background event frame (v4.148). ControlSpecialRoomEvent::show (file 0x13E930) draws
    /// showEventFrame(0x9f, 0xb4, frame=[+0x15]) every tick at DOS map (159,180); the 1P run is frames 150..298
    /// (state 8 sub 1, 1 frame per 2 ticks over 300 ticks). The port's t=160..360 window holds the whole run, scaled.
    /// Before the run the frame is 150 (both machines, from the ctor) and after it 298 (left machine only); the
    /// animated sprites overlay the same machines painted into Stages/MAPSPCL.png. The node sits above the stage
    /// image (z -100) and below the player and the dialog (cam space). If the SPECIAL set is missing from the packs
    /// (stale game2.pack) the room proceeds without the animation, like the TALKSPX fallback.
    private func updateSpecialEventFrame(_ t: Int) {
        if spclEvent == nil, !spclEventMissing {
            guard Library.frameSet("SPECIAL") != nil else {
                spclEventMissing = true
                GameLog.log("SPCL event set SPECIAL missing from packs (stale game2.pack?)")
                return
            }
            let n = ActorNode(set: "SPECIAL")
            n.position = CGPoint(x: 159, y: sceneY(180))
            n.zPosition = 0
            addChild(n); spclEvent = n
        }
        guard let n = spclEvent else { return }
        let frame: Int
        var dim: CGFloat = 0
        if t < 160 { frame = 150 }
        else if t < 360 {
            frame = 150 + (t - 160) * 148 / 200
            dim = t < 260 ? CGFloat(t - 160) / 200 : max(0, 0.5 - CGFloat(t - 260) / 200)
        } else { frame = 298 }
        n.show(frame)
        n.dim(dim)
    }
    // MARK: level-up animation (A_LevelUpStart of Level1 0x4b150: timer +0x43; Letter+Gem effects at tick 20, EnemyDie bursts every 6 ticks
    // after tick 35 in a 48-tick rotation, class swap when the second counter +0x12e reaches 0x9a = 154). v4.285: bursts are the real
    // EffectEnemyDie (ctor 0x31f40, ITEM17 sprites 427+counter) at the exe ellipse offsets, not the DieEffectSmall child stand-in.
    private var levelUpT = 0
    /// exe DS:0x7bb1 (1-byte BSS flag): 0 until the special room finishes (ControlSpecialRoomEvent state 16), then 1.
    /// Level-up destination, original code (H1, user decision 2026-12-10: follow the DOS original, not the Android version):
    /// flag 0 -> Sp, flag 1 -> next level. Lv5 always -> Sp (its A_LevelUpStart never reads the flag).
    private var specialRoomDone = false
    private var levelUpTarget: String?
    private func levelUpDestination() -> String {
        if let n = Int(level), n < 5 { return specialRoomDone ? String(n + 1) : "Sp" }
        return "Sp"
    }
    private var lvLabel: SKNode?
    private var lvGem: ActorNode?, lvGemT = 0, lvGemBase = 0x264
    /// EffectLevelUpGem (exe 0x324e0..0x325a0): ITEM17 NFS frames start + 2t/3 for 142 frames, start by level 1..4 = 0x264/0x2f3/0x382/0x411, else 0x4a0; drawn at the player, 20 px above the feet. Ends when 2t/3 > 0x8d.
    private func stepGemFX() {
        guard let g = lvGem else { return }
        let f = lvGemT * 2 / 3
        if f > 0x8d { g.removeFromParent(); lvGem = nil; return }
        g.show(lvGemBase + f); lvGemT += 1
    }
    private var lvBannerX: CGFloat = 0, lvBannerV = 0, lvBannerTarget: CGFloat = 114
    /// Banner motion (exe EffectLevelUpLetter::process 0x323d0): x starts at -100; while x < target it advances by the tick counter v (accelerating);
    /// once v > 0x82 it also advances by v-0x78 (flies off right); v++ each tick; the effect ends when x > 320. Runs independently of the level-up lock.
    private func stepBanner() {
        guard let l = lvLabel else { return }
        if lvBannerX < lvBannerTarget { lvBannerX += CGFloat(lvBannerV) }
        if lvBannerV > 0x82 { lvBannerX += CGFloat(lvBannerV - 0x78) }
        lvBannerV += 1
        if lvBannerX > size.width / 2 { l.removeFromParent(); lvLabel = nil; return }
        // v4.230 (P5): DOS banner y = screen y40 of 200 = centre+60
        // native (dosScreenPoint convention), safe-area clamped;
        // x is camera-space (target = player screen x-46, below).
        let y = min(60, size.height / 2 - safeInsetsScene.top - 8)
        l.position = CGPoint(x: lvBannerX, y: y)
    }
    private static let fxClips: [EffectClip] = Library.effects()
    /// One-shot effect clip from Resources/Effects at a scene position with the clip's own frame times. Returns false when the clip is missing.
    @discardableResult
    private func playFX(_ name: String, at p: CGPoint, scale: CGFloat = 1, z: CGFloat = 4900) -> Bool {
        guard let clip = Self.fxClips.first(where: { $0.name == name }), !clip.frames.isEmpty else { return false }
        let sp = SKSpriteNode(); sp.position = p; sp.zPosition = z; sp.setScale(scale); addChild(sp)
        var acts: [SKAction] = []
        for (i, fr) in clip.frames.enumerated() {
            let next = i + 1 < clip.frames.count ? clip.frames[i + 1].time : fr.time + 1.0 / max(1.0, clip.fps)
            let item = Library.textureWithSize("Effects/\(fr.file).png")
            acts.append(SKAction.run { if let (t, size) = item { sp.texture = t; sp.size = size } })
            acts.append(SKAction.wait(forDuration: max(0.001, next - fr.time)))
        }
        acts.append(.removeFromParent())
        sp.run(.sequence(acts))
        return true
    }

    /// v4.150: EffectEnemyDie (ctor file 0x58540, process file 0x585B0) — the burst at the end of a Motor death.
    /// 10 ticks, frames ITEM17 sprites 427+counter with the per-frame offsets dx [0,-9,-5,-4,-11,-11,-11,-11,-11,-11]
    /// / dy [0,-9,-5,-5,-9,-5,-5,-5,-8,-11] (word tables DS:0x2ace/0x2ae2, file 0x1532CE/0x1532E2); it spawns an
    /// EffectEnemyDieSmall at counter 7 (x-12) and counter 9 (x+12) — that is the existing DieEffectSmall clip
    /// (ITEM17 sprites 543..546, table DS:0x2af6), so the earlier "stand-in" guess is confirmed as the real child
    /// effect. Offsets are DOS px, applied raw. The big burst has no pre-exported clip (Data/_effects.json lives in
    /// the full game1.pack), so it is drawn straight from the ITEM17 sprites, which are already in game2.pack.
    private func playMotorDieEffect(at p: CGPoint, tickScale: Double = 1) {   // v4.285: tickScale 2 = level-up half-rate presentation
        let dx = [0, -9, -5, -4, -11, -11, -11, -11, -11, -11]
        let dy = [0, -9, -5, -5, -9, -5, -5, -5, -8, -11]
        let node = SKSpriteNode()
        node.position = p; node.zPosition = 4900; addChild(node)
        var acts: [SKAction] = []
        for c in 0..<10 {
            acts.append(.run { [weak node] in
                guard let node else { return }
                if let (t, size) = Library.partTexture(set: "ITEM17", index: 427 + c) {
                    node.texture = t; node.size = size
                }
                node.position = CGPoint(x: p.x + CGFloat(dx[c]), y: p.y + CGFloat(dy[c]))
            })
            acts.append(.wait(forDuration: tickScale / 60.0))
        }
        acts.append(.removeFromParent())
        node.run(.sequence(acts))
        node.run(.sequence([.wait(forDuration: 7.0 * tickScale / 60.0), .run { [weak self] in _ = self?.playFX("DieEffectSmall", at: CGPoint(x: p.x - 12, y: p.y - 2)) }]))
        node.run(.sequence([.wait(forDuration: 9.0 * tickScale / 60.0), .run { [weak self] in _ = self?.playFX("DieEffectSmall", at: CGPoint(x: p.x + 12, y: p.y - 2)) }]))
    }
    /// A_LevelUpStart: SBSTOP (stops sound effects) then cdPlay(8) for CPU / cdPlay(9) for FAN (once); the stage track is restarted afterwards (0x4b7b2, track DS:0x6bb2).
    private var levelUpMusicResumeT = -1   // v4.230 (A8): ticks until stage BGM resumes
    private func startLevelUpMusic() {
        Sfx.stopAll()   // v4.230 (A7): SBSTOP at level-up start
        let tr = character == "FAN" ? 9 : 8
        if Bgm.enabled, Bgm.available(tr) { Bgm.play(tr, loop: false) } else { Sfx.play("LEVELUP") }
        levelUpMusicResumeT = 420   // v4.233: ~7 s jingle at 60Hz (was 210 ticks), not the animation end
    }

    private func stepLevelUp() {
        levelUpT += 1
        invuln = max(invuln, 2)
        let t = levelUpT
        if t == 20 {
            // EffectLevelUpLetter (exe 0x32350/0x323d0): 8 glyph sprites (ITEM17 frames 0x1bf..0x1c6) at x +0,10,20,30,40,55,65,75, screen y 40 of a 320-wide view. Motion: see stepBanner.
            let l = SKNode(); l.zPosition = 5000
            for (k, dx) in [0, 10, 20, 30, 40, 55, 65, 75].enumerated() {   // ITEM17.PSP sprites 0x1bf.. = L E V E L U P !  (sprites, not NFS frames; drawn top-left at (x, 40))
                guard let (tex, sz) = Library.partTexture(set: "ITEM17", index: 0x1bf + k) else { continue }
                let g = SKSpriteNode(texture: tex, size: sz); g.anchorPoint = CGPoint(x: 0, y: 1); g.position = CGPoint(x: CGFloat(dx), y: 0); l.addChild(g)
            }
            cam.addChild(l); lvLabel = l
            let gem = ActorNode(set: "ITEM17"); gem.position = CGPoint(x: px, y: py + 20); gem.zPosition = 4950; addChild(gem)
            lvGem = gem; lvGemT = 0; lvGemBase = [1: 0x264, 2: 0x2f3, 3: 0x382, 4: 0x411][Int(level) ?? 1] ?? 0x4a0
            lvBannerX = -size.width / 2 - 100; lvBannerV = 0
            // v4.230 (P5): target x = player screen x - 46 (0x2e),
            // clamped inside the viewport (DOS clamp 10..240 of 320).
            lvBannerTarget = min(size.width / 2 - 90, max(-size.width / 2 + 10, (px - camBase.x) - 0x2e))
        }
        if t > 35, t % 6 == 0 {
            // v4.285: exe burst positions by r = t % 48 (A_LevelUpStart file 0x4B2D0..0x4B564):
            // dx = [-30,0,30,60,30,0,-30,-60], height offset = [6,8,6,-4,-20,-24,-20,-4] for
            // r = 0,6,12,18,24,30,36,42 — an ellipse (60 x 16) centred 8 px below the ctor
            // height base, swept clockwise from upper-left. Scene centre py+20 as before.
            let dx: [CGFloat] = [-30, 0, 30, 60, 30, 0, -30, -60]
            let dh: [CGFloat] = [6, 8, 6, -4, -20, -24, -20, -4]
            let k = (t % 48) / 6
            playMotorDieEffect(at: CGPoint(x: px + dx[k], y: py + 28 + dh[k]), tickScale: 2)
            // no sound here: the exe's A_LevelUpStart plays no WAV (SBSTOP at the start, SBPLAY at the end; the EffectEnemyDie burst is silent)
        }
        if t >= 154 {
            let from = level
            levelUpT = 0   // v4.230 (A8): BGM resume is timed in step(), ~7 s after start
            if let target = levelUpTarget { if target != level { level = target; onLevelChange?(level); _ = loadMaxHP(); pHP = min(pHP, maxHP) } }
            else if let n = Int(level), n < 5 { level = String(n + 1); onLevelChange?(level); _ = loadMaxHP(); pHP = min(pHP, maxHP) }
            levelUpTarget = nil
            invuln = max(invuln, 60)
            GameLog.log("LEVELUP done \(from) -> \(level) specialRoomDone=\(specialRoomDone)")
            autoSave()   // v4.132: a level-up is a progress point too (stage entry is the other one)
        }
    }
    private func clearGems() { for g in gemDrops { g.node.removeFromParent() }; gemDrops = [] }

    private var specialKey = 0, cards = 0
    /// v4.228: cap 5 (Boss4 drops the fifth key at (340,321)); the MAP006
    /// special door requires exactly 5 and consumes all 5.
    private static let specialKeyCap = 5
    private func grantSpecialKey() { specialKey = min(Self.specialKeyCap, specialKey + 1) }
    private func breakRock(_ i: Int) {
        rocks[i].brk = 0
        Sfx.playSound(64)   // exe: rock break -> ROCKBREK (0x40, Rock/BigRock.process)
        if stage == "MAP004", !map004KeyDone { map004KeyDone = true; grantSpecialKey(); Sfx.playSound(35); onStatus?("SpecialKey \(specialKey)"); autoSave(); GameLog.log("ITEM SpecialKey rock-grant stage=MAP004 keys=\(specialKey)") }   // rock hides SpecialKey 0x33 (ITEM17 frames 1491..1547); granted directly, no field item; key pickup -> ITEMSELC (0x23, processItemKey); v4.225: once only (map004KeyDone, persisted)
        if stage == "MAP006", rocks[i].x == 280, Int(sceneY(rocks[i].y)) == 1688, !map006Rock280Done { map006Rock280Done = true; autoSave(); GameLog.log("STAGE6 rock (280,1688) broken flag DS:0x7b9f=0") }   // v4.197: BigRock flagPtr
        if stage == "MAP006", rocks[i].x == 264, Int(sceneY(rocks[i].y)) == 1712, !map006Rock264Done { map006Rock264Done = true; autoSave(); GameLog.log("STAGE6 rock (264,1712) broken flag DS:0x7ba0=0") }
        if let d = rocks[i].drop { dropItem(d.cls, n: d.n, x: rocks[i].x, y: rocks[i].y - 6) }
    }
    /// v4.227 ItemRocketPunch flying fist: accelerates +-6 px/tick^2 from
    /// rest, turns around at range/wall and returns to the player, hitting
    /// on both legs (hit set clears at the turn), attack type 0x49,
    /// damage field +0x89 = [2,3,4,5,6,10] by level for both characters,
    /// doubled by PowerGlove. Turn range 190px is an interpretation
    /// (audit gives acceleration/return, no range constant).
    private func stepRockets() {
        guard !rocketFlying.isEmpty else { return }
        var keep: [Rocket] = []
        for var r in rocketFlying {
            r.t += 1
            if !r.returning {
                r.vx += r.dir * 6
                if abs(r.x - px) > 190 || r.x < 0 || r.x > worldW || (inStage && !walkable(r.x, r.y)) {
                    r.returning = true; r.hitIds = []
                }
            } else {
                let toPlayer: CGFloat = px >= r.x ? 1 : -1
                r.vx += toPlayer * 6
                if abs(r.x - px) < 16 && abs(r.y - py) < 24 { r.node.removeFromParent(); continue }
            }
            r.vx = max(-18, min(18, r.vx))   // cap interpretation: uncapped +-6/tick^2 excursions exceed 400px
            r.x += r.vx
            r.node.position = CGPoint(x: r.x, y: r.y)
            r.node.facingLeft = r.vx < 0
            r.node.show(219)
            if let i = enemies.indices.first(where: { !enemies[$0].dead && enemies[$0].fallT < 0 && !r.hitIds.contains(enemies[$0].id) && !Self.motorUnhittable(enemies[$0]) && !Self.reactUnhittable(enemies[$0]) && !boss1Unhittable(enemies[$0]) && !motorBossUnhittable(enemies[$0]) && !megatronUnhittable(enemies[$0]) && !ockUnhittable(enemies[$0]) && abs(enemies[$0].x - r.x) <= box(enemies[$0].kind).hw + 5 && abs(enemies[$0].y - r.y) < box(enemies[$0].kind).depth + 8 && abs(enemies[$0].lift - pz) < 60 }) {
                r.hitIds.insert(enemies[i].id)
                let dmg = [2, 3, 4, 5, 6, 10][levelIdx] * (powerGloveTimer > 0 ? 2 : 1)
                var st = enemies[i].state
                _ = Combat.hit(enemy: enemies[i].kind, state: &st, damage: dmg, attackType: 0x49, rng: &rng)
                enemies[i].state = st
                var motorSnd: String? = nil
                if enemies[i].kind == "Motor" && st.hp > 0 { motorSnd = motorHitReaction(i, attackType: 0x49, dmg: dmg) }
                var bossSnd: Int? = nil
                if enemies[i].kind == "Boss1" && st.hp > 0 { bossSnd = boss1HitReaction(i, attackType: 0x49, dmg: dmg, attackerFacingLeft: r.vx < 0) }
                if enemies[i].kind == "MotorBoss" { bossSnd = motorBossHitReaction(i, dmg: dmg, attackerFacingLeft: r.vx < 0) }
                if enemies[i].kind == "Cooler" { bossSnd = coolerHitReaction(i) }
                if enemies[i].kind == "Megatron" { bossSnd = megatronHitReaction(i, attackType: 0x49, dmg: dmg, attackerFacingLeft: r.vx < 0) }
                if enemies[i].kind == "Ocking2" { bossSnd = ockHitReaction(i, attackType: 0x49, dmg: dmg) }   // v4.229
                var reactSnd: Int? = nil
                if motorSnd == nil && bossSnd == nil && st.hp > 0 { reactSnd = enemyHitReaction(i, attackType: 0x49, dmg: dmg, attackerFacingLeft: r.vx < 0) }
                if motorSnd == nil && bossSnd == nil && reactSnd == nil { enemies[i].stun = 14 }
                else if let bs = bossSnd { Sfx.playSound(bs) } else if let rs = reactSnd { Sfx.playSound(rs) } else if let ms = motorSnd { Sfx.play(ms) }
                if st.hp > 0 { maybeStartGenericFall(i) }
                enemies[i].node.flash()
                if !ockIntercept(i), st.hp <= 0 { killEnemy(i) }   // v4.229: Ock thresholds checked on every hit
                if !r.returning { r.returning = true; r.hitIds = [] }   // fist turns back after a hit
            }
            if r.t > 240 { r.node.removeFromParent() } else { keep.append(r) }
        }
        rocketFlying = keep
    }

    private static let rockShakeX: [CGFloat] = [-1, 0, 1, 0, -1, 0, 1]   // v4.201: was rebuilt every tick
    private func stepRocks() {
        let shakeX = Self.rockShakeX
        for i in rocks.indices {
            if rocks[i].brk >= 0 {
                rocks[i].brk += 1
                let f = rocks[i].base + 8 + rocks[i].brk / 2
                if rocks[i].brk / 2 > 48 { rocks[i].node.removeFromParent(); rocks[i].shake = 0; rocks[i].brk = 9999; continue }
                rocks[i].node.show(f)
                continue
            }
            if rocks[i].brk == 9999 { continue }
            var dx: CGFloat = 0
            if rocks[i].shake > 0 { dx = shakeX[min(6, rocks[i].shake - 1)] * 2; rocks[i].shake += 1; if rocks[i].shake > 7 { rocks[i].shake = 0 } }
            rocks[i].node.show(rocks[i].base + 2 * rocks[i].stage)
            rocks[i].node.position = CGPoint(x: rocks[i].x + dx, y: rocks[i].y)
        }
        // v4.263 small Rock: break frames 18+brk/4 (DOS 18+counter/2 at
        // 30 Hz), ROCKBREK at DOS counter 10, ItemEnergy3 at counter 40,
        // gone after counter 84 — all doubled for the 60-tick port.
        if var sr = smallRock {
            if sr.brk >= 0 {
                sr.brk += 1
                if sr.brk == 20 { Sfx.playSound(64) }
                if sr.brk >= 80, !sr.dropped { sr.dropped = true; dropItem("ItemEnergy3", n: 1, x: 592, y: sceneY(1192) - 6) }
                if sr.brk > 168 { sr.node.removeFromParent(); smallRock = nil } else { sr.node.show(18 + sr.brk / 4); smallRock = sr }
            } else {
                var dx: CGFloat = 0
                if sr.shake > 0 { dx = shakeX[min(6, sr.shake - 1)] * 2; sr.shake += 1; if sr.shake > 7 { sr.shake = 0 } }
                sr.node.show(sr.cracked ? 16 : 14)
                sr.node.position = CGPoint(x: 592 + dx, y: sceneY(1192))
                smallRock = sr
            }
        }
        if var ip = ironPost {
            if ip.brk >= 0 {
                ip.brk += 1
                if ip.brk > 30 { ip.node.removeFromParent(); ironPost = nil } else { ironPost = ip }
            } else {
                var dx: CGFloat = 0
                if ip.shake > 0 { dx = shakeX[min(6, ip.shake - 1)] * 2; ip.shake += 1; if ip.shake > 7 { ip.shake = 0 } }
                ip.node.show(41)
                ip.node.position = CGPoint(x: 312 + dx, y: sceneY(952))
                ironPost = ip
            }
        }
    }

    private func rebuildSaws() {
        for sw in saws { sw.node.removeFromParent() }
        saws = []
        for t in trash { t.node.removeFromParent() }
        trash = []
        guard inStage else { return }
        // Trash1: paper scraps lying on the floor (settled state: frame variant*430 + (t/4)%14). The exe also drops them from the air and the FAN wind blows them; not ported.
        if Library.frameSet("TRASH") != nil {
            let args = Library.trash(stage)
            for (k, sp) in Library.spawns(stage).filter({ $0.cls == "Trash1" }).enumerated() where k < args.count {
                let n = ActorNode(set: "TRASH"); n.show(args[k][0] * 430)
                n.position = CGPoint(x: CGFloat(sp.x), y: sceneY(CGFloat(sp.y))); n.zPosition = 900 - sceneY(CGFloat(sp.y))
                if args[k][1] != 0 { n.facingLeft = true }
                addChild(n); trash.append((node: n, v: args[k][0] * 430, k: k))
            }
        }
        for (k, sp) in Library.spawns(stage).enumerated() where sp.cls == "DiskSaw" {
            let n = ActorNode(set: "KEY2X"); n.show(0xa2e)
            let x = CGFloat(sp.x), y = sceneY(CGFloat(sp.y))
            n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y; addChild(n)
            saws.append(Saw(x: x, y: y, node: n, phase: (k * 23) % 90))   // stagger the traps (the exe starts them all at 0; kept off-sync so rows are not all up together)
        }
    }

    private func stepTrash() {
        trashT += 1
        for t in trash {
            let n = t.node, v = t.v, k = t.k
            n.show(v + ((trashT + k * 5) / 4) % 14)
            // v4.183: Trash1::process (file 0x745E0) also rides conveyor belts
            // (getAttrConvey caller) — settled scraps drift with the belt.
            if let f = floorMap {
                let a = f.convey(Int(n.position.x), Int(mapH - n.position.y))
                if a != 0 {
                    let sp = CGFloat(a >> 4) / 4
                    n.position.x += CGFloat((a & 1) - ((a >> 1) & 1)) * sp
                    n.position.y -= CGFloat(((a >> 2) & 1) - ((a >> 3) & 1)) * sp
                    n.zPosition = 900 - n.position.y
                }
            }
        }
    }

    /// v4.183: conveyor belts (exe getAttrConvey file 0x3D5B0, changeAttrConvey
    /// file 0x3D660, ConveyerController ctor file 0x5EBC0 / process file 0x5ECE0).
    /// The belt attribute is baked into FLOOR0/1/2/3.DAT cell bytes +4/+5
    /// (speed<<4 | dir bits 1=+x 2=-x 4=+y 8=-y); the controller rewrites the same
    /// values over a 60-cell strip once it has been in view for 70 ticks (its ctor
    /// first writes 0, so the belt is inert until the machine activates — the port
    /// writes the strip at stage build, always active, a <=70-tick difference on
    /// first approach; the machine/eye/arrow visuals are not drawn). PlayerCPU::process (file 0x846CA) samples (x-8,y) then (x+8,y)
    /// while grounded and displaces by dir * speed/4 px per tick; Chip1/Chip2
    /// (process file 0x49A90) ride the same way. Belt strips: MAP000 (1696,1092)
    /// speed 2 / (2016,1092) speed 3, MAP001 (496,772) speed 4 / (1032,660)
    /// speed 2, MAP002 (965,1252) / (1561,996) speed 5, all dir 3 (+x+y); MAP003
    /// belts are baked horizontal (+x, speeds 3/5/7) with ConveyArrow_St3 markers.
    private func stepConvey() {
        guard inStage, let f = floorMap else { return }
        func belt(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat)? {
            for sx in [x - 8, x + 8] {
                let a = f.convey(Int(sx), Int(mapH - y))
                if a != 0 {
                    let sp = CGFloat(a >> 4) / 4
                    return (CGFloat((a & 1) - ((a >> 1) & 1)) * sp,
                            -CGFloat(((a >> 2) & 1) - ((a >> 3) & 1)) * sp)
                }
            }
            return nil
        }
        if !playerDead, jumpT < 0, fallT < 0, dropT < 0, let (vx, vy) = belt(px, py) {
            // v4.236: a belt may carry the player off a pit edge; the
            // idle over-pit check starts the fall next tick (belt attr
            // reads 0 over the pit, so it cannot carry across).
            if playerGroundGate(px + vx, py, axisX: true, allowPitEntry: true) { px += vx }
            if playerGroundGate(px, py + vy, axisX: false, allowPitEntry: true) { py += vy }
        }
        for i in enemies.indices where !enemies[i].dead && enemies[i].fallT < 0 {
            // v4.257: a thrown enemy lying on the belt (down/get-up, and
            // plain stun/slide) is carried with it — user threw one onto
            // the MAP000 rail and it lay there unmoved while the belt ran
            // under it. DOS only documents Chip1/Chip2/Trash1 riding
            // (getAttrConvey callers, v4.183); a downed body riding is
            // the physical expectation and a deliberate extension.
            // Airborne (throw flight, lift) and TimeWatch-frozen enemies
            // are not carried. Movement uses airOK (floor or pit, no
            // wall/rock) instead of the foot gate, so the belt can carry
            // the body off the edge, where maybeStartGenericFall drops
            // it like any other enemy fall; belt attr reads 0 over the
            // pit, so it cannot be carried across a gap.
            // v4.269: belt momentum past the belt end. The diagonal belt
            // attr ends exactly at the pit boundary row (MAP000 belt
            // y1088..1167, pit from y1168), so the push stopped with the
            // centre already over the pit but one support sample still
            // on the diagonal floor edge — canFall (all three samples
            // below z-6) never fired and the body hung on the lip until
            // downT expired and the AI foot gate held it there (user:
            // thrown onto the rail, carried down, stuck at the end, no
            // cliff fall). Offline sweep of every belt-attr start cell
            // (4px grid, FLOOR0): 656 fell, 144 hung centre-over-pit,
            // 616 stopped on floor where the belt ends on solid ground.
            // Fix: remember the belt velocity while down-carried and
            // keep applying it after the attr ends — full speed while
            // support is incomplete (pit lip, so the body clears the
            // edge and maybeStartGenericFall drops it, no gems), decaying
            // x0.9/tick on full support so a belt ending on solid floor
            // only slides ~10x belt speed and stops. Momentum is capped
            // (30 ticks on floor, 120 on a lip) and cleared on fall /
            // throw / both-axes-blocked, so it cannot carry the body
            // across a pit: canFall fires as soon as all samples are
            // pit, before any far side is reached. Sweep with this rule:
            // FLOOR0 hanging 144 -> 0 (820 fall), FLOOR3 +x belts
            // unchanged (669 fall, 0 hanging before and after).
            let downCarry = freezeTimer == 0 && enemies[i].throwT < 0 && enemies[i].lift == 0
                && (enemies[i].downT > 0 || enemies[i].stun > 0 || enemies[i].beltMomentumT > 0)
            if downCarry {
                var vx: CGFloat, vy: CGFloat
                let onBelt = belt(enemies[i].x, enemies[i].y)
                if let b = onBelt {
                    vx = b.0; vy = b.1
                    enemies[i].beltVX = vx; enemies[i].beltVY = vy
                    enemies[i].beltMomentumT = 30; enemies[i].beltMomentumAge = 0
                } else if enemies[i].beltMomentumT > 0 {
                    if supportCount(enemies[i].x, enemies[i].y, half: enemies[i].half) >= 3 {
                        enemies[i].beltVX *= 0.9; enemies[i].beltVY *= 0.9
                        enemies[i].beltMomentumT -= 1
                    } else {
                        enemies[i].beltMomentumAge += 1
                        if enemies[i].beltMomentumAge > 120 {
                            enemies[i].beltMomentumT = 0; enemies[i].beltVX = 0; enemies[i].beltVY = 0
                            continue
                        }
                    }
                    vx = enemies[i].beltVX; vy = enemies[i].beltVY
                    if abs(vx) < 0.03 && abs(vy) < 0.03 { enemies[i].beltMomentumT = 0; continue }
                } else { continue }
                var moved = false
                if airOK(enemies[i].x + vx, enemies[i].y) { enemies[i].x += vx; moved = true }
                if airOK(enemies[i].x, enemies[i].y + vy) { enemies[i].y += vy; moved = true }
                if !moved { enemies[i].beltMomentumT = 0; enemies[i].beltVX = 0; enemies[i].beltVY = 0; continue }
                // v4.270: momentum past the belt end must not carry the
                // body across a pit corner onto the far floor. On the
                // MAP000 diagonal the south-east floor lobe (x>=2160,
                // y1176+) sits past the pit row, and a body sliding
                // south-east could keep one support sample on the lobe
                // edge the whole way, so canFall (all samples below
                // z-6) never fired and it came to rest alive on the
                // lower floor. Once the centre is over a pit cell with
                // incomplete support in the momentum phase, it is off
                // the cliff: start the pit fall now (fallPit landing
                // rules above keep it from re-landing on the edge).
                if onBelt == nil, f.z(Int(enemies[i].x), Int(mapH - enemies[i].y)) == 1,
                   supportCount(enemies[i].x, enemies[i].y, half: enemies[i].half) < 3,
                   Self.fallKinds.contains(enemies[i].kind), enemies[i].state.hp > 0 {
                    startEnemyFall(i, ret: 0, vx: 0)
                } else {
                    maybeStartGenericFall(i)
                }
                if enemies[i].fallT >= 0 { enemies[i].beltMomentumT = 0; enemies[i].beltVX = 0; enemies[i].beltVY = 0 }
                continue
            }
            guard enemies[i].kind == "Chip1" || enemies[i].kind == "Chip2",
                  let (vx, vy) = belt(enemies[i].x, enemies[i].y) else { continue }
            if walkable(enemies[i].x + vx, enemies[i].y) { enemies[i].x += vx }
            if walkable(enemies[i].x, enemies[i].y + vy) { enemies[i].y += vy }
        }
    }

    private func stepSaws() {
        for i in saws.indices {
            saws[i].t += 1
            let t = saws[i].t
            var dangerous = false
            switch saws[i].state {
            case 0:
                saws[i].node.show(0xa2e)
                if t + saws[i].phase > 90 {
                    saws[i].state = 1; saws[i].t = 0; saws[i].phase = 0
                    if abs(px - saws[i].x) < 320 { sfxAt(54, x: saws[i].x, throttle: 25) }   // v4.230 (A6): ELECSAW emerge
                }
            case 1:
                let f = 0xa2e + t / 3
                saws[i].node.show(min(f, 0xa38)); dangerous = f > 0xa32
                if f >= 0xa38 { saws[i].state = 2; saws[i].t = 0 }
            case 2:
                saws[i].node.show(0xa38 + (t / 4) % 3); dangerous = true
                if t > 90 { saws[i].state = 3; saws[i].t = 0 }
            default:
                let f = 0xa3b + t / 3
                saws[i].node.show(min(f, 0xa44)); dangerous = f < 0xa40
                if f >= 0xa44 { saws[i].state = 0; saws[i].t = 0 }
            }
            if dangerous && !playerDead && invuln == 0 && godTimer == 0 && abs(px - saws[i].x) < 18 && abs(py - saws[i].y) < 10 { hurtPlayer(5) }
        }
    }

    /// v4.265: electric spark floor (circuit holes). DOS evidence: the
    /// player process (CPU file 0x84852 / FAN file 0x87362) checks
    /// getAttrSpark(x+8, y) then (x-8, y) every tick unless unhittable
    /// (+0x35 == 4); on a spark cell HP -= 6, state 0x0f/0x10
    /// (A_SparkShock), and processStage1Spark (file 0x5FAC0) spawns an
    /// EffectSpark at the SparkX/SparkY table point for the cluster and
    /// 16px y-band. Spark cells exist only in FLOOR0/1 (two diagonal
    /// strips: x432..528 y768..855 and x1952..2048 y1088..1167 — the
    /// circuit holes east of ItemGod) and FLOOR2 (x904..1000
    /// y1256..1335). No fire emitter, Diod or Control hazard sits at the
    /// MAP000 circuit area (spawns there: conveyors, Backobj canisters,
    /// ItemGod, Trash1). Damage routes through the v4.242 2/3 hazard
    /// scaling (6 -> 4). Deviations: the exe subtracts 208 from the
    /// first cluster's SparkY (effect 208px above the holes) and always
    /// uses the stage-1 table (MAP002's effect lands off-area); the port
    /// draws the spark on the holes / at the player on MAP002. Sound
    /// ELECSM (46) is the port's electric-contact sound (interpretation;
    /// the shock handler's own sound call was not isolated).
    /// v4.266: GOD does not block the shock in DOS. The spark check
    /// (file 0x84852/0x87362) excludes only +0x35 == 4 (unhittable type:
    /// level-up/warp/shock itself); cheat God (processCheatKey file
    /// 0x837ac) and ItemGod/Godtime (ctor file 0xAD090) set only the
    /// blink/invulnerability timer +0x13e and +0xef (4200 cheat / 1200
    /// item), never +0x35, and the handler subtracts HP directly. The
    /// port's godTimer/invuln guard therefore suppressed a shock DOS
    /// applies (user video: GOD 8s over the holes, no shock) and is
    /// removed; cutscene/dialogue/tag/drop/jump guards stand in for
    /// +0x35 == 4.
    private func stepSparkFloor() {
        for i in sparkFx.indices { sparkFx[i].t += 1; sparkFx[i].node.show(min(sparkFx[i].t / 2, 10)) }   // EffectSPARK table: frame = counter/2, dies after counter 21
        sparkFx.removeAll { if $0.t > 21 { $0.node.removeFromParent(); return true }; return false }
        guard inStage, let f = floorMap, !playerDead,
              jumpT < 0, fallT < 0, dropT < 0, tagT < 0, !locked, !dialogActive else { return }   // v4.266: no godTimer/invuln guard — DOS spark bypasses the +0x13e timer (see above)
        if case .shock = pstate { return }
        if case .thunder = pstate { return }
        if case .slip = pstate { return }
        let my = Int(mapH - py)
        let hitRight = f.spark(Int(px) + 8, my)
        let hitLeft = !hitRight && f.spark(Int(px) - 8, my)
        guard hitRight || hitLeft else { return }
        // EffectSpark position: SparkX/SparkY tables (DS 0x3260/0x3288).
        let sparkX: [CGFloat] = [453, 459, 485, 491, 517, 1974, 1980, 2006, 2012, 2038]
        let sparkY: [CGFloat] = [782, 798, 814, 830, 846, 1102, 1118, 1134, 1150, 1166]
        var ex = px, ey = py
        if stage == "MAP000" || stage == "MAP001" {
            let cluster = px < 550 ? 0 : 1
            let bands: [CGFloat] = cluster == 0 ? [788, 804, 820, 836] : [1107, 1123, 1139, 1155]
            var idx = 4
            for (i, b) in bands.enumerated() where CGFloat(my) < b { idx = i; break }
            ex = sparkX[cluster * 5 + idx]; ey = sceneY(sparkY[cluster * 5 + idx])
        }
        let n = ActorNode(set: "ITEM17"); n.show(0)
        n.position = CGPoint(x: ex, y: ey); n.zPosition = 2000 - ey
        addChild(n); sparkFx.append((n, 0))
        let scaled = scaledIncomingDamage(6)
        pHP -= scaled; invuln = max(invuln, 35)
        landingEndT = 0; airAttackMove = -1; catchEnemyId = -1; queuedNext = false
        player.flash()
        Sfx.playSound(46)   // ELECSM
        if pHP <= 0 {
            pHP = 0; pz = 0; pstate = .dead
            Sfx.play(character == "FAN" ? "DIE2P" : "DIE1P"); onStatus?("dead")
            GameLog.log("DEAD cause=spark dmg=\(scaled) raw=6 lives=\(lives) pos=(\(Int(px)),\(my)) stage=\(stage)")
        } else {
            pstate = .shock(0, hitRight ? -1 : 1)
            GameLog.log("SPARK dmg=\(scaled) raw=6 hp=\(pHP) god=\(godTimer) pos=(\(Int(px)),\(my)) stage=\(stage)", key: "spark")
        }
    }

    private func rebuildItems() {
        rebuildSaws()
        rebuildRocks()
        rebuildSnowPunches()   // v4.161: MAP006 Snow_Punch stacks + SnowBomb floor walls
        for it in items { it.node?.removeFromParent() }
        items = []; eventItems = []
        for m in armedMines { m.node.removeFromParent() }; armedMines = []   // v4.228
        for a in arrowSigns { for n in a.nodes { n.removeFromParent() } }   // v4.143: arrow signs are stage-scoped, like items
        arrowSigns = []
        guard inStage else { return }
        var cardSeen = false
        for sp in Library.spawns(stage) where Self.itemAnim[sp.cls] != nil || (sp.cls == "KeyDisk" && keyDiskQuest(atX: CGFloat(sp.x), y: CGFloat(sp.y)) != nil) {
            if sp.cls == "TelephoneCard" { if cardSeen { continue }; cardSeen = true; if stage == "MAP004", map004CardStage != 1 { continue } }   // event copies of the same card sit on top of it; v4.195: Control3 releases it only after x > 1240, pickup clears the flag
            if sp.cls == "ItemBonus", stage == "MAP006" { continue }   // v4.197: Stage6Control5 hidden spot (1098,1453) — the ev copies are its 1P/2P branches, not stage-start items
            if sp.cls == "SpecialKey", stage == "MAP004" { continue }   // MAP004's key sits under a BigRock at the same spot and is granted by breakRock, not picked up
            if sp.cls == "SpecialKey", stage == "MAP002", map002KidStage != 1 { continue }   // v4.194: the kid's key exists only after the Event1 dialog and until picked (exe DS:0x7b00/0x7b01 chain, Event2 collapsed)
            if sp.cls == "KeyOldman", map001OldStage != 0 { continue }   // v4.196: the jail key exists only while DS:0x7ace == 1 (createObjects1 file 0x533A8)
            if sp.cls == "SpecialKey", stage == "MAP001", map001OldStage != 2 { continue }   // v4.196: the old man's SpecialKey exists only after the rescue dialog and until picked (exe DS:0x7ad2/0x7ad3 chain, file 0x534B5)
            if sp.cls == "KeyDisk", stage == "MAP002", sp.x == 1965, sp.y == 854 { continue }   // v4.156: disk 59 is held by ControlKey1Stage2's KeyPlace (1965,860), released after the ambush — not a stage-start item
            if sp.cls == "KeyDisk", let q = keyDiskQuest(atX: CGFloat(sp.x), y: CGFloat(sp.y)), pickedKeyDisks.contains(q.id) || (q.id == 62 && map003EventStage < 2) || (q.id == 63 && map003EventStage < 4) { continue }   // v4.188: createObjects3 flag chain gates disk 62/63 spawns   // v4.168: picked disks do not respawn (exe spawn gate cleared)
            // v4.228: one-time stage items (flag-gated in DOS) do not respawn on re-entry;
            // consumable farming by re-entry is gone (random enemy drops remain the refill).
            // KeyDisk/SpecialKey/KeyOldman/TelephoneCard keep their own gates above and are
            // not recorded here, so progression items stay obtainable exactly as before.
            let itemKey = "\(stage):\(sp.cls):\(sp.x),\(sp.y)"
            let oneTime = !["KeyDisk", "SpecialKey", "KeyOldman", "TelephoneCard"].contains(sp.cls)
            if oneTime && pickedItems.contains(itemKey) { continue }
            // v4.228: MAP007 placed mines (n=0, x15) are ARMED hazards (dmg 12, |dx|<20,
            // |dy|<10, z +-6, hurt the player too), not pickups — stepArmedMines.
            if sp.cls == "ItemMine1", (sp.n ?? 1) == 0 {
                let mn = ActorNode(set: "ITEM17"); mn.show(193)
                let mx = CGFloat(sp.x), my = sceneY(CGFloat(sp.y))
                mn.position = CGPoint(x: mx, y: my); mn.zPosition = 2000 - my; addChild(mn)
                armedMines.append((mx, my, mn)); continue
            }
            // v4.228: ev:true items are dropped by their event controls, not placed at stage
            // start (MAP001 Energy/Drink set, MAP002 JumpShoes/Energy3/Mine, MAP006
            // Energy1/Drink set). Approximation: held in eventItems and dropped when the
            // player first comes within 300x220 (stepEventItems), once per entry, and
            // one-time across entries via pickedItems once taken.
            if sp.ev == true {
                eventItems.append((sp.cls, CGFloat(sp.x), sceneY(CGFloat(sp.y)), max(1, sp.n ?? 1), oneTime ? itemKey : ""))
                continue
            }
            let q = sp.cls == "KeyDisk" ? keyDiskQuest(atX: CGFloat(sp.x), y: CGFloat(sp.y)) : nil   // v4.143: KeyDisk frames are ITEM17 (565/578), set by disk id
            let n = ActorNode(set: "ITEM17")
            n.show(sp.cls == "SpecialKey" ? specialKeyAnim.base : (q?.base ?? Self.itemAnim[sp.cls]!.base))
            let x = CGFloat(sp.x), y = sceneY(CGFloat(sp.y))
            n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y
            addChild(n)
            // v4.226: _spawns.json carries no n for ItemRocketPunch (its ctor
            // count is args[1] in docs/analysis/spawns.json): MAP001 (171,744)
            // x2, MAP002 (1514,1135) x1, MAP006 (1127,1728) x2, MAP007
            // (1406,1042) x3 + (1618,856) x1. Other timed items already have n.
            let rocketN = ["MAP001:171,744": 2, "MAP002:1514,1135": 1, "MAP006:1127,1728": 2, "MAP007:1406,1042": 3, "MAP007:1618,856": 1]["\(stage):\(sp.x),\(sp.y)"]
            items.append((sp.cls, x, y, n, sp.cls == "ItemRocketPunch" ? (rocketN ?? sp.n ?? 1) : (sp.n ?? 1), oneTime ? itemKey : ""))
        }
    }

    /// v4.228: drop held ev:true items on first proximity (see rebuildItems).
    private func stepEventItems() {
        for i in eventItems.indices.reversed() {
            let e = eventItems[i]
            guard abs(e.x - px) < 300, abs(e.y - py) < 220 else { continue }
            dropItem(e.cls, n: e.n, x: e.x, y: e.y, key: e.key)
            GameLog.log("EVENTITEM drop \(e.cls) pos=(\(Int(e.x)),\(Int(sceneY(e.y)))) stage=\(stage)")
            eventItems.remove(at: i)
        }
    }
    /// v4.228: armed placed mines — trigger on player or enemy overlap, dmg 12 both,
    /// z within +-6 (player pz / enemy lift). One-shot per stage entry.
    private func stepArmedMines() {
        for i in armedMines.indices.reversed() {
            let m = armedMines[i]
            m.node.show(193 + (itemTick / 3) % 4)
            if itemTick % 45 == 0, abs(px - m.x) < 220 { sfxAt(16, x: m.x, throttle: 12) }   // v4.230 (A6)
            let playerOn = !playerDead && abs(px - m.x) < 20 && abs(py - m.y) < 10 && pz < 6
            let enemyOn = enemies.contains { !$0.dead && abs($0.x - m.x) < 20 && abs($0.y - m.y) < 10 && $0.lift < 6 }
            guard playerOn || enemyOn else { continue }
            _ = blast(x: m.x, y: m.y, kind: 1, z: 0)
            if playerOn, invuln == 0, godTimer == 0 { hurtPlayer(12, fromX: m.x) }
            Sfx.play("EXPLODE")
            GameLog.log("ARMEDMINE boom pos=(\(Int(m.x)),\(Int(sceneY(m.y)))) player=\(playerOn) stage=\(stage)")
            m.node.removeFromParent(); armedMines.remove(at: i)
        }
    }
    private func stepItems() {
        stepEventItems(); stepArmedMines()   // v4.228
        itemTick += 1
        for it in items {
            let a: (base: Int, n: Int)?
            if it.cls == "SpecialKey" { a = specialKeyAnim }
            else if it.cls == "KeyDisk" { a = keyDiskQuest(atX: it.x, y: sceneY(it.y)).map { ($0.base, $0.n) } }   // v4.149: items store scene-y, the quest table is map-y — sceneY is its own inverse (mapH - y); v4.143/144 passed it.y straight, so the lookup never matched and the disk never animated
            else { a = Self.itemAnim[it.cls] }
            if let a = a { it.node?.show(a.base + itemTick / 3 % a.n) }
        }
        guard !playerDead else { return }
        for i in items.indices.reversed() {
            let it = items[i]
            guard abs(it.x - px) < 22, abs(it.y - py) < 14 else { continue }
            let n = max(1, it.n)
            if let pct = Self.energyPct[it.cls] { pHP = min(maxHP, pHP + maxHP * pct / 100); Sfx.playSound(88) }   // v4.230 (A6): PWLGATH
            // v4.226: timed consumables add inventory count (spawn n) and
            // select themselves (v4.206 pickup-select); activation is the
            // item button (see activateTimedItem). JumpShoes additionally
            // starts its pickup timer at once: 400 ticks, or 1000 when
            // re-picked while already active (audit).
            else if it.cls == "ItemPowerGlove1" { powerGloves = min(99, powerGloves + n); selectedItem = 4 }
            else if it.cls == "ItemSpeedGlove1" { speedGloves = min(99, speedGloves + n); selectedItem = 5 }
            else if it.cls == "ItemRoller1" { rollers = min(99, rollers + n); selectedItem = 6 }
            else if it.cls == "ItemJumpShoes" { jumpShoes = min(99, jumpShoes + n); jumpShoesTimer = jumpShoesTimer > 0 ? Self.timedItemTicks : 400; selectedItem = 7 }
            else if it.cls == "ItemRocketPunch" { rockets = min(99, rockets + n); selectedItem = 2 }   // v4.206: pickup selects it (Android InventoryManager active item)
            else if it.cls == "ItemBonus" { lives = min(99, lives + 1); if stage == "MAP006", it.x == 1098, !map006BonusDone { map006BonusDone = true; autoSave() } }   // v4.197: flagPtr DS:0x7bac cleared
            else if it.cls == "ItemDrinkHot" { heatPending += 80 }   // random-drop variant: ctor value +0x50 (sign opposite to the -0x50 Drink)
            else if it.cls == "ItemDrink" { heatPending -= 80 }   // drains 1/tick via the pending mechanism   // all stage Drinks are -80 (ctor value) on the fatigue gauge +0x9a
            else if it.cls == "ItemGod" { godTimer = Self.godTicks }
            else if it.cls == "ItemTimeWatch1" { freezeTimer = 1000 }
            else if it.cls == "ItemBomb" { bombs = min(99, bombs + n); selectedItem = 0 }
            else if it.cls == "ItemMine1" { mines = min(99, mines + n); selectedItem = 1 }
            else if it.cls == "TelephoneCard" { cards += 1; selectedItem = 3; if stage == "MAP004" { map004CardStage = 2; autoSave() } }   // v4.195: flagPtr DS:0x7b4e cleared, card never respawns
            else if it.cls == "KeyOldman" { map001OldStage = 1; autoSave(); onStatus?("Got the jail key") }   // v4.196: exe pickup clears DS:0x7ace (file 0x7B66A) and adds item type 0x3a; the A_UseKey use is collapsed into the cutscene-zone trigger
            else if it.cls == "SpecialKey" { grantSpecialKey(); onStatus?("SpecialKey \(specialKey)"); if stage == "MAP002", it.x == 1566 { map002KidStage = 2; autoSave() }; if stage == "MAP001", it.x == 870 { map001OldStage = 3; autoSave() } }   // v4.194: kid key picked (exe flagPtr DS:0x7b01 cleared); v4.196: old man's key picked (flagPtr DS:0x7ad3 cleared)
            else if it.cls == "KeyDisk", let q = keyDiskQuest(atX: it.x, y: sceneY(it.y)) { onKeyDiskPickup(q) }   // v4.149: scene-y -> map-y (see above); v4.143/144 passed it.y straight, so onKeyDiskPickup never ran — no arrow, no elevator. v4.143: arrow sign + elevator starts moving
            GameLog.log("ITEM pickup \(it.cls) x\(n) pos=(\(Int(it.x)),\(Int(it.y))) stage=\(stage) hp=\(pHP)/\(maxHP) lives=\(lives) keys=\(specialKey) cards=\(cards) bombs=\(bombs) mines=\(mines) rockets=\(rockets) power=\(powerGloves) speed=\(speedGloves) roller=\(rollers) shoes=\(jumpShoes)")
            if !it.key.isEmpty { pickedItems.insert(it.key); autoSave() }   // v4.228: one-time stage item, persisted
            Sfx.play("PICKITEM")   // exe: every item pickup -> PICKITEM (0x27); ItemBonus process has no sound call
            it.node?.removeFromParent(); items.remove(at: i)
        }
    }

    /// v4.143: KeyDisk pickup (exe KeyDisk::process, file 0x7AE40) — the arrow sign appears at the exe centre and the
    /// quest elevator starts moving. The arrow is four ITEM17 triangle sprites (177 down, 178 right, 179 up, 180 left)
    /// around the centre, bobbing with the ArrowMove table (EffectArrowSign::show, file 0x58F20). The port has no key-use
    /// action (A_UseKey), so the arrow stays for the stage session and the elevator starts on pickup; in the exe the
    /// elevator appears only when the key is used (KeyProcess, file 0xC4B60, also raises the floor cells) and the arrow
    /// dies then (its flagPtr byte is cleared).
    /// v4.144: arrow/elevator are optional — disk 61 has neither, disks 62/63 have an arrow but no elevator.
    private func onKeyDiskPickup(_ q: KeyDiskQuest) {
        pickedKeyDisks.insert(q.id)   // v4.168: persist (autoSave at the end of this function)
        if let ax = q.ax, let ay = q.ay {
            var nodes: [SKSpriteNode] = []
            for idx in [177, 178, 179, 180] {
                guard let (tex, size) = Library.partTexture(set: "ITEM17", index: idx) else { continue }
                let n = SKSpriteNode(texture: tex, size: size); n.anchorPoint = CGPoint(x: 0, y: 1)
                n.zPosition = 2000 - ay; addChild(n); nodes.append(n)
            }
            arrowSigns.append(ArrowSign(cx: ax, cy: ay, nodes: nodes, t: 0))
        }
        if let ex = q.ex, let ey = q.ey, let i = elevs.firstIndex(where: { $0.x == Int(ex) && $0.y == Int(ey) }) { elevs[i].active = true }
        if q.id == 59 {
            // v4.154: KeyProcess disk 59 (file 0xC4D32) also builds two ControlTrans1 (ctor file 0x81100)
            // at (1082,1022)/(1073,1006), timer preset to 14975. ControlTrans1::process (file 0x81160) is
            // a delayed enemy spawner: at timer 14975 it drops an EffectItemPang warning (ITEM17 556 + t/4)
            // at the spawn point, then counts up and at timer 15001 (26 ticks later) creates the Trans1
            // (ctor file 0x46AA0) with patrol x 900..1100, speed bytes 3/1 (+0x60/+0x64 = 128/64),
            // EnemyInfo index 0 and variant byte 0 (HP 40, gems 2 — not the port table's HP 90 / gems 3,
            // which are the variant-1 values). The port has no A_UseKey, so — like the elevator above —
            // the pair is armed on pickup instead of on key-use. Their self-respawn chain (each Trans1
            // with EnemyInfo index 0 builds its own ControlTrans1 with timer = variant, added to the
            // ControlList on death/despawn, e.g. file 0x47D4C) is ported in v4.170 (respawnTimers),
            // as is the 900..1100 player-y patrol band (+0xab/+0xaf).
            for (sx, sy) in [(1082, 1022), (1073, 1006)] as [(CGFloat, CGFloat)] {
                pending.append((26, "Trans1", sx, sceneY(sy), [128, 64], 40, 2, 0, 900, 1100, true))   // v4.170: patrol band 900..1100, EnemyInfo 0 -> respawn chain
                let n = ActorNode(set: "ITEM17"); n.show(556)
                n.position = CGPoint(x: sx, y: sceneY(sy)); n.zPosition = 2000 - sceneY(sy)
                addChild(n); pangs.append((n, 0))
            }
            GameLog.log("KEYDISK59 ControlTrans1 armed pos=(1082,1022),(1073,1006) spawnIn=26 hp=40 gem=2")
        }
        let arrow = q.ax != nil && q.ay != nil ? "(\(Int(q.ax!)),\(Int(q.ay!)))" : "none"
        let elev = q.ex != nil && q.ey != nil ? "(\(Int(q.ex!)),\(Int(q.ey!)))" : "none"
        GameLog.log("KEYDISK pickup id=\(q.id) pos=(\(Int(q.x)),\(Int(q.y))) stage=\(stage) arrow=\(arrow) elevator=\(elev)")
        autoSave()   // v4.168: picked disk + its elevator survive CONTINUE (DOS Stage*SAVE spawn/arrow bytes)
    }
    private func stepArrowSigns() {
        guard !arrowSigns.isEmpty else { return }
        for i in arrowSigns.indices {
            arrowSigns[i].t += 1
            let f = CGFloat(Self.arrowMove[(arrowSigns[i].t / 2) % Self.arrowMove.count])
            let cx = arrowSigns[i].cx, cy = arrowSigns[i].cy
            let pos: [CGPoint] = [
                CGPoint(x: cx - 4, y: cy - f - 12),
                CGPoint(x: cx - 12 - f, y: cy - 4),
                CGPoint(x: cx - 4, y: cy + f + 6),
                CGPoint(x: cx + 7 + f, y: cy - 4),
            ]
            for (k, n) in arrowSigns[i].nodes.enumerated() where k < pos.count {
                n.position = CGPoint(x: pos[k].x, y: sceneY(pos[k].y))
            }
        }
    }

    // ---- v4.177: Speaker dialog/cutscene (ControlSpeaker_ST7 + Speaker_OPEN/KEY/PASSWD) ----
    // Exe chain, decoded from the ctors/processes (file = symbols.json addr + 0x36600):
    // DS:0x7bc9 = 1 means auxiliary power OFF (Power_Switch, created only then, clears it to 0
    // when all three Stage2Switches latch — file 0x137EB0; that half is v4.178). While power is
    // off, stepping on a panel's PlayButton (40x16 floor button, isIn file 0x133BB0) makes
    // ControlSpeaker_ST7 (process file 0x134AE0) lock the player (PauseFlag DS:0x7a88), pan the
    // view at 2 px/tick to the ctor camera target (state 8), open the eye (state 2, Motion_Eye_Open,
    // >73 ticks) and hold state 4 while the Speaker object runs its TALK7X dialog; the final page
    // sets pending state 5 (eye close, control restored). Speaker_OPEN (ctor file 0x136040, process
    // file 0x136330) state 2 dialog 0..226, then state 3 pans the view to (1363,951) and waits
    // >100 ticks, state 4 pans back to (1000,951) and waits >70, state 5 dialog 228..496, and the
    // final page activates the KeyPlace (disk 64) and clears DS:0x7bc5. Speaker_KEY (ctor file
    // 0x1353C0, process file 0x1354D0) dialog 500..616, final page activates its KeyPlace (disk 65)
    // and clears DS:0x7bd3. Speaker_PASSWD (ctor file 0x1358E0, process file 0x135990) dialog
    // 620..768 teaches the password 424.892, then state 4 repeats page 746..768 on later triggers.
    // Panel ctor args: OPEN eye (1158,1007) type 1, view (1000,951), PlayButton (1264,1080);
    // KEY eye (952,122) type 3, view (870,80), PlayButton (936,760); PASSWD eye (671,180) type 2,
    // view (553,136), PlayButton (752,824). The v4.149 comment called the PlayButtons "KeyButton";
    // KeyButton is the password keypad button (ControlKeyScreen ctor file 0x1342D0).
    private struct SpeakerPanel { let name: String; let eyeX: CGFloat; let eyeY: CGFloat; let type: Int
        let viewX: CGFloat; let viewY: CGFloat; let btnX: CGFloat; let btnY: CGFloat; let disk: Int }
    private static let speakerPanels: [SpeakerPanel] = [
        SpeakerPanel(name: "OPEN", eyeX: 1158, eyeY: 1007, type: 1, viewX: 1000, viewY: 951, btnX: 1264, btnY: 1080, disk: 64),
        SpeakerPanel(name: "KEY", eyeX: 952, eyeY: 122, type: 3, viewX: 870, viewY: 80, btnX: 936, btnY: 760, disk: 65),
        SpeakerPanel(name: "PASSWD", eyeX: 671, eyeY: 180, type: 2, viewX: 553, viewY: 136, btnX: 752, btnY: 824, disk: 0),
    ]

    /// Per-tick MAP007 speaker work: eye drawing, KeyPlace timers, PlayButton triggers.
    /// The trigger keeps the v4.149 proximity fallback (within 100 px of the KeyPlace/button)
    /// alongside the exe PlayButton rect, so disks 64/65 stay obtainable even if the exact
    /// button rect is hard to hit with touch controls; the dialog itself is the exe flow and
    /// its completion is what releases the disk. If TALK7X is missing from the packs the
    /// v4.149 proximity release runs instead, so the disks can never soft-lock.
    private func stepSpeakers() {
        guard stage == "MAP007" else { return }
        speakerTick += 1
        updateSpeakerEyes()
        stepKeypad(); stepPowerSwitches(); updateBridgeKeys()
        for q in (Self.keyDiskQuests["MAP007"] ?? []) {
            if speakerDone.contains(q.id) || pickedKeyDisks.contains(q.id) { continue }
            if let t = speakerTimers[q.id] {
                speakerTimers[q.id] = t - 1
                if t - 1 <= 0 { speakerTimers[q.id] = nil; speakerDone.insert(q.id); spawnSpeakerDisk(q) }
            }
        }
        guard speakerPhase == 0, !dialogActive, !locked, !playerDead, jumpT < 0, fallT < 0 else { return }
        let my = sceneY(py)
        for panel in Self.speakerPanels {
            // v4.225: disk 64 must never be lost. The OPEN dialog used to be
            // chosen by the LIVE power state, so turning auxiliary power on
            // before the first OPEN trigger ran the bridge dialog instead and
            // disk 64 was never released (and bridgeDone then silenced the
            // panel for good). Now: while disk 64 is unpicked, OPEN always
            // runs the disk-release dialog (see stepSpeakerCutscene); the
            // bridge dialog waits until the disk is picked, and a finished
            // bridge does not silence OPEN while the disk is still missing.
            if panel.name == "OPEN", speakerBridgeDone, pickedKeyDisks.contains(64) { continue }   // v4.178: state 13 dormant once the bridge is built (v4.225: and disk 64 taken)
            if panel.disk > 0 {
                if pickedKeyDisks.contains(panel.disk) {
                    // Only OPEN still has work after its disk: the bridge,
                    // once power is on and the bridge is not built yet.
                    if !(panel.name == "OPEN" && speakerPowerOn && !speakerBridgeDone) { continue }
                } else if speakerDialogDone.contains(panel.name) {
                    continue   // disk dialog already ran this visit (release pending/done); bridge waits for the pickup
                }
            }
            let onButton = px >= panel.btnX && px < panel.btnX + 40 && my >= panel.btnY && my < panel.btnY + 16
            let near = abs(px - panel.btnX) < 100 && abs(my - panel.btnY) < 100
            guard onButton || near else { continue }
            if Library.frameSet("TALK7X") == nil {
                if panel.disk > 0 { startSpeakerRelease(panel.disk) }   // fallback: v4.149 proximity release
                speakerDialogDone.insert(panel.name)
                GameLog.log("SPEAKER \(panel.name) dialog skipped (TALK7X missing) stage=MAP007")
                return
            }
            speakerPanel = panel.name; speakerPhase = 1; speakerT = 0
            camOverride = camBase
            GameLog.log("SPEAKER \(panel.name) trigger pos=(\(Int(px)),\(Int(my))) onButton=\(onButton) stage=MAP007")
            return
        }
    }

    /// Start the exe KeyPlace 60-tick release (KeyPlace::process file 0xC4FC0: sound 0x33 at
    /// timer 1, disk spawns at timer 60; the holder frame 473+counter is not drawn).
    private func startSpeakerRelease(_ disk: Int) {
        guard !speakerDone.contains(disk), !pickedKeyDisks.contains(disk), speakerTimers[disk] == nil else { return }
        speakerTimers[disk] = 60
        Sfx.playSound(51)   // playSound(0x33) = KEYCOVER
        GameLog.log("SPEAKER keyplace start id=\(disk) stage=MAP007")
    }

    /// Camera-pan phases of the cutscene; returns true while it owns the tick.
    private func stepSpeakerCutscene() -> Bool {
        invuln = max(invuln, 2)   // exe PauseFlag + event movement: the player cannot be hit mid-cutscene
        speakerTick += 1
        updateSpeakerEyes()
        func centre(_ viewX: CGFloat, _ viewY: CGFloat) -> CGPoint {
            CGPoint(x: viewX + 160, y: sceneY(viewY + 100))   // v4.221: exact DOS view centre, no clamp (bubble composition)
        }
        switch speakerPhase {
        case 1:   // ControlSpeaker state 8 pan (2 px/tick) + state 2 eye-open (>73 ticks)
            guard let panel = Self.speakerPanels.first(where: { $0.name == speakerPanel }) else { speakerPhase = 0; camOverride = nil; return false }
            if panCamera(to: centre(panel.viewX, panel.viewY), speedX: 2, speedY: 2) {
                speakerT += 1
                if speakerT > 73 {
                    speakerPhase = 0; speakerT = 0
                    // v4.225: OPEN3 (bridge) only after disk 64 is taken; before that OPEN runs the disk dialog even with power on.
                    let key = panel.name == "OPEN" && speakerPowerOn && pickedKeyDisks.contains(64) ? "MAP007_OPEN3" : panel.name == "PASSWD" && speakerPasswdRepeat ? "MAP007_PASSWD2" : "MAP007_\(panel.name)"
                    startDialog(key, force: true)
                    GameLog.log("SPEAKER \(panel.name) dialog \(key) stage=MAP007")
                    if !dialogActive { finishSpeakerDialog(key) }   // dialog set vanished: never soft-lock
                }
            }
        case 3:   // Speaker_OPEN state 3: pan to the cliff view (1363,951), wait >100
            if panCamera(to: centre(1363, 951), speedX: 2, speedY: 2) {
                speakerT += 1
                if speakerT > 100 { speakerPhase = 4; speakerT = 0 }
            }
        case 4:   // Speaker_OPEN state 4: pan back to (1000,951), wait >70, then state 5 dialog
            if panCamera(to: centre(1000, 951), speedX: 2, speedY: 2) {
                speakerT += 1
                if speakerT > 70 {
                    speakerPhase = 0; speakerT = 0
                    startDialog("MAP007_OPEN2", force: true)
                    GameLog.log("SPEAKER OPEN dialog MAP007_OPEN2 stage=MAP007")
                    if !dialogActive { finishSpeakerDialog("MAP007_OPEN2") }
                }
            }
        case 7:   // Speaker_OPEN state 9: pan to (1363,951), then floor change + state 10 key spawns
            if panCamera(to: centre(1363, 951), speedX: 2, speedY: 2) { speakerPhase = 8; speakerT = 0 }
        case 8:   // state 10: Piano_WAY keys at counters 0/40/75/105/130/150, until counter > 300
            speakerT += 1
            bridgeKeysShown = [0, 40, 75, 105, 130, 150].filter { speakerT > $0 }.count
            updateBridgeKeys()
            if speakerT > 300 { speakerPhase = 9; speakerT = 0 }
        case 9:   // state 11: pan back to (1000,951), wait >70, then state 12 dialog
            if panCamera(to: centre(1000, 951), speedX: 2, speedY: 2) {
                speakerT += 1
                if speakerT > 70 {
                    speakerPhase = 0; speakerT = 0
                    startDialog("MAP007_OPEN4", force: true)
                    GameLog.log("SPEAKER OPEN dialog MAP007_OPEN4 stage=MAP007")
                    if !dialogActive { finishSpeakerDialog("MAP007_OPEN4") }
                }
            }
        default:
            speakerPhase = 0; camOverride = nil; return false
        }
        refreshPlayer()
        return true
    }

    /// Dialog completion effects (exe final-page handlers).
    private func finishSpeakerDialog(_ key: String) {
        switch key {
        case "MAP007_OPEN":   // -> cliff pan (states 3/4), camera stays overridden
            speakerPhase = 3; speakerT = 0; speakerPanel = "OPEN"; return
            GameLog.log("SPEAKER OPEN cliff pan stage=MAP007")
        case "MAP007_OPEN2":  // KeyPlace +0x1d = 1, DS:0x7bc5 = 0 (file 0x137043)
            speakerDialogDone.insert("OPEN"); camOverride = nil; startSpeakerRelease(64)
        case "MAP007_KEY":    // KeyPlace +0x1d = 1, DS:0x7bd3 = 0 (file 0x1357C3)
            speakerDialogDone.insert("KEY"); camOverride = nil; startSpeakerRelease(65)
        case "MAP007_PASSWD": // -> repeat state (DS:0x7bcf is never cleared; see reset note)
            speakerPasswdRepeat = true; camOverride = nil
            GameLog.log("SPEAKER PASSWD password taught stage=MAP007")
        case "MAP007_OPEN3":  // -> bridge sequence (states 9-11), camera stays overridden
            speakerPhase = 7; speakerT = 0; speakerPanel = "OPEN"; return
        case "MAP007_OPEN4":  // bridge done: DS:0x7bc5 = 0, DS:0x7bc6 = 0 (file 0x137B18)
            speakerBridgeDone = true; bridgeKeysShown = 6; camOverride = nil; autoSave()
            GameLog.log("SPEAKER OPEN bridge done stage=MAP007")
        default:              // MAP007_PASSWD2 reminder
            camOverride = nil
        }
        speakerClosePanel = speakerPanel; speakerCloseT = 0   // v4.285: state 5 eye-close (visual only; control already restored)
        speakerPanel = ""
    }

    /// ControlSpeaker_ST7::show (file 0x135270): BACKST7 plate frame 31 + eye frame
    /// (type bases 13/19/25) drawn twice at type offsets, mouth frame 35 while the
    /// talking flag +0x57 is set. v4.285: the eye frame follows the exe Motion_Eye
    /// tables (DS:0x5C68/0x5CCC/0x5CF4, int32 in obj2) instead of the old 20-tick
    /// alternation, which also froze during dialogs because speakerTick did not
    /// advance there (the face looked static while talking):
    /// - state 2 eye-open (pan phase): frame = base + Motion_Eye_Open[t/3],
    ///   t = 0..73 (process file 0x10E673; table 3,4,5,4,4,3,2,3,4,5,5,4,3,2,3,4,5,5,4,3,2,1,0)
    /// - state 3 talking / state 4 waiting: blink Motion_Eye[t/3] for t < 30
    ///   (1,2,3,4,5,4,3,2,1,0), then base; random restart 1/120 per tick
    ///   (files 0x10E6B2 / 0x10E708). Mouth only in state 3, visible when
    ///   (counter/5) % 2 == 1 (show file 0x10ED11).
    /// - state 5 eye-close: frame = base + Motion_Eye_Close[t/3], t = 0..28
    ///   (1,2,3,4,5,5,4,3,3,3; file 0x10E755), then idle.
    /// - state 7 idle: same blink as state 4, random restart 1/100 (file 0x10E94E).
    /// - state 1/6/8 closed: frame = base + 3 (not used by the port flow; the
    ///   state-6 random extra sprite 32/33 is not reproduced).
    /// Only the three Speaker panels are drawn; the seven decorative standalone
    /// eye controls in createObjects7 are not.
    private static let motionEyeOpen = [3, 4, 5, 4, 4, 3, 2, 3, 4, 5, 5, 4, 3, 2, 3, 4, 5, 5, 4, 3, 2, 1, 0]
    private static let motionEye = [1, 2, 3, 4, 5, 4, 3, 2, 1, 0]
    private static let motionEyeClose = [1, 2, 3, 4, 5, 5, 4, 3, 3, 3]
    private func updateSpeakerEyes() {
        guard stage == "MAP007" else { return }
        speakerFaceTick += 1
        if speakerEyeNodes.isEmpty {
            for panel in Self.speakerPanels {
                let plate2: (CGFloat, CGFloat) = panel.type == 1 ? (60, 9) : panel.type == 2 ? (59, 17) : (60, 3)
                let eye2: (CGFloat, CGFloat) = panel.type == 1 ? (45, 0) : panel.type == 2 ? (44, 8) : (45, -6)
                let mouth: (CGFloat, CGFloat) = panel.type == 1 ? (37, 62) : panel.type == 2 ? (29, 63) : (43, 57)
                for (dx, dy) in [(15, 9), (0, 0), plate2, eye2, mouth] as [(CGFloat, CGFloat)] {
                    let n = ActorNode(set: "BACKST7")
                    n.position = CGPoint(x: panel.eyeX + dx, y: sceneY(panel.eyeY + dy))
                    n.zPosition = 2000 - sceneY(panel.eyeY)
                    addChild(n); speakerEyeNodes.append(n)
                }
            }
        }
        if speakerCloseT >= 0 {
            speakerCloseT += 1
            if speakerCloseT > 28 { speakerCloseT = -1; speakerClosePanel = "" }
        }
        for (i, panel) in Self.speakerPanels.enumerated() {
            let base = [13, 19, 25][panel.type - 1]
            let active = speakerPanel == panel.name && (speakerPhase != 0 || dialogActive)
            let talking = active && dialogActive
            var offset: Int
            if active && speakerPhase == 1 {
                offset = Self.motionEyeOpen[min(speakerT / 3, Self.motionEyeOpen.count - 1)]
                speakerBlinkT[i] = 0
            } else if !active && speakerClosePanel == panel.name && speakerCloseT >= 0 {
                offset = Self.motionEyeClose[min(speakerCloseT / 3, Self.motionEyeClose.count - 1)]
                speakerBlinkT[i] = 0
            } else {
                // states 3/4/7 blink: Motion_Eye for 30 ticks, then open, random restart
                let t = speakerBlinkT[i]
                offset = t < 30 ? Self.motionEye[t / 3] : 0
                if t >= 30 && Int.random(in: 0..<(active ? 120 : 100), using: &rng) == 0 {
                    speakerBlinkT[i] = 0
                } else {
                    speakerBlinkT[i] = t + 1
                }
            }
            let nodes = Array(speakerEyeNodes[(i * 5)..<(i * 5 + 5)])
            nodes[0].show(31); nodes[1].show(base + offset); nodes[2].show(31); nodes[3].show(base + offset)
            nodes[4].show(35)
            nodes[4].isHidden = !(talking && (speakerFaceTick / 5) % 2 == 1)
        }
    }

    // ---- v4.178: password keypad + power switches + Piano_WAY bridge ----
    // ControlKeyScreen (ctor file 0x1342D0) builds 14 KeyButtons (ctor file 0x133C90,
    // process file 0x133CE0): physical floor buttons at map x 1272..1392, y 728..792,
    // pressed by standing on them (state 1 for one tick, sound 0x4c), released by stepping
    // off. Values 0-9, 10, 11 (dot), 12, plus ENTER. Process (file 0x1346C0) appends the
    // value while entry count < 10; ENTER runs checkPass (file 0x134970): exactly the
    // 7 symbols DS:0x5c60 = [4,2,4,11,8,9,2] ("424.892", taught by Speaker_PASSWD).
    // Success: sound 0x23 twice, Elevator3 (424,968) lo 446 hi 582 frame 57 created,
    // DS:0x7bd5 = 0, state 2. Failure: state 1, entry cleared after >200 ticks.
    // Show (file 0x134820): BACKST7 panel frame 12, entered symbols frame 43+value,
    // cursor frame 56, fail frames 38/39, success frames 40/41.
    private struct KeypadButton { let value: Int; let x: CGFloat; let y: CGFloat; let w: CGFloat; let h: CGFloat }
    private static let keypadButtons: [KeypadButton] = [
        KeypadButton(value: 0, x: 1272, y: 776, w: 56, h: 16), KeypadButton(value: 1, x: 1272, y: 760, w: 24, h: 16),
        KeypadButton(value: 2, x: 1304, y: 760, w: 24, h: 16), KeypadButton(value: 3, x: 1336, y: 760, w: 24, h: 16),
        KeypadButton(value: 4, x: 1280, y: 744, w: 16, h: 16), KeypadButton(value: 5, x: 1304, y: 744, w: 24, h: 16),
        KeypadButton(value: 6, x: 1336, y: 744, w: 24, h: 16), KeypadButton(value: 7, x: 1280, y: 728, w: 24, h: 16),
        KeypadButton(value: 8, x: 1312, y: 728, w: 16, h: 16), KeypadButton(value: 9, x: 1336, y: 728, w: 16, h: 16),
        KeypadButton(value: 10, x: 1360, y: 728, w: 24, h: 16), KeypadButton(value: 11, x: 1336, y: 776, w: 24, h: 16),
        KeypadButton(value: 12, x: 1368, y: 744, w: 16, h: 16), KeypadButton(value: -1, x: 1368, y: 760, w: 24, h: 32),
    ]
    private static let keypadPassword = [4, 2, 4, 11, 8, 9, 2]   // DS:0x5c60

    private func stepKeypad() {
        let my = sceneY(py)
        updateKeypadDisplay()   // v4.285: always drawn at the exe world position
        if keypadState == 1 {
            keypadT += 1
            if keypadT > 200 { keypadState = 0; keypadEntry = []; keypadT = 0 }
            return
        }
        guard keypadState == 0, !playerDead, jumpT < 0, fallT < 0 else { return }
        var now: Set<Int> = []
        for (i, b) in Self.keypadButtons.enumerated() where px >= b.x && px < b.x + b.w && my >= b.y && my < b.y + b.h {
            now.insert(i)
            guard !keypadPressed.contains(i) else { continue }   // KeyButton state 1 = the press tick only
            Sfx.playSound(76)   // KeyButton::process playSoundStereo(0x4c) = KEYBOARD
            if b.value < 0 { checkKeypad() }
            else if keypadEntry.count < 10 {
                keypadEntry.append(b.value)
                GameLog.log("KEYPAD entry=\(keypadEntry) stage=MAP007")
            }
        }
        keypadPressed = now
    }

    private func checkKeypad() {
        if keypadEntry == Self.keypadPassword {
            keypadState = 2; speakerPasswordSolved = true
            Sfx.playSound(35)   // exe playSound(0x23) twice = ITEMSELC
            for i in elevs.indices where elevs[i].x == 424 && elevs[i].y == 968 { elevs[i].active = true }
            autoSave()
            GameLog.log("KEYPAD success elevator424 active stage=MAP007")
        } else {
            keypadState = 1; keypadT = 0
            GameLog.log("KEYPAD fail entry=\(keypadEntry) stage=MAP007")
        }
    }

    /// v4.285: password display at the exe world position (ControlKeyScreen::show
    /// file 0x10E220; the port previously pinned it to the camera top-left).
    /// Panel frame 12 at (1269,225), blink frame 36 at (1273,170) when
    /// (counter/8) % 2 == 1, frame 37 at (1273,184), entered symbols frame
    /// 43+value at (1327+6i,184), cursor frame 56 at (1327+6*count,184) when
    /// (counter/4) % 2 == 1, fail frames 38/39 and success frames 40/41 at
    /// (1273,200)/(1273,212) when (counter/16) % 2 == 1. Drawn always in
    /// MAP007 like the exe object (the panel sits on the wall above the floor
    /// buttons; video shows it there). Node order: panel, blink, frame37,
    /// 10 symbol/cursor slots, status upper, status lower.
    private func updateKeypadDisplay() {
        if keypadNodes.isEmpty {
            var spots: [(CGFloat, CGFloat)] = [(1269, 225), (1273, 170), (1273, 184)]
            for i in 0..<10 { spots.append((1327 + CGFloat(i * 6), 184)) }
            spots.append((1273, 200)); spots.append((1273, 212))
            for (x, y) in spots {
                let n = ActorNode(set: "BACKST7")
                n.position = CGPoint(x: x, y: sceneY(y))
                n.zPosition = 2000 - sceneY(225)
                addChild(n); keypadNodes.append(n)
            }
        }
        for n in keypadNodes { n.isHidden = false }
        keypadNodes[0].show(12)
        keypadNodes[1].show(36)
        keypadNodes[1].isHidden = (speakerTick / 8) % 2 == 0
        keypadNodes[2].show(37)
        for i in 0..<10 {
            let n = keypadNodes[3 + i]
            if i < keypadEntry.count { n.show(43 + keypadEntry[i]) }
            else if i == keypadEntry.count && keypadState == 0 && (speakerTick / 4) % 2 == 1 { n.show(56) }
            else { n.isHidden = true }
        }
        let blink = (speakerTick / 16) % 2 == 1
        if keypadState == 1 && blink { keypadNodes[13].show(38); keypadNodes[14].show(39) }
        else if keypadState == 2 && blink { keypadNodes[13].show(40); keypadNodes[14].show(41) }
        else { keypadNodes[13].isHidden = true; keypadNodes[14].isHidden = true }
    }

    /// Power_Switch (ctor file 0x137DF0) builds three Stage2Switches (ctor file 0xB7390)
    /// at (128,944)/(168,944)/(208,944), height 590, BACKST7 frame 64; stepping on one
    /// (x-4..x+20, y 944..959) latches it (process file 0xB7420, sound 0x35 = BUTTON).
    /// All three latched: Power_Switch::process (file 0x137EB0) plays sound 0x23 twice,
    /// clears DS:0x7bc9 (auxiliary power ON) and deletes itself. Speaker_OPEN then runs
    /// its bridge dialog on the next panel trigger.
    private func stepPowerSwitches() {
        if powerSwitchNodes.isEmpty {
            for x in [128, 168, 208] {
                let n = ActorNode(set: "BACKST7")
                n.position = CGPoint(x: CGFloat(x), y: sceneY(944))
                n.zPosition = 2000 - sceneY(944)
                addChild(n); powerSwitchNodes.append(n)
            }
        }
        let my = sceneY(py)
        for i in 0..<3 {
            powerSwitchNodes[i].show(64)
            powerSwitchNodes[i].isHidden = powerSwitches[i]   // Stage2Switch::show draws only while unpressed
            guard !powerSwitches[i], !playerDead, jumpT < 0, fallT < 0 else { continue }
            let x = CGFloat([128, 168, 208][i])
            if px >= x - 4 && px < x + 20 && my >= 944 && my < 960 {
                powerSwitches[i] = true
                Sfx.playSound(53)   // playSound(0x35) = BUTTON
                GameLog.log("POWERSWITCH latch \(i) count=\(powerSwitches.filter { $0 }.count) stage=MAP007")
                if powerSwitches.allSatisfy({ $0 }) && !speakerPowerOn {
                    speakerPowerOn = true
                    Sfx.playSound(35)   // exe playSound(0x23) twice
                    autoSave()
                    GameLog.log("POWERSWITCH auxiliary power ON stage=MAP007")
                }
            }
        }
    }

    /// Piano_WAY bridge keys (ctor file 0x137F20): six floor keys x 1488..1568 step 16,
    /// y 1088, BACKST7 frame 68 (69 while stepped on, piano sound). The floor height
    /// change itself is in applyOverrides.
    private func updateBridgeKeys() {
        if bridgeNodes.isEmpty {
            for i in 0..<6 {
                let n = ActorNode(set: "BACKST7")
                n.position = CGPoint(x: CGFloat(1488 + i * 16), y: sceneY(1088))
                n.zPosition = 2000 - sceneY(1088)
                addChild(n); bridgeNodes.append(n)
            }
        }
        let my = sceneY(py)
        for i in 0..<6 {
            bridgeNodes[i].isHidden = i >= bridgeKeysShown
            let on = px >= CGFloat(1488 + i * 16) && px < CGFloat(1504 + i * 16) && my >= 1088 && my < 1144 && jumpT < 0
            bridgeNodes[i].show(on ? 69 : 68)
        }
    }

    /// v4.149: spawn a speaker-released disk as a normal KeyDisk item (same node shape as rebuildItems builds).
    private func spawnSpeakerDisk(_ q: KeyDiskQuest) {
        let n = ActorNode(set: "ITEM17")
        n.show(q.base)
        let x = q.x, y = sceneY(q.y)
        n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y
        addChild(n)
        items.append(("KeyDisk", x, y, n, q.n, ""))
        GameLog.log("SPEAKER disk released id=\(q.id) pos=(\(Int(q.x)),\(Int(q.y))) stage=MAP007")
    }

    /// v4.192: ControlCaveStage4 (ctor file 0xEFE70, process file 0xEFE80), created by
    /// createObjects4 (call file 0xEB0E6) only when DS:0x7aac == 3 — StartPoint 3, the
    /// return from Boss 3 (ControlEndBoss3 -> MAP004 start point 3). Counter +0x04:
    /// every 10 ticks EffectQuake(1) (call file 0xEFEAD); EffectPang pairs at counters
    /// 0/5/10/20/30 with x 760/780, 738/770, 778/778, 730/780, 728/770 (the other
    /// EffectPang args are z 1000, 604, 7 and type 1/2/3 — the port pang is 2D, drawn
    /// at the gate row y 887); playSound(0x11) every tick; after counter > 90 each
    /// player's pending energy delta (+0x3a) drops by current HP (+0x36) / 3 and the
    /// control deletes. Port: sound throttled to the quake ticks, HP/3 applied at once
    /// (never lethal: HP - HP/3), no input lock (the exe control does not lock either).
    private func stepCaveCollapse() {
        guard caveCollapseT >= 0 else { return }
        let t = caveCollapseT
        if t % 10 == 0 { startQuake(1); Sfx.playSound(0x11) }
        let pangsAt: [Int: [CGFloat]] = [0: [760, 780], 5: [738, 770], 10: [778, 778], 20: [730, 780], 30: [728, 770]]
        if let xs = pangsAt[t] { for x in xs { spawnPang(x: x, y: sceneY(887)) } }
        if t > 90 {
            caveCollapseT = -1
            if !playerDead { let dmg = pHP / 3; pHP -= dmg; GameLog.log("CAVE collapse end MAP004 hpDmg=\(dmg) pHP=\(pHP)") }
            return
        }
        caveCollapseT += 1
    }

    // NextStage codes (table at ds 0x32b0): 2 Stage0, 3 Stage1, 4 Stage2, 6 Stage3, 7 Stage4, 10 Stage6, 12 Stage7 (others are boss / event / warp screens not in the port)
    private static let codeToMap = [2: "MAP000", 3: "MAP001", 4: "MAP002", 5: "MAPBOSS1", 6: "MAP003", 7: "MAP004", 8: "MAPBOSS3", 9: "MAPBOSS2", 13: "MAPBOSS4", 15: "MAPOCK", 10: "MAP006", 12: "MAP007", 11: "MAP003EV"]   // v4.186: code 11 = loadStage3Event (loader table DS:0x32B4, file 0x1538B4)
    private static let gateTable = Library.load([String: [GateJSON]].self, "Data/_gates.json") ?? [:]
    private var arrivedFromCode = 0
    /// v4.222: DOS StartPoint (DS:0x7aac) for the next stage entry —
    /// selects the initViewPlayerStage* spawn/view branch. Writers in
    /// the exe: initNewGame 0 (file 0x6D58A), StageGate gate[+0x44]
    /// (file 0x5F383), playWarp 2 for every destination (files
    /// 0x6F29B..0x6F302), playLoadScreen1P 2 (file 0x699E1, CONTINUE),
    /// boss ends 0/3/0/1 (playBoss1Stage file 0xA62B5,
    /// ControlEndBoss3 file 0xDDA3F, playBoss2Stage file 0xE3CDD,
    /// playBoss4Stage file 0x121971), playStage3Event 3 (file
    /// 0xF3A81), playStageSpecial_Event 3 (file 0x13D3BC).
    private var arrivedStartPoint = 0
    private var warpStartPoint = 0   // v4.222: 2 from the telephone booth, 0 from the Megatron pad
    private var dosViewCentre: CGPoint?   // v4.222: DOS initial view centre, held until the player nears an edge
    private var gateGrace = 0
    private var carry = false

    private var caveT = 0
    private var caveWait = -1   // v4.192: CaveGate state 5 (process file 0x5FC50): after the 60-count the gate quakes (EffectQuake(1), call file 0x5FE9F) and the stage change waits for the counter to pass 40
    private var caveCollapseT = -1   // v4.192: ControlCaveStage4 counter (process file 0xEFE80), armed on MAP004 entry from Boss 3
    // ---- v4.285: face gate (StageGate) eye/mouth animation ----
    // StageGate::show (file 0x393B0) draws, per gate: pupil sprite (lip-9) at
    // (x-5+dx1[dir], z+dy1[dir]) and (x+50+dx2[dir], z+dy2[dir]) with the look
    // tables DS:0x3240/0x3248/0x3250/0x3258, eyelid frames frame+6 at (x,z) and
    // frame at (x+52,z), upper lip sprite at (x-3,z+12) and lower lip at
    // (x-3,z+37). Here z is the ctor height arg, used directly as the draw row
    // (the face sits on the wall above the gate row in the stage art; video
    // shows the pink face door with blinking eyelids, moving pupils and lips
    // that part as the player walks in). Process (file 0x38A00) anim states:
    // 0 idle (frame=base; DS:0x3230[(counter>>6)&15] != 0 -> state 1;
    // counter & 0x3FF == 0 -> state 2 and dir = (dir+1) & 7), 1 blink
    // (frame = base + t/2 for t 0..10, then counter += 63), 2 look
    // (frame = base+3 for 80 ticks), 3 locked type-0 (frame = base+2).
    // Mouth: states 2/3/5 of the walk-in grow +0x36 (0..16) / +0x3A (0..24)
    // every other tick and the lips are drawn clipped to those heights; the
    // port has no walk-in, so proximity grows the same counters and the lip
    // sprites part instead of clipping (documented deviation).
    // Per-stage ctor args (createObjects*): set / frame base / lip sprite.
    private struct GateFace { let x: CGFloat; let y: CGFloat; let z: CGFloat }
    private static let gateFaceTable: [String: (set: String, base: Int, lip: Int, gates: [GateFace])] = [
        "MAP000": ("BACKST1", 12, 68, [GateFace(x: 3014, y: 928, z: 692)]),
        "MAP001": ("BACKST1", 12, 68, [GateFace(x: 30, y: 1104, z: 1038), GateFace(x: 62, y: 720, z: 357)]),
        "MAP002": ("BACKST2", 2593, 55, [GateFace(x: 102, y: 1344, z: 1284), GateFace(x: 726, y: 904, z: 193)]),
        "MAP003": ("BACKST3", 0, 9, [GateFace(x: 70, y: 1072, z: 790), GateFace(x: 1094, y: 904, z: 358), GateFace(x: 2398, y: 864, z: 414)]),
        "MAP004": ("BACKST4", 0, 51, [GateFace(x: 54, y: 2336, z: 2037)]),
        "MAP006": ("BACKST6", 61, 79, [GateFace(x: 1606, y: 1712, z: 1649)]),
        "MAP007": ("BACKST7", 0, 9, [GateFace(x: 998, y: 1096, z: 1009), GateFace(x: 446, y: 1160, z: 1099)]),
    ]
    private var gateFaceNodes: [ActorNode] = []   // 6 per gate: pupilL, pupilR, lidL, lidR, lipU, lipL
    private var gateFaceAnim: [(counter: Int, state: Int, t: Int, dir: Int, open: Int)] = []
    private func gateFaceLocked(_ g: GateFace) -> Bool {
        if stage == "MAP000" { return map000Ev3Stage != 2 }
        if stage == "MAP003" && g.x == 1094 { return !boss3Done }
        if stage == "MAP003" && g.x == 2398 { return !pickedKeyDisks.contains(63) }
        return false
    }
    private func updateGateFaces() {
        guard let spec = Self.gateFaceTable[stage] else { return }
        if gateFaceNodes.isEmpty {
            for g in spec.gates {
                for _ in 0..<6 {
                    let n = ActorNode(set: spec.set)
                    n.zPosition = 2000 - sceneY(g.z)
                    addChild(n); gateFaceNodes.append(n)
                }
                gateFaceAnim.append((counter: 1, state: 0, t: 0, dir: 0, open: 0))
            }
        }
        let dx1: [CGFloat] = [0, -8, 0, 10, -8, -5, -2, 11]
        let dx2: [CGFloat] = [0, -10, 0, 7, 7, -3, 2, -11]
        let dy1: [CGFloat] = [0, -5, -10, -6, -4, -11, 2, -7]
        let dy2: [CGFloat] = [0, -5, -10, -7, -4, 2, 1, -7]
        let blinkTable = [0, 1, 1, 1, 0, 0, 1, 0, 1, 0, 1, 1, 0, 1, 1, 0]   // DS:0x3230
        for (i, g) in spec.gates.enumerated() {
            var a = gateFaceAnim[i]
            let locked = gateFaceLocked(g)
            var frame = spec.base
            if locked {
                frame = spec.base + 2
            } else {
                switch a.state {
                case 1:
                    frame = spec.base + a.t / 2
                    a.t += 1
                    if a.t > 10 { a.state = 0; a.counter += 63 }
                case 2:
                    frame = spec.base + 3
                    a.t += 1
                    if a.t > 80 { a.state = 0 }
                default:
                    frame = spec.base
                    if blinkTable[(a.counter >> 6) & 15] != 0 { a.state = 1; a.t = 0 }
                    if a.counter & 0x3FF == 0 { a.state = 2; a.t = 0; a.dir = (a.dir + 1) & 7; frame = spec.base + 3 }
                    a.counter += 1
                }
            }
            let near = !locked && abs(px - (g.x + 26)) < 44 && abs(sceneY(py) - g.y) < 34 && jumpT < 0 && fallT < 0
            if near { a.open = min(24, a.open + 1) } else { a.open = max(0, a.open - 1) }
            gateFaceAnim[i] = a
            let nodes = Array(gateFaceNodes[(i * 6)..<(i * 6 + 6)])
            nodes[0].showSprite(spec.lip - 9)
            nodes[0].position = CGPoint(x: g.x - 5 + dx1[a.dir], y: sceneY(g.z + dy1[a.dir]))
            nodes[1].showSprite(spec.lip - 9)
            nodes[1].position = CGPoint(x: g.x + 50 + dx2[a.dir], y: sceneY(g.z + dy2[a.dir]))
            nodes[2].show(frame + 6); nodes[2].position = CGPoint(x: g.x, y: sceneY(g.z)); nodes[2].zPosition = 2001 - sceneY(g.z)
            nodes[3].show(frame); nodes[3].position = CGPoint(x: g.x + 52, y: sceneY(g.z)); nodes[3].zPosition = 2001 - sceneY(g.z)
            nodes[4].showSprite(spec.lip)
            nodes[4].position = CGPoint(x: g.x - 3, y: sceneY(g.z + 12) + CGFloat(a.open) * 2 / 3)
            nodes[4].zPosition = 2002 - sceneY(g.z)
            nodes[5].showSprite(spec.lip + 1)
            nodes[5].position = CGPoint(x: g.x - 3, y: sceneY(g.z + 37) - CGFloat(a.open))
            nodes[5].zPosition = 2002 - sceneY(g.z)
        }
    }

    private func stepGates() {
        updateGateFaces()   // v4.285: face animation runs even during gate grace
        if gateGrace > 0 { gateGrace -= 1; return }
        if stage == "MAP004" {   // CaveGate (ctor file 0x5FBF0, process file 0x5FC50, IsInArea file 0x600B0): stand in x (744,784), map y (887,896); state 2 counts +0x26 every other tick to > 60, state 4 locks the player, state 5 counts down to 1 -> EffectQuake(1) (call file 0x5FE9F) + dust + sound 0x42, then counter > 40 -> NextStage 8 (Boss 3). Leaving the area early (state 3) counts +0x26 down and quakes (EffectQuake(1), call file 0x6000E) + sound 0x42 when it passes 0.
            if caveWait >= 0 {
                caveWait += 1
                if caveWait > 40 { caveWait = -1; arrivedFromCode = 7; arrivedStartPoint = 0; carry = true; stage = "MAPBOSS3"; onStageChange?("MAPBOSS3"); GameLog.log("GATE cave MAP004 -> MAPBOSS3 nextCode=8 fromCode=7"); return }
            } else if px > 744, px < 784, sceneY(py) > 880, sceneY(py) < 900, jumpT < 0 {
                caveT += 1
                if caveT > 60 { caveT = 0; caveWait = 0; startQuake(1); Sfx.playSound(0x42, stage: stage); GameLog.log("GATE cave quake state5 MAP004") }
            } else {
                if caveT >= 10 { startQuake(1); Sfx.playSound(0x42, stage: stage); GameLog.log("GATE cave abort quake state3 caveT=\(caveT) MAP004") }   // v4.192: exe quakes after the state-3 countdown; port quakes on exit (caveT >= 10 avoids boundary flicker)
                caveT = 0
            }
        }
        if stage == "MAP006", specialKey == 5, doorT == 0, spclT == 0, jumpT < 0, abs(px - 303) < 40, abs(sceneY(py) - 1550) < 30 {
            specialKey = 0; doorT = 1; spclReturn = CGPoint(x: px, y: py); onStatus?("SpecialKey used"); GameLog.log("DOOR keys used stage=MAP006 keys=0 pos=(303,1550)")   // v4.228: exactly 5 keys, all consumed (ControlSpecialOpenDoor 0xF9E50)
        }
        if stage == "MAP006", warpT == 0, doorT == 0, spclT == 0, levelUpT == 0, jumpT < 0, fallT < 0, px > 590, px < 635, let f = floorMap {
            let my = Int(mapH - py)
            if my > 1145, my < 1165, f.z(Int(px), my) == 1311 { warpTarget = "MAPBOSS4"; warpTargetCode = 10; warpStartPoint = 0; warpT = 1; onStatus?("WARP -> Boss 4"); GameLog.log("WARP start stage=MAP006 pad x=590..635 y=1145..1165 floor=1311 -> MAPBOSS4") }
        }
        if stage == "MAP003", pickedKeyDisks.contains(62), jumpT < 0, abs(px - 1088) < 24, abs(sceneY(py) - 1000) < 20 {
            arrivedFromCode = 6; arrivedStartPoint = 0; carry = true; GameLog.log("GATE event door MAP003 -> MAP003EV code=11 disk=62")
            stage = "MAP003EV"; onStageChange?("MAP003EV"); return
        }   // v4.186: exe door opens by using KeyDisk 62 (ItemSelectScreen::process2 file 0xAE5B0, type 0x3e -> door state 1, file 0xAEDF5) after the DS:0x7b2f cutscene chain creates it (createObjects3 file 0x56753); port pickup==use (v4.143) and the cutscene chain is v4.188, so picked disk 62 + door proximity is the entry for now
        guard let gates = Self.gateTable[stage] else { return }
        for g in gates where abs(CGFloat(g.x) - px) < 20 && abs(sceneY(CGFloat(g.y)) - py) < 14 {
            // v4.225: conditional/locked gates. _gates.json merges the type
            // 0/1/6 ctor variants into one code list, so taking codes.first
            // always picked the stage code and Boss1/Boss2 were unreachable
            // (and Stage4/Boss3 skippable). The exe picks ONE variant in
            // createObjects2/3 from the pending-flag bytes:
            // - MAP002 (726,904) codes [6,5] (createObjects2 file 0x54190):
            //   StartPoint==1 -> type6 code6 (MAP003); else DS:0x7b19==1
            //   (Boss1 pending) -> code5 (Boss1); else code6. Boss1's end
            //   clears 0x7b19 (boss1Done, set in finishBoss).
            // - MAP003 centre (1094,904) codes [12,9] (createObjects3 file
            //   0x55A60): DS:0x7b2a==1 (Boss3 pending) -> type0 LOCKED gate
            //   code12; else DS:0x7b2b==1 (Boss2 pending) -> code9 (Boss2);
            //   else StartPoint==4 -> type6 / else code12 (MAP007). 0x7b2a
            //   is cleared by Boss3's end (file 0xDDA39), 0x7b2b by Boss2's
            //   completion (file 0xE97F5) — boss3Done/boss2Done.
            // - MAP000 exit (3014,928) code3 locked until Event3 is done
            //   (DS:0x7ae0; port map000Ev3Stage == 2).
            // - MAP003 east (2398,864) code7 locked until KeyDisk 63 is
            //   picked (DS:0x7b33, cleared by disk 63).
            // A locked gate does not transition (the DOS type0 gate also
            // blocks the passage with floor cells; the port has no gate
            // art/blocking here, so no-transition + status + log).
            var codeOverride: Int? = nil
            var lockReason: String? = nil
            if stage == "MAP002", g.x == 726, g.y == 904 {
                codeOverride = (arrivedStartPoint == 1 || boss1Done) ? 6 : 5
            } else if stage == "MAP003", g.x == 1094, g.y == 904 {
                if !boss3Done { lockReason = "Boss3 pending (DS:0x7b2a)" }
                else { codeOverride = boss2Done ? 12 : 9 }
            } else if stage == "MAP000", g.x == 3014, g.y == 928, map000Ev3Stage != 2 {
                lockReason = "Event3 pending (DS:0x7ae0)"
            } else if stage == "MAP003", g.x == 2398, g.y == 864, !pickedKeyDisks.contains(63) {
                lockReason = "KeyDisk 63 pending (DS:0x7b33)"
            }
            if let lockReason {
                onStatus?("gate locked"); gateGrace = 60
                GameLog.log("GATE locked stage=\(stage) gate=(\(g.x),\(g.y)) codes=\(g.codes) reason=\(lockReason)")
                return
            }
            guard let code = codeOverride ?? g.codes.first(where: { Self.codeToMap[$0] != nil }), let target = Self.codeToMap[code],
                  let mine = Self.codeToMap.first(where: { $0.value == stage })?.key else {
                onStatus?("gate -> boss/event stage (not in port): codes \(g.codes)"); gateGrace = 120; GameLog.log("GATE unported stage=\(stage) gate=(\(g.x),\(g.y)) codes=\(g.codes)"); return
            }
            arrivedFromCode = mine; arrivedStartPoint = g.start; carry = true   // v4.222: gate[+0x44] StartPoint (was ignored; spawn was gate pos +/-40)
            GameLog.log("GATE stage=\(stage) gate=(\(g.x),\(g.y)) codes=\(g.codes) -> \(target) code=\(code)")
            stage = target                       // didSet rebuilds the stage and resets the player at the matching gate
            Sfx.playSound(42)   // v4.230 (A6): gate OPENMOUS
            onStageChange?(target)
            return
        }
    }

    // v4.186: MAP003EV glass-floor room (CtrRoom_St3 ctor file 0xF3B40, process file
    // 0xF3C30). Pattern table DS:0x55c4 (file 0x155BC4), 9x7 colours; tile origins
    // x = 32+64c (DS:0x5604), y = 140+40r (DS:0x5628); each nonzero tile is a 32x24
    // glass block raised to height 600 by changeGlassFloor (file 0xF5650) over pit
    // floor. Expected colour starts at 2 and cycles 2->3->1; landing (z was > 600
    // airborne, then grounded) on a different cell of the wrong colour breaks it
    // (height 1), landing on the expected colour plays sound 98 and sparkles the
    // neighbouring nonzero tiles. Goal rect x 286..336, map y 101..140 grounded
    // (process file 0xF52F6) fades and teleports the player to (1430,390), view
    // (1080,200), then Event3control1 starts (v4.187). Port: air->ground transition
    // is the landing trigger (heights OFF: pz > 0 airborne; ON: zAbs > 600);
    // broken tiles restore when the player next jumps (exe restores the current
    // tile while airborne — approximated to all broken tiles).
    private static let glassPattern: [[Int]] = [[0,0,2,3,3,3,1,0,0],[0,0,1,1,1,2,1,0,0],[0,3,0,0,0,0,0,3,0],[1,2,2,1,3,1,2,1,1],[3,1,3,3,2,1,3,2,3],[2,2,1,1,2,2,1,2,1],[2,3,2,3,1,3,1,3,2]]
    private var glassExpect = 2
    private var glassCell = (4, 6)
    private var glassBroken: Set<Int> = []
    private var glassAir = false
    private var glassDone = false
    private var glassSparkT = -1
    private var glassFadeT = -1
    private var glassSparkNodes: [ActorNode] = []
    private var evDoorNode: ActorNode?
    private var evPhase = 0   // v4.187: 0 glass, 1 dialog, 2 actors leave, 3 fight, 4 done
    private var evT = 0
    private var evActors: [(node: ActorNode, x: CGFloat, y: CGFloat, base: Int)] = []
    private var map003EventStage = 0   // v4.188: 0 Event3_1 pending, 1 Event3_2, 2 disk62/door, 3 Event3_3 (after MAP003EV), 4 disk63
    private var map003PendingEvent = 0
    private var map003Actors: [ActorNode] = []
    private var map003EventT = 0
    // v4.190: MAP002 electric-wall arena (ControlStage2Event3 ctor file 0xBB720 /
    // process file 0xBB8A0 + Control2Stage2 ctor file 0xB77E0 / process file
    // 0xB7B10). createObjects2 (file 0x54190) creates Event3 while DS:0x7b18 == 1
    // (Stage2SAVE+0x28, persisted; initNewGame sets it pending), else four plain
    // Diod at the wave spots. Event3's ctor seals 11 floor cells on the SW
    // diagonal to height 999 (changeBlockZHeight file 0x16E20); trigger rect
    // x 500..740, y 750..990 (ctor fields +0x23/+0x2b/+0x27/+0x2f) unseals them
    // to 803 (the arena floor height), freezes the player in the event stand/
    // walk handlers (DS:0x7fb0/b4 thunks to A_StandEvent/A_WalkEvent), walks
    // them to (628,958), pans the view to (510,340), creates Control2Stage2
    // (EnemyInfo indices 11..14) and plays the 2-page TALK2X dialog (frames
    // 175..184 at (132,133), 185..192 at (100,139): "뭐... 뭐야 이건?" /
    // "갇혀 버린 건가?"), then restores the normal handlers and sets
    // Control2Stage2 state 1. Control2Stage2's ctor builds six ElectricBar
    // posts (BACKST2 frames 2629+, showBackFrame file 0xBC3C0) on a hexagon
    // around (670,962) plus an ElectricBarShadow (BACKST2 sprites 193..198);
    // state 1 fires EffectElecWall arcs (BACKST2 sprites 219..267, life 8,
    // playSound 52 ELEFENCE) at counters 30/35/40/45/50/55, then state 2
    // pangs at 125 and spawns wave 1 (Disc1 x4) after 150; states 3/4/5 wait
    // for all four EnemyInfo bytes to clear, pang at counter 175 and spawn
    // waves 2 (Stander1 x4) / 3 (Trans1 x4) / 4 (Disc1+Stander1+Stander1+
    // Trans1) after 200; state 6 retracts the bars (ElectricBar state 4),
    // kills the shadow, and state 7 clears DS:0x7b18, arms four ControlDiod
    // respawn timers (14475..14485) at the wave spots and deletes itself.
    // Every tick the process also confines the player and the four wave
    // enemies to the hexagon (y bands 928/941/955/969/983/997 with x bounds
    // 597..743 / 580..762 / 570..775 / 580..762 / 597..743, ctor fields
    // +0x57..+0x93): outside = shock state 0x0f (sides, timer 17) or 0x45/
    // 0x46 (bottom/top, y-knockback 0x200), 2 HP pending damage, arc spark on
    // that segment; enemies get state 0x36 + knockback unless z > 870.
    private var arenaDone = false   // exe DS:0x7b18 inverted; persisted (SaveData.map002ArenaDone)
    private var arenaPhase = -1     // -1 inactive, 0 armed, 1 walk/pan, 2 dialog, 3 wall-on sparks, 4 waves, 5 retract
    private var arenaT = 0
    private var arenaWave = 0
    private var arenaWaveT = 0      // ticks since the current wave spawned (exe state counter +0xc)
    private var arenaPangAt = 125, arenaSpawnAt = 151
    private var arenaPangDone = false, arenaScheduled = true
    private var arenaBarNodes: [ActorNode] = []
    private var arenaShadowNodes: [ActorNode] = []
    private var arenaArcNodes: [(node: ActorNode, t: Int, base: Int)] = []
    private var arenaBarState = 1, arenaBarT = 0   // ElectricBar +0x1d / +0x10
    private static let arenaPosts: [(CGFloat, CGFloat)] = [(624, 929), (718, 929), (784, 955), (743, 996), (599, 996), (558, 955)]
    private static let arenaShadows: [(CGFloat, CGFloat, Int)] = [(626, 929, 193), (720, 929, 194), (786, 955, 195), (745, 996, 196), (601, 996, 197), (560, 955, 198)]
    private static let arenaArcs: [(CGFloat, CGFloat, Int)] = [(629, 929, 220), (723, 929, 228), (747, 996, 236), (604, 996, 244), (560, 996, 252), (563, 929, 260)]   // segment 1..6: top, right-upper, right-lower, bottom, left-lower, left-upper
    private static let arenaSpots: [(CGFloat, CGFloat)] = [(638, 938), (699, 938), (623, 977), (716, 977)]
    private static let arenaSealCells: [(Int, Int)] = [(549, 964), (556, 956), (567, 948), (572, 940), (578, 940), (586, 932), (593, 932), (603, 932), (610, 924), (617, 924), (625, 924)]
    /// Hexagon segment the point is outside of (1 top, 2/3 right, 4 bottom, 5/6 left), nil inside.
    private func arenaOutsideSeg(_ x: CGFloat, _ my: CGFloat) -> Int? {
        if my <= 928 { return 1 }
        if my >= 997 { return 4 }
        let bands: [(CGFloat, CGFloat, CGFloat)] = [(941, 597, 743), (955, 580, 762), (969, 570, 775), (983, 580, 762), (997, 597, 743)]
        for (i, b) in bands.enumerated() where my < b.0 {
            if x < b.1 { return i < 2 ? 6 : 5 }
            if x > b.2 { return i < 2 ? 2 : 3 }
            return nil
        }
        return nil
    }
    private func arenaClampInside(_ x: CGFloat, _ my: CGFloat) -> (CGFloat, CGFloat) {
        let cy = max(929, min(996, my))
        let bands: [(CGFloat, CGFloat, CGFloat)] = [(941, 597, 743), (955, 580, 762), (969, 570, 775), (983, 580, 762), (997, 597, 743)]
        for b in bands where cy < b.0 { return (max(b.1, min(b.2, x)), cy) }
        return (x, cy)
    }
    private func spawnArenaArc(_ seg: Int) {
        guard seg >= 1, seg <= 6, !arenaArcNodes.contains(where: { $0.base == Self.arenaArcs[seg - 1].2 }) else { return }
        let a = Self.arenaArcs[seg - 1]
        let n = ActorNode(set: "BACKST2"); n.showSprite(a.2 - 1)
        n.position = CGPoint(x: a.0, y: sceneY(a.1) + 36); n.zPosition = 3000
        addChild(n); arenaArcNodes.append((n, 0, a.2))
        Sfx.playSound(52)   // EffectElecWall ctor (file 0x577F0): playSound(0x34) = ELEFENCE
    }
    private func stepArenaBarsArcs() {
        if !arenaBarNodes.isEmpty {
            arenaBarT += 1
            let fr: Int
            switch arenaBarState {
            case 1: fr = 2630 + (arenaBarT / 4) % 11; if arenaBarT > 42 { arenaBarState = 2; arenaBarT = 0 }
            case 4: fr = 2641 - (arenaBarT / 4) % 12
            default: fr = 2640 + (arenaBarT / 4) % 13
            }
            for n in arenaBarNodes { n.show(fr) }
        }
        for i in arenaArcNodes.indices { arenaArcNodes[i].t += 1; arenaArcNodes[i].node.showSprite(arenaArcNodes[i].base - 1 + arenaArcNodes[i].t) }
        arenaArcNodes.removeAll { if $0.t > 7 { $0.node.removeFromParent(); return true }; return false }
    }
    private func arenaPang() {
        for s in Self.arenaSpots {
            let n = ActorNode(set: "ITEM17"); n.show(556)
            n.position = CGPoint(x: s.0, y: sceneY(s.1)); n.zPosition = 2000 - sceneY(s.1)
            addChild(n); pangs.append((n, 0))
        }
    }
    private func spawnArenaWave(_ w: Int) {
        // Ctor args (process file 0xB7B10): Disc1/Stander1 speeds are the first
        // two stack args, Trans1 gem value 2; HP from spawnHP as for stage spawns.
        let waves: [[(String, [Int]?, Int)]] = [
            [("Disc1", [40, 40], 0), ("Disc1", [35, 40], 0), ("Disc1", [60, 40], 0), ("Disc1", [45, 40], 0)],
            [("Stander1", [60, 40], 0), ("Stander1", [35, 40], 0), ("Stander1", [70, 40], 0), ("Stander1", [50, 40], 0)],
            [("Trans1", nil, 2), ("Trans1", nil, 2), ("Trans1", nil, 2), ("Trans1", nil, 2)],
            [("Disc1", [60, 40], 0), ("Stander1", [35, 40], 0), ("Stander1", [60, 40], 0), ("Trans1", nil, 2)],
        ]
        for (i, s) in Self.arenaSpots.enumerated() {
            let d = waves[w - 1][i]
            pending.append((1, d.0, s.0, sceneY(s.1), d.1, nil, d.2, 10, 0, 0, false))
        }
        arenaWave = w; arenaWaveT = 0; arenaPangAt = 175; arenaSpawnAt = 201; arenaPangDone = false; arenaScheduled = false
        camOverride = CGPoint(x: 670, y: sceneY(962))   // exe rewrites the view (510,340) at every wave spawn
        GameLog.log("ARENA wave=\(w) spawn stage=MAP002")
        onStatus?("Wave \(w)")
    }
    private func arenaConfine() {
        guard arenaPhase >= 3, arenaPhase < 5 else { return }
        let my = sceneY(py)
        if !playerDead, px > 470, px < 870, my > 860, my < 1070, let seg = arenaOutsideSeg(px, my) {
            let c = arenaClampInside(px, my); px = c.0; py = sceneY(c.1)
            if invuln == 0, godTimer == 0 {
                spawnArenaArc(seg)
                GameLog.log("ARENA wall hit seg=\(seg) pos=(\(Int(px)),\(Int(my))) stage=MAP002")
                hurtPlayer(2)   // exe: pending HP delta -2, shock state 0x0f/0x45/0x46
            }
        }
        for i in enemies.indices where enemies[i].tag == 10 && !enemies[i].dead {
            let ey = sceneY(enemies[i].y)
            guard enemies[i].eZ <= 870, let seg = arenaOutsideSeg(enemies[i].x, ey) else { continue }
            let c = arenaClampInside(enemies[i].x, ey)
            enemies[i].x = c.0; enemies[i].y = sceneY(c.1)
            enemies[i].stun = max(enemies[i].stun, 12)   // exe state 0x36 + knockback 0x200
            enemies[i].kbVX = enemies[i].x < 670 ? 0.6 : -0.6
            spawnArenaArc(seg)
        }
    }
    /// v4.226: cutscene auto-walk (A_WalkEvent) at DOS walk speed,
    /// axis-wise: vx 1.0, vy 0.75 CPU / 0.625 FAN, full speed per axis on
    /// diagonals (was a normalised 2.5 px/tick diagonal). Returns true on
    /// arrival (position snapped, Stand). Walk animation state is driven
    /// exactly like player Walk so refreshPlayer picks walk/up frames.
    @discardableResult
    private func autoWalk(to tx: CGFloat, _ ty: CGFloat) -> Bool {
        // v4.279: a cutscene auto-walk must never inherit the run-jump
        // landing End — stepPlayer (which decrements landingEndT) is
        // frozen out by the cutscene, so the landing pose stayed frozen
        // while autoWalk slid the player to the dialog spot (user:
        // run-jump across the MAP000 gap, frozen jump pose sliding to
        // the HQ dialog). Triggers also wait for landingEndT == 0.
        landingEndT = 0; jumpKind = 0; fallSlideVX = 0; fallWasRunJump = false
        let dx = tx - px, dy = ty - py
        if abs(dx) <= 1, abs(dy) <= walkVY {
            px = tx; py = ty; enterStand(); idleTick = 0; lastReleaseDirX = 0
            return true
        }
        moveState = .walk; runT = 0; idleTick = 0
        walkUp = abs(dx) <= 1 && dy > 0
        if abs(dx) > 1 { player.facingLeft = dx < 0 }
        px += max(-1, min(1, dx))
        py += max(-walkVY, min(walkVY, dy))
        walkTick += 1
        return false
    }
    private func arenaRearm(_ why: String) {
        for i in enemies.indices where enemies[i].tag == 10 { enemies[i].dead = true; enemies[i].dying = 0; enemies[i].node.removeFromParent() }
        pending.removeAll { $0.tag == 10 }
        for n in arenaBarNodes { n.removeFromParent() }; arenaBarNodes = []
        for n in arenaShadowNodes { n.removeFromParent() }; arenaShadowNodes = []
        for a in arenaArcNodes { a.node.removeFromParent() }; arenaArcNodes = []
        camOverride = nil; arenaPhase = 0; arenaWave = 0; applyOverrides()
        GameLog.log("ARENA rearm why=\(why) stage=MAP002")
    }
    /// Returns true while the cutscene phases (walk/pan/dialog) freeze the world.
    private func stepArena() -> Bool {
        guard stage == "MAP002", arenaPhase >= 0 else { return false }
        stepArenaBarsArcs()
        switch arenaPhase {
        case 0:
            let my = sceneY(py)
            guard !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0, px > 500, px < 740, my > 750, my < 990 else { return false }   // v4.279
            arenaPhase = 1; arenaT = 0; applyOverrides()   // unseal the SW cells (999 -> 803)
            GameLog.log("ARENA trigger pos=(\(Int(px)),\(Int(my))) stage=MAP002")
            return true
        case 1:
            invuln = max(invuln, 2)
            let arrived = autoWalk(to: 628, sceneY(958))   // v4.226: DOS walk speed
            let target = CGPoint(x: 670, y: sceneY(962))
            let cur = camOverride ?? camBase
            let cx = cur.x + max(-2, min(2, target.x - cur.x)), cy = cur.y + max(-2, min(2, target.y - cur.y))
            camOverride = CGPoint(x: cx, y: cy)
            if arrived, abs(cx - target.x) < 1, abs(cy - target.y) < 1 {
                player.facingLeft = false
                for p in Self.arenaPosts {
                    let n = ActorNode(set: "BACKST2"); n.show(2629)
                    n.position = CGPoint(x: p.0, y: sceneY(p.1)); n.zPosition = 2005 - sceneY(p.1)
                    addChild(n); arenaBarNodes.append(n)
                }
                for s in Self.arenaShadows {
                    let n = ActorNode(set: "BACKST2"); n.showSprite(s.2)
                    n.position = CGPoint(x: s.0, y: sceneY(s.1)); n.zPosition = 1500 - sceneY(s.1)
                    addChild(n); arenaShadowNodes.append(n)
                }
                arenaBarState = 1; arenaBarT = 0; arenaPhase = 2
                GameLog.log("ARENA bars up, dialog start stage=MAP002")
                startDialog("MAP002_ARENA", force: true)
            }
            return true
        case 2:
            invuln = max(invuln, 2)
            if dialogActive { stepDialog(); return true }
            arenaPhase = 3; arenaT = 0
            GameLog.log("ARENA dialog done, wall on stage=MAP002")
            return true
        case 3:
            arenaT += 1
            if arenaT >= 30, arenaT <= 55, (arenaT - 30) % 5 == 0 { spawnArenaArc((arenaT - 30) / 5 + 1) }
            arenaConfine()
            if arenaT > 90 {
                arenaPhase = 4; arenaWave = 0; arenaWaveT = 0; arenaPangAt = 125; arenaSpawnAt = 151; arenaPangDone = false; arenaScheduled = true
                GameLog.log("ARENA waves start stage=MAP002")
            }
            return false
        case 4:
            if playerDead { arenaRearm("player dead"); return false }
            arenaConfine()
            arenaWaveT += 1
            let alive = enemies.contains { $0.tag == 10 && !$0.dead } || pending.contains { $0.tag == 10 }
            if !alive {
                if arenaWave >= 4 {
                    arenaPhase = 5; arenaT = 0; arenaBarState = 4; arenaBarT = 0
                    for n in arenaShadowNodes { n.removeFromParent() }; arenaShadowNodes = []
                    GameLog.log("ARENA cleared, bars retract stage=MAP002")
                } else {
                    if !arenaScheduled, arenaWaveT > arenaPangAt { arenaPangAt = arenaWaveT; arenaSpawnAt = arenaWaveT + 26; arenaScheduled = true }
                    if arenaWaveT == arenaPangAt, !arenaPangDone { arenaPang(); arenaPangDone = true }
                    if arenaWaveT >= arenaSpawnAt { spawnArenaWave(arenaWave + 1) }
                }
            }
            return false
        default:   // 5: retract, then done (exe state 6/7: bars state 4, DS:0x7b18 = 0, ControlDiod armed)
            arenaT += 1
            if arenaT > 50 {
                for n in arenaBarNodes { n.removeFromParent() }; arenaBarNodes = []
                camOverride = nil; arenaPhase = -1; arenaDone = true
                // Exe arms ControlDiod counters 14475/14485/14495/14505 (spawn at
                // 15000); on later MAP002 entries createObjects2 spawns plain Diod.
                for (i, s) in Self.arenaSpots.enumerated() { pending.append((525 - 10 * i, "Diod", s.0, sceneY(s.1), nil, nil, 0, 0, 0, 0, false)) }
                GameLog.log("ARENA done, Diod spawns armed stage=MAP002")
                onStatus?("Arena clear")
                autoSave()
            }
            return false
        }
    }
    // v4.194: MAP002 ControlStage2Event1 (LittleKid dialog) + Event4
    // (ExpCondenser sinking platform) + Event5 (collapsing bridge).
    // createObjects2 (file 0x54190) always builds LittleKid(1570,1090,
    // visual row 1180) (ctor file 0xC8B50, call file 0x549C1) and sets its
    // state: 2 while DS:0x7aff == 1 (Stage2SAVE+0x0f, check file 0x549E5)
    // with ControlStage2Event1 created (call file 0x549FE); else 3 while
    // DS:0x7b00 == 1 (+0x10, file 0x54A1F); else 4 while DS:0x7b01 == 1
    // (+0x11, file 0x54A35) plus a SpecialKey(1566,1300) with flagPtr
    // DS:0x7b01 (call file 0x54A68); else the ctor default 4, no key.
    // Event1 ctor (file 0xBA280): trigger rect x 1430..1661, y 1284..1372
    // (+0x23/+0x2b/+0x27/+0x2f), view target (1360,1090) (+0x33/+0x37).
    // Process (file 0xBA2F0): 1 grounded player in rect -> event handlers,
    // DS:0x7a88 = 1; 2 auto-walk CPU to (1503,1340) (FAN (1474,1324));
    // 3 arrival + >5 ticks, facing cleared; 4 pan view 1 px/tick to
    // (1360,1090); 5 dialog pages (+0x22) 0..5, TALK2X (da3[48]/FNT2X
    // da4[52] via loadStage2 file 0xC9710, already in packs) frames
    // 0..8 / 10..18 "앙~앙~ 앙~앙~" (the kid crying), 20..27
    // "왜 우니 꼬마야?" (player; kid state -> 3 at page start, file
    // 0xBA8B7), 28..35 "우-아-앙-!", 40..45 "우, 이런!", 50..60
    // "우-아-아-앙 !!!" (show file 0xBAAA0: kid pages at (105,120),
    // player pages 2/4 at (165,145), typewriter counter/5, advance
    // Enter/attack, prompt sprites 612/613); 6 restore handlers, clear
    // DS:0x7aff (file 0xBAA80) and DS:0x7a88, delete. LittleKid process
    // (file 0xC8B90, jump table file 0xC8B80): state 2 frame (t/4)%15,
    // 3 frame 74+(t/4)%16, 4 frame 55+(t/4)%18, 5 frame 16+(t/4)%38 and
    // at t > 142 spawns the SpecialKey and goes to 4; show (file
    // 0xC8CE0) draws the KID2X event frame (da3[27]/da4[92] slot 15,
    // loadStage2 files 0xC989C/0xC9815, already in packs) at
    // (1570,1180) plus an ITEM17 shadow sprite 257/258 at (1560,1180).
    // State 5 is set by ControlStage2Event2 (process file 0xBB330,
    // clears DS:0x7b00 file 0xBB602), which only ItemSelectScreen::
    // process2 creates (call file 0xAED90) — the item-use handover is
    // not ported, so the port collapses the chain: dialog done -> key
    // available at (1566,1300), picked -> gone (map002KidStage 0/1/2).
    // Event4: createObjects2 creates it while DS:0x7b03 == 1
    // (Stage2SAVE+0x13, check file 0x54BF5, call file 0x54C11), else a
    // remnant ExpCondenser(1318,1296) + Backobj 177/178 (calls files
    // 0x54C4E/0x54C83/0x54CB8). Ctor (file 0xBC4B0) builds the intact
    // ExpCondenser(1319,1296, visual 1139, sprite base 38, item type
    // 0x20 = Bomb x5, flagPtr DS:0x7b03; HP 50, show file 0x5D4A0
    // sprites 40/41/42 at (1288,1139)/(1309,1138)/(1330,1138)), sets
    // platform height 407 (+0x1e) and calls changeHeight1(1) (file
    // 0xBC900: row 161 cols 161..168 -> 458) + changeHeight2 (file
    // 0xBCA60: 55 platform cells rows 161..165 -> 407; the baked
    // FLOOR2 has those cells as pit 1 and the middle strip as 427).
    // Process (file 0xBC550) waits for DS:0x7b03 to clear (condenser
    // explosion, which also leaves remnant sprites 38/39 at
    // (1284,1166)/(1321,1170) and drops the bombs), then
    // changeHeight1(0) (middle strip -> 427) + playSound(55) and sinks
    // the platform: height -= MY4[counter] (DS:0x5198 byte table,
    // file 0x155798) clamped at 1, changeHeight2 each tick, riders
    // carried down, a grounded rider falls once height < 250; counter
    // > 78 sets height 1 and deletes. Show (file 0xBC820): BACKST2
    // sprites 177/178 static at (1287,1160)/(1321,1162), platform
    // sprites 175/176/179/180/174 at (1252,1598-h)/(1282,1598-h)/
    // (1336,1597-h)/(1373,1596-h)/(1269,1540-h).
    // Event5: created unconditionally (call file 0x54CD7). Ctor (file
    // 0xBD1E0) raises a diagonal bridge band rows 138..142,
    // cols 130+r..140+r to height 580 (far-edge cell diagonal 580/572;
    // baked FLOOR2 has the band as pit 1 between 572 banks), frame
    // 2654. Process (file 0xBD330): 0 player x 1072..1092 with
    // z == 580 -> state 1, clear DS:0x7b06 (Stage2SAVE+0x16; no reader
    // found, and the ctor does not check it, so the bridge is restored
    // on every MAP002 entry); 1 playSound(56) at counter 5, frame
    // 2654+((t/4)&1), counter > 32 -> state 2 and the band collapses
    // to height 1 (far edge stays 572, changeHeight file 0xBD730),
    // grounded players fall (state 7); 2 frame 2655+t/2, counter > 9
    // deletes. Show (file 0xBD5F0): BACKST2 frame at (1092,849).
    private var map002KidStage = 0   // persisted: 0 dialog, 1 key available, 2 key picked
    private var kidPhase = -1        // -1 off, 0 armed, 1 walk, 2 wait, 3 pan, 4 dialog, 5 done (session)
    private var kidT = 0, kidState = 2, kidAnimT = 0
    private var kidNode: ActorNode?, kidShadow: ActorNode?
    private var map002PlatDone = false   // persisted: DS:0x7b03 clear (condenser exploded)
    private var platPhase = -1       // -1 off, 0 intact, 1 sinking, 2 done (remnant, no platform)
    private var platT = 0, platHeight = 407, platCondenserHP = 50
    private var platNodes: [(node: ActorNode, x: CGFloat, yConst: CGFloat)] = []   // yConst 0 = static visual row in x-pair below
    private var platStatic: [(node: ActorNode, x: CGFloat, y: CGFloat)] = []
    private var bridgePhase = -1     // -1 off, 0 up, 1 shaking, 2 collapsing anim, 3 collapsed (session)
    private var bridgeT = 0
    private var bridgeNode: ActorNode?
    private static let platCells: [(Int, [Int])] = [(161, [158, 159, 160, 170, 171, 172, 173]),
        (162, [158, 159, 160, 169, 170, 171, 172, 173]),
        (163, [158, 160, 161, 168, 169, 170, 171, 172, 173, 174]),
        (164, [159, 160, 161, 162, 163, 167, 168, 169, 170, 171, 172, 173, 174]),
        (165, [158, 160, 161, 162, 163, 164, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176])]
    private static let platSinkTable: [Int] = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0,
        0, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 2, 0, 2, 0, 3, 0, 3, 0, 4, 0, 4, 0, 5, 0, 5, 0, 6, 0, 7,
        7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 16, 16, 17, 17, 18, 18, 19, 19, 20, 20, 20, 20]

    /// Floor overrides for Event4/Event5 (see the block comment above).
    private func map002Overrides() -> [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] {
        guard stage == "MAP002" else { return [] }
        var out: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
        if bridgePhase >= 0 {
            for r in 0..<5 {
                let x0 = (130 + r) * 8, y0 = (138 + r) * 8
                if bridgePhase >= 2 { out.append((x0: x0 + 80, y0: y0, x1: x0 + 88, y1: y0 + 8, h: 572, mask: false)) }   // far edge first: overrides match in order
                out.append((x0: x0, y0: y0, x1: x0 + 88, y1: y0 + 8, h: bridgePhase >= 2 ? 1 : 580, mask: false))
            }
        }
        if platPhase == 0 || platPhase == 1 {
            out.append((x0: 1288, y0: 1288, x1: 1352, y1: 1296, h: platPhase == 0 ? 458 : 427, mask: false))
            for (row, cols) in Self.platCells { for c in cols {
                out.append((x0: c * 8, y0: row * 8, x1: c * 8 + 8, y1: row * 8 + 8, h: platHeight, mask: false))
            } }
        }
        return out
    }

    // MARK: v4.198 small leftovers sweep
    //
    // BadakControl (ctor file 0x13C940, process file 0x13C9A0, only caller
    // playBossOckStage call file 0x138F22) — ported v4.200. It drifts a
    // fixed-point point (init (204,180)<<8, counters init 15, range 0..34)
    // toward BossOckPTR (DS:0x8d34) at <=0.094 px/tick (XInc/YInc
    // DS:0x5d1c/0x5d38 = [-3..3], velocity table[counter/5]*8) and writes
    // BackX DS:0x5d7a = x%320+16, BackY DS:0x5d7e = y%200.
    // The layer it scrolls is NOT a PSP set: loadBossOckStage (file
    // 0x138770) loadPCX(48) (call file 0x1387D7) loads OCKBACK.PCX
    // (da1[48], 656x400, palette MAPOCK.PAL da1[5]) into the back-scroll
    // buffer DS:0x5d8e (loadPCX file 0x39F50). The tile renderer (setView,
    // file 0x140BB0, installed as setViewPTR by setScreenSize file
    // 0x3D140) copies tile-0 cells and masked-tile transparent pixels from
    // that buffer at (BackX,BackY) with stride 656, under the tile layer
    // (loadTile(42) = MAPOCK.PTL da5[42], loadMap(26) = MAPOCK.DAT da5[26]:
    // 31x25 tiles, interior all tile 0, masked border tiles 0x8001..0x8008).
    // initViewPlayerBossOck (file 0x5B4D0) sets view (64,16), back
    // (220,180); processBossOckViewBackXY (file 0x5BC90) locks only the
    // view, so BackX/BackY are BadakControl's alone on MAPOCK. The 320x200
    // window at (BackX,BackY) always fits the 656x400 image (BackX<=335,
    // BackY<=199) and the pattern is near-periodic at 320x200, so the
    // x%320 / y%200 wrap is near-seamless by design.
    // Port: Stages/MAPOCK.png turned out to be only the tile border frame
    // (496x400, 1788 opaque px of one colour, interior transparent), so
    // OCKBACK (tools/export_ockback.py, game2.pack) goes behind it as its
    // own node; the locked camera (v4.185) is unchanged. Screen pixel
    // (sx,sy) of the DOS view shows back (BackX+sx, BackY+sy) and map
    // (64+sx, 16+sy), so the node origin in map coords is (64-BackX,
    // 16-BackY). Deviation: SD texture also under the HD border (no HD
    // OCKBACK), and the port viewport's extra margin shows the layer
    // where DOS showed nothing (map x<64 / y<16).
    // v4.223: stage backdrop. DOS loads ST*BACK.PCX into the back-scroll
    // buffer and the tile renderer copies it under tile-0/masked pixels
    // (makeBackScroll1/2/3/6/7, files 0x6DEC0/0x6E150/0x6E3F0/0x6E540/
    // 0x6E670); the port stage PNG is only the tile layer, so its
    // transparent upper area showed black. The PCX is 656 wide and
    // exactly periodic at 320px in x (verified pixel-identical), so
    // two tiles at pitch 640 cover the widest viewport seam-free.
    // v4.230 (P2): per-stage DOS parallax. BackX/BackY are the DOS
    // back-buffer window origin: screen pixel (sx,sy) shows back
    // (BackX+sx, BackY+sy), so in camera space the 656-wide PCX node
    // (anchor top-left) sits at (-w/2-BackX, h/2+BackY), tiled at
    // pitch 640 in x (320-periodic art) and backdropH in y so tall
    // viewports never run off the layer. ViewX/ViewY are the DOS
    // view origin (map coords of the viewport's top-left).
    // Loader evidence for the art: loadPCX arg in each stage loader
    // (Boss1 28=BSWBACK1, Boss2/3/Special/Stage3Event 59=ST1BACK,
    // Boss4 72=STB4BACK; BSWBACK1 exported with BOSS1.PAL).
    private func buildBackdrop() {
        let name: String?
        switch stage {
        case "MAP000", "MAP001", "MAP003EV", "MAPBOSS2", "MAPBOSS3", "MAPSPCL": name = "ST1BACK"
        case "MAP002": name = "ST2BACK"
        case "MAP003": name = "ST3BACK"
        case "MAP004": name = "ST4BACK"
        case "MAP006": name = "ST6BACK"
        case "MAP007": name = "ST7BACK"
        case "MAPBOSS1": name = "BSWBACK1"
        case "MAPBOSS4": name = "STB4BACK"
        default: name = nil
        }
        guard let name, let d = Library.data("Stages/backdrop/\(name).png"), let ui = UIImage(data: d) else { return }
        let tex = SKTexture(image: ui); tex.filteringMode = .nearest
        backdropH = ui.size.height
        for dy in [CGFloat(-1), 0, 1] {
            for dx in [CGFloat(-640), 0, 640] {
                let n = SKSpriteNode(texture: tex)
                n.anchorPoint = CGPoint(x: 0, y: 1); n.size = CGSize(width: 656, height: backdropH)
                n.zPosition = -101; cam.addChild(n)
                n.userData = ["dx": dx, "dy": dy * backdropH]
                backdropNodes.append(n)
            }
        }
        updateBackdrop()
    }
    private func updateBackdrop() {
        guard !backdropNodes.isEmpty else { return }
        let viewX = Int(camBase.x - size.width / 2)
        let viewY = Int(mapH - camBase.y - size.height / 2)
        let backX: Int, backY: Int
        switch stage {
        case "MAP000":   // Stage0: /4, BackY min 70
            backX = (viewX / 4) % 320 + 16; backY = max(70, 98 - viewY / 12)
        case "MAP001", "MAP002":   // Stage1/2
            backX = (viewX / 4) % 320 + 16; backY = max(18, 98 - viewY / 12)
        case "MAP003":   // Stage3
            backX = (viewX / 2) % 320 + 16; backY = max(0, 16 + (viewY - 300) / 8)
        case "MAP004":   // Stage4
            backX = (viewX / 2) % 320 + 16; backY = 16 + viewY / 30
        case "MAP006":   // Stage6
            backX = (viewX / 8) % 320 + 16; backY = 2 + viewY / 26
        case "MAP007":   // Stage7
            backX = (viewX / 16) % 320 + 16; backY = viewY / 16
        case "MAPBOSS1":   // fixed-or-/2 in DOS; /2 chosen (cloud layer drift)
            backX = (viewX / 2) % 320 + 16; backY = 16
        case "MAPBOSS2", "MAPBOSS3":
            backX = 16; backY = 0
        case "MAPBOSS4":
            backX = 16; backY = 80
        case "MAP003EV":
            backX = (viewX / 2) % 320 + 16; backY = 10
        case "MAPSPCL":
            backX = 16; backY = 16
        default:
            backX = 16; backY = 16
        }
        let ox = -size.width / 2 - CGFloat(backX)
        let oy = size.height / 2 + CGFloat(backY)
        for n in backdropNodes {
            let dx = (n.userData?["dx"] as? CGFloat) ?? 0
            let dy = (n.userData?["dy"] as? CGFloat) ?? 0
            n.position = CGPoint(x: ox + dx, y: oy - dy)
        }
    }

    /// v4.230 (U1, user request): continue the foreground floor
    /// pattern beyond the stage art bounds instead of a hard
    /// vertical cut on wide/tall viewports. Two layers, both from
    /// the stage texture itself (so SD and HD both work — the HD
    /// image is drawn at the same logical map size):
    /// 1. Mirrored whole-map neighbours (left/right/top/bottom/
    ///    corners, flipped) for maps narrower/shorter than the
    ///    widest viewport — boss rooms and the special room centre
    ///    with overscroll, and cutscene cameras are unclamped.
    ///    The seam is pixel-continuous by construction.
    /// 2. Ping-pong mirrored 160px strips anchored at the opaque
    ///    art's left/right bbox edge where that edge is inset from
    ///    the map bound (MAPBOSS4 left 143, MAP003EV right 1399,
    ///    MAP003 40/2479, MAP007 right 2463, MAP000 left 639):
    ///    tile 0 flipped against the edge, tile 1 unflipped, etc.,
    ///    4 tiles = 640px of continuation. 160px is wide enough to
    ///    read as floor pattern and narrow enough that edge objects
    ///    (cylinders) repeat only as a mirrored pair at the seam
    ///    instead of a recognisable row. MAP000's spawn-platform
    ///    cut (x1104) itself is hidden by the DOS ViewX>=1112 edge
    ///    clamp (clampedCamera); the strip covers its art edge.
    /// Bbox values measured from the SD stage PNGs (opaque extent).
    private static let artBBoxX: [String: (CGFloat, CGFloat)] = [
        "MAP000": (639, 3199), "MAP003": (40, 2479), "MAP003EV": (0, 1399),
        "MAP007": (0, 2463), "MAPBOSS2": (0, 503), "MAPBOSS4": (143, 639),
        "MAPSPCL": (0, 335),
    ]
    private func buildEdgeFill(texture tex: SKTexture) {
        tex.filteringMode = .nearest
        func add(_ node: SKSpriteNode) {
            node.anchorPoint = .zero; node.zPosition = -100
            addChild(node); edgeFillNodes.append(node)
        }
        // 1. whole-map mirrored neighbours (small maps only)
        let smallW = mapW < 1000, smallH = mapH < 600
        if smallW || smallH {
            let dirs: [(CGFloat, CGFloat)] = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]
            for (sx, sy) in dirs {
                if sx != 0 && !smallW { continue }
                if sy != 0 && !smallH { continue }
                let n = SKSpriteNode(texture: tex)
                n.size = CGSize(width: mapW, height: mapH)
                n.xScale = sx == 0 ? 1 : -1
                n.yScale = sy == 0 ? 1 : -1
                // flipped node extends left/down from its position
                n.position = CGPoint(x: sx < 0 ? 0 : sx > 0 ? 2 * mapW : 0,
                                     y: sy < 0 ? 0 : sy > 0 ? 2 * mapH : 0)
                add(n)
            }
        }
        // 2. bbox-edge ping-pong strips
        guard let (artL, artR) = Self.artBBoxX[stage] else { return }
        let stripW: CGFloat = 160
        if artL > 8 {
            let sub = SKTexture(rect: CGRect(x: artL / mapW, y: 0, width: stripW / mapW, height: 1), in: tex)
            sub.filteringMode = .nearest
            for i in 0..<4 {
                let n = SKSpriteNode(texture: sub)
                n.size = CGSize(width: stripW, height: mapH)
                if i % 2 == 0 { n.xScale = -1; n.position = CGPoint(x: artL - CGFloat(i) * stripW, y: 0) }
                else { n.position = CGPoint(x: artL - CGFloat(i + 1) * stripW, y: 0) }
                add(n)
            }
        }
        if artR < mapW - 9 {
            let sub = SKTexture(rect: CGRect(x: (artR + 1 - stripW) / mapW, y: 0, width: stripW / mapW, height: 1), in: tex)
            sub.filteringMode = .nearest
            for i in 0..<4 {
                let n = SKSpriteNode(texture: sub)
                n.size = CGSize(width: stripW, height: mapH)
                if i % 2 == 0 { n.xScale = -1; n.position = CGPoint(x: artR + 1 + CGFloat(i + 1) * stripW, y: 0) }
                else { n.position = CGPoint(x: artR + 1 + CGFloat(i) * stripW, y: 0) }
                add(n)
            }
        }
    }
    private var badakX = 204 << 8, badakY = 180 << 8   // BadakControl +0x28/+0x2c fixed point
    private var badakCX = 15, badakCY = 15             // +0x10/+0x14 counters, 0..34
    private var ockBackX = 220, ockBackY = 180         // DS:0x5d7a/0x5d7e
    private func buildOckBack() {
        guard let d = Library.data("Stages/OCKBACK.png"), let ui = UIImage(data: d) else {
            GameLog.log("RES OCKBACK missing stage=MAPOCK", key: "ockback"); return
        }
        let tex = SKTexture(image: ui); tex.filteringMode = .nearest
        // v4.214: tile 3x3 — the expanded viewport can see past the single
        // 656x400 layer (iPhone landscape shows map x -44..540, the layer
        // ended near x 500; taller views run off the bottom). Tile pitch
        // 640x400 keeps the near-periodic 320x200 pattern phase-aligned
        // (640 % 320 == 0, 400 % 200 == 0), so seams stay near-invisible.
        for t in ockBackNodes { t.n.removeFromParent() }; ockBackNodes = []
        for dy in [CGFloat(-400), 0, 400] {
            for dx in [CGFloat(-640), 0, 640] {
                let n = SKSpriteNode(texture: tex)
                n.anchorPoint = .zero; n.size = CGSize(width: 656, height: 400)
                n.zPosition = -101; addChild(n)
                ockBackNodes.append((n, dx, dy))
            }
        }
        layoutOckBack()
        GameLog.log("OCKBACK layer built stage=MAPOCK back=(\(ockBackX),\(ockBackY))")
    }
    private func layoutOckBack() {
        // map origin (64-BackX, 16-BackY); scene y is up, node anchor bottom-left
        for t in ockBackNodes {
            t.n.position = CGPoint(x: CGFloat(64 - ockBackX) + t.dx, y: mapH - 416 + CGFloat(ockBackY) + t.dy)
        }
    }
    private func resetOckBack() {
        badakX = 204 << 8; badakY = 180 << 8; badakCX = 15; badakCY = 15
        ockBackX = 220; ockBackY = 180; layoutOckBack()
    }
    private func stepOckBack() {
        guard stage == "MAPOCK", !ockBackNodes.isEmpty else { return }
        let boss = enemies.first { $0.kind == "Ocking2" }
        let bx = boss.map { Int($0.x) } ?? 323, by = boss.map { Int(sceneY($0.y)) } ?? 169
        badakCX = badakX >> 8 > bx ? max(0, badakCX - 1) : min(34, badakCX + 1)
        badakCY = badakY >> 8 > by ? max(0, badakCY - 1) : min(34, badakCY + 1)
        let tab = [-3, -2, -1, 0, 1, 2, 3]   // XInc/YInc
        badakX = max(0, badakX + tab[badakCX / 5] * 8)
        badakY = max(0, badakY + tab[badakCY / 5] * 8)
        ockBackX = (badakX >> 8) % 320 + 16
        ockBackY = (badakY >> 8) % 200
        layoutOckBack()
    }
    //
    // BossEndControl (ctor file 0xABF10, process file 0xABBE0): no direct
    // ctor caller — Boss1::process builds it inline (vtable store file
    // 0xA835D) on death. It poses the players (pending state 0x54), spawns
    // Gem(208,320,510,10) at counter 70, fades and sets NextStage 6
    // (file 0xABDB0). Already covered by finishBoss/bossClearTimer; verified,
    // no change.
    //
    // SummonBolt commander: ControlSummonBoltCommander ctor file 0xBDDB0
    // creates Bolt1(x,y,192,90,HP40,gems2) and clears 4 EnemyInfo summon
    // slots; process file 0xBDED0 is a 13-state machine (~0x13a0 bytes) whose
    // summon states 3/4/7 call SummonBolt(x,y) (file 0xBF350: 4 spots
    // (+15,-10)/(+50,-10)/(+35,+10)/(+70,+10), each needing floor z == Bolt1
    // z at 3 samples) then wait ~200 ticks. Each spot builds
    // ControlSummonBolt (ctor file 0x81F50, counter 14975): pang frame 556 at
    // once, SummonBolt (HP 1, gems 0) 26 ticks later (process file 0x81F90).
    // Port approximation: Bolt1 uses the generic chase/contact AI; every
    // 200 ticks in view it re-summons up to 4 live SummonBolts at the exe
    // offsets (walkable check stands in for the z test), pang + 26-tick
    // pending like the exe. Summoned bolts carry the commander's tag, so in
    // MAP003EV they must also die to win (exe Control2EventStage3 waits for
    // every spawned id, summoned bolts included via their EnemyInfo slots).
    private func stepBoltCommander(_ i: Int) {
        enemies[i].bt += 1
        guard enemies[i].bt >= 200, abs(px - enemies[i].x) < max(320, size.width / 2 + 80), abs(py - enemies[i].y) < max(220, size.height / 2 + 80) else { return }   // v4.214
        enemies[i].bt = 0
        let live = enemies.filter { $0.kind == "SummonBolt" && !$0.dead && $0.tag == enemies[i].tag }.count
            + pending.filter { $0.cls == "SummonBolt" && $0.tag == enemies[i].tag }.count
        var room = 4 - live
        guard room > 0 else { return }
        for (ox, oy) in [(15, -10), (50, -10), (35, 10), (70, 10)] as [(CGFloat, CGFloat)] {
            if room <= 0 { break }
            let sx = enemies[i].x + ox, sy = enemies[i].y - oy   // scene y is up; exe map y is down
            guard walkable(sx, sy) else { continue }
            spawnPang(x: sx, y: sy)
            pending.append((26, "SummonBolt", sx, sy, [192, 90], 1, 0, enemies[i].tag, 0, 0, false))
            room -= 1
        }
        GameLog.log("BOLT summon pos=(\\(Int(enemies[i].x)),\\(Int(sceneY(enemies[i].y)))) live=\\(live) stage=\\(stage)")
    }

    // Remaining ExpCondensers (ctor file 0x5D120, process file 0x5D1D0,
    // show file 0x5D4A0, setAttacked file 0x5D580; HP 50 always). Intact
    // show: BACK sprites base+2/(base+3)/(base+4) at (drawX,drawY),
    // (drawX+21,drawY-1), (drawX+42,drawY-1). Remnant offsets copy the two
    // already-ported instances of the same base (BACKST2 base 38: v4.194
    // platform; BACKST1 base 51: v4.193 Event4). Explosion = sound 0x11,
    // pang pair frame 604, item drop, flag cleared (persisted here as ids).
    private struct ExtraCondenser {
        let id: Int; let stage: String; let x: CGFloat; let y: CGFloat   // actor map pos
        let drawX: CGFloat; let drawY: CGFloat; let base: Int; let set: String
        let item: String; let count: Int
        var hp = 50; var nodes: [ActorNode] = []
    }
    private var extraCondensersDone: Set<Int> = []   // persisted (v4.198)
    private var extraCondensers: [ExtraCondenser] = []
    private static let extraCondenserDefs: [(Int, String, CGFloat, CGFloat, CGFloat, CGFloat, Int, String, String, Int)] = [
        // MAP000 (2735,928) calls files 0x51E1D/0x51E57, flag DS:0x7adf, RocketPunch x2
        (0, "MAP000", 2735, 928, 2705, 735, 51, "BACKST1", "ItemRocketPunch", 2),
        // MAP002 (343,1328) calls 0x5431B/0x54355, flag DS:0x7af1, SpeedGlove x3
        (1, "MAP002", 343, 1328, 313, 1235, 38, "BACKST2", "ItemSpeedGlove1", 3),
        // MAP002 (423,1328) calls 0x543A5/0x543DF, flag DS:0x7af2, PowerGlove x3
        (2, "MAP002", 423, 1328, 393, 1235, 38, "BACKST2", "ItemPowerGlove1", 3),
        // MAP002 (1190,1248) calls 0x54B00/0x54B3A, flag DS:0x7b02, RocketPunch x3
        (3, "MAP002", 1190, 1248, 1160, 1091, 38, "BACKST2", "ItemRocketPunch", 3),
    ]
    private func buildExtraCondensers() {
        for c in extraCondensers { for n in c.nodes { n.removeFromParent() } }
        extraCondensers = []
        for d in Self.extraCondenserDefs where d.1 == stage {
            var c = ExtraCondenser(id: d.0, stage: d.1, x: d.2, y: d.3, drawX: d.4, drawY: d.5, base: d.6, set: d.7, item: d.8, count: d.9)
            let parts: [(Int, CGFloat, CGFloat)]
            if extraCondensersDone.contains(c.id) {
                // v4.260: remnant offsets are the same for both sets
                // (drawX-5, drawY+27)/(drawX+32, drawY+31) — template-matched
                // against the broken shell baked into the stage PNGs.
                // BACKST1 previously used drawY+57, drawing a second shell
                // 30px below the baked one.
                parts = [(c.base, c.drawX - 5, c.drawY + 27), (c.base + 1, c.drawX + 32, c.drawY + 31)]
            } else {
                parts = [(c.base + 2, c.drawX, c.drawY), (c.base + 3, c.drawX + 21, c.drawY - 1), (c.base + 4, c.drawX + 42, c.drawY - 1)]
            }
            for (spr, x, y) in parts {
                let n = ActorNode(set: c.set); n.showSprite(spr)
                n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(c.y)
                addChild(n); c.nodes.append(n)
            }
            extraCondensers.append(c)
        }
    }
    private func hitExtraCondensers(hx: CGFloat, hy: CGFloat, dmg: Int, scanKey: Int = 0) {
        for i in extraCondensers.indices where !extraCondensersDone.contains(extraCondensers[i].id) {
            let c = extraCondensers[i]
            guard !hitThisAttack.contains((2_000_100 + c.id) * 10 + scanKey),
                  abs(hx - c.x) <= 44, abs(sceneY(py) - c.y) <= 26,
                  hy >= sceneY(c.y) - 24, hy <= sceneY(c.y) + 70 else { continue }
            hitThisAttack.insert((2_000_100 + c.id) * 10 + scanKey)
            extraCondensers[i].hp -= dmg
            for n in c.nodes { n.flash() }
            GameLog.log("EXPCOND hit id=\\(c.id) dmg=\\(dmg) hp=\\(extraCondensers[i].hp) stage=\\(stage)")
            // v4.263: surviving hit plays HITS (4) — ExpCondenser
            // setAttacked file 0x5D580: HP > 0 -> playSound(4);
            // killing hit goes to explosion state (sound 0x11 below).
            guard extraCondensers[i].hp <= 0 else { Sfx.playSound(4); continue }
            Sfx.playSound(0x11)
            for (x, y) in [(c.x - 8, c.y + 12), (c.x + 5, c.y + 13)] as [(CGFloat, CGFloat)] {
                let n = ActorNode(set: "ITEM17"); n.show(604)
                n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(y)
                addChild(n); pangs.append((n, 0))
            }
            extraCondensersDone.insert(c.id); autoSave()
            buildExtraCondensers()
            dropItem(c.item, n: c.count, x: c.x, y: sceneY(c.y))
            GameLog.log("EXPCOND exploded id=\\(c.id) item=\\(c.item)x\\(c.count) stage=\\(stage)")
            onStatus?("Something came out")
            return   // buildExtraCondensers replaced the array
        }
    }

    // v4.287: HintDenser trigger (ctor VA 0x109760, process VA
    // 0x109860, shared setAttacked VA 0x108F90). The dialog is NOT
    // proximity-triggered: hitting the NPC enters state 1 for 98
    // ticks (frame 758+t, sound 4); during that window the player
    // must stand grounded in the exact box npcX-50 < px < npcX-20,
    // npcY-10 < py < npcY+10 at the NPC floor z (spawn (788,2216),
    // so 738 < px < 768, 2206 < py < 2226). At the window end the
    // TALK4MX dialog starts only if the box was occupied (talked
    // flag +0x40); otherwise it returns to idle state 2. The actor
    // sprite set (frames 660..1170) is not in the packs, so the NPC
    // body is still not drawn — the hit target is the spawn point,
    // using the same scan box as the extra condensers.
    private func hitHintDenser(hx: CGFloat, hy: CGFloat, scanKey: Int) {
        guard stage == "MAP004", hintDenserT < 0, !dialogActive,
              !dlgSeen.contains("MAP004"),
              !hitThisAttack.contains(2_000_200 * 10 + scanKey),
              abs(hx - 788) <= 44, abs(sceneY(py) - 2216) <= 26,
              hy >= sceneY(2216) - 24, hy <= sceneY(2216) + 70 else { return }
        hitThisAttack.insert(2_000_200 * 10 + scanKey)
        hintDenserT = 0; hintDenserArmed = false
        Sfx.playSound(4)
        GameLog.log("HINTDENSER hit, 98-tick trigger window start pos=(\(Int(px)),\(Int(sceneY(py))))")
    }
    private func stepHintDenser() {
        guard hintDenserT >= 0 else { return }
        if stage != "MAP004" || dialogActive || playerDead {
            hintDenserT = -1; hintDenserArmed = false; return
        }
        hintDenserT += 1
        let my = sceneY(py)
        let npcZ = floorMap?.z(788, 2216) ?? 0
        let zOK = !(floorMap?.isReal(npcZ) ?? false) || floorH(px, py) == npcZ
        if px > 738, px < 768, my > 2206, my < 2226,
           jumpT < 0, fallT < 0, pz == 0, zOK {
            hintDenserArmed = true
        }
        if hintDenserT >= 98 {
            let armed = hintDenserArmed
            hintDenserT = -1; hintDenserArmed = false
            if armed {
                GameLog.log("HINTDENSER trigger box occupied, dialog start")
                startDialog("MAP004")
            } else {
                GameLog.log("HINTDENSER window ended outside box, no dialog")
            }
        }
    }

    // HintVideo actor (ctor file 0x13F5B0, only caller createObjects2 call
    // file 0x54DBC: (1106,1082), flag DS:0x7b07; process file 0x13F660,
    // show file 0x13FCB0). The dialog (TALK2X pages 200..300) was already
    // ported as dialogs["MAP002"]; only the actor was missing. Idle frame
    // 90+counter for 128 ticks in KID2X (MAP002 event set), ITEM17 shadow
    // sprite 247/248 at x-13. Drawn always (exe draws it before/after the
    // dialog; the flag only gates the cutscene).
    private var hintVideoNode: ActorNode?, hintVideoShadow: ActorNode?, hintVideoT = 0
    private var hintDenserT = -1   // v4.287: HintDenser state 1 trigger window counter (-1 = idle state 2)
    private var hintDenserArmed = false   // v4.287: exe talked flag +0x40 (player stood in the exact box during the window)

    // CreateRollingCondenser (ctor file 0x7CAF0, process file 0x7CB20; only
    // callers createObjects2 files 0x55006/0x5503E/0x55076) + RollingCondenser
    // (ctor file 0x7B9A0, process file 0x7BA40, show file 0x7C640,
    // scanAttack file 0x7C740: damage 6, half-width 9). Spawner: pang frame
    // 556 at counter%period == 0, roller at == 25, never deletes. Roller:
    // ITEM17 frame 204+-counter%14 by velocity sign, shadow sprite 218/219,
    // slope physics (getZHeight samples, factor 96/128), deletes when its
    // z falls below 590. Port approximation: constant roll speed with
    // wall bounce (walkable), contact damage 6, despawn off the spawn
    // terrace (x < 1500 or not walkable after falling) / after 900 ticks.
    private struct Roller { let node: ActorNode; let shadow: ActorNode; var x: CGFloat; var y: CGFloat; var vx: CGFloat; var t = 0 }
    private var rollingCondensers: [Roller] = []
    private var rollerT = 0
    private static let rollerSpawners: [(CGFloat, CGFloat, Int)] = [(1995, 1008, 300), (2010, 1040, 350), (2005, 1019, 250)]

    // Conveyor machine visual: ConveyerController process file 0x5ECE0 builds
    // MovingEYE x2 (ctor file 0x5E380, show file 0x5E740), Conveyer (ctor
    // file 0x5EA20, show file 0x5EBA0: BACK sprite 22 at (x-63,y+10)) and
    // ConveyArrow x3 (ctor file 0x5E7D0, show file 0x5EA00: BACK sprites
    // 14..21 moving diagonally, velocity speed<<6 fixed point). Belts
    // themselves were ported in v4.183; this draws the machine/eyes/arrows
    // for MAP000/001/002 controllers (BACKST1 for MAP000/001, BACKST2 for
    // MAP002 — sprites 14..28 are identical in both sets). Eye player-
    // tracking (process file 0x5E410) is approximated with static eye
    // sprites 27/28; arrow wrap length is approximated.
    // MAP003 ConveyArrow1..5_St3 (ctors files 0xBF830/0xBFB50/0xBFE80/
    // 0xC0170/0xC04C0, shows files 0xBFB30/0xBFE60/0xC0150/0xC04A0/0xC08F0):
    // BACKST3 sprite 11+ moving +x at drawY 702/846/754/986/1021, speeds
    // 5/3/5/7/7, x bounds from the ctor constants. (Spawn y=1 rows are the
    // ctor ebx arg, not a map y; drawY is the ecx arg.)
    // v4.254: DOS ConveyArrow state machine (process file 0x5E860, show
    // file 0x5EA00). Travel state keeps ONE sprite (BACK 14 diagonal /
    // BACKST3 11 +x) and moves at speed/4 px/tick — the same rate the
    // belt pushes the player (stepConvey), so arrows ride with the belt.
    // Only at the belt end does it switch to the curl state: sprites
    // 15..21 (BACK) / 12..17 (BACKST3) squash flat as the arrow rolls
    // under the roller, then it hides and respawns at the belt start.
    // The old port cycled the curl frames during the whole trip and
    // wrapped by a fixed length from each arrow's *initial* position, so
    // arrows morphed mid-belt and the lead arrow travelled a full belt
    // length past the end, sticking out below/outside the belt.
    // Diagonal arrows all share one start (controller x-52, y+30; ctor
    // file 0x5E7D0 stores it at +0/+4) with phase counters 306/156/6
    // (controller process file 0x5ECE0); travel ends at counter > 330
    // (82.5px per axis), curl counter thresholds 9/16/27/36/45/54/60
    // pick frames 15..21/hidden, reset at curl > 119. During curl
    // frames 18/19/20 the arrow keeps rolling +y at 131/142/142 x
    // speed/256 px/tick (exe fixed-point), inside the belt end.
    // v4.258: v4.255's extension overshot. Measured on the MAP000
    // art, the brown belt surface ends at controller y+125..128
    // (front face below that), and the arrow path is exactly on the
    // strip centreline (centre dx = dy-80). At the DOS trigger
    // (counter 330) the sprite bottom is at y+126.5 — right on the
    // surface end line. At counter 390 the bottom was at y+141.5,
    // 14px past the surface, so the squashing arrow hovered over
    // the belt's front face while curling (user screenshot: arrow
    // floating above the rail). Back to the DOS trigger and phase
    // snapshots; the v4.257 continuous squash (not the stepped
    // frames that read as mid-belt flattening) makes the curl read
    // correctly from there. During curl the leading bottom-right
    // corner is pinned at the surface end line — no feed advance,
    // which used to carry the pinned corner ~8px further past the
    // end — and the tail feeds in purely by the squash.
    private struct ConveyVisual {
        let node: ActorNode
        var x: CGFloat; var y: CGFloat          // map coords (sprite top-left)
        let startX: CGFloat; let startY: CGFloat
        let speed: CGFloat                      // 0 = static machine/eye
        let diagonal: Bool
        let endX: CGFloat                       // +x belts: curl trigger x
        var counter: CGFloat = 0                // DOS +0x10 travel counter
        var curl: CGFloat = 0                   // DOS +0x42 curl counter
        var curling = false
    }
    private var conveyVisuals: [ConveyVisual] = []
    private func addConveyVisual(set: String, sprite: Int, x: CGFloat, mapY: CGFloat,
                                 startX: CGFloat? = nil, startY: CGFloat? = nil,
                                 speed: CGFloat = 0, diagonal: Bool = false,
                                 endX: CGFloat = 0, counter: CGFloat = 0) {
        let n = ActorNode(set: set)
        n.showSprite(sprite)
        n.position = CGPoint(x: x, y: sceneY(mapY)); n.zPosition = 1990 - sceneY(mapY)
        addChild(n)
        conveyVisuals.append(ConveyVisual(node: n, x: x, y: mapY,
                                          startX: startX ?? x, startY: startY ?? mapY,
                                          speed: speed, diagonal: diagonal,
                                          endX: endX, counter: counter))
    }

    private func buildLeftovers198() {
        hintVideoNode?.removeFromParent(); hintVideoNode = nil
        hintVideoShadow?.removeFromParent(); hintVideoShadow = nil
        hintVideoT = 0; rollerT = 0
        for r in rollingCondensers { r.node.removeFromParent(); r.shadow.removeFromParent() }; rollingCondensers = []
        for v in conveyVisuals { v.node.removeFromParent() }; conveyVisuals = []
        buildExtraCondensers()
        if stage == "MAP002" {
            let n = ActorNode(set: "KID2X"); n.show(90)
            n.position = CGPoint(x: 1106, y: sceneY(1082)); n.zPosition = 2000 - sceneY(1082)
            addChild(n); hintVideoNode = n
            let sh = ActorNode(set: "ITEM17"); sh.showSprite(247)
            sh.position = CGPoint(x: 1093, y: sceneY(1082)); sh.zPosition = 1999 - sceneY(1082)
            addChild(sh); hintVideoShadow = sh
        }
        // Conveyor machines (controller spawn points from _spawns.json).
        let controllers: [String: [(CGFloat, CGFloat, String, CGFloat)]] = [
            "MAP000": [(1750, 1047, "BACKST1", 2), (2071, 1047, "BACKST1", 3)],
            "MAP001": [(551, 519, "BACKST1", 4), (1087, 336, "BACKST1", 2)],
            "MAP002": [(1018, 1100, "BACKST2", 5), (1616, 520, "BACKST2", 5)],
        ]
        for (x, y, set, speed) in controllers[stage] ?? [] {
            addConveyVisual(set: set, sprite: 22, x: x - 63, mapY: y + 10)
            addConveyVisual(set: set, sprite: 27, x: x - 84, mapY: y - 11)
            addConveyVisual(set: set, sprite: 28, x: x - 27, mapY: y - 12)
            // Initial positions are phase snapshots along the belt; every
            // arrow resets to the shared start (x-52, y+30) inside the
            // machine mouth, so none can travel past the belt end.
            for (ox, oy, phase) in [(25, 107, 306), (-13, 69, 156), (-51, 32, 6)] as [(CGFloat, CGFloat, CGFloat)] {   // v4.258: DOS phase snapshots (curl at counter 330, sprite bottom on the belt surface end line)
                addConveyVisual(set: set, sprite: 14, x: x + ox, mapY: y + oy,
                                startX: x - 52, startY: y + 30,
                                speed: speed, diagonal: true, counter: phase)
            }
        }
        if stage == "MAP003" {
            // (xs, drawY, speed, xLo, xHi) per ConveyArrow type; wrap = hi-lo.
            let rows: [([CGFloat], CGFloat, CGFloat, CGFloat)] = [
                ([480, 565, 650, 735, 820], 702, 5, 402),
                ([445, 495, 545], 846, 3, 331),
                ([1168, 1218, 1268, 1318, 1368, 1418, 1468, 1518, 1568], 754, 5, 435),
                ([1151, 1226], 986, 7, 127),
                ([1324, 1409], 1021, 7, 138),
            ]
            for (xs, drawY, speed, wrap) in rows {
                // All arrows on a belt share the same start/end: curl
                // triggers one sprite width before the belt end so the
                // arrow is never drawn outside the rail, then respawns
                // at the belt start (spacing is preserved by phase).
                for x in xs {
                    addConveyVisual(set: "BACKST3", sprite: 11, x: x, mapY: drawY,
                                    startX: xs[0], startY: drawY,
                                    speed: speed, endX: xs[0] + wrap - 9)
                }
            }
        }
    }

    private func stepLeftovers198() {
        if let n = hintVideoNode {
            hintVideoT += 1
            n.show(90 + hintVideoT % 128)
            hintVideoShadow?.showSprite(247 + hintVideoT % 2)
        }
        for i in conveyVisuals.indices where conveyVisuals[i].speed > 0 {
            var v = conveyVisuals[i]
            if !v.curling {
                // Travel: fixed arrow sprite, belt speed (speed/4 px/tick,
                // matching stepConvey's push at 60 ticks).
                v.node.isHidden = false; v.node.alpha = 1
                v.node.xScale = 1; v.node.yScale = 1
                v.node.showSprite(v.diagonal ? 14 : 11)
                if v.diagonal {
                    v.counter += v.speed
                    v.x += v.speed / 4; v.y += v.speed / 4
                    if v.counter > 330 { v.curling = true; v.curl = 0 }   // v4.258: DOS trigger — sprite bottom on the belt surface end line (390 floated over the front face)
                } else {
                    v.x += v.speed / 4
                    if v.x >= v.endX { v.x = v.endX; v.curling = true; v.curl = 0 }
                }
            } else {
                // v4.257: continuous roll-under instead of the DOS frame
                // steps (BACK 15..21 / BACKST3 12..17). The stepped
                // frames held still while flattening, then rolled and
                // faded in jumps — still unnatural after v4.255 moved
                // the start to the belt end (user video). Now the travel
                // sprite itself wraps around the roller: the leading
                // bottom-right corner stays pinned on the belt surface
                // end line (v4.258: no feed advance — advancing carried
                // the corner ~8px past the end and the squashed arrow
                // floated over the front face) and the tail feeds in
                // purely by squashing continuously toward that corner,
                // so the bottom edge never leaves the belt plane.
                // Alpha only fades in the last fifth, to zero, so
                // there is no hide pop. Curl/hidden durations are
                // unchanged, so arrow spacing is preserved.
                let total: CGFloat = v.diagonal ? 60 : 40
                if v.curl > (v.diagonal ? 119 : 40) {
                    v.curling = false; v.counter = 0; v.curl = 0
                    v.x = v.startX; v.y = v.startY
                    v.node.isHidden = false; v.node.alpha = 1
                    v.node.xScale = 1; v.node.yScale = 1
                    v.node.showSprite(v.diagonal ? 14 : 11)
                } else if v.curl >= total {
                    v.node.isHidden = true   // fully rolled under; respawn at cycle end
                    v.curl += v.speed
                } else {
                    let p = v.curl / total
                    let sm = p * p * (3 - 2 * p)   // smoothstep wrap progress
                    // v4.258: v.x/v.y frozen during curl — the position
                    // offset below pins the bottom-right corner on the
                    // belt surface end line for the whole wrap.
                    v.node.isHidden = false
                    v.node.showSprite(v.diagonal ? 14 : 11)
                    if v.diagonal {
                        v.node.xScale = 1 - 0.35 * sm
                        v.node.yScale = max(0.12, 1 - 0.88 * pow(sm, 1.2))
                    } else {
                        v.node.xScale = max(0.12, 1 - 0.88 * pow(sm, 1.2))
                        v.node.yScale = 1 - 0.3 * sm
                    }
                    v.node.alpha = p < 0.8 ? 1 : max(0, 1 - (p - 0.8) / 0.2)
                    v.curl += v.speed
                }
            }
            // Squash anchors at the leading edge: sprite parts hang
            // below/right of the node origin (anchor top-left), so
            // offset by the squashed-away extent (BACK 14 is 18x14,
            // BACKST3 11 is 9x8) to keep the tip at the roller.
            let aw: CGFloat = v.diagonal ? 18 : 9, ah: CGFloat = v.diagonal ? 14 : 8
            v.node.position = CGPoint(x: v.x + (1 - v.node.xScale) * aw,
                                      y: sceneY(v.y) - (1 - v.node.yScale) * ah)
            v.node.zPosition = 1990 - sceneY(v.y)   // above belt, below characters
            conveyVisuals[i] = v
        }
        guard stage == "MAP002" else { return }
        rollerT += 1
        for (x, y, period) in Self.rollerSpawners {
            if rollerT % period == 0, abs(px - x) < 420, abs(sceneY(py) - y) < 300 {
                spawnPang(x: x, y: sceneY(y))
            }
            if rollerT % period == 25, abs(px - x) < 520, abs(sceneY(py) - y) < 360 {
                let n = ActorNode(set: "ITEM17"); n.show(204)
                n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(y)
                addChild(n)
                let sh = ActorNode(set: "ITEM17"); sh.showSprite(218)
                sh.position = CGPoint(x: x - 20, y: sceneY(y)); sh.zPosition = 1999 - sceneY(y)
                addChild(sh)
                rollingCondensers.append(Roller(node: n, shadow: sh, x: x, y: sceneY(y), vx: -1.5))
                sfxAt(57, x: x, throttle: 30)   // v4.230 (A6): DRUMROLL
                GameLog.log("ROLLER spawn pos=(\\(Int(x)),\\(Int(y))) period=\\(period) stage=MAP002")
            }
        }
        for i in rollingCondensers.indices.reversed() {
            rollingCondensers[i].t += 1
            let nx = rollingCondensers[i].x + rollingCondensers[i].vx
            if walkable(nx, rollingCondensers[i].y) { rollingCondensers[i].x = nx } else {
                rollingCondensers[i].vx = -rollingCondensers[i].vx
                if abs(px - rollingCondensers[i].x) < 320 { sfxAt(58, x: rollingCondensers[i].x, throttle: 25) }   // v4.230 (A6): DRUMBOUN
            }
            let r = rollingCondensers[i]
            r.node.position = CGPoint(x: r.x, y: r.y); r.node.zPosition = 2000 - r.y
            r.node.show(r.vx < 0 ? 204 + r.t % 14 : 217 - r.t % 14)
            r.shadow.position = CGPoint(x: r.x - 20, y: r.y); r.shadow.zPosition = 1999 - r.y
            r.shadow.showSprite(218 + r.t % 2)
            if abs(px - r.x) < 23, abs(py - r.y) < 10, invuln == 0, godTimer == 0, !playerDead {
                hurtPlayer(6)   // scanAttack file 0x7C740 damage 6
            }
            if r.t > 900 || r.x < 1400 || r.x > 2300 {
                r.node.removeFromParent(); r.shadow.removeFromParent(); rollingCondensers.remove(at: i)
            }
        }
    }

    /// (Re)build the kid / platform / bridge nodes for a MAP002 entry;
    /// clears them off-stage. Called from reset().
    private func buildMap002Actors() {
        kidNode?.removeFromParent(); kidNode = nil
        kidShadow?.removeFromParent(); kidShadow = nil
        for p in platNodes { p.node.removeFromParent() }; platNodes = []
        for p in platStatic { p.node.removeFromParent() }; platStatic = []
        bridgeNode?.removeFromParent(); bridgeNode = nil
        guard stage == "MAP002" else { return }
        let kid = ActorNode(set: "KID2X"); kid.position = CGPoint(x: 1570, y: sceneY(1180))
        kid.zPosition = 2000 - sceneY(1180); addChild(kid); kidNode = kid
        let sh = ActorNode(set: "ITEM17"); sh.showSprite(257)
        sh.position = CGPoint(x: 1560, y: sceneY(1180)); sh.zPosition = 1999 - sceneY(1180)
        addChild(sh); kidShadow = sh
        stepKidAnim()
        // Static BACKST2 sprites 177/178 (Event4 show / createObjects2 else branch).
        for (spr, x, y) in [(177, 1287, 1160), (178, 1321, 1162)] as [(Int, CGFloat, CGFloat)] {
            let n = ActorNode(set: "BACKST2"); n.showSprite(spr)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(1296)
            addChild(n); platStatic.append((n, x, y))
        }
        buildPlatCondenser()
        if platPhase == 0 || platPhase == 1 { buildPlatPlatform() }
        if bridgePhase >= 0 && bridgePhase < 3 {
            let n = ActorNode(set: "BACKST2"); n.show(2654)
            n.position = CGPoint(x: 1092, y: sceneY(849)); n.zPosition = 2000 - sceneY(1124)
            addChild(n); bridgeNode = n
        }
    }

    /// ExpCondenser(1319,1296) intact sprites 40/41/42, or the remnant
    /// Backobj sprites 38/39 once exploded. Stored in platStatic so a
    /// rebuild replaces them together.
    private func buildPlatCondenser() {
        let parts: [(Int, CGFloat, CGFloat)] = platPhase == 0
            ? [(40, 1288, 1139), (41, 1309, 1138), (42, 1330, 1138)]
            : [(38, 1283, 1166), (39, 1320, 1170)]   // v4.260: -1 x, template-matched to baked shell
        for (spr, x, y) in parts {
            let n = ActorNode(set: "BACKST2"); n.showSprite(spr)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2001 - sceneY(1296)
            addChild(n); platStatic.append((n, x, y))
        }
    }

    private func buildPlatPlatform() {
        for (spr, x, yConst) in [(175, 1252, 1598), (176, 1282, 1598), (179, 1336, 1597), (180, 1373, 1596), (174, 1269, 1540)] as [(Int, CGFloat, CGFloat)] {
            let n = ActorNode(set: "BACKST2"); n.showSprite(spr)
            n.position = CGPoint(x: x, y: sceneY(yConst - CGFloat(platHeight)))
            n.zPosition = 2000 - sceneY(1296)
            addChild(n); platNodes.append((n, x, yConst))
        }
    }

    private func stepKidAnim() {
        guard let n = kidNode else { return }
        let frame: Int
        switch kidState {
        case 3: frame = 74 + (kidAnimT / 4) % 16
        case 4: frame = 55 + (kidAnimT / 4) % 18
        case 5: frame = 16 + (kidAnimT / 4) % 38
        default: frame = (kidAnimT / 4) % 15
        }
        n.show(frame)
        kidShadow?.showSprite(257 + kidAnimT % 2)
        kidAnimT += 1
    }

    /// Player attack scan vs the intact Event4 ExpCondenser (HP 50,
    /// setAttacked file 0x5D580). Called from applyPlayerHits.
    private func hitPlatCondenser(hx: CGFloat, hy: CGFloat, dmg: Int, scanKey: Int = 0) {
        guard stage == "MAP002", platPhase == 0,
              !hitThisAttack.contains(2_000_001 * 10 + scanKey),
              abs(hx - 1319) <= 44, abs(sceneY(py) - 1296) <= 26,
              hy >= sceneY(1296) - 24, hy <= sceneY(1296) + 70 else { return }
        hitThisAttack.insert(2_000_001 * 10 + scanKey)
        platCondenserHP -= dmg
        for p in platStatic { p.node.flash() }
        GameLog.log("PLAT condenser hit dmg=\(dmg) hp=\(platCondenserHP) stage=MAP002")
        guard platCondenserHP <= 0 else { Sfx.playSound(4); return }   // v4.263: HITS (setAttacked file 0x5D580)
        // Explosion (ExpCondenser process state 2, file 0x5D214): sound
        // 0x11, pang pair frame 604, remnants, createItem Bomb x5,
        // DS:0x7b03 cleared; Event4 then sinks the platform.
        Sfx.playSound(0x11)
        for (x, y) in [(1311, 1308), (1324, 1309)] as [(CGFloat, CGFloat)] {
            let n = ActorNode(set: "ITEM17"); n.show(604)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(y)
            addChild(n); pangs.append((n, 0))
        }
        map002PlatDone = true; autoSave()
        platPhase = 1; platT = 0; platHeight = 407
        // Replace the intact sprites with the remnants, keep 177/178 + platform.
        for p in platStatic.suffix(3) { p.node.removeFromParent() }
        platStatic.removeLast(3)
        buildPlatCondenser()
        applyOverrides()
        dropItem("ItemBomb", n: 5, x: 1319, y: sceneY(1296))
        GameLog.log("PLAT condenser exploded, platform sinking stage=MAP002")
        onStatus?("The platform is sinking")
    }

    /// One tick of Event1 + Event4 + Event5. Returns true while the kid
    /// cutscene (walk/wait/pan/dialog) freezes the world.
    private func stepMap002Events() -> Bool {
        guard stage == "MAP002" else { return false }
        stepKidAnim()
        // ---- Event5 bridge (runs alongside normal play) ----
        if bridgePhase == 0 {
            let my = sceneY(py)
            if !playerDead, !dialogActive, jumpT < 0, fallT < 0,
               px > 1072, px < 1092, my >= 1104, my < 1144,
               !heights || Int(zAbs) == 580 {
                bridgePhase = 1; bridgeT = 0
                GameLog.log("BRIDGE trigger pos=(\(Int(px)),\(Int(my))) stage=MAP002")
            }
        } else if bridgePhase == 1 {
            bridgeT += 1
            if bridgeT == 5 { Sfx.playSound(56) }
            bridgeNode?.show(2654 + (bridgeT / 4) % 2)
            if bridgeT > 32 {
                bridgePhase = 2; bridgeT = 0; applyOverrides()
                GameLog.log("BRIDGE collapsed stage=MAP002")
                onStatus?("The bridge collapsed")
            }
        } else if bridgePhase == 2 {
            bridgeT += 1
            bridgeNode?.show(2655 + bridgeT / 2)
            if bridgeT > 9 {
                bridgePhase = 3
                bridgeNode?.removeFromParent(); bridgeNode = nil
            }
        }
        // ---- Event4 sinking platform ----
        if platPhase == 1 {
            if platT == 0 { Sfx.playSound(55) }   // process first tick: changeHeight1(0) + playSound(0x37)
            let old = platHeight
            platHeight = max(1, platHeight - Self.platSinkTable[min(platT, Self.platSinkTable.count - 1)])
            platT += 1
            applyOverrides()
            for p in platNodes { p.node.position = CGPoint(x: p.x, y: sceneY(p.yConst - CGFloat(platHeight))) }
            // Carry riders down (exe process file 0xBC550): a grounded
            // player/enemy standing on the platform follows its height;
            // below 250 the player falls instead (state 7).
            if heights, jumpT < 0, fallT < 0, Int(zAbs) == old,
               px >= 1264, px < 1416, sceneY(py) >= 1288, sceneY(py) < 1328 {
                if platHeight < 250 { fallT = 0 } else { zAbs = CGFloat(platHeight) }
            }
            for i in enemies.indices where !enemies[i].dead && enemies[i].lift == 0 && Int(enemies[i].eZ) == old
                && enemies[i].x >= 1264 && enemies[i].x < 1416
                && sceneY(enemies[i].y) >= 1288 && sceneY(enemies[i].y) < 1328 {
                enemies[i].eZ = CGFloat(platHeight); enemies[i].groundZ = CGFloat(platHeight)
            }
            if platT > 78 {
                platPhase = 2; platHeight = 1; applyOverrides()
                for p in platNodes { p.node.removeFromParent() }; platNodes = []
                GameLog.log("PLAT platform sunk stage=MAP002")
            }
        }
        // ---- Event1 kid cutscene ----
        guard kidPhase >= 0 && kidPhase < 5 else { return false }
        if kidPhase >= 1 { invuln = max(invuln, 2) }
        switch kidPhase {
        case 0:
            let my = sceneY(py)
            if !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0,
               px > 1430, px < 1661, my > 1284, my < 1372 {   // v4.279
                if Library.frameSet("TALK2X") == nil {
                    GameLog.log("KID dialog skipped (TALK2X missing) stage=MAP002")
                    finishKidDialog()
                } else {
                    kidPhase = 1; kidT = 0
                    GameLog.log("KID trigger pos=(\(Int(px)),\(Int(my))) stage=MAP002")
                    return true
                }
            }
            return false
        case 1:
            kidT += 1
            if autoWalk(to: 1503, sceneY(1340)) { kidPhase = 2; kidT = 0 }   // v4.226
            if kidT > 600 { kidPhase = 2; kidT = 0 }   // walk safety, exe A_WalkEvent always arrives
            return true
        case 2:
            kidT += 1
            if kidT > 5 { kidPhase = 3; kidT = 0; camOverride = camBase; player.facingLeft = false }
            return true
        case 3:
            // State 4: pan to view (1360,1090); floor z 407 at the walk
            // target, so the centre is map (1520,1295).
            if panCamera(to: CGPoint(x: 1520, y: sceneY(1295)), speedX: 1, speedY: 1) {
                kidPhase = 4; kidT = 0
                startDialog("MAP002_KID", force: true)
                GameLog.log("KID dialog start stage=MAP002")
            }
            return true
        default:   // 4 dialog
            if dialogActive {
                if dlgIdx >= 2, kidState != 3 { kidState = 3; kidAnimT = 0 }   // page 2 start (file 0xBA8B7)
                stepDialog()
            } else {
                finishKidDialog()
            }
            return true
        }
    }

    /// Event1 state 6: control restored, DS:0x7aff cleared; the port
    /// then makes the SpecialKey available (Event2 item-use collapsed).
    private func finishKidDialog() {
        camOverride = nil; enterStand(); idleTick = 0
        kidPhase = 5
        if kidState == 2 { kidState = 3; kidAnimT = 0 }
        if map002KidStage == 0 {
            map002KidStage = 1; autoSave()
            dropItem("SpecialKey", n: 1, x: 1566, y: sceneY(1300))
        }
        GameLog.log("KID dialog done, SpecialKey out stage=MAP002")
        onStatus?("The kid calmed down")
    }
    // v4.196: MAP001 OldMan / KeyOldman / Jail + ControlEvent2 rescue
    // cutscene. Exe evidence (file = symbols.json addr + 0x36600):
    // createObjects1 (file 0x525E0) builds, from Stage1SAVE bytes
    // (base DS:0x7ac4): KeyOldman(380,725) while DS:0x7ace == 1
    // (check file 0x533A8, ctor call file 0x533CE); ItemBonus(398,725)
    // while DS:0x7acf == 1 (file 0x53367); Control2Stage1(7,8) while
    // DS:0x7ad1 == 1 (file 0x53411, call file 0x53435), else a plain
    // Tracer1 pair (917,988)/(776,1004); and while DS:0x7ad2 == 1
    // (file 0x534B5) Jail(845,602,row 773) (call file 0x534DE,
    // JailPTR DS:0x7aa0) + OldMan(871,600,row 820, stack 438) (call
    // file 0x53516, OldManPTR DS:0x7a98), else Jail(845,602,row 713)
    // in state 3 with timer 100 (files 0x53531/0x5356A) plus, while
    // DS:0x7ad3 == 1, SpecialKey(870,1010) with flagPtr DS:0x7ad3
    // (file 0x53575, call file 0x535A2). The third ctor arg of
    // OldMan/Jail is the visual row they are drawn at (show files
    // 0xC8900/0xC8AC0 put the frame/sprite at (x,row)); the ebx arg
    // (600/602) is the depth/sort row. KeyOldman is an item actor
    // (ctor file 0x7B560, process file 0x7B5C0, show file 0x7B6B0):
    // type 0x3a (+0x21), ITEM17 frame 1327 + (t/3) % 16, ground z
    // from getZHeight (call file 0x3D310), pickup state 0x0d counts
    // +0x2c past 7, then ItemSelectScreen::addKey type 0x3a (call
    // file 0x7B663), clears DS:0x7ace (file 0x7B66A) and deletes.
    // Using the key (A_UseKey file 0x946E0: floor attr + 0x35 =
    // 0x3a on the jail cell) calls KeyProcess(0x3a) (file 0xC4B60),
    // which only sets DS:0x7ad2 = 2 (file 0xC4CAE).
    // Control2Stage1 (ctor file 0xB2030) spawns Tracer1(917,988,
    // EnemyInfo 7) + Tracer1(776,1004, EnemyInfo 8) and inlines the
    // ControlEvent2 ctor (vtable file 0xB20BF; the standalone ctor
    // file 0xB46D0 has no direct caller). Its process (file
    // 0xB2140) waits for both EnemyInfo entries to clear, drops an
    // EffectItem (867,1004) + Gem x10 (874,1004) once while
    // DS:0x7aca is set (files 0xB2192/0xB21FD), arms ControlTracer1
    // respawns and deletes. ControlEvent2 (process file 0xB4740,
    // show file 0xB50B0) ctor arms trigger rect x 782..1000,
    // y 940..1058 (+0x23/+0x2b/+0x27/+0x2f, file 0xB4706) and view
    // target (710,745) (+0x33/+0x37). States (+0x1e): 0 if
    // DS:0x7ad2 == 2 -> 3 and Jail pending state 2 (file 0xB4766);
    // if == 3 and both EnemyInfo clear -> 1 (file 0xB4784);
    // 1 grounded player in the rect -> event handlers, DS:0x7a88 =
    // 1 (file 0xB49CD); 2 auto-walk to (895,1020) (DS:0x7a78/
    // 0x7a7c, file 0xB49EC); 3 arrival + >5 ticks, facing set
    // (file 0xB4AC0); 4 pan view 1 px/tick to (710,745), then
    // dialog sub-states (+0x22) 0..11 (file 0xB4BB8): 0 OldMan
    // pending state 1, target (865,850) (file 0xB4CC5); 1 wait for
    // OldMan state 8, then pending state 2, depth row 610 (file
    // 0xB4CEA); 2..6 TALK1X pages 0..11 / 60..79 / 90..110 /
    // 115..140 / 150..163 (frame = base + counter/5, advance
    // Enter/attack, prompt sprites 612/613; show: old-man pages
    // at (180,115), the player page 60..79 at (80,155)); page
    // starts set OldMan pending 8 (sub 3, file 0xB4D87) / 2
    // (sub 4, file 0xB4DFC); 7 OldMan pending state 3 (file
    // 0xB4ED5) — its anim end spawns the SpecialKey (below) — and
    // wait for state 8; 8/9 pages 366..377 / 393..408 (2P variant
    // 379..391 omitted), OldMan pending 2 at sub-8 tick 1 (file
    // 0xB4F16); 10 OldMan pending state 4, target (100,1000)
    // (file 0xB4FFA); 11 wait for OldManPTR to clear (walked off
    // view, deleted by his state 5); 5 -> 6 restore handlers,
    // clear DS:0x7ad2 + DS:0x7a88 (files 0xB509E/0xB50A4), delete.
    // Dialog (rendered from TALK1X, already in packs): "구해줘서
    // 고맙네 젊은이!" / "...그런데 왜 여기에 갇혀 계시는 거죠?"
    // (player) / "이상한 놈이 나타나 나를 여기 가두고 사라졌어."
    // / "하지만 왜 다른 부품들이 미쳐 돌아가는 건지 모르겠네..."
    // / "부디 이 세상을 바로잡아 주게." / [key] / "이게 아마도
    // 자네에게" / "도움이 될지 모르니 가져가게."
    // OldMan (ctor file 0xC8450, process file 0xC84D0, jump table
    // file 0xC84A8, show file 0xC8900; OLDMAN2X, 1133 frames,
    // already in packs): state +0x1d (ctor 7), pending +0x1e,
    // timer +0x10, frame +0x15, flip +0x14, target (+0x22,+0x26),
    // fixed-point pos (+0x46,+0x4a); shadow ITEM17 sprite 257/258
    // at (x-6,row-2). States: 7 frame (t/4) % 16 (jailed idle);
    // 1 frame (t/2) % 134, past frame 75 moves 0.25 px/tick toward
    // the target, reached -> 8, timer wraps 266 -> 166; 2 frame
    // 140 + (t/2) % 240 (talking); 8 frame 140; 3 frame 390 +
    // (t/2) % 107, t > 212 -> 8 and spawns SpecialKey(870,1010,
    // flagPtr DS:0x7ad3) (files 0xC866C/0xC8698); 4 frame 500 +
    // (t/2) % 100, t > 198 -> 5; 5 frame 610 + (t/2) % 118,
    // walks toward the target (frame-record x step, then
    // 0.5/0.125 px/tick), deletes off-view (OldManPTR cleared);
    // 6 frame 730 + (t/2) % 30, t > 58 deletes (no caller found).
    // Jail (ctor file 0xC8980, process file 0xC89C0, show file
    // 0xC8AC0): state 1 draws BACKST1 sprites 83 at (845,row) and
    // 84 at (888,row+27); state 2 blinks sprite 84 (visible flag
    // +0x2e toggles every 6/4/2 ticks by t < 30/50/70), t > 70 ->
    // 3; state 3 row -= 1 for 60 ticks (773 -> 713) and then only
    // sprite 83 is drawn.
    // Port deviations: pickup == key use (no A_UseKey/item screen,
    // as v4.143/v4.194) — picking the KeyOldman arms the rescue,
    // entering the trigger rect starts the jail blink/sink and
    // the cutscene; the Tracer1-pair EnemyInfo precondition and
    // Control2Stage1's EffectItem/Gem drop + ControlTracer1
    // respawn chain are not ported (the pair is the generic
    // proximity spawn, frozen during the cutscene); camera centre
    // (870,920) instead of the DOS view (710,745) so the 480x270
    // viewport shows jail and player; after the last page the
    // player is released while the old man walks off at 1 px/tick
    // (exe keeps control locked until he deletes off-view).
    private var map001OldStage = 0   // persisted: 0 key out/jailed, 1 key picked, 2 key available, 3 key picked
    private var oldPhase = -1        // -1 off, 0 armed, 1 walk, 2 wait, 3 pan, 4 oldman out, 5 dialog1, 6 key anim, 7 dialog2, 8 leave, 9 done (session)
    private var oldT = 0, oldDlgIdx = -1
    private var oldManState = 7, oldManT = 0
    private var oldManX: CGFloat = 871, oldManRow: CGFloat = 820
    private var oldManNode: ActorNode?, oldShadowNode: ActorNode?
    private var jailState = 1, jailT = 0, jailRow: CGFloat = 773, jailVisible = true
    private var jailNodes: [ActorNode] = []

    /// (Re)build the OldMan/Jail nodes for a MAP001 entry; clears
    /// them off-stage. Called from reset().
    private func buildMap001Actors() {
        oldManNode?.removeFromParent(); oldManNode = nil
        oldShadowNode?.removeFromParent(); oldShadowNode = nil
        for n in jailNodes { n.removeFromParent() }; jailNodes = []
        guard stage == "MAP001" else { return }
        jailState = map001OldStage >= 2 ? 3 : 1; jailT = map001OldStage >= 2 ? 100 : 0
        jailRow = map001OldStage >= 2 ? 713 : 773; jailVisible = true
        for spr in [83, 84] {
            let n = ActorNode(set: "BACKST1"); n.showSprite(spr)
            n.zPosition = 2000 - sceneY(820) + 2
            addChild(n); jailNodes.append(n)
        }
        if map001OldStage < 2 {
            oldManState = 7; oldManT = 0; oldManX = 871; oldManRow = 820
            let n = ActorNode(set: "OLDMAN2X")
            n.position = CGPoint(x: oldManX, y: sceneY(oldManRow))
            n.zPosition = 2000 - sceneY(820) + 1
            addChild(n); oldManNode = n
            let sh = ActorNode(set: "ITEM17"); sh.showSprite(257)
            sh.zPosition = 2000 - sceneY(820)
            addChild(sh); oldShadowNode = sh
        }
        stepJailAnim(); stepOldManAnim()
    }

    private func stepJailAnim() {
        guard jailNodes.count == 2 else { return }
        if jailState == 2 {
            let period = jailT < 30 ? 6 : (jailT < 50 ? 4 : 2)
            jailVisible = jailT % period != 0
            jailT += 1
            if jailT > 70 { jailState = 3; jailT = 0; jailVisible = true }
        } else if jailState == 3, jailT < 60 {
            jailRow -= 1; jailT += 1
        }
        jailNodes[0].position = CGPoint(x: 845, y: sceneY(jailRow))
        jailNodes[1].position = CGPoint(x: 888, y: sceneY(jailRow + 27))
        jailNodes[1].isHidden = jailState == 3 || !jailVisible
    }

    private func setOldManState(_ s: Int) {
        if oldManState != s { oldManState = s; oldManT = 0 }
    }

    /// One tick of OldMan::process (states used by the cutscene).
    private func stepOldManAnim() {
        guard let n = oldManNode else { return }
        let t = oldManT
        let frame: Int
        switch oldManState {
        case 1:
            frame = (t / 2) % 134
            if frame > 75 {
                // 0.25 px/tick toward (865,850); reached -> state 8.
                if oldManX < 865 { oldManX = min(865, oldManX + 0.25) } else if oldManX > 865 { oldManX = max(865, oldManX - 0.25) }
                if oldManRow < 850 { oldManRow = min(850, oldManRow + 0.25) }
                n.facingLeft = oldManX > 865
                if oldManX == 865, oldManRow == 850 { setOldManState(8) }
            }
            if oldManT > 266 { oldManT = 166 }
        case 2: frame = 140 + (t / 2) % 240
        case 3:
            frame = 390 + (t / 2) % 107
            if t > 212 {
                setOldManState(8)
                if map001OldStage < 2 {
                    map001OldStage = 2; autoSave()
                    dropItem("SpecialKey", n: 1, x: 870, y: sceneY(1010))
                    GameLog.log("OLDMAN SpecialKey out pos=(870,1010) stage=MAP001")
                }
            }
        case 4:
            frame = 500 + (t / 2) % 100
            if t > 198 { setOldManState(5) }
        case 5:
            frame = 610 + (t / 2) % 118
            oldManX -= 1   // deviation: exe ~0.25 px/tick average + control locked until off-view
            if oldManRow < 1000 { oldManRow = min(1000, oldManRow + 0.25) }
            n.facingLeft = true
            if oldManX < 560 {
                oldManNode?.removeFromParent(); oldManNode = nil
                oldShadowNode?.removeFromParent(); oldShadowNode = nil
                GameLog.log("OLDMAN walked off stage=MAP001")
                return
            }
        case 8: frame = 140
        default: frame = (t / 4) % 16   // state 7 jailed idle
        }
        n.show(frame)
        n.position = CGPoint(x: oldManX, y: sceneY(oldManRow))
        oldShadowNode?.showSprite(257 + t % 2)
        oldShadowNode?.position = CGPoint(x: oldManX - 6, y: sceneY(oldManRow - 2))
        oldManT += 1
    }

    /// One tick of ControlEvent2. Returns true while the cutscene
    /// (walk/wait/pan/dialog/key anim) freezes the world; the
    /// actors animate alongside normal play otherwise.
    private func stepMap001Events() -> Bool {
        guard stage == "MAP001" else { return false }
        stepJailAnim(); stepOldManAnim()
        guard oldPhase >= 0, oldPhase < 8 else { return false }
        if oldPhase >= 1 { invuln = max(invuln, 2) }
        switch oldPhase {
        case 0:
            let my = sceneY(py)
            if map001OldStage == 1, !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0,   // v4.279
               px > 782, px < 1000, my > 940, my < 1058 {
                if Library.frameSet("TALK1X") == nil {
                    GameLog.log("OLDMAN dialog skipped (TALK1X missing) stage=MAP001")
                    map001OldStage = 2; autoSave(); oldPhase = 9
                    dropItem("SpecialKey", n: 1, x: 870, y: sceneY(1010))
                    return false
                }
                jailState = 2; jailT = 0   // exe: key use -> Jail state 2 (blink, then sink)
                oldPhase = 1; oldT = 0
                GameLog.log("OLDMAN trigger pos=(\(Int(px)),\(Int(my))) stage=MAP001")
                return true
            }
            return false
        case 1:
            oldT += 1
            if autoWalk(to: 895, sceneY(1020)) { oldPhase = 2; oldT = 0 }   // v4.226
            if oldT > 600 { oldPhase = 2; oldT = 0 }   // walk safety, exe A_WalkEvent always arrives
            return true
        case 2:
            oldT += 1
            if oldT > 5 { oldPhase = 3; oldT = 0; camOverride = camBase; player.facingLeft = true }
            return true
        case 3:
            if panCamera(to: CGPoint(x: 870, y: sceneY(920)), speedX: 1, speedY: 1) {
                oldPhase = 4; oldT = 0; setOldManState(1)
                GameLog.log("OLDMAN out of jail stage=MAP001")
            }
            return true
        case 4:
            oldT += 1
            if oldManState == 8 || oldT > 900 {
                setOldManState(2); oldPhase = 5; oldT = 0; oldDlgIdx = -1
                startDialog("MAP001_OLD1", force: true)
                GameLog.log("OLDMAN dialog1 start stage=MAP001")
            }
            return true
        case 5:
            if dialogActive {
                if dlgIdx != oldDlgIdx {
                    oldDlgIdx = dlgIdx
                    setOldManState(dlgIdx == 1 ? 8 : 2)   // player page: old man still (sub 3/4)
                }
                stepDialog()
            } else {
                oldPhase = 6; oldT = 0; setOldManState(3)
                GameLog.log("OLDMAN key anim stage=MAP001")
            }
            return true
        case 6:
            oldT += 1
            if oldManState == 8 || oldT > 400 {
                setOldManState(2); oldPhase = 7; oldT = 0
                startDialog("MAP001_OLD2", force: true)
                GameLog.log("OLDMAN dialog2 start stage=MAP001")
            }
            return true
        default:   // 7 dialog2
            if dialogActive {
                stepDialog()
            } else {
                camOverride = nil; enterStand(); idleTick = 0
                oldPhase = 8; setOldManState(4)
                GameLog.log("OLDMAN dialog done, leaving stage=MAP001")
                onStatus?("The old man is free")
            }
            return true
        }
    }

    // v4.191: MAP004 HighQuality/statue event (Control8Stage4 ctor file 0xEE250 /
    // process file 0xEE350 / show file 0xEF9E0, then Control9Stage4 ctor file
    // 0xEFB80 / process file 0xEFC10 + Statue ctor file 0x5C060 / process file
    // 0x5C120 / show file 0x5C590). createObjects4 (file 0xE9C00) tail: while
    // DS:0x7b58 == 1 (Stage4SAVE+0x0c, check file 0xEB1C1) it creates
    // Control8Stage4(30) (call file 0xEB1DE); else while DS:0x7b59 == 1
    // (+0x0d, file 0xEB1F6) Control9Stage4(15) (call file 0xEB213); else plain
    // Trans1(825,897)/Stander1(779,964)/Motor(520,998) (calls file
    // 0xEB25A/0xEB291/0xEB2CB). Control8's ctor spawns HighQuality at (776,935)
    // in back/statue pose state 0x0b (EnemyInfo[30] +0x41, file 0xEE2B4) and
    // arms trigger rect x 513..730, y 904..1016 (+0x2b/+0x33/+0x2f/+0x37) with
    // view target (550,110) (+0x3b/+0x3f). Process states (+0x28): 1 wait for a
    // grounded player (+0x40 == 0) with z > 1000 inside the rect, swap in the
    // event stand/walk handlers; 2/3 auto-walk to (584,981) (+0x5b/+0x5f) and
    // pause ~8 ticks; 4 auto-walk to (642,965) (+0x4b/+0x4f, FAN (615,999))
    // and pause; 5 pan the view to (550,110) (x 2/tick, y 1/tick, CanScroll
    // off); 6 dialog pages 0..28 (TALK4MX, loadStage4 file 0xDC080; advance =
    // Enter/P1AT/P2AT, file 0xEE98B; typewriter frame = base + counter/5,
    // counter += 100 at the clamp; pages 2/28 are waits — page 2 sets HQ
    // state 0x0c (file 0xEEA17) and waits for the turn to reach 0x0d, page 28
    // sets HQ runaway 0x22 (file 0xEEA48), creates EffectPang (768,873) +
    // Statue(768,872,z 136,frame 13,item 0,count 0,flip 1) + Control9 inline
    // (files 0xEEA9A/0xEEAD7) and waits for HQ to despawn); 7 restore handlers
    // + CanScroll, clear DS:0x7b58, delete. Control9 state 0 waits for view
    // x > 350, y < 180, then spawns ControlMotor(779,964) /
    // ControlStander1(825,897, EnemyInfo 15) / ControlTrans1(708,1010) /
    // ControlMotor(520,998) (calls file 0xEFC71/0xEFCB0/0xEFCF4/0xEFD33);
    // state 1 waits for EnemyInfo[15] to clear (the Stander1), activates the
    // Statue (+0x22 = 1, file 0xEFD85), clears DS:0x7b59 (file 0xEFD8B) and
    // deletes — the Motors/Trans1 need not die. Statue ctor writes blocked
    // floor cells (6 wide from x-24, rows y/8 and y/8+1, height ground+62
    // with the high bit); process explodes at counters 0/10/16/20/22/25
    // (playSoundStereo 41 + EffectEnemyDie bursts), then past 30 restores the
    // cells, calls createItem(768,872,0,0) — type 0 has no branch in
    // createItem (file 0x5BCB0), so no reward — and deletes. HQ pose states
    // (process file 0x50770): 0x0a/0x0b frame 561 + (t/2) % 98 (file 0x50D89),
    // 0x0c frame 472 + t for ~87 ticks (file 0x50DF8), 0x0f frame 306 - t for
    // ~24 ticks (file 0x50E67), 0x0d STAND2 240..279 (file 0x50F1F).
    private var map004HQStage = 0   // persisted (SaveData.map004HQStage): 0 dialog, 1 statue fight, 2 done
    private var hq4Phase = -1       // -1 inactive, 0 armed, 1 walk1, 2 pause, 3 walk2, 4 pause, 5 pan, 6 dialog1, 7 turn, 8 dialog2, 9 flee, 10 fight, 11 statue explosion
    private var hq4T = 0
    private var hq4FightSpawned = false
    private var statueNode: ActorNode?
    // v4.200: Control10Stage4 (ctor file 0xEFDA0, process file 0xEFE30,
    // only caller createObjects4 call file 0xEA0C2 while DS:0x7b4f ==
    // Stage4SAVE+0x03 is 1; else branch file 0xEA0D5 spawns the same
    // Stander1 plain). The ctor spawns Stander1(708,2305, EnemyInfo 20)
    // and Statue(768,2264,drawY 2270,frame 13,item 12,count 1,flip 1)
    // (Statue ctor file 0x5C060: +0x1e drawY, +0x15 frame, +0x23 item,
    // +0x24 count, +0x14 flip; show file 0x5C590 showFlipBackFrame).
    // Process: while EnemyInfo[20] is live return 1; once it clears,
    // statue +0x22 = 1 (activate), DS:0x7b4f = 0, delete. The statue then
    // explodes (process file 0x5C120, counters 0/10/16/20/22/25, done past
    // 30) and createItem(768,2264,12,1) = ItemEnergy2 x1 (createItem file
    // 0x5BCB0, type 0x0c branch call file 0x5BD0E). NOT data-only — the
    // Stander1 was already in _spawns.json, the statue/item were missing.
    // Port: the Stander1 keeps its proximity spawn, tagged 16 while
    // pending; statue node + blocked cells like the Control9 statue.
    private var map004Statue10Done = false   // persisted (SaveData.map004Statue10Done): DS:0x7b4f clear
    private var statue10Node: ActorNode?
    private var statue10Phase = -1   // -1 inactive/done, 0 armed (Stander1 alive), 1 exploding
    private var statue10T = 0

    /// The event HQ at its ctor spot/pose (the plain proximity spawn is suppressed in buildStage).
    private func spawnMap004HQ() {
        guard let k = cfg?.enemies["HighQuality"], !enemies.contains(where: { $0.kind == "HighQuality" }) else { return }
        let node = ActorNode(set: k.set); addChild(node); nextID += 1
        enemies.append(Enemy(id: nextID, kind: "HighQuality", node: node, state: Combat.State(hp: Self.spawnHP(kind: "HighQuality", stage: stage, k: k)), x: 776, y: sceneY(935), strong: false))
        let sv = speeds("HighQuality", nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        enemies[enemies.count - 1].bs = 0x0B; enemies[enemies.count - 1].bt = 0; enemies[enemies.count - 1].fr = 561; enemies[enemies.count - 1].tag = 11
        initEnemyZ(enemies.count - 1)
        node.position = CGPoint(x: 776, y: sceneY(935)); node.zPosition = 2000 - sceneY(935)
        node.facingLeft = true   // HQ ctor +0x14 = 1 (file 0x50630)
        node.show(561)
        GameLog.log("HQ4 spawn HQ pos=(776,935) stage=MAP004")
    }

    /// Statue(768,872, frame 13, flip 1): BACKST4 frame 13 (already in the packs),
    /// drawn flipped at the map spot; the ctor's blocked cells become a floor
    /// override (see applyOverrides) until the explosion restores them.
    private func createStatue(pang: Bool) {
        if statueNode == nil {
            let n = ActorNode(set: "BACKST4"); n.show(13); n.facingLeft = true
            n.position = CGPoint(x: 768, y: sceneY(872)); n.zPosition = 2000 - sceneY(872)
            addChild(n); statueNode = n
        }
        if pang {
            let n = ActorNode(set: "ITEM17"); n.show(556)
            n.position = CGPoint(x: 768, y: sceneY(873)); n.zPosition = 2000 - sceneY(873)
            addChild(n); pangs.append((n, 0))   // EffectPang (768,873), frame base 556
        }
        applyOverrides()
        GameLog.log("HQ4 statue created pang=\(pang) stage=MAP004")
    }

    /// Control9 state 0 -> 1: the four fight spawns (tag 11; only the Stander1's
    /// death activates the statue). Delay 60 = the _event_groups.json Control9
    /// delay the port used before; pang warnings 26 ticks before arrival.
    private func spawnMap004Fight() {
        hq4FightSpawned = true; hq4Phase = 10; hq4T = 0
        for (cls, x, y) in [("Motor", 779, 964), ("Stander1", 825, 897), ("Trans1", 708, 1010), ("Motor", 520, 998)] as [(String, CGFloat, CGFloat)] {
            pending.append((60, cls, x, sceneY(y), nil, nil, 0, 11, 0, 0, false))
            let n = ActorNode(set: "ITEM17"); n.show(556)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(y)
            n.isHidden = true   // pang t runs -34..28 in stageSpawn: hidden until t >= 0, then shows for ~29 ticks
            addChild(n); pangs.append((n, -34))
        }
        GameLog.log("HQ4 fight spawn stage=MAP004")
        onStatus?("Statue guards")
    }

    /// HQ pose for the current MAP004_HQ2 line (exe page = line + 3): pages
    /// 3/5/10/16/20/26 set state 0x0a, pages 4/8/13/19/25 set 0x0d, the rest
    /// keep the previous pose. Called from showDialogLine.
    private func map004HQDialogPose() {
        guard dlgKey == "MAP004_HQ2", let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) else { return }
        let bs: Int
        switch dlgIdx {
        case 0, 2, 7, 13, 17, 23: bs = 0x0A
        case 1, 5, 10, 16, 22: bs = 0x0D
        default: return
        }
        if enemies[i].bs != bs { enemies[i].bs = bs; enemies[i].bt = 0 }
    }

    /// Tick the event HQ while the world is frozen (pose anim / turn / flee),
    /// including node placement; a despawned HQ is removed like in stepEnemies.
    private func stepMap004HQEnemy() {
        guard let i = enemies.firstIndex(where: { $0.kind == "HighQuality" }) else { return }
        refreshEnemyZ(i)
        if enemies[i].dead { enemies[i].dying -= 1 } else { stepHighQuality(i, dx: px - enemies[i].x, dy: py - enemies[i].y) }
        enemies[i].node.position = CGPoint(x: enemies[i].x, y: enemies[i].y + enemies[i].lift)
        enemies[i].node.zPosition = 2000 - enemies[i].y
        if let f = enemies[i].fr { enemies[i].node.show(f) }
        if enemies[i].dead && enemies[i].dying <= 0 { enemies[i].node.removeFromParent(); enemies.remove(at: i) }
    }

    /// One tick of Control8Stage4/Control9Stage4. Returns true while the
    /// cutscene phases (walk/pause/pan/dialog/turn/flee) freeze the world;
    /// the armed/fight/explosion phases run alongside normal play.
    private func stepMap004HQ() -> Bool {
        guard stage == "MAP004", hq4Phase >= 0 else { return false }
        if hq4Phase >= 1 && hq4Phase <= 9 { invuln = max(invuln, 2) }   // event handlers clear the hittable flag
        switch hq4Phase {
        case 0:
            if map004HQStage == 0 {
                // State 1 trigger (file 0xEE47D): grounded, z > 1000, inside the rect.
                // floorH stands in for the player z (the rect floor reads 1002+).
                let my = sceneY(py)
                guard !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0, px > 513, px < 730, my > 904, my < 1016, floorH(px, py) > 1000 else { return false }   // v4.279
                if Library.frameSet("TALK4MX") == nil {
                    // No dialog set in the packs: skip straight to the statue fight
                    // rather than soft-locking the stage progression.
                    GameLog.log("HQ4 dialog skipped (TALK4MX missing) stage=MAP004")
                    if let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) { enemies[i].bs = 0x22; enemies[i].bt = 0 }
                    createStatue(pang: true); spawnMap004Fight()
                    return false
                }
                spawnMap004HQ()
                hq4Phase = 1; hq4T = 0
                GameLog.log("HQ4 trigger pos=(\(Int(px)),\(Int(my))) stage=MAP004")
                return true
            }
            // Control9 state 0: view x > 350, y < 180 (DOS view origin). Port
            // equivalent: camera left edge past 350 and top edge above map y 180
            // is unreachable in the 480x270 viewport at this room, so the
            // proximity fallback (300x220 of the statue, event-group convention)
            // is what normally fires it on re-entry.
            let viewX = refViewX, viewTopY = refViewTop   // v4.214: reference edges
            let near = abs(px - 768) < 300 && abs(sceneY(py) - 872) < 220
            guard !playerDead, (viewX > 350 && viewTopY < 180) || near else { return false }
            spawnMap004Fight()
            return false
        case 1, 3:
            // Auto-walk (states 2/4): (584,981) then (642,965) at DOS walk speed (v4.226).
            if autoWalk(to: hq4Phase == 1 ? 584 : 642, sceneY(hq4Phase == 1 ? 981 : 965)) {
                hq4Phase += 1; hq4T = 0
                GameLog.log("HQ4 arrived phase=\(hq4Phase) stage=MAP004")
            }
            stepMap004HQEnemy()
            return true
        case 2, 4:
            // Arrival pause (states 3/4): counter > 7 in 1P.
            hq4T += 1
            stepMap004HQEnemy()
            if hq4T > 7 {
                hq4T = 0
                if hq4Phase == 2 { hq4Phase = 3 } else { hq4Phase = 5; camOverride = camBase; player.facingLeft = false }
            }
            return true
        case 5:
            // State 5: pan to the exe view (550,110). The view y is a DOS screen
            // row (screen_y = map_y - floor_z + 302; floor here reads 1002), so
            // view centre (710,210) is map (710,910) — framing player (642,965),
            // HQ (776,935) and the statue spot (768,872) in the 480x270 viewport.
            stepMap004HQEnemy()
            if panCamera(to: CGPoint(x: 710, y: sceneY(910)), speedX: 2, speedY: 1) {
                hq4Phase = 6; hq4T = 0
                startDialog("MAP004_HQ1", force: true)
                GameLog.log("HQ4 dialog1 start stage=MAP004")
            }
            return true
        case 6:
            stepMap004HQEnemy()
            if dialogActive { stepDialog(); return true }
            // Page 2 wait: HQ turns 0x0c -> 0x0f -> 0x0d (file 0xEEA17).
            if let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) { enemies[i].bs = 0x0C; enemies[i].bt = 0 }
            hq4Phase = 7; hq4T = 0
            GameLog.log("HQ4 turn start stage=MAP004")
            return true
        case 7:
            stepMap004HQEnemy()
            hq4T += 1
            let turned = !enemies.contains(where: { $0.kind == "HighQuality" && !$0.dead && $0.bs != 0x0D })
            if turned || hq4T > 200 {
                hq4Phase = 8; hq4T = 0
                startDialog("MAP004_HQ2", force: true)
                GameLog.log("HQ4 dialog2 start stage=MAP004")
            }
            return true
        case 8:
            stepMap004HQEnemy()
            if dialogActive { stepDialog(); return true }
            // Page 28: HQ flees (0x22), Statue + Control9 are created (file
            // 0xEEA35); the fight spawns at once (the view is already past the
            // Control9 condition), the player stays locked until HQ is gone.
            if let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) { enemies[i].bs = 0x22; enemies[i].bt = 0 }
            createStatue(pang: true)
            spawnMap004Fight()   // sets phase 10; the flee wait below re-locks it
            hq4Phase = 9; hq4T = 0
            GameLog.log("HQ4 flee + statue + fight stage=MAP004")
            return true
        case 9:
            stepMap004HQEnemy()
            // Pending fight spawns/pangs tick through stageSpawn normally, but the
            // world is frozen here — run it so the 60-tick delay overlaps the flee.
            stageSpawn()
            if !enemies.contains(where: { $0.kind == "HighQuality" && !$0.dead }) {
                // State 7: control restored, DS:0x7b58 cleared.
                camOverride = nil; enterStand(); idleTick = 0
                if map004HQStage == 0 { map004HQStage = 1; autoSave() }
                hq4Phase = 10; hq4T = 0
                GameLog.log("HQ4 control restored, fight continues stage=MAP004")
            }
            return true
        case 10:
            // Control9 state 1: wait for the Stander1 (EnemyInfo 15) to clear.
            guard hq4FightSpawned else { return false }
            let standerAlive = enemies.contains { $0.tag == 11 && $0.kind == "Stander1" && !$0.dead } || pending.contains { $0.tag == 11 && $0.cls == "Stander1" }
            if !standerAlive {
                if map004HQStage < 2 { map004HQStage = 2; autoSave() }   // DS:0x7b59 cleared (file 0xEFD8B)
                hq4Phase = 11; hq4T = 0
                GameLog.log("HQ4 stander down, statue explodes stage=MAP004")
            }
            return false
        default:   // 11: Statue explosion (process file 0x5C120), counters 0/10/16/20/22/25, done past 30
            if [0, 10, 16, 20, 22, 25].contains(hq4T) {
                Sfx.playSound(41)   // ENEMYDIE (playSoundStereo 41)
                let offs: [(CGFloat, CGFloat)] = [(0, 0), (-14, -30), (14, -46), (-8, -62), (10, -20), (0, -52)]
                let o = offs[[0, 10, 16, 20, 22, 25].firstIndex(of: hq4T) ?? 0]
                playMotorDieEffect(at: CGPoint(x: 768 + o.0, y: sceneY(872) + 30 - o.1))
            }
            hq4T += 1
            if hq4T > 30 {
                statueNode?.removeFromParent(); statueNode = nil
                applyOverrides()   // floor cells restored (ground + high bit)
                hq4Phase = -1; hq4T = 0
                GameLog.log("HQ4 statue gone stage=MAP004")
                onStatus?("Statue destroyed")
            }
            return false
        }
    }

    /// v4.200: Control10Stage4 statue (768,2264), BACKST4 frame 13 flipped,
    /// drawn at the exe drawY 2270; blocked cells via applyOverrides.
    private func createStatue10() {
        guard statue10Node == nil else { return }
        let n = ActorNode(set: "BACKST4"); n.show(13); n.facingLeft = true
        n.position = CGPoint(x: 768, y: sceneY(2270)); n.zPosition = 2000 - sceneY(2264)
        addChild(n); statue10Node = n
        applyOverrides()
        GameLog.log("MAP004 Control10 statue created stage=MAP004")
    }

    /// v4.200: Control10Stage4 process (file 0xEFE30) + Statue explosion
    /// (file 0x5C120). Runs alongside the world like the other MAP004
    /// controls; the Stander1 spawn itself is the tagged stage spawn.
    private func stepStatue10() {
        guard stage == "MAP004", statue10Phase >= 0 else { return }
        if statue10Phase == 0 {
            let standerSpawned = stageSpawns.contains { $0.tag == 16 && $0.done }
            let standerAlive = enemies.contains { $0.tag == 16 && !$0.dead }
            if standerSpawned && !standerAlive {
                if !map004Statue10Done { map004Statue10Done = true; autoSave() }   // DS:0x7b4f cleared (file 0xEFE57)
                statue10Phase = 1; statue10T = 0
                GameLog.log("MAP004 Control10 stander down, statue explodes stage=MAP004")
            }
            return
        }
        if [0, 10, 16, 20, 22, 25].contains(statue10T) {
            Sfx.playSound(41)   // ENEMYDIE (playSoundStereo 41)
            let offs: [(CGFloat, CGFloat)] = [(0, 0), (-14, -30), (14, -46), (-8, -62), (10, -20), (0, -52)]
            let o = offs[[0, 10, 16, 20, 22, 25].firstIndex(of: statue10T) ?? 0]
            playMotorDieEffect(at: CGPoint(x: 768 + o.0, y: sceneY(2264) + 30 - o.1))
        }
        statue10T += 1
        if statue10T > 30 {
            statue10Node?.removeFromParent(); statue10Node = nil
            applyOverrides()   // floor cells restored (ground + high bit)
            dropItem("ItemEnergy2", n: 1, x: 768, y: sceneY(2264))   // createItem(768,2264,12,1)
            statue10Phase = -1; statue10T = 0
            GameLog.log("MAP004 Control10 statue gone, ItemEnergy2 dropped stage=MAP004")
        }
    }

    // v4.195: MAP004 Control1~5Stage4 + ControlMist (all mechanics, no dialog).
    // Exe evidence (file = symbols.json addr + 0x36600; createObjects4 file
    // 0xE9C00): ControlMist (ctor file 0xF01B0, call file 0xE9C14),
    // Control1Stage4 (ctor file 0xEC480, call file 0xE9C33) and
    // Control2Stage4 (inline vtable 0xb4d50, file 0xE9C52) are created
    // unconditionally; Control3Stage4 (inline vtable 0xb4d60, file
    // 0xE9E81) only while DS:0x7b4d == 1 (Stage4SAVE+0x01, check file
    // 0xE9E69), else the TelephoneCard is built directly while DS:0x7b4e
    // == 1 (file 0xE9E98); Control4Stage4 (inline ctor file 0xEA93D:
    // +0x0c = 0, +0x0d = +0x0e = 1, +0x0f = 6) unconditionally;
    // Control5Stage4 (ctor file 0xECBA0, call file 0xEA554) only while
    // DS:0x7b51 == 1 (Stage4SAVE+0x05, check file 0xEA53C), else the plain
    // SunkBlock pair (368,1656)/(440,1656) is built (calls file
    // 0xEA59F/0xEA5E5).
    // Control1 (process file 0xEC530): one Gcpu per live player (ctor file
    // 0xEB430; CPU period 250 / timer 160, FAN 260/160, respawn timer
    // 240/255); each tick it sets Gcpu +0x8d (active) from the view row
    // DS:0x5d76 in (1170, 1720). Gcpu (process file 0xEB4E0, show file
    // 0xEB9B0, scanAttack file 0xEBA00): state 0 copies the player's
    // x/y/z/facing, frame 23 (empty), unhittable (+0x35 = 4); when active,
    // timer % period == 0 and the player is grounded it materialises
    // 30 px behind the player (state 1, frame 39+t, sound 0x41, 59
    // ticks), then decides: player outside y+-30 / z-20..+50 -> state 5
    // (frame 98-t, dematerialise, timer = period-2); player more than
    // 90 px away in x -> state 3 (run 4 px/tick, frame t%23) into state 4
    // (dash, frame 137+t, scanAttack(12) at t 5..13, 52 ticks); else
    // state 2 (jump, ActGCPUJUMPZ DS:0x558c = the player jump table,
    // scanAttack(8) while falling, 31 ticks). A landed hit resets the
    // timer to 1. Leaving the active view band forces state 5.
    // setAttacked (file 0xEBF70) always returns 0 — normal attacks cannot
    // hurt the ghost; only setThunderAttacked (file 0xEBF80) sends it to
    // state 0x4b, and the port player has no thunder attack (v4.192), so
    // the ghost is a pure periodic hazard here, as in 1P DOS without the
    // thunder item. GCPUX frames are already in game2.pack (217 frames,
    // HD in hd4); no pack change.
    // Control2 (process file 0xEC640): death zone — while view x < 400
    // and view row > 1850, a hittable player with z < 490 and x in
    // [160,256) or [328,424) is set to state 0x37 with HP (+0x36) = 0.
    // Control3 (process file 0xEC740): when the player crosses x > 1240
    // it spawns the TelephoneCard at (1164,2226) (flagPtr DS:0x7b4e),
    // plays sound 0x23, clears DS:0x7b4d and deletes. The card therefore
    // appears only after the crossing and, once picked (flagPtr clear),
    // never respawns.
    // Control4 (process file 0xEC810): when view x > 420 and view row
    // < 790 it spawns the wave (EnemyInfo 6..11): ControlTrans1
    // (442,1355) delay 36 / (824,1240) delay 26, ControlStander1
    // (557,1342) 46 / (578,1272) 26 / (406,1248) 56, ControlMotor
    // (696,1304) 66 (delays = 15001 - ctor counter arg 14965/14975/
    // 14955/14975/14945/14935). When the Motor (index 11) dies, two more
    // Trans1 appear at the same spots; when the (578,1272) Stander1
    // (index 9) dies, two Motors appear at (656,1324)/(406,1248); then
    // the control deletes. Session-only (recreated per MAP004 load).
    // Control5 (ctor file 0xECBA0, process file 0xECD70): three
    // Stage2Switch floor switches (ctor file 0xB7390, process file
    // 0xB7420, show file 0xB7540: BACKST4 sprite 8 at (203,1560)/
    // (240,1601)/(168,1601), z 757; a grounded player in x-4..x+20,
    // y..y+15 presses it: sound 0x35, floor cells drop to z-10, sprite
    // hidden). Each press spawns an active Gcpu (periods 200/150/100;
    // active while view row < 1100). When all three are pressed the
    // letter puzzle arms (+0x89 = 1): eight pads in a ring (x table
    // +0x0c [200,264,288,264,200,136,112,136], y table +0x2c
    // [1536,1552,1584,1616,1632,1616,1584,1552], floor z 767) must be
    // stepped on in ring order starting anywhere (isInFirst file
    // 0xEDA10, then isIn file 0xEDB50 for the next pad); each correct
    // pad places a LetterStage4 (show file 0xEDCC0, BACKST4 sprite
    // 16+count) + EffectItem + sound 0x27. Dropping below z 767 resets
    // the sequence (+0x89 = 1, letters killed). The eighth pad creates
    // the SunkBlock pair (368,1656)/(440,1656), clears DS:0x7b51 and
    // runs a palette fade (+0x8a states, VGA DAC writes — not ported).
    // ControlMist (ctor file 0xF01B0, process file 0xF0310): six Mist
    // particles (ctor file 0xF06A0, process file 0xF0750, show file
    // 0xF0810 via showBackFrameMist file 0x3C260) at view offsets,
    // BACKST4 frames 124..126, drifting +-0.12..0.53 px/tick, dying
    // outside view x-150..x+470 / row-100..row+300; the control tops
    // the count back up (cap 5 in 1P, MultiScroll == 1 raises it to 9).
    // Port deviations: the exe view row DS:0x5d76 is screen-row space
    // (map y - z + 302); the port approximates it from the camera top
    // row minus the player's z + 302. Mist alpha is a flat 0.45
    // (putFrameSpriteMist blending not decoded) and the top-up cadence
    // is simplified to one per 40 ticks below the cap. The Gcpu dash
    // step uses a flat 5 px/tick (exe reads frame-record byte +5) and
    // scanAttack is a box test. Heights-OFF: pad/switch/death-zone z
    // checks read the baked floor height instead of the player's z.
    private var map004CardStage = 0    // persisted: 0 Control3 pending, 1 card out, 2 picked
    private var map004PuzzleDone = false   // persisted: DS:0x7b51 clear (SunkBlock pair exists)
    private struct Ghost { var node: ActorNode; var state = 0; var t = 0; var timer = 0; var period = 250
        var x: CGFloat = 0; var my: CGFloat = 0; var z: CGFloat = 0; var groundZ: CGFloat = 0
        var facingLeft = false; var hit = false; var hold = 0; var puzzle = false }
    private var ghosts: [Ghost] = []
    private struct MistP { var node: ActorNode; var x: CGFloat; var my: CGFloat; var vx: CGFloat }
    private var mists: [MistP] = []
    private var mistT = 0
    private var wave4Phase = -1   // -1 off, 0 armed, 1 fighting, 2 done (session)
    private var wave4TransDone = false, wave4MotorDone = false
    private var switchPressed = [false, false, false]
    private var switchNodes: [ActorNode] = []
    private var letterNodes: [ActorNode] = []
    private var letterCount = 0, letterNext = -1
    private static let switchSpots: [(CGFloat, CGFloat)] = [(203, 1560), (240, 1601), (168, 1601)]
    private static let letterCells: [(CGFloat, CGFloat)] = [(200, 1536), (264, 1552), (288, 1584), (264, 1616), (200, 1632), (136, 1616), (112, 1584), (136, 1552)]

    /// (Re)create the MAP004 control actors on stage entry (reset()).
    private func buildMap004Actors() {
        for g in ghosts { g.node.removeFromParent() }; ghosts = []
        for m in mists { m.node.removeFromParent() }; mists = []; mistT = 0
        for n in switchNodes { n.removeFromParent() }; switchNodes = []
        for n in letterNodes { n.removeFromParent() }; letterNodes = []
        switchPressed = [false, false, false]; letterCount = 0; letterNext = -1
        wave4Phase = stage == "MAP004" ? 0 : -1; wave4TransDone = false; wave4MotorDone = false
        guard stage == "MAP004" else { return }
        let node = ActorNode(set: "GCPUX"); node.show(23); addChild(node)
        ghosts.append(Ghost(node: node, timer: 160, period: 250))
        let viewX = camBase.x - size.width / 2, viewTop = sceneY(camBase.y + size.height / 2)
        for (dx, dy) in [(-30, 50), (160, 150), (0, 180), (100, 200), (40, 0), (180, 20)] as [(CGFloat, CGFloat)] {
            spawnMist(x: viewX + dx * size.width / 480, my: viewTop + dy * size.height / 270)   // v4.214: spread over the expanded viewport
        }
        if !map004PuzzleDone {
            for (sx, sy) in Self.switchSpots {
                let n = ActorNode(set: "BACKST4"); n.showSprite(8)
                n.position = CGPoint(x: sx - 8, y: sceneY(sy)); n.zPosition = 2000 - sceneY(sy)
                addChild(n); switchNodes.append(n)
            }
        }
        GameLog.log("MAP004 controls armed cardStage=\(map004CardStage) puzzleDone=\(map004PuzzleDone)")
    }

    private func spawnMist(x: CGFloat, my: CGFloat) {
        let n = ActorNode(set: "BACKST4")
        n.show(124 + Int.random(in: 0..<3, using: &rng))
        n.alpha = 0.45; n.zPosition = 3000
        let mag = CGFloat(30 + 30 * Int.random(in: 0..<4, using: &rng) + Int.random(in: 0..<16, using: &rng)) / 256
        let vx = Int.random(in: 0..<4, using: &rng) == 0 ? -mag : mag   // exe: 1-in-4 negative (rand & 3 == 0)
        n.position = CGPoint(x: x, y: sceneY(my))
        addChild(n); mists.append(MistP(node: n, x: x, my: my + CGFloat(Int.random(in: -15...15, using: &rng)), vx: vx))
    }

    private func stepMap004Controls() {
        guard stage == "MAP004" else { return }
        let viewX = camBase.x - size.width / 2
        let viewTop = sceneY(camBase.y + size.height / 2)
        let playerZ = heights ? zAbs : CGFloat(floorH(px, py))
        let viewRow = refViewTop - playerZ + 302   // exe DS:0x5d76 screen-row space (approximation); v4.214: 480x270-reference top so ghost/death/wave timing is device-independent
        let pmy = sceneY(py)
        let grounded = jumpT < 0 && fallT < 0 && dropT < 0
        // ControlMist top-up + drift.
        mistT += 1
        if mists.count < 5, mistT % 40 == 0 {
            let spots: [(CGFloat, CGFloat)] = [(-90, 50), (400, 150), (140, -40), (250, 220), (-60, 180), (320, 20)]
            let s = spots[(mistT / 40) % spots.count]
            spawnMist(x: viewX + s.0 * size.width / 480, my: viewTop + s.1 * size.height / 270)   // v4.214: cover the expanded viewport
        }
        for i in mists.indices.reversed() {
            mists[i].x += mists[i].vx
            let m = mists[i]
            if m.x < viewX - 150 || m.x > viewX + size.width - 10 || m.my < viewTop - 100 || m.my > viewTop + size.height + 30 {   // v4.214: was viewX+470 / viewTop+300 at 480x270
                m.node.removeFromParent(); mists.remove(at: i)
            } else { m.node.position = CGPoint(x: m.x, y: sceneY(m.my)) }
        }
        // Gcpu ghosts (Control1 + Control5 switch ghosts).
        for i in ghosts.indices {
            let active = ghosts[i].puzzle ? viewRow < 1100 : (viewRow > 1170 && viewRow < 1720)
            stepGhost(i, active: active, grounded: grounded, pmy: pmy, playerZ: playerZ, viewX: viewX)
        }
        guard !locked else { return }   // death zone/card/wave/puzzle wait out cutscenes (mist + ghosts above keep running, as in the exe control list)
        // Control2 death zone.
        if refViewX < 400, viewRow > 1850,   // v4.214: reference edge !playerDead, invuln == 0, godTimer == 0, dropT < 0,
           playerZ < 490, (px >= 160 && px < 256) || (px >= 328 && px < 424) {
            pHP = 0; pstate = .dead; invuln = 0
            Sfx.play(character == "FAN" ? "FALLDIE2" : "FALLDIE1"); onStatus?("fell")
            GameLog.log("DEAD cause=control2 pos=(\\(Int(px)),\\(Int(pmy))) z=\\(Int(playerZ)) stage=MAP004")
        }
        // Control3 TelephoneCard release.
        if map004CardStage == 0, px > 1240, !playerDead {
            map004CardStage = 1; Sfx.playSound(0x23); rebuildItems(); autoSave()
            GameLog.log("CARD released pos=(1164,2226) stage=MAP004")
            onStatus?("A TelephoneCard appeared")
        }
        // Control4 wave.
        if wave4Phase == 0, refViewX > 420, viewRow < 790, !playerDead {   // v4.214: reference edge
            wave4Phase = 1
            pending.append((36, "Trans1", 442, sceneY(1355), nil, nil, 0, 15, 0, 0, false))
            pending.append((26, "Trans1", 824, sceneY(1240), nil, nil, 0, 15, 0, 0, false))
            pending.append((46, "Stander1", 557, sceneY(1342), [32, 54], nil, 0, 15, 0, 0, false))
            pending.append((26, "Stander1", 578, sceneY(1272), [48, 96], nil, 0, 14, 0, 0, false))
            pending.append((56, "Stander1", 406, sceneY(1248), [20, 40], nil, 0, 15, 0, 0, false))
            pending.append((66, "Motor", 696, sceneY(1304), nil, nil, 0, 13, 0, 0, false))
            GameLog.log("WAVE4 spawn stage=MAP004")
        } else if wave4Phase == 1 {
            if !wave4TransDone, !pending.contains(where: { $0.tag == 13 }), !enemies.contains(where: { $0.tag == 13 && !$0.dead }) {
                wave4TransDone = true
                pending.append((26, "Trans1", 442, sceneY(1355), nil, nil, 0, 15, 0, 0, false))
                pending.append((26, "Trans1", 824, sceneY(1240), nil, nil, 0, 15, 0, 0, false))
                GameLog.log("WAVE4 motor dead, Trans1 pair stage=MAP004")
            }
            if !wave4MotorDone, !pending.contains(where: { $0.tag == 14 }), !enemies.contains(where: { $0.tag == 14 && !$0.dead }) {
                wave4MotorDone = true
                pending.append((26, "Motor", 656, sceneY(1324), nil, nil, 0, 15, 0, 0, false))
                pending.append((26, "Motor", 406, sceneY(1248), nil, nil, 0, 15, 0, 0, false))
                GameLog.log("WAVE4 stander dead, Motor pair stage=MAP004")
            }
            if wave4TransDone && wave4MotorDone { wave4Phase = 2; GameLog.log("WAVE4 done stage=MAP004") }
        }
        // Control5 switches + letter pads.
        if !map004PuzzleDone {
            for i in Self.switchSpots.indices where !switchPressed[i] {
                let (sx, sy) = Self.switchSpots[i]
                guard grounded, !playerDead, px >= sx - 4, px <= sx + 20, pmy >= sy, pmy <= sy + 15 else { continue }
                switchPressed[i] = true
                if i < switchNodes.count { switchNodes[i].isHidden = true }
                Sfx.playSound(0x35)
                let node = ActorNode(set: "GCPUX"); node.show(23); addChild(node)
                let period = [200, 150, 100][i]
                ghosts.append(Ghost(node: node, timer: period, period: period, puzzle: true))
                GameLog.log("SWITCH4 pressed idx=\\(i) ghostPeriod=\\(period) stage=MAP004")
                if switchPressed.allSatisfy({ $0 }) { onStatus?("The letter pads are awake") }
            }
            if switchPressed.allSatisfy({ $0 }) { stepLetterPads(grounded: grounded, pmy: pmy) }
        }
    }

    private func stepLetterPads(grounded: Bool, pmy: CGFloat) {
        guard grounded, !playerDead else { return }
        let fh = floorH(px, py)
        let onPad = Self.letterCells.firstIndex { px >= $0.0 && px < $0.0 + 24 && pmy >= $0.1 && pmy < $0.1 + 16 }
        if letterCount > 0, letterCount < 8, onPad == nil, fh < 760 {
            for n in letterNodes { n.removeFromParent() }; letterNodes = []
            letterCount = 0; letterNext = -1
            GameLog.log("LETTER4 reset floorH=\\(fh) stage=MAP004")
            return
        }
        guard fh == 767, let cell = onPad else { return }
        if letterCount == 0 || cell == letterNext {
            let (cx, cy) = Self.letterCells[cell]
            let n = ActorNode(set: "BACKST4"); n.showSprite(16 + letterCount)
            n.position = CGPoint(x: cx + 9, y: sceneY(cy)); n.zPosition = 2000 - sceneY(cy)
            addChild(n); letterNodes.append(n)
            Sfx.playSound(0x27)
            letterCount += 1; letterNext = (cell + 1) % 8
            GameLog.log("LETTER4 pad=\\(cell) count=\\(letterCount) stage=MAP004")
            if letterCount == 8 {
                map004PuzzleDone = true
                Sfx.playSound(0x23); Sfx.playSound(0x23)
                for (sx, base) in [(368, 1958), (440, 1958)] where !sunks.contains(where: { $0.x == sx && $0.y == 1656 }) {
                    var s = Sunk(x: sx, y: 1656, lo: 690, hi: 747, h: 690, frame: 13, base: base, set: "BACKST4", node: nil)
                    if let (tex, size) = Library.partTexture(set: "BACKST4", index: 13) {
                        let sn = SKSpriteNode(texture: tex, size: size); sn.anchorPoint = CGPoint(x: 0, y: 1)
                        sn.zPosition = 2000 - 1656; addChild(sn); s.node = sn
                    }
                    sunks.append(s)
                }
                applyOverrides(); layoutSunk(); autoSave()
                onStatus?("SunkBlocks appeared")
                GameLog.log("LETTER4 complete, SunkBlock pair stage=MAP004")
            }
        }
    }

    private func stepGhost(_ i: Int, active: Bool, grounded: Bool, pmy: CGFloat, playerZ: CGFloat, viewX: CGFloat) {
        ghosts[i].timer += 1
        if ghosts[i].hold > 0 { ghosts[i].hold -= 1; drawGhost(i); return }
        if !active, ghosts[i].state != 0, ghosts[i].state != 5 { ghosts[i].state = 5; ghosts[i].t = 0 }
        switch ghosts[i].state {
        case 0:
            ghosts[i].x = px; ghosts[i].my = pmy; ghosts[i].z = playerZ; ghosts[i].groundZ = playerZ
            ghosts[i].facingLeft = player.facingLeft
            if active, ghosts[i].timer > 0, ghosts[i].timer % ghosts[i].period == 0, grounded, !playerDead {
                ghosts[i].x += ghosts[i].facingLeft ? 30 : -30
                ghosts[i].state = 1; ghosts[i].t = 0; ghosts[i].hit = false
                Sfx.playSound(0x41)
                GameLog.log("GHOST materialise puzzle=\\(ghosts[i].puzzle) period=\\(ghosts[i].period) pos=(\\(Int(ghosts[i].x)),\\(Int(pmy))) stage=MAP004")
            }
        case 1:
            ghosts[i].t += 1
            if ghosts[i].t > 58 {
                if abs(pmy - ghosts[i].my) > 30 || playerZ < ghosts[i].z - 20 || playerZ > ghosts[i].z + 50 {
                    ghosts[i].state = 5; ghosts[i].t = 0; ghosts[i].timer = ghosts[i].period - 2
                } else if px < ghosts[i].x - 90 {
                    ghosts[i].state = 3; ghosts[i].t = 0; ghosts[i].facingLeft = true
                } else if px > ghosts[i].x + 90 {
                    ghosts[i].state = 3; ghosts[i].t = 0; ghosts[i].facingLeft = false
                } else {
                    ghosts[i].state = 2; ghosts[i].t = 0
                }
            }
        case 2:
            let t = ghosts[i].t
            if t < Self.jumpDZ.count { ghosts[i].z += Self.jumpDZ[t] }
            if t < Self.jumpDZ.count, Self.jumpDZ[t] < 0 { ghostScan(i, dmg: 8, pmy: pmy) }
            ghosts[i].t += 1
            if ghosts[i].t > 30 { ghosts[i].state = 0; if ghosts[i].hit { ghosts[i].timer = 1 } }
        case 3:
            ghosts[i].x += ghosts[i].facingLeft ? -4 : 4
            ghosts[i].t += 1
            if ghosts[i].x < viewX - 20 || ghosts[i].x > viewX + size.width + 20 {
                ghosts[i].state = 0
            } else if ghosts[i].facingLeft ? (ghosts[i].x - 54 < px) : (ghosts[i].x + 54 > px) {
                ghosts[i].state = 4; ghosts[i].t = 0
            }
        case 4:
            ghosts[i].x += ghosts[i].facingLeft ? -5 : 5
            if ghosts[i].t >= 5, ghosts[i].t <= 13 { ghostScan(i, dmg: 12, pmy: pmy) }
            ghosts[i].t += 1
            if ghosts[i].t > 51 { ghosts[i].state = 0; if ghosts[i].hit { ghosts[i].timer = 1 } }
        default:   // 5 dematerialise
            ghosts[i].t += 1
            if ghosts[i].t > 58 { ghosts[i].state = 0 }
        }
        drawGhost(i)
    }

    private func ghostScan(_ i: Int, dmg: Int, pmy: CGFloat) {
        guard !ghosts[i].hit, !playerDead, invuln == 0, godTimer == 0,
              abs(ghosts[i].x - px) < 36, abs(ghosts[i].my - pmy) < 16 else { return }
        ghosts[i].hit = true; ghosts[i].hold = dmg == 8 ? 4 : 8
        hurtPlayer(dmg)
        GameLog.log("GHOST hit dmg=\\(dmg) stage=MAP004")
    }

    private func drawGhost(_ i: Int) {
        let g = ghosts[i]
        let frame: Int
        switch g.state {
        case 1: frame = 39 + min(g.t, 58)
        case 2: frame = g.t < 10 ? 24 : min(15 + g.t, 37)
        case 3: frame = g.t % 23
        case 4: frame = 137 + min(g.t, 51)
        case 5: frame = 98 - min(g.t, 58)
        default: frame = 23
        }
        g.node.facingLeft = g.facingLeft
        g.node.show(frame)
        g.node.position = CGPoint(x: g.x, y: sceneY(g.my) + (g.z - g.groundZ))
        g.node.zPosition = 2000 - sceneY(g.my)
    }

    // v4.193: MAP000 ControlEvent3 + ControlEvent4 dialog cutscenes.
    // Exe evidence (file = symbols.json addr + 0x36600):
    // ControlEvent3: createObjects0 (file 0x514B0) creates it with
    // EnemyInfo indices (38, 39) (call file 0x51CD3) only while DS:0x7ae0
    // == 1 (Stage1SAVE+0x1c, check file 0x51C72); otherwise the else branch
    // builds a StageGate variant + the plain ControlCondens pair at
    // (2984,950)/(3096,950) (calls file 0x51D91/0x51DCD). Ctor (file
    // 0xB5170): trigger rect x 2905..3150, y 920..1000 (+0x2b/+0x33/
    // +0x2f/+0x37), view target (2878,660) (+0x3b/+0x3f), talk frame
    // 340 (+0x15); while DS:0x7ae1 (+0x1d) == 0 it pre-spawns the Condens
    // pair and starts in state 6 (fight), else state 1 (dialog). Process
    // (file 0xB5270): 1 wait for a grounded player in the rect, swap in
    // the event stand/walk handlers; 2 auto-walk to (3045,980), counter
    // 25 -> 3; 3 wait for arrival + 6 ticks; 4 pan the view 1 px/tick to
    // (2878,660), then counter 1 = EffectPang pair at the Condens spots
    // (frame 556), counter 25 = spawn Condens (2984,950)/(3096,950) in
    // frozen state 0x10; dialog pages (+0x22) 340..352 / 355..364
    // (TALK1X, show file 0xB5B70 at (138,115)/(180,155), typewriter
    // counter/5, advance Enter/P1AT/P2AT with counter > 75), page 2 sets
    // the player pose 0x56 and goes to 5; 5 restore handlers, activate
    // the pair (state 9), clear DS:0x7ae1 (file 0xB5A99), state 6;
    // 6 wait for EnemyInfo[38]/[39] to clear, clear DS:0x7ae0 (file
    // 0xB5AEA), create the plain ControlCondens respawn pair, delete.
    // ControlEvent4: createObjects0 creates it with EnemyInfo index 101
    // (call file 0x514FE) only while DS:0x7ad9 == 1 (Stage1SAVE+0x15,
    // check file 0x514E1); else a plain ExpCondenser(1446,1096) remnant
    // variant (call file 0x51544). Ctor (file 0xB5C20) always builds the
    // ExpCondenser(1446,1096): intact variant (item type 0x23 x2, state
    // 0) while DS:0x7ad8 (+0x14) == 1, remnant variant (state 3) once it
    // clears; trigger rect x 1310..1600, y 1115..1200 (+0x2f/+0x37/
    // +0x33/+0x3b), walk target (1420,1151) (+0x3f/+0x43), view target
    // (1295,1000) (+0x4f/+0x53), talk frame 722 (+0x15). Process (file
    // 0xB5D50, state +0x26): 0 wait for the ExpCondenser to explode
    // (+0x1d == 3; the show file 0xB6800 cycles BACKST1 sprites 112..115
    // over it — the trapped motor's "!" bubble); 1 spawn E1_MOTOR
    // (1445,1098) pose 3 (ctor file 0xC8D50, EnemyInfo index 0 — never
    // registered, so the state-11 wait on EnemyInfo[101] passes at once
    // and control returns while the motor flies off); 2 wait until no
    // other actor is on the island (x 1310..1590, y 1000..1204,
    // EnemyOnIsland file 0xB6930); 3 trigger rect + island clear +
    // grounded -> lock; 4 wait 10 ticks, motor pose 2 (rise, frames
    // 760+, then 5/1 walk to (1485,1135), pose 3 idle — E1_MOTOR process
    // file 0xC8E90, jump table file 0xC8E74); 5 auto-walk to (1420,1151);
    // 6 arrival + 8 ticks, face right; 7 pan the view 1 px/tick to
    // (1295,1000); 8 wait for the motor at (1485,1135), face left;
    // 9 dialog pages 410..418/420..435/437..450/452..468/470..476
    // (show at (86,117)/(148,165), advance counter > 100, motor pose 4
    // on page 0, pose 3 + player pose 0x55 on page 4); 10 motor pose 6
    // (fly away and delete off-screen); 11/12 restore handlers, clear
    // DS:0x7ad9 (file 0xB67EF), delete. ExpCondenser (ctor file 0x5D120,
    // process file 0x5D1D0, show file 0x5D4A0, setAttacked file 0x5D580):
    // HP 50 (+0x30), drawn as BACKST1 sprites 53/54/55 at
    // (1416,1047)/(1437,1046)/(1458,1046) (slot 14 = BACKST1, loadStage0
    // file 0x12A2AB); on death it explodes (playSound 0x11, EffectPang
    // pair frame 604), leaves Backobj remnants 51/52 (port draws them
    // at (1411,1074)/(1448,1078), coincident with the broken shell
    // baked into MAP000.png — v4.260; the earlier y1104 reading drew a
    // second shell 30px below it), drops createItem type 0x23 =
    // ItemSpeedGlove1 x2
    // (createItem file 0x5BCB0) and clears *flagPtr = DS:0x7ad8 (file
    // 0x5D47D). The port previously had neither event nor the condenser
    // (the _spawns.json ControlCondens/ExpCondenser rows are filtered out
    // as non-enemy kinds), so the pair/condenser simply never appeared.
    private var map000Ev3Stage = 0   // persisted: 0 dialog, 1 fight, 2 done (plain respawn pair)
    private var ev3Phase = -1        // -1 off, 0 armed, 1 walk, 2 wait, 3 pan, 4 pang/spawn wait, 5 dialog, 6 fight
    private var ev3T = 0
    private var ev3Spawned = false   // the tag-12 Condens pair exists (pending or alive)
    private var map000Ev4Done = false        // persisted: DS:0x7ad9 clear
    private var map000CondenserDone = false  // persisted: DS:0x7ad8 clear
    private var ev4Phase = -1        // -1 off, 0 condenser intact, 1 island wait, 2 armed, 3 wait, 4 walk, 5 wait, 6 pan, 7 motor walk, 8 dialog, 9 fly-off
    private var ev4T = 0
    private var condenserNodes: [ActorNode] = []
    private var condenserHP = 50
    private var condenserBubble: ActorNode?   // BACKST1 112..115 over the intact condenser (show file 0xB6800)
    private var e1MotorNode: ActorNode?
    private var e1MotorState = 0, e1MotorT = 0
    private var e1MotorX: CGFloat = 1445, e1MotorY: CGFloat = 1098, e1MotorLift: CGFloat = 0

    /// Spawn one tag-12 Condens of the ControlEvent3 pair (HP 32 / gems 2 /
    /// speeds 128/64, ctor file 0xC5130 args) at once; frozen = the exe
    /// state 0x10 pose during the dialog (bs 0x10, stepped by stepMap000Events).
    private func spawnEv3Condens(x: CGFloat, frozen: Bool) {
        guard let k = cfg?.enemies["Condens"] else { return }
        let node = ActorNode(set: k.set); addChild(node); nextID += 1
        enemies.append(Enemy(id: nextID, kind: "Condens", node: node, state: Combat.State(hp: 32), x: x, y: sceneY(950), strong: false))
        enemies[enemies.count - 1].s60 = 128; enemies[enemies.count - 1].s64 = 64
        enemies[enemies.count - 1].gem = 2; enemies[enemies.count - 1].tag = 12
        if frozen { enemies[enemies.count - 1].bs = 0x10; enemies[enemies.count - 1].fr = 80 }
        initEnemyZ(enemies.count - 1)
        node.position = CGPoint(x: x, y: sceneY(950)); node.zPosition = 2000 - sceneY(950)
        node.facingLeft = x > 3045
        node.show(80)
    }

    /// The plain ControlCondens respawn pair (createObjects0 else branch /
    /// ControlEvent3 state 6): counter-0 controls, so the v4.170 chain
    /// timers arm at once and the first Condens arrive 15001 ticks in —
    /// but on a stage entry the exe controls also start at counter 0, and
    /// the port's stageSpawns convention spawns on approach, so the pair
    /// is proximity-spawned once (ev3Spawned) and chained after that.
    private func stepEv3PlainPair() {
        guard !ev3Spawned, abs(px - 3040) < 420, abs(sceneY(py) - 950) < 260 else { return }
        ev3Spawned = true
        for x in [2984, 3096] as [CGFloat] {
            spawnEv3Condens(x: x, frozen: false)
            respawnTimers.append((cls: "Condens", x: x, y: sceneY(950), sp: [128, 64], hp: 32, gem: 2, patrolLo: 0, patrolHi: 0, t: 15001))
        }
        GameLog.log("EV3 plain ControlCondens pair spawn stage=MAP000")
    }

    /// ExpCondenser(1446,1096) nodes: intact sprites 53/54/55, or the
    /// Backobj remnants 51/52 once exploded (process file 0x5D1D0 state 3).
    private func buildCondenser() {
        for n in condenserNodes { n.removeFromParent() }; condenserNodes = []
        condenserBubble?.removeFromParent(); condenserBubble = nil
        guard stage == "MAP000" else { return }
        let parts: [(Int, CGFloat, CGFloat)] = map000CondenserDone
            ? [(51, 1411, 1074), (52, 1448, 1078)]   // v4.260: was y1104, a second shell 30px below the baked one
            : [(53, 1416, 1047), (54, 1437, 1046), (55, 1458, 1046)]
        for (spr, x, y) in parts {
            let n = ActorNode(set: "BACKST1"); n.showSprite(spr)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(1096)
            addChild(n); condenserNodes.append(n)
        }
        if !map000CondenserDone, !map000Ev4Done {
            let n = ActorNode(set: "BACKST1"); n.showSprite(112)
            n.position = CGPoint(x: 1480, y: sceneY(1041)); n.zPosition = 2000 - sceneY(1041)
            addChild(n); condenserBubble = n
        }
    }

    /// Player attack scan vs the intact ExpCondenser (setAttacked file
    /// 0x5D580: HP 50, death -> state 2 explosion). Called from
    /// applyPlayerHits next to hitRocks.
    private func hitCondenser(hx: CGFloat, hy: CGFloat, dmg: Int, scanKey: Int = 0) {
        guard stage == "MAP000", !map000CondenserDone, ev4Phase == 0,
              !hitThisAttack.contains(2_000_000 * 10 + scanKey),
              abs(hx - 1446) <= 44, abs(sceneY(py) - 1096) <= 26,
              hy >= sceneY(1096) - 24, hy <= sceneY(1096) + 70 else { return }
        hitThisAttack.insert(2_000_000 * 10 + scanKey)
        condenserHP -= dmg
        for n in condenserNodes { n.flash() }
        GameLog.log("EV4 condenser hit dmg=\(dmg) hp=\(condenserHP) stage=MAP000")
        guard condenserHP <= 0 else { Sfx.playSound(4); return }   // v4.263: HITS (setAttacked file 0x5D580)
        // Explosion (process state 2, file 0x5D214): sound 0x11, pang pair
        // frame 604, remnants + ItemSpeedGlove1 x2, DS:0x7ad8 cleared.
        Sfx.playSound(0x11)
        for (x, y) in [(1438, 1108), (1451, 1109)] as [(CGFloat, CGFloat)] {
            let n = ActorNode(set: "ITEM17"); n.show(604)
            n.position = CGPoint(x: x, y: sceneY(y)); n.zPosition = 2000 - sceneY(y)
            addChild(n); pangs.append((n, 0))
        }
        map000CondenserDone = true; autoSave()
        buildCondenser()
        dropItem("ItemSpeedGlove1", n: 2, x: 1446, y: sceneY(1096))
        if ev4Phase == 0 { spawnE1Motor(); ev4Phase = 1; ev4T = 0 }
        GameLog.log("EV4 condenser exploded, E1_MOTOR out stage=MAP000")
        onStatus?("Something came out")
    }

    /// E1_MOTOR(1445,1098) pose 3 (ControlEvent4 state 1, file 0xB5E28).
    private func spawnE1Motor() {
        guard e1MotorNode == nil else { return }
        // v4.256: E1_MOTOR frames 760..967 live in HQE1X, not MOTORX.
        // The port used MOTORX (the enemy Motor set, same frame count
        // range), whose 869..884 idle is a dizzy gear orbiting the head
        // with an empty frame 876 — the rescued helicopter looked
        // broken apart (rotor detached, body tilting, blinking out).
        // HQE1X 760..967 is the assembled helicopter, rotor spinning
        // on top, no empty frames (verified by rendering both sets).
        let n = ActorNode(set: "HQE1X"); addChild(n); e1MotorNode = n
        e1MotorState = 3; e1MotorT = 0; e1MotorX = 1445; e1MotorY = 1098; e1MotorLift = 0
        n.facingLeft = true   // ctor +0x14 = 1 (file 0xC8DC1)
        stepE1Motor()
        GameLog.log("EV4 E1_MOTOR spawn pos=(1445,1098) stage=MAP000")
    }

    /// One tick of E1_MOTOR (process file 0xC8E90): 1 walk to (1485,1135)
    /// frame 960 + (t/8) % 8, 2 rise frame 760 + t % 108 for 107 ticks
    /// then 5, 3 idle frame 869 + t % 16, 4 frame 886 + t % 48, 5 frame
    /// 935 + t % 24 for 23 ticks then 1, 6 fly up and delete off-screen.
    /// The z bounce tables (DS:0x51e8) become a small lift wobble.
    /// v4.255: the wobble was a sawtooth ((t % 16) * 0.5 rises 0 -> 7.5
    /// over 16 ticks then drops back in ONE tick, ~3.75x/s at 60 ticks)
    /// and the rotor frames advanced every tick (2x the DOS 30Hz rate),
    /// so the rescued motor visibly trembled (user video). The bob is
    /// now a smooth sine over the same 0..7.5 / 40..47.5 range and the
    /// pose frames advance at half rate (DOS presentation speed, like
    /// the v4.233 halfRate presentation scaling); state durations and
    /// the event flow are unchanged.
    private func stepE1Motor() {
        guard let n = e1MotorNode else { return }
        let frame: Int
        // Smooth hover bob, period 32 ticks, amplitude 3.75 around centre.
        let bob = 3.75 + 3.75 * CGFloat(sin(Double(e1MotorT) * Double.pi / 16 - Double.pi / 2))
        switch e1MotorState {
        case 1:
            frame = 960 + (e1MotorT / 8) % 8
            if e1MotorX < 1485 { e1MotorX = min(1485, e1MotorX + 2); n.facingLeft = false }
            else if e1MotorX > 1485 { e1MotorX = max(1485, e1MotorX - 2); n.facingLeft = true }
            if e1MotorY < 1135 { e1MotorY = min(1135, e1MotorY + 1) }
            else if e1MotorY > 1135 { e1MotorY = max(1135, e1MotorY - 1) }
            if e1MotorX == 1485 && e1MotorY == 1135 { e1MotorState = 3; e1MotorT = 0 }
        case 2:
            frame = 760 + (e1MotorT / 2) % 108
            e1MotorLift = min(40, CGFloat(e1MotorT) * 0.4)
            if e1MotorT > 106 { e1MotorState = 5; e1MotorT = 0 }
        case 4:
            frame = 886 + (e1MotorT / 2) % 48
            e1MotorLift = 40 + bob
        case 5:
            frame = 935 + (e1MotorT / 2) % 24
            e1MotorLift = max(0, 40 - CGFloat(e1MotorT) * 2)
            if e1MotorT > 22 { e1MotorState = 1; e1MotorT = 0 }
        case 6:
            frame = 960 + (e1MotorT / 8) % 8
            e1MotorLift += CGFloat(e1MotorT) / 2
            if e1MotorLift > 320 {
                n.removeFromParent(); e1MotorNode = nil; e1MotorState = 0
                GameLog.log("EV4 E1_MOTOR flew off stage=MAP000")
                return
            }
        default:   // 3 idle in/above the condenser
            frame = 869 + (e1MotorT / 2) % 16
            e1MotorLift = bob
        }
        e1MotorT += 1
        n.position = CGPoint(x: e1MotorX, y: sceneY(e1MotorY) + e1MotorLift)
        n.zPosition = 2000 - sceneY(e1MotorY)
        n.show(frame)
    }

    /// EnemyOnIsland (file 0xB6930): any living enemy other than the
    /// E1_MOTOR inside x 1310..1590, y 1000..1204.
    private var islandClear: Bool {
        !enemies.contains { !$0.dead && $0.x > 1310 && $0.x < 1590 && sceneY($0.y) > 1000 && sceneY($0.y) < 1204 }
    }

    /// One tick of ControlEvent3 + ControlEvent4. Returns true while a
    /// cutscene phase (walk/wait/pan/dialog) freezes the world; the
    /// armed/fight/condenser/fly-off phases run alongside normal play.
    private func stepMap000Events() -> Bool {
        guard stage == "MAP000" else { return false }
        var freeze = false
        // ---- ControlEvent4 (runs first: its island is west of Event3) ----
        if ev4Phase >= 0 {
            if ev4Phase >= 3 && ev4Phase <= 8 { invuln = max(invuln, 2) }
            switch ev4Phase {
            case 0:
                // State 0: "!" bubble cycle 112..115 over the condenser
                // (show file 0xB6800; frame = 722 + (counter % 40) / 10).
                ev4T += 1
                condenserBubble?.showSprite(112 + (ev4T % 40) / 10)
            case 1:
                stepE1Motor()
                if islandClear { ev4Phase = 2; ev4T = 0; GameLog.log("EV4 island clear stage=MAP000") }
            case 2:
                stepE1Motor()
                let my = sceneY(py)
                if !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0, px > 1310, px < 1600, my > 1115, my < 1200, islandClear {   // v4.279
                    if Library.frameSet("TALK1X") == nil {
                        // No dialog set in the packs: skip to the fly-off
                        // rather than soft-locking the event flag.
                        GameLog.log("EV4 dialog skipped (TALK1X missing) stage=MAP000")
                        e1MotorState = 6; e1MotorT = 0
                        map000Ev4Done = true; autoSave(); ev4Phase = 9; ev4T = 0
                    } else {
                        ev4Phase = 3; ev4T = 0
                        GameLog.log("EV4 trigger pos=(\(Int(px)),\(Int(my))) stage=MAP000")
                        freeze = true
                    }
                }
            case 3:
                stepE1Motor(); ev4T += 1; freeze = true
                if ev4T > 10 { e1MotorState = 2; e1MotorT = 0; ev4Phase = 4; ev4T = 0 }
            case 4:
                stepE1Motor(); freeze = true
                if autoWalk(to: 1420, sceneY(1151)) { ev4Phase = 5; ev4T = 0 }   // v4.226
            case 5:
                stepE1Motor(); ev4T += 1; freeze = true
                // v4.261: no script camera pan for this dialog. The
                // DOS state 7 pans to view (1295,1000), which lifted
                // the framing up for the conversation and dropped it
                // back after (user correction: the map should stay
                // in the normal down framing the whole time). The
                // follow camera already frames both actors (player
                // auto-walks to x1420, motor waits at x1485) and the
                // bubble is a camera child at a fixed screen offset,
                // so skip straight to the dialog wait.
                if ev4T > 7 { ev4Phase = 7; ev4T = 0 }
            case 7:
                stepE1Motor(); freeze = true
                if e1MotorX == 1485 && e1MotorY == 1135 && e1MotorState == 3 {
                    // v4.259: face each other for the dialog. The DOS
                    // state-8 facing write (comment above) turned the
                    // player AWAY from the motor (player auto-walks to
                    // x1420, motor waits at x1485, so facing left is
                    // back-to-back — user screenshot), and the motor
                    // arrived walking east so it also faced away.
                    player.facingLeft = e1MotorX < px
                    e1MotorNode?.facingLeft = px < e1MotorX
                    ev4Phase = 8; ev4T = 0
                    startDialog("MAP000_EV4", force: true)
                    GameLog.log("EV4 dialog start stage=MAP000")
                }
            case 8:
                // Motor pose 4 on page 0, pose 3 on the player page
                // (process file 0xB655B/0xB66C0).
                if dialogActive {
                    player.facingLeft = e1MotorX < px   // v4.259: keep facing each other all dialog
                    e1MotorNode?.facingLeft = px < e1MotorX
                    let want = dlgIdx >= 4 ? 3 : 4
                    if e1MotorState != want { e1MotorState = want; e1MotorT = 0 }
                    stepE1Motor(); stepDialog(); freeze = true
                } else {
                    // States 10-12: motor flies off, DS:0x7ad9 cleared,
                    // control restored at once (EnemyInfo[101] was never
                    // registered — ctor index 0, file 0xB5E47).
                    e1MotorState = 6; e1MotorT = 0
                    // v4.261: no camOverride was ever set (see phase
                    // 5), so there is nothing to release or pan back
                    // — the follow camera never left normal framing.
                    enterStand(); idleTick = 0
                    map000Ev4Done = true; autoSave()
                    ev4Phase = 9; ev4T = 0
                    GameLog.log("EV4 done, control restored stage=MAP000")
                }
            default:   // 9: fly-off alongside normal play
                stepE1Motor()
                if e1MotorNode == nil { ev4Phase = -1 }
            }
        }
        // ---- ControlEvent3 ----
        if ev3Phase >= 0 {
            if ev3Phase >= 1 && ev3Phase <= 5 { invuln = max(invuln, 2) }
            switch ev3Phase {
            case 0:
                if map000Ev3Stage == 2 { stepEv3PlainPair() }
                else if map000Ev3Stage == 1 {
                    // Ctor state 6: the pair is already out; proximity-
                    // spawn it once (port convention) and watch the fight.
                    if !ev3Spawned, abs(px - 3040) < 420, abs(sceneY(py) - 950) < 260 {
                        ev3Spawned = true
                        spawnEv3Condens(x: 2984, frozen: false)
                        spawnEv3Condens(x: 3096, frozen: false)
                        GameLog.log("EV3 fight pair spawn (re-entry) stage=MAP000")
                    }
                    ev3Phase = 6
                } else {
                    let my = sceneY(py)
                    if !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0, px > 2905, px < 3150, my > 920, my < 1000 {   // v4.279
                        if Library.frameSet("TALK1X") == nil {
                            GameLog.log("EV3 dialog skipped (TALK1X missing) stage=MAP000")
                            map000Ev3Stage = 1; autoSave(); ev3Phase = 6
                        } else {
                            ev3Phase = 1; ev3T = 0
                            GameLog.log("EV3 trigger pos=(\(Int(px)),\(Int(my))) stage=MAP000")
                            freeze = true
                        }
                    }
                }
            case 1:
                freeze = true; ev3T += 1
                if autoWalk(to: 3045, sceneY(980)) { ev3Phase = 2; ev3T = 0 }   // v4.226
                if ev3T > 600 { ev3Phase = 2; ev3T = 0 }   // walk safety, exe A_WalkEvent always arrives
            case 2:
                freeze = true; ev3T += 1
                if ev3T > 6 { ev3Phase = 3; ev3T = 0; camOverride = camBase }
            case 3:
                // State 4 sub 0: pan to view (2878,660); floor z 475 here,
                // so screen row = map y - 173 and the centre is map
                // (3038,933). v4.221: exact centre, no map-edge clamp —
                // the guards (2984/3096) flank the player (3045) around
                // it and the bubble tail points at the left guard.
                freeze = true
                if panCamera(to: CGPoint(x: 3038, y: sceneY(933)), speedX: 1, speedY: 1) { ev3Phase = 4; ev3T = 0 }
            case 4:
                freeze = true; ev3T += 1
                if ev3T == 1 {
                    for x in [2984, 3096] as [CGFloat] {
                        let n = ActorNode(set: "ITEM17"); n.show(556)
                        n.position = CGPoint(x: x, y: sceneY(950)); n.zPosition = 2000 - sceneY(950)
                        addChild(n); pangs.append((n, 0))
                    }
                }
                if ev3T >= 25 {
                    ev3Spawned = true
                    spawnEv3Condens(x: 2984, frozen: true)
                    spawnEv3Condens(x: 3096, frozen: true)
                    ev3Phase = 5; ev3T = 0
                    startDialog("MAP000_EV3", force: true)
                    GameLog.log("EV3 dialog start stage=MAP000")
                }
            case 5:
                freeze = true
                if dialogActive { stepDialog() }
                else {
                    // State 5: activate the pair (state 9), DS:0x7ae1
                    // cleared, control restored.
                    for i in enemies.indices where enemies[i].tag == 12 { enemies[i].bs = 0; enemies[i].fr = nil }
                    camOverride = nil; enterStand(); idleTick = 0
                    if map000Ev3Stage == 0 { map000Ev3Stage = 1; autoSave() }
                    ev3Phase = 6; ev3T = 0
                    GameLog.log("EV3 dialog done, fight stage=MAP000")
                }
            default:   // 6: fight alongside normal play (state 6)
                if !ev3Spawned, abs(px - 3040) < 420, abs(sceneY(py) - 950) < 260 {
                    ev3Spawned = true
                    spawnEv3Condens(x: 2984, frozen: false)
                    spawnEv3Condens(x: 3096, frozen: false)
                    GameLog.log("EV3 fight pair spawn stage=MAP000")
                }
                if ev3Spawned, !enemies.contains(where: { $0.tag == 12 && !$0.dead }) {
                    map000Ev3Stage = 2; autoSave()
                    ev3Phase = 0; ev3Spawned = false   // plain respawn pair from here (stepEv3PlainPair)
                    GameLog.log("EV3 fight clear, plain pair armed stage=MAP000")
                    onStatus?("The way is open")
                }
            }
        }
        return freeze
    }

    private func glassOverrides() -> [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] {
        guard stage == "MAP003EV" else { return [] }
        var out: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
        for r in 0..<7 { for c in 0..<9 where Self.glassPattern[r][c] != 0 && !glassBroken.contains(r * 9 + c) {
            out.append((x0: 32 + 64 * c, y0: 140 + 40 * r, x1: 64 + 64 * c, y1: 164 + 40 * r, h: 600, mask: false))
        } }
        return out
    }
    private func stepGlassRoom() {
        guard stage == "MAP003EV", !playerDead else { return }
        if glassSparkT >= 0 {
            glassSparkT += 1
            for n in glassSparkNodes { n.show(556 + glassSparkT / 4 % 7) }
            if glassSparkT > 28 { for n in glassSparkNodes { n.removeFromParent() }; glassSparkNodes = []; glassSparkT = -1 }
        }
        if glassFadeT >= 0 { glassFadeT -= 1; overlay(.black, max(0, CGFloat(glassFadeT) / 40 * 0.85)) }
        let my = sceneY(py)
        if !glassDone, jumpT < 0, px > 286, px < 336, my > 101, my < 140 {
            glassDone = true
            px = 1430; py = sceneY(390); spawnPoint = CGPoint(x: px, y: py)
            if let f = floorMap { let h = f.z(Int(px), 390); zAbs = f.isReal(h) ? CGFloat(h) : 600 }
            glassFadeT = 40; overlay(.black, 0.85)
            GameLog.log("GLASS goal -> teleport (1430,390) stage=MAP003EV")
            onStatus?("Event room")
            startEvEvent()
            return
        }
        let air = heights ? zAbs > 600 : (jumpT >= 0 || fallT >= 0 || pz > 0)
        if air, !glassAir, !glassBroken.isEmpty { glassBroken = []; applyOverrides() }
        if glassAir, !air, jumpT < 0 {
            let c = Int((px - 32) / 64), r = Int((my - 140) / 40)
            if c >= 0, c < 9, r >= 0, r < 7, px >= CGFloat(32 + 64 * c), px < CGFloat(64 + 64 * c), my >= CGFloat(140 + 40 * r), my < CGFloat(164 + 40 * r) {
                let v = Self.glassPattern[r][c]
                if v != 0, (c, r) != glassCell {
                    if v == glassExpect {
                        Sfx.playSound(98)
                        glassExpect = glassExpect == 2 ? 3 : glassExpect == 3 ? 1 : 2
                        for n in glassSparkNodes { n.removeFromParent() }; glassSparkNodes = []
                        for (dc, dr) in [(1,0),(-1,0),(0,1),(0,-1),(1,1),(1,-1),(-1,1),(-1,-1)] {
                            let nc = c + dc, nr = r + dr
                            guard nc >= 0, nc < 9, nr >= 0, nr < 7, Self.glassPattern[nr][nc] != 0 else { continue }
                            let n = ActorNode(set: "ITEM17"); n.show(556)
                            n.position = CGPoint(x: CGFloat(48 + 64 * nc), y: sceneY(CGFloat(152 + 40 * nr)))
                            n.zPosition = 3000; addChild(n); glassSparkNodes.append(n)
                        }
                        glassSparkT = 0
                        GameLog.log("GLASS ok cell=(\(c),\(r)) colour=\(v) next=\(glassExpect)")
                    } else {
                        glassBroken.insert(r * 9 + c); applyOverrides()
                        GameLog.log("GLASS break cell=(\(c),\(r)) colour=\(v) expect=\(glassExpect)")
                    }
                }
                glassCell = (c, r)
            }
        }
        glassAir = air
        stepEvEvent()
    }
    /// v4.188: MAP003 cutscene chain (createObjects3, file 0x55A60): DS:0x7b2c ->
    /// ControlEvent3_1, else DS:0x7b2d -> ControlEvent3_2, else DS:0x7b2e ->
    /// KeyDisk 62; DS:0x7b2f == 0 && DS:0x7b30 -> ControlEvent3_3; DS:0x7b30 == 0
    /// && DS:0x7b31 -> KeyDisk 63; DS:0x7b2f -> ControlEvent3OpenDoor. Each event
    /// clears its own flag at the end (Event3_1 file 0xC1D54, Event3_2 file
    /// 0xC3640, Event3_3 file 0xC431E + EffectRainServer ctor file 0x58FB0).
    /// Triggers: Event3_1 player rect x1270..1500, y856..951 grounded (ctor fields
    /// +0x3b..+0x47, process file 0xC0AA0); Event3_2 rect x1316..1533, y855..952
    /// (process file 0xC2030); Event3_3 starts ~5 ticks after stage entry with no
    /// rect (process file 0xC38B0 state 0). Actors: Event3_1 E3_CONDENSER
    /// (1487,858) + 2x ControlSummonBoltCommander; Event3_3 E3_CAP (1115,1074),
    /// E3_BOLT (1110,1100), E3_DISK (1110,1055). Port: dialog tables above, actor
    /// nodes idle during dialog, chain persisted as map003EventStage.
    /// v4.230 (P6): 2px/tick camera pan to the actor framing + rain
    /// after Event3_3 (poses still approximate).
    private func stepMap003Events() {
        guard stage == "MAP003", !playerDead else { return }
        if map003PendingEvent != 0 {
            if !dialogActive {
                let done = map003PendingEvent; map003PendingEvent = 0
                if done != 1 { for n in map003Actors { n.removeFromParent() }; map003Actors = [] }   // v4.283 (D): NPC stays through the Bolt fight; vanishes after E2
                map003EventStage = max(map003EventStage, done)
                GameLog.log("MAP003 event\(done) done chain=\(map003EventStage)")
                camOverride = nil; cutscenePanTarget = nil   // v4.230 (P6): follow resumes
                if done == 4 { onStatus?("Rain..."); rainActive = true }   // EffectRainServer
                autoSave()
            }
            return
        }
        guard !dialogActive, jumpT < 0 else { return }
        let my = sceneY(py)
        func start(_ n: Int, _ key: String, _ actors: [(CGFloat, CGFloat, Int)]) {
            map003PendingEvent = n
            // v4.230 (P6): pan 2px/tick to the actor-group framing
            if let a = actors.first {
                camOverride = camBase
                cutscenePanTarget = CGPoint(x: a.0 - 40, y: sceneY(a.1 + 42))
            }
            if map003Actors.isEmpty { for a in actors { let node = ActorNode(set: "E3CHARDX"); node.show(a.2); node.position = CGPoint(x: a.0, y: sceneY(a.1)); node.zPosition = 2000 - sceneY(a.1); addChild(node); map003Actors.append(node) } }   // v4.283: E2 reuses the NPC node kept from E1
            GameLog.log("MAP003 event\(n) start pos=(\(Int(px)),\(Int(my)))")
            startDialog(key, force: true)
        }
        switch map003EventStage {
        case 0 where px > 1270 && px < 1500 && my > 856 && my < 951:
            // v4.283 (D): ControlEvent3_1 ctor Bolt commanders (1426,876)/(1377,859), tag 25.
            spawnNow283("Bolt1", 1426, 876, [192, 90], nil, 0, 25)
            spawnNow283("Bolt1", 1377, 859, [192, 90], nil, 0, 25)
            start(1, "MAP003_E1", [(1487, 858, 1000)])
        case 1 where px > 1316 && px < 1533 && my > 855 && my < 952 && !enemies.contains(where: { $0.tag == 25 && !$0.dead }) && !pending.contains(where: { $0.tag == 25 }):
            // v4.283 (D): E2 only after the Bolt fight (exe state 8 waits both EnemyInfo clear)
            start(2, "MAP003_E2", [(1487, 858, 1000)])
        case 3:
            map003EventT += 1
            if map003EventT > 5 { map003EventT = 0; start(4, "MAP003_E3", [(1115, 1074, 0), (1110, 1100, 750), (1110, 1055, 500)]) }
        default: break
        }
    }
    /// v4.187: Event3control1 (ctor file 0xF57C0) creates E3_CAP (1127,349),
    /// E3_MOTOR (1118,308), E3_DISK (1345,338), E3_BOLT (1287,310),
    /// E3_CONDENSER (1151,327), E3_OldMan (1210,326, only if DS:0x7ad2 == 0);
    /// process (file 0xF5A10) states 1..17 run the TALK3VX dialog with actor
    /// choreography, then state 15 walks each actor to (1146,333) in state 0x22,
    /// state 16 waits for all actor ids to clear, state 17 opens floor
    /// x1072 y328..392 (height 999) and spawns Control2EventStage3 (ctor file
    /// 0xF8C10: Nut1 x2 + Trans1 x2 + 2x ControlSummonBoltCommander, all at
    /// (1428,380)); its process (file 0xF8DA0) sets DS:0x8c45 = 1 once every
    /// spawned id is dead and counter > 200, and playStage3Event (file 0xF3A70)
    /// then returns NextStage 6 (MAP003) with DS:0x7b2f = 0. Port: actors are
    /// E3CHARDX nodes (frame bases approximated per actor, choreography reduced
    /// to idle during dialog + walk-off), dialog is the MAP003EV table above,
    /// fight spawns via pending (v4.198: real Bolt1 commanders, was Disc1),
    /// win returns to MAP003 at (1110,1050).
    private func startEvEvent() {
        evPhase = 1; evT = 0
        let defs: [(CGFloat, CGFloat, Int)] = [(1127,349,0),(1118,308,250),(1345,338,500),(1287,310,750),(1151,327,1000),(1210,326,1250)]
        for d in defs {
            let n = ActorNode(set: "E3CHARDX"); n.show(d.2)
            n.position = CGPoint(x: d.0, y: sceneY(d.1)); n.zPosition = 2000 - sceneY(d.1)
            addChild(n); evActors.append((n, d.0, d.1, d.2))
        }
        GameLog.log("EV3 event start actors=\(evActors.count) stage=MAP003EV")
        camOverride = camBase   // v4.230 (P6): pan to the actor group
        cutscenePanTarget = CGPoint(x: 1280, y: sceneY(340))
        startDialog("MAP003EV", force: true)
    }
    private func stepEvEvent() {
        guard evPhase > 0 else { return }
        evT += 1
        switch evPhase {
        case 1:
            for a in evActors { a.node.show(a.base + evT / 4 % 20) }
            if !dialogActive { evPhase = 2; evT = 0; GameLog.log("EV3 dialog done, actors leave") }
        case 2:
            var allGone = true
            for i in evActors.indices {
                let dx: CGFloat = 1146 - evActors[i].x, dy: CGFloat = 333 - evActors[i].y
                if abs(dx) > 2 || abs(dy) > 2 {
                    allGone = false
                    evActors[i].x += max(-2, min(2, dx)); evActors[i].y += max(-1, min(1, dy))
                    evActors[i].node.position = CGPoint(x: evActors[i].x, y: sceneY(evActors[i].y))
                    evActors[i].node.show(evActors[i].base + evT / 4 % 20)
                }
            }
            if allGone || evT > 300 {
                for a in evActors { a.node.removeFromParent() }; evActors = []
                evPhase = 3; evT = 0
                pending.append((1, "Nut1", 1428, sceneY(380), [64, 40], nil, 0, 9, 0, 0, false))
                pending.append((30, "Nut1", 1428, sceneY(380), [64, 40], nil, 0, 9, 0, 0, false))
                pending.append((60, "Trans1", 1428, sceneY(380), [192, 128], nil, 0, 9, 0, 0, false))
                pending.append((90, "Trans1", 1428, sceneY(380), [192, 128], nil, 0, 9, 0, 0, false))
                pending.append((120, "Bolt1", 1428, sceneY(380), [192, 90], nil, 0, 9, 0, 0, false))   // v4.198: Control2EventStage3 bolt commanders (was Disc1 approximation)
                pending.append((150, "Bolt1", 1428, sceneY(380), [192, 90], nil, 0, 9, 0, 0, false))
                camOverride = nil; cutscenePanTarget = nil   // v4.230 (P6)
                GameLog.log("EV3 fight start spawns=6 stage=MAP003EV")
                onStatus?("Fight!")
            }
        case 3:
            if evT > 200, pending.isEmpty, !enemies.contains(where: { $0.tag == 9 && !$0.dead }) {
                evPhase = 4
                if map003EventStage < 3 { map003EventStage = 3 }   // v4.188: playStage3Event clears DS:0x7b2f -> Event3_3 next MAP003 entry
                arrivedFromCode = 11; arrivedStartPoint = 3; carry = true   // v4.222: playStage3Event StartPoint 3
                GameLog.log("EV3 fight won -> MAP003 code=6")
                stage = "MAP003"; onStageChange?("MAP003")
            }
        default: break
        }
    }

    /// v4.160: MAP007 -> MAPOCK exit (exe Control2Stage7, ctor file 0x10C090, process file 0x1326C0;
    /// created unconditionally by createObjects7, inline ctor file 0x10BCCB, alloc 0xd, added to the
    /// DS:0x7d2c list). State byte +0xc, counter +0x4. State 0: either live player (CPUIsLive
    /// DS:0x7a89 / FANIsLive DS:0x7a8a) inside x [1624,1688), map y [928,952) with z (+0x2d) < 680
    /// -> state 1 + getPalette (file 0x38AD0, snapshots the VGA palette into DS:0x6d68 for the fade).
    /// The platform under the rect is floor height 616 (FLOOR7), so standing triggers and only a
    /// jump apex (z >= 680) does not. State 1: ViewY (DS:0x5d76, DOS view top in map coords) +=
    /// counter/2 per tick while < 858, clamped to 858, counter++; on reaching 858 -> state 2,
    /// counter = 0, EffectQuake(2) spawned (ctor file 0x58C70, call file 0x1327F0). State 2: ViewY
    /// pinned to 858, counter++; counter > 60 -> fadeInOutBlack(160 - counter) (file 0x38B10 scales
    /// the snapshot palette by arg/100, so 99 -> 0 over counters 61..160); counter > 159 ->
    /// NextStage (DS:0x7ab8) = 15 (MAPOCK) and the object deletes itself (returns 0). No player
    /// lock, no sound, no other side effects in any state — the world keeps running and the player
    /// can walk away; the sequence runs to completion regardless.
    /// Port adaptations: the DOS view top is derived from the follow camera at the trigger tick
    /// (viewY = mapH - camBase.y - 100, the DOS 200-tall half-height, as in the v4.153 HQ pans) and
    /// camOverride then holds the camera x frozen at its trigger value while y follows the exe
    /// formula (centre map y = viewY + 100); the 480x270 viewport therefore shows 35 px more above
    /// and below the DOS 320x200 view. The exe's scroll-follow could still move ViewX/ViewY if the
    /// player walks during the sequence — the port pins both (state 2 pins ViewY in the exe too).
    /// Player z is approximated: heights mode zAbs is the exe +0x2d directly; otherwise floor
    /// height at the player + jump offset pz. The palette fade is the black overlay at
    /// alpha = 1 - (160 - counter)/100. Transition reuses the gate pattern (arrivedFromCode 12 =
    /// MAP007, carry), so MAPOCK entry (player (165,169), entry drop, dialog) is the existing path.
    private var stage7ExitState = 0   // exe +0xc (0 armed, 1 view rise, 2 quake/fade)
    private var stage7ExitT = 0       // exe +0x4 counter
    private var stage7ViewY: CGFloat = 0   // exe DS:0x5d76 (DOS view top, map coords)
    private var stage7CamX: CGFloat = 0    // camera centre x frozen at the trigger tick
    private func stepStage7Exit() {
        guard stage == "MAP007" else { return }
        switch stage7ExitState {
        case 0:
            let my = sceneY(py)
            guard !playerDead, px >= 1624, px < 1688, my >= 928, my < 952 else { return }
            let floorZ = floorMap.map { $0.z(Int(px), Int(my)) } ?? 0
            let exeZ = heights ? zAbs : (floorMap?.isReal(floorZ) == true ? CGFloat(floorZ) : 0) + pz
            guard exeZ < 680 else { return }
            stage7ExitState = 1; stage7ExitT = 0
            stage7CamX = camBase.x
            stage7ViewY = mapH - camBase.y - 100
            camOverride = CGPoint(x: stage7CamX, y: sceneY(stage7ViewY + 100))
            GameLog.log("STAGE7EXIT trigger pos=(\(Int(px)),\(Int(my))) z=\(Int(exeZ)) viewY=\(Int(stage7ViewY)) stage=MAP007")
        case 1:
            if stage7ViewY < 858 { stage7ViewY += CGFloat(stage7ExitT / 2) }
            if stage7ViewY > 858 { stage7ViewY = 858 }
            stage7ExitT += 1
            camOverride = CGPoint(x: stage7CamX, y: sceneY(stage7ViewY + 100))
            if stage7ViewY == 858 {
                stage7ExitState = 2; stage7ExitT = 0
                startQuake(2)   // EffectQuake(2), call file 0x1327F0
                GameLog.log("STAGE7EXIT viewY=858 quake=2 stage=MAP007")
            }
        default:   // state 2: ViewY pinned at 858 (file 0x132813), fade, then NextStage = 15
            stage7ExitT += 1
            camOverride = CGPoint(x: stage7CamX, y: sceneY(958))
            if stage7ExitT > 60 { overlay(.black, CGFloat(stage7ExitT - 60) / 100) }   // fadeInOutBlack(160 - counter)
            if stage7ExitT > 159 {
                stage7ExitState = 0; stage7ExitT = 0
        glassExpect = 2; glassCell = (4, 6); glassBroken = []; glassAir = false; glassDone = false; glassSparkT = -1; glassFadeT = -1; evPhase = 0; evT = 0; for a in evActors { a.node.removeFromParent() }; evActors = []; for n in glassSparkNodes { n.removeFromParent() }; glassSparkNodes = []   // v4.186: CtrRoom_St3 ctor (file 0xF3B40) expected colour 2, start cell (4,6)
        evDoorNode?.removeFromParent(); evDoorNode = nil
        if stage == "MAP003", pickedKeyDisks.contains(62) { let n = ActorNode(set: "BACKST3"); n.show(67); n.position = CGPoint(x: 1088, y: sceneY(1000)); n.zPosition = 2000 - sceneY(1000); addChild(n); evDoorNode = n }   // v4.186: ControlEvent3OpenDoor show (file 0xC4710) putSprite(1088,888,slot14,frame 67..78); port anchors at actor (1088,1000)
                arrivedFromCode = 12; arrivedStartPoint = 0; carry = true
                GameLog.log("STAGE7EXIT MAP007 -> MAPOCK nextCode=15 fromCode=12")
                stage = "MAPOCK"   // didSet rebuilds + reset (clears camOverride and the fade overlay)
                onStageChange?("MAPOCK")
            }
        }
    }
    /// Boss stages (docs/ENEMIES.md): boss spawn from the exe's ControlMotorBoss ctor (x 246, y 357 on MAPBOSS2) and the player start
    /// from initViewPlayerBoss2 (y 374, x guessed 45). Only the Motor stage is wired; the other boss AIs are not decoded.
    /// v4.141: all four player starts were guesses and all were wrong — exe initViewPlayerBoss1/2/4/Ock spawn the player at
    /// (94,284)/(31,374)/(241,288)/(165,169); MAPBOSS4's boss was also wrong (450,330 -> 378,319, initBoss4Stage writes
    /// [this+0]=0x17a, [this+4]=0x13f to the MegatronBoss object, HP 600 at +0x3a). MAPBOSS1/2 bosses were already right.
    private static let bossStages: [String: (kind: String, x: CGFloat, y: CGFloat, px: CGFloat, py: CGFloat)] = ["MAPBOSS2": ("MotorBoss", 246, 357, 31, 374), "MAPBOSS1": ("Boss1", 340, 306, 94, 284), "MAPBOSS4": ("Megatron", 378, 319, 241, 288), "MAPOCK": ("Ocking2", 323, 169, 165, 169)]   // v4.140: MAPOCK spawns were wrong (boss 350,220 / player 60,320) — exe initViewPlayerBossOck spawns the player at (165,169) and the OckStageControl ctor puts the boss at (323,169). The wrong spawns left every player-speaking line's tail pointing at empty space (tail-tip gap 165-167 vs 44-55 in DOS) and opened the fight 307 apart instead of 158.
    private static let entryDropZ: [String: Int] = ["MAPOCK": 180, "MAPBOSS1": 150, "MAPBOSS3": 180]   // v4.147: stage-entry drop heights = exe z (480/450/480) minus floor 300 at the spawn point (FLOOROCK/FLOORBS1/FLOORBS3 all read 300 there). MAPBOSS2 stands, MAPBOSS4 arrives by warp (state 0x50), regular stages spawn on the ground.
    private var bossClearTimer = 0
    // v4.229: scripted boss-end sequences replace the generic 240-tick clear
    // timer (Boss1 BossEndControl file 0xABBE0, Boss3 ControlEndBoss3 file
    // 0xDD8C0, Megatron death chain, Ock defeat states). bossEndPhase/T are
    // per-stage phase/counter; victoryLock poses+locks the player (exe
    // pending state 0x54); bossFadeNode is the black fade overlay.
    private var bossEndPhase = 0, bossEndT = 0
    private var victoryLock = false
    private var bossFadeNode: SKSpriteNode?
    private func setBossFade(_ alpha: CGFloat) {
        if bossFadeNode == nil {
            let n = SKSpriteNode(color: .black, size: size); n.zPosition = 9000
            cam.addChild(n); bossFadeNode = n
        }
        bossFadeNode?.size = size
        bossFadeNode?.alpha = max(0, min(1, alpha))
        bossFadeNode?.isHidden = alpha <= 0
    }
    private var bossTintNode: SKSpriteNode?   // v4.287: Boss3 ending red palette shift overlay (ControlEndBoss3)
    private func setBossTint(_ alpha: CGFloat) {
        if bossTintNode == nil {
            let n = SKSpriteNode(color: SKColor(red: 0.45, green: 0.02, blue: 0.02, alpha: 1), size: size)
            n.zPosition = 8900; cam.addChild(n); bossTintNode = n
        }
        bossTintNode?.size = size
        bossTintNode?.alpha = max(0, min(1, alpha))
        bossTintNode?.isHidden = alpha <= 0
    }
    // v4.287: OckStageControl intro dissolve (process VA 0x103380, state
    // 14 at VA 0x103817): 128 ticks x 500 pixels = 64000 = 320x200, the
    // dialog frame is replaced pixel by pixel in permuted order before
    // the fight starts (boss pending 0x10, HP bar +0x83 set after).
    private var ockDissolveT = -1
    private var ockDissolveNode: SKSpriteNode?
    private func captureOckDissolve() {
        ockDissolveNode?.removeFromParent(); ockDissolveNode = nil
        guard let tex = view?.texture(from: self) else {
            GameLog.log("OCK dissolve snapshot failed, skipping dissolve")
            return
        }
        let n = SKSpriteNode(texture: tex, size: size)
        n.zPosition = 8000
        n.shader = SKShader(source: """
            void main() {
                vec2 g = floor(v_tex_coord * vec2(320.0, 200.0));
                float h = fract(sin(dot(g, vec2(127.1, 311.7))) * 43758.5453);
                if (h < u_progress) discard;
                gl_FragColor = texture2D(u_texture, v_tex_coord);
            }
            """, uniforms: [SKUniform(name: "u_progress", float: 0)])
        cam.addChild(n); ockDissolveNode = n
    }
    private func stepOckDissolve() {
        guard ockDissolveT >= 0 else { return }
        ockDissolveT += 1
        ockDissolveNode?.size = size
        if let sh = ockDissolveNode?.shader {
            sh.uniforms = [SKUniform(name: "u_progress", float: Float(ockDissolveT) / 128)]
        }
        if ockDissolveT >= 128 {
            ockDissolveT = -1
            ockDissolveNode?.removeFromParent(); ockDissolveNode = nil
            GameLog.log("OCK dissolve end ticks=128 fight start")
        }
    }
    private var boss2EndPhase = 0   // v4.171: ControlMotorBoss end script (0 = fight, 1 = SpecialKey out, 2 = key taken, exit timer running); v4.287: 3 = fade out, 4 = fade in (exe state 8)
    private var boss2EndT = 0
    private var boss3Active = false   // v4.172: Boss3 event started (DS:0x8c31 -> coolers + RedAlert on)
    private var boss3Timer = 0        // v4.172: Boss3 laser-style timer (+0x20, 0..600)
    private var laserBolts: [(node: ActorNode, x: CGFloat, y: CGFloat, vx: CGFloat, age: Int)] = []   // v4.175: B3BACK bolt sprites
    private var redAlertNode: ActorNode?   // v4.175: B3BACK sprite 45-47 at map (1635,83)
    private var coolerDeaths: [(node: ActorNode, x: CGFloat, top: CGFloat, t: Int)] = []   // v4.175: CoolerShow death anim (sprites 80-95)
    private var createRoach: [(type: Int, t: Int)] = []   // v4.179: CreateRoach controls (Boss3 process inlines the ctor)
    // v4.174: boss HP bar (exe loadBar/putBar, files 0x7DFE0/0x7E040). The frame
    // plate is a sprite from the boss's own set; the fill is BOSS1BAR.PAT
    // (da5[28], 120x6 solid palette rows) drawn as six shape rows so the
    // per-boss DAC palette and the low-HP white flash can be reproduced.
    private var bossBarNode: SKNode?
    private var bossBarRows: [SKSpriteNode] = []
    private var bossBarIcon: SKSpriteNode?
    private var bossBarKind = ""
    private var bossBarSig = ""   // v4.201: last drawn (kind,width,flash,phase2); row colours/sizes only rewritten when it changes
    private var bossBarT = 0   // exe boss object counter +0x10 (flash cadence)
    /// v4.131: set when the MAPOCK ending fires, so the per-tick boss-clear check
    /// does not re-fire onEnding every tick while the ending is showing (or after
    /// it, until a new stage resets it).
    private var endingFired = false
    /// Boss end flow (exe): Boss1 (BossEndControl 0x85780) -> NextStage 6 (Stage3), Boss3 (ControlEndBoss3 0xB7425) -> 7 (Stage4, start point 3), Boss2 -> 12 (Stage7).
    private static let bossNext = ["MAPBOSS1": (5, "MAP003", 0), "MAPBOSS3": (8, "MAP004", 3), "MAPBOSS2": (9, "MAP007", 0), "MAPBOSS4": (13, "MAP006", 1)]   // v4.222: + DOS StartPoint per boss end

    /// v4.174: boss HP bar. Exe evidence: loadBar (file 0x7DFE0) loads da5[28]
    /// BOSS1BAR.PAT (720 bytes = 120x6, rows of palette indices
    /// 238/237/238/239/240/241) in the Boss1 (file 0xA647F), MotorBoss
    /// (0xE3F2A), MegatronBoss (0x121C30) and Ocking (0x13A358) ctors — Boss3's
    /// Coolers have no bar. Each boss show calls putBar (file 0x7E040) at DOS
    /// screen (102,6) with width = HP scaled to 120 (Boss1 HP, MotorBoss HP/3,
    /// Megatron HP/5, Ocking HP*2/5 phase 1 and HP/4 phase 2; HP clamped at 0,
    /// Ocking also clamped to 300/480), then putFixedSprite (98,4) with the
    /// frame-plate sprite from the boss set loaded into slot 16 (HDDBOSS 316,
    /// MOTORBS 446, MEGABOSS 732, OCKING 622). Before putBar the show writes
    /// DAC indices 237..241 with a per-boss palette; at low HP (Boss1/MotorBoss
    /// HP<40, Megatron HP<70, Ocking always) the palette flashes white when
    /// ((counter/2) % divisor) == 0, divisor = HP/6+1 / HP/18+1 / HP/30+1 /
    /// HP/15+2. Ocking's bar is gated by +0x83, set when the fight starts after
    /// the intro dialog (file 0x139EBC) and cleared by the end control
    /// (file 0x139F71); the other three draw through their dialogs.
    /// Port: native-size plate/fill (like the dialog bubbles) at the DOS screen
    /// fraction, as a camera child above the HUD label.
    private func updateBossBar() {
        bossBarT += 1
        guard let b = Self.bossStages[stage],
              let e = enemies.first(where: { $0.kind == b.kind }) else {
            bossBarNode?.isHidden = true; return
        }
        if b.kind == "Ocking2", dialogActive || dropT >= 0 || bossClearTimer > 0 || ockDissolveT >= 0 || (e.bs >= 9) {   // v4.287: +0x83 set only after the dissolve   // v4.229: bar clears for the defeat sequence
            bossBarNode?.isHidden = true; return   // +0x83 == 0 outside the fight
        }
        let hp = max(0, e.state.hp)
        let width: Int
        let palette: [(Int, Int, Int)]   // DAC 237..241, 6-bit components
        let flash: Bool
        switch b.kind {
        case "Boss1":
            width = min(120, hp)
            palette = [(63,58,46),(60,44,30),(55,34,27),(42,23,21),(32,17,16)]
            flash = hp < 40 && (bossBarT / 2) % (hp / 6 + 1) == 0
        case "MotorBoss":
            width = min(120, hp / 3)
            palette = [(63,49,51),(63,27,33),(57,9,18),(46,7,14),(30,5,9)]
            flash = hp < 40 && (bossBarT / 2) % (hp / 18 + 1) == 0
        case "Megatron":
            width = min(120, hp / 5)
            palette = [(61,57,63),(46,43,54),(39,32,45),(32,26,37),(18,14,21)]
            flash = hp < 70 && (bossBarT / 2) % (hp / 30 + 1) == 0
        default:   // Ocking2
            let chp = min(hp, e.p2 ? 480 : 300)
            width = e.p2 ? chp / 4 : chp * 2 / 5
            palette = e.p2 ? [(63,58,46),(60,44,30),(55,34,27),(42,23,21),(32,17,16)]
                           : [(47,47,61),(35,35,49),(25,25,41),(21,21,36),(14,14,30)]
            flash = (bossBarT / 2) % (chp / 15 + 2) == 0
        }
        if bossBarNode == nil {
            let root = SKNode(); root.zPosition = 6100; cam.addChild(root); bossBarNode = root
            // DOS icon (98,4) 127x11, fill (102,6) 120x6 on a 320x200 screen:
            // horizontally centred (DOS centre x ~161), native size, top-anchored.
            let icon = SKSpriteNode(color: .clear, size: CGSize(width: 127, height: 11))
            root.addChild(icon); bossBarIcon = icon
            bossBarRows = (0..<6).map { r in
                let row = SKSpriteNode(color: .white, size: CGSize(width: 120, height: 1))
                row.anchorPoint = CGPoint(x: 0, y: 0.5)
                row.zPosition = 1; root.addChild(row); return row
            }
            bossBarKind = ""; bossBarSig = ""
        }
        layoutBossBar()   // v4.214: top edge follows the viewport height
        bossBarNode?.isHidden = false
        if bossBarKind != b.kind {
            bossBarKind = b.kind
            let plate: (String, Int) = b.kind == "Boss1" ? ("HDDBOSS", 316)
                : b.kind == "MotorBoss" ? ("MOTORBS", 446)
                : b.kind == "Megatron" ? ("MEGABOSS", 732) : ("OCKING", 622)
            if let (tex, sz) = Library.partTexture(set: plate.0, index: plate.1) {
                bossBarIcon?.texture = tex; bossBarIcon?.size = sz; bossBarIcon?.color = .white
            } else {
                bossBarIcon?.texture = nil; bossBarIcon?.color = .clear
                GameLog.log("BOSSBAR plate missing set=\(plate.0) index=\(plate.1)", key: "bossbar:\(plate.0)")
            }
        }
        let sig = "\(b.kind)/\(width)/\(flash)/\(e.p2)"
        if sig == bossBarSig { return }   // v4.201: rows already show exactly this
        bossBarSig = sig
        // BOSS1BAR.PAT row indices 238/237/238/239/240/241 -> palette offsets.
        let rowPal = [1, 0, 1, 2, 3, 4]
        for (r, row) in bossBarRows.enumerated() {
            row.isHidden = width <= 0
            row.size = CGSize(width: CGFloat(width), height: 1)
            if flash {
                row.color = .white   // DAC writes 0xff for all five indices
            } else {
                let c = palette[rowPal[r]]
                func v(_ x: Int) -> CGFloat { CGFloat((x << 2) | (x >> 4)) / 255 }
                row.color = SKColor(red: v(c.0), green: v(c.1), blue: v(c.2), alpha: 1)
            }
        }
    }

    /// v4.214: boss HP bar plate/fill rows anchored to the viewport top
    /// (centred horizontally at native size, as before).
    private func layoutBossBar() {
        // v4.230 (U2): centred, so the notch side does not matter, but
        // keep a rounded-corner margin under the safe-area top.
        bossBarIcon?.position = CGPoint(x: 2, y: size.height / 2 - 15 - safeInsetsScene.top)
        for (r, row) in bossBarRows.enumerated() {
            row.position = CGPoint(x: -58, y: size.height / 2 - 12.5 - CGFloat(r) - safeInsetsScene.top)
        }
    }

    private func finishBoss() {
        if stage == "MAPOCK" {
            guard !endingFired else { return }
            endingFired = true
            GameLog.log("BOSS clear stage=MAPOCK -> ENDING")
            onEnding?()
            return
        }
        guard let n = Self.bossNext[stage] else { reset(); return }
        // v4.225: clear the pending bytes the MAP002/MAP003 gates read
        // (DS:0x7b19 Boss1 end, DS:0x7b2a Boss3 end file 0xDDA39, DS:0x7b2b
        // Boss2 completion file 0xE97F5). Set before the stage change so the
        // autoSave in the stage didSet persists them.
        if stage == "MAPBOSS1" { boss1Done = true }
        else if stage == "MAPBOSS3" { boss3Done = true }
        else if stage == "MAPBOSS2" { boss2Done = true }
        GameLog.log("BOSS clear stage=\(stage) -> \(n.1) code=\(n.0) bossDone=(\(boss1Done),\(boss2Done),\(boss3Done))")
        arrivedFromCode = n.0; arrivedStartPoint = n.2; carry = true
        stage = n.1
        onStageChange?(n.1)
    }
    /// v4.222: DOS stage-entry table — initViewPlayerStage0/1/2/3/4/6/7
    /// (files 0x5A150/0x5A280/0x5A470/0x5A670/0x5ABC0/0x5AF80/0x5B230),
    /// initViewPlayerStage3Event (0x5AED0), initViewPlayerBoss1/2/4/3/Ock
    /// (0x5A990/0x5AAB0/0x5AB20/0x5ADE0/0x5B4D0): per StartPoint, the P1
    /// initPosition (x, map y) and the DOS view origin (DS:0x5d72/0x5d76).
    /// Before v4.222 the port spawned at the first StageGate +40 (MAP000
    /// new game landed at (3054,928) by the exit gate / Event3 instead of
    /// the DOS (1180,1132)) and gate arrivals at gate pos +/-40.
    private static let stageEntries: [String: [Int: (x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat)]] = [
        "MAP000": [0: (1180, 1132, 1112, 1000), 1: (3034, 923, 2880, 630)],
        "MAP001": [0: (50, 1099, 0, 1030), 1: (82, 715, 0, 300), 2: (248, 1088, 117, 852)],
        "MAP002": [0: (122, 1339, 0, 1224), 1: (746, 899, 560, 140), 2: (1391, 992, 1287, 480)],
        "MAP003": [0: (90, 1067, 0, 710), 1: (2418, 859, 2221, 360), 2: (767, 872, 649, 347), 3: (1097, 1048, 950, 843), 4: (1114, 899, 940, 314)],
        "MAP004": [0: (74, 2330, 0, 1980), 2: (559, 1657, 420, 1086), 3: (760, 925, 530, 50)],
        "MAP006": [0: (1626, 1707, 1472, 1560), 1: (611, 1159, 457, 62), 2: (1257, 1312, 1060, 538), 3: (299, 1553, 168, 1126)],
        "MAP007": [0: (1018, 1091, 810, 970), 2: (40, 1104, 0, 890), 3: (466, 1155, 365, 1000)],
        "MAP003EV": [0: (300, 388, 145, 200)],
        "MAPBOSS1": [0: (94, 284, 0, 118)],
        "MAPBOSS2": [0: (31, 374, 0, 184)],
        "MAPBOSS3": [0: (94, 254, 0, 118)],
        "MAPBOSS4": [0: (241, 288, 132, 119)],
        "MAPOCK": [0: (165, 169, 64, 16)],
    ]
    private func stageEntry() -> (pos: CGPoint, viewCentre: CGPoint?) {
        if stage == "MAPSPCL" { return (CGPoint(x: 210, y: sceneY(220)), nil) }   // ControlSpecialRoomEvent state 2 puts player 1 at (0xd2, 0xdc), after initViewPlayerSpecial_Event (160,238) view (0,39)
        if let table = Self.stageEntries[stage],
           let e = table[arrivedStartPoint] ?? table[0] {
            // DOS initial framing only when the spawn actually sits in
            // the 320x200 view (MAP000 SP0: player at screen (68,132));
            // several branches author a view the player is outside of
            // (e.g. MAP002 SP1 view y 140, player y 899) and the DOS
            // scroll logic snaps on the first ticks — follow cam there.
            let inside = e.x >= e.vx && e.x < e.vx + 320 && e.y >= e.vy && e.y < e.vy + 200
            return (CGPoint(x: e.x, y: sceneY(e.y)),
                    inside ? CGPoint(x: e.vx + 160, y: sceneY(e.vy + 100)) : nil)
        }
        return (CGPoint(x: 120, y: sceneY(mapH - 100)), nil)
    }

    func reset() {
        // v4.243: a gate/warp stage change can land mid-tag now that the
        // world runs during beam-in; drop the presentation state.
        tagT = -1; tagAlpha = 1; tagGhost?.removeFromParent(); tagGhost = nil; tagBeam?.removeFromParent(); tagBeam = nil
        cheatBuffer = ""   // v4.238: initCheatBuffer on stage entry (exe playStage* loops)
        interpSnapAll = true   // v4.215: reset/stage entry — no interpolation slide
        hpDisplay = -1   // v4.230: HP bar re-seeds on entry, no drain across stages
        if inStage { entryFadeT = 0; Sfx.stopAll() }   // v4.230 (P4/A7): fade-in + SBSTOP on stage load
        levelUpMusicResumeT = -1
        cutscenePanTarget = nil
        rainActive = stage == "MAP003" && map003EventStage >= 4   // v4.230 (P6): rain persists on MAP003 re-entry
        for n in rainNodes { n.removeFromParent() }; rainNodes = []
        dropT = -1; dropHalf = false; jumpT = -1; pz = 0; fallT = -1; pitDeadT = -1; pitLiftT = -1; quakeT = -1; quakeShift = 0; quakeCustom = nil; quakeBand?.isHidden = true; badakState = 0; for n in badakNodes { n.removeFromParent() }; badakNodes = []; resetOckBack()   // v4.200: BadakControl is recreated per MAPOCK play (playBossOckStage)
        gameOverPhase = 0; for n in goNodes { n.removeFromParent() }; goNodes = []; camBase = CGPoint(x: size.width / 2, y: size.height / 2)   // v4.289: un-swallowed from the v4.200 comment (was dead code)
        bossWalk = false; bossWalkDone = false; bossTalkNode?.removeFromParent(); bossTalkNode = nil; bossTalkT = -1   // v4.167: cancel a Boss1 transform TalkBox
        readyT = -1; for n in readyNodes { n.removeFromParent() }; readyNodes = []
        // v4.221: Effect_READY (ctor file 0x588D0, process 0x588F0, show
        // 0x58910) is created first in createObjects0/1/2 (calls file
        // 0x514CE/0x525FE/0x541AE) with args (130,80) — MAP000/001/002
        // only. It blinks ITEM17 sprites 455/456 at fixed screen
        // (130,80)/(162,80) (putFixedSprite2 file 0x37C70, slot 4) while
        // (counter >> 3) & 1, and deletes itself past counter 150.
        // Armed here (reset runs right after buildStage on stage entry).
        if stage == "MAP000" || stage == "MAP001" || stage == "MAP002" {
            readyT = 0
            for (idx, sx) in [(455, CGFloat(130)), (456, CGFloat(162))] {
                if let (tex, sz) = Library.partTexture(set: "ITEM17", index: idx) {
                    let n = SKSpriteNode(texture: tex, size: sz)
                    n.anchorPoint = CGPoint(x: 0, y: 1); n.zPosition = 6500; n.isHidden = true
                    n.position = dosScreenPoint(sx, 80)
                    cam.addChild(n); readyNodes.append(n)
                }
            }
            if readyNodes.isEmpty { readyT = -1 }
        }
        // v4.153: ControlEvent1_2 is recreated on every MAP000 load (Control5Stage1, file 0xB2D31), so the
        // cutscene replays on stage re-entry; a reset cancels any run in progress and removes its Backobjs.
        hqEventStep = stage == "MAP000" ? 1 : 0; hqEventPage = 0; hqEventT = 0; hqEventSub = 0; hqEventWait = 0
        hqWavePhase = 0; hqWaveSub = 0; hqWavePage = 0; hqWaveT = 0; hqWaveRemaining = [2, 2, 2, 2]; hqWaveSlotActive = [false, false, false, false]   // v4.282: ControlEvent1 -> Control5Stage1 wave re-arms per MAP000 load (no save flag in the exe)
        hqDlgNode?.removeFromParent(); hqDlgNode = nil
        for n in hqBackNodes { n.removeFromParent() }; hqBackNodes = []; hqFloorOverrides = []; camOverride = nil
        stage7ExitState = 0; stage7ExitT = 0   // v4.160: Control2Stage7 is recreated on every MAP007 load; a reset cancels any run (camOverride cleared above, fade overlay removed below)
        // v4.190: ControlStage2Event3/Control2Stage2 are recreated on every MAP002
        // load while DS:0x7b18 is pending; a reset cancels any run and re-arms.
        for n in arenaBarNodes { n.removeFromParent() }; arenaBarNodes = []
        for n in arenaShadowNodes { n.removeFromParent() }; arenaShadowNodes = []
        for a in arenaArcNodes { a.node.removeFromParent() }; arenaArcNodes = []
        arenaPhase = stage == "MAP002" && !arenaDone ? 0 : -1; arenaWave = 0; arenaWaveT = 0
        kidPhase = stage == "MAP002" && map002KidStage == 0 ? 0 : (stage == "MAP002" ? 5 : -1); kidT = 0; kidState = map002KidStage == 0 ? 2 : (map002KidStage == 1 ? 3 : 4); kidAnimT = 0   // v4.194: a reset cancels any kid cutscene and re-arms
        oldPhase = stage == "MAP001" ? (map001OldStage < 2 ? 0 : 9) : -1; oldT = 0   // v4.196: a reset cancels any old-man cutscene and re-arms
        platPhase = stage == "MAP002" ? (map002PlatDone ? 2 : 0) : -1; platT = 0; platHeight = 407; platCondenserHP = 50
        bridgePhase = stage == "MAP002" ? 0 : -1; bridgeT = 0
        applyOverrides()
        // v4.191: Control8/Control9Stage4 are recreated on every MAP004 load
        // while their Stage4SAVE bytes are pending; a reset cancels any run.
        // The event HQ/statue themselves are (re)created below, after enemies=[].
        statueNode?.removeFromParent(); statueNode = nil
        statue10Node?.removeFromParent(); statue10Node = nil; statue10Phase = stage == "MAP004" && !map004Statue10Done ? 0 : -1; statue10T = 0   // v4.200: Control10Stage4 recreated per MAP004 load while DS:0x7b4f pending
        hq4Phase = stage == "MAP004" && map004HQStage < 2 ? 0 : -1; hq4T = 0; hq4FightSpawned = false
        ev3Phase = stage == "MAP000" ? 0 : -1; ev3T = 0; ev3Spawned = false   // v4.193: a reset cancels any Event3 run and re-arms
        ev4Phase = stage == "MAP000" && !map000Ev4Done ? (map000CondenserDone ? 1 : 0) : -1; ev4T = 0; condenserHP = 50
        e1MotorNode?.removeFromParent(); e1MotorNode = nil; e1MotorState = 0   // v4.193: recreated below if the condenser already exploded
        caveT = 0; caveWait = -1; caveCollapseT = stage == "MAP004" && arrivedFromCode == 8 ? 0 : -1   // v4.192: createObjects4 (file 0xEB0CC) creates ControlCaveStage4 only when DS:0x7aac == 3 (StartPoint 3, the Boss 3 return)
        if stage != "MAP006" { for p in snowPunches { for n in p.nodes { n.removeFromParent() }; p.shadow?.removeFromParent() }; snowPunches = []; snowFloorOverrides = []; sb1T = -1; sb2T = -1; for p in snowPangs { p.node.removeFromParent() }; snowPangs = []; for f in snowFlakes { f.node.removeFromParent() }; snowFlakes = []; for pool in snowFlakePool.values { for n in pool { n.removeFromParent() } }; snowFlakePool = [:]; snowIntensity = 0; snowT = 0 }   // v4.161: SnowBomb objects are MAP006-only (rebuildSnowPunches recreates them on MAP006 entry; completion flags persist in the save, v4.166)
        s6c1Armed = stage == "MAP006" && !map006PunchDone; s6c1Latch = true; s6c1Count = 0; s6c2State = 0; s6c5Armed = stage == "MAP006" && !map006BonusDone; s6c6Done = false   // v4.197: Stage6Control1/2/5/6 recreated per MAP006 load (createObjects6)
        for f in footprints { f.node.removeFromParent() }; footprints = []   // v4.197: Snow_StepPrints are stage-scoped effects
        for e in enemies { e.node.removeFromParent() }
        for p in pangs { p.node.removeFromParent() }; pangs = []   // v4.154: cancel spawn warnings
        for s in sparkFx { s.node.removeFromParent() }; sparkFx = []   // v4.265: stage-scoped spark effects
        for m in missiles { m.node.removeFromParent() }; missiles = []; for m in poppleShots { m.node.removeFromParent() }; poppleShots = []   // v4.229
        clearGems(); levelUpT = 0; lvLabel?.removeFromParent(); lvLabel = nil; lvGem?.removeFromParent(); lvGem = nil
        doorT = 0; warpT = 0; spclT = stage == "MAPSPCL" ? 1 : 0; thunderOverlay?.removeFromParent(); thunderOverlay = nil; spclOverlay?.removeFromParent(); spclOverlay = nil; spclEvent?.removeFromParent(); spclEvent = nil; spclEventMissing = false; closeWarpTransit()   // v4.284: a reset cancels any star-sky transit
        if stage == "MAPSPCL" { specialRoomDone = false; spclDlg1Done = false; spclDlg2Done = false; dlgSeen.remove("MAPSPCL"); dlgSeen.remove("MAPSPCL2"); GameLog.log("SPCL enter flag=0 stage=MAPSPCL") }   // exe ControlSpecialRoomEvent state 2 writes DS:0x7bb1 = 0 while the room runs; dialog replays on re-entry
        if !inStage { for it in items { it.node?.removeFromParent() }; items = [] }
        if inStage {
            eventDone = eventDone.map { _ in false }; pending = []; respawnTimers = []; rebuildItems()
            speakerTimers = [:]; speakerDone = []   // v4.149: speaker KeyPlace release resets per stage entry
            speakerPhase = 0; speakerPanel = ""; speakerT = 0; speakerDialogDone = []; speakerPasswdRepeat = false   // v4.177: Speaker controls are recreated per MAP007 load (createObjects7, file 0x109CC0); PASSWD full dialog replays on re-entry because DS:0x7bcf is never cleared in the exe
            for n in speakerEyeNodes { n.removeFromParent() }; speakerEyeNodes = []
            speakerBlinkT = [0, 0, 0]; speakerClosePanel = ""; speakerCloseT = -1   // v4.285
            keypadEntry = []; keypadState = speakerPasswordSolved ? 2 : 0; keypadT = 0; keypadPressed = []   // v4.178: ControlKeyScreen ctor arg (createObjects7: DS:0x7bd5 ? 0 : 2)
            for n in keypadNodes { n.removeFromParent() }; keypadNodes = []
            for n in gateFaceNodes { n.removeFromParent() }; gateFaceNodes = []; gateFaceAnim = []   // v4.285
            powerSwitches = speakerPowerOn ? [true, true, true] : [false, false, false]
            for n in powerSwitchNodes { n.removeFromParent() }; powerSwitchNodes = []
            bridgeKeysShown = speakerBridgeDone ? 6 : 0
            for n in bridgeNodes { n.removeFromParent() }; bridgeNodes = []
            createRoach = []   // v4.179
            key1Stage2State = pickedKeyDisks.contains(59) ? 3 : 0; key1ReleaseT = 0   // v4.156: ControlKey1Stage2 re-arms per stage entry; v4.168: not after disk 59 was picked (exe DS:0x7b0c/0x7b0b both clear)
            stageSpawns = stageSpawns.map { ($0.cls, $0.x, $0.y, false, $0.sp, $0.tag) }
            diodCtrlT = -1; diodCtrlCount = 0; diodWaveDone = false   // v4.228; v4.283 wave re-arms per MAP001 load
            diodState286 = 0; diodT286 = 0; diodWaveA286 = 3; diodTimerA286 = 0; diodWaveB286 = 3; diodTimerB286 = 0; diodWaveC286 = [true, true, true]; diodSlotIds286 = Array(repeating: -1, count: 16)   // v4.286
            for pr in props286 { pr.node.removeFromParent() }; props286 = []   // v4.286
            wave3State = 0; wave4State = 0; jailTracerSeen = false; goArrowState = 0; goArrowT = 0   // v4.283
            for f in effectFx { f.node.removeFromParent() }; effectFx = []
            for n in goNodes { n.removeFromParent() }; goNodes = []
            for n in goArrowNodes { n.removeFromParent() }; goArrowNodes = []   // v4.289
            for n in diodBoardNodes { n.removeFromParent() }; diodBoardNodes = []
            motorTimers = stageSpawns.filter { $0.cls == "Motor" }.map { (x: $0.x, y: $0.y, t: 15001) }
            let entry = stageEntry(); px = entry.pos.x; py = entry.pos.y
            // v4.273: keep the raw DOS framing centre for dialogue
            // composition shift; special room DOS view is (0,39).
            entryCentreRaw = entry.viewCentre ?? (stage == "MAPSPCL" ? CGPoint(x: 160, y: sceneY(139)) : nil)
            scriptCamTarget = nil; dlgCentre = nil; hqCentre = nil
            dosViewCentre = entry.viewCentre.map { clampedCamera($0) }
            if let c = dosViewCentre { camBase = c; cam.position = c }
            else { camBase = clampedCamera(CGPoint(x: px, y: py + 40)); cam.position = camBase }   // v4.230: seed the deadzone camera on the player
            GameLog.log("ENTRY stage=\(stage) startPoint=\(arrivedStartPoint) spawn=(\(Int(px)),\(Int(mapH - py))) viewCentre=\(dosViewCentre.map { "(\(Int($0.x)),\(Int(mapH - $0.y)))" } ?? "follow")")
            if let f = floorMap { let h = f.z(Int(px), Int(mapH - py)); zAbs = f.isReal(h) ? CGFloat(h) : 0 }; lastGoodZ = zAbs
        } else { px = 120; py = 110; dosViewCentre = nil; entryCentreRaw = nil }   // v4.273
        spawnPoint = CGPoint(x: px, y: py)
        // v4.147: boss-stage entry drop-in (A_EntranceSpecial, state 0x42, file 0x94FC0) — the exe
        // spawns the player at z 480/450/480 over floor 300 and falls at half speed; control is
        // locked by dropT (see `locked`). The stage dialog starts on landing (below), because
        // step() returns early while a dialog is active and the drop would freeze behind it.
        if inStage, let h = Self.entryDropZ[stage] { dropZ = CGFloat(h); dropT = 0; dropHalf = true; GameLog.log("ENTRY drop stage=\(stage) dropZ=\(h)") }
        enemies = []; bossClearTimer = 0; endingFired = false; boss2EndPhase = 0; boss2EndT = 0; bossBarT = 0; bossEndPhase = 0; bossEndT = 0; victoryLock = false; bossFadeNode?.removeFromParent(); bossFadeNode = nil; bossTintNode?.removeFromParent(); bossTintNode = nil; ockDissolveT = -1; ockDissolveNode?.removeFromParent(); ockDissolveNode = nil; hintDenserT = -1; hintDenserArmed = false   // v4.287   // v4.229: cancel any scripted boss-end sequence
        if stage == "MAP004" {   // v4.191: ctor-time actors (Control8's posed HQ / Control9's statue)
            if map004HQStage == 0 { spawnMap004HQ() } else if map004HQStage == 1 { createStatue(pang: false) }
            if !map004Statue10Done { createStatue10() }   // v4.200: Control10 ctor-time statue
            applyOverrides()
        }
        if stage == "MAP000" {   // v4.193: ExpCondenser ctor-time actor (ControlEvent4 / createObjects0 else branch)
            buildCondenser()
            if !map000Ev4Done && map000CondenserDone { spawnE1Motor() }   // ctor state 1: motor already out
        } else { buildCondenser() }   // clears the nodes off MAP000
        buildMap002Actors()   // v4.194: kid/platform/bridge nodes (clears them off MAP002)
        buildMap001Actors()   // v4.196: OldMan/Jail nodes (clears them off MAP001)
        buildMap004Actors()   // v4.195: ghost/mist/switch nodes (clears them off MAP004)
        buildLeftovers198()   // v4.198: HintVideo/extra condensers/rolling/conveyor visuals (clears off-stage)
        boss3Active = false; boss3Timer = 0; boss3MusicPhase = 0   // v4.230 (A1)
        for b in laserBolts { b.node.removeFromParent() }; laserBolts = []
        redAlertNode?.removeFromParent(); redAlertNode = nil
        for d in coolerDeaths { d.node.removeFromParent() }; coolerDeaths = []
        if inStage, let b = Self.bossStages[stage], let k = cfg?.enemies[b.kind] {
            let node = ActorNode(set: k.set); addChild(node); nextID += 1
            enemies.append(Enemy(id: nextID, kind: b.kind, node: node, state: Combat.State(hp: k.hp.first ?? 1), x: b.x, y: sceneY(b.y), strong: false))
            // v4.136: show the boss at once — during the stage-start dialog step() returns
            // early (dialogActive) so stepEnemies() never positions/shows the node, and
            // ActorNode starts empty (frameIndex -1). Without this the MAPOCK boss is
            // invisible until the intro dialog ends. Frame is the idle/walk base (Ocking2: 1596).
            node.position = CGPoint(x: b.x, y: sceneY(b.y))
            node.zPosition = 2000 - sceneY(b.y)
            node.show(k.walkBase)
            if b.kind == "MotorBoss" {
                // v4.171: MotorBoss ctor (file 0xE3D90) starts in state 20 (frame 10, facing
                // right, target home (246,357), z from getZHeight); ControlMotorBoss then
                // poses it 21 -> 4/2 through the intro dialog (see motorBossDialogPose).
                enemies[enemies.count - 1].bState = 20; enemies[enemies.count - 1].bTick = 0
                enemies[enemies.count - 1].fr = 10; node.facingLeft = false; node.show(10)
                if let f = floorMap { let h = f.z(Int(b.x), Int(b.y)); enemies[enemies.count - 1].bZ = f.isReal(h) ? CGFloat(h) : 345 }
            }
            if b.kind == "Megatron" {
                // v4.173: MegatronBoss ctor (file 0x121A70): state 2, frame 10,
                // facing left, HP 600, gems 7.
                enemies[enemies.count - 1].bState = 2; enemies[enemies.count - 1].bTick = 0
                enemies[enemies.count - 1].fr = 10; node.facingLeft = true; node.show(10)
            }
            if b.kind == "Boss1" {
                // v4.167: BossStage1Control ctor (file 0xAB060) overrides the Boss1 ctor state
                // 0x21 with 0x17 (file 0xAB0F2): the boss stands in the 0x17 pose (frame
                // 779 + (c/2) % 184, handler file 0xA6553), facing right (+0x14 = 0), through
                // the opening dialog until the control turns it (state 0x16 -> 0x15).
                enemies[enemies.count - 1].bState = 0x17; enemies[enemies.count - 1].bTick = 0
                enemies[enemies.count - 1].fr = 779; node.facingLeft = false; node.show(779)
            }
            let sv = speeds(b.kind, nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
            initEnemyZ(enemies.count - 1)   // v4.180
            GameLog.log("BOSS enter stage=\(stage) kind=\(b.kind) hp=\(k.hp.first ?? 1)")
        }
        coolerSeen = false
        if inStage, stage == "MAP000" {   // v4.283 (A): Control3/4Stage1 ctor-time enemies (createObjects0)
            spawnNow283("Disc1", 1830, 1116, [128, 64], 45, 1, 31)
            spawnNow283("Stander1", 2204, 1100, [100, 100], 40, 1, 32)
            spawnNow283("Stander1", 2508, 1116, [170, 80], 60, 1, 33)
            spawnNow283("Stander1", 2464, 1156, [150, 64], 40, 1, 34)
        }
        if inStage, stage == "MAPBOSS3", let k = cfg?.enemies["Cooler"] {
            coolerSeen = true
            // Boss 3: three Coolers (ctor file 0xE1990 args x, y, index, z, mid, HP:
            // (1652,189,1,0,7,240), (1692,235,2,0,26,240), (1678,214,3,56,68,125)).
            // v4.175: drawn with B3BACK sprites via CoolerShow (file 0xE1950): top-left
            // at (x-17, y-61+16-mid) = tops 137/164/101; m7a stores cy-top for the draw loop.
            for (cx, cy, chp, top) in [(1652, 181, 240, 137), (1692, 227, 240, 164), (1678, 206, 125, 101)] as [(CGFloat, CGFloat, Int, CGFloat)] {
                let node = ActorNode(set: "B3BACK"); addChild(node); nextID += 1
                enemies.append(Enemy(id: nextID, kind: "Cooler", node: node, state: Combat.State(hp: chp), x: cx, y: sceneY(cy), strong: false))
                enemies[enemies.count - 1].bTargetX = 50   // v4.172: Cooler spin-up counter +0x4d (ctor file 0xE1990)
                enemies[enemies.count - 1].m7a = Int(cy - top)
                enemies[enemies.count - 1].fr = 71
                initEnemyZ(enemies.count - 1)   // v4.180: Cooler +0x2a = BaseHeight + zArg (0/0/56)
                enemies[enemies.count - 1].groundZ = cx == 1678 ? 356 : 300
                enemies[enemies.count - 1].eZ = enemies[enemies.count - 1].groundZ
                node.position = CGPoint(x: cx - 17, y: sceneY(top)); node.zPosition = 2000 - sceneY(cy); node.showSprite(71)
            }
        }
        if carry { carry = false; gateGrace = 90; _ = loadMaxHP(); pHP = min(pHP, maxHP) }
        else { gems = 0; pHP = loadMaxHP(); otherHP = otherMaxHP; partnerDown = false; reviveCharge = 0; otherHeat = 0; otherHeatPending = 0; godTimer = 0; heat = 0; heatPending = 0; lives = 2; rockets = 0; powerGloves = 0; speedGloves = 0; rollers = 0; jumpShoes = 0; powerGloveTimer = 0; speedGloveTimer = 0; rollerTimer = 0; rocketTimer = 0; jumpShoesTimer = 0; freezeTimer = 0; bombs = 0; mines = 0; specialKey = 0; cards = 0; arrivedFromCode = 0; arrivedStartPoint = 0 }   // v4.225: specialKey/cards too — a new game used to inherit them (restoreSave reassigns them after this reset)
        invuln = 0; for p in planted { p.node.removeFromParent() }; planted = []; for r in rocketFlying { r.node.removeFromParent() }; rocketFlying = []; pstate = .idle; deadT = 0; spawnTimer = 30
        enterStand(); idleTick = 0; moveQX = 0; moveQY = 0; prevQX = 0; prevQY = 0; lastReleaseDirX = 0; landingEndT = 0; jumpHigh = false   // v4.226: fresh Stand on stage entry
        hitThisAttack = []; queuedNext = false; comboConnected = false; hitstopT = 0; airAttackMove = -1; catchEnemyId = -1; chargeStored = 0   // v4.227
        rng = SplitMix64(seed: 2024)
        refreshPlayer()
        if !(dropT >= 0 && dropHalf) { startDialog() }   // v4.147: with an entry drop the dialog starts on landing (exe: first TalkBox 180 ticks in, long after the ~27-tick fall; MAPBOSS1/MAPBOSS3 have no opening dialog so this is a no-op there)
    }

    private func loadMaxHP() -> Int {
        // v4.225: DOS initLevel max energy (+0x103): Lv1 56, Lv2 76, Lv3 108,
        // Lv4 164, Lv5 216, Sp 216 (both characters; CPU Lv1 file 0x71502).
        // The old value read damageTable 0x160 (50/55/60/65/70/90) — 0x15f/
        // 0x160 are thunder range fields, not HP. The HUD bar is a single
        // 108px segment scaled by pHP/maxHP, so 216 maps to a full bar and
        // can never overflow the frame (DOS draws up to 3x108 segments).
        maxHP = Self.maxHPForLevel(level)
        return maxHP
    }
    private var playerDead: Bool { if case .dead = pstate { return true } else { return false } }

    // MARK: save (v4.132/v4.133) — two auto-save slots, Documents/EPoppleSave1/2.json (see SaveStore.swift).
    /// While true, autoSave() is suppressed: restoreSave sets the stage, which would
    /// otherwise snapshot the pre-restore, freshly wiped state over the save file.
    private var isRestoring = false
    /// The slot this run auto-saves into (v4.133). Set by ArenaView when a title
    /// Start is applied: a new game gets a free slot (or the oldest when both are
    /// full), a continue gets the saved run's slot. Default 1 keeps the v4.132
    /// behaviour for standalone Arena-tab play (which has no title Start).
    var activeSlot = 1
    /// Snapshot of the run state for CONTINUE. Nil in the flat arena (stage "").
    func saveSnapshot() -> SaveData? {
        guard inStage, !stage.isEmpty else { return nil }
        return SaveData(slot: activeSlot, character: character, level: level, stage: stage, lives: lives, gems: gems, score: 0, specialKey: specialKey, cards: cards, bombs: bombs, mines: mines, rockets: rockets, specialRoomDone: specialRoomDone, warpActive: warpActive, snowBomb1Done: snowBomb1Done, snowBomb2Done: snowBomb2Done, pickedKeyDisks: pickedKeyDisks.sorted(), speakerPasswordSolved: speakerPasswordSolved, speakerPowerOn: speakerPowerOn, speakerBridgeDone: speakerBridgeDone, map003EventStage: map003EventStage, map002ArenaDone: arenaDone, map004HQStage: map004HQStage, map000Event3Stage: map000Ev3Stage, map000Event4Done: map000Ev4Done, map000CondenserDone: map000CondenserDone, map002KidStage: map002KidStage, map002PlatDone: map002PlatDone, map004CardStage: map004CardStage, map004PuzzleDone: map004PuzzleDone, map001OldStage: map001OldStage, jailGemDone: jailGemDone, map006PunchDone: map006PunchDone, map006BonusDone: map006BonusDone, map006Rock280Done: map006Rock280Done, map006Rock264Done: map006Rock264Done, extraCondensersDone: extraCondensersDone.sorted(), map004Statue10Done: map004Statue10Done, otherLevel: otherLevel, otherGems: otherGems, hp: pHP, otherHP: otherHP, boss1Done: boss1Done, boss2Done: boss2Done, boss3Done: boss3Done, map004KeyDone: map004KeyDone, powerGloves: powerGloves, speedGloves: speedGloves, rollers: rollers, jumpShoes: jumpShoes, pickedItems: pickedItems.sorted(), map004SmallRockStage: map004SmallRockStage, map003IronPostDone: map003IronPostDone)   // v4.226: timed-item counts   // v4.225: boss gate flags + MAP004 rock key   // v4.206: inactive character level/gems
    }
    /// Write the current run state to the run's save slot (stage entry / level-up only;
    /// never per tick). No-op in the flat arena or while restoring.
    private func autoSave() {
        guard !isRestoring, let s = saveSnapshot() else { return }
        SaveStore.save(s, slot: activeSlot)
        GameLog.log("SAVE auto slot=\(activeSlot) stage=\(s.stage) level=\(s.level) lives=\(s.lives) gems=\(s.gems)")
    }
    /// Continue a saved run: fresh stage entry (full HP, stage-start spawn, like the
    /// DOS load screen) with the saved character/level/inventory restored afterwards.
    /// reset() always clears lives (and gems/bombs/mines/rockets/specialKey/cards
    /// when carry is false, v4.225), so the saved fields are assigned AFTER the
    /// stage reset below.
    func restoreSave(_ s: SaveData) {
        isRestoring = true
        defer { isRestoring = false }
        carry = false; arrivedFromCode = 0; arrivedStartPoint = 2   // v4.222: DOS load screen StartPoint 2 (MAP000 has no SP2 branch -> SP0 fallback in stageEntry)
        // v4.166: SnowBomb flags must be set BEFORE the stage build below —
        // rebuildSnowPunches reads them to choose tall stacks + walls vs
        // 2-segment remnants + opened cells, so a continue into MAP006 stays open.
        snowBomb1Done = s.snowBomb1Done; snowBomb2Done = s.snowBomb2Done
        pickedKeyDisks = Set(s.pickedKeyDisks)   // v4.168: before buildStage/reset — rebuildItems and the quest elevators read it
        pickedItems = Set(s.pickedItems)   // v4.228: before buildStage/reset — rebuildItems reads it
        speakerPasswordSolved = s.speakerPasswordSolved; speakerPowerOn = s.speakerPowerOn; speakerBridgeDone = s.speakerBridgeDone   // v4.178: before buildStage — Elevator3 gating reads it
        map003EventStage = s.map003EventStage   // v4.188: before buildStage — disk 62/63 spawn gating reads it
        arenaDone = s.map002ArenaDone   // v4.190: before buildStage — arena arming + Diod spawn gating read it
        map004HQStage = s.map004HQStage   // v4.191: before buildStage — HQ/statue/plain spawn gating reads it
        map000Ev3Stage = s.map000Event3Stage; map000Ev4Done = s.map000Event4Done; map000CondenserDone = s.map000CondenserDone   // v4.193: before buildStage — Event3/4 arming reads them
        map002KidStage = s.map002KidStage; map002PlatDone = s.map002PlatDone   // v4.194: before buildStage — kid/platform arming + key gating read them
        map004CardStage = s.map004CardStage; map004PuzzleDone = s.map004PuzzleDone   // v4.195: before buildStage — card gating + SunkBlock pair read them
        map001OldStage = s.map001OldStage   // v4.196: before buildStage — KeyOldman/SpecialKey/Jail gating reads it
        jailGemDone = s.jailGemDone   // v4.283
        map006PunchDone = s.map006PunchDone; map006BonusDone = s.map006BonusDone; map006Rock280Done = s.map006Rock280Done; map006Rock264Done = s.map006Rock264Done   // v4.197: before buildStage — Stage6Control1/5 arming + gate-rock spawns read them
        extraCondensersDone = Set(s.extraCondensersDone)   // v4.198: before buildStage/reset — remnant drawing reads it
        map004Statue10Done = s.map004Statue10Done   // v4.200: before buildStage — Stander1 tag + statue gating read it
        boss1Done = s.boss1Done; boss2Done = s.boss2Done; boss3Done = s.boss3Done; map004KeyDone = s.map004KeyDone; map004SmallRockStage = s.map004SmallRockStage; map003IronPostDone = s.map003IronPostDone   // v4.225: before buildStage — rebuildRocks reads map004KeyDone; stepGates reads the boss flags
        if pickedKeyDisks.contains(63) { map003EventStage = max(map003EventStage, 4) } else if pickedKeyDisks.contains(62), map003EventStage < 2 { map003EventStage = 2 }   // pre-v4.188 saves
        if character != s.character { character = s.character }   // didSet: rebuildPlayer + reset
        if level != s.level { level = s.level }                   // didSet: rebuildPlayer
        if stage == s.stage { buildStage(); reset(); syncBgm() } else { stage = s.stage }  // didSet: buildStage + reset + syncBgm (+ autoSave, suppressed)
        lives = s.lives; gems = s.gems
        specialKey = s.specialKey; cards = s.cards
        bombs = s.bombs; mines = s.mines; rockets = s.rockets
        powerGloves = s.powerGloves; speedGloves = s.speedGloves; rollers = s.rollers; jumpShoes = s.jumpShoes   // v4.226 (timers start at 0)
        otherLevel = s.otherLevel; otherGems = s.otherGems   // v4.206
        // v4.239: separate HP per character; old saves (hp/otherHP = -1)
        // keep the old full-HP CONTINUE for both. A saved partnerDown
        // (otherHP 0) is preserved; revive charge restarts at 0.
        otherHP = s.otherHP >= 0 ? min(otherMaxHP, s.otherHP) : otherMaxHP
        partnerDown = otherHP <= 0; reviveCharge = 0; otherHeat = 0; otherHeatPending = 0
        selectedItem = [bombs, mines, rockets, cards, powerGloves, speedGloves, rollers, jumpShoes].firstIndex(where: { $0 > 0 }) ?? 0
        warpActive = s.warpActive
        markWarpVisited()   // v4.139: a pre-v4.139 save has no visited set; the stage being continued into is visited
        // Entering the special room clears the flag in the exe (state 2 writes 0), so a
        // continue INTO the room restarts it with the flag clear, like a fresh entry.
        specialRoomDone = s.stage == "MAPSPCL" ? false : s.specialRoomDone
        pHP = s.hp > 0 ? min(maxHP, s.hp) : maxHP   // v4.239: saved active HP (old saves: full)
        onStageChange?(stage); onLevelChange?(level)
        GameLog.log("SAVE continue slot=\(s.slot) char=\(s.character) level=\(s.level) stage=\(s.stage) lives=\(s.lives) gems=\(s.gems)")
        onStatus?("CONTINUE \(s.character) Lv\(s.level) \(s.stage)")
    }

    /// v4.166: fresh-run progress reset for a title new game — DOS initNewGame
    /// (file 0x6D4A0) sets every Stage1..7SAVE byte to 1 (pending) and clears
    /// the warp-active flags; the port clears the equivalents it tracks.
    /// Standalone Arena-tab stage picks do not call this (debug behaviour).
    func resetProgressForNewGame() {
        snowBomb1Done = false; snowBomb2Done = false
        warpActive = []; specialRoomDone = false; pickedKeyDisks = []; pickedItems = []   // v4.228
        speakerPasswordSolved = false; speakerPowerOn = false; speakerBridgeDone = false   // v4.178
        map003EventStage = 0; map003PendingEvent = 0   // v4.188
        arenaDone = false   // v4.190
        map004HQStage = 0   // v4.191
        map000Ev3Stage = 0; map000Ev4Done = false; map000CondenserDone = false   // v4.193
        map002KidStage = 0; map002PlatDone = false   // v4.194
        map004CardStage = 0; map004PuzzleDone = false   // v4.195
        map001OldStage = 0   // v4.196
        jailGemDone = false   // v4.283
        map006PunchDone = false; map006BonusDone = false; map006Rock280Done = false; map006Rock264Done = false   // v4.197
        extraCondensersDone = []   // v4.198
        map004Statue10Done = false   // v4.200
        boss1Done = false; boss2Done = false; boss3Done = false; map004KeyDone = false; map004SmallRockStage = 0; map003IronPostDone = false   // v4.225
        specialKey = 0; cards = 0   // v4.225: a new game starts with no keys/cards (reset() non-carry also zeroes them)
        otherLevel = "1"; otherGems = 0; selectedItem = 0   // v4.206
        otherHP = otherMaxHP; partnerDown = false; reviveCharge = 0; otherHeat = 0; otherHeatPending = 0   // v4.239
        powerGloves = 0; speedGloves = 0; rollers = 0; jumpShoes = 0   // v4.226
        powerGloveTimer = 0; speedGloveTimer = 0; rollerTimer = 0; rocketTimer = 0; jumpShoesTimer = 0
        GameLog.log("SAVE new game progress reset (snowBomb/warp/specialRoom/keyDisks)")
    }

    // MARK: input
    // v4.233: input buffering (RBOFF-style responsiveness): an attack
    // pressed during run-jump landing End / hurt, or a jump pressed
    // while airborne / landing, is remembered for 0.15 s and fired the
    // tick the player can act, instead of being dropped. Dialog /
    // cutscene locks never buffer (no surprise action afterwards).
    private var bufferedAttackUntil = Date.distantPast
    private var bufferedJumpUntil = Date.distantPast
    func attackPressed(buffered: Bool = false) {
        if tagT >= 0 { return }   // v4.239: inputs locked during tag warp
        if !buffered { attackHeld = true }   // v4.227: hold state drives Powering + tired gate (touch + gamepad both call this)
        if gameOverPhase == 2 && gameOverT >= 77 { finishGameOver(); return }
        if gameOverPhase > 0 { return }
        if warpTransitActive { finishWarpTransit(); return }   // v4.284: ATTACK skips the star-sky pan
        if hqEventActive { advanceHQEvent(); return }
        if dialogActive { advanceDialog(); return }
        if landingEndT > 0 { bufferedAttackUntil = Date().addingTimeInterval(0.15); return }   // v4.233
        if locked { return }
        if case .hurt = pstate { bufferedAttackUntil = Date().addingTimeInterval(0.15); return }   // v4.233
        // Both buttons together = thunder (held state or the 12-tick press window, v4.233).
        if jumpHeld || tickNow - lastJumpTick <= 12, tryThunder() { lastAttackTick = tickNow; return }   // v4.233: 6 ticks at 30Hz = 12 at 60Hz
        lastAttackTick = tickNow
        switch pstate {
        case .idle:
            if jumpT >= 0 || fallT >= 0 {
                // v4.227 airborne attacks: run jump -> RunJumpAttack; normal
                // jump with direction held -> JumpMoveAttack, else JumpAttack.
                guard airAttackMove < 0 else { return }
                let moving = abs(move.dx) > 0.35 || abs(move.dy) > 0.35
                airAttackMove = jumpKind != 0 ? 9 : (moving ? 7 : 6)
                airAttackT = 0; hitThisAttack = []; comboConnected = false; hitstopT = 0
                GameLog.log("ATTACK air move=\(airAttackMove) jumpKind=\(jumpKind)", key: "attack")
            } else if moveState == .run {
                startAttack(8)   // RunAttack
            } else {
                startAttack(0)
            }
        case .attack(let m, let t):
            // Chain press: only after the stage's counter window and only
            // if the stage connected; heat is gained on the press.
            if let next = nextComboStage(m) {
                let spec = moveSpec(m)
                if comboConnected, t > spec.chainAfter, !queuedNext {
                    queuedNext = true; heatPending += spec.chainHeat
                    GameLog.log("CHAIN \(m)->\(next) t=\(t) heat+\(spec.chainHeat)", key: "attack")
                } else if m == 0, character == "CPU", !comboConnected {
                    startAttack(0)   // whiff press restarts Attack1
                }
            }
        case .catchHold:
            startCatchThrow(13)   // neutral (attack button) = CatchMiddle
        case .dead:
            advanceDeath()
        default: break
        }
    }
    /// v4.227: ATTACK release. Releasing Powering at charge >= 30 fires
    /// PowerAttack; below that the charge is lost (tired check applies).
    func attackReleased() {
        attackHeld = false
        if case .powering(let charge) = pstate {
            if charge >= 30 {
                chargeStored = charge
                GameLog.log("POWERATTACK charge=\(charge)")
                startAttack(10)
            } else if heat > 74 {
                let dur = (heat > 102 ? 86 : (heat > 96 ? 64 : (heat > 80 ? 42 : 20))) + 1
                pstate = .tired(dur, 0); enterStand()
            } else { pstate = .idle; enterStand() }
        }
    }
    func jumpReleased() { jumpHeld = false }

    /// v4.225: leave .dead — revive while lives remain, else game over.
    /// Called by ATTACK (skip) and by stepPlayer after the death wait.
    /// v4.263: revive/respawn pose reset (user screenshot: after death
    /// and revival the character stayed in a lying/tilted pose). Death
    /// can interrupt an air attack, landing-End, hurt slide or run;
    /// advanceDeath only reset pstate to .idle, so refreshPlayer kept
    /// showing the frozen air-attack frame (airAttackMove >= 0 branch,
    /// and stepAirAttack never clears it once jumpT/fallT are -1) or
    /// the run/walk cycle. Reset every pose-driving counter so revival
    /// lands in the normal stand cycle with control restored.
    private func resetPoseForRevive() {
        enterStand(); idleTick = 0; walkTick = 0; runT = 0
        landingEndT = 0; airAttackMove = -1; airAttackT = 0
        hitstopT = 0; queuedNext = false; comboConnected = false
        hurtVX = 0; hurtTier = 1; lastReleaseDirX = 0
    }
    private func advanceDeath() {
        guard playerDead else { return }
        // v4.239 TagTeam: active death with the partner alive is a
        // forced tag, not a life loss (mod PlayerDeath._on_zero_health:
        // both_alive -> activate_revive + character_switch). The downed
        // character revives via chargeRevive(). Pit deaths tag in at
        // the stage-entry spawn instead of inside the chasm.
        if !partnerDown, otherHP > 0, tagT < 0 {
            partnerDown = true; reviveCharge = 0; reviveLastChargeTick = -100
            if playerOverPit() || pz < 0 {
                px = spawnPoint.x; py = spawnPoint.y; lastGood = spawnPoint
                if let f = floorMap { let h = f.z(Int(px), Int(mapH - py)); zAbs = f.isReal(h) ? CGFloat(h) : 0 }; lastGoodZ = zAbs
            }
            fallT = -1; pitDeadT = -1; pitLiftT = -1; pz = 0; invuln = 0; heatPending = -108
            pstate = .idle; resetPoseForRevive()   // v4.263
            GameLog.log("TAG forced (death) lives=\(lives) partner hp=\(otherHP)/\(otherMaxHP) stage=\(stage)")
            performSwap(forced: true)
            return
        }
        if lives > 0 {                       // A_Dead (0x6E5C0): lives-- then revive in place with full HP, gauge cleared (+0x9a = -108)
            lives -= 1; pHP = maxHP; otherHP = otherMaxHP; partnerDown = false; reviveCharge = 0; heatPending = -108; invuln = 60; pstate = .idle; resetPoseForRevive()   // v4.239: life loss restores both characters (mod stage reset); v4.263 pose reset
            // A_DecideDead (0x6e7e0): position = the saved creation point (+0x8a/+0x8e); the exe then drops the player in from above the screen (state 0x41, not drawn here)
            px = spawnPoint.x; py = spawnPoint.y; lastGood = spawnPoint; jumpT = -1; fallT = -1; pitDeadT = -1; pitLiftT = -1; pz = 0
            dropZ = max(0, cam.position.y + size.height / 2 - py) + 30; dropT = 0    // exe 0x6e91a: z = screen y of the player + 30 (just above the top edge)
            if let f = floorMap { let h = f.z(Int(px), Int(mapH - py)); zAbs = f.isReal(h) ? CGFloat(h) : 0 }; lastGoodZ = zAbs
            GameLog.log("REVIVE lives=\(lives) spawn=(\(Int(spawnPoint.x)),\(Int(spawnPoint.y))) stage=\(stage.isEmpty ? "flat" : stage)")
        } else {
            GameLog.log("GAMEOVER lives=0 stage=\(stage.isEmpty ? "flat" : stage)")
            startGameOver()   // v4.159: exe gameOver sequence (letters + EffectQuake2), then title/reset
        }
    }

    func jumpPressed(buffered: Bool = false) {
        if tagT >= 0 { return }   // v4.239
        if !buffered { jumpHeld = true }   // v4.227 hold state (thunder chord)
        if dialogActive || bossWalk || locked { return }
        if landingEndT > 0 || jumpT >= 0 {   // v4.233: buffer for the landing tick; v4.234: never during a pit fall (fallT) — no jump out of the chasm
            if !buffered { bufferedJumpUntil = Date().addingTimeInterval(0.15) }
            return
        }
        if fallT >= 0 { return }   // v4.234: A_Fall has no jump input
        // Both buttons together = thunder attack.
        if attackHeld || tickNow - lastAttackTick <= 12, tryThunder() { lastJumpTick = tickNow; return }   // v4.233: scaled x2
        lastJumpTick = tickNow
        guard case .idle = pstate, jumpT < 0, fallT < 0 else { return }
        // v4.226: jump type by ground state — Run/RunFast gives the short
        // run jump, or the long one once the run counter reaches 17;
        // Stand/Walk(/WalkFast) gives the steerable normal jump (A_JumpHigh
        // table while JumpShoes is active). Takeoff sound by state as in
        // the exe: A_Stand/A_Walk -> 0 JUMPS1 (CPU) / 2 JUMPS2 (FAN),
        // A_Run/A_RunFast -> 1 JUMPR1 / 3 JUMPR2.
        jumpT = 0; pz = 0; jumpPeakZ = 0; jumpFromH = floorH(px, py)   // v4.273/v4.277
        jumpRun = moveState == .run
        jumpKind = jumpRun ? (runT >= 17 ? 2 : 1) : 0
        jumpHigh = jumpKind == 0 && jumpShoesTimer > 0
        jumpLen = [32, 31, 39][jumpKind]
        jumpDirX = player.facingLeft ? -1 : 1
        lastGood = CGPoint(x: px, y: py); lastGoodZ = zAbs
        lastReleaseDirX = 0   // no double-tap carry across a jump
        GameLog.log("JUMP kind=\(jumpKind) high=\(jumpHigh) runT=\(runT) pos=(\(Int(px)),\(Int(py))) stage=\(stage.isEmpty ? "flat" : stage)", key: "jump")
        enterStand()
        Sfx.playSound(character == "FAN" ? (jumpRun ? 3 : 2) : (jumpRun ? 1 : 0))
    }
    /// v4.199: player thunder attack (exe state 0x32, A_ThunderAttack file 0x8ACC0
    /// CPU / 0x95610 FAN). Reachability: A_Stand/A_Walk/A_Attack1 etc. enter state
    /// 0x32 when both button bytes DS:0x6d50 and DS:0x6d51 are in {1,3} (e.g.
    /// A_Attack1 file 0x8AEBA, A_Stand file 0x8CAE5) — both buttons together. The
    /// +0x36 < 6 gate at entry compares max HP (ctor 56 at Lv1) and never fires.
    /// Effect: frame 2238+t (CPU) / 2225+t (FAN), scanThunderAttack (file 0x86A20)
    /// at t 0 (CPU) / t 5 (FAN) hits every enemy in the body box (|dx| < +0x160
    /// half-width, |dy| < +0x15f depth, |z| < 60, not +0x35 & 4) through
    /// setThunderAttacked (Realactor file 0x89920: HP -= field 0x16f damage,
    /// pending state 0x4b, +0x35 = 0), player HP -= 5, sound 13/14
    /// (THUNDER1/THUNDER2), palette flash (v4.285: setThunderPalette, below), 42 ticks, then tired by
    /// heat tier (+0x96: >102/96/80 -> 86/64/42, else 20; state 0x3b). Port input:
    /// ATTACK and JUMP pressed within 12 ticks of each other while idle/attacking (v4.233: 6 at 30Hz).
    private var thunderOverlay: SKSpriteNode?   // v4.285: setThunderPalette dim (z below HUD, above world)
    private var tickNow = 0
    private var lastAttackTick = -100, lastJumpTick = -100
    private func tryThunder() -> Bool {
        guard !dialogActive, !locked, landingEndT == 0, jumpT < 0, fallT < 0 else { return false }
        switch pstate { case .idle, .attack: break; default: return false }
        enterStand(); lastReleaseDirX = 0
        pstate = .thunder(0)
        GameLog.log("THUNDER start char=\(character) level=\(level)")
        return true
    }
    private func stepThunder(_ t: Int) {
        // v4.285: setThunderPalette(pct) (file 0x133C0) scales the snapshot DAC
        // (entries 0x00-0x2B, 0x40-0xC3, 0xCE-0xFF; HUD ranges excluded) by
        // pct/100 each tick: pct = t < 20 ? 100 - t : t + 58 (CPU file 0x647D1,
        // FAN file 0x6F0C8), restored to 100 at the end (file 0x64800). The port
        // dims the world (not the HUD) with a black overlay alpha = 1 - pct/100,
        // peaking at 0.22 on tick 20.
        if thunderOverlay == nil {
            let o = SKSpriteNode(color: .black, size: size); o.zPosition = 5900
            cam.addChild(o); thunderOverlay = o
        }
        thunderOverlay?.size = size
        thunderOverlay?.alpha = CGFloat(t < 20 ? t : 42 - t) / 100
        let scanT = character == "FAN" ? 5 : 0
        if t == scanT {
            let dmg = Combat.damageTable["Player\(character)Level\(level)"]?["0x16f"] ?? 2
            // v4.227 range: |dx| < 0x160, |dy| < 0x15f, |dz| < 60 by level.
            let rangeX = CGFloat([50, 55, 60, 65, 70, 90][levelIdx])
            let rangeY = CGFloat([80, 90, 100, 110, 120, 150][levelIdx])
            Sfx.playSound(character == "FAN" ? 14 : 13)
            pHP -= 5
            if pHP <= 0 { pHP = 0; pstate = .dead; thunderOverlay?.alpha = 0; Sfx.play(character == "FAN" ? "DIE2P" : "DIE1P"); onStatus?("dead"); GameLog.log("DEAD cause=thunder"); return }
            for i in enemies.indices where !enemies[i].dead && enemies[i].fallT < 0 && !Self.reactUnhittable(enemies[i]) && !boss1Unhittable(enemies[i]) && !motorBossUnhittable(enemies[i]) && !megatronUnhittable(enemies[i]) && !ockUnhittable(enemies[i]) {   // v4.229: thunder scan respects +0x35
                guard abs(enemies[i].x - px) < rangeX, abs(enemies[i].y - py) < rangeY, abs(enemies[i].lift - pz) < 60 else { continue }
                var st = enemies[i].state
                _ = Combat.hit(enemy: enemies[i].kind, state: &st, damage: dmg, attackType: 0x4f, rng: &rng)
                enemies[i].state = st
                enemies[i].node.flash()
                if st.hp > 0 {
                    // setThunderAttacked pending state 0x4b: shake in place, unhittable.
                    if enemies[i].kind == "WalkBomb" {
                        // v4.286: thunder pending 0x4b handler frame offset+41+t%33, >100 ticks.
                        enemies[i].bs = 0x4a; enemies[i].bt = 0; enemies[i].react = 0; enemies[i].stun = 0
                        enemies[i].mHold = 12; enemies[i].m7a = 2
                    } else if Self.reactSpecs[enemies[i].kind] != nil || enemies[i].kind == "Mouse" || enemies[i].kind == "Condens" {
                        enemies[i].react = 0x4b; enemies[i].reactT = 0; enemies[i].reactDur = 30
                        enemies[i].reactBase = enemies[i].fr ?? cfg?.enemies[enemies[i].kind]?.walkBase ?? 0
                        enemies[i].reactDiv = 1; enemies[i].reactMod = 0
                        enemies[i].reactUnhitFrom = 0; enemies[i].reactAir = false; enemies[i].reactRoll = 0
                        enemies[i].stun = 0; enemies[i].mHold = 12; enemies[i].m7a = 2
                        if enemies[i].bs >= 10 || enemies[i].bs == 1 { enemies[i].bs = 0; enemies[i].bt = 0 }
                    } else if enemies[i].kind == "Ocking2" {
                        _ = ockHitReaction(i, attackType: 0x4f, dmg: dmg)   // v4.229
                    } else if enemies[i].kind == "Motor" {
                        _ = motorHitReaction(i, attackType: 0x4c, dmg: dmg)
                    } else {
                        enemies[i].stun = 10
                    }
                }
                if !ockIntercept(i), st.hp <= 0 { killEnemy(i) }   // v4.229: Ock thresholds checked on every hit
            }
        }
        if t >= 41 {
            thunderOverlay?.alpha = 0   // v4.285: setThunderPalette(100) at the end
            // v4.227: no forced tired (only heat > 74, tier+1) and no exit
            // invulnerability; the player is unhittable during thunder
            // itself (hurtPlayer guard).
            if heat > 74, !attackHeld {
                pstate = .tired((heat > 102 ? 86 : (heat > 96 ? 64 : (heat > 80 ? 42 : 20))) + 1, 0)
            } else { pstate = .idle }
            enterStand()
        } else {
            pstate = .thunder(t + 1)
        }
    }

    /// v4.199: player slip (exe state 0x13, A_Slip file 0x951C0 CPU / 0x9F540 FAN).
    /// Reachability: Banana::scanAttack (file 0xFE770) calls the player's
    /// setBodyAttacked (Realactor file 0x898D0: pending = bl, HP -= dmg) with
    /// bl = 0x13, dmg = 4 on body contact at equal z — so touching a Banana slips
    /// the player instead of a plain hurt. Frames 1127+t (CPU) / 1117+t (FAN),
    /// +0x35 = 4 (unhittable), z from the frame record, landing quake at counter
    /// > 10 (EffectQuake 1, counter reset to 20), stand again at counter > 0x9e.
    /// Port: slide in the facing direction decaying over ~159 ticks.
    private func startSlip() {
        if tagT >= 0 { return }   // v4.243: no slip/damage during beam-in
        if godTimer > 0 { return }
        if case .thunder = pstate { return }   // v4.227 unhittable during thunder
        pHP -= scaledIncomingDamage(4); invuln = max(invuln, 40)   // v4.242: DOS slip dmg 4 -> 3; slip state itself is unhittable (hurtPlayer guard); entry invuln preserved
        player.flash()
        Sfx.playSound(62)   // BANANA
        if pHP <= 0 { pHP = 0; pstate = .dead; Sfx.play(character == "FAN" ? "DIE2P" : "DIE1P"); onStatus?("dead"); GameLog.log("DEAD cause=slip"); return }
        // v4.234: a Banana touch during a pit fall must not cancel the fall
        // (it cleared fallT/pz, rescuing the player mid-chasm); the slip
        // slide is walled like stepPitFall and the fall resumes after.
        jumpT = -1; if fallT < 0 { pz = 0 }; landingEndT = 0; enterStand(); lastReleaseDirX = 0
        pstate = .slip(0)
        GameLog.log("SLIP start pos=(\\(Int(px)),\\(Int(py)))")
    }

    /// v4.206 Android-style swap, reworked v4.239 to the Mega Man X8
    /// 16-bit TagTeam Mod rules (user-provided source, TagTeam_Mod/ +
    /// System/CharacterManager.gd + Character.gd can_switch):
    /// - separate HP (and heat) per character; level/gems already were
    /// - manual tag needs both alive, 0.3 s cooldown after a tag, not
    ///   during a special move; mid-air tag IS allowed (the mod resets
    ///   horizontal velocity + air abilities on switch end)
    /// - presentation: game pauses, outgoing beams out (beam_in played
    ///   backwards, then ascends at 690 px/s), incoming beams in from
    ///   160 px above descending at 420 px/s; both done -> switch end
    /// - active death with partner alive: forced tag, no life loss,
    ///   0.75 s invulnerability; the downed partner revives at 2 HP
    ///   after 36 enemy hits/kills (min 0.2 s apart, CharSwitchRevive)
    /// Blocked during dialog, cutscenes (locked), warp transit, game
    /// over, pit fall/drop, non-idle player state, special room.
    func swapPressed() {
        guard tagT < 0, tagCooldown <= 0, !partnerDown, otherHP > 0 else { return }
        guard !dialogActive, !locked, !bossWalk, !warpTransitActive, gameOverPhase == 0,
              stage != "MAPSPCL", fallT < 0, dropT < 0, landingEndT == 0 else { return }
        guard case .idle = pstate else { return }
        performSwap(forced: false)
    }

    /// Shared tag execution (manual + forced after death). The logical
    /// swap happens at once; the warp presentation then runs (stepTag)
    /// while the world keeps stepping (v4.243, user request — the mod
    /// pauses; here only the player is locked/invulnerable).
    private func performSwap(forced: Bool) {
        let from = character, to = otherCharacter
        let facing = player.facingLeft
        // Outgoing ghost for the beam-out presentation.
        tagGhost?.removeFromParent(); tagBeam?.removeFromParent()
        let ghost = ActorNode(set: from + "LV" + (level == "Sp" ? "SP" : level) + "X")
        ghost.facingLeft = facing
        ghost.position = CGPoint(x: px, y: py + pz)
        ghost.zPosition = 2000 - py
        ghost.show(from == "FAN" ? 30 : 62)   // idle frame
        addChild(ghost); tagGhost = ghost
        // v4.247 MMX sequence: the beam column descends first and only
        // then the character materializes (user request). v4.248: beam
        // texture is the mod's actual beam sprite (x_sprites frame 0,
        // "beam" tag; user approved bringing the asset over), top-
        // anchored so it can extend downward to the ground point.
        let beam = SKSpriteNode(texture: Self.tagBeamTexture(),
                                size: CGSize(width: 24, height: 1))
        beam.anchorPoint = CGPoint(x: 0.5, y: 1)
        beam.position = CGPoint(x: px, y: py + 216)
        beam.blendMode = .add
        beam.zPosition = 1999 - py
        addChild(beam); tagBeam = beam
        // Exchange per-character state (level/gems/HP/heat).
        let targetLevel = otherLevel, targetGems = otherGems, targetHP = otherHP
        let targetHeat = otherHeat, targetHeatPending = otherHeatPending
        otherLevel = level; otherGems = gems; otherHP = max(0, pHP)
        otherHeat = heat; otherHeatPending = heatPending; otherHeatCool = 0   // v4.252: resting cooling starts now
        swappingCharacter = true
        character = to                 // didSet rebuilds sprites, no reset
        if level != targetLevel { level = targetLevel }   // didSet rebuilds at target level
        swappingCharacter = false
        gems = targetGems
        heat = targetHeat; heatPending = targetHeatPending
        player.facingLeft = facing
        _ = loadMaxHP(); pHP = min(targetHP, maxHP)
        hpDisplay = CGFloat(pHP)       // HUD gauge switches with the character (mod tween_switch_active_hp_bar)
        jumpT = -1; airAttackMove = -1; pz = 0   // mod: air abilities/horizontal velocity reset on switch
        moveQX = 0; moveQY = 0; enterStand()
        tagT = 0; tagForced = forced; tagAlpha = 0   // v4.247: incoming hidden until beam lands
        refreshPlayer(); publishControlState(force: true)
        Sfx.play("TAGSWAP")   // v4.241: mod beam sound (MMX Fade Out, pitch 1.19, -3.5 dB baked)
        GameLog.log("TAG \(from) Lv\(otherLevel) hp=\(otherHP)/\(otherMaxHP) -> \(to) Lv\(level) hp=\(pHP)/\(maxHP) forced=\(forced) stage=\(stage.isEmpty ? "flat" : stage)")
        autoSave()   // saved character/level/gems/HP + other* now reflect the tag
    }

    /// Tag warp presentation, one tick (world running), v4.247 MMX
    /// sequence (user: "빛줄기 다 내려오고 나서 캐릭이 나타나잖아"):
    /// ticks 1-10  beam column descends from above to the ground point
    ///             while the outgoing ghost dematerializes in place;
    /// ticks 11-18 incoming character materializes at the ground point
    ///             inside the full beam (alpha ramp with flicker);
    /// ticks 19-30 beam retracts upward and fades.
    /// Total 30 ticks = 0.5 s at 60. Player locked + invulnerable for
    /// the whole sequence; enemies keep stepping (v4.243). Air tag:
    /// jump is cancelled in performSwap (pz = 0), so the beam lands on
    /// the belt ground point and the character appears there.
    /// Ends with the 0.3 s tag cooldown and, after a forced tag,
    /// 0.75 s invulnerability.
    private func stepTag() {
        tagT += 1
        if let g = tagGhost {
            g.alpha = max(0, 1 - CGFloat(tagT) / 8)
            if tagT > 4 { g.position.y += 2 }
            if tagT >= 8 { g.removeFromParent(); tagGhost = nil }
        }
        if let b = tagBeam {
            let full: CGFloat = 220
            if tagT <= 10 {
                b.size.height = max(1, full * CGFloat(tagT) / 10)
                b.alpha = 0.9
            } else if tagT <= 18 {
                b.size.height = full
                b.alpha = 0.75 + 0.25 * sin(CGFloat(tagT) * 1.4)
            } else {
                let k = CGFloat(tagT - 18) / 12
                b.size.height = max(1, full * (1 - k))
                b.alpha = 0.9 * (1 - k)
            }
            b.size.width = 24 + 2 * sin(CGFloat(tagT) * 0.9)
        }
        if tagT <= 10 {
            tagAlpha = 0
        } else if tagT <= 18 {
            let k = CGFloat(tagT - 10) / 8
            tagAlpha = tagT % 2 == 0 ? k : min(1, k + 0.25)   // materialize flicker
        } else {
            tagAlpha = 1
        }
        refreshPlayer()
        if tagT >= 30 {
            tagT = -1; tagAlpha = 1
            tagBeam?.removeFromParent(); tagBeam = nil
            tagGhost?.removeFromParent(); tagGhost = nil
            tagCooldown = 18   // 0.3 s
            if tagForced { invuln = max(invuln, 45) }   // 0.75 s
            tagForced = false
            refreshPlayer()
        }
    }

    /// v4.248: tag beam texture — the mod's actual beam sprite
    /// (src/Actors/Player/x_sprites/x.png frame 0, Aseprite tag
    /// "beam", 8x48 blue/white streak; extracted from the user's
    /// archive with approval, tight-cropped and 4x nearest-upscaled
    /// to Effects/tagbeam.png 32x192, loose like Audio/TAGSWAP.flac).
    /// Nearest filtering keeps the pixel look in SD and HD alike.
    /// Falls back to the v4.247 generated gradient if the file is
    /// missing. Drawn once and cached; stretched by the beam node
    /// (24 wide, up to 220 tall), additive-blended.
    private static var cachedTagBeamTexture: SKTexture?
    private static func tagBeamTexture() -> SKTexture {
        if let t = cachedTagBeamTexture { return t }
        if let d = Library.data("Effects/tagbeam.png"), let img = UIImage(data: d) {
            let tex = SKTexture(image: img)
            tex.filteringMode = .nearest
            cachedTagBeamTexture = tex
            return tex
        }
        GameLog.log("TAG beam asset missing, generated fallback", key: "tagbeam")
        let w = 32, h = 64
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h))
        let img = renderer.image { ctx in
            for x in 0..<w {
                let d = abs(CGFloat(x) - CGFloat(w - 1) / 2) / (CGFloat(w) / 2)   // 0 centre, 1 edge
                let a = max(0, 1 - d * d)
                let col = UIColor(red: 0.65 + 0.35 * (1 - d), green: 0.9, blue: 1, alpha: a)
                col.setFill()
                ctx.fill(CGRect(x: x, y: 0, width: 1, height: h))
            }
            // vertical end fades
            for y in 0..<h {
                let edge = min(CGFloat(y), CGFloat(h - 1 - y)) / 10
                if edge < 1 {
                    UIColor(white: 0, alpha: (1 - edge) * 0.85).setFill()
                    ctx.fill(CGRect(x: 0, y: y, width: w, height: 1))
                }
            }
        }
        let tex = SKTexture(image: img)
        tex.filteringMode = .linear
        cachedTagBeamTexture = tex
        return tex
    }

    /// v4.239: CharSwitchRevive — while the partner is down, enemy
    /// hits/kills charge the revive (36 charges, min 0.2 s apart);
    /// full charge revives the partner at 2 HP, taggable again.
    private func chargeRevive() {
        guard partnerDown, tagT < 0 else { return }
        guard hudTick - reviveLastChargeTick >= 12 else { return }
        reviveLastChargeTick = hudTick
        reviveCharge += 1
        if reviveCharge >= 36 {
            reviveCharge = 0; partnerDown = false; otherHP = 2
            GameLog.log("TAG partner revived hp=2/\(otherMaxHP) stage=\(stage)")
            onStatus?("파트너 부활!")
            autoSave()
        }
    }

    /// v4.206: the Android item button shoots the current active item
    /// (InventoryManager ACTIVE_ITEM_BOMB / ACTIVE_ITEM_ROCKET_PUNCH;
    /// InputManager.IsItemShootButtonPressed). The port keeps mine + card
    /// reachable too: tap uses the selected item, long-press cycles the
    /// selection (ArenaView). v4.226: the cycle is bomb -> mine -> rocket
    /// -> card -> power glove -> speed glove -> roller -> jump shoes, with
    /// the timed items (4-7) included only while their count is > 0.
    /// Tapping a timed item activates it (consumes 1, 1000-tick timer);
    /// tapping rocket while its timer runs fires the fist, tapping it
    /// while inactive activates it instead of firing.
    func itemPressed() {
        if tagT >= 0 || ockDissolveT >= 0 { return }   // v4.239; v4.287 dissolve lock
        switch selectedItem {
        case 0: bombPressed()
        case 1: minePressed()
        case 2: rocketPressed()
        case 3: cardPressed()
        default: activateTimedItem(selectedItem)
        }
        publishControlState(force: true)
    }
    /// v4.217: `backward` is the gamepad LB shoulder (RB / touch
    /// long-press cycle forward as before).
    func cycleItemPressed(backward: Bool = false) {
        guard !dialogActive, !warpTransitActive, gameOverPhase == 0, ockDissolveT < 0 else { return }   // v4.287
        let counts = [bombs, mines, rockets, cards, powerGloves, speedGloves, rollers, jumpShoes]
        var next = selectedItem
        for _ in 0..<8 {
            next = (next + (backward ? 7 : 1)) % 8
            if next < 4 || counts[next] > 0 { break }
        }
        selectedItem = next
        Sfx.playSound(36)   // ITEMCHAN
        publishControlState(force: true)
        GameLog.log("ITEM select=\(selectedItem) bombs=\(bombs) mines=\(mines) rockets=\(rockets) cards=\(cards) power=\(powerGloves) speed=\(speedGloves) roller=\(rollers) shoes=\(jumpShoes)")
    }
    /// v4.290: tapping a slot in the bottom item bar selects it
    /// directly (user question). Same eligibility as cycling:
    /// bomb/mine/rocket/card are selectable even at count 0 (DOS
    /// carousel keeps them), timed items only while owned.
    func selectItemPressed(_ idx: Int) {
        guard !dialogActive, !warpTransitActive, gameOverPhase == 0, ockDissolveT < 0 else { return }
        let counts = [bombs, mines, rockets, cards, powerGloves, speedGloves, rollers, jumpShoes]
        guard idx >= 0, idx < 8, idx < 4 || counts[idx] > 0, idx != selectedItem else { return }
        selectedItem = idx
        Sfx.playSound(36)   // ITEMCHAN
        publishControlState(force: true)
        GameLog.log("ITEM select=\(selectedItem) bombs=\(bombs) mines=\(mines) rockets=\(rockets) cards=\(cards) power=\(powerGloves) speed=\(speedGloves) roller=\(rollers) shoes=\(jumpShoes)")
    }

    /// v4.226: activate a timed consumable (4 power / 5 speed / 6 roller /
    /// 7 jump shoes; rocket activation is in rocketPressed). Consumes one
    /// from inventory and (re)starts its 1000-tick timer. Blocked in the
    /// same situations as bomb/mine use (locked, run-jump End, non-idle,
    /// airborne) so it cannot be popped mid-cutscene or mid-jump.
    private func activateTimedItem(_ k: Int) {
        guard !locked, landingEndT == 0, jumpT < 0, fallT < 0, case .idle = pstate else { return }
        let name: String
        switch k {
        case 4: guard powerGloves > 0 else { return }; powerGloves -= 1; powerGloveTimer = Self.timedItemTicks; name = "PowerGlove"
        case 5: guard speedGloves > 0 else { return }; speedGloves -= 1; speedGloveTimer = Self.timedItemTicks; name = "SpeedGlove"
        case 6: guard rollers > 0 else { return }; rollers -= 1; rollerTimer = Self.timedItemTicks; name = "Roller"
        case 7: guard jumpShoes > 0 else { return }; jumpShoes -= 1; jumpShoesTimer = Self.timedItemTicks; name = "JumpShoes"
        default: return
        }
        Sfx.playSound(36)   // ITEMCHAN (item-select sound; no dedicated activation sample identified)
        onStatus?("\(name) ON")
        GameLog.log("ITEM activate \(name) ticks=\(Self.timedItemTicks) left=\([powerGloves, speedGloves, rollers, jumpShoes][k - 4]) stage=\(stage.isEmpty ? "flat" : stage)")
        autoSave()   // counts changed; keep CONTINUE inventory current
    }

    func bombPressed() { startUse(0) }
    func minePressed() { startUse(1) }
    /// v4.226: rocket is a timed item too — first tap consumes one and
    /// starts the 1000-tick window (no fist), taps inside the window fire
    /// the fist for free (A_RocketPunch). Fist flight/hit details are the
    /// next version; this is the timer + inventory model.
    func rocketPressed() {
        if rocketTimer > 0 { startUse(2); return }
        guard !locked, landingEndT == 0, jumpT < 0, fallT < 0, case .idle = pstate, rockets > 0 else { return }
        rockets -= 1; rocketTimer = Self.timedItemTicks
        Sfx.playSound(36)   // ITEMCHAN
        onStatus?("RocketPunch ON")
        GameLog.log("ITEM activate RocketPunch ticks=\(Self.timedItemTicks) left=\(rockets) stage=\(stage.isEmpty ? "flat" : stage)")
        autoSave()
    }
    private func startUse(_ k: Int) {
        if locked || landingEndT > 0 { return }
        guard case .idle = pstate, let ua = Self.useAnim[character], k < ua.count, (k == 0 ? bombs : (k == 1 ? mines : rocketTimer)) > 0 else { return }
        // v4.227: mine drop refused when the cell 20px ahead differs in
        // height by >= 15 (flat mode has no heights, always allowed).
        if k == 1, inStage, floorMap != nil {
            let dir: CGFloat = player.facingLeft ? -1 : 1
            let h0 = floorH(px, py), h1 = floorH(px + dir * 20, py)
            if let f = floorMap, f.isReal(h0), f.isReal(h1), abs(h1 - h0) >= 15 {
                GameLog.log("MINE drop refused h0=\(h0) h1=\(h1)")
                return
            }
        }
        enterStand(); lastReleaseDirX = 0
        pstate = .item(k, 0)
        // v4.227: mine drop sound is 15 MINEDROP (was the bomb throw sound).
        if k == 1 { Sfx.playSound(15) }
        else { Sfx.play(k == 2 ? "ROCKET" : (character == "FAN" ? "BOMBTHR2" : "BOMBTHR1")) }
    }

    /// Bomb: damage 16 to enemies within dx<40, depth<20 (ItemBomb.scanAttack). Mine: damage 12 within dx<20, depth<10 (ItemMine1.scanStepOn).
    private func blast(x: CGFloat, y: CGFloat, kind: Int, z: CGFloat = 0) -> Bool {
        // v4.227: bomb blast |dx|<40 |dy|<20 |dz|<20 and damages the player
        // too (16); mine z test |dz|<20 (player trigger/damage in stepPlanted).
        let (dmg, rx, ry, type): (Int, CGFloat, CGFloat, Int) = kind == 0 ? (16, 40, 20, 0x4c) : (12, 20, 10, 0x4d)
        var any = false
        for i in enemies.indices where !enemies[i].dead && enemies[i].fallT < 0 && !Self.motorUnhittable(enemies[i]) && !Self.reactUnhittable(enemies[i]) && !boss1Unhittable(enemies[i]) && !motorBossUnhittable(enemies[i]) && !megatronUnhittable(enemies[i]) && !ockUnhittable(enemies[i]) {
            guard abs(enemies[i].x - x) < rx, abs(enemies[i].y - y) < ry, abs(enemies[i].lift - z) < 20 else { continue }
            any = true
            var st = enemies[i].state
            _ = Combat.hit(enemy: enemies[i].kind, state: &st, damage: dmg, attackType: type, rng: &rng)
            enemies[i].state = st
            // v4.146: bomb/mine (attack types 0x4C/0x4D) send a surviving Motor to reaction state 6 (see motorHitReaction);
            // the reaction replaces the generic 10-tick stun and plays the exe's hit sound 4 (HITS) on top of EXPLODE.
            var motorSnd: String? = nil
            if enemies[i].kind == "Motor" && st.hp > 0 { motorSnd = motorHitReaction(i, attackType: type, dmg: dmg) }
            var bossSnd: Int? = nil
            if enemies[i].kind == "Boss1" && st.hp > 0 { bossSnd = boss1HitReaction(i, attackType: type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if enemies[i].kind == "MotorBoss" { bossSnd = motorBossHitReaction(i, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if enemies[i].kind == "Cooler" { bossSnd = coolerHitReaction(i) }
            if enemies[i].kind == "Megatron" { bossSnd = megatronHitReaction(i, attackType: type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if enemies[i].kind == "Ocking2" { bossSnd = ockHitReaction(i, attackType: type, dmg: dmg) }   // v4.229
            // v4.199: general hit reaction (also removes a stray duplicated Megatron line shipped in v4.198 that referenced undefined `r` here)
            var reactSnd: Int? = nil
            if motorSnd == nil && bossSnd == nil && st.hp > 0 { reactSnd = enemyHitReaction(i, attackType: type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if motorSnd == nil && bossSnd == nil && reactSnd == nil { enemies[i].stun = 10 }
            if st.hp > 0 { maybeStartGenericFall(i) }   // v4.181
            if let s = motorSnd { Sfx.play(s) }
            if let bs = bossSnd { Sfx.playSound(bs) }
            if let rs = reactSnd { Sfx.playSound(rs) }   // v4.199
            // HighQuality setAttacked (0x2ADC0) + tail: bomb/mine damage (attack types 0x4C/0x4D) also sends a surviving
            // HQ to the shield state 0x19 (95 ticks). No player stagger here: the exe's forced-stagger branch covers the
            // melee setAttacked path (see applyPlayerHits), not the 0x4B..0x4E branch.
            if enemies[i].kind == "HighQuality" && st.hp > 0 {
                enemies[i].bs = 0x19; enemies[i].bt = 0; enemies[i].stun = 0; enemies[i].fr = 140
            }
            enemies[i].node.flash()
            if !ockIntercept(i), st.hp <= 0 { killEnemy(i) }   // v4.229: Ock thresholds checked on every hit
        }
        if kind == 0, abs(px - x) < 40, abs(py - y) < 20, abs(pz - z) < 20, invuln == 0, godTimer == 0, !playerDead {
            hurtPlayer(16, fromX: x)
        }
        if kind == 0 || any {
            Sfx.play("EXPLODE")
            let ring = SKShapeNode(circleOfRadius: kind == 0 ? 40 : 20)
            ring.position = CGPoint(x: x, y: y + 8); ring.strokeColor = .orange; ring.fillColor = SKColor.orange.withAlphaComponent(0.4)
            ring.zPosition = 3000
            addChild(ring)
            ring.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
        return any
    }

    private func stepPlanted() {
        for i in planted.indices.reversed() {
            planted[i].t += 1
            if planted[i].kind == 0 {
                // v4.227 thrown bomb: z-throw (release z CPU 20 / FAN 16 set
                // in stepPlayer), gravity, bounce halving z-velocity
                // (BOMBBOND), blast box |dx|<40 |dy|<20 |dz|<20 incl. player.
                var b = planted[i]
                b.x += b.dir * (b.settled ? 1 : 3)
                if !b.settled {
                    b.z += b.vz; b.vz -= 1
                    if b.z <= 0 {
                        b.z = 0
                        if abs(b.vz) > 2 { b.vz = -b.vz / 2; sfxAt(20, x: b.x) }   // BOMBBOND (v4.230 spatial)
                        else { b.settled = true; b.vz = 0 }
                    }
                }
                planted[i] = b
                b.node.position = CGPoint(x: b.x, y: b.y + b.z)
                b.node.show(225 + (b.t / 8) % 3)
                let hit = enemies.contains { !$0.dead && abs($0.x - b.x) < 40 && abs($0.y - b.y) < 20 && abs($0.lift - b.z) < 20 }
                if hit || b.t >= 60 || !walkable(b.x, b.y) {
                    _ = blast(x: b.x, y: b.y, kind: 0, z: b.z); b.node.removeFromParent(); planted.remove(at: i)
                }
                continue
            }
            if planted[i].kind == 2 {
                // v4.286: exe ItemBomb state 0x15 (process VA 0x51DB0): frame
                // 225+(t/8)%3; explode when bounce parameter < 2 or t > 500.
                // x speed starts 3 px/tick, halves each landing; z velocity
                // is apex - gravity counter; landing sets apex = airtime*4/5.
                var b = planted[i]
                b.node.show(225 + (b.t / 8) % 3)
                if b.apex < 2 || b.t > 500 {
                    _ = blast(x: b.x, y: b.y, kind: 0, z: b.z)
                    b.node.removeFromParent(); planted.remove(at: i)
                    continue
                }
                let nx = b.x + b.dir * b.speed
                if walkable(nx, b.y) { b.x = nx } else { b.dir = -b.dir }
                let vz = b.apex - b.grav
                b.z += CGFloat(vz)
                b.grav += 1
                if vz < 0 { b.airT += 1 }
                if vz < 0 && b.z <= 0 {
                    b.z = 0
                    b.apex = b.airT * 4 / 5
                    b.speed /= 2
                    b.grav = 0; b.airT = 0
                    sfxAt(20, x: b.x)   // BOMBBOND
                }
                b.node.position = CGPoint(x: b.x, y: b.y + b.z)
                b.node.zPosition = 2000 - b.y
                planted[i] = b
                continue
            }
            // Mine: z test for both enemy and player triggers; the player
            // stepping on it takes 12.
            let p = planted[i]
            p.node.show(193 + (p.t / 3) % 4)
            if p.t % 30 == 0, abs(px - p.x) < 220 { sfxAt(16, x: p.x, throttle: 12) }   // v4.230 (A6): MINEBEEP
            let playerOn = abs(px - p.x) < 20 && abs(py - p.y) < 10 && pz < 20 && !playerDead
            let enemyHit = blast(x: p.x, y: p.y, kind: 1, z: 0)
            if playerOn || enemyHit {
                if playerOn, invuln == 0, godTimer == 0 { hurtPlayer(12, fromX: p.x) }
                if playerOn { Sfx.play("EXPLODE") }
                p.node.removeFromParent(); planted.remove(at: i)
            }
        }
    }

    // ---- v4.227 player combat model (DOS audit; file = addr + 0x36600) ----
    // Move ids: 0 Attack1, 1 Attack2, 2 Attack3, 3 Attack4 (CPU), 4 Final,
    // 5 LastFinal (CPU Lv5/Sp), 6 JumpAttack, 7 JumpMoveAttack, 8 RunAttack,
    // 9 RunJumpAttack, 10 PowerAttack, 11 CatchFront, 12 CatchBack,
    // 13 CatchMiddle. Combo stages by character/level: CPU Lv1-4
    // A1 A2 A3 A4 Final, Lv5/Sp + LastFinal; FAN Lv1/2 A1 A2 A3,
    // Lv3/4/5/Sp A1 A2 A3 Final. Seq mapping (initCurStateFuncPTR file
    // 0x8A3C0): CPU Lv1/2 = Seq1/2, Lv3/4 = Seq3, Lv5/Sp = Seq4;
    // FAN Lv1/2 = Seq1/2, Lv3/4/Sp = Seq3, Lv5 = Seq4.
    // A scan is one scanAttack/scanAttack2 call window: it rescans every
    // active tick (late entrants / newly hittable enemies connect) but an
    // enemy is hit once per scan, so two-scan moves hit twice and a long
    // active window does not hit the same enemy every tick.
    private struct MoveScan { let field: String; let type: Int; let lo: Int; let hi: Int; let freeze: Int; var dmgTable: [Int]? = nil }
    private struct MoveSpec {
        let frameBase: Int; var frameMod = 0; let dur: Int; let scans: [MoveScan]
        var seg: CGFloat = 18; var velFromFrame = false
        var chainAfter = -1; var chainHeat = 1   // chain press needs counter > chainAfter and a connected stage
    }
    private var levelIdx: Int { ["1": 0, "2": 1, "3": 2, "4": 3, "5": 4, "Sp": 5][level] ?? 0 }
    private var seqIdx: Int {
        if character == "FAN" { return [1, 2, 3, 3, 4, 3][levelIdx] }
        return [1, 2, 3, 3, 4, 4][levelIdx]
    }
    private func comboStages() -> [Int] {
        if character == "FAN" { return levelIdx < 2 ? [0, 1, 2] : [0, 1, 2, 4] }
        return levelIdx >= 4 ? [0, 1, 2, 3, 4, 5] : [0, 1, 2, 3, 4]
    }
    private func nextComboStage(_ m: Int) -> Int? {
        let stages = comboStages()
        guard let i = stages.firstIndex(of: m), i + 1 < stages.count else { return nil }
        return stages[i + 1]
    }
    private func moveSpec(_ m: Int) -> MoveSpec {
        let fan = character == "FAN", seq = seqIdx
        let seg36: CGFloat = fan ? 36 : 18   // FAN all attacks scanAttack2 36px; CPU 18 except jump/power noted
        switch m {
        case 0: // Attack1: CPU whiff 6 ticks (connected extends, see effectiveDur), active 0-1; FAN 21 ticks active 3-6
            return fan ? MoveSpec(frameBase: 1546, dur: 21, scans: [MoveScan(field: "0x161", type: 0x32, lo: 3, hi: 6, freeze: 2)], seg: 36, chainAfter: 15)
                       : MoveSpec(frameBase: 1558, dur: 6, scans: [MoveScan(field: "0x161", type: 0x32, lo: 0, hi: 1, freeze: 1)], chainAfter: 1)
        case 1: // Attack2: CPU 15 ticks active 1-5 chain >10; FAN 27 ticks active 11-18 chain >14, frame-record velocity
            return fan ? MoveSpec(frameBase: 1569, dur: 27, scans: [MoveScan(field: "0x162", type: 0x32, lo: 11, hi: 18, freeze: 2)], seg: 36, velFromFrame: true, chainAfter: 14)
                       : MoveSpec(frameBase: 1566, dur: 15, scans: [MoveScan(field: "0x162", type: 0x32, lo: 1, hi: 5, freeze: 2)], chainAfter: 10)
        case 2:
            if fan { // FAN Attack3 frame 2415: Seq1/2 active 13-18 dur 31 (Seq2 three scans 0x163/164/165);
                     // Seq3 active 10-12, Seq4 12-14, dur 23, dmg [0,0,10,12,15,22] type 0x4F, chains Final counter>14 heat+2.
                     // Files 0xA3040/0xA3350/0xA36C0/0xA3D80. The audit damage row spans the pack's 0x165 (Lv3=10)
                     // and 0x166 (Lv4/5/Sp=12/15/22), so it is tabled explicitly.
                if seq <= 2 {
                    var scans = [MoveScan(field: "0x163", type: 0x32, lo: 13, hi: 18, freeze: 8)]
                    if seq == 2 { scans += [MoveScan(field: "0x164", type: 0x32, lo: 13, hi: 18, freeze: 8),
                                            MoveScan(field: "0x165", type: 0x32, lo: 13, hi: 18, freeze: 8)] }
                    return MoveSpec(frameBase: 2415, dur: 31, scans: scans, seg: 36)
                }
                return MoveSpec(frameBase: 2415, dur: 23,
                                scans: [MoveScan(field: "0x166", type: 0x4f, lo: seq == 3 ? 10 : 12, hi: seq == 3 ? 12 : 14, freeze: 4, dmgTable: [0, 0, 10, 12, 15, 22])],
                                seg: 36, chainAfter: 14, chainHeat: 2)
            }
            // CPU Attack3 frame 1583+t, 29 ticks, active 7-15, frame-record velocity; chain window >15 is an
            // interpretation (audit gives no counter for A3->A4; press after the active window).
            return MoveSpec(frameBase: 1583, dur: 29, scans: [MoveScan(field: "0x163", type: 0x32, lo: 7, hi: 15, freeze: 2)], velFromFrame: true, chainAfter: 15)
        case 3: // CPU Attack4 frame 2493+t, dur 20 (Seq4 18), dmg 0x164, type 0x32; files 0x9FD70/0xA0870/0xA13C0/0xA1FF0.
                // Chain to Final heat+2; window >12 (after last active tick) is an interpretation.
            let win = [(2, 8), (2, 9), (2, 9), (9, 12)][seq - 1]
            return MoveSpec(frameBase: 2493, dur: seq == 4 ? 18 : 20,
                            scans: [MoveScan(field: "0x164", type: 0x32, lo: win.0, hi: win.1, freeze: seq == 4 ? 3 : 2)],
                            velFromFrame: true, chainAfter: 12, chainHeat: 2)
        case 4:
            if fan { // FAN Final frame 2651 active 8-13 (Seq4 8-15) dur 31 dmg 0x167; files 0xA3A90/0xA4150
                return MoveSpec(frameBase: 2651, dur: 31,
                                scans: [MoveScan(field: "0x167", type: 0x32, lo: 8, hi: seq == 4 ? 15 : 13, freeze: 12)], seg: 36)
            }
            // CPU Final frame 2515 (Seq4 2513); files 0xA0590/0xA1080/0xA1CB0/0xA2880.
            switch seq {
            case 1: return MoveSpec(frameBase: 2515, dur: 31, scans: [MoveScan(field: "0x166", type: 0x32, lo: 11, hi: 26, freeze: 6)], velFromFrame: true)
            case 4: return MoveSpec(frameBase: 2513, dur: 20,
                                    scans: [MoveScan(field: "0x165", type: 0x32, lo: 0, hi: 19, freeze: 6),
                                            MoveScan(field: "0x165", type: 0x4f, lo: 0, hi: 19, freeze: 10)],
                                    velFromFrame: true, chainAfter: 12, chainHeat: 2)   // Seq4 chains LastFinal heat+2; scan windows not in audit, whole move
            default: return MoveSpec(frameBase: 2515, dur: 27,
                                     scans: [MoveScan(field: "0x166", type: 0x32, lo: 8, hi: 13, freeze: 6),
                                             MoveScan(field: "0x167", type: 0x32, lo: 8, hi: 13, freeze: 10)], velFromFrame: true)
            }
        case 5: // CPU LastFinal (Lv5/Sp) frame 2535 active 14-17 dur 38, two scans 0x166/0x167; file 0xA2CE0
            return MoveSpec(frameBase: 2535, dur: 38,
                            scans: [MoveScan(field: "0x166", type: 0x32, lo: 14, hi: 17, freeze: 6),
                                    MoveScan(field: "0x167", type: 0x32, lo: 14, hi: 17, freeze: 10)], velFromFrame: true)
        case 6: // JumpAttack: CPU frame 324+ active 7-13 dmg 0x16c type 0x28 seg 36; FAN 329+ active 8-13 dmg 0x16b
            return fan ? MoveSpec(frameBase: 329, dur: 999, scans: [MoveScan(field: "0x16b", type: 0x28, lo: 8, hi: 13, freeze: 8)], seg: 36)
                       : MoveSpec(frameBase: 324, dur: 999, scans: [MoveScan(field: "0x16c", type: 0x28, lo: 7, hi: 13, freeze: 4)], seg: 36)
        case 7: // JumpMoveAttack active 1-8, CPU dmg 0x16b / FAN 0x16c, type 0x29; frame base not in audit (jump-attack base reused)
            return fan ? MoveSpec(frameBase: 329, dur: 12, scans: [MoveScan(field: "0x16c", type: 0x29, lo: 1, hi: 8, freeze: 4)], seg: 36)
                       : MoveSpec(frameBase: 324, dur: 12, scans: [MoveScan(field: "0x16b", type: 0x29, lo: 1, hi: 8, freeze: 4)], seg: 36)
        case 8: // RunAttack: CPU frame 2041+ dur 61 dmg 0x16d type 0x2a (active window not in audit: 7-19 mirrored
                // from FAN, interpretation); FAN frame 2062+ active 7-19 dur 33
            return fan ? MoveSpec(frameBase: 2062, dur: 33, scans: [MoveScan(field: "0x16d", type: 0x2a, lo: 7, hi: 19, freeze: 8)], seg: 36)
                       : MoveSpec(frameBase: 2041, dur: 61, scans: [MoveScan(field: "0x16d", type: 0x2a, lo: 7, hi: 19, freeze: 6)])
        case 9: // RunJumpAttack active CPU 12-17 / FAN 12-18 dmg 0x16e type 0x2b; frame base not in audit (jump base reused)
            return fan ? MoveSpec(frameBase: 329, dur: 999, scans: [MoveScan(field: "0x16e", type: 0x2b, lo: 12, hi: 18, freeze: 4)], seg: 36)
                       : MoveSpec(frameBase: 324, dur: 999, scans: [MoveScan(field: "0x16e", type: 0x2b, lo: 12, hi: 17, freeze: 4)], seg: 36)
        case 10: // PowerAttack: CPU frame 2467+t%33 active 5-26 dur 32; FAN 2448+ active 3-15 dur 37 seg 36.
                 // Damage = 0x161 + charge/divisor (see scanDamage); frame-record velocity.
            return fan ? MoveSpec(frameBase: 2448, dur: 37, scans: [MoveScan(field: "0x161", type: 0x32, lo: 3, hi: 15, freeze: 4)], seg: 36, velFromFrame: true)
                       : MoveSpec(frameBase: 2467, frameMod: 33, dur: 32, scans: [MoveScan(field: "0x161", type: 0x32, lo: 5, hi: 26, freeze: 4)], velFromFrame: true)
        case 11, 12: // Catch direction throws: dmg 0x168/0x169 types 0x46/0x47 heat+1 (applied at throw start).
                     // Frames CPU front 418+/back 387+, FAN 423+/392+ (player_states.json); durations from frame gaps.
            let front = m == 11
            return MoveSpec(frameBase: fan ? (front ? 423 : 392) : (front ? 418 : 387), dur: front ? 35 : 31,
                            scans: [MoveScan(field: front ? "0x168" : "0x169", type: front ? 0x46 : 0x47, lo: 10, hi: 14, freeze: 4)], seg: seg36)
        default: // 13 CatchMiddle: dmg 0x16a heat+2; frame CPU 453+/FAN 458+; type 0x30 (Megatron catch branch) is an interpretation
            return MoveSpec(frameBase: fan ? 458 : 453, dur: 35,
                            scans: [MoveScan(field: "0x16a", type: 0x30, lo: 10, hi: 14, freeze: 4)], seg: seg36)
        }
    }
    /// CPU Attack1 connected extension: on hit the counter freezes 1 tick
    /// (scan freeze) and the move runs through the Attack2 frames to tick
    /// 15 (dur 16) instead of the 6-tick whiff; interpretation of the audit
    /// line, device-check the feel.
    private func effectiveDur(_ m: Int) -> Int {
        if m == 0, character == "CPU", comboConnected { return 16 }
        return moveSpec(m).dur
    }
    private func attackFrame(_ m: Int, _ tick: Int) -> Int {
        if m == 0, character == "CPU", tick >= 7 { return 1566 + tick - 7 }   // connected A1 plays Attack2 frames
        let spec = moveSpec(m)
        return spec.frameBase + (spec.frameMod > 0 ? tick % spec.frameMod : tick)
    }
    private func scanDamage(_ m: Int, _ scan: MoveScan) -> Int {
        if m == 10 {   // PowerAttack: 0x161 + charge/divisor, divisor by level; glove doubles the charge term
                       // (and the 0x161 field itself via playerDamage, v4.226 glove rule)
            let divisor = [21, 12, 7, 5, 4, 3][levelIdx]
            let base = Combat.playerDamage(char: character, level: level, move: PlayerMove(name: "PowerAttack", field: "0x161", attackType: 0x32), glove: powerGloveTimer > 0)
            return base + (chargeStored / divisor) * (powerGloveTimer > 0 ? 2 : 1)
        }
        if let table = scan.dmgTable {
            let base = table[min(levelIdx, table.count - 1)]
            return powerGloveTimer > 0 ? base * 2 : base   // 0x166 is a glove-doubled field (v4.226)
        }
        return Combat.playerDamage(char: character, level: level,
                                   move: PlayerMove(name: "move\(m)", field: scan.field, attackType: scan.type),
                                   glove: powerGloveTimer > 0)
    }
    private func startAttack(_ m: Int) {
        if m <= 5 || m == 8 || m == 10 { enterStand(); lastReleaseDirX = 0 }
        pstate = .attack(m, 0); queuedNext = false; hitThisAttack = []; comboConnected = false; hitstopT = 0
        // v4.130 product decision kept: FAN Attack2 plays THROW1 (8) instead of the unloaded slot 9.
        if character == "FAN", m == 1 { Sfx.playSound(8) }
        if m == 10 { Sfx.playSound(12) }   // POWERATT
        GameLog.log("ATTACK move=\(m) char=\(character) level=\(level) seq=\(seqIdx) heat=\(heat)", key: "attack")
    }
    /// End of a grounded attack: holding ATTACK at a combo end enters
    /// Powering; otherwise overheated (heat > 74) and button released
    /// enters Tired for tier+1 ticks (20/42/64/86 + 1). Holding the button
    /// suppresses the tired check (it becomes Powering instead).
    private func finishAttack(_ m: Int) {
        if m <= 5, attackHeld { pstate = .powering(0); GameLog.log("POWERING start heat=\(heat)"); return }
        if heat > 74, !attackHeld {
            let dur = (heat > 102 ? 86 : (heat > 96 ? 64 : (heat > 80 ? 42 : 20))) + 1
            pstate = .tired(dur, 0); GameLog.log("TIRED dur=\(dur) heat=\(heat)")
        } else { pstate = .idle }
        enterStand()
    }
    /// Catchable = a normal enemy the player can grab: alive, grounded,
    /// hittable, not a boss/scripted kind. Bosses, HQ and the ghost-like
    /// kinds are excluded (interpretation; audit names scanCatch only).
    private func catchable(_ e: Enemy) -> Bool {
        !e.dead && e.fallT < 0 && e.lift < 20 && e.throwT < 0 && e.downT == 0 && e.catchGraceT == 0   // v4.251: no re-grab mid-flight/down/get-up
            && !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler", "HighQuality", "Banana", "Enter", "Chip1", "Diod", "WalkBomb"].contains(e.kind)   // v4.228: melee-invulnerable kinds are not catchable either; v4.286: WalkBomb catch eligibility not decoded (scanCatch), excluded rather than faked
            && !Self.reactUnhittable(e) && !Self.motorUnhittable(e)
    }
    private func catchCandidate(maxDist: CGFloat) -> Int? {
        let dir: CGFloat = player.facingLeft ? -1 : 1
        return enemies.indices.first { i in
            let e = enemies[i]
            guard catchable(e) else { return false }
            let dx = (e.x - px) * dir
            return dx >= -6 && dx <= maxDist && abs(e.y - py) < box(e.kind).depth + 8
        }
    }
    private func startCatch(_ i: Int) {
        catchEnemyId = enemies[i].id
        enterStand(); lastReleaseDirX = 0
        pstate = .catchHold(catchEnemyId, 0)
        Sfx.playSound(8)   // THROW1 (FAN A_Catch plays unloaded 9; v4.130 decision)
        GameLog.log("CATCH enemy=\(enemies[i].kind) id=\(catchEnemyId)")
    }
    private func startCatchThrow(_ m: Int) {
        heatPending += m == 13 ? 2 : 1   // CatchMiddle +2, direction throws +1
        if m == 12 { player.facingLeft.toggle() }   // back throw turns around
        startAttack(m)
    }
    /// v4.251: kinds that can be grabbed/thrown (catchable's kind list,
    /// without the state checks — the victim is mid-hit when this runs).
    private func catchableKind(_ kind: String) -> Bool {
        !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler", "HighQuality", "Banana", "Enter", "Chip1", "Diod", "WalkBomb"].contains(kind)
    }
    /// v4.251: thrown-enemy flight (user report: a thrown enemy popped
    /// straight back up and stuck to the player). Before this, a catch
    /// throw was only a damage scan at the player's feet: kinds with a
    /// reactSpec took the 24-tick bomb reaction in place (0.4 s at the
    /// 60-tick rate), kinds without one (Trans1 etc.) took stun 10 +
    /// a 0.6 px/tick slide, and either way AI resumed adjacent to the
    /// player. DOS evidence: the throw types 0x46/0x47/0x30 route to
    /// the airborne/bomb reaction branch in setAttacked (v4.199/v4.227),
    /// i.e. the victim is launched, not merely staggered; the exact
    /// launch velocity is frame-record data the port does not model,
    /// so the flight below is a tuned equivalent: front/back throws
    /// fly 36 ticks (0.6 s) starting at 4.6 px/tick decaying x0.96
    /// (~88 px travel, landing ~106 px from the player), peak lift
    /// 34 px; CatchMiddle slams mostly in place (24 ticks, peak 28).
    /// Landing starts a down/get-up period (75 ticks, middle 90 =
    /// 1.25/1.5 s) with no AI, contact damage or re-catch, then a
    /// 30-tick attack cooldown + 30-tick re-catch grace. Mid-flight
    /// the body damages other enemies once each (throw damage, type
    /// 0x46). Landing over a pit falls (existing fall state, no gems
    /// if it dies there — same as other enemy falls).
    private func startThrown(_ i: Int, move m: Int, dmg: Int) {
        let dir: CGFloat = player.facingLeft ? -1 : 1   // back throw already toggled facing
        enemies[i].throwT = 0
        enemies[i].throwDur = m == 13 ? 24 : 36
        enemies[i].throwVX = dir * (m == 13 ? 0.8 : 4.6)
        enemies[i].throwDmg = dmg
        enemies[i].throwHitIds = []
        enemies[i].downT = 0
        enemies[i].stun = 0; enemies[i].kbVX = 0
        enemies[i].beltMomentumT = 0; enemies[i].beltVX = 0; enemies[i].beltVY = 0   // v4.269
        if enemies[i].react == 0 { enemies[i].fr = cfg?.enemies[enemies[i].kind]?.walkBase }   // static down pose for kinds without a reaction spec
        enemies[i].node.facingLeft = dir > 0   // tumble facing away from travel
        GameLog.log("THROW \(enemies[i].kind) move=\(m) dmg=\(dmg) from=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
    }
    private func stepThrown(_ i: Int) {
        enemies[i].throwT += 1
        let t = enemies[i].throwT, dur = max(1, enemies[i].throwDur)
        // Tumble: advance the hit-reaction frames while airborne.
        if enemies[i].react != 0 {
            enemies[i].fr = enemies[i].reactBase + t / max(1, enemies[i].reactDiv)
        }
        let nx = enemies[i].x + enemies[i].throwVX
        if rocks.isEmpty || !rockBlocks(nx, enemies[i].y) {
            enemies[i].x = inStage ? max(16, min(mapW - 16, nx)) : nx
        } else { enemies[i].throwVX = 0 }
        enemies[i].throwVX *= 0.96
        let peak: CGFloat = enemies[i].throwDur <= 24 ? 28 : 34
        enemies[i].lift = peak * CGFloat(sin(Double.pi * Double(min(t, dur)) / Double(dur)))
        // Body damage to other enemies (once each), not to the player.
        if t > 4 {
            for j in enemies.indices where j != i && !enemies[j].dead && enemies[j].fallT < 0
                && !(enemies[j].id == catchEnemyId && pstateIsCatchHold)
                && enemies[j].throwT < 0 && enemies[j].downT == 0
                && !enemies[i].throwHitIds.contains(enemies[j].id)
                && abs(enemies[j].x - enemies[i].x) < 20 && abs(enemies[j].y - enemies[i].y) < 12
                && abs(enemies[j].lift - enemies[i].lift) < 30 {
                enemies[i].throwHitIds.insert(enemies[j].id)
                chargeRevive()   // v4.239: hit_enemy recharge
                var st = enemies[j].state
                _ = Combat.hit(enemy: enemies[j].kind, state: &st, damage: enemies[i].throwDmg, attackType: 0x46, rng: &rng)
                enemies[j].state = st
                var reactSnd: Int? = nil
                if st.hp > 0, !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler", "Motor"].contains(enemies[j].kind) {
                    reactSnd = enemyHitReaction(j, attackType: 0x46, dmg: enemies[i].throwDmg, attackerFacingLeft: enemies[i].throwVX < 0)
                }
                if reactSnd == nil, st.hp > 0, !["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler", "Motor"].contains(enemies[j].kind) {
                    enemies[j].stun = max(enemies[j].stun, 14)
                }
                if let rs = reactSnd { Sfx.playSound(rs) }
                enemies[j].node.flash()
                if st.hp <= 0 { killEnemy(j) }
            }
        }
        if t >= dur {
            enemies[i].throwT = -1
            enemies[i].lift = 0
            enemies[i].react = 0; enemies[i].reactT = 0; enemies[i].mHold = 0; enemies[i].m7a = 0
            if Self.fallKinds.contains(enemies[i].kind), enemyCanFall(i) {
                startEnemyFall(i, ret: 0, vx: enemies[i].throwVX * 0.5)   // thrown over a pit: falls
                GameLog.log("THROW \(enemies[i].kind) landed over pit, falling")
            } else {
                enemies[i].downT = enemies[i].throwDur <= 24 ? 90 : 75
                GameLog.log("THROW \(enemies[i].kind) landed down=\(enemies[i].downT) pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
            }
            enemies[i].throwVX = 0
        }
    }

    // ---- Dialogs (TalkBox, ctor 0x5A5B0 / process 0x5A610 / show 0x5A6D0) ----
    // A TalkBox draws frame `a + t / sp` (clamped to `b`) of a TALK*X set (speech bubble + the glyphs revealed so far, 'X' = Korean text) at screen
    // position (x, y) of the 320x200 screen; on the last frame it blinks a prompt and waits for a button press, then the next one starts.
    // Script data = TalkBox ctor args of each stage control (e.g. BossStage1Control, VA 0x84DC5..0x8547B = file 0xB13C5..0xB1A7B).
    private struct DLine { let x: CGFloat, y: CGFloat, a: Int, b: Int, sp: Int }
    private static let dialogs: [String: (set: String, lines: [DLine])] = [
        // v4.187: MAP003EV Event3control1 dialog (process file 0xF5A10, show file 0xF8690, TALK3VX da3[56]/FNT3VX da4[60], already in packs). Page frame ranges are the exe +0x15 base/end constants in order; 2P/OldMan variant pages (97..118, 169..189, 278..288, 976..1014) omitted, bubble position fixed at the state-12 show position (68,162) instead of per-state positions.
        "MAP003EV": ("TALK3VX", [DLine(x: 68, y: 162, a: 0, b: 8, sp: 5), DLine(x: 68, y: 162, a: 10, b: 17, sp: 5), DLine(x: 68, y: 162, a: 19, b: 29, sp: 5), DLine(x: 68, y: 162, a: 31, b: 43, sp: 5), DLine(x: 68, y: 162, a: 45, b: 62, sp: 5), DLine(x: 68, y: 162, a: 64, b: 74, sp: 5), DLine(x: 68, y: 162, a: 76, b: 95, sp: 5), DLine(x: 68, y: 162, a: 120, b: 131, sp: 5), DLine(x: 68, y: 162, a: 191, b: 198, sp: 5), DLine(x: 68, y: 162, a: 200, b: 211, sp: 5), DLine(x: 68, y: 162, a: 213, b: 230, sp: 5), DLine(x: 68, y: 162, a: 232, b: 235, sp: 5), DLine(x: 68, y: 162, a: 237, b: 247, sp: 5), DLine(x: 68, y: 162, a: 249, b: 264, sp: 5), DLine(x: 68, y: 162, a: 266, b: 276, sp: 5), DLine(x: 68, y: 162, a: 290, b: 312, sp: 5), DLine(x: 68, y: 162, a: 314, b: 331, sp: 5), DLine(x: 68, y: 162, a: 333, b: 340, sp: 5), DLine(x: 68, y: 162, a: 342, b: 361, sp: 5), DLine(x: 68, y: 162, a: 363, b: 381, sp: 5), DLine(x: 68, y: 162, a: 383, b: 399, sp: 5), DLine(x: 68, y: 162, a: 401, b: 410, sp: 5), DLine(x: 68, y: 162, a: 412, b: 419, sp: 5), DLine(x: 68, y: 162, a: 421, b: 442, sp: 5), DLine(x: 68, y: 162, a: 444, b: 458, sp: 5), DLine(x: 68, y: 162, a: 460, b: 479, sp: 5), DLine(x: 68, y: 162, a: 481, b: 496, sp: 5), DLine(x: 68, y: 162, a: 498, b: 510, sp: 5), DLine(x: 68, y: 162, a: 512, b: 515, sp: 5), DLine(x: 68, y: 162, a: 517, b: 532, sp: 5), DLine(x: 68, y: 162, a: 534, b: 542, sp: 5), DLine(x: 68, y: 162, a: 544, b: 562, sp: 5), DLine(x: 68, y: 162, a: 564, b: 579, sp: 5), DLine(x: 68, y: 162, a: 581, b: 596, sp: 5), DLine(x: 68, y: 162, a: 598, b: 608, sp: 5), DLine(x: 68, y: 162, a: 610, b: 612, sp: 5), DLine(x: 68, y: 162, a: 614, b: 631, sp: 5), DLine(x: 68, y: 162, a: 633, b: 654, sp: 5), DLine(x: 68, y: 162, a: 656, b: 679, sp: 5), DLine(x: 68, y: 162, a: 681, b: 695, sp: 5), DLine(x: 68, y: 162, a: 697, b: 715, sp: 5), DLine(x: 68, y: 162, a: 717, b: 727, sp: 5), DLine(x: 68, y: 162, a: 729, b: 743, sp: 5), DLine(x: 68, y: 162, a: 745, b: 762, sp: 5), DLine(x: 68, y: 162, a: 764, b: 771, sp: 5), DLine(x: 68, y: 162, a: 773, b: 786, sp: 5), DLine(x: 68, y: 162, a: 788, b: 803, sp: 5), DLine(x: 68, y: 162, a: 805, b: 823, sp: 5), DLine(x: 68, y: 162, a: 825, b: 836, sp: 5), DLine(x: 68, y: 162, a: 838, b: 850, sp: 5), DLine(x: 68, y: 162, a: 852, b: 866, sp: 5), DLine(x: 68, y: 162, a: 868, b: 881, sp: 5), DLine(x: 68, y: 162, a: 883, b: 899, sp: 5), DLine(x: 68, y: 162, a: 901, b: 923, sp: 5), DLine(x: 68, y: 162, a: 925, b: 935, sp: 5), DLine(x: 68, y: 162, a: 937, b: 947, sp: 5), DLine(x: 68, y: 162, a: 949, b: 965, sp: 5), DLine(x: 68, y: 162, a: 967, b: 974, sp: 5)]),
        // v4.188: MAP003 dialog cutscenes. ControlEvent3_1 (ctor file 0xC0910, process 0xC0AA0) and ControlEvent3_2 (ctor 0xC1F60, process 0xC2030) play TALK3X (679 frames; loadStage3 file 0x70620 loads TALK3X/FNT3X while DS:0x7b2f != 0); ControlEvent3_3 (ctor 0xC37A0, process 0xC38B0) plays TALK31X (225 frames; DS:0x7b2f == 0 after the MAP003EV exit). Page ranges are the exe frame base/end constants in order, variant pages omitted, bubble fixed per event.
        "MAP003_E1": ("TALK3X", [DLine(x: 120, y: 150, a: 14, b: 30, sp: 5), DLine(x: 120, y: 150, a: 32, b: 41, sp: 5), DLine(x: 120, y: 150, a: 43, b: 60, sp: 5), DLine(x: 120, y: 150, a: 62, b: 79, sp: 5), DLine(x: 120, y: 150, a: 81, b: 90, sp: 5), DLine(x: 120, y: 150, a: 92, b: 101, sp: 5), DLine(x: 120, y: 150, a: 103, b: 121, sp: 5), DLine(x: 120, y: 150, a: 123, b: 134, sp: 5), DLine(x: 120, y: 150, a: 136, b: 148, sp: 5), DLine(x: 120, y: 150, a: 150, b: 167, sp: 5), DLine(x: 120, y: 150, a: 169, b: 181, sp: 5), DLine(x: 120, y: 150, a: 183, b: 191, sp: 5), DLine(x: 120, y: 150, a: 193, b: 200, sp: 5), DLine(x: 120, y: 150, a: 212, b: 228, sp: 5), DLine(x: 120, y: 150, a: 231, b: 247, sp: 5)]),
        "MAP003_E2": ("TALK3X", [DLine(x: 170, y: 125, a: 250, b: 266, sp: 5), DLine(x: 170, y: 125, a: 268, b: 276, sp: 5), DLine(x: 170, y: 125, a: 278, b: 287, sp: 5), DLine(x: 170, y: 125, a: 289, b: 300, sp: 5), DLine(x: 170, y: 125, a: 302, b: 310, sp: 5), DLine(x: 170, y: 125, a: 312, b: 316, sp: 5), DLine(x: 170, y: 125, a: 318, b: 330, sp: 5), DLine(x: 170, y: 125, a: 332, b: 346, sp: 5), DLine(x: 170, y: 125, a: 348, b: 361, sp: 5), DLine(x: 170, y: 125, a: 363, b: 379, sp: 5), DLine(x: 170, y: 125, a: 381, b: 395, sp: 5), DLine(x: 170, y: 125, a: 397, b: 409, sp: 5), DLine(x: 170, y: 125, a: 411, b: 425, sp: 5), DLine(x: 170, y: 125, a: 427, b: 441, sp: 5), DLine(x: 170, y: 125, a: 443, b: 455, sp: 5), DLine(x: 170, y: 125, a: 457, b: 471, sp: 5), DLine(x: 170, y: 125, a: 473, b: 489, sp: 5), DLine(x: 170, y: 125, a: 491, b: 504, sp: 5), DLine(x: 170, y: 125, a: 506, b: 523, sp: 5), DLine(x: 170, y: 125, a: 525, b: 538, sp: 5), DLine(x: 170, y: 125, a: 540, b: 553, sp: 5), DLine(x: 170, y: 125, a: 555, b: 577, sp: 5), DLine(x: 170, y: 125, a: 579, b: 600, sp: 5), DLine(x: 170, y: 125, a: 602, b: 611, sp: 5), DLine(x: 170, y: 125, a: 613, b: 633, sp: 5), DLine(x: 170, y: 125, a: 635, b: 651, sp: 5), DLine(x: 170, y: 125, a: 653, b: 666, sp: 5), DLine(x: 170, y: 125, a: 668, b: 676, sp: 5)]),
        "MAP003_E3": ("TALK31X", [DLine(x: 110, y: 140, a: 13, b: 21, sp: 5), DLine(x: 110, y: 140, a: 23, b: 40, sp: 5), DLine(x: 110, y: 140, a: 42, b: 56, sp: 5), DLine(x: 110, y: 140, a: 58, b: 66, sp: 5), DLine(x: 110, y: 140, a: 68, b: 87, sp: 5), DLine(x: 110, y: 140, a: 89, b: 111, sp: 5), DLine(x: 110, y: 140, a: 113, b: 121, sp: 5), DLine(x: 110, y: 140, a: 123, b: 128, sp: 5), DLine(x: 110, y: 140, a: 130, b: 149, sp: 5), DLine(x: 110, y: 140, a: 151, b: 168, sp: 5), DLine(x: 110, y: 140, a: 170, b: 187, sp: 5), DLine(x: 110, y: 140, a: 189, b: 198, sp: 5), DLine(x: 110, y: 140, a: 200, b: 216, sp: 5), DLine(x: 110, y: 140, a: 218, b: 222, sp: 5)]),
        "MAP001": ("TALK1X", [DLine(x: 175, y: 130, a: 480, b: 488, sp: 5), DLine(x: 174, y: 128, a: 490, b: 498, sp: 5), DLine(x: 151, y: 126, a: 500, b: 521, sp: 5), DLine(x: 152, y: 127, a: 523, b: 542, sp: 5), DLine(x: 174, y: 128, a: 544, b: 559, sp: 5), DLine(x: 151, y: 126, a: 561, b: 576, sp: 5), DLine(x: 172, y: 126, a: 578, b: 587, sp: 5), DLine(x: 174, y: 128, a: 589, b: 611, sp: 5), DLine(x: 173, y: 125, a: 613, b: 622, sp: 5), DLine(x: 174, y: 128, a: 624, b: 645, sp: 5), DLine(x: 172, y: 126, a: 647, b: 663, sp: 5), DLine(x: 151, y: 126, a: 665, b: 675, sp: 5), DLine(x: 148, y: 128, a: 677, b: 699, sp: 5)]),
        // v4.196: MAP001 ControlEvent2 rescue dialog (process file
        // 0xB4740 state 4, show file 0xB50B0; TALK1X, already in
        // packs). Split around the key-giving anim (sub-states 7/8).
        // "구해줘서 고맙네 젊은이!" / "...그런데 왜 여기에 갇혀
        // 계시는 거죠?" (player, bubble (80,155)) / "이상한 놈이
        // 나타나 나를 여기 가두고 사라졌어." / "하지만 왜 다른
        // 부품들이 미쳐 돌아가는 건지 모르겠네..." / "부디 이
        // 세상을 바로잡아 주게." — [key] — "이게 아마도 자네에게"
        // / "도움이 될지 모르니 가져가게." 2P page 379..391 omitted.
        "MAP001_OLD1": ("TALK1X", [DLine(x: 180, y: 115, a: 0, b: 11, sp: 5), DLine(x: 80, y: 155, a: 60, b: 79, sp: 5), DLine(x: 180, y: 115, a: 90, b: 110, sp: 5), DLine(x: 180, y: 115, a: 115, b: 140, sp: 5), DLine(x: 180, y: 115, a: 150, b: 163, sp: 5)]),
        "MAP001_OLD2": ("TALK1X", [DLine(x: 180, y: 115, a: 366, b: 377, sp: 5), DLine(x: 180, y: 115, a: 393, b: 408, sp: 5)]),
        "MAP002": ("TALK2X", [DLine(x: 64, y: 138, a: 200, b: 212, sp: 5), DLine(x: 200, y: 136, a: 214, b: 221, sp: 5), DLine(x: 67, y: 139, a: 223, b: 241, sp: 5), DLine(x: 69, y: 138, a: 243, b: 262, sp: 5), DLine(x: 67, y: 140, a: 264, b: 275, sp: 5), DLine(x: 68, y: 139, a: 277, b: 300, sp: 5)]),
        // v4.190: MAP002 electric-wall arena dialog (ControlStage2Event3 process
        // file 0xBB8A0 state 6, show file 0xBC1D0; TALK2X da3[48]/FNT2X da4[52],
        // already in packs). "뭐... 뭐야 이건?" / "갇혀 버린 건가?"
        "MAP002_ARENA": ("TALK2X", [DLine(x: 132, y: 133, a: 175, b: 184, sp: 5), DLine(x: 100, y: 139, a: 185, b: 192, sp: 5)]),
        // v4.194: MAP002 ControlStage2Event1 dialog (process file
        // 0xBA2F0 state 5, show file 0xBAAA0; TALK2X as above). Kid:
        // "앙~앙~ 앙~앙~" x2, player: "왜 우니 꼬마야?", kid:
        // "우-아-앙-!", player: "우, 이런!", kid: "우-아-아-앙 !!!".
        // Kid pages at (105,120), player pages 2/4 at (165,145).
        "MAP002_KID": ("TALK2X", [DLine(x: 105, y: 120, a: 0, b: 8, sp: 5), DLine(x: 105, y: 120, a: 10, b: 18, sp: 5), DLine(x: 165, y: 145, a: 20, b: 27, sp: 5), DLine(x: 105, y: 120, a: 28, b: 35, sp: 5), DLine(x: 165, y: 145, a: 40, b: 45, sp: 5), DLine(x: 105, y: 120, a: 50, b: 60, sp: 5)]),
        // v4.193: MAP000 ControlEvent3 dialog (process file 0xB5270 state 4,
        // show file 0xB5B70; TALK1X da3[45]/FNT1X da4[49] via loadStage0,
        // already in packs, 702 frames). "정지! 여길 지나갈 수 없다." (the
        // Condens guards) / "비켜! 방해하지 마!" (player). Bubble positions
        // from the show function: page 0 (138,115), page 1 (180,155).
        "MAP000_EV3": ("TALK1X", [DLine(x: 138, y: 115, a: 340, b: 352, sp: 5), DLine(x: 180, y: 155, a: 355, b: 364, sp: 5)]),
        // v4.193: MAP000 ControlEvent4 dialog (process file 0xB5D50 state 9,
        // show file 0xB6800; TALK1X as above). E1_MOTOR: "구해줘서 고마워." /
        // "여기는 떨어질 곳이 많아서 위험해." / "만약 떨어지면 내가
        // 구해줄께." / "하지만 떨어져 죽으면 그건 나도 몰라." then the
        // player: "그래 알았어." Pages 0-3 at (86,117), page 4 at (148,165).
        "MAP000_EV4": ("TALK1X", [DLine(x: 86, y: 117, a: 410, b: 418, sp: 5), DLine(x: 86, y: 117, a: 420, b: 435, sp: 5), DLine(x: 86, y: 117, a: 437, b: 450, sp: 5), DLine(x: 86, y: 117, a: 452, b: 468, sp: 5), DLine(x: 148, y: 165, a: 470, b: 476, sp: 5)]),
        // v4.191: MAP004 Control8Stage4 dialog (process file 0xEE350 state 6, show
        // file 0xEF9E0; TALK4MX da3[60]/FNT4MX da4[64] via loadStage4 file
        // 0xDC080, already in packs, 1071 frames). Exe pages 0..28 split at the
        // page-2 turn wait: HQ1 = pages 0-1 (HQ groaning in back pose, player
        // calls out), HQ2 = pages 3-27 (HQ warns the player off, names the
        // nameless mountain, flees leaving the statue guards). Bubble positions
        // from the show function: default (120,102), player pages (120,165),
        // HQ shout pages 3/5 (130,120). 2P variant pages omitted.
        "MAP004_HQ1": ("TALK4MX", [DLine(x: 120, y: 102, a: 0, b: 13, sp: 5), DLine(x: 120, y: 165, a: 15, b: 29, sp: 5)]),
        "MAP004_HQ2": ("TALK4MX", [DLine(x: 130, y: 120, a: 31, b: 42, sp: 5), DLine(x: 120, y: 165, a: 59, b: 78, sp: 5), DLine(x: 130, y: 120, a: 80, b: 96, sp: 5), DLine(x: 120, y: 102, a: 98, b: 117, sp: 5), DLine(x: 120, y: 102, a: 119, b: 129, sp: 5), DLine(x: 120, y: 165, a: 145, b: 150, sp: 5), DLine(x: 120, y: 165, a: 160, b: 171, sp: 5), DLine(x: 120, y: 102, a: 173, b: 187, sp: 5), DLine(x: 120, y: 102, a: 206, b: 227, sp: 5), DLine(x: 120, y: 102, a: 254, b: 273, sp: 5), DLine(x: 120, y: 165, a: 275, b: 293, sp: 5), DLine(x: 120, y: 165, a: 295, b: 307, sp: 5), DLine(x: 120, y: 165, a: 324, b: 336, sp: 5), DLine(x: 120, y: 102, a: 338, b: 362, sp: 5), DLine(x: 120, y: 102, a: 391, b: 405, sp: 5), DLine(x: 120, y: 102, a: 407, b: 418, sp: 5), DLine(x: 120, y: 165, a: 435, b: 451, sp: 5), DLine(x: 120, y: 102, a: 472, b: 493, sp: 5), DLine(x: 120, y: 102, a: 520, b: 541, sp: 5), DLine(x: 120, y: 102, a: 543, b: 570, sp: 5), DLine(x: 120, y: 102, a: 572, b: 596, sp: 5), DLine(x: 120, y: 102, a: 626, b: 634, sp: 5), DLine(x: 120, y: 102, a: 636, b: 655, sp: 5), DLine(x: 120, y: 102, a: 657, b: 674, sp: 5), DLine(x: 120, y: 102, a: 696, b: 716, sp: 5)]),
        "MAP004": ("TALK4MX", [DLine(x: 64, y: 118, a: 800, b: 815, sp: 5), DLine(x: 67, y: 119, a: 817, b: 833, sp: 5), DLine(x: 160, y: 118, a: 835, b: 845, sp: 5), DLine(x: 162, y: 120, a: 847, b: 855, sp: 5), DLine(x: 68, y: 119, a: 857, b: 873, sp: 5), DLine(x: 67, y: 120, a: 875, b: 887, sp: 5), DLine(x: 67, y: 121, a: 889, b: 909, sp: 5), DLine(x: 164, y: 118, a: 911, b: 924, sp: 5), DLine(x: 165, y: 120, a: 926, b: 938, sp: 5), DLine(x: 68, y: 121, a: 954, b: 965, sp: 5), DLine(x: 67, y: 120, a: 967, b: 987, sp: 5), DLine(x: 68, y: 119, a: 989, b: 999, sp: 5), DLine(x: 69, y: 120, a: 1001, b: 1021, sp: 5), DLine(x: 68, y: 118, a: 1023, b: 1035, sp: 5), DLine(x: 69, y: 117, a: 1037, b: 1049, sp: 5), DLine(x: 164, y: 118, a: 1051, b: 1068, sp: 5)]),
        "MAP007": ("TALK7X", [DLine(x: 110, y: 130, a: 770, b: 781, sp: 5), DLine(x: 93, y: 110, a: 783, b: 790, sp: 5)]),
        "MAPBOSS3": ("TALK3X", [DLine(x: 106, y: 140, a: 0, b: 13, sp: 5), DLine(x: 104, y: 143, a: 15, b: 27, sp: 5), DLine(x: 110, y: 123, a: 29, b: 30, sp: 50), DLine(x: 110, y: 123, a: 31, b: 32, sp: 50), DLine(x: 110, y: 123, a: 33, b: 34, sp: 50), DLine(x: 106, y: 143, a: 35, b: 41, sp: 5), DLine(x: 104, y: 144, a: 43, b: 57, sp: 5), DLine(x: 110, y: 123, a: 59, b: 60, sp: 50), DLine(x: 110, y: 123, a: 61, b: 62, sp: 50), DLine(x: 106, y: 143, a: 63, b: 70, sp: 10)]),
        "MAPOCK": ("TALKHQX", [DLine(x: 142, y: 109, a: 0, b: 24, sp: 5), DLine(x: 145, y: 110, a: 26, b: 34, sp: 5), DLine(x: 145, y: 150, a: 36, b: 53, sp: 5), DLine(x: 142, y: 109, a: 55, b: 66, sp: 5), DLine(x: 142, y: 109, a: 68, b: 84, sp: 5), DLine(x: 145, y: 106, a: 86, b: 107, sp: 5), DLine(x: 145, y: 150, a: 109, b: 130, sp: 4), DLine(x: 144, y: 149, a: 132, b: 141, sp: 4), DLine(x: 142, y: 109, a: 143, b: 151, sp: 5), DLine(x: 146, y: 107, a: 153, b: 177, sp: 6)]),
        "MAPOCK_END": ("TALKHQX", [DLine(x: 86, y: 155, a: 192, b: 203, sp: 5), DLine(x: 100, y: 160, a: 205, b: 224, sp: 5), DLine(x: 85, y: 154, a: 226, b: 248, sp: 8), DLine(x: 87, y: 152, a: 250, b: 261, sp: 8), DLine(x: 86, y: 156, a: 263, b: 283, sp: 8)]),
        // v4.142: special room, exe ControlSpecialRoomEvent process (file 0x13D4D0) states 7/12 + show (file 0x13E930):
        // showFixedFontFrame on TALKSPX (da3[81]) + FNTSPX (da4[85]) at (106,190) for every 1P page, sp 5 = exe frame = base + counter/5.
        // State 7 (pre-level-up): "오... 여긴 어디지?" / "대단해... 정말 근사하군." / "음? 이상해..." / "방금 저놈이 움직인것 같은데...?" / "어잇!"
        "MAPSPCL": ("TALKSPX", [DLine(x: 106, y: 190, a: 300, b: 312, sp: 5), DLine(x: 106, y: 190, a: 314, b: 327, sp: 5), DLine(x: 106, y: 190, a: 329, b: 337, sp: 5), DLine(x: 106, y: 190, a: 339, b: 355, sp: 5), DLine(x: 106, y: 190, a: 357, b: 360, sp: 5)]),
        // State 12 (post-level-up): "놀래라..." / "메가트론이 말했던 전설의 강한힘이 이걸지도 모르겠어."
        "MAPSPCL2": ("TALKSPX", [DLine(x: 106, y: 190, a: 362, b: 368, sp: 5), DLine(x: 106, y: 190, a: 370, b: 394, sp: 5)]),
        // v4.171: Boss2 intro/end dialog. loadBoss2Stage (file 0xE2F90) loads da3[72]
        // TALKMSX.MFM + da4[76] FNTMSX.PSP (Korean); ControlMotorBoss process (file
        // 0xE8510) state 5 pages 0..181 and state 9 pages 183..379, typewriter sp 5,
        // show (file 0xE9810) at (135,160) for the boss and (56,175) for the player.
        "MAPBOSS2": ("TALKMSX", [DLine(x: 135, y: 160, a: 0, b: 19, sp: 5), DLine(x: 56, y: 175, a: 21, b: 34, sp: 5), DLine(x: 56, y: 175, a: 36, b: 45, sp: 5), DLine(x: 135, y: 160, a: 47, b: 66, sp: 5), DLine(x: 135, y: 160, a: 68, b: 86, sp: 5), DLine(x: 135, y: 160, a: 88, b: 103, sp: 5), DLine(x: 56, y: 175, a: 105, b: 113, sp: 5), DLine(x: 56, y: 175, a: 115, b: 132, sp: 5), DLine(x: 135, y: 160, a: 134, b: 146, sp: 5), DLine(x: 135, y: 160, a: 148, b: 163, sp: 5), DLine(x: 56, y: 175, a: 165, b: 181, sp: 5)]),
        "MAPBOSS2_END": ("TALKMSX", [DLine(x: 135, y: 160, a: 183, b: 213, sp: 5), DLine(x: 56, y: 175, a: 215, b: 229, sp: 5), DLine(x: 135, y: 160, a: 231, b: 260, sp: 5), DLine(x: 135, y: 160, a: 262, b: 292, sp: 5), DLine(x: 56, y: 175, a: 294, b: 303, sp: 5), DLine(x: 135, y: 160, a: 305, b: 335, sp: 5), DLine(x: 56, y: 175, a: 337, b: 354, sp: 5), DLine(x: 56, y: 175, a: 356, b: 379, sp: 5)]),
        // v4.155: set is TALKHDX (loadBoss1Stage file 0xB5A40 loads da3[66] TALKHDX.MFM + da4[70] FNTHDX.PSP for Korean);
        // the 20 lines/positions/speeds are the BossStage1Control TalkBox ctor args (file 0xB13C5..0xB1A7B) — previously
        // rendered from TALK1X, whose frames 0..352 are unrelated stage-1/HQ text. TALKHDX is already in the packs.
        "MAPBOSS1": ("TALKHDX", [DLine(x: 110, y: 123, a: 0, b: 12, sp: 5), DLine(x: 116, y: 126, a: 15, b: 27, sp: 5), DLine(x: 100, y: 138, a: 29, b: 41, sp: 5), DLine(x: 100, y: 138, a: 43, b: 59, sp: 5), DLine(x: 110, y: 134, a: 62, b: 79, sp: 5), DLine(x: 168, y: 160, a: 81, b: 105, sp: 7), DLine(x: 60, y: 124, a: 107, b: 121, sp: 5), DLine(x: 60, y: 124, a: 123, b: 136, sp: 5), DLine(x: 168, y: 166, a: 138, b: 158, sp: 7), DLine(x: 173, y: 168, a: 160, b: 178, sp: 7), DLine(x: 172, y: 167, a: 181, b: 200, sp: 7), DLine(x: 172, y: 167, a: 202, b: 220, sp: 7), DLine(x: 60, y: 118, a: 222, b: 239, sp: 5), DLine(x: 60, y: 126, a: 241, b: 249, sp: 5), DLine(x: 59, y: 127, a: 251, b: 264, sp: 5), DLine(x: 172, y: 168, a: 266, b: 286, sp: 7), DLine(x: 172, y: 168, a: 288, b: 307, sp: 7), DLine(x: 174, y: 169, a: 309, b: 322, sp: 4), DLine(x: 174, y: 169, a: 324, b: 336, sp: 4), DLine(x: 182, y: 134, a: 338, b: 352, sp: 5)]),
        // v4.176: Boss4 intro/end dialog. loadBoss4Stage (file 0x120D70) loads the
        // Korean talk set FNTHQX.PSP (da4[73]) + TALKHQX.MFM (da3[69]) — the same set
        // as MAPOCK, already in the packs. ControlBoss4Event1 process (file 0x128190)
        // state 5 pages 0-15/17-28/30-51/53-61/63-85/87-92, show (file 0x128870)
        // positions (140,145)/(165,138)/(140,145)/(140,145)/(137,142)/(125,135).
        "MAPBOSS4": ("TALKHQX", [DLine(x: 140, y: 145, a: 0, b: 15, sp: 5), DLine(x: 165, y: 138, a: 17, b: 28, sp: 5), DLine(x: 140, y: 145, a: 30, b: 51, sp: 5), DLine(x: 140, y: 145, a: 53, b: 61, sp: 5), DLine(x: 137, y: 142, a: 63, b: 85, sp: 5), DLine(x: 125, y: 135, a: 87, b: 92, sp: 5)]),
        // ControlBoss4Event2 process (file 0x128980) state 5 pages 100-115/117-138/
        // 140-159/161-168/170-191/193-217/247-270 (the 219-245 variant is the other
        // character), show (file 0x129E70) at (165,138)/(137,142).
        "MAPBOSS4_END": ("TALKHQX", [DLine(x: 137, y: 142, a: 100, b: 115, sp: 5), DLine(x: 165, y: 138, a: 117, b: 138, sp: 5), DLine(x: 137, y: 142, a: 140, b: 159, sp: 5), DLine(x: 165, y: 138, a: 161, b: 168, sp: 5), DLine(x: 137, y: 142, a: 170, b: 191, sp: 5), DLine(x: 165, y: 138, a: 193, b: 217, sp: 5), DLine(x: 137, y: 142, a: 247, b: 270, sp: 5)]),
        // v4.177: MAP007 Speaker dialogs (TALK7X, already in packs). Speaker_OPEN process file 0x136330
        // states 2/5, Speaker_KEY file 0x1354D0, Speaker_PASSWD file 0x135990 state 2 + repeat state 4;
        // bubble positions from the show functions (files 0x137B70/0x135800/0x135EE0), sp 5 typewriter.
        "MAP007_OPEN": ("TALK7X", [DLine(x: 93, y: 120, a: 0, b: 18, sp: 5), DLine(x: 146, y: 158, a: 20, b: 43, sp: 5), DLine(x: 93, y: 120, a: 45, b: 76, sp: 5), DLine(x: 93, y: 120, a: 78, b: 97, sp: 5), DLine(x: 146, y: 158, a: 99, b: 110, sp: 5), DLine(x: 93, y: 120, a: 112, b: 136, sp: 5), DLine(x: 93, y: 120, a: 138, b: 164, sp: 5), DLine(x: 93, y: 120, a: 166, b: 194, sp: 5), DLine(x: 93, y: 120, a: 196, b: 214, sp: 5), DLine(x: 93, y: 120, a: 216, b: 226, sp: 5)]),
        "MAP007_OPEN2": ("TALK7X", [DLine(x: 146, y: 158, a: 228, b: 246, sp: 5), DLine(x: 146, y: 158, a: 248, b: 260, sp: 5), DLine(x: 93, y: 120, a: 262, b: 281, sp: 5), DLine(x: 93, y: 120, a: 283, b: 306, sp: 5), DLine(x: 93, y: 120, a: 308, b: 328, sp: 5), DLine(x: 146, y: 158, a: 330, b: 350, sp: 5), DLine(x: 146, y: 158, a: 352, b: 362, sp: 5), DLine(x: 93, y: 120, a: 364, b: 377, sp: 5), DLine(x: 93, y: 120, a: 379, b: 413, sp: 5), DLine(x: 93, y: 120, a: 415, b: 419, sp: 5), DLine(x: 146, y: 158, a: 421, b: 426, sp: 5), DLine(x: 93, y: 120, a: 428, b: 463, sp: 5), DLine(x: 93, y: 120, a: 465, b: 479, sp: 5), DLine(x: 146, y: 158, a: 481, b: 496, sp: 5)]),
        "MAP007_KEY": ("TALK7X", [DLine(x: 150, y: 110, a: 500, b: 511, sp: 5), DLine(x: 90, y: 180, a: 513, b: 538, sp: 5), DLine(x: 90, y: 180, a: 540, b: 551, sp: 5), DLine(x: 150, y: 110, a: 553, b: 579, sp: 5), DLine(x: 150, y: 110, a: 581, b: 603, sp: 5), DLine(x: 150, y: 110, a: 605, b: 616, sp: 5)]),
        "MAP007_PASSWD": ("TALK7X", [DLine(x: 173, y: 114, a: 620, b: 626, sp: 5), DLine(x: 173, y: 114, a: 628, b: 640, sp: 5), DLine(x: 86, y: 153, a: 642, b: 652, sp: 5), DLine(x: 86, y: 153, a: 654, b: 673, sp: 5), DLine(x: 173, y: 114, a: 675, b: 689, sp: 5), DLine(x: 86, y: 153, a: 691, b: 704, sp: 5), DLine(x: 86, y: 153, a: 706, b: 723, sp: 5), DLine(x: 173, y: 114, a: 725, b: 740, sp: 5), DLine(x: 173, y: 114, a: 742, b: 768, sp: 5)]),
        "MAP007_PASSWD2": ("TALK7X", [DLine(x: 173, y: 114, a: 746, b: 768, sp: 5)]),
        // v4.178: Speaker_OPEN after power-on (process file 0x136330 states 8/12, show file 0x137B70).
        "MAP007_OPEN3": ("TALK7X", [DLine(x: 146, y: 158, a: 801, b: 812, sp: 5), DLine(x: 93, y: 120, a: 814, b: 832, sp: 5), DLine(x: 146, y: 158, a: 834, b: 844, sp: 5), DLine(x: 146, y: 158, a: 846, b: 865, sp: 5), DLine(x: 93, y: 120, a: 867, b: 884, sp: 5)]),
        "MAP007_OPEN4": ("TALK7X", [DLine(x: 93, y: 120, a: 886, b: 906, sp: 5), DLine(x: 93, y: 120, a: 908, b: 924, sp: 5), DLine(x: 146, y: 158, a: 926, b: 930, sp: 5), DLine(x: 93, y: 120, a: 932, b: 951, sp: 5), DLine(x: 93, y: 120, a: 953, b: 971, sp: 5), DLine(x: 93, y: 120, a: 973, b: 987, sp: 5)])]
    private var dlgIdx = -1, dlgT = 0, dlgKey = ""
    // v4.273: dialogue bubble anchoring. scriptCamTarget is the raw
    // (unclamped) DOS composition centre of the current script pan;
    // dlgCentre/hqCentre capture it when a dialogue starts so the
    // authored bubble offset can be shifted by (centre - camBase)
    // when panCamera's map-edge clamp (v4.271) moved the actual
    // camera away from the DOS framing. entryCentreRaw keeps the
    // unclamped DOS entry view centre for boss-intro/special-room
    // dialogues (dosViewCentre stores the clamped seed).
    private var scriptCamTarget: CGPoint?
    private var entryCentreRaw: CGPoint?
    private var dlgCentre: CGPoint?
    private var hqCentre: CGPoint?
    private var hqFrame = 260
    private var dlgNode: ActorNode?
    private var dlgPrompt: SKSpriteNode?   // v4.185: TalkBox end-of-line prompt (ITEM17.PSP sprites 612/613)
    private var dlgDoneT = 0
    private var dlgSeen: Set<String> = []
    /// Stage picked from the UI menu = fresh start: dialogs may play again, no gate arrival.
    func pickStage(_ v: String) { dlgSeen.removeAll(); arrivedFromCode = 0; arrivedStartPoint = 0; stage = v; logSession("pick \(v.isEmpty ? "flat" : v)") }
    private static let lateDialogs: Set<String> = ["MAPBOSS3", "MAP007", "MAP001", "MAP002", "MAP004"]   // started by position (Control2Boss3: camera x > 1200, players walk to x 1502), not on arrival
    private var dialogActive: Bool { dlgIdx >= 0 }
    private func startDialog(_ key: String? = nil, force: Bool = false) {
        dlgNode?.removeFromParent(); dlgNode = nil; dlgPrompt?.removeFromParent(); dlgPrompt = nil; dlgIdx = -1
        let k = key ?? stage
        if key == nil && Self.lateDialogs.contains(k) { return }
        if force { dlgSeen.remove(k) }   // v4.177: Speaker dialogs are repeatable (PASSWD reminder)
        guard inStage, !dlgSeen.contains(k), let d = Self.dialogs[k], Library.frameSet(d.set) != nil else { return }
        dlgSeen.insert(k); dlgKey = k
        // v4.273: capture the DOS composition centre this dialogue was
        // authored against. Script-pan cutscenes (HQ/Event3/Kid/
        // OldMan/Speaker/MAP004 HQ/MAP003 events) pan to a raw DOS
        // centre that panCamera may clamp; boss intros and the
        // special room use the raw entry framing. Follow-camera
        // dialogues (EV4 helicopter, boss-end, proximity hints,
        // Boss3) get no centre and anchor to the speaker instead
        // (dialogSpeaker below).
        if let t = cutscenePanTarget { dlgCentre = t }
        else if camOverride != nil { dlgCentre = scriptCamTarget ?? camOverride }
        else if ["MAPBOSS1", "MAPBOSS2", "MAPBOSS4", "MAPOCK", "MAPSPCL", "MAPSPCL2"].contains(k) { dlgCentre = entryCentreRaw }
        else { dlgCentre = nil }
        dlgIdx = 0; dlgT = 0; showDialogLine()
    }
    private func showDialogLine() {
        dlgNode?.removeFromParent(); dlgNode = nil
        dlgPrompt?.removeFromParent(); dlgPrompt = nil; dlgDoneT = 0
        guard let d = Self.dialogs[dlgKey], dlgIdx >= 0, dlgIdx < d.lines.count else { dlgIdx = -1; return }
        if dlgKey == "MAPBOSS3" { Sfx.playSound(84) }   // v4.230 (A1): PWBEEP per intro line
        boss1DialogPose()   // v4.167: BossStage1Control boss-pose choreography for this line
        motorBossDialogPose()   // v4.171: ControlMotorBoss boss-pose choreography for this line
        map004HQDialogPose()   // v4.191: Control8Stage4 HQ pose per line (0x0a/0x0d)
        let n = ActorNode(set: d.set); n.zPosition = 7000
        cam.addChild(n); dlgNode = n; dlgT = 0
        positionDialogBubble()   // v4.140/v4.214: DOS screen fraction of the current viewport
        // v4.185: TalkBox::show (file 0x80CD0) draws the end-of-line prompt once typing
        // finishes: counter % 20 < 7 -> ITEM17.PSP sprite 612 at screen (150,150), else
        // sprite 613 at (143,148) (putFixedSprite file 0x37BD0, slot 4 = ITEM17.PSP,
        // loadSprite(0x5A, 4)); the counter (TalkBox +0x1e) starts at typing completion
        // (process file 0x80C57). Same centre scaling as the bubble; hidden until done.
        if let (tex, sz) = Library.partTexture(set: "ITEM17", index: 612) {
            let p = SKSpriteNode(texture: tex, size: sz)
            p.anchorPoint = CGPoint(x: 0, y: 1); p.zPosition = 7001; p.isHidden = true
            cam.addChild(p); dlgPrompt = p
        }
    }
    /// v4.273: speaker world position for follow-camera dialogues
    /// (no script composition centre). Explicit per dialogue from
    /// the exe page tables: EV4 pages 0-3 are the E1_MOTOR, page 4
    /// the player; boss-end pages split by their authored x cluster
    /// (boss x135/137 vs player x56/165, MAPOCK_END all player);
    /// Boss3 lines are the Cooler; proximity-hint pages split by
    /// authored x cluster (NPC pages at x64-69 / MAP001 x172-175,
    /// player pages at x148-165 / MAP002 x200). Returns nil for
    /// composition dialogues and MAP007 proximity (speaker panel
    /// not identified; authored offset + safe clamp applies).
    private func dialogSpeaker() -> CGPoint? {
        guard let d = Self.dialogs[dlgKey], dlgIdx >= 0, dlgIdx < d.lines.count else { return nil }
        let l = d.lines[dlgIdx]
        let playerPt = CGPoint(x: px, y: py + pz + playerVisualZ)
        func enemyPt(_ kind: String) -> CGPoint? {
            enemies.first(where: { $0.kind == kind && !$0.dead }).map { CGPoint(x: $0.x, y: $0.y + $0.lift) }
        }
        switch dlgKey {
        case "MAP000_EV4":
            return dlgIdx < 4 ? CGPoint(x: e1MotorX, y: sceneY(e1MotorY) + e1MotorLift) : playerPt
        case "MAPBOSS3": return enemyPt("Cooler") ?? playerPt
        case "MAPBOSS2_END": return l.x > 100 ? (enemyPt("MotorBoss") ?? playerPt) : playerPt
        case "MAPBOSS4_END": return l.x < 150 ? (enemyPt("Megatron") ?? playerPt) : playerPt
        case "MAPOCK_END": return playerPt
        case "MAP001", "MAP002", "MAP004":
            let npcPage = dlgKey == "MAP001" ? l.x >= 165 : l.x < 100
            if !npcPage { return playerPt }
            if let h = Library.spawns(stage).first(where: { $0.cls.hasPrefix("Hint") }) {
                return CGPoint(x: CGFloat(h.x), y: sceneY(CGFloat(h.y)))
            }
            return playerPt
        default: return nil
        }
    }
    /// v4.273: bubble placement. Composition dialogues keep the
    /// authored DOS offset shifted by (raw framing centre - actual
    /// camera centre), so the tail keeps pointing at the speaker
    /// when the pan clamp / centred small map moved the camera
    /// (v4.221 native offset alone broke under the v4.271 clamp).
    /// Follow-camera dialogues anchor the tail tip beside the
    /// speaker's head (tail side from the bubble sprite, offset
    /// above the speaker). Either way the whole outline is clamped
    /// into the safe area. Called every dialogue tick and on
    /// viewport resize, so a still-panning camera (MAP003 events)
    /// carries the bubble with the world instead of sliding it
    /// across the actors.
    private func positionDialogBubble() {
        guard let d = Self.dialogs[dlgKey], dlgIdx >= 0, dlgIdx < d.lines.count, let n = dlgNode else { return }
        let l = d.lines[dlgIdx]
        let geo = bubbleGeometry(set: d.set, frame: l.a)
        if dlgCentre == nil, let sp = dialogSpeaker() {
            let s = CGPoint(x: sp.x - camBase.x, y: sp.y - camBase.y)
            let origin = CGPoint(x: s.x + (geo.tailRight ? -18 : 18) - geo.tail.x,
                                 y: s.y + 34 - geo.tail.y)
            n.position = clampBubble(origin, geo.bounds)
        } else {
            n.position = clampBubble(compositionBubblePoint(x: l.x, y: l.y, centre: dlgCentre), geo.bounds)
        }
    }
    private func stepDialog() {
        guard let d = Self.dialogs[dlgKey], dlgIdx >= 0, dlgIdx < d.lines.count, let n = dlgNode else { dlgIdx = -1; return }
        let l = d.lines[dlgIdx]
        n.show(min(l.b, l.a + dlgT / l.sp))
        positionDialogBubble()   // v4.273: follow pan clamp / speaker every tick
        if l.a + dlgT / l.sp >= l.b, let p = dlgPrompt {
            let first = dlgDoneT % 20 < 7
            if let (tex, sz) = Library.partTexture(set: "ITEM17", index: first ? 612 : 613) {
                p.texture = tex; p.size = sz
            }
            let sx: CGFloat = first ? 150 : 143, sy: CGFloat = first ? 150 : 148
            p.position = compositionBubblePoint(x: sx, y: sy, centre: dlgCentre)   // v4.273: prompt shifts with the bubble composition
            p.isHidden = false
            dlgDoneT += 1
        }
        dlgT += 1
    }
    private func advanceDialog() {
        guard let d = Self.dialogs[dlgKey], dlgIdx >= 0, dlgIdx < d.lines.count else { dlgIdx = -1; return }
        if dlgKey == "MAPBOSS1", let i = enemies.firstIndex(where: { $0.kind == "Boss1" && !$0.dead }), enemies[i].bState == 0x16 { return }   // v4.167: the turn finishes before line 6 (control state 25 -> 6 waits for boss state 0x15, file 0xAB55C)
        let l = d.lines[dlgIdx]
        if l.a + dlgT / l.sp < l.b { dlgT = (l.b - l.a) * l.sp; return }   // first press finishes the typing
        // v4.287: ControlMotorBoss sub 4 waits for boss state 101
        // (28 -> 101, frame 1250+(t/2)%29 for 57 ticks) before the
        // 294 page; the press that would advance starts the turn.
        if dlgKey == "MAPBOSS2_END", dlgIdx == 3,
           let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" && !$0.dead }) {
            if enemies[i].bState == 25 { enemies[i].bState = 28; enemies[i].bTick = 0; return }
            if enemies[i].bState == 28 { return }
        }
        // v4.287: snapshot the last intro frame (bubble included) for
        // the OckStageControl dissolve before the bubble is removed.
        if dlgKey == "MAPOCK", dlgIdx == d.lines.count - 1 { captureOckDissolve() }
        dlgIdx += 1
        if dlgIdx >= d.lines.count {
            showDialogLine()
            if dlgKey == "MAPBOSS1" { finishBoss1Intro() }   // v4.167: control state 26 (file 0xABA95)
            if dlgKey == "MAPBOSS2" { finishMotorBossIntro() }   // v4.171: control state 6 (file 0xE8E33)
            if dlgKey == "MAPBOSS2_END" { finishMotorBossEndDialog() }   // v4.171: control states 10-12 (file 0xE96CB)
            if dlgKey == "MAPOCK", ockDissolveNode != nil { ockDissolveT = 0; GameLog.log("OCK dissolve start ticks=128") }   // v4.287: state 14 dissolve, then the fight
            if dlgKey.hasPrefix("MAP007_") { finishSpeakerDialog(dlgKey) }   // v4.177: Speaker_OPEN/KEY/PASSWD
            return
        }
        showDialogLine()
    }

    // ---- Boss1 intro / transform (v4.167) ----
    // BossStage1Control (ctor file 0xAB060, process file 0xAB1D0) drives the boss through
    // pose states during the dialog: 0x17 from the ctor (frame 779 + (c/2) % 184, file
    // 0xA6553, facing right), control state 25 sets 0x16 (frame 564 + c, file 0xA8579;
    // at c == 26 facing flips and it becomes 0x15, frame 964 + (c/2) % 117, file
    // 0xA65A8), control state 24 (after dialog handlers 6 and 12) sets 0x18 (frame
    // 661 + c % 117, file 0xA6582), and dialog handlers 9-12/16-20 reset 0x15 at each
    // line. The 1P script table (DS:0x50b8) order is handlers 1,22,2,5,25,6,8,9,10,12,
    // 13,14,15,17,19,20,26 — the port plays all 20 lines (FAN/2P lines included, a
    // pre-existing deviation), so poses are mapped by line index (handler = line + 1).
    // Control state 26 (file 0xABA95) ends the intro: player control restored, two
    // ControlTrans1 (240,310)/(260,360) armed (patrol 100..500, HP 40/gems 3, counter
    // 14975 -> pang + spawn 26 ticks later), boss state 0x12 (jump-teleport onto the
    // player) — the fight does NOT start in idle. State 0x14 is not an intro state:
    // idle (file 0xA6987) enters it when +0x99 == 0 and HP < 30 (file 0xA69AA).
    private var bossTalkNode: ActorNode?
    private var bossTalkT = -1   // transform TalkBox (TALKHDX 353...363, sp 7) tick, -1 = none
    private func boss1DialogPose() {
        guard dlgKey == "MAPBOSS1", let i = enemies.firstIndex(where: { $0.kind == "Boss1" && !$0.dead }) else { return }
        switch dlgIdx {
        case 0...4: if enemies[i].bState != 0x17 { enemies[i].bState = 0x17; enemies[i].bTick = 0 }
        case 5: enemies[i].bState = 0x16; enemies[i].bTick = 0   // turn, then 0x15 for the line
        case 6, 7, 12, 13, 14: enemies[i].bState = 0x18; enemies[i].bTick = 0
        default: enemies[i].bState = 0x15; enemies[i].bTick = 0
        }
    }
    /// Animate a Boss1 pose state (0x15-0x18) one tick; returns true while the 0x16
    /// turn is still running (the dialog typing waits for it, as in the exe).
    @discardableResult
    private func stepBoss1Pose() -> Bool {
        guard let i = enemies.firstIndex(where: { $0.kind == "Boss1" && !$0.dead }) else { return false }
        let c = enemies[i].bTick
        switch enemies[i].bState {
        case 0x17: enemies[i].fr = 779 + (c / 2) % 184
        case 0x18: enemies[i].fr = 661 + c % 117
        case 0x15: enemies[i].fr = 964 + (c / 2) % 117
        case 0x16:
            enemies[i].fr = 564 + c
            if c == 26 {
                enemies[i].node.facingLeft = !enemies[i].node.facingLeft
                enemies[i].bState = 0x15; enemies[i].bTick = 0; enemies[i].fr = 964
                if let f = enemies[i].fr { enemies[i].node.show(f) }
                return false
            }
        default: return false
        }
        enemies[i].bTick += 1
        if let f = enemies[i].fr { enemies[i].node.show(f) }
        return enemies[i].bState == 0x16
    }
    /// Arm a ControlTrans1 pair the v4.154 way (pang warning + pending spawn in 26
    /// ticks, HP 40). Used by the Boss1 intro end and the state-0x14 transform.
    private func armBoss1TransPair(_ pts: [(CGFloat, CGFloat)], gems: Int) {
        // v4.228: Boss1 Trans pair = variant 1 (HP 90, gem 4, dmg 5) + variant 2
        // (HP 64, gem 3, dmg 4); contactDmg is derived from HP at pending spawn.
        for (idx, (sx, sy)) in pts.enumerated() {
            pending.append((26, "Trans1", sx, sceneY(sy), [128, 64], idx == 0 ? 90 : 64, idx == 0 ? 4 : 3, 0, 100, 500, false))   // v4.170: patrol band 100..500, EnemyInfo slot -> no self-chain
            let n = ActorNode(set: "ITEM17"); n.show(556)
            n.position = CGPoint(x: sx, y: sceneY(sy)); n.zPosition = 2000 - sceneY(sy)
            addChild(n); pangs.append((n, 0))
        }
    }
    private func finishBoss1Intro() {
        guard let i = enemies.firstIndex(where: { $0.kind == "Boss1" && !$0.dead }) else { return }
        armBoss1TransPair([(240, 310), (260, 360)], gems: 3)
        boss1Teleport(i)
        GameLog.log("BOSS1 intro end: state 0x12 teleport + Trans1 pair (240,310),(260,360)")
    }

    // ---- Boss2 intro / end dialog poses (v4.171) ----
    // ControlMotorBoss (ctor file 0xE8440, process file 0xE8510, show file 0xE9810):
    // intro state 5 sets the boss pending state 4 on boss-speaking pages (sub 0/3/8)
    // and 2 on player-speaking pages (sub 1/6/10); pages without a pending write keep
    // the previous pose. End state 9: sub 0 -> 25, sub 1 -> 26, sub 2 -> 25, sub 4
    // waits in 28 -> 101 (no page), sub 6 -> 100, sub 7 -> 81. State 6 (file
    // 0xE8E33) starts the fight with boss state 30; state 10 (file 0xE96CB) waits
    // for state 81, restores the player and spawns the SpecialKey at (250,357);
    // state 11 waits for the key to be taken, state 12 waits 150 ticks and exits.
    private func motorBossDialogPose() {
        guard dlgKey == "MAPBOSS2" || dlgKey == "MAPBOSS2_END",
              let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" && !$0.dead }) else { return }
        let pose: Int?
        if dlgKey == "MAPBOSS2" {
            switch dlgIdx { case 0, 3, 8: pose = 4; case 1, 6, 10: pose = 2; default: pose = nil }
        } else {
            switch dlgIdx { case 0, 2: pose = 25; case 1: pose = 26; case 5: pose = 100; case 6: pose = 81; default: pose = nil }   // v4.287: idx 4 keeps the 28 -> 101 turn (sub 4 wait)
        }
        if let p = pose, enemies[i].bState != p { enemies[i].bState = p; enemies[i].bTick = 0 }
    }
    /// Animate a MotorBoss dialog pose one tick (frame formulas from the state
    /// handlers in MotorBoss::process, file 0xE4110). The world is frozen by the
    /// dialog, so only the frame advances; state 81's gem/energy drops are issued
    /// by stepMotorBoss when the pose runs there, not here.
    private func stepMotorBossPose() {
        guard dlgKey == "MAPBOSS2" || dlgKey == "MAPBOSS2_END",
              let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" && !$0.dead }) else { return }
        let t = enemies[i].bTick
        switch enemies[i].bState {
        case 2: enemies[i].fr = 70 + (t / 2) % 67
        case 4: enemies[i].fr = 140 + (t / 2) % 64
        case 25: enemies[i].fr = 1090 + (t / 2) % 64
        case 26: enemies[i].fr = 1090
        case 28:   // v4.287: end-dialog turn, frame 1250+(t/2)%29, >56 -> 101
            enemies[i].fr = 1250 + (t / 2) % 29
            if t > 56 { enemies[i].bState = 101; enemies[i].bTick = 0; enemies[i].fr = 1333 }
        case 100: enemies[i].fr = 1323 + (t / 2) % 65
        case 101: enemies[i].fr = 1333
        case 81: enemies[i].fr = 1280 + (t / 2) % 28
        default: return
        }
        enemies[i].bTick += 1
        if let f = enemies[i].fr { enemies[i].node.show(f) }
    }
    private func finishMotorBossIntro() {
        guard let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" && !$0.dead }) else { return }
        enemies[i].bState = 30; enemies[i].bTick = 0; enemies[i].lift = 0
        GameLog.log("BOSS2 intro end: state 30 walk")
    }
    private func finishMotorBossEndDialog() {
        victoryLock = false   // v4.287: exe state 10 restores player control
        boss2EndPhase = 1; boss2EndT = 0
        dropItem("SpecialKey", n: 1, x: 250, y: sceneY(357))
        GameLog.log("BOSS2 end dialog done: SpecialKey at (250,357)")
    }

    // MARK: loop
    override func update(_ currentTime: TimeInterval) {
        if last == 0 { last = currentTime }
        acc += min(currentTime - last, 0.125); last = currentTime   // v4.233: cap catch-up at ~7 ticks (was 0.25 s / ~7 ticks at 30Hz) — no spiral of death
        while acc >= 1.0 / tickRate {
            acc -= 1.0 / tickRate
            interpBeginTick()
            step()
            interpEndTick()
        }
        // v4.215: render between the last two tick states. alpha is the
        // fraction of the next tick already elapsed. v4.233: logic is
        // 60Hz, so a 60Hz display shows alpha ~0 (tick states directly)
        // and 120Hz ProMotion shows the halfway frame between ticks.
        // With several catch-up steps in one frame, prev/curr are the last
        // two ticks, as they should be.
        applyInterp(CGFloat(acc * tickRate))
    }

    /// v4.215: before each logic tick, undo the interpolated positions
    /// (a few logic paths read node positions back: cam.position for
    /// activation ranges / level-up banner / drop height, conveyor-ridden
    /// node positions in stepConvey) and roll curr into prev. Children
    /// added outside a tick (UI handlers, stage build) start snapped at
    /// their spawn position.
    private func interpBeginTick() {
        if interpSnapAll {
            if interpRestoreOnSnap {
                // cam/player positions were already rewritten from logic by
                // setViewport (layoutViewport + refreshPlayer); restoring
                // them would undo the reframe (flat-arena cam is not
                // recomputed in step). Everything else goes back to curr.
                for i in interpNodes.indices where interpNodes[i].parent === self && interpNodes[i] !== cam && interpNodes[i] !== player {
                    interpNodes[i].position = interpCurr[i]
                }
                interpRestoreOnSnap = false
            }
            interpNodes.removeAll(keepingCapacity: true)
            interpPrev.removeAll(keepingCapacity: true)
            interpCurr.removeAll(keepingCapacity: true)
            interpSnap.removeAll(keepingCapacity: true)
            for n in children {
                interpNodes.append(n); interpPrev.append(n.position); interpCurr.append(n.position); interpSnap.append(true)
            }
            // v4.216: stage load/reset/viewport change — forget previous
            // part frames so nothing slides from the old pose/stage.
            for n in interpNodes {
                if let a = n as? ActorNode { enablePartInterp(a); a.partInterpClear() }
            }
            return
        }
        var w = 0
        for r in interpNodes.indices {
            let n = interpNodes[r]
            guard n.parent === self else { continue }   // removed since last tick: compact out
            n.position = interpCurr[r]
            if w != r {
                interpNodes[w] = n; interpPrev[w] = interpCurr[r]; interpCurr[w] = interpCurr[r]; interpSnap[w] = interpSnap[r]
            } else {
                interpPrev[w] = interpCurr[r]
            }
            w += 1
        }
        if w < interpNodes.count {
            interpNodes.removeLast(interpNodes.count - w)
            interpPrev.removeLast(interpPrev.count - w)
            interpCurr.removeLast(interpCurr.count - w)
            interpSnap.removeLast(interpSnap.count - w)
        }
        if children.count > interpNodes.count {
            for n in children where !interpNodes.contains(where: { $0 === n }) {
                interpNodes.append(n); interpPrev.append(n.position); interpCurr.append(n.position); interpSnap.append(true)
            }
        }
        // v4.216: roll part frames (prev = last tick's shown frame) before
        // step() shows new frames. Newly tracked actors have empty prev and
        // snap their first frame change.
        for n in interpNodes {
            if let a = n as? ActorNode { enablePartInterp(a); a.partInterpBeginTick() }
        }
    }

    /// v4.216: part-offset interpolation scope — player + enemies (bosses
    /// included, same ActorNode mechanism and slot behaviour).
    /// Sticky once enabled so death-animation nodes keep smoothing after
    /// leaving the enemies list. Scenery/item/dialogue actors excluded.
    /// v4.255: E1_MOTOR removed from the scope — its rotor frames are
    /// near-identical parts that the matcher can cross-match, shimmering
    /// at 120Hz halfway frames; scripted NPCs (OldMan/LittleKid/Speaker)
    /// were never in scope, so they never had this. Node-position
    /// interpolation (v4.215) still applies to the motor.
    private func enablePartInterp(_ a: ActorNode) {
        if a === e1MotorNode { a.partInterpEnabled = false; return }
        if a === player || enemies.contains(where: { $0.node === a }) {
            a.partInterpEnabled = true
        }
    }

    /// v4.215: after each logic tick, capture curr positions and decide
    /// per node whether this tick's move interpolates or snaps
    /// (teleport / warp / respawn / camera cut / stage load).
    private func interpEndTick() {
        for i in interpNodes.indices {
            let n = interpNodes[i]
            guard n.parent === self else { interpSnap[i] = true; continue }
            interpCurr[i] = n.position
            let dx = interpCurr[i].x - interpPrev[i].x
            let dy = interpCurr[i].y - interpPrev[i].y
            interpSnap[i] = interpSnapAll || dx * dx + dy * dy > Self.interpSnapDist2
            if interpSnap[i] {
                interpPrev[i] = interpCurr[i]
                (n as? ActorNode)?.partInterpSnap()   // v4.216: teleport/cut — parts snap with the node
            }
        }
        if children.count > interpNodes.count {
            for n in children where !interpNodes.contains(where: { $0 === n }) {
                interpNodes.append(n); interpPrev.append(n.position); interpCurr.append(n.position); interpSnap.append(true)
            }
        }
        interpSnapAll = false
    }

    /// v4.215: place tracked nodes between prev and curr. Logic state is
    /// never touched; interpBeginTick restores curr before the next tick.
    /// Static nodes (prev == curr) are left alone.
    private func applyInterp(_ alpha: CGFloat) {
        for i in interpNodes.indices {
            let p = interpPrev[i], c = interpCurr[i]
            let n = interpNodes[i]
            guard n.parent === self else { continue }
            if !(p.x == c.x && p.y == c.y) {
                if interpSnap[i] || alpha >= 1 {
                    n.position = c
                } else {
                    n.position = CGPoint(x: p.x + (c.x - p.x) * alpha, y: p.y + (c.y - p.y) * alpha)
                }
            }
            // v4.216: limb/part offsets lerp with the same alpha even when
            // the actor node itself is stationary (attacking in place).
            (n as? ActorNode)?.applyPartInterp(alpha)
        }
    }

    /// Control2Boss3 (exe 0xA69F0): once the camera passes x 1200 the players are walked through the wall line at x 1248 (floor value 999, solid for normal
    /// movement) to (1502,188) / (1480,212), then the TalkBox script runs. P1 target used here.
    private var bossWalk = false, bossWalkDone = false
    private func stepBossWalk() {
        refreshPlayer()   // v4.230: camera/player node follow the auto-walk (deadzone)
        if autoWalk(to: 1502, sceneY(188)) {
            bossWalk = false
            boss3MusicPhase = 1; Bgm.stop()   // v4.230 (A1): silence for the intro dialog
            startDialog("MAPBOSS3")
        }   // v4.226: DOS walk speed
    }

    // ---- MAP000 HighQuality cutscene (ControlEvent1_2, ctor file 0xB3780 / process file 0xB37F0 / show file 0xB4550) ----
    // Created by Control5Stage1 (file 0xB2D31) once its wave is cleared; recreated on every stage load, so it
    // replays on re-entry. Full DOS sequence (v4.282, file = VA + 0x26600): createObjects0 (VA 0x2aeb0)
    // creates ControlEvent1 (ctor file 0xB2E20, call VA 0x2b275) — rect x 2750..3100, y 1090..1200, grounded
    // player; step 2 auto-walks to (2980,1132) and seals x 2564 (file 0xB3310 loop), step 4 pans to view
    // (2878,1000) and plays dialog pages TALK1X 170..187 / 190..197 / 200..215 / 220..225 (bubble 120,135) /
    // 230..239 / 240..253 (show file 0xB36E0; other pages bubble 190,105); step 5 restores control and creates
    // Control5Stage1(50,51,52,53) (file 0xB30C3). Its ctor (file 0xB27B0) queues, behind the player (west),
    // ControlTrans1 (2780,1108) / ControlDisc1 (2818,1164) / ControlTracer1 (2715,1124) / ControlStander1
    // (2840,1116), all counter 14975 (pang at once, enemy ~26 ticks later), EnemyInfo indices 50..53, and a
    // per-slot count of 2: process (file 0xB2970) respawns each kind once after its first death (dropping
    // ItemEnergy2 / ItemDrink / ItemDrink / ItemEnergy1 at the spawn spot), sets a bit (+0x3c += 1/2/4/8)
    // when a slot is exhausted, clamps the view x >= 2607 while alive, and only when all four slots are
    // empty and its counter (+0x41) passes 50 creates ControlEvent1_2 and deletes itself — so the second
    // HQ dialog (this cutscene) cannot start until all 8 wave enemies are defeated. Port: the v4.280 manual
    // walk is kept for both dialogs (trigger x2900 instead of the DOS rect west edges 2750/2607); the first
    // dialog, the 4x2 wave with its item drops, and the 51-tick clear delay run as hqWavePhase 1/2/3 below.
    // Step machine (+0x1e), 1P path (the exe's 2P branches walk both players):
    //   1: wait for a grounded player (+0x40 == 0) inside rect x 2607..3200, y 1090..1200 (ctor fields
    //      +0x23/+0x27/+0x2b/+0x2f). On trigger the player's Stand/Walk pointers are swapped for
    //      CPU_StandEvent/CPU_WalkEvent, +0x42 = 1, CPUItemFlag cleared (file 0xB38BE).
    //   2: EventCPUx/y = (2980,1132), +0x42 = 2 (auto-walk, A_WalkEvent file 0x94950: arrival sets +0x42 = 1);
    //      changeBlockZHeight seals x 2564, y 1088..1184 at height 1 (file 0xB3B0C).
    //   3: wait for arrival (+0x42 == 1), then 6 ticks (counter +0x1f > 5, file 0xB3BDC).
    //   4 sub 0: pan the view (DS:0x5d72/0x5d76) at 2 px/tick to (2878,1000) (+0x33/+0x37, file 0xB3C6B);
    //      player facing +0x14 = 0 (right, toward HQ).
    //   4 sub 1: dialog pages (+0x22), typewriter frame = base + counter/5 clamped, counter += 100 at the
    //      clamp; Enter/ATTACK fast-forwards (counter += 100) then advances (file 0xB3D66). Frames are
    //      TALK1X (loadStage0 file 0x12A257: da3[45] TALK1X.MFM + da4[49] FNT1X.PSP into FontFrameInfo/
    //      FontFrame), drawn by showFixedFontFrame (file 0x3C790) at DOS screen positions (show file 0xB4550):
    //      page 0: 260..268 at (190,105) "호오, 제법이군!" (HQ)
    //      page 1: 270..289 at (190,105) "과연 어디까지 올 수 있는지 한번 지켜보겠다." (HQ)
    //      page 2: HighQualityPTR -> state 0x22, t = 0 (file 0xB3E6A); page 3: wait until HQ despawns.
    //      page 4: 290..301 at (120,135) "어, 어디로 사라진거지?" (player; +0x41 = 0x55 at counter 0)
    //      page 5: the ground event (file 0xB3F1E): player +0x41 = 0x56, EffectQuake(1), playSound(0x11)
    //      = EXPLODE (+ a stereo repeat), changeBlockZHeight raises x 2656..2888 at y 1092 to height 300,
    //      six Backobjs (BACKST1 sprites 39..44, slot 14) appear at (2767,1049) (2788,1048) (2809,1048)
    //      (2768,1077) (2788,1077) (2809,1077), ZMap tiles are written 0x8153; -> step 5.
    //   5: frame 316 at (120,135) "뭐야 이건? ......" (player facing +0x14 = 1, +0x41 = 0x55); any advance
    //      key -> step 6 (+0x41 = 0x56). The blink prompt (putFixedSprite 0x264/0x265) appears at counter > 140.
    //   6: pan to (2780,1000) (+0x3b/+0x3f), x at 4 px/tick, y at 2 (file 0xB4334).
    //   7: page 0: 320..333 at (95,145) "아! 저 위로 올라갈 수 있겠어."; advance -> step 8.
    //   8: restore CPU_Stand/CPU_Walk, +0x42 = 1, DS:0x7ade = 0, event deletes itself (file 0xB44DA).
    // Port adaptations: the world freezes during the event (dialog convention; the exe keeps other actors
    // running), HQ is force-spawned at the trigger (the port's 300 px spawn proximity would otherwise leave
    // it absent when the rect is entered at x 2607), the auto-walk uses DOS walk speed axis-wise (v4.226),
    // camera targets are the exe view centres clamped to the 480x270 viewport, the +0x41 talk poses and the
    // ZMap 0x8153 tile writes are not reproduced, and a missing TALK1X set falls back to the v4.145 plain flee.
    private var hqEventStep = 0   // exe +0x1e (0 = inactive, 1 = waiting for the trigger rect, 2...8 = cutscene)
    private var hqEventPage = 0   // exe +0x22
    private var hqEventT = 0      // exe +0x10 typewriter counter
    private var hqEventSub = 0    // exe +0x21 (step 4: 0 = camera pan, 1 = dialog)
    private var hqEventWait = 0   // exe +0x1f arrival counter (step 3)
    private var hqDlgNode: ActorNode?
    private var hqBackNodes: [SKSpriteNode] = []
    private var hqFloorOverrides: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
    private var camOverride: CGPoint?
    private var hqWavePhase = 0   // v4.282: 0 = waiting for the manual-walk trigger, 1 = ControlEvent1 first dialog, 2 = Control5Stage1 wave fighting, 3 = wave cleared (51-tick delay, then walk east), 4 = ControlEvent1_2 owns the sequence
    private var hqWaveSub = 0     // phase 1: 0 = auto-walk, 1 = camera pan, 2 = dialog pages
    private var hqWavePage = 0
    private var hqWaveT = 0       // phase 3 clear-delay counter (exe Control5Stage1 +0x41 > 50)
    private var hqWaveRemaining = [2, 2, 2, 2]        // exe Control5Stage1 +0x1c/+0x20/+0x24/+0x28 (each kind twice)
    private var hqWaveSlotActive = [false, false, false, false]
    /// v4.282: Control5Stage1 wave slots (ctor file 0xB27B0) — kind, spawn spot (map coords, all west of /
    /// behind the 2980 dialog spot), ctor speeds, Trans1 variant HP/gems + patrol band, first-death item.
    private static let hqWaveSlots: [(cls: String, x: CGFloat, y: CGFloat, sp: [Int], hp: Int?, gem: Int, patrolLo: CGFloat, patrolHi: CGFloat, item: String)] = [
        ("Trans1", 2780, 1108, [128, 64], 40, 2, 1100, 1175, "ItemEnergy2"),
        ("Disc1", 2818, 1164, [128, 32], nil, 0, 0, 0, "ItemDrink"),
        ("Tracer1", 2715, 1124, [192, 128], nil, 0, 0, 0, "ItemDrink"),
        ("Stander1", 2840, 1116, [160, 100], nil, 0, 0, 0, "ItemEnergy1"),
    ]
    /// v4.282: ControlEvent1 dialog pages (process file 0xB2EC0 step 4, show file 0xB36E0): TALK1X frame
    /// range + DOS bubble position (page 3 is the player's line at 120,135; the rest sit HQ-side 190,105).
    private static let hqFirstPages: [(base: Int, end: Int, x: CGFloat, y: CGFloat)] = [
        (170, 187, 190, 105), (190, 197, 190, 105), (200, 215, 190, 105),
        (220, 225, 120, 135), (230, 239, 190, 105), (240, 253, 190, 105),
    ]
    private var hqEventActive: Bool { hqEventStep >= 2 || hqWavePhase == 1 }   // v4.282: the first dialog also locks input / takes the advance key

    /// One tick of ControlEvent1_2. Returns true while the cutscene owns the tick (world frozen).
    private func stepHQEvent() -> Bool {
        if hqEventStep >= 2 || hqWavePhase == 1 { invuln = max(invuln, 2) }   // event actions clear the hittable flag (+0x35 = 0, A_WalkEvent file 0x94958)
        switch hqEventStep {
        case 1:
            // v4.282: the DOS order is ControlEvent1 first dialog -> Control5Stage1 wave behind the
            // player -> ControlEvent1_2 second dialog (header comment). The wave phases run here while
            // hqEventStep stays 1: phase 1 freezes the world (dialog), phase 2/3 let it run (fighting /
            // clear delay) and only then may the trigger below start the second dialog.
            if hqWavePhase == 1 { let r = stepHQFirstDialog(); refreshPlayer(); return r }
            if hqWavePhase == 2 { stepHQWave(); return false }
            if hqWavePhase == 3, hqWaveT > 0 { hqWaveT -= 1; return false }   // exe +0x41 counter passes 50 before ControlEvent1_2 exists
            // Trigger rect (file 0xB3806): grounded player inside x 2607..3200, y 1090..1200 (map coords).
            // v4.280 deviation (user: "착지하고 걸어서 저기까지 가야해"): the DOS rect starts west of
            // the gap landing spot (x~2664), so the cutscene fired right after the run-jump landing
            // and auto-walked the whole ~316 px to (2980,1132). The west edge moves to x2900 so the
            // player lands, walks east manually, and only the last <=80 px is scripted positioning;
            // v4.282 keeps the same manual walk for both dialogs (DOS ControlEvent1 rect starts x2750).
            // HQ's 300 px proximity spawn (x~3180) already brings it in around x2880, so it is present
            // before the trigger.
            guard stage == "MAP000", !playerDead, !dialogActive, jumpT < 0, fallT < 0, landingEndT == 0, pz == 0,   // v4.279: not mid landing-End
                  px > 2900, px < 3200, py > sceneY(1200), py < sceneY(1090) else { return false }
            if Library.frameSet("TALK1X") == nil {
                // No dialog set in the packs: keep the v4.145 behaviour (plain flee, no cutscene).
                hqEventStep = 0; hqWavePhase = 4
                if let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) {
                    enemies[i].bs = 0x22; enemies[i].bt = 0
                    GameLog.log("HQ runaway stage=MAP000 pos=(\(Int(px)),\(Int(py))) cutscene skipped (TALK1X missing)")
                }
                return false
            }
            forceSpawnHQ()
            if hqWavePhase == 0 {
                // ControlEvent1 trigger: seal the entrance like its step 2 (x 2564 wall, file 0xB3310;
                // the port override shape is the v4.153 one) and start the first dialog.
                hqFloorOverrides = [(x0: 2564, y0: 1088, x1: 2572, y1: 1192, h: 1, mask: false)]
                applyOverrides()
                hqWavePhase = 1; hqWaveSub = 0; hqWavePage = 0; hqEventT = 0; hqEventWait = 0
                GameLog.log("HQWAVE first dialog trigger stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
                return true
            }
            hqWavePhase = 4
            hqEventStep = 2
            GameLog.log("HQEVENT trigger stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
            return true
        case 2:
            // EventCPUx/y = (2980,1132) + sealed entrance (file 0xB3A12 / 0xB3B0C).
            hqFloorOverrides = [(x0: 2564, y0: 1088, x1: 2572, y1: 1192, h: 1, mask: false)]
            applyOverrides()
            hqEventWait = 0; hqEventStep = 3
        case 3:
            // Auto-walk to (2980,1132); on arrival wait 6 ticks (file 0xB3B54).
            if autoWalk(to: 2980, sceneY(1132)) {   // v4.226
                hqEventWait += 1
                if hqEventWait > 5 {
                    hqEventStep = 4; hqEventSub = 0; hqEventPage = 0; hqEventT = 0
                    camOverride = camBase
                    GameLog.log("HQEVENT arrived pos=(2980,1132)")
                }
            }
            stepHQEnemy()
        case 4 where hqEventSub == 0:
            // Pan to the exe view (2878,1000): centre (3038, sceneY(1100)) exact (v4.221: no viewport clamp).
            if panCamera(to: CGPoint(x: 3038, y: sceneY(1100)), speedX: 2, speedY: 2) {
                hqEventSub = 1; hqEventPage = 0; hqEventT = 0
                player.facingLeft = false   // +0x14 = 0: face HQ (file 0xB3D00)
                showHQBubble(x: 190, y: 105, frame: 260)
                GameLog.log("HQEVENT dialog page=0")
            }
            stepHQEnemy()
        case 4:
            stepHQDialogPage()
        case 5:
            // Frame 316 held until the advance key (file 0xB4252); blink prompt after counter 140.
            positionHQBubble()   // v4.273
            hqEventT += 1
            hqDlgNode?.alpha = hqEventT > 140 && (hqEventT / 10) % 2 == 1 ? 0.75 : 1
        case 6:
            // Pan to the exe view (2780,1000): centre (2940, sceneY(1100)), x at 4 px/tick (file 0xB4334).
            if panCamera(to: CGPoint(x: 2940, y: sceneY(1100)), speedX: 4, speedY: 2) {
                hqEventStep = 7; hqEventPage = 0; hqEventT = 0
                showHQBubble(x: 95, y: 145, frame: 320)
                GameLog.log("HQEVENT dialog page=7")
            }
        case 7:
            typeHQBubble(base: 320, end: 333)
        default:   // step 8: restore control (file 0xB44DA)
            hqDlgNode?.removeFromParent(); hqDlgNode = nil
            camOverride = nil; hqEventStep = 0; enterStand(); idleTick = 0
            GameLog.log("HQEVENT end stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
            return false
        }
        refreshPlayer()
        return true
    }

    /// v4.282: ControlEvent1 first dialog (process file 0xB2EC0): auto-walk to (2980,1132), wait 6
    /// ticks, pan to the (2878,1000) view, then the six TALK1X pages. On the last advance the wave
    /// spawns behind the player and control returns (exe step 5 creates Control5Stage1). The world is
    /// frozen like the second dialog (port convention); HQ idles/flees via stepHQEnemy.
    private func stepHQFirstDialog() -> Bool {
        if tagT >= 0 { return true }   // a tag warp in flight pauses the dialog (input is locked anyway)
        switch hqWaveSub {
        case 0:
            if autoWalk(to: 2980, sceneY(1132)) {
                hqEventWait += 1
                if hqEventWait > 5 { hqWaveSub = 1; camOverride = camBase; GameLog.log("HQWAVE arrived pos=(2980,1132)") }
            }
            stepHQEnemy()
        case 1:
            if panCamera(to: CGPoint(x: 3038, y: sceneY(1100)), speedX: 2, speedY: 2) {
                hqWaveSub = 2; hqWavePage = 0; hqEventT = 0
                player.facingLeft = false   // face HQ (east); the wave will swarm in from behind (west)
                let pg = Self.hqFirstPages[0]
                showHQBubble(x: pg.x, y: pg.y, frame: pg.base)
                GameLog.log("HQWAVE dialog page=0")
            }
            stepHQEnemy()
        default:
            let pg = Self.hqFirstPages[hqWavePage]
            typeHQBubble(base: pg.base, end: pg.end)
            stepHQEnemy()
        }
        return true
    }

    /// v4.282: queue one Control5Stage1 wave enemy (counter 14975: pang warning now, enemy ~26 ticks
    /// later via the pending spawner, tag 21+slot so stepHQWave can track the slot).
    private func spawnHQWaveSlot(_ slot: Int) {
        let d = Self.hqWaveSlots[slot]
        pending.append((26, d.cls, d.x, sceneY(d.y), d.sp, d.hp, d.gem, 21 + slot, d.patrolLo, d.patrolHi, false))
        let n = ActorNode(set: "ITEM17"); n.show(556)
        n.position = CGPoint(x: d.x, y: sceneY(d.y)); n.zPosition = 2000 - sceneY(d.y)
        addChild(n); pangs.append((n, 0))
        GameLog.log("HQWAVE spawn \(d.cls) slot=\(slot) pos=(\(Int(d.x)),\(Int(d.y))) remaining=\(hqWaveRemaining[slot])")
    }

    /// v4.282: Control5Stage1 process (file 0xB2970) while the wave fights: each slot respawns once
    /// after its first death (item drop at the spawn spot), and the second dialog stays locked until
    /// all 8 are defeated. No softlock: if the player dies or ends up west of the sealed entrance
    /// (pit-lift/death respawn at the stage entry, or a retreat over the pit), the wave resets and
    /// replays on re-approach, matching the exe recreating the controls on stage load. Tagging does
    /// not move the player, so the wave simply continues. An enemy that despawns without dying
    /// (pit fall) counts as defeated, so a slot can never wedge.
    private func stepHQWave() {
        if playerDead || px < 2564 {
            for e in enemies where e.tag >= 21 && e.tag <= 24 { e.node.removeFromParent() }
            enemies.removeAll { $0.tag >= 21 && $0.tag <= 24 }
            pending.removeAll { $0.tag >= 21 && $0.tag <= 24 }
            hqFloorOverrides = []; applyOverrides()
            hqWavePhase = 0; hqWaveRemaining = [2, 2, 2, 2]; hqWaveSlotActive = [false, false, false, false]
            GameLog.log("HQWAVE reset stage=MAP000 pos=(\(Int(px)),\(Int(py))) dead=\(playerDead)")
            return
        }
        for slot in 0..<4 where hqWaveRemaining[slot] > 0 && hqWaveSlotActive[slot] {
            let alive = enemies.contains { $0.tag == 21 + slot && !$0.dead } || pending.contains { $0.tag == 21 + slot }
            guard !alive else { continue }
            hqWaveSlotActive[slot] = false
            hqWaveRemaining[slot] -= 1
            let d = Self.hqWaveSlots[slot]
            GameLog.log("HQWAVE slot=\(slot) \(d.cls) defeated remaining=\(hqWaveRemaining[slot]) total=\(hqWaveRemaining.reduce(0, +))")
            if hqWaveRemaining[slot] == 1 {
                dropItem(d.item, n: 1, x: d.x, y: sceneY(d.y))   // exe first-death item at the spawn spot
                spawnHQWaveSlot(slot)
                hqWaveSlotActive[slot] = true
            }
        }
        if hqWaveRemaining.allSatisfy({ $0 == 0 }) {
            hqWavePhase = 3; hqWaveT = 51
            GameLog.log("HQWAVE cleared stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
        }
    }

    /// Step-4 dialog pages (file 0xB3D66). Pages 2/3 are the flee; page 5 is the ground event.
    private func stepHQDialogPage() {
        switch hqEventPage {
        case 0: typeHQBubble(base: 260, end: 268); stepHQEnemy()
        case 1: typeHQBubble(base: 270, end: 289); stepHQEnemy()
        case 2:
            // HighQualityPTR -> state 0x22, t = 0 (file 0xB3E6A). If HQ was already killed the exe would
            // dereference a null/stale pointer; the port just skips the flee and the wait below ends at once.
            hqDlgNode?.isHidden = true
            if let i = enemies.firstIndex(where: { $0.kind == "HighQuality" && !$0.dead }) {
                enemies[i].bs = 0x22; enemies[i].bt = 0
                GameLog.log("HQ runaway stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
            } else { GameLog.log("HQEVENT flee skipped (HQ already gone)") }
            hqEventPage = 3
            stepHQEnemy()
        case 3:
            // Wait until HighQualityPTR clears (despawn at t == 130, v4.145), then the player reacts.
            stepHQEnemy()
            if !enemies.contains(where: { $0.kind == "HighQuality" && !$0.dead }) {
                hqEventPage = 4; hqEventT = 0
                showHQBubble(x: 120, y: 135, frame: 290)
                GameLog.log("HQEVENT dialog page=4")
            }
        case 4: typeHQBubble(base: 290, end: 301)
        default:   // page 5: quake + explosion + raised row + Backobjs (file 0xB3F1E), then step 5
            startQuake(1)   // EffectQuake(1), file 0xB3F4C
            Sfx.playSound(0x11)   // EXPLODE (file 0xB3F70; the stereo repeat at 0xB4224 is the same id)
            hqFloorOverrides.append((x0: 2767, y0: 1040, x1: 2831, y1: 1100, h: 364, mask: false))   // v4.278: structure footprint only (sprites x2767..2830). The v4.271 240px-wide override made the whole south strip (y1088..1099) height 364, so the player could climb the terrace beside the pedestal without stepping on it and visual-z popped +64 on the ground (user video). Terrace proper is already 364 in FLOOR0; the south strip is 300 ground
            applyOverrides()
            for (x, y, s) in [(2767, 1049, 39), (2788, 1048, 41), (2809, 1048, 43), (2768, 1077, 40), (2788, 1077, 42), (2809, 1077, 44)] {
                guard let (tex, size) = Library.partTexture(set: "BACKST1", index: s) else {
                    GameLog.log("HQEVENT missing BACKST1 sprite \(s)"); continue
                }
                let n = SKSpriteNode(texture: tex, size: size)
                n.anchorPoint = CGPoint(x: 0, y: 1)   // putSprite top-left at (x, y) (Backobj::show, file 0x5BFF0)
                n.position = CGPoint(x: CGFloat(x), y: sceneY(CGFloat(y)))
                n.zPosition = 2000 - sceneY(CGFloat(y))
                addChild(n); hqBackNodes.append(n)
            }
            player.facingLeft = true   // step 5 sets +0x14 = 1 (file 0xB4264): turn toward the new structure
            hqEventStep = 5; hqEventPage = 0; hqEventT = 0
            showHQBubble(x: 120, y: 135, frame: 316)
            GameLog.log("HQEVENT ground event backobjs=\(hqBackNodes.count)")
        }
    }

    /// Typewriter tick: frame = base + counter/5 clamped to end; at the clamp the counter jumps +100
    /// (file 0xB3DCF), which is what lets the next advance key move to the next page.
    private func typeHQBubble(base: Int, end: Int) {
        let f = base + hqEventT / 5
        if f > end {
            hqDlgNode?.show(end)
            if hqEventT <= 100 { hqEventT += 100 }
        } else { hqDlgNode?.show(f) }
        positionHQBubble()   // v4.273
        hqEventT += 1
        hqDlgNode?.alpha = hqEventT > 140 && (hqEventT / 10) % 2 == 1 ? 0.75 : 1   // blink prompt (show, file 0xB45A3)
    }

    /// ATTACK during the cutscene = Enter/P1AT (checkKey(0x1c), file 0xB3D66): fast-forward first
    /// (counter += 100), advance once the counter is past 100. Pages 2/3 ignore the key; step 5 advances
    /// on any press (file 0xB42A7).
    private func advanceHQEvent() {
        if hqWavePhase == 1 {
            // ControlEvent1 pages advance like ControlEvent1_2 step 4 (checkKey file 0xB2FD9).
            guard hqWaveSub == 2 else { return }
            if hqEventT > 100 {
                hqWavePage += 1; hqEventT = 0
                if hqWavePage < Self.hqFirstPages.count {
                    let pg = Self.hqFirstPages[hqWavePage]
                    showHQBubble(x: pg.x, y: pg.y, frame: pg.base)
                    GameLog.log("HQWAVE dialog page=\(hqWavePage)")
                } else {
                    // Exe step 5: restore control, create Control5Stage1 — the wave swarms from behind.
                    hqDlgNode?.isHidden = true
                    camOverride = nil; enterStand(); idleTick = 0
                    hqWavePhase = 2; hqWaveRemaining = [2, 2, 2, 2]
                    for slot in 0..<4 { spawnHQWaveSlot(slot); hqWaveSlotActive[slot] = true }
                    GameLog.log("HQWAVE wave start stage=MAP000 pos=(\(Int(px)),\(Int(py)))")
                }
            } else { hqEventT += 100 }
            return
        }
        switch hqEventStep {
        case 4 where hqEventSub == 1 && hqEventPage != 2 && hqEventPage != 3:
            if hqEventT > 100 {
                hqEventPage += 1; hqEventT = 0
                if hqEventPage == 1 { showHQBubble(x: 190, y: 105, frame: 270); GameLog.log("HQEVENT dialog page=1") }
            } else { hqEventT += 100 }
        case 5:
            hqDlgNode?.isHidden = true
            hqEventStep = 6; hqEventT = 0
            GameLog.log("HQEVENT pan2")
        case 7:
            if hqEventT > 100 { hqEventStep = 8 } else { hqEventT += 100 }
        default: break
        }
    }

    private var hqBubbleX: CGFloat = 0, hqBubbleY: CGFloat = 0   // v4.214: last DOS bubble pos, for resize re-anchoring
    /// v4.273: HQ bubble at its authored DOS position shifted by the
    /// composition-centre offset captured in showHQBubble (raw pan
    /// centre 3038/2940 vs the v4.271 clamped camera), whole outline
    /// clamped into the safe area. Repositioned every tick so the
    /// second pan carries it with the actors.
    private func positionHQBubble() {
        guard let n = hqDlgNode else { return }
        let geo = bubbleGeometry(set: "TALK1X", frame: hqFrame)
        n.position = clampBubble(compositionBubblePoint(x: hqBubbleX, y: hqBubbleY, centre: hqCentre), geo.bounds)
    }
    private func showHQBubble(x: CGFloat, y: CGFloat, frame: Int) {
        if hqDlgNode == nil {
            let n = ActorNode(set: "TALK1X"); n.zPosition = 7000; cam.addChild(n); hqDlgNode = n
        }
        hqBubbleX = x; hqBubbleY = y; hqFrame = frame
        hqCentre = scriptCamTarget ?? camOverride ?? camBase   // v4.273
        hqDlgNode?.isHidden = false
        hqDlgNode?.alpha = 1
        positionHQBubble()
        hqDlgNode?.show(frame)
    }

    /// Move camOverride toward the target at the exe pan speed; true when arrived.
    private func panCamera(to rawTarget: CGPoint, speedX: CGFloat, speedY: CGFloat) -> Bool {
        // v4.271: clamp script pans to the map bounds. DOS view targets
        // (e.g. HQ/Event3 centre x3038) assumed the 320-wide DOS view;
        // with the expanded 585-wide viewport the unclamped centre put
        // the right edge past the 3200 map edge and the map looked cut
        // off during dialogue (user video).
        scriptCamTarget = rawTarget   // v4.273: raw DOS composition centre for bubble shift
        let target = clampedCamera(rawTarget)
        var o = camOverride ?? camBase
        o.x += max(-speedX, min(speedX, target.x - o.x))
        o.y += max(-speedY, min(speedY, target.y - o.y))
        camOverride = o
        return o == target
    }

    /// Spawn the MAP000 HQ now if the 300 px proximity spawn has not reached it yet (the exe's HQ exists
    /// from Control5Stage1; the cutscene rect starts 573 px from its spawn point).
    private func forceSpawnHQ() {
        guard let cfg = cfg, !enemies.contains(where: { $0.kind == "HighQuality" }) else { return }
        for i in stageSpawns.indices where !stageSpawns[i].done && stageSpawns[i].cls == "HighQuality" {
            stageSpawns[i].done = true
            let s = stageSpawns[i]
            guard let k = cfg.enemies[s.cls] else { return }
            let node = ActorNode(set: k.set); addChild(node); nextID += 1
            enemies.append(Enemy(id: nextID, kind: s.cls, node: node, state: Combat.State(hp: Self.spawnHP(kind: s.cls, stage: stage, k: k)), x: s.x, y: s.y, strong: false))
            let sv = speeds(s.cls, s.sp); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
            initEnemyZ(enemies.count - 1)   // v4.180
            node.position = CGPoint(x: s.x, y: s.y); node.zPosition = 2000 - s.y
            GameLog.log("HQEVENT force-spawn HQ pos=(\(Int(s.x)),\(Int(s.y)))")
            return
        }
    }

    /// Tick the HQ enemy (idle anim / flee) while the rest of the world is frozen, including the node
    /// placement stepEnemies normally does at its tail; a despawned HQ is removed like there.
    private func stepHQEnemy() {
        guard let i = enemies.firstIndex(where: { $0.kind == "HighQuality" }) else { return }
        refreshEnemyZ(i)   // v4.180
        if enemies[i].dead { enemies[i].dying -= 1 } else { stepHighQuality(i, dx: px - enemies[i].x, dy: py - enemies[i].y) }
        enemies[i].node.position = CGPoint(x: enemies[i].x, y: enemies[i].y + enemies[i].lift)
        enemies[i].node.zPosition = 2000 - enemies[i].y
        if let f = enemies[i].fr { enemies[i].node.show(f) }
        if enemies[i].dead && enemies[i].dying <= 0 { enemies[i].node.removeFromParent(); enemies.remove(at: i) }
    }

    /// EffectQuake trigger: (re)starts the screen shake. The exe spawns a separate EffectQuake object
    /// per trigger; the port keeps one slot — the triggers can never overlap in practice (the entry
    /// drop lands before any fight starts; a Motor lands at most once per reaction/death).
    private func startQuake(_ type: Int) {
        quakeCustom = nil
        quakeType = min(max(type, 0), 2)
        quakeT = 0
        quakeShift = CGFloat(Self.quakeTables[quakeType][0])
        cam.position = CGPoint(x: camBase.x, y: camBase.y - quakeShift)
        updateQuakeBand()
    }

    /// EffectQuake2 (ctor file 0x58DA0, process file 0x58E00): a 2-frame jolt — counter 0 shows
    /// shift 0, counters 1..2 show the ctor arg (clamped to 4) as a constant upward shift with the
    /// exposed bottom rows painted palette index 0x68, then it resets to 0 and despawns. Only call
    /// site is gameOver (file 0x6D9AF). Reuses the quake slot with a custom table.
    private func startQuake2(_ shift: Int) {
        let v = min(shift, 4)
        quakeCustom = [0, v, v, 0]; quakeType = 3; quakeT = 0; quakeShift = 0
        cam.position = CGPoint(x: camBase.x, y: camBase.y)
        updateQuakeBand()
    }

    /// v4.159: exe gameOver (file 0x6D880) — SBSTOP, loadSprite(86, 17) = GAMEOVE2.PSP (da4[86],
    /// 20 sprites, exported loose under Title/gameover/), then the letter physics in stepGameOver.
    /// DOS 320x200 coordinates are centred 1:1 in the 480x270 scene (cam child, anchor top-left).
    private func startGameOver() {
        Bgm.stop(); Sfx.stopAll()   // SBSTOP (file 0xA53A0) — the exe plays no music/sound in gameOver (v4.230 A7)
        gameOverPhase = 1; gameOverT = 0
        goX = -30; goVX = 10; goDir = 1; goC = 0; goY = -120; goVY = 0; goG = 0; goBounce = 0
        for n in goNodes { n.removeFromParent() }; goNodes = []
        for i in 0..<11 {
            let n = SKSpriteNode(texture: Library.texture("Title/gameover/gameover_" + String(format: "%02d", i < 8 ? i : (i == 8 ? 18 : (i == 9 ? 8 : 11))) + ".png"))
            n.anchorPoint = CGPoint(x: 0, y: 1); n.zPosition = 6400; cam.addChild(n); goNodes.append(n)
        }
        layoutGameOver()
    }
    private func layoutGameOver() {
        guard goNodes.count == 11 else { return }
        func place(_ i: Int, _ dosX: Int, _ dosY: Int) { goNodes[i].position = CGPoint(x: CGFloat(dosX - 160), y: CGFloat(100 - dosY)) }
        // sprites 0..5 at (100 + DS:0x335c[i], goY + DS:0x3374[i]) — tables file 0x15395C / 0x153974
        let lx = [0, -10, 50, 50, 100, 110], ly = [0, 41, -8, 41, -5, 41]
        for i in 0..<6 { place(i, 100 + lx[i], goY + ly[i]) }
        place(6, 105, goX + 1); place(7, 180, goX)   // sprites 6/7 ride the horizontal physics
        // character at y 166: sprite 14/16/18 (+ parity) and x 129/113/95 by goY band
        let band = goY < -40 ? 0 : (goY < 20 ? 1 : 2)
        let spr = [14, 16, 18][band] + (gameOverT & 1)
        goNodes[8].texture = Library.texture("Title/gameover/gameover_" + String(format: "%02d", spr) + ".png")
        if let t = goNodes[8].texture { goNodes[8].size = t.size() }
        place(8, [129, 113, 95][band], 166)
        // phase-2 sparkles: sprites 8..10 at (157, goY + 8), 11..13 at (185, goY + 8), frame tables
        // DS:0x338c / DS:0x33dc (files 0x15398C / 0x1539DC), indexed by the hold tick
        let sp1 = [8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 9, 9, 10, 10, 10, 10, 10, 10, 9, 9]
        let sp2 = [11, 11, 11, 11, 11, 11, 11, 11, 11, 11, 12, 12, 13, 13, 13, 13, 13, 13, 12, 12]
        goNodes[9].isHidden = gameOverPhase != 2; goNodes[10].isHidden = gameOverPhase != 2
        if gameOverPhase == 2 {
            goNodes[9].texture = Library.texture("Title/gameover/gameover_" + String(format: "%02d", sp1[gameOverT % 20]) + ".png")
            goNodes[10].texture = Library.texture("Title/gameover/gameover_" + String(format: "%02d", sp2[gameOverT % 20]) + ".png")
            place(9, 157, goY + 8); place(10, 185, goY + 8)
        }
    }
    /// One tick of exe gameOver. Phase 1 mirrors its integer physics exactly (x bounce between the
    /// goX > 130 turnarounds, y drop from -120 with gravity, floor goY = 98: each landing fires
    /// EffectQuake2(-goVY) — shifts 12/7/4/2/1, clamped to 4 — and ends when goVY == -1 and
    /// |goVX| < 2, at tick 72). Phase 2 is the 77-tick hold (sparkles); the exe then waits for a
    /// key (checkKey 1/28/57) — ATTACK here (see attackPressed). The palette fade and player
    /// deletion at the exe tail are not reproduced; finishGameOver returns to the title.
    private func stepGameOver() {
        gameOverT += 1
        if gameOverPhase == 1 {
            if goVY == -1 && abs(goVX) < 2 { gameOverPhase = 2; gameOverT = 0; goX += 1; goY += 8; layoutGameOver(); return }
            let dx = goDir * goC + goVX; goX += dx
            if goDir == 1 && goX > 130 { goDir = -1; goC = 0; goVX = dx / 2 }
            else if goDir == -1 && goX <= 130 { goDir = 1; goC = 0; goVX = dx * 4 / 5 }
            goY += goVY + goG
            if goVY + goG > 0 {
                goBounce -= 1
                if goY > 98 { goY = 98; goVY = 3 * goBounce / 5; startQuake2(-goVY); goG = 0; goBounce = 0 }
            }
            goC += 1; goG += 1
        }
        layoutGameOver()
    }
    private func finishGameOver() {
        gameOverPhase = 0
        for n in goNodes { n.removeFromParent() }; goNodes = []
        if let g = onGameOver { g() } else { reset() }   // v4.132: DOS gameOver -> title; no handler (Arena tab standalone) keeps the old reset
    }

    /// Effect_READY::process/show (files 0x588F0/0x58910): counter
    /// increments each tick, deletes past 150; visible while
    /// (counter >> 3) & 1 (8 ticks on, 8 off, starting hidden). The
    /// effect never locks the player in DOS (it is a pure overlay
    /// effect in the effect list), so movement during READY is
    /// original behaviour and stays allowed.
    /// v4.244: user found READY long at the v4.233 real-time-faithful
    /// 300 ticks/60Hz = 5 s, so it now runs the DOS tick counts
    /// unscaled: 150 ticks at 60 = 2.5 s, blink 8 on/8 off. Deliberate
    /// deviation from the DOS real-time duration, user-directed.
    private func stepReady() {
        guard readyT >= 0 else { return }
        readyT += 1
        if readyT > 150 {   // v4.244: 2.5 s at 60 ticks (was 300 = 5 s)
            readyT = -1
            for n in readyNodes { n.removeFromParent() }; readyNodes = []
            return
        }
        let vis = (readyT >> 3) & 1 == 1   // v4.244: 8 ticks on/off
        for n in readyNodes { n.isHidden = !vis }
    }

    /// EffectQuake::process (file 0x58CD0): each tick writes EFFECTQUAKE[type][counter] to EffectViewX
    /// (the blit offset) and pre-paints that many bottom rows; counter past the table end despawns the
    /// effect with the view back at 0. Runs at the top of step() so it keeps ticking while the world
    /// is frozen (dialog/warp/boss-walk) — the exe's effect list is independent of the world freeze,
    /// and the entry-drop quake would otherwise never advance (the stage dialog starts on landing).
    private func stepQuake() {
        guard quakeT >= 0 else { return }
        quakeT += 1
        let table = quakeCustom ?? Self.quakeTables[quakeType]
        if quakeT >= table.count { quakeT = -1; quakeShift = 0 } else { quakeShift = CGFloat(table[quakeT]) }
        cam.position = CGPoint(x: camBase.x, y: camBase.y - quakeShift)
        updateQuakeBand()
    }

    /// The exposed bottom rows (exe: 320-wide, table-value rows of palette index 0x68 = #040404).
    /// A cam child, so it stays glued to the bottom edge while the camera scrolls.
    private func updateQuakeBand() {
        guard quakeShift > 0 else { quakeBand?.isHidden = true; return }
        if quakeBand == nil {
            let b = SKSpriteNode(color: SKColor(red: 4 / 255, green: 4 / 255, blue: 4 / 255, alpha: 1), size: CGSize(width: size.width, height: 1))
            b.zPosition = 6500; cam.addChild(b); quakeBand = b
        }
        quakeBand?.isHidden = false
        quakeBand?.size = CGSize(width: size.width, height: quakeShift)
        quakeBand?.position = CGPoint(x: 0, y: -size.height / 2 + quakeShift / 2)
    }

    /// v4.230 (P4): DOS fadeInOutBlack on stage entry (playStage
    /// entry, file 0x6FFAB area) — after the NOW LOADING screen
    /// (ArenaView pauses the scene under it, so the fade starts
    /// when loading lifts). ~60 ticks black -> clear (v4.233: 30 at 30Hz, same ~1 s).
    private func stepEntryFade() {
        guard entryFadeT >= 0 else { return }
        entryFadeT += 1
        if entryFadeNode == nil {
            let n = SKSpriteNode(color: .black, size: size)
            n.zPosition = 8500; cam.addChild(n); entryFadeNode = n
        }
        entryFadeNode?.size = size
        entryFadeNode?.alpha = max(0, 1 - CGFloat(entryFadeT) / 60)   // v4.233
        if entryFadeT >= 60 {   // v4.233
            entryFadeT = -1
            entryFadeNode?.removeFromParent(); entryFadeNode = nil
        }
    }

    /// v4.230 (P6): MAP003/MAP003EV cutscene camera pan at
    /// 2 px/tick to the DOS framing centre (actor-group centre;
    /// exact exe view targets not decoded — approximation, poses
    /// likewise), plus EffectRainServer rain on MAP003 after
    /// Event3_3: diagonal streaks in camera space + RAIN2/RAIN3
    /// loops (SFX 60/61, throttled to one start).
    private func stepCutscenePanRain() {
        if let t = cutscenePanTarget {
            if panCamera(to: t, speedX: 2, speedY: 2) { cutscenePanTarget = nil }
            camBase = camOverride ?? camBase
            cam.position = CGPoint(x: camBase.x, y: camBase.y - quakeShift)
            updateBackdrop()
        }
        guard rainActive, stage == "MAP003" else {
            if !rainNodes.isEmpty { for n in rainNodes { n.removeFromParent() }; rainNodes = [] }
            return
        }
        if rainNodes.isEmpty {
            for i in 0..<60 {
                let n = SKSpriteNode(color: SKColor(red: 0.65, green: 0.8, blue: 1, alpha: 0.55),
                                     size: CGSize(width: 1, height: 7))
                n.zRotation = 0.35; n.zPosition = 6500
                n.position = CGPoint(x: -size.width / 2 + CGFloat((i * 97) % 640),
                                     y: -size.height / 2 + CGFloat((i * 61) % 360))
                cam.addChild(n); rainNodes.append(n)
            }
            Sfx.startLoopSound(60, volumeScale: 0.5)
            Sfx.startLoopSound(61, volumeScale: 0.35)
        }
        for n in rainNodes {
            n.position.x -= 2; n.position.y -= 7
            if n.position.y < -size.height / 2 - 8 {
                n.position.y = size.height / 2 + 8
                n.position.x = -size.width / 2 + CGFloat.random(in: 0...max(1, size.width), using: &rng)
            }
            if n.position.x < -size.width / 2 - 8 { n.position.x += size.width + 16 }
        }
    }

    /// v4.252 (user request): the tagged-out partner rests, so their
    /// heat gauge cools while inactive. Before this, otherHeat was
    /// frozen at whatever it was when swapped out — an overheated
    /// character came back still overheated. Rate: 1 unit per 6 ticks
    /// at 60 ticks/s = 10/s, so a full 108 gauge empties in ~10.8 s
    /// and drops below the tired threshold (>74) in ~3.4 s. For
    /// comparison the active character cools 1 per 16 ticks while
    /// standing/walking (DOS A_Stand/A_Walk dec [+0x9a] every 16
    /// ticks, docs/HEAT.md) — resting off-screen is ~2.7x faster.
    /// Queued positive pending dissipates first instead of raising
    /// the gauge; queued negative pending (Drink/cheat) still drains
    /// 1/tick into the gauge like processHeatGauge. Swapping back in
    /// early keeps the remaining heat (still >74 -> tired again at
    /// combo end, as before). Heat is not in the save file, so
    /// CONTINUE starts both gauges at 0 (fully cooled).
    private func stepOtherHeatCooling() {
        if otherHeatPending < 0 {
            otherHeat -= 1; otherHeatPending += 1
            if otherHeat < 0 { otherHeat = 0; otherHeatPending = 0 }
        }
        guard otherHeat > 0 || otherHeatPending > 0 else { otherHeatCool = 0; return }
        otherHeatCool += 1
        if otherHeatCool >= 6 {
            otherHeatCool = 0
            if otherHeatPending > 0 { otherHeatPending -= 1 }
            else if otherHeat > 0 { otherHeat -= 1 }
        }
    }

    /// v4.268: near the MAP000 ? signpost before the wide east gap
    /// (left floor ends x2535..2559 by row, right floor starts x2664..2696,
    /// both height 300; no elevator/button/warp spawn there — the red
    /// pillar is baked Backobj art), show how to cross once per stage
    /// entry: double-tap right to run, keep running, jump at the edge.
    /// Offline sim (FLOOR0.DAT + port jump rules): long run jump moves
    /// 4px/tick for ticks 5..38 = 136px; takeoff x2520..2560 at y1112..1128
    /// lands with support on the far side (margin ~24px past the gap).
    private func stepRunJumpHint() {
        if let n = runJumpHintNode {
            runJumpHintT += 1
            if runJumpHintT > 360 { n.removeFromParent(); runJumpHintNode = nil }
            else if runJumpHintT > 300 { n.alpha = CGFloat(360 - runJumpHintT) / 60 }
            return
        }
        guard !runJumpHintShown, stage == "MAP000", inStage, !dialogActive, !locked,
              px > 2280, px < 2560, sceneY(py) > 1060, sceneY(py) < 1180 else { return }
        runJumpHintShown = true; runJumpHintT = 0
        let label = SKLabelNode(fontNamed: "Menlo-Bold")
        label.text = "오른쪽 두 번 눌러 달리기 → 끝에서 점프!"
        label.fontSize = 13; label.fontColor = .white
        label.horizontalAlignmentMode = .center; label.verticalAlignmentMode = .center
        let bg = SKShapeNode(rectOf: CGSize(width: 330, height: 30), cornerRadius: 8)
        bg.fillColor = SKColor(white: 0, alpha: 0.55); bg.strokeColor = .clear
        let root = SKNode(); root.zPosition = 6150
        root.position = CGPoint(x: 0, y: size.height / 2 - safeInsetsScene.top - 42)
        root.addChild(bg); root.addChild(label); cam.addChild(root)
        runJumpHintNode = root
        GameLog.log("HINT run-jump sign pos=(\(Int(px)),\(Int(py))) stage=MAP000")
    }

    private func step() {
        stepRunJumpHint()   // v4.268
        halfRateTick += 1   // v4.233: presentation half-rate gate
        stepEntryFade()   // v4.230 (P4): fade-in ticks through dialog/drop freezes
        stepCutscenePanRain()   // v4.230 (P6): pan + rain tick through dialog freezes
        if levelUpMusicResumeT > 0 {   // v4.230 (A8)
            levelUpMusicResumeT -= 1
            if levelUpMusicResumeT == 0 { syncBgm() }
        }
        stepReady()   // v4.221: Effect_READY is an effect-list actor, ticks through freezes
        stepQuake()   // v4.151: the quake is a screen effect
        stepBadak()   // v4.165: Boss1 floor ripple
        stepOckBack()   // v4.200: BadakControl parallax drift (control-list actor, runs through the dialog)
        updateBossBar()   // v4.174: boss show draws the bar every tick, dialogs included
        if tagCooldown > 0, tagT < 0 { tagCooldown -= 1 }   // v4.239: 0.3 s between tags
        stepOtherHeatCooling()   // v4.252: tagged-out partner's heat cools (also during tag/dialog)
        if tagT >= 0 { stepTag(); invuln = max(invuln, 2) }   // v4.243: enemies/bosses/projectiles keep stepping during the tag (user request; was a world freeze like the mod pause). Player control is locked below and hurtPlayer/startSlip refuse damage until beam-in lands.
        if gameOverPhase > 0 { if halfRate { stepGameOver() }; return }   // v4.233: half-rate presentation   // v4.159: game-over sequence freezes the world (exe gameOver loop) — it keeps ticking while the world is frozen (dialog/warp/boss-walk), like the exe's effect list
        if hqEventStep >= 1, stepHQEvent() { return }   // v4.153: MAP000 HQ cutscene (ControlEvent1_2) — step 1 only watches for the trigger rect
        if stepMap000Events() { refreshPlayer(); return }   // v4.193: MAP000 ControlEvent3/4 cutscene phases freeze the world; armed/fight/condenser run alongside
        if bossWalk { stepBossWalk(); return }
        if speakerPhase != 0, stepSpeakerCutscene() { return }   // v4.177: ControlSpeaker_ST7 camera pan / eye-open / OPEN cliff pan
        if stepArena() { refreshPlayer(); return }   // v4.190: MAP002 electric-wall arena cutscene phases freeze the world (walk/pan/dialog)
        if stepMap002Events() { refreshPlayer(); return }   // v4.194: MAP002 kid cutscene freezes; platform/bridge run alongside
        if stepMap001Events() { refreshPlayer(); return }   // v4.196: MAP001 old-man cutscene freezes; actors animate alongside otherwise
        stepCaveCollapse()   // v4.192: ControlCaveStage4 is a control-list actor — it runs even while the MAP004 HQ cutscene freezes the world
        stepMap004Controls()   // v4.195: Control1~5 + ControlMist run alongside (control-list actors, no freeze)
        stepStatue10()   // v4.200: Control10Stage4 statue activation/explosion
        if stepMap004HQ() { refreshPlayer(); return }   // v4.191: MAP004 HQ/statue cutscene phases freeze the world; fight/explosion run alongside
        if dialogActive { updateSpeakerEyes(); stepMotorBossPose(); if stage == "MAP003", map003PendingEvent == 1 || map003PendingEvent == 2 { invuln = max(invuln, 2); stepEnemies() }   // v4.283 (D): Bolt commanders keep approaching through the dialog (exe ControlEvent3_1 states 4-6); player unhittable like other event actions
            if !stepBoss1Pose() { stepDialog() }; return }   // v4.167: Boss1 pose animates through the dialog; typing waits out the 0x16 turn
        if ockDissolveT >= 0 { stepOckDissolve(); refreshPlayer(); return }   // v4.287: world frozen through the 128-tick dissolve (boss pending 0x10)
        if warpTransitActive { stepWarpTransit(); return }   // v4.284: star-sky transit pauses the world (like a dialog)
        stepElevators(); stepSunk()
        if spclT > 0 { stepSpecialRoom() }
        if halfRate { stepBanner(); stepGemFX() }   // v4.233: half-rate presentation
        if dropT >= 0 && dropHalf { stepBoss1Pose() }   // v4.167: boss holds its 0x17 intro pose while the player drops in
        if dropT >= 0 {
            dropT += 1
            // v4.147: revive (0x41) falls table[counter] (1,2,3..cap 35); stage entry (0x42) falls
            // table[counter/2] (1,1,2,2,3,3..) — A_EntranceSpecial, file 0x94FC0. At tick N (dropT=N
            // after the increment) the exe counter is N-1, so the step is table[(N-1)/2] = (N-1)/2+1.
            dropZ -= CGFloat(min(dropHalf ? (dropT - 1) / 2 + 1 : dropT, 35)); invuln = max(invuln, 2)
            if dropZ <= 0 {
                dropZ = 0; dropT = -1; invuln = max(invuln, 200)   // landing: +0x13e = 0xc8 = the invincibility/blink timer (process 0x5e063: decremented per tick, blink every 4)
                if dropHalf { dropHalf = false; GameLog.log("ENTRY landed stage=\(stage) invuln=200"); startQuake(1); startDialog() }   // v4.151: landing quake (EffectQuake ctor, file 0x58C70, arg 1) — A_EntranceSpecial, file 0x94FC0 (FAN: file 0x9F380). The revive (0x41, file 0x94F50) has no quake on landing, so only the entry drop quakes.
                else { GameLog.log("REVIVE landed pos=(\(Int(px)),\(Int(py))) invuln=200") }
            }
        }
        if levelUpT > 0 { if halfRate { stepLevelUp() } } else if doorT > 0 { stepDoor() } else if warpT > 0 { stepWarp() } else if dropT >= 0 { invuln = max(invuln, 2) } else if spclT > 0 { invuln = max(invuln, 2) } else if tagT >= 0 { invuln = max(invuln, 2) } else { stepPlayer(); stepConvey(); stepSparkFloor() }   // v4.183: conveyor displacement after the player's own move; v4.243: tag locks player movement (beam holds position, incl. mid-air) while the world runs
        if !(dropT >= 0 && dropHalf) { stepEnemies() }   // v4.147: the boss holds its spawn pose until the entry drop lands (exe: Ocking sits in idle state 0x11 through the dialog; without this it could move/attack during the ~26-tick fall and the v4.140 dialog tail would point at the wrong place)
        spawnTimer -= 1
        stepPlanted(); stepProps286(); stepMissiles(); stepPoppleShots(); stepRockets()   // v4.286: Prop boomerang
        if inStage, stage == "MAPBOSS3" { stepCoolers(); if px > 1225, !bossWalkDone, !dialogActive { bossWalk = true; bossWalkDone = true } }
        if inStage, !dialogActive, !dlgSeen.contains(stage), Self.dialogs[stage] != nil, stage.hasPrefix("MAP00"), stage != "MAP007", stage != "MAP004",
           let h = Library.spawns(stage).first(where: { $0.cls.hasPrefix("Hint") }),
           abs(CGFloat(h.x) - px) < 80, abs(sceneY(CGFloat(h.y)) - py) < 100 { startDialog(stage) }   // HintMan/Video proximity (unchanged); v4.287: HintDenser is hit-triggered (stepHintDenser)
        stepHintDenser()   // v4.287
        if inStage, stage == "MAP007", px > 1700, px < 1800 { startDialog("MAP007") }
        if inStage, Self.bossStages[stage] != nil {
            stepPending283(); stepGoArrow283(); stepEffectFx283()   // v4.283 (C): pending/pang used to tick only in stageSpawn (non-boss), so Boss1's Trans1 pair never spawned
            if stage == "MAPBOSS2" {
                // v4.171: ControlMotorBoss states 10-12 — the stage ends only after the
                // end dialog, the SpecialKey pickup and a further 150 ticks.
                if boss2EndPhase == 3 {
                    // v4.287: ControlMotorBoss state 8 — fadeInOutBlack
                    // 100 -> 0, teleport at black, then fade back in.
                    boss2EndT += 1; invuln = max(invuln, 2)
                    setBossFade(min(1, CGFloat(boss2EndT) / 100))
                    if boss2EndT >= 100 {
                        px = 31; py = sceneY(374); pz = 0; jumpT = -1; fallT = -1
                        if let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" }) { enemies[i].node.facingLeft = true }
                        boss2EndPhase = 4; boss2EndT = 0
                        GameLog.log("BOSS2 end fade-out done, teleported (31,374), fade in")
                    }
                } else if boss2EndPhase == 4 {
                    boss2EndT += 1; invuln = max(invuln, 2)
                    setBossFade(max(0, 1 - CGFloat(boss2EndT) / 100))
                    if boss2EndT >= 100 {
                        setBossFade(0); victoryLock = false
                        boss2EndPhase = 0; boss2EndT = 0
                        startDialog("MAPBOSS2_END")
                        if !dialogActive, let i = enemies.firstIndex(where: { $0.kind == "MotorBoss" && !$0.dead }) {
                            enemies[i].bState = 81; enemies[i].bTick = 0; finishMotorBossEndDialog()
                        }   // dialog already seen this session: skip to the key
                        GameLog.log("BOSS2 end dialog start")
                    }
                } else if boss2EndPhase == 1, !dialogActive, !items.contains(where: { $0.cls == "SpecialKey" }) {
                    boss2EndPhase = 2; boss2EndT = 0
                    // v4.287: the boss stays in state 81 until the stage
                    // exits (exe state 12), so the counter-220
                    // ItemEnergy2 still spawns if the key is taken early.
                    GameLog.log("BOSS2 SpecialKey taken, exit in 150 ticks")
                } else if boss2EndPhase == 2 {
                    boss2EndT += 1
                    if boss2EndT > 150 { finishBoss() }
                }
            } else if stage == "MAPBOSS1" {
                // v4.229: BossEndControl (file 0xABBE0) — death state 0x51 in
                // stepBoss1 spawns the value-10 gem at counter 70 and the
                // ItemEnergy2 at counter 80; the victory pose unlocks when
                // the gem appears (interpretation: the player must be able
                // to walk to (208,320) to pick it up), pickup starts the
                // 100-tick fade, then the next stage. No generic timer/drop.
                if bossEndPhase == 2, !gemDrops.contains(where: { $0.v >= 10 }) {
                    bossEndPhase = 3; bossEndT = 0; victoryLock = true
                    GameLog.log("BOSS1 end gem taken, 100-tick fade")
                } else if bossEndPhase == 3 {
                    bossEndT += 1; setBossFade(CGFloat(bossEndT) / 100)
                    if bossEndT >= 100 { finishBoss() }
                }
            } else if stage == "MAPBOSS4" {
                // v4.229: Megatron death chain 118 -> 119 (home) -> 116
                // (event pose: end dialog + v4.228 SpecialKey at (340,321))
                // -> 120 (counter > 224 spawns ItemEnergy2 at (370,319), no
                // gem). The stage ends once the dialog is done, the key is
                // taken and the energy has spawned. No generic timer.
                if bossEndPhase == 2, !dialogActive, !items.contains(where: { $0.cls == "SpecialKey" }) {
                    finishBoss()
                }
            } else if stage == "MAPOCK" {
                // v4.229: Ock defeat states (spin/fall/pose/fade in stepOck)
                // run first; only then the end dialog, and the ending fires
                // as soon as it finishes. No generic 240-tick timer.
                if !enemies.contains(where: { $0.kind == "Ocking2" && !$0.dead }) {
                    if bossEndPhase == 0 {
                        bossEndPhase = 1; setBossFade(0); startDialog("MAPOCK_END")   // fade lifts for the end dialog
                        GameLog.log("BOSS Ock defeat sequence done, end dialog")
                    } else if !dialogActive { finishBoss() }
                }
            }
        } else if inStage { stageSpawn(); stepSpeakers(); stepItems(); stepArrowSigns(); stepGems(); stepSaws(); stepRocks(); stepStage6Controls(); stepSnowPunches(); stepGates(); stepStage7Exit(); stepGlassRoom(); stepMap003Events(); stepTrash(); stepLeftovers198(); stepWaves283() }   // v4.283 (A/B/G board)   // v4.198: HintVideo/rolling/conveyor visuals   // v4.160: Control2Stage7 exit (MAP007 -> MAPOCK); no-op off MAP007   // v4.149: stepSpeakerDisks before stepItems so a disk released this tick is interactive at once
        else if spawnTimer <= 0 && enemies.filter({ !$0.dead }).count < 4 { spawn(); spawnTimer = 90 }
        if !inStage || Self.bossStages[stage] != nil { stepGems(); stepItems() }   // flat arena / boss rooms: drops only
        refreshPlayer()
        updateDebug()
        // v4.230 (P3): DOS sprite gem/level HUD. Animated gem icon
        // 0x171+((counter>>3)%10), gems/need as digit sprites
        // 0x117+digit with slash 0x223, LV glyphs 0x1BF/0x1C1 + level
        // digit (Sp has no digit sprite: "SP" joins the suffix label).
        hudTick += 1
        let need = Self.gemNeed[level] ?? 0
        if let d = Library.partTexture(set: "ITEM17", index: 0x171 + (hudTick >> 3) % 10) {
            hudGemIcon.texture = d.0; hudGemIcon.size = d.1; hudGemIcon.color = .white
        }
        let gemSig = "\(gems)/\(need)/\(level)"
        if gemSig != hudGemSig {
            hudGemSig = gemSig
            let g3 = [gems / 100 % 10, gems / 10 % 10, gems % 10]
            let n3 = need < 100000 ? [need / 100 % 10, need / 10 % 10, need % 10] : [0, 0, 0]
            let idxs = g3.map { 0x117 + $0 } + [0x223] + n3.map { 0x117 + $0 }
            for (i, n) in hudGemDigits.enumerated() {
                n.isHidden = need >= 100000 && i >= 3   // Lv5/Sp: no need target
                if let d = Library.partTexture(set: "ITEM17", index: idxs[i]) {
                    n.texture = d.0; n.size = d.1; n.color = .white
                }
            }
            let lvIdx = [0x1BF, 0x1C1, 0x117 + (Int(level) ?? 0)]
            for (i, n) in hudLvNodes.enumerated() {
                n.isHidden = i == 2 && Int(level) == nil
                if let d = Library.partTexture(set: "ITEM17", index: lvIdx[i]) {
                    n.texture = d.0; n.size = d.1; n.color = .white
                }
            }
        }
        // Minimal suffix label: timers/flags only (no GEM/LV text row).
        var t = bossClearTimer > 0 ? "STAGE CLEAR" : ""
        if level == "Sp" { t += t.isEmpty ? "SP" : " SP" }
        // v4.226: active timed-item timers (seconds left)
        if powerGloveTimer > 0 { t += " POW\(powerGloveTimer / 60)s" }
        if speedGloveTimer > 0 { t += " SPD\(speedGloveTimer / 60)s" }
        if rollerTimer > 0 { t += " ROL\(rollerTimer / 60)s" }
        if rocketTimer > 0 { t += " RKT\(rocketTimer / 60)s" }
        if jumpShoesTimer > 0 { t += " JMP\(jumpShoesTimer / 60)s" }
        if godTimer > 0 { t += " GOD \(godTimer / 60)s" }
        if freezeTimer > 0 { t += " FREEZE \(freezeTimer / 60)s" }
        if cards > 0 { t += " CARD\(cards)" }
        if specialKey > 0 { t += " KEY\(specialKey)" }
        // v4.244: no DRINK suffix. heatPending also carries the idle
        // cooling tick (-1 every 16 ticks, v4.227), so the old suffix
        // blinked "DRINK1" under the HP bar at stage start with no
        // drink involved (user video). The heat gauge itself shows
        // drink/hot-drink drain; DOS has no such text.
        if t != hudText { hudText = t; hud.text = t }   // v4.201: was assigned every tick
        // v4.230 (P3): displayed HP drains 1/tick toward actual
        // (processEnergyBar file 0x84F50); 108px segments up to 3
        // with colour steps (blue / cyan / green rows).
        if hpDisplay < 0 { hpDisplay = CGFloat(pHP) }
        if hpDisplay > CGFloat(pHP) { hpDisplay = max(CGFloat(pHP), hpDisplay - 1) }
        else if hpDisplay < CGFloat(pHP) { hpDisplay = min(CGFloat(pHP), hpDisplay + 1) }
        // v4.245: fill is a fraction of the active character's max HP,
        // like the inactive gauge (v4.239). The old raw hpDisplay/108
        // drew Lv1 full HP (56) as 56/108 = half a bar at stage start
        // (user screenshot), contradicting loadMaxHP's documented
        // pHP/maxHP scaling. Drain still steps 1 HP/tick in hpDisplay.
        let hpFrac = maxHP > 0 ? max(0, min(1, hpDisplay / CGFloat(maxHP))) : 0
        hpBarFill.xScale = hpFrac
        hpShine.xScale = hpFrac
        hpSeg2.isHidden = true   // v4.245: single fractional bar; DOS 108px segment rows retired
        hpSeg3.isHidden = true
        let heatFrac = max(0, min(1, CGFloat(heat) / 108))
        heatBarFill.xScale = heatFrac; heatShine.xScale = heatFrac
        if lives != hudLivesShown {
            hudLivesShown = lives
            let v = max(0, min(99, lives))
            // DOS orange digit sprites ITEM17 0x121+digit (file 0x84DC0)
            if let d = Library.partTexture(set: "ITEM17", index: 0x121 + v % 10) {
                hudLives1.texture = d.0; hudLives1.size = d.1; hudLives1.color = .white
            }
            if v >= 10, let d = Library.partTexture(set: "ITEM17", index: 0x121 + v / 10) {
                hudLives2.texture = d.0; hudLives2.size = d.1; hudLives2.color = .white; hudLives2.isHidden = false
            } else { hudLives2.isHidden = true }
            hudLives1.position.x = hudLives2.position.x + (v >= 10 ? 8 : 0)
        }
        // v4.237: HUD icon runs in place like the DOS original (user
        // video): the current form's run cycle (CPU frames 124+counter
        // %23, FAN 120+counter%32 — the A_Run frame exprs used for the
        // player sprite), advanced every 2 ticks so the real-time rate
        // matches the DOS 30 Hz cycle at the port's 60 ticks/s. Runs
        // continuously regardless of player movement; form/level/swap
        // are reflected via the set name. frameImage is cached, so the
        // per-frame texture swap is a dictionary hit after warm-up.
        let iconFrame = character == "FAN" ? 120 + (hudTick / 2) % 32
                                           : 124 + (hudTick / 2) % 23
        let iconSig = character + level + ":\(iconFrame)"
        if iconSig != hudIconSig {
            hudIconSig = iconSig
            let set = character + "LV" + (level == "Sp" ? "SP" : level) + "X"
            if let (tex, sz) = Library.frameTexture(set: set, frame: iconFrame)
                ?? Library.frameTexture(set: character + "LV1X", frame: iconFrame) {
                hudIcon.texture = tex; hudIcon.color = .white   // v4.243: cached texture (was a fresh SKTexture upload every 2 ticks)
                let k = min(20 / sz.width, 20 / sz.height)
                hudIcon.size = CGSize(width: sz.width * k, height: sz.height * k)
            }
        }
        // v4.239: inactive partner HUD — static idle icon behind the
        // animated active icon, own HP gauge behind/above the active
        // bar (mod: inactive gauge greyed; here dimmed blue, or orange
        // revive-charge fill while down, 36 charges to revive at 2 HP).
        let otherSig = otherCharacter + otherLevel + (partnerDown ? ":down" : "")
        if otherSig != hudOtherIconSig {
            hudOtherIconSig = otherSig
            let set = otherCharacter + "LV" + (otherLevel == "Sp" ? "SP" : otherLevel) + "X"
            let idleFrame = otherCharacter == "FAN" ? 30 : 62
            if let (tex, sz) = Library.frameTexture(set: set, frame: idleFrame)
                ?? Library.frameTexture(set: otherCharacter + "LV1X", frame: idleFrame) {
                hudOtherIcon.texture = tex   // v4.243: cached texture
                let img = sz
                hudOtherIcon.color = SKColor(white: 0.55, alpha: 1)
                hudOtherIcon.colorBlendFactor = 0.55
                let k = min(20 / img.width, 20 / img.height)
                hudOtherIcon.size = CGSize(width: img.width * k, height: img.height * k)
            }
            hudOtherIcon.alpha = partnerDown ? 0.35 : 0.75
        }
        if partnerDown {
            hudOtherFill.color = SKColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
            hudOtherFill.xScale = CGFloat(reviveCharge) / 36
        } else {
            hudOtherFill.color = SKColor(red: 0.35, green: 0.45, blue: 0.65, alpha: 1)
            hudOtherFill.xScale = otherMaxHP > 0 ? CGFloat(max(0, min(otherHP, otherMaxHP))) / CGFloat(otherMaxHP) : 0
        }
        publishControlState()   // v4.206: overlay counts/swap character, only on change
    }

    /// v4.226: one grounded tick of the Stand/Walk/Run state machine.
    /// Returns the velocity to apply this tick (gates are the caller's).
    /// Double-tap: Walk/Run released into Stand records the direction and
    /// tick; a fresh press edge of the same horizontal direction within
    /// 20 ticks of that Stand enters Run (v4.233: scaled x2 for 60Hz). Analog flicks count as presses
    /// via the quantiseAxis threshold (see moveState comment). Running
    /// into the opposite direction stands for one tick, then walks.
    /// Pure vertical input walks (never runs); releasing the horizontal
    /// axis mid-run drops to Walk.
    private func updateMoveState() -> (CGFloat, CGFloat) {
        let qx = moveQX, qy = moveQY
        let pressX = qx != 0 && qx != prevQX
        if qx == 0, qy == 0 {
            if moveState != .stand {
                if prevQX != 0 { lastReleaseDirX = prevQX; lastReleaseTick = tickNow }
                enterStand()
            }
            idleTick += 1
            return (0, 0)
        }
        idleTick = 0
        switch moveState {
        case .run:
            if qx == 0 {
                moveState = .walk; runT = 0   // vertical only: no pure-vertical run
            } else if pressX, qx != (player.facingLeft ? -1 : 1) {
                enterStand(); lastReleaseDirX = 0   // opposite direction: Stand, then Walk next tick
                return (0, 0)
            }
        case .walk:
            if pressX, prevQX == -qx { walkTick = 0 }   // turn: restart the walk cycle
        case .stand:
            if pressX, qx == lastReleaseDirX, tickNow - lastReleaseTick <= 20 {
                moveState = .run; runT = 0; walkTick = 0; lastReleaseDirX = 0
                GameLog.log("RUN start dir=\(qx) roller=\(rollerTimer > 0) stage=\(stage.isEmpty ? "flat" : stage)", key: "run")
            } else {
                moveState = .walk; walkTick = 0
                if pressX { lastReleaseDirX = 0 }
            }
        }
        if moveState == .run { runT += 1 } else { runT = 0 }
        walkTick += 1
        walkUp = qx == 0 && qy > 0
        if qx != 0 { player.facingLeft = qx < 0 }
        return groundVelocity()
    }

    /// v4.226: airborne velocity. Run jump: fixed direction, exe vx table,
    /// no y motion. Normal jump (A_Jump file 0x8EEF0): steer vx 2.0 /
    /// vy 0.898, no steering for the first 2 ticks. Fall: walk speed.
    private func airVelocity() -> (CGFloat, CGFloat) {
        if jumpKind != 0 { return (jumpDirX * jumpVX(), 0) }
        if fallT >= 0 {
            if moveQX != 0 { player.facingLeft = moveQX < 0 }
            // v4.279: decaying run-jump momentum first, then DOS
            // walk-speed steering (A_Fall).
            let vx = abs(fallSlideVX) > 1 ? fallSlideVX : CGFloat(moveQX) * 1.0
            return (vx, CGFloat(moveQY) * walkVY)
        }
        if jumpT <= 2 { return (0, 0) }   // jumpT was already incremented: ticks 1-2 unsteered
        if moveQX != 0 { player.facingLeft = moveQX < 0 }
        return (CGFloat(moveQX) * 2.0, CGFloat(moveQY) * 0.898)
    }

    /// v4.226: run-jump landing End (A_LongRunJumpEnd file 0x90880 /
    /// A_ShortRunJumpEnd): 16 ticks, input ignored, 1 px/tick slide in the
    /// jump direction for the first 4 ticks. Frames CPU 306+counter /
    /// FAN 311+counter (refreshPlayer).
    private func stepLandingEnd() {
        if landingEndT > 12 {
            let nx = max(10, min(worldW - 10, px + landingSlideDir))
            if heights, inStage, let f = floorMap {
                let h = floorH(nx, py)
                if f.isReal(h), zAbs + 6 >= CGFloat(h) { px = nx }
            } else if !inStage || playerGroundGate(nx, py, axisX: true) { px = nx }
        }
        landingEndT -= 1
        idleTick = 0; walkTick = 0
        if landingEndT == 0 { enterStand() }
    }
    private func startLandingEnd() {
        landingEndT = 16; landingSlideDir = jumpDirX; enterStand(); lastReleaseDirX = 0; jumpKind = 0   // v4.279
        heatPending += 2   // v4.227: run-jump landing heat
        airAttackMove = -1
    }

    private func stepPlayer() {
        tickNow += 1   // v4.199: button-combo clock for thunder
        // v4.233: fire buffered inputs the first tick they can act.
        if Date() < bufferedJumpUntil, jumpT < 0, fallT < 0, landingEndT == 0, !locked, !dialogActive, case .idle = pstate {
            bufferedJumpUntil = .distantPast; jumpPressed(buffered: true)
        } else if Date() < bufferedAttackUntil, landingEndT == 0, !locked, !dialogActive, case .idle = pstate {
            bufferedAttackUntil = .distantPast; attackPressed(buffered: true)
        }
        sampleMoveInput()   // v4.226: quantised 8-way input + press edges
        defer { prevQX = moveQX; prevQY = moveQY }
        if invuln > 0 { invuln -= 1 }
        if godTimer > 0 { godTimer -= 1 }
        if freezeTimer > 0 { freezeTimer -= 1 }
        if powerGloveTimer > 0 { powerGloveTimer -= 1 }   // v4.226 timed items
        if speedGloveTimer > 0 { speedGloveTimer -= 1 }
        if rollerTimer > 0 { rollerTimer -= 1 }
        if rocketTimer > 0 { rocketTimer -= 1 }
        if jumpShoesTimer > 0 { jumpShoesTimer -= 1 }
        // processHeatGauge: one unit per tick from the pending delta into the gauge, clamped 0..108
        if heatPending > 0 { heat = min(108, heat + 1); heatPending -= 1 } else if heatPending < 0 { heat -= 1; heatPending += 1; if heat < 0 { heat = 0; heatPending = 0 } }
        if pitDeadT >= 0 { stepDeadFall(); return }   // v4.232: A_DeadFall wait, input ignored
        if pitLiftT >= 0 { stepPitLift(); return }   // v4.275: A_Lift rescue rise, input ignored
        // v4.236: invariant — grounded with no support over a pit always
        // falls, whatever state carried the player there (conveyor,
        // knockback, slip, attack lunge, item/thunder timers). Scripted
        // movement (locked/dialog/bossWalk auto-walk) is exempt; its
        // targets are authored on floor.
        if fallT < 0, jumpT < 0, !locked, !dialogActive, !bossWalk, playerOverPit() {
            if case .dead = pstate {} else { pstate = .idle; startPitFall(); return }
        }
        switch pstate {
        case .tired(let dur, let t):                              // A_Tired: 22-frame loop for 0x13a ticks, then back to stand
            pstate = t >= dur ? .idle : .tired(dur, t + 1)
        case .dead:
            // v4.225: DOS advances on its own after the death animation;
            // the port waited for ATTACK forever. Auto-advance after 105
            // ticks (3.5 s at 30 Hz; the port death pose is a single frame,
            // so this is the wait, not an animation length). ATTACK still
            // skips via attackPressed -> advanceDeath.
            deadT += 1
            if deadT >= 105 { GameLog.log("DEAD auto-advance deadT=\(deadT) lives=\(lives)"); advanceDeath() }
            return
        case .shock(let t, let dir):
            // v4.265: A_SparkShock (states 0x0f/0x10) — Act table 35 frames
            // (CPU 695..729 / FAN 694..728), Mov knockback from tick 17,
            // MovZ hop. Knockback runs away from the spark side.
            let mov: [CGFloat] = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,-5,-4,-4,-4,-2,-3,-6,-4,-3,-10,-4,-3,-8,-7,-7,-4,-1,-1]
            let movZ: [CGFloat] = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,7,4,5,4,1,2,1,-2,-2,-4,-5,-3,-7,-3,-2,-2,-1]
            if t < mov.count, mov[t] != 0 {
                let nx = px + dir * -mov[t]
                if !inStage || playerGroundGate(nx, py, axisX: true, allowPitEntry: !onHQPedestal(px, py)) { px = nx }
            }
            pz = max(0, pz + (t < movZ.count ? movZ[t] : 0))
            if t + 1 >= 35 { pz = 0; pstate = .idle; enterStand() } else { pstate = .shock(t + 1, dir) }
            if fallT >= 0 { stepPitFall() }
            else if jumpT < 0, !locked, !dialogActive, playerOverPit() { pz = 0; pstate = .idle; startPitFall() }
        case .hurt(let t):
            // v4.227 frame-record knockback slide always (hurtVX set in
            // hurtPlayer); duration by tier (light 10, medium 20,
            // knockdown+StandUp 74), invulnerability = hurt duration.
            // v4.234: a hit during a pit fall must not slide the player back
            // over static floor below the z tolerance (stepPitFall wall).
            // v4.236: the slide may enter a pit (gate allowPitEntry) and
            // then the fall takes over; a fall already running keeps
            // stepping instead of freezing for the hurt duration.
            if hurtVX != 0 { let nx = px + hurtVX; if !inStage || (playerGroundGate(nx, py, axisX: true, allowPitEntry: !onHQPedestal(px, py)) && !(fallT >= 0 && pz < -6 && supportCount(nx, py, half: 8) > 0 && !overrideSupport(nx, py))) { px = nx }; hurtVX *= 0.85; if abs(hurtVX) < 0.1 { hurtVX = 0 } }
            pstate = t + 1 >= hurtDur ? .idle : .hurt(t + 1)
            if case .idle = pstate { enterStand() }
            if fallT >= 0 { stepPitFall() }
            else if jumpT < 0, !locked, !dialogActive, playerOverPit() { pstate = .idle; startPitFall() }
        case .powering(let charge):
            // v4.227 Powering: charge caps at 256; heat +1 per 16 ticks
            // past charge 119. Release is handled in attackReleased.
            let c = min(256, charge + 1)
            if c > 119, c % 16 == 0 { heatPending += 1 }
            pstate = .powering(c)
        case .catchHold(let eid, let t):
            // v4.227 Catch: enemy pinned in front; direction input throws
            // front/back, ATTACK (attackPressed) throws middle, timeout
            // releases. Direction is read from the quantised stick/dpad.
            if let i = enemies.firstIndex(where: { $0.id == eid && !$0.dead }) {
                let dir: CGFloat = player.facingLeft ? -1 : 1
                enemies[i].x = px + dir * 18; enemies[i].y = py; enemies[i].stun = max(enemies[i].stun, 2)
                if moveQX != 0 {
                    startCatchThrow(moveQX == Int(dir) ? 11 : 12)
                } else if t >= 90 {
                    catchEnemyId = -1; pstate = .idle; enterStand()
                } else { pstate = .catchHold(eid, t + 1) }
            } else { catchEnemyId = -1; pstate = .idle; enterStand() }
        case .thunder(let t):   // v4.199
            stepThunder(t)
        case .slip(let t):   // v4.199: A_Slip, ~159 ticks, decaying slide, landing quake
            if t == 11 { startQuake(1) }
            let dir: CGFloat = player.facingLeft ? -1 : 1
            let vx = max(0, 3 - CGFloat(t) / 40)
            let nx = px + dir * vx
            if !inStage || (playerGroundGate(nx, py, axisX: true, allowPitEntry: !onHQPedestal(px, py)) && !(fallT >= 0 && pz < -6 && supportCount(nx, py, half: 8) > 0 && !overrideSupport(nx, py))) { px = nx }   // v4.234: same pit-fall wall as hurt slide; v4.236: slide may enter a pit
            pstate = t >= 158 ? .idle : .slip(t + 1)
            // v4.236: slipping into/over a pit falls (a running fall keeps
            // stepping instead of freezing for the 159-tick slip).
            if fallT >= 0 { stepPitFall() }
            else if jumpT < 0, !locked, !dialogActive, playerOverPit() { pstate = .idle; startPitFall() }
        case .item(let k, let t):
            guard let a = Self.useAnim[character]?[k] else { pstate = .idle; break }
            // v4.226: SpeedGlove shortcut — the rocket punch animation
            // advances 2 ticks per logic tick while its timer runs.
            let adv = k == 2 && speedGloveTimer > 0 ? 2 : 1
            if t < a.release, t + adv >= a.release, k == 2 {            // A_RocketPunch phase 30: spawn the flying fist (ctor 0x52780) 25 px in front; v4.226: no count consumed inside the activation window
                let dir: CGFloat = player.facingLeft ? -1 : 1
                let node = ActorNode(set: "ITEM17"); node.show(219); node.facingLeft = dir < 0
                node.position = CGPoint(x: px + dir * 25, y: py); node.zPosition = 2000 - py; addChild(node)
                rocketFlying.append(Rocket(node: node, x: px + dir * 25, y: py, dir: dir))
            } else if t < a.release, t + adv >= a.release {
                let dir: CGFloat = player.facingLeft ? -1 : 1
                let node = ActorNode(set: "ITEM17"); node.show(k == 0 ? 224 : 193)
                let x = px + dir * 20, y = py
                // v4.227 bomb z-throw: release z CPU +20 / FAN +16, upward
                // z-velocity 4 (interpretation; bounce halves it).
                let z: CGFloat = k == 0 ? (character == "FAN" ? 16 : 20) : 0
                node.position = CGPoint(x: x, y: y + z); node.zPosition = 2000 - y; addChild(node)
                planted.append(Planted(node: node, x: x, y: y, t: 0, kind: k, dir: dir, z: z, vz: k == 0 ? 4 : 0))
                if k == 0 { bombs = max(0, bombs - 1) } else { mines = max(0, mines - 1) }
                // v4.227: using the last bomb/mine skips the recovery.
                if (k == 0 && bombs == 0) || (k == 1 && mines == 0) { pstate = .idle; enterStand(); break }
            }
            pstate = t + adv > a.end ? .idle : .item(k, t + adv)
        case .attack(let m, let t):
            // v4.227: hitstop freezes the attack counter; SpeedGlove
            // advances it 2/tick (both sub-ticks scan, v4.226).
            if hitstopT > 0 { hitstopT -= 1; break }
            let adv = speedGloveTimer > 0 ? 2 : 1
            var curM = m, curT = t, finished = false
            for _ in 0..<adv {
                let spec = moveSpec(curM)
                if curM >= 11, curT < 10, let ci = enemies.firstIndex(where: { $0.id == catchEnemyId && !$0.dead }) {
                    enemies[ci].x = px + (player.facingLeft ? -18 : 18); enemies[ci].y = py
                }
                player.show(attackFrame(curM, curT))   // hit point of this tick's frame
                for (si, scan) in spec.scans.enumerated() where curT >= scan.lo && curT <= scan.hi {
                    applyPlayerHits(move: curM, scanIdx: si)
                }
                // Attack movement: frame-record velocity where DOS does it
                // (CPU A3/A4/Final/LastFinal, FAN A2, PowerAttack; e[2]
                // clamped against empty-frame garbage), run velocity for
                // RunAttack.
                var vx: CGFloat = 0
                if spec.velFromFrame {
                    vx = CGFloat(max(-10, min(10, player.frameVelX(attackFrame(curM, curT))))) * (player.facingLeft ? -1 : 1)
                } else if curM == 8 {
                    vx = (player.facingLeft ? -1 : 1) * (rollerTimer > 0 ? 4 : (character == "FAN" ? 2.5 : 3))
                }
                if vx != 0 {
                    let nx = max(10, min(worldW - 10, px + vx))
                    if !inStage || playerGroundGate(nx, py, axisX: true) { px = nx }
                }
                if curT + 1 >= effectiveDur(curM) {
                    if queuedNext, let next = nextComboStage(curM) {
                        // FAN A2 chain: catch throw if an enemy is in grab
                        // range, else Attack3.
                        if character == "FAN", curM == 1, let ci = catchCandidate(maxDist: 30) {
                            startCatch(ci); finished = true; break
                        }
                        startAttack(next); curM = next; curT = 0
                    } else { finishAttack(curM); finished = true; break }
                } else { curT += 1 }
            }
            if !finished { pstate = .attack(curM, curT) }
        case .idle:
            // v4.227 cooling only in stand/walk (not run/tired/air/landing).
            if jumpT < 0, fallT < 0, landingEndT == 0, moveState != .run {
                heatCool += 1; if heatCool % 16 == 0 { heatPending -= 1 }
            }
            if heights, inStage, floorMap != nil { stepPlayerHeights(); stepAirAttack(); maybeCatch(); break }
            if landingEndT > 0 { stepLandingEnd(); break }   // v4.226: run-jump End, input ignored
            if fallT >= 0 { stepPitFall(); break }            // v4.232: A_Fall over a pit
            if jumpT < 0, !locked, !dialogActive, playerOverPit() { startPitFall(); break }   // v4.232: knocked/slid/conveyed past the edge
            if jumpT >= 0 {                                   // airborne: z follows the exe table; pit cells (floor value 1) may be crossed
                pz += jumpDz(); jumpPeakZ = max(jumpPeakZ, pz)   // v4.273
                jumpT += 1
                if jumpT >= jumpLen {
                    jumpT = -1; pz = 0; airAttackMove = -1
                    if inStage, !playerLandingOK() {
                        if playerOverPit() { startPitFall() }   // v4.232: short jump falls into the chasm
                        else { px = lastGood.x; py = lastGood.y }
                    }
                    else if jumpKind != 0 { snapFootClearAfterLanding(); startLandingEnd() }   // v4.250: edge landing pulls feet onto floor
                    else { snapFootClearAfterLanding(); enterStand() }   // v4.250
                    break
                }
                let (vx, vy) = airVelocity()   // v4.226: run-jump fixed / normal-jump steer
                let nx = max(10, min(worldW - 10, px + vx)), ny = py + vy
                if inStage {
                    // v4.278: descending jump from the terrace may cross
                    // the front face toward the lower black floor.
                    let cross = frontFaceFloor(px, py, dx: vx == 0 ? 0 : (vx > 0 ? 1 : -1),
                                               dy: vy == 0 ? 0 : (vy > 0 ? 1 : -1), fromH: jumpFromH) != nil
                    if (airOK(nx, py) || cross), !terraceWallBlocks(nx, py) { px = nx }   // v4.273: no climbing the terrace front wall mid-jump
                    if (airOK(px, ny) || cross), !terraceWallBlocks(px, ny) { py = ny }
                } else {
                    px = nx
                    py = max(floorMin, min(floorMax, ny))
                }
                stepAirAttack()
            } else {
                let (vx, vy) = updateMoveState()   // v4.226: Stand/Walk/Run (+fast) speeds, 8-way
                // v4.250: remember foot-clear ground; releasing the stick
                // while crossing the edge line (feet over the pit but DOS
                // support remains) steps back to it instead of standing
                // protruding over the void.
                if inStage, stage != "MAP003EV", stage != "MAPSPCL", !locked, !dialogActive {
                    if footClear(px, py, halfX: Self.playerFootHalfX) { lastFootClear = CGPoint(x: px, y: py) }
                    else if vx == 0 && vy == 0 && supportCount(px, py, half: 8) > 0
                                && hypot(px - lastFootClear.x, py - lastFootClear.y) <= 24 {
                        px = lastFootClear.x; py = lastFootClear.y
                    }
                }
                if vx != 0 || vy != 0 {
                    let nx = max(10, min(worldW - 10, px + vx)), ny = py + vy
                    if inStage {
                        if playerGroundGate(nx, py, axisX: true, allowPitEntry: true) { px = nx }   // v4.236: walk/run off a cliff edge
                        if playerGroundGate(px, ny, axisX: false, allowPitEntry: true) { py = ny }
                        // v4.236: losing all support over a pit starts the
                        // fall this same tick (DOS canFall), so the gap
                        // cannot be walked across one step per tick.
                        if !locked, !dialogActive, playerOverPit() { startPitFall(); break }
                    } else {
                        px = nx
                        py = max(floorMin, min(floorMax, ny))
                    }
                }
                maybeCatch()
            }
        }
    }

    /// v4.227 airborne attack counter (jump physics run under .idle):
    /// scans on active ticks, hitstop freezes the counter, JumpMoveAttack
    /// ends after its duration; jump/run-jump attacks end on landing.
    private func stepAirAttack() {
        guard airAttackMove >= 0, jumpT >= 0 || fallT >= 0 else { return }
        if hitstopT > 0 { hitstopT -= 1; return }
        let adv = speedGloveTimer > 0 ? 2 : 1
        for _ in 0..<adv {
            let spec = moveSpec(airAttackMove)
            player.show(attackFrame(airAttackMove, min(airAttackT, 20)))
            for (si, scan) in spec.scans.enumerated() where airAttackT >= scan.lo && airAttackT <= scan.hi {
                applyPlayerHits(move: airAttackMove, scanIdx: si)
            }
            airAttackT += 1
            if airAttackT >= spec.dur { airAttackMove = -1; break }
        }
    }

    /// v4.227 Catch entry: walking into a catchable enemy grabs it.
    /// Only while actually moving toward it on the ground (stand/walk/run
    /// input), never during landing End / air / cutscene lock.
    private func maybeCatch() {
        guard case .idle = pstate, jumpT < 0, fallT < 0, landingEndT == 0, !locked, moveQX != 0 else { return }
        if let i = catchCandidate(maxDist: 20) { startCatch(i) }
    }


    /// Elevator (process 0x59F20): height h bounces lo<->hi by 1 every `period` ticks while on screen; a player standing on it (z == h, box x..x+56, y..y+24 at x, x-8, x+8) rides along.
    /// Drawing (exe show 0x5A3F0): PSP sprite `frame` from the stage BACK `set`, top at DOS (x, base-h) where base = spawn z + hi;
    /// only the top h-lo+extra rows are drawn (putSizeChangeSprite), so the column grows upward from a fixed bottom.
    /// (For elevators the spawn z ~= map y, so base-h ~= y+hi-h — the same map-row anchor the sunk block uses; see layoutSunk.)
    /// Elevator3 (MAP007 424,968) is the exception: NFS frame 57 of BACKST7, drawn with `actor`, not the PSP sprite 57 (a 28x15 wedge).
    private struct Elev { var x: Int, y: Int, lo: Int, hi: Int, period: Int, h: Int, dir: Int, t: Int, frame: Int, base: Int, set: String, extra: Int, node: SKSpriteNode?, actor: ActorNode?, active: Bool, lastRows: Int = -1 }   // v4.201: lastRows = rows last applied to node (texture/size skip)
    private var elevs: [Elev] = []
    /// Stage BACK set holding the SunkBlock/Elevator sprites (slots 14 in the exe; BACKST4/6 were already in the packs, v4.127 adds 1/2/3/7).
    private static func backSetFor(_ stage: String) -> String {
        switch stage { case "MAP007": return "BACKST7"; case "MAP001": return "BACKST1"; case "MAP002": return "BACKST2"; case "MAP003": return "BACKST3"; default: return "BACKST4" }
    }
    /// Creates the SunkBlock/Elevator sprite nodes for the current stage (called from buildStage once mapH is known).
    private func buildElevSunkNodes() {
        for i in sunks.indices {
            guard let (tex, size) = Library.partTexture(set: sunks[i].set, index: sunks[i].frame) else {
                GameLog.log("SUNK missing sprite set=\(sunks[i].set) frame=\(sunks[i].frame) stage=\(stage) pos=(\(sunks[i].x),\(sunks[i].y))", key: "sunk:\(stage):\(sunks[i].frame)")
                continue
            }
            let n = SKSpriteNode(texture: tex, size: size); n.anchorPoint = CGPoint(x: 0, y: 1); n.zPosition = 2000 - CGFloat(sunks[i].y); addChild(n); sunks[i].node = n
        }
        for i in elevs.indices {
            if elevs[i].frame == 57, stage == "MAP007", elevs[i].x == 424 {   // Elevator3: NFS frame, not PSP sprite 57
                let a = ActorNode(set: "BACKST7"); a.show(57)
                if a.frameIndex != 57 { GameLog.log("ELEV frame57 missing stage=MAP007 pos=(424,968)") }
                a.zPosition = 2000 - CGFloat(elevs[i].y); addChild(a); elevs[i].actor = a; continue
            }
            guard let (tex, size) = Library.partTexture(set: elevs[i].set, index: elevs[i].frame) else {
                GameLog.log("ELEV missing sprite set=\(elevs[i].set) frame=\(elevs[i].frame) stage=\(stage) pos=(\(elevs[i].x),\(elevs[i].y))", key: "elev:\(stage):\(elevs[i].frame)")
                continue
            }
            let n = SKSpriteNode(texture: tex, size: size); n.anchorPoint = CGPoint(x: 0, y: 1); n.zPosition = 2000 - CGFloat(elevs[i].y); addChild(n); elevs[i].node = n
        }
        layoutSunk(); layoutElevators()
    }
    private func layoutSunk() {
        // Port anchor: the exe draws the sprite top-left at DOS *screen* row (base-h), base = spawn z + hi, where the DOS
        // screen row of the platform top is (map y - h + 302) — so base-h is a screen row, not a map row. In the port's flat
        // map rows the slab top is y + (hi-h): at full height it sits on the box top (y) where the player stands, and it
        // sinks (hi-h) px as h drops. Using base-h literally as a map row puts the slab (hi-302) px above the box (94..426 px:
        // MAP004 (552,2048) would float at row 1745, in empty black background, while the ledge and the player are at 2048)
        // — verified against Stages/MAP004.png / MAP007.png. (The elevator's base-h is fine as-is: its spawn z ~= map y,
        // so base-h ~= y+hi-h, the same anchor.) `base` is kept in the struct as DOS evidence only.
        for s in sunks { s.node?.position = CGPoint(x: CGFloat(s.x), y: sceneY(CGFloat(s.y + s.hi - s.h))) }
    }
    /// Elevator sprite: top h-lo+extra rows only, bottom fixed at base-lo+extra; the node is anchored top-left at (x, sceneY(base-h)).
    private func layoutElevators() {
        for i in elevs.indices {
            let e = elevs[i]
            let top = CGFloat(e.base - e.h)
            if let a = e.actor { a.position = CGPoint(x: CGFloat(e.x), y: sceneY(top)); continue }
            guard let n = e.node else { continue }
            let rows = max(1, e.h - e.lo + e.extra)
            // v4.201: texture/size only change with rows (h moves at most 1 per period
            // ticks); was a string-key cache lookup + assignment every tick per elevator.
            // lastRows is only set on success, so a missing texture still retries.
            if rows != e.lastRows, let (tex, size) = Self.croppedElevatorTexture(set: e.set, frame: e.frame, rows: rows) {
                n.texture = tex; n.size = size; elevs[i].lastRows = rows
            }
            n.position = CGPoint(x: CGFloat(e.x), y: sceneY(top))
        }
    }
    private static var elevCropCache: [String: (SKTexture, CGSize)] = [:]
    /// Top `rows` rows of a PSP sprite, via a unit-rect crop (the rect origin is the texture's bottom-left, so it starts at 1-rows/height).
    private static func croppedElevatorTexture(set: String, frame: Int, rows: Int) -> (SKTexture, CGSize)? {
        let key = "\(set)/\(frame)/\(rows)"
        if let c = elevCropCache[key] { return c }
        guard let (tex, size) = Library.partTexture(set: set, index: frame) else { return nil }
        let h = max(1, Int(size.height)), r = min(rows, h)
        let cropped = SKTexture(rect: CGRect(x: 0, y: 1 - CGFloat(r) / CGFloat(h), width: 1, height: CGFloat(r) / CGFloat(h)), in: tex)
        cropped.filteringMode = .nearest
        let out = (cropped, CGSize(width: size.width, height: CGFloat(r)))
        elevCropCache[key] = out
        return out
    }
    private func stepElevators() {
        guard let f = floorMap, !elevs.isEmpty else { return }
        let camL = cam.position.x - size.width / 2
        for i in elevs.indices {
            elevs[i].t += 1
            guard elevs[i].active else { continue }   // v4.143: a quest elevator stays put until its KeyDisk is picked
            guard elevs[i].t % elevs[i].period == 0 else { continue }
            let e = elevs[i]
            guard CGFloat(e.x) >= camL - 80, CGFloat(e.x) <= camL + size.width + 80 else { continue }   // v4.214: was camL+340 (DOS view + margin); visible platforms must step
            if heights, jumpT < 0, fallT < 0, Int(zAbs) == e.h {
                let my = Int(mapH - py)
                if my >= e.y, my < e.y + 24, [Int(px), Int(px) - 8, Int(px) + 8].contains(where: { $0 >= e.x && $0 < e.x + 56 }) { zAbs += CGFloat(e.dir) }
            }
            // v4.180: Elevator::process (file 0x80520) also carries every enemy whose z
            // equals the platform height with its centre inside IsIn (file 0x80800):
            // +0x2d and +0x31 both move by the platform step.
            for j in enemies.indices where enemies[j].lift == 0 && Int(enemies[j].eZ) == e.h {
                let my = Int(mapH - enemies[j].y)
                if my >= e.y, my < e.y + 24, Int(enemies[j].x) >= e.x, Int(enemies[j].x) < e.x + 56 {
                    enemies[j].eZ += CGFloat(e.dir); enemies[j].groundZ += CGFloat(e.dir)
                }
            }
            elevs[i].h += e.dir
            if elevs[i].h == e.hi || elevs[i].h == e.lo { elevs[i].dir = -e.dir }
        }
        applyOverrides()
        layoutElevators()
    }
    private func applyOverrides() {
        // v4.201: single reserved array, same entries in the same order (overrides
        // match in order in FloorMap.z). Was a chain of map/+ concatenations, each
        // copying the accumulated array, rebuilt every tick on elevator/sunk stages.
        var out: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
        out.reserveCapacity(elevs.count + sunks.count + hqFloorOverrides.count + snowFloorOverrides.count + 8)
        for e in elevs { out.append((x0: e.x, y0: e.y, x1: e.x + 56, y1: e.y + 24, h: e.h, mask: false)) }
        for s in sunks { out.append((x0: s.x, y0: s.y, x1: s.x + 56, y1: s.y + 24, h: s.h, mask: true)) }
        out.append(contentsOf: hqFloorOverrides)   // v4.153: ControlEvent1_2 changeBlockZHeight writes (sealed entrance + raised row)
        out.append(contentsOf: snowFloorOverrides)   // v4.161: SnowBomb1/2 changeBlockZHeight walls / opened path
        if stage == "MAP007" && bridgeKeysShown > 0 { out.append((x0: 1488, y0: 1088, x1: 1584, y1: 1144, h: 332, mask: false)) }   // v4.178: Speaker_OPEN state 9 changeBlockZHeight (file 0x1375B0)
        out.append(contentsOf: glassOverrides())   // v4.186: CtrRoom_St3 changeGlassFloor (file 0xF5650) 32x24 blocks at height 600
        if stage == "MAP002" && !arenaDone && arenaPhase == 0 {   // v4.190: ControlStage2Event3 ctor seals the SW diagonal (changeBlockZHeight 999, file 0xBB720); trigger unseals to the baked 803
            for c in Self.arenaSealCells { out.append((x0: c.0, y0: c.1, x1: c.0 + 8, y1: c.1 + 8, h: 999, mask: false)) }
        }
        if stage == "MAP004" && statueNode != nil { out.append((x0: 744, y0: 872, x1: 792, y1: 888, h: 999, mask: false)) }   // v4.191: Statue ctor blocked cells (6 wide from x-24, rows y/8..y/8+1, ground+62 high-bit; 999 = unwalkable here), restored after the explosion
        if stage == "MAP004" && statue10Node != nil { out.append((x0: 744, y0: 2264, x1: 792, y1: 2280, h: 999, mask: false)) }   // v4.200: Control10 Statue blocked cells, same ctor rule at (768,2264)
        out.append(contentsOf: map002Overrides())   // v4.194: Event4 platform/middle strip + Event5 bridge band heights
        floorMap?.overrides = out
    }
    /// SunkBlock (process 0xC5A70): height h sinks 1/tick down to lo while the player stands on it (z == h, x / x±8 inside the box), else rises 1/tick up to hi; the player sinks with it.
    /// Drawing (exe show 0xC5CD0): PSP sprite `frame` from the stage BACK `set`. The exe draws it top-left at DOS screen row (base-h),
    /// base = spawn z + hi, but that is a DOS *screen* row (screen_y = map_y - h + 302), not a map row, so the port draws the slab top at
    /// map row y + (hi-h) instead (full height: on the box top where the player stands; sinking: (hi-h) px lower). `base` is kept as
    /// DOS evidence only. Note the port's player does not sink visually with the block (pz stays 0, as with elevators); only the slab moves.
    private struct Sunk { var x: Int, y: Int, lo: Int, hi: Int, h: Int, frame: Int, base: Int, set: String, node: SKSpriteNode? }
    private var sunks: [Sunk] = []
    private func stepSunk() {
        guard !sunks.isEmpty else { return }
        let camL = cam.position.x - size.width / 2
        for i in sunks.indices {
            let e = sunks[i]
            guard CGFloat(e.x) >= camL - 80, CGFloat(e.x) <= camL + size.width + 80 else { continue }   // v4.214: was camL+400
            var on = false
            if heights, jumpT < 0, fallT < 0, Int(zAbs) == e.h {
                let my = Int(mapH - py)
                on = my >= e.y && my < e.y + 24 && [Int(px), Int(px) - 8, Int(px) + 8].contains(where: { $0 >= e.x && $0 < e.x + 56 })
            }
            // v4.180: SunkBlock::process (file 0xEC070) lowers/raises standing enemies'
            // +0x2d/+0x31 with the slab. The port still only lets the player trigger the
            // sink (behaviour-neutral); enemy z follows whichever way the slab moves.
            // v4.201: rider test inlined (was an indices.filter allocation per sunk
            // block per tick); e.h is the pre-move height in both passes, as before.
            func isRider(_ j: Int) -> Bool {
                let my = Int(mapH - enemies[j].y)
                return enemies[j].lift == 0 && Int(enemies[j].eZ) == e.h && my >= e.y && my < e.y + 24 && Int(enemies[j].x) >= e.x && Int(enemies[j].x) < e.x + 56
            }
            if on { if e.h > e.lo { sunks[i].h -= 1; zAbs -= 1; for j in enemies.indices where isRider(j) { enemies[j].eZ -= 1; enemies[j].groundZ -= 1 } } }
            else if e.h < e.hi { sunks[i].h += 1; for j in enemies.indices where isRider(j) { enemies[j].eZ += 1; enemies[j].groundZ += 1 } }
        }
        applyOverrides()
        layoutSunk()
    }
    private func floorH(_ x: CGFloat, _ y: CGFloat) -> Int { floorMap?.z(Int(x), Int(mapH - y)) ?? 0 }
    /// Height-model step (idle state only): z from the exe tables, moves need z+6 >= floor, edges make the player fall (-1,-2,-3.. per tick).
    private func stepPlayerHeights() {
        guard let f = floorMap else { return }
        if landingEndT > 0 {   // v4.226: run-jump End (input ignored, slide)
            stepLandingEnd()
            let h = floorH(px, py)
            if f.isReal(h) { zAbs = CGFloat(h) }
            pz = 0
            return
        }
        let h0 = floorH(px, py)
        var dz: CGFloat = 0
        if jumpT >= 0 { dz = jumpDz(); jumpT += 1; if jumpT >= jumpLen { jumpT = -1; fallT = 0 } }
        else if fallT >= 0 { dz = -CGFloat(min(fallT + 1, 32)); fallT += 1 }
        else if f.isReal(h0), zAbs > CGFloat(h0) { fallT = 0; if jumpKind == 0 { enterStand(); lastReleaseDirX = 0 } }            // walked off an edge
        zAbs += dz
        let air = jumpT >= 0 || fallT >= 0
        // v4.226: same velocities as flat mode — Stand/Walk/Run (+fast)
        // grounded, run-jump fixed / normal-jump steer / fall walk-speed.
        let (vx, vy) = air ? airVelocity() : updateMoveState()
        if vx != 0 || vy != 0 {
            let nx = max(10, min(worldW - 10, px + vx)), ny = py + vy
            func go(_ x: CGFloat, _ y: CGFloat) -> Bool {
                if !rocks.isEmpty && rockBlocks(x, y) { return false }
                let h = floorH(x, y)
                if f.isReal(h) { return zAbs + 6 >= CGFloat(h) }
                return h == 1 && x >= 0 && x < CGFloat(f.w * 8)      // pit: passable (exe: floor 1 <= z), the actor then falls
            }
            if go(nx, py) { px = nx }
            if go(px, ny) { py = ny }
        }
        let h = floorH(px, py)
        let descending = fallT >= 0 || jumpT >= jumpDescendFrom
        if air {
            if f.isReal(h) {
                if descending, zAbs <= CGFloat(h) {
                    zAbs = CGFloat(h); jumpT = -1; fallT = -1
                    airAttackMove = -1; if jumpKind != 0 { startLandingEnd(); jumpKind = 0 } else { enterStand() }   // v4.227 air attack ends on landing
                }
            } else if fallT > 40 {                                         // fell far below the map: A_Fall -> state 0x3d A_DeadFall (v4.232: level-% HP damage, respawn or death; see startDeadFall)
                jumpT = -1; startDeadFall()
            }
        } else if h == 1 { fallT = 0; enterStand(); lastReleaseDirX = 0 }                                       // walked into a pit: start falling
        else if f.isReal(h) { if zAbs < CGFloat(h) { zAbs = CGFloat(h) }; lastGood = CGPoint(x: px, y: py); lastGoodZ = zAbs }   // stepped up (<= 6); remember the last solid spot
        pz = f.isReal(h) ? max(0, zAbs - CGFloat(h)) : zAbs - lastGoodZ
    }

    private func box(_ kind: String) -> (hw: CGFloat, h: CGFloat, depth: CGFloat) {
        let b = bodies[kind] ?? bodies["Stander1"]
        return (CGFloat(b?.halfW ?? 12), CGFloat(b?.h ?? 38), CGFloat(b?.depth ?? 8))
    }

    /// v4.163: Boss1 hittability follows exe +0x35 bit 0: set in idle/walk/turn/stomp/attack #1
    /// (+0x35 = 0x11/0x13) and in the light/medium reactions entered from those, clear in state
    /// 0x13 (#2/#5, +0x35 = 0x10), state 0x36 (#3, +0x35 = 0x14) and the slam fall.
    private func boss1Unhittable(_ e: Enemy) -> Bool {
        e.kind == "Boss1" && (e.bs == 11 || e.bs == 12 || e.bs == 14 || e.bState == 0x12 || e.bState == 0x0c || e.bState == 0x14 || e.bState == 0x51)   // v4.229: death state 0x51 unhittable   // v4.167: state 0x14 also refuses damage in setAttacked (file 0xA97AE)
    }

    /// v4.171: MotorBoss hittability follows exe +0x35: 4 (unhittable) in the death/end
    /// states 25/26/27/28/29/81/100/101, 0 in the strong reaction 52/53, 1 elsewhere.
    private func motorBossUnhittable(_ e: Enemy) -> Bool {
        e.kind == "MotorBoss" && [25, 26, 27, 28, 29, 52, 53, 73, 81, 100, 101].contains(e.bState)
    }

    /// v4.171: MotorBoss::setAttacked (file 0xE7BF0) + process tail (file 0xE7362).
    /// HP drops by the full damage (Combat.hit already did that). Damage < 6: sound 4,
    /// hold 4; grounded -> state 18 (facing flips when attacker and boss face the same
    /// way), airborne -> 51 (same facing) / 50. Damage >= 6: sound 6, hold 12, state
    /// 53 (same facing, flips first) / 52. The tail then overrides: HP <= 0 -> death
    /// state 53/52 by the same facing test; otherwise, once six strong reactions have
    /// run (state 52 increments +0xa4 at t == 0, file 0xE721A), the next hit forces
    /// the state-17 counterattack and resets the counter. Returns the hit-sound id.
    private func motorBossHitReaction(_ i: Int, dmg: Int, attackerFacingLeft: Bool) -> Int {
        let sameFacing = attackerFacingLeft == enemies[i].node.facingLeft
        let airborne = [5, 6, 10, 11, 12, 13, 14, 15, 16, 17, 22, 23, 24, 50, 51, 105].contains(enemies[i].bState)
        enemies[i].stun = 0; enemies[i].bTick = 0
        enemies[i].mHold = dmg < 6 ? 4 : 12
        enemies[i].m7a = dmg < 6 ? 1 : 2
        if enemies[i].state.hp <= 0 {
            enemies[i].bState = sameFacing ? 53 : 52
        } else if enemies[i].bHitCount > 5 {
            enemies[i].bState = 17; enemies[i].bHitCount = 0
            GameLog.log("BOSS2 counterattack state 17 after 6 strong reactions")
        } else if dmg < 6 {
            if airborne { enemies[i].bState = sameFacing ? 51 : 50 }
            else {
                enemies[i].bState = 18
                if sameFacing { enemies[i].node.facingLeft.toggle() }
            }
        } else {
            enemies[i].bState = sameFacing ? 53 : 52
        }
        return dmg < 6 ? 4 : 6
    }

    /// v4.172: Cooler::setAttacked (file 0xE1F60): full damage; surviving -> hurt
    /// state 3 for 10 ticks (+0x44) with sound 6; HP <= 0 -> death state 4, age 0.
    /// No gems, no knockback, no unhittable window.
    private func coolerHitReaction(_ i: Int) -> Int {
        enemies[i].stun = 0
        if enemies[i].state.hp <= 0 { enemies[i].bState = 4; enemies[i].bTick = 0 }
        else { enemies[i].bState = 3; enemies[i].bHitCount = 10 }
        return 6
    }

    /// v4.173: MegatronBoss unhittable (+0x35 = 4) in transition state 9, the
    /// 104/105 attacks and death state 118.
    private func megatronUnhittable(_ e: Enemy) -> Bool {
        // v4.229: + teleport chain 10/11 (state 10 invulnerable, file
        // 0x125CA6) and the death chain 119/116/120.
        e.kind == "Megatron" && [9, 10, 11, 54, 104, 105, 116, 118, 119, 120].contains(e.bState)   // v4.176: 54 throw unhittable (file 0x124B31)
    }

    /// v4.229: Ocking at flight height is unhittable (exe +0x35 = 4 written
    /// when z reaches 410 / y 190, file 0x13A8A8; restored on landing).
    /// Port: lift >= 110 (z 410 over floor 300) covers the flight top,
    /// volley, taunt, rest and land states; grounded states stay hittable.
    private func ockUnhittable(_ e: Enemy) -> Bool {
        e.kind == "Ocking2" && (e.lift >= 110 || e.bs >= 8)
    }

    /// v4.229: Ocking::setAttacked (file 0x13C3A0) reactions 0x32-0x35 by
    /// attack type/damage, hold 5 (light) or 8 (heavy) ticks. The reaction
    /// overlays the current bs state (stepOck freezes it while the hold /
    /// reaction runs) instead of replacing it. Frame bases are not decoded
    /// — known Ock bases (idle 203 / rest 508 / volley 802 / fall 1198) are
    /// used per tier (interpretation, device visual check).
    private func ockHitReaction(_ i: Int, attackType: Int, dmg: Int) -> Int {
        guard enemies[i].bs < 8 else { return 6 }
        let (state, base, hold, snd): (Int, Int, Int, Int)
        switch attackType {
        case 0x4c, 0x4d, 0x4f, 0x30, 0x46, 0x47:   // bomb/mine/thunder/catch
            (state, base, hold, snd) = (0x35, 1198, 8, 6)
        case 0x28...0x2b:   // jump/run family, damage tiers
            if dmg < 10 { (state, base, hold, snd) = (0x32, 203, 5, 4) }
            else if dmg < 15 { (state, base, hold, snd) = (0x34, 802, 8, 6) }
            else { (state, base, hold, snd) = (0x35, 1198, 8, 6) }
        default:   // melee 0x32 / rocket 0x49 / power
            if dmg < 7 { (state, base, hold, snd) = (0x32, 203, 5, 4) }
            else if dmg < 12 { (state, base, hold, snd) = (0x33, 508, 5, 4) }
            else { (state, base, hold, snd) = (0x34, 802, 8, 6) }
        }
        enemies[i].react = state; enemies[i].reactT = 0; enemies[i].reactDur = 20
        enemies[i].reactBase = base; enemies[i].reactDiv = 1; enemies[i].reactMod = 0
        enemies[i].reactUnhitFrom = -1; enemies[i].reactAir = false; enemies[i].reactRoll = 0
        enemies[i].stun = 0; enemies[i].mHold = hold; enemies[i].m7a = hold > 5 ? 2 : 1
        enemies[i].fr = base
        return snd
    }

    /// v4.173: MegatronBoss::setAttacked (file 0x1272D0) reaction choice. Combat.hit
    /// already applied the damage (guard 1/7 -> 1, HP>400 /3, >350 /2, >300 /2 with
    /// the one-time crossing transition, else full). Reactions: HP>400 state 6,
    /// >350 state 7, >300 state 8, crossing below 300 first time state 9
    /// (unhittable), HP<=300 by attack type (rocket 0x4f, bomb/mine 0x4a, catch
    /// 0x30 -> 0x36/37, jump/run by damage tiers 0x32/33, 0x34/35, 0x36/37, melee
    /// 0x32/33); same-facing hits flip the boss. Sounds: 45 above 300 HP, else
    /// 4/6 by tier. The guard state 0x1d cannot be told apart from a phase
    /// reaction here, so guard hits play the phase reaction (documented).
    private func megatronHitReaction(_ i: Int, attackType: Int, dmg: Int, attackerFacingLeft: Bool) -> Int {
        enemies[i].stun = 0; enemies[i].bTick = 0
        if enemies[i].state.hp <= 300 { enemies[i].bHitCount += 1 }   // v4.229: low-HP reaction counter (>6 -> teleport chain on reaction end)
        let same = attackerFacingLeft == enemies[i].node.facingLeft
        if same { enemies[i].node.facingLeft.toggle() }
        let hp = enemies[i].state.hp
        if hp <= 0 { enemies[i].bState = 118; return 6 }
        if hp > 400 { enemies[i].bState = 6; return 45 }
        if hp > 350 { enemies[i].bState = 7; return 45 }
        if hp > 300 { enemies[i].bState = 8; return 45 }
        if enemies[i].state.megatronTransitionDone && !enemies[i].bTransformed {
            enemies[i].bTransformed = true; enemies[i].bState = 9
            GameLog.log("BOSS4 transition state 9 hp=\(hp)")
            return 45
        }
        switch attackType {
        case 0x4f, 0x49: enemies[i].bState = 0x4f; return 6
        case 0x4c, 0x4d: enemies[i].bState = 0x4a; return 4
        case 0x30, 0x46, 0x47: enemies[i].bState = same ? 0x37 : 0x36; enemies[i].mHold = 15; return 6
        case 0x28...0x2b:
            if dmg < 10 { enemies[i].bState = same ? 0x33 : 0x32; enemies[i].mHold = 5; return 4 }
            if dmg < 15 { enemies[i].bState = same ? 0x35 : 0x34; enemies[i].mHold = 15; return 6 }
            enemies[i].bState = same ? 0x37 : 0x36; enemies[i].mHold = 15; return 6
        default:
            enemies[i].bState = same ? 0x33 : 0x32; enemies[i].mHold = 5; return 4
        }
    }

    /// v4.163: Boss1::setAttacked (file 0xA9790) pending-state choice. Attack type 0x32 (melee
    /// Attack1-3) and 0x4E (rocket) -> reaction 0x32/0x33; 0x4C/0x4D (bomb/mine) -> 0x36/0x37
    /// (attack #3); otherwise by damage: < 4 -> 0x32/0x33 with a 6-tick hold, 4...6 -> 0x34/0x35
    /// with a 6-tick hold, >= 7 -> 0x36/0x37 with a 10-tick hold. The odd variant (attacker
    /// facing == boss facing) flips the boss facing first (handlers file 0xA7DDF/0xA7ED5/0xA8049).
    /// Returns the exe hit-sound id (4 or 6, the A5620 argument). No knockback in the exe.
    private func boss1HitReaction(_ i: Int, attackType: Int, dmg: Int, attackerFacingLeft: Bool) -> Int {
        let sameFacing = attackerFacingLeft == enemies[i].node.facingLeft
        enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].stun = 0; enemies[i].bTick = 0
        switch attackType {
        case 0x32, 0x49:
            enemies[i].bState = sameFacing ? 0x33 : 0x32; enemies[i].bHold = 0; return 4
        case 0x4c, 0x4d:
            enemies[i].bState = sameFacing ? 0x37 : 0x36; enemies[i].bHold = 0; return 4
        case 0x4f:
            enemies[i].bState = sameFacing ? 0x35 : 0x34; enemies[i].bHold = 6; return 6
        default:
            if dmg < 4 { enemies[i].bState = sameFacing ? 0x33 : 0x32; enemies[i].bHold = 6; return 4 }
            if dmg < 7 { enemies[i].bState = sameFacing ? 0x35 : 0x34; enemies[i].bHold = 6; return 6 }
            enemies[i].bState = sameFacing ? 0x37 : 0x36; enemies[i].bHold = 10; return 6
        }
    }

    /// v4.227: one scan of a player move. Geometry (DOS scanAttack /
    /// scanAttack2): segment [hitX, hitX+seg] facing right ([hitX-seg,
    /// hitX] left), seg 36 for FAN all attacks + CPU jump attack, else 18;
    /// hitX is the frame hit point shifted 4px toward the player. Depth is
    /// strict |dy| < depth+8. Vertical interval length h+24 with the
    /// tolerance above the head only: hy in [feet+lift, feet+lift+h+24]
    /// (scene y up; hit point rides with pz, v4.138). The v4.223
    /// body-overlap fallback is gone: point-blank frontal hits still
    /// connect because the shifted segment starts 4px behind the part
    /// point (CPU A1 part x=28 -> segment [24,42] from px, enemy centred
    /// on the player spans [-12,12]... does not reach; the segment test
    /// below therefore also accepts an enemy whose body contains the
    /// player centre while in front-or-centred, i.e. overlap on the
    /// facing side only, never behind). No heat is gained here (chain
    /// presses own heat, v4.227); a connect sets comboConnected and the
    /// scan's hitstop freeze.
    private func applyPlayerHits(move m: Int, scanIdx: Int) {
        let spec = moveSpec(m)
        guard scanIdx < spec.scans.count else { return }
        let scan = spec.scans[scanIdx]
        guard let hp = player.hitPoint() else { return }
        let dir: CGFloat = player.facingLeft ? -1 : 1
        let hx = px + hp.x - dir * 4
        let hy = py + pz + hp.y
        let dmg = scanDamage(m, scan)
        if m < 11 {   // catch throws only hit the caught enemy (below)
            if !rocks.isEmpty || smallRock != nil || ironPost != nil { hitRocks(hx: hx, hy: hy, dmg: dmg, scanKey: scanIdx) }   // v4.263
            hitCondenser(hx: hx, hy: hy, dmg: dmg, scanKey: scanIdx)
            hitPlatCondenser(hx: hx, hy: hy, dmg: dmg, scanKey: scanIdx)
            hitExtraCondensers(hx: hx, hy: hy, dmg: dmg, scanKey: scanIdx)
            hitHintDenser(hx: hx, hy: hy, scanKey: scanIdx)   // v4.287
            if !snowPunches.isEmpty { hitSnowPunches(hx: hx, hy: hy, scanKey: scanIdx) }
        }
        let segLo = player.facingLeft ? hx - spec.seg : hx
        let segHi = player.facingLeft ? hx : hx + spec.seg
        for i in enemies.indices where !enemies[i].dead && enemies[i].fallT < 0 && !(enemies[i].kind == "HighQuality" && (enemies[i].bs == 0x22 || (enemies[i].bs >= 0x0A && enemies[i].bs <= 0x0F))) && !Self.motorUnhittable(enemies[i]) && !Self.reactUnhittable(enemies[i]) && !boss1Unhittable(enemies[i]) && !motorBossUnhittable(enemies[i]) && !megatronUnhittable(enemies[i]) && !ockUnhittable(enemies[i]) && !hitThisAttack.contains(enemies[i].id * 10 + scanIdx) {
            let e = enemies[i]
            // v4.228: Chip1/Banana/Diod are melee-invulnerable (base setAttacked returns 0);
            // bomb/mine/rocket/thunder paths still hurt them. Diod self-destruct dmg 10 stays.
            if m < 11, ["Chip1", "Banana", "Diod"].contains(e.kind) { continue }
            if m >= 11, e.id != catchEnemyId { continue }
            let b = box(e.kind)
            let segHit = segHi >= e.x - b.hw && segLo <= e.x + b.hw
            // Point-blank frontal overlap (user report v4.223): enemy body
            // contains the player centre and its centre is not behind the
            // facing direction. Behind-the-player overlap never hits.
            let frontalOverlap = abs(e.x - px) <= b.hw && (e.x - px) * dir >= -2
            guard m >= 11 || segHit || frontalOverlap,
                  abs(e.y - py) < b.depth + 8,
                  hy >= e.y + e.lift, hy <= e.y + e.lift + b.h + 24 else { continue }
            hitThisAttack.insert(e.id * 10 + scanIdx)
            chargeRevive()   // v4.239: hit_enemy recharge
            comboConnected = true
            hitstopT = max(hitstopT, scan.freeze)
            var st = enemies[i].state
            _ = Combat.hit(enemy: e.kind, state: &st, damage: dmg, attackType: scan.type, rng: &rng)
            enemies[i].state = st
            var motorSnd: String? = nil
            if e.kind == "Motor" && st.hp > 0 { motorSnd = motorHitReaction(i, attackType: scan.type, dmg: dmg) }
            var bossSnd: Int? = nil
            if e.kind == "Boss1" && st.hp > 0 { bossSnd = boss1HitReaction(i, attackType: scan.type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if e.kind == "MotorBoss" { bossSnd = motorBossHitReaction(i, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if e.kind == "Cooler" { bossSnd = coolerHitReaction(i) }
            if e.kind == "Megatron" { bossSnd = megatronHitReaction(i, attackType: scan.type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if e.kind == "Ocking2" { bossSnd = ockHitReaction(i, attackType: scan.type, dmg: dmg) }   // v4.229
            var reactSnd: Int? = nil
            if motorSnd == nil && bossSnd == nil && st.hp > 0 { reactSnd = enemyHitReaction(i, attackType: scan.type, dmg: dmg, attackerFacingLeft: player.facingLeft) }
            if motorSnd == nil && bossSnd == nil && reactSnd == nil {
                enemies[i].stun = 10
                enemies[i].kbVX = player.facingLeft ? -0.6 : 0.6
            }
            if e.kind == "HighQuality" && st.hp > 0 {
                enemies[i].bs = 0x19; enemies[i].bt = 0; enemies[i].stun = 0; enemies[i].fr = 140
                hurtPlayer(0)
            }
            e.node.flash()
            if st.hp > 0 || e.kind == "MotorBoss" || e.kind == "Cooler" || e.kind == "Megatron" { if let bs = bossSnd { Sfx.playSound(bs) } else if let rs = reactSnd { Sfx.playSound(rs) } else { Sfx.play(motorSnd ?? (dmg < 8 ? "HITS" : (dmg < 15 ? "HITM" : "HITB"))) } }
            // v4.251: a surviving catch-throw victim actually flies (see
            // startThrown) instead of taking the hit in place at the
            // player's feet and resuming AI adjacent to the player.
            if m >= 11, st.hp > 0, catchableKind(e.kind) { startThrown(i, move: m, dmg: dmg) }
            if !ockIntercept(i), st.hp <= 0 { killEnemy(i) }   // v4.229: Ock thresholds checked on every hit
        }
    }

    /// Diod state 6 (0x898F1): when the target is within |dx| < 100 on the same row it locks the target's x/y and dashes
    /// (vx 320, vy +-128 per 256 -> x4/x2 like the other chasers), frame 30 + t%11, until it passes the locked x, then idles again (state 1, 60 ticks).
    /// Trigger gate (anim frame 28 / +0x10 parity) is simplified to a 75 tick cooldown. Returns true while dashing.
    private func stepDiodLunge(_ i: Int, dx: CGFloat, dy: CGFloat) -> Bool {
        if enemies[i].bs == 0 {
            if enemies[i].cooldown == 0 && abs(dx) < 100 && abs(dx) > 30 && abs(dy) < 14 {
                enemies[i].bs = 1; enemies[i].bt = 0; enemies[i].lockX = px
                sfxAt(48, x: enemies[i].x, throttle: 20)   // v4.230 (A6): DIOD lunge
            }
            return false
        }
        enemies[i].bt += 1
        let dir: CGFloat = enemies[i].lockX > enemies[i].x ? 1 : -1
        let nx = enemies[i].x + dir * 5
        enemies[i].node.facingLeft = dir < 0
        enemies[i].fr = [30, 90, 162, 222][min(3, max(0, enemies[i].diodType))] + enemies[i].bt % 11   // v4.286: variant lunge bases
        let passed = (dir > 0 && nx >= enemies[i].lockX) || (dir < 0 && nx <= enemies[i].lockX)
        if walkable(nx, enemies[i].y) { enemies[i].x = nx }
        if passed || !walkable(nx, enemies[i].y) || enemies[i].bt > 40 {
            enemies[i].bs = 0; enemies[i].fr = nil; enemies[i].cooldown = 75
            return true
        }
        if abs(px - enemies[i].x) < 14 && abs(py - enemies[i].y) < 8 && invuln == 0 && godTimer == 0 && !playerDead {
            hurtPlayer(10)
            enemies[i].dead = true; enemies[i].dying = 33; enemies[i].anim = 0; enemies[i].fr = [42, 102, 174, 234][min(3, max(0, enemies[i].diodType))]
        }
        return true
    }


    /// v4.163: Boss1 distance/state selection (Boss1::process file 0xA6500), replacing the
    /// random-in-reach pool. States ported here: idle 1 (file 0xA6987), turn 2 (file 0xA740A,
    /// frame 564 + c, facing flips at c == 26, teleport check at c == 12), walks 0x1e/0x0f/0x10
    /// (files 0xA6D59/0xA7197/0xA7027, frame bases 1/37/72, (c / 3) % 34, frame-record velocity
    /// applied every 3rd tick, blocked -> stomp, vertical walks time out to 0x1e after c > 100),
    /// stomp 0x11 as multiAttack #6, attacks #1 (state 4, from walk 0x1e only), #2 (state 0x13
    /// at c == 96, from idle-close), #3 (state 0x36, heavy-hit reaction), #5 (state 0x13 at
    /// c == 0, from the light/medium reactions when +0x8b == 1), and reactions 0x32/0x34
    /// (files 0xA7C95/0xA84DC, frames 257/264 + counter). #4 (state 0x0d) is entered only from
    /// the body-slam fall after the state-0x12 jump-teleport (ported in v4.164, wired from
    /// the turn c == 12 hash, idle-close z-mismatch hash, stomp-exit hash, #2/#5-exit hash
    /// and the idle already-hit check). Hashes that include the DS:0x3454 global
    /// use a coin flip for that term; position-only hashes use exact parity. Intro pose
    /// states 0x15-0x18 and the HP<30 transform state 0x14 (+0x99/+0x87) are ported in
    /// v4.167 (boss1DialogPose / the 0x14 case below); the fight starts with the
    /// control's state-0x12 teleport, not idle.
    private func boss1StartAttack(_ i: Int, _ atk: Int) {
        enemies[i].bs = 10 + atk; enemies[i].bt = 0; enemies[i].stun = 0; enemies[i].bTick = 0
    }
    private func boss1Idle(_ i: Int) {
        enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].bState = 1; enemies[i].bTick = 0; enemies[i].fr = enemies[i].bFrameOff   // idle frame = +0x87
    }
    /// v4.164: enter state 0x12 jump-teleport (handler file 0xA85C8).
    private func boss1Teleport(_ i: Int) {
        enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].bState = 0x12; enemies[i].bTick = 0
        enemies[i].fr = 176 + enemies[i].bFrameOff; enemies[i].lift = 0; enemies[i].stun = 0
    }
    private func boss1Stomp(_ i: Int, resetHitCount: Bool) {
        if resetHitCount { enemies[i].bHitCount = 0 }
        enemies[i].bState = 0x11; boss1StartAttack(i, 5)
    }
    /// Signed frame-record byte (e[2] = x velocity, e[3] = y velocity in map coords) for HDDBOSS.
    private func boss1FrameVel(_ f: Int, _ idx: Int) -> Int {
        guard let fs = Library.frameSet("HDDBOSS"), f >= 0, f < fs.frames.count,
              let e = fs.frames[f].e, e.count > idx else { return 0 }
        return e[idx] > 127 ? e[idx] - 256 : e[idx]
    }
    private func stepBoss1(_ i: Int, dx: CGFloat, dy: CGFloat) {
        if enemies[i].bs >= 10 { stepMultiAttack(i, dx: dx, dy: dy); return }
        let faceLeft = enemies[i].node.facingLeft
        switch enemies[i].bState {
        case 0x51:
            // v4.229: death state 0x51 — frame 1761+t capped at 1813.
            // BossEndControl (file 0xABBE0) runs on the same counter:
            // counter 70 spawns Gem(208,320) value 10 and releases the
            // victory pose so the player can collect it (interpretation,
            // see the MAPBOSS1 branch in step()); counter 80 spawns
            // ItemEnergy2 at P1 (335,180). Pickup -> 100-tick fade -> next.
            let t = enemies[i].bTick
            enemies[i].fr = min(1813, 1761 + t)
            if t == 70 {
                addGem(208, sceneY(320), 10)
                bossEndPhase = 2; victoryLock = false
                GameLog.log("BOSS1 end gem value10 pos=(208,320), pose released")
            }
            if t == 80 {
                dropItem("ItemEnergy2", n: 1, x: 335, y: sceneY(180))
                GameLog.log("BOSS1 ItemEnergy2 pos=(335,180)")
            }
            enemies[i].bTick += 1
        case 0x33, 0x35, 0x37:
            // Odd reaction variants flip the facing, then become the even state (one tick).
            enemies[i].node.facingLeft = !faceLeft
            enemies[i].bState -= 1; enemies[i].bTick = 0
            if enemies[i].bState == 0x36 { boss1StartAttack(i, 2) }
        case 0x36:
            boss1StartAttack(i, 2)
        case 0x32, 0x34:
            let base = enemies[i].bState == 0x32 ? 257 : 264
            let last = enemies[i].bState == 0x32 ? 4 : 21
            enemies[i].fr = base + enemies[i].bTick + enemies[i].bFrameOff
            // v4.167: the counterattack arms at +0x8b == 1 only after the transform
            // (+0x99 = 1, files 0xA7CB7/0xA8502); before it the threshold is 2
            // (files 0xA7CE2/0xA7DFD).
            if enemies[i].bHitCount == (enemies[i].bTransformed ? 1 : 2) {
                // Counterattack: state 0x13 at c == 0 (#5). The exe terrain gate at c == 0
                // (floor height 50 px ahead equal, 100 px ahead different, file 0xA78AA)
                // truncates it to c == 96 (#2) on flat ground; MAPBOSS1 is flat, so #2 is
                // what normally plays. Port the gate with the floor map when available.
                enemies[i].bHitFlag = false
                let dir: CGFloat = faceLeft ? -1 : 1
                let z0 = floorH(enemies[i].x, enemies[i].y)
                let z50 = floorH(enemies[i].x + dir * 50, enemies[i].y)
                let z100 = floorH(enemies[i].x + dir * 100, enemies[i].y)
                if z50 == z0 && z100 != z0 { boss1StartAttack(i, 4) }
                else { enemies[i].bHitCount = 0; boss1StartAttack(i, 1) }
                return
            }
            if enemies[i].bHold > 0 { enemies[i].bHold -= 1; return }
            if enemies[i].bTick == 0 && enemies[i].bFallRet != 0x0d { enemies[i].bHitCount += 1 }
            lunge(i, frame: base + enemies[i].bTick + enemies[i].bFrameOff)
            if enemies[i].bTick > last { boss1Idle(i) } else { enemies[i].bTick += 1 }
        case 2:
            enemies[i].fr = 564 + enemies[i].bTick + enemies[i].bFrameOff
            if enemies[i].bTick == 12 && (1000 + Int(enemies[i].x) - Int(px)) & 1 == 1 {
                boss1Teleport(i)
            } else if enemies[i].bTick == 26 {
                enemies[i].node.facingLeft = !faceLeft; boss1Idle(i)
            } else { enemies[i].bTick += 1 }
        case 0x1e, 0x0f, 0x10:
            let st = enemies[i].bState
            let base = st == 0x1e ? 1 : (st == 0x0f ? 37 : 72)
            let f = base + (enemies[i].bTick / 3) % 34
            enemies[i].fr = f + enemies[i].bFrameOff
            let foot = st == 0x1e ? [11, 28] : (st == 0x0f ? [47, 64] : [82, 99])
            if enemies[i].bTick % 3 == 0 && foot.contains(f) { startQuake(1) }
            if enemies[i].bTick % 3 == 0 {
                let vx = CGFloat(boss1FrameVel(f + enemies[i].bFrameOff, 2)) * (faceLeft ? -1 : 1)
                let vy = st == 0x1e ? 0 : -CGFloat(boss1FrameVel(f + enemies[i].bFrameOff, 3))   // map y down -> scene y up
                if vx != 0 || vy != 0 {
                    // v4.182: Boss1 walk uses the exe canMove gate (no bridgeGap);
                    // MAPBOSS1 floor is 300 (305/338/351 shelves, 999 markers), so
                    // normal play is unchanged and canFall stays false there.
                    if enemyCanMoveGate(i, enemies[i].x + vx, enemies[i].y + vy) {
                        enemies[i].x += vx; enemies[i].y += vy
                    } else { boss1Stomp(i, resetHitCount: false); return }
                }
            }
            if st == 0x1e {
                let dist = faceLeft ? -dx : dx
                if dist > 0 && dist < 60 && abs(dy) < 20 && (Int(px) + Int(mapH - enemies[i].y)) & 1 == 1 {
                    enemies[i].bHitFlag = false; enemies[i].bState = 4; boss1StartAttack(i, 0); return
                }
                if (faceLeft && dx > 10) || (!faceLeft && dx < -10) {
                    enemies[i].bState = 2; enemies[i].bTick = 0; return
                }
                if f == 1 && dy < -10 { enemies[i].bState = 0x0f; enemies[i].bTick = 0; return }
                if f == 18 && dy > 10 {
                    if dist > 100 { boss1Stomp(i, resetHitCount: false) }
                    else { enemies[i].bState = 0x10; enemies[i].bTick = 0 }
                    return
                }
                enemies[i].bTick += 1
            } else if enemies[i].bTick > 100 {
                enemies[i].bState = 0x1e; enemies[i].bTick = st == 0x10 ? 51 : 0
            } else { enemies[i].bTick += 1 }
        case 0x12:
            // Jump-teleport (file 0xA85C8): frame 176 + c, held at 207 after c > 30; from
            // c > 15 z rises by 2 * (c - 15) per tick, clamped so the sprite stays 30 px
            // below the view top (port cap: lift 136, the MAPBOSS1 DOS value); at c > 50 the
            // boss copies the target x/y exactly and enters the body-slam fall 0x0c at the
            // clamped height. Unhittable throughout (+0x35 = 0x14). The exe then nudges x/y
            // by floor-height probes (file 0xA7487); the boss floor is flat, so no nudge.
            let c = enemies[i].bTick
            enemies[i].fr = (c > 30 ? 207 : 176 + c) + enemies[i].bFrameOff
            if c > 15 { enemies[i].lift = min(136, enemies[i].lift + CGFloat(2 * (c - 15))) }
            if c > 50 {
                enemies[i].x = px; enemies[i].y = py; enemies[i].lift = 136
                enemies[i].bState = 0x0c; enemies[i].bTick = 0; enemies[i].fr = 407 + enemies[i].bFrameOff
            } else { enemies[i].bTick += 1 }
        case 0x0c:
            // Body-slam fall (file 0xA7533): frame 407, z drops by the counter each tick
            // (accelerating); on landing state 0x0d (#4), +0x8b reset, players within
            // |dx| < 27 and |dy| < 27 take 18 damage, Badak 1/2 by (x + y) parity (the
            // quake/sound fire at #4 t 0 in stepMultiAttack, as before).
            enemies[i].fr = 407 + enemies[i].bFrameOff
            enemies[i].lift -= CGFloat(enemies[i].bTick)
            if enemies[i].lift <= 0 {
                enemies[i].lift = 0; enemies[i].bHitCount = 0; enemies[i].bFallRet = 0x0d
                if abs(dx) < 27 && abs(dy) < 27 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(18) }
                enemies[i].bState = 0x0d; boss1StartAttack(i, 3)
            } else { enemies[i].bTick += 1 }
        case 0x15, 0x16, 0x17, 0x18:
            // Intro poses are stepped by stepBoss1Pose while the dialog/drop owns the
            // tick; reaching here means the dialog was skipped (already seen), so run
            // the control's ending at once (teleport + Trans1 pair).
            finishBoss1Intro()
        case 0x14:
            // v4.167: HP<30 transform (handler file 0xA66CB, entered from idle file
            // 0xA69AA when +0x99 == 0 and HP < 30): frame 592 + c/4 (+0x87 still 0),
            // +0x35 = 0x14 and setAttacked refuses damage, no movement. At c == 60 a
            // TalkBox (TALKHDX 353...363, sp 7, wait 0, at boss-x-minus-view-x,130)
            // types out and deletes itself at the end frame (~70 ticks, TalkBox
            // process file 0x80C10); at c == 110/120 two EffectPang sparks spawn
            // around the boss (frame 604) and playSound(78) fires at c == 120. At
            // c > 270: +0x87 = 1100, +0x99 = 1, state 0x12 (teleport, counter then
            // incremented to 1), and — if both EnemyInfo slots are free
            // (DS:0x7d3a/0x7d40 == 0) — two ControlTrans1 (160,350)/(320,350),
            // patrol 100..500, HP 40/gems 3, counter 14975.
            let c = enemies[i].bTick
            enemies[i].fr = 592 + c / 4
            if c == 60 {
                bossTalkNode?.removeFromParent()
                let n = ActorNode(set: "TALKHDX"); n.zPosition = 7000
                cam.addChild(n); bossTalkNode = n; bossTalkT = 0
            }
            if bossTalkT >= 0, let n = bossTalkNode {
                n.show(min(363, 353 + bossTalkT / 7))
                // v4.273: anchor the shout bubble's spike at the boss
                // (was boss-x with a viewport-scaled fixed y, which
                // drifted off the boss on phone/pad aspects).
                let geo = bubbleGeometry(set: "TALKHDX", frame: 353)
                let s = CGPoint(x: enemies[i].x - camBase.x, y: enemies[i].y + enemies[i].lift - camBase.y)
                n.position = clampBubble(CGPoint(x: s.x + 18 - geo.tail.x, y: s.y + 34 - geo.tail.y), geo.bounds)
                bossTalkT += 1
                if bossTalkT > 70 { n.removeFromParent(); bossTalkNode = nil; bossTalkT = -1 }
            }
            if c == 110 || c == 120 {
                for (ox, oy) in (c == 110 ? [(-8, -60), (5, -30)] : [(2, -50), (-2, -20)]) as [(CGFloat, CGFloat)] {   // exe EffectPang positions (map offsets)
                    let n = ActorNode(set: "ITEM17"); n.show(556)
                    n.position = CGPoint(x: enemies[i].x + ox, y: enemies[i].y - oy)
                    n.zPosition = 2000 - enemies[i].y
                    addChild(n); pangs.append((n, 0))
                }
                if c == 120 { Sfx.playSound(78) }
            }
            if c > 270 {
                enemies[i].bTransformed = true; enemies[i].bFrameOff = 1100
                if !enemies.contains(where: { $0.kind == "Trans1" && !$0.dead }) {
                    armBoss1TransPair([(160, 350), (320, 350)], gems: 3)
                }
                boss1Teleport(i); enemies[i].bTick = 1
                GameLog.log("BOSS1 transform done: +0x99=1 frameOff=1100 state 0x12")
            } else { enemies[i].bTick += 1 }
        default:   // idle state 1
            enemies[i].fr = enemies[i].bFrameOff
            if !enemies[i].bTransformed && enemies[i].state.hp < 30 {
                // Exe idle head (file 0xA6996): +0x99 == 0 and HP (+0x3a) < 30 ->
                // state 0x14, counter 0, before any decision timer.
                enemies[i].bState = 0x14; enemies[i].bTick = 0; enemies[i].fr = 592
                GameLog.log("BOSS1 transform start hp=\(enemies[i].state.hp)")
                return
            }
            if enemies[i].lift > 10 { boss1Teleport(i); return }   // exe: z > BaseHeight + 10
            if enemies[i].bTick <= 30 { enemies[i].bTick += 1; return }
            if enemies[i].bHitFlag && abs(dx) > 180 {
                // Exe: +0x98 set, target state == 2 (walking), |dx| > 180 -> teleport.
                if case .idle = pstate, moveState != .stand {   // v4.226: target state walking
                    enemies[i].bHitCount = 0; boss1Teleport(i); return
                }
            }
            if abs(dx) <= 20 && abs(dy) <= 20 {
                enemies[i].bHitCount = 0
                if pz != 0 && (Int(enemies[i].x) + Int(mapH - enemies[i].y) - Int(px) + Int.random(in: 0..<2, using: &rng)) & 1 == 1 {
                    boss1Teleport(i)   // exe: state 0x12 when z differs and the hash is odd
                } else { enemies[i].bHitFlag = false; enemies[i].bState = 0x13; boss1StartAttack(i, 1) }
                return
            }
            if dx < -30 {
                if !faceLeft { enemies[i].bHitCount = 0; enemies[i].bState = 2; enemies[i].bTick = 0 }
                else if dx < -90 && Int.random(in: 0..<2, using: &rng) == 1 { boss1Stomp(i, resetHitCount: true) }
                else { enemies[i].bState = 0x1e; enemies[i].bTick = 0 }
            } else if dx > 30 {
                if faceLeft { enemies[i].bHitCount = 0; enemies[i].bState = 2; enemies[i].bTick = 0 }
                else if dx > 90 && Int.random(in: 0..<2, using: &rng) == 1 { boss1Stomp(i, resetHitCount: true) }
                else { enemies[i].bState = 0x1e; enemies[i].bTick = 0 }
            } else if enemies[i].bTick > 90 {
                boss1Stomp(i, resetHitCount: false)
            } else { enemies[i].bTick += 1 }
        }
    }


    // v4.165: Boss1Badak floor ripple (ctor file 0xA9960, process file 0xA9E70, show file
    // 0xAA360). States 1/2 load the 42 offsets from -BadakZ[0]/-BadakZ[1] (DS:0x4fbc table,
    // file 0x1555BC), state 3 zeroes them; all enter state 4, which oscillates alternate
    // offsets by +-2 px per tick for 22 ticks, then state 5 raises them back to 0 at
    // counter/8 + 1 px every other tick and hides. Show draws 67 B1BADAK1.PSP sprites
    // (da4[0], slot 14) at fixed map positions with y + offsets[group]; state 0 draws
    // nothing (the stage background already paints the floor). The first show block
    // (DS:0x6ba6 == 1, putFixedSprite rows) is a background layer, not the ripple.
    private static let badakZ: [[Int]] = [
        [3,7,5,6,8,1,8,5,7,8,6,4,6,9,5,8,3,9,8,9,5,3,6,7,8,4,2,1,6,7,8,1,2,8,5,1,7,5,7,8,7,8],
        [5,4,6,3,12,9,4,2,8,22,1,8,7,20,5,6,6,16,8,10,8,7,7,5,2,1,2,3,8,7,6,4,2,13,3,1,4,5,4,4,3,2]]
    private static let badakTiles: [(Int, Int, Int, Int)] = [(0,286,280,0), (1,330,280,0), (2,254,280,1), (3,202,280,2), (4,246,280,2), (5,270,295,3), (6,167,280,4), (7,200,280,4), (8,114,280,5), (9,178,284,5), (10,216,311,6), (11,213,321,7), (12,271,321,7), (13,170,326,8), (14,201,335,9), (15,196,345,10), (16,54,280,11), (17,94,280,11), (18,0,280,12), (19,36,280,12), (20,64,318,13), (21,71,315,14), (22,121,294,15), (23,0,288,16), (24,36,302,16), (25,0,335,17), (26,72,337,18), (27,39,340,19), (28,0,345,20), (29,42,346,20), (31,165,334,21), (32,19,358,22), (33,67,358,22), (34,70,370,23), (35,9,371,24), (36,54,370,24), (37,0,372,25), (38,37,381,25), (39,107,355,26), (40,164,355,26), (41,319,281,27), (42,373,280,27), (43,428,280,27), (44,423,301,28), (45,422,313,29), (46,378,303,30), (47,378,318,31), (49,309,325,32), (50,367,321,32), (51,403,343,32), (52,451,382,33), (53,369,354,34), (54,422,373,34), (55,295,334,35), (56,345,345,35), (57,383,365,35), (58,257,345,36), (60,302,360,37), (61,319,381,38), (62,220,368,39), (63,244,386,39), (64,216,363,40), (65,191,383,41), (96,134,342,19), (97,181,342,19), (98,388,336,8), (99,435,336,8)]   // sprite, x, y, offset group
    private var badakState = 0, badakT = 0
    private var badakOffsets = [Int](repeating: 0, count: 42)
    private var badakNodes: [SKSpriteNode] = []
    private func startBadak(_ kind: Int) {
        badakOffsets = kind == 3 ? [Int](repeating: 0, count: 42) : Self.badakZ[kind - 1].map { -$0 }
        badakState = 4; badakT = 0
        if badakNodes.isEmpty {
            for (spr, _, _, _) in Self.badakTiles {
                guard let (tex, size) = Library.partTexture(set: "B1BADAK1", index: spr) else { continue }
                let n = SKSpriteNode(texture: tex, size: size)
                n.anchorPoint = CGPoint(x: 0, y: 1)
                addChild(n); badakNodes.append(n)
            }
        }
        layoutBadak()
    }
    private func layoutBadak() {
        for (k, tile) in Self.badakTiles.enumerated() where k < badakNodes.count {
            let y = CGFloat(tile.2 + badakOffsets[tile.3])
            badakNodes[k].position = CGPoint(x: CGFloat(tile.1), y: sceneY(y))
            badakNodes[k].zPosition = 2000 - sceneY(y)
            badakNodes[k].isHidden = badakState == 0
        }
    }
    private func stepBadak() {
        guard badakState == 4 || badakState == 5 else { return }
        if badakState == 4 {
            for j in badakOffsets.indices {
                badakOffsets[j] += ((j & 1) == (badakT & 1)) ? 2 : -2
            }
            if badakT > 20 { badakState = 5; badakT = 0 } else { badakT += 1 }
        } else {
            if badakT & 1 == 0 {
                let rise = badakT / 8 + 1
                for j in badakOffsets.indices { badakOffsets[j] = min(0, badakOffsets[j] + rise) }
                if badakOffsets.allSatisfy({ $0 == 0 }) { badakState = 0 }
            }
            badakT += 1
        }
        layoutBadak()
    }

    /// v4.249: gentle enemy-enemy separation (user request — two enemies walking
    /// into each other overlapped exactly and read as one). DOS has no
    /// enemy-enemy collision: the exe's scan* functions are attack scans against
    /// the player (scanBodyAttack etc.) and Enemy::canMove/canMoveNotFall only
    /// test floor samples, so this is a deliberate readability deviation.
    /// Design: ground chasers only (bosses, scripted/stationary kinds, airborne,
    /// falling, stunned, hit-reacting, attacking and cutscene-locked states are
    /// excluded); pairs closer than 15 px (depth axis scaled x1.6, belt-scroll
    /// compression) are pushed apart toward 16 px, at most 0.6 px/tick each
    /// (0.75 total cap), with a 15..16 px deadzone so there is no jitter.
    /// Displacements are accumulated from a position snapshot in x-sorted pair
    /// order (sweep window, no O(n^2) over the whole stage) and applied per
    /// axis through enemyGroundGate, so cliff edges/walls still stop enemies;
    /// Chip1 patrol bounds and the Condens attr-0x20 confinement are honoured.
    /// Fully deterministic (no randomness; exact-overlap tie-break is pair
    /// order), so future 2P lockstep stays in sync. Player-enemy overlap is
    /// unchanged (DOS pass-through, v4.223).
    private func separateEnemies() {
        guard freezeTimer == 0, !locked else { return }
        let excluded: Set<String> = ["Boss1", "MotorBoss", "Megatron", "Ocking2", "Cooler",
                                     "Motor", "Piano", "HighQuality", "Monitor", "Diod",
                                     "WalkBomb", "Banana", "Key2", "Bolt1"]
        let rangeX = max(320, size.width / 2 + 80), rangeY = max(220, size.height / 2 + 80)
        var idx: [Int] = []
        for i in enemies.indices {
            let e = enemies[i]
            if e.dead || e.fallT >= 0 || e.lift != 0 || e.stun > 0 || e.react != 0 || e.tag == 2 || e.throwT >= 0 || e.downT > 0 { continue }   // v4.251
            if excluded.contains(e.kind) || cfg?.enemies[e.kind]?.still == true { continue }
            if e.bs >= 10 { continue }   // multi-attack in progress
            if Self.simpleAttack[e.kind] != nil && e.bs == 1 { continue }
            if e.id == catchEnemyId, case .catchHold = pstate { continue }
            if inStage && (abs(e.x - px) > rangeX || abs(e.y - py) > rangeY) { continue }
            idx.append(i)
        }
        guard idx.count > 1 else { return }
        idx.sort { enemies[$0].x < enemies[$1].x }
        let minD: CGFloat = 16, trigger: CGFloat = 15
        var push: [Int: CGPoint] = [:]
        for a in idx.indices {
            for b in (a + 1)..<idx.count {
                let i = idx[a], j = idx[b]
                let dx = enemies[j].x - enemies[i].x
                if dx >= trigger { break }   // x-sorted: later pairs are farther in x
                let dy = (enemies[j].y - enemies[i].y) * 1.6
                if abs(dy) >= trigger { continue }
                if abs(enemies[i].groundZ - enemies[j].groundZ) > 12 { continue }
                var d = hypot(dx, dy)
                var ux: CGFloat = 1, uy: CGFloat = 0   // exact overlap: split along x by pair order
                if d >= 0.01 { ux = dx / d; uy = dy / d } else { d = 0 }
                if d >= trigger { continue }
                let amt = min((minD - d) / 2, 0.6)
                var pi = push[i] ?? .zero; pi.x -= ux * amt; pi.y -= uy * amt / 1.6; push[i] = pi
                var pj = push[j] ?? .zero; pj.x += ux * amt; pj.y += uy * amt / 1.6; push[j] = pj
            }
        }
        for i in idx {
            guard var p = push[i] else { continue }
            let len = hypot(p.x, p.y * 1.6)
            if len > 0.75 { p.x *= 0.75 / len; p.y *= 0.75 / len }
            let confined = enemies[i].kind == "Condens" && floorMap?.attr(Int(enemies[i].x), Int(sceneY(enemies[i].y))) == 0x20
            if p.x != 0 {
                var nx = enemies[i].x + p.x
                if enemies[i].kind == "Chip1", enemies[i].patrolXHi > enemies[i].patrolXLo {
                    nx = max(enemies[i].patrolXLo, min(enemies[i].patrolXHi, nx))
                }
                if enemyGroundGate(i, nx, enemies[i].y),
                   !confined || floorMap?.attr(Int(nx), Int(sceneY(enemies[i].y))) == 0x20 {
                    enemies[i].x = nx
                }
            }
            if p.y != 0 {
                let ny = enemies[i].y + p.y
                if enemyGroundGate(i, enemies[i].x, ny),
                   !confined || floorMap?.attr(Int(enemies[i].x), Int(sceneY(ny))) == 0x20 {
                    enemies[i].y = ny
                }
            }
        }
    }

    private func stepEnemies() {
        for i in enemies.indices { refreshEnemyZ(i) }   // v4.180: z foundation sync
        for i in enemies.indices {
            if enemies[i].id == catchEnemyId, case .catchHold = pstate { continue }   // v4.227 held enemy does not act/contact
            if enemies[i].fallT >= 0 {   // v4.181: fall state 0x0b (frozen by TimeWatch like other enemy states)
                if freezeTimer == 0 { stepEnemyFall(i) }
                continue
            }
            if enemies[i].dead {
                if enemies[i].kind == "Motor" { stepMotorDeath(i); continue }   // v4.150: death state 0x51 (own countdown + end actions)
                enemies[i].dying -= 1
                if enemies[i].kind == "Diod" {   // state 0x49: frames 42 + (t/2)%17 until t > 32 (code 0x899CB)
                    enemies[i].node.alpha = 1
                    enemies[i].anim += 1
                    enemies[i].fr = [42, 102, 174, 234][min(3, max(0, enemies[i].diodType))] + min(16, (enemies[i].anim / 2) % 17)   // v4.286: variant death bases
                } else {
                    enemies[i].node.alpha = max(0, CGFloat(enemies[i].dying) / 12)
                }
                continue
            }
            if freezeTimer > 0 { continue }   // TimeWatch
            // v4.251: thrown flight + landed down/get-up. Neither acts,
            // chases, deals contact damage, nor can be re-caught
            // (catchable/separateEnemies exclude both states).
            if enemies[i].catchGraceT > 0, enemies[i].downT == 0, enemies[i].throwT < 0 { enemies[i].catchGraceT -= 1 }
            if enemies[i].throwT >= 0 { stepThrown(i); continue }
            if enemies[i].downT > 0 {
                // v4.269: get-up timer pauses while belt-carried (momentum
                // active), so a long ride cannot expire mid-belt and hand
                // the body back to the AI foot gate at the lip.
                if enemies[i].beltMomentumT == 0 {
                    enemies[i].downT -= 1
                    if enemies[i].downT == 0 {
                        enemies[i].fr = nil
                        enemies[i].cooldown = max(enemies[i].cooldown, 30)   // no instant attack on get-up
                        enemies[i].catchGraceT = 30                          // no instant re-grab either
                    }
                }
                continue
            }
            // v4.269: belt momentum on a pit lip (stun expired, down never
            // applied) — AI stays out until the fall starts or momentum
            // ends, so the foot gate cannot pull the body back.
            if enemies[i].beltMomentumT > 0, supportCount(enemies[i].x, enemies[i].y, half: enemies[i].half) < 3 { continue }
            // v4.169: Stage6Control3 guard Snow (tag 2) sits in state 0x67 (frame 1571, process
            // file 0x115DF3) until SnowBomb1 completes; Stage6Control3::process (file 0x11FB50)
            // then queues state 0x66 on all seven — wake frames 1573 + (t/2) % 11 for 20 ticks
            // (file 0x115E52) — before normal Snow AI (state 1).
            if enemies[i].tag == 2 {
                if !snowBomb1Done { enemies[i].fr = 1571; continue }
                enemies[i].bt += 1
                if enemies[i].bt <= 20 { enemies[i].fr = 1573 + (enemies[i].bt / 2) % 11; continue }
                enemies[i].tag = 0; enemies[i].fr = nil; enemies[i].bt = 0
                GameLog.log("SNOWGUARD awake pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
            }
            if enemies[i].paraT > 0 {   // v4.286: Diod fall state 3, frame fallBase+(t/4)%22, z-1/4 ticks, no AI/contact
                enemies[i].paraT -= 1
                enemies[i].lift = CGFloat(enemies[i].paraT) / 2
                enemies[i].anim += 1
                enemies[i].fr = [240, 263, 286, 309][min(3, max(0, enemies[i].diodType))] + (enemies[i].anim / 4) % 22
                if enemies[i].paraT == 0 { enemies[i].fr = nil; enemies[i].lift = 0 }
                continue
            }
            if enemies[i].cooldown > 0 { enemies[i].cooldown -= 1 }
            if enemies[i].stun > 0 {
                enemies[i].stun -= 1
                // v4.181: generic knockback slides during the stun (exe setAttacked
                // velocity + per-tick canFall tail); total slide stays ~6 px.
                if enemies[i].kbVX != 0 {
                    enemies[i].x += enemies[i].kbVX
                    if enemies[i].stun == 0 { enemies[i].kbVX = 0 }
                    maybeStartGenericFall(i)
                }
                continue
            }
            let dx = px - enemies[i].x, dy = py - enemies[i].y
            if enemies[i].kind == "WalkBomb" { stepWalkBomb286(i, dx: dx, dy: dy); continue }   // v4.286: own growth state machine
            if enemies[i].react != 0, enemies[i].kind != "Ocking2" { stepEnemyReaction(i); continue }   // v4.199: hit reaction overlay interrupts attacks/AI (v4.229: Ock reaction overlays stepOck)
            if enemies[i].kind == "MotorBoss" { stepMotorBoss(i, dx: dx, dy: dy); continue }
            if enemies[i].kind == "Megatron" { stepMegatron(i, dx: dx, dy: dy); continue }   // v4.173
            if enemies[i].kind == "Ocking2" {
                if enemies[i].bs == 1 { stepOckVolley(i) } else { stepOck(i, dx: dx, dy: dy) }
                enemies[i].node.facingLeft = dx < 0
                continue
            }
            if enemies[i].kind == "Boss1" { stepBoss1(i, dx: dx, dy: dy); continue }   // v4.163: exe state machine
            // v4.170: Trans1 patrol band (+0xab/+0xaf, process file 0x47981): while the
            // player's map-y is outside lo..hi the walk state drops to idle (state 0x1e);
            // inside, it chases. An attack already running (bs >= 10) finishes.
            if enemies[i].kind == "Trans1", enemies[i].patrolHi > enemies[i].patrolLo, enemies[i].bs < 10 {
                let pmy = sceneY(py)
                if pmy < enemies[i].patrolLo || pmy > enemies[i].patrolHi { enemies[i].node.facingLeft = dx < 0; continue }
            }
            // v4.228: Trans1 activation range (ctor range selector): outside rangeX/rangeY it idles.
            if enemies[i].kind == "Trans1", enemies[i].rangeX > 0, enemies[i].bs < 10,
               abs(dx) > enemies[i].rangeX || abs(dy) > enemies[i].rangeY {
                enemies[i].node.facingLeft = dx < 0; continue
            }
            // v4.228: Condens area gate — a Condens inside an attr-0x20 area chases only
            // while the player cell is also attr 0x20 (CheckPlayerIsInThisArea). Condens
            // outside such areas (MAP001 etc.) chase normally. Attack choice below is
            // by distance band, not random.
            if enemies[i].kind == "Condens", enemies[i].bs < 10,
               floorMap?.attr(Int(enemies[i].x), Int(sceneY(enemies[i].y))) == 0x20,
               floorMap?.attr(Int(px), Int(sceneY(py))) != 0x20 {
                enemies[i].node.facingLeft = dx < 0; continue
            }
            if Self.multiAttack[enemies[i].kind] != nil && enemies[i].bs >= 10 { stepMultiAttack(i, dx: dx, dy: dy); continue }
            if Self.simpleAttack[enemies[i].kind] != nil && enemies[i].bs == 1 { stepSimpleAttack(i, dx: dx, dy: dy); continue }
            // v4.250: pit-separated ground chasers wait on their side.
            if pitBetweenPlayer(i) { enemies[i].node.facingLeft = dx < 0; continue }
            if enemies[i].kind == "Piano" { stepPiano(i, dx: dx, dy: dy); continue }
            if enemies[i].kind == "HighQuality" { stepHighQuality(i, dx: dx, dy: dy); continue }
            if enemies[i].kind == "Monitor" && enemies[i].bs == 2 {   // v4.228: 50-tick pre-attack wait
                enemies[i].waitT -= 1
                if enemies[i].waitT <= 0 { enemies[i].bs = 1; enemies[i].bt = 0 }
                continue
            }
            if enemies[i].kind == "Monitor" && enemies[i].bs == 1 { stepMonitorAttack(i, dx: dx, dy: dy); continue }
            if enemies[i].kind == "Diod" { if stepDiodLunge(i, dx: dx, dy: dy) { continue } }
            if enemies[i].kind == "Motor" && (enemies[i].bs == 5 || enemies[i].bs == 6 || enemies[i].bs == 7 || enemies[i].bs == 0x11) { stepMotorReaction(i); continue }
            if cfg?.enemies[enemies[i].kind]?.still == true { enemies[i].node.facingLeft = dx < 0; continue }   // boss dummies
            if enemies[i].kind == "Bolt1" { stepBoltCommander(i) }   // v4.198: summon timer (falls through to chase/contact)
            // v4.228: Bolt1/SummonBolt contact — trigger |dx|<35, |dy|<30, dmg 5/5.
            if (enemies[i].kind == "Bolt1" || enemies[i].kind == "SummonBolt"),
               abs(dx) < 35, abs(dy) < 30 {
                if enemies[i].cooldown == 0, invuln == 0, godTimer == 0, !playerDead {
                    enemies[i].cooldown = 45; hurtPlayer(5, fromX: enemies[i].x)
                }
                enemies[i].node.facingLeft = dx < 0; continue
            }
            // v4.228: Monitor trigger — facing-direction distance 30..100, |dy|<16,
            // height diff <43, 1/16 random check per tick, then a 50-tick wait (bs 2).
            if enemies[i].kind == "Monitor", enemies[i].bs == 0, enemies[i].cooldown == 0 {
                let dist = enemies[i].node.facingLeft ? -dx : dx
                if dist >= 30, dist <= 100, abs(dy) < 16, abs(enemies[i].lift - pz) < 43,
                   Int.random(in: 0..<16, using: &rng) == 0 {
                    enemies[i].bs = 2; enemies[i].waitT = 50; continue
                }
            }
            if inStage && (abs(dx) > max(320, size.width / 2 + 80) || abs(dy) > max(220, size.height / 2 + 80)) { continue }   // v4.214: visible enemies always act
            let reach = box(enemies[i].kind).hw + (enemies[i].kind == "Monitor" ? 70 : (enemies[i].kind == "Piano" || enemies[i].kind == "Motor" || enemies[i].kind == "Key2" ? 54 : 14))
            let attackDy: CGFloat = (enemies[i].kind == "Motor" || enemies[i].kind == "Key2" || enemies[i].kind == "Condens") ? 14 : 4   // v4.228: attack area y-overlap check
            if abs(dx) > reach || abs(dy) > attackDy {
                let vx = CGFloat(enemies[i].s60) * 4 / 256, vy = CGFloat(enemies[i].s64) * 2 / 256   // px per tick, from exe
                let nx = enemies[i].x + (abs(dx) > 1 ? (dx > 0 ? vx : -vx) : 0)
                let ny = enemies[i].y + (abs(dy) > 1 ? (dy > 0 ? vy : -vy) : 0)
                // v4.179: Condens CheckLimitArea (file 0xC7540): while on a floor cell with
                // attr 0x20 (only FLOOR2 x 1392..1656, y 1280..1376 has any), leaving the
                // area reverses its velocity/facing in walk states 2/3/0x1e — i.e. it is
                // confined to the marked area. Port chase AI equivalent: refuse moves that
                // would leave attr-0x20 cells while currently inside.
                let confined = enemies[i].kind == "Condens" && floorMap?.attr(Int(enemies[i].x), Int(sceneY(enemies[i].y))) == 0x20
                // v4.182: Motor movement uses the exe canMove gate (no bridgeGap).
                let gateX = enemies[i].kind == "Motor" ? enemyCanMoveGate(i, nx, enemies[i].y) : enemyGroundGate(i, nx, enemies[i].y)   // v4.224: canMoveNotFall support gate
                let gateY = enemies[i].kind == "Motor" ? enemyCanMoveGate(i, enemies[i].x, ny) : enemyGroundGate(i, enemies[i].x, ny)
                // v4.228: Chip1 patrol bounds x +- ecx from spawn.
                let chipClamped = enemies[i].kind == "Chip1" && enemies[i].patrolXHi > enemies[i].patrolXLo
                    ? max(enemies[i].patrolXLo, min(enemies[i].patrolXHi, nx)) : nx
                // v4.281: height-edge wait — if the intended step is a
                // refused height change, stay put in the idle frame
                // (anim 0 = walkBase) facing the player; do not pace
                // along the lip on the free axis. Otherwise the walk
                // cycle advances only on ticks that actually move, so
                // any gate (foot/pit/confined/rock) freezing the enemy
                // also freezes the pose instead of walking in place.
                if enemyHeightStepBlocked(i, nx, ny) {
                    enemies[i].anim = 0
                } else {
                    let ox = enemies[i].x, oy = enemies[i].y
                    if gateX && (!confined || floorMap?.attr(Int(nx), Int(sceneY(enemies[i].y))) == 0x20) { enemies[i].x = chipClamped }
                    if gateY && (!confined || floorMap?.attr(Int(enemies[i].x), Int(sceneY(ny))) == 0x20) { enemies[i].y = ny }
                    if enemies[i].x != ox || enemies[i].y != oy { enemies[i].anim += 1 } else { enemies[i].anim = 0 }
                }
            } else if let m = Self.multiAttack[enemies[i].kind] {
                if enemies[i].cooldown == 0 {
                    // v4.228: Condens attack choice by distance band (non-random interpretation).
                    let pick = enemies[i].kind == "Condens" ? min(m.count - 1, max(0, Int(abs(dx)) / 6)) : Int.random(in: 0..<m.count, using: &rng)
                    enemies[i].bs = 10 + pick; enemies[i].bt = 0
                    // v4.230 (A6): Mouse whip WHIP, Roach dance ROADANCE.
                    if enemies[i].kind == "Mouse" { sfxAt(72, x: enemies[i].x, throttle: 15) }
                    else if enemies[i].kind == "Roach" { sfxAt(82, x: enemies[i].x, throttle: 30) }
                }
            } else if Self.simpleAttack[enemies[i].kind] != nil {
                if enemies[i].cooldown == 0 { enemies[i].bs = 1; enemies[i].bt = 0 }
            } else if enemies[i].kind == "Monitor" {
                // v4.228: close range — attack entry is the facing/random trigger above only.
            } else if enemies[i].kind == "Diod" {
                // scanAttack hit -> state 0x49: 10 damage to the target, then the Diod blows up (~33 ticks of frames 42..58)
                if invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(10) }
                enemies[i].dead = true; enemies[i].dying = 33; enemies[i].anim = 0; enemies[i].fr = [42, 102, 174, 234][min(3, max(0, enemies[i].diodType))]
            } else if enemies[i].cooldown == 0 && invuln == 0 && godTimer == 0 && !playerDead {
                enemies[i].cooldown = 45
                if enemies[i].kind == "Banana" {
                    startSlip()   // v4.199: Banana::scanAttack (file 0xFE770) -> setBodyAttacked state 0x13, dmg 4
                } else {
                    let k = cfg?.enemies[enemies[i].kind]
                    var dmg = k.map { enemies[i].strong ? $0.contact[max(0, min(1, $0.contact.count - 1))] : ($0.contact.first ?? 3) } ?? 3
                    if enemies[i].contactDmg > 0 { dmg = enemies[i].contactDmg }   // v4.228: Trans1 variant
                    if enemies[i].kind == "Chip1" && (jumpT >= 0 || fallT >= 0) { dmg = 6 }   // v4.228: Chip1 air contact 6 (ground 3)
                    // v4.230 (A6): Chip electric contact ELECSM/ELECBG
                    // (air = big), WalkBomb touch TOUCHBOM.
                    if enemies[i].kind == "Chip1" || enemies[i].kind == "Chip2" {
                        sfxAt(jumpT >= 0 || fallT >= 0 ? 47 : 46, x: enemies[i].x, throttle: 20)
                    } else if enemies[i].kind == "WalkBomb" {
                        sfxAt(70, x: enemies[i].x, throttle: 20)
                    }
                    hurtPlayer(dmg, fromX: enemies[i].x)
                }
            }
            enemies[i].node.facingLeft = dx < 0
        }
        enemies.removeAll { e in
            if e.dead && e.dying <= 0 { e.node.removeFromParent(); return true }
            return false
        }
        separateEnemies()   // v4.249: keep ground enemies from stacking into one sprite
        for i in enemies.indices { refreshEnemyZ(i) }   // v4.180: lift may have changed this tick; resync before drawing by z
        for e in enemies {
            // v4.146: Motor hit-reaction shake (Motor::show, file 0xD9380): while the hold counter [0x6e] runs, the sprite
            // is drawn offset by +/-[0x7a] px, alternating with the counter's parity and the facing. Render-only: e.x is untouched.
            var nx = e.x
            if (e.kind == "Motor" || e.kind == "MotorBoss" || e.react != 0) && e.mHold > 0 {   // v4.171: MotorBoss::show (file 0xE7490) shakes on +0x6e too; v4.199: general reactions shake the same way
                nx += ((e.mHold & 1) == 1) == e.node.facingLeft ? CGFloat(e.m7a) : -CGFloat(e.m7a)
            }
            if e.kind == "Cooler" {   // v4.175: CoolerShow top-left (x-17, top), PSP sprite index in fr
                e.node.position = CGPoint(x: e.x - 17, y: e.y + CGFloat(e.m7a))
                e.node.zPosition = 2000 - e.y
                e.node.showSprite(e.fr ?? 71)
                continue
            }
            // v4.272: MAP000 east terrace visual z. DOS draws screen
            // row y-z+300, so a terrace enemy (z364) stands 64px
            // north of its map row, on the platform art; the flat
            // port drew it at the map row, on the canister front
            // below the platform (floating fight, user photo), then
            // glided south. Offset by groundZ-300 in this area only
            // (global z drawing would need camera-follow changes);
            // while falling eZ drops 364->300 so the sprite sinks
            // south to the ground fight instead of sliding.
            let zOff: CGFloat = (stage == "MAP000" && e.x > 2550 && e.groundZ > 300) ? e.groundZ - 300 : 0
            e.node.position = CGPoint(x: nx, y: e.y + (e.kind == "MotorBoss" ? max(0, e.eZ - e.groundZ) : e.eZ - e.groundZ) + zOff)   // v4.180/181: drawn by z (signed while falling); == e.y + e.lift by the sync invariant
            e.node.zPosition = 2000 - e.y
            if let f = e.fr { e.node.show(f) } else if let k = cfg?.enemies[e.kind] {
                let vOff = e.kind == "Diod" ? [0, 60, 120, 180][min(3, max(0, e.diodType))] : 0   // v4.286: Diod variant walk bases
                e.node.show(k.walkBase + vOff + (e.anim / 2) % max(1, k.walkMod))
            }
        }
    }

    /// Motor HP variant (Motor ctor 0xB0A00, docs/ENEMIES.md, v4.129): variant flag 0 -> HP 147 / gems 6 (MAP003, normal),
    /// flag 1 -> HP 100 / gems 4 (MAP004). Other kinds use the config's first HP value.
    private static func spawnHP(kind: String, stage: String, k: ArenaConfig.EnemyKind) -> Int {
        if kind == "Motor" { return stage == "MAP004" ? 100 : 147 }
        return k.hp.first ?? 1
    }

    /// Spawns stage enemies (positions from the exe's spawn list) when the player comes near.
    /// v4.156: ControlKey1Stage2 ambush (MAP002). Exe process (file 0xB6F20) state 0: while the view origin
    /// (DS:0x5d72/0x5d76) is NOT (< 1906, < 58) it waits; once both hold it builds ControlCondens (2022,898)
    /// (ctor file 0x814F0, counter 14975) and ControlTrans1 (1907,898) (patrol 800..950, speed bytes 2/1,
    /// ints 40/2, EnemyInfo index 7, counter 14975, variant 0), marks EnemyInfo slots 6/7 and goes to state 1.
    /// ControlCondens::process (file 0x81530) is the same delayed spawner as ControlTrans1: pang warning
    /// (ITEM17 556) at counter 14975, Condens (ctor file 0xC5130: HP 32, gems 2, speeds 128/64) 26 ticks later.
    /// State 1: when the Trans1 slot clears with its killed flag set and the Condens slot clears, it activates
    /// the KeyPlace (1965,860) holding disk 59 (ctor file 0xB6ED0 creates it; +0x1d = 1, timer = 0), arms two
    /// counter-0 ControlCondens respawn timers at (1907,898)/(2022,898), clears DS:0x7b0c and deletes itself.
    /// Port: same pair via pending/pangs (Trans1 HP 40/gems 2/speeds 128/64, Condens HP 32/gems 2/128/64);
    /// when both tagged enemies are gone, the KeyPlace release counts 60 ticks (sound 51 = KEYCOVER, as v4.149)
    /// and disk 59 spawns as a normal KeyDisk item. Deviations: the port viewport is 480x270 (DOS 320x200), so
    /// the trigger uses the camera's left/top edges (camBase - 240 / mapH - camBase.y - 135), and a proximity
    /// fallback (player within 300x220 of a spawn point, the event-group convention) also fires it so the
    /// ambush/disk stay reachable if the top-strip camera route is missed; the counter-0 respawn timers and the
    /// EnemyInfo killed-vs-despawned distinction are not reproduced (same chain deviation as v4.154).
    private func stepKey1Stage2() {
        guard stage == "MAP002" else { return }
        switch key1Stage2State {
        case 0:
            let viewX = refViewX   // v4.214: reference edges, trigger timing unchanged
            let viewY = mapH - camBase.y - 135
            let near = [(1907, 898), (2022, 898)].contains { abs(CGFloat($0.0) - px) < 300 && abs(sceneY(CGFloat($0.1)) - py) < 220 }
            guard (viewX < 1906 && viewY < 58) || near else { return }
            key1Stage2State = 1
            for (cls, sx, sy, hp) in [("Trans1", 1907, 898, 40), ("Condens", 2022, 898, 32)] as [(String, CGFloat, CGFloat, Int)] {
                pending.append((26, cls, sx, sceneY(sy), [128, 64], hp, 2, 1, cls == "Trans1" ? 800 : 0, cls == "Trans1" ? 950 : 0, false))   // v4.170: Trans1 patrol band 800..950, EnemyInfo 6/7 -> no self-chain
                let n = ActorNode(set: "ITEM17"); n.show(556)
                n.position = CGPoint(x: sx, y: sceneY(sy)); n.zPosition = 2000 - sceneY(sy)
                addChild(n); pangs.append((n, 0))
            }
            GameLog.log("KEY1STAGE2 ambush armed view=\(Int(viewX)),\(Int(viewY)) near=\(near) stage=MAP002")
        case 1:
            guard !pending.contains(where: { $0.tag == 1 }), !enemies.contains(where: { $0.tag == 1 && !$0.dead }) else { return }
            key1Stage2State = 2; key1ReleaseT = 60
            // v4.170: exe arms two counter-0 ControlCondens respawn timers at the ambush
            // positions (ControlKey1Stage2 process file 0xB6F20); first Condens spawns
            // 15001 ticks later (pang at 14975), then chains via EnemyInfo 0.
            for (sx, sy) in [(1907, 898), (2022, 898)] as [(CGFloat, CGFloat)] {
                respawnTimers.append((cls: "Condens", x: sx, y: sceneY(sy), sp: [128, 64], hp: 32, gem: 2, patrolLo: 0, patrolHi: 0, t: 15001))
            }
            GameLog.log("KEY1STAGE2 respawn timers armed pos=(1907,898),(2022,898) spawnIn=15001")
            Sfx.playSound(51)   // exe KeyPlace::process timer==1: playSound(0x33); port byId 51 = KEYCOVER
            GameLog.log("KEY1STAGE2 ambush cleared, KeyPlace release start stage=MAP002")
        case 2:
            key1ReleaseT -= 1
            guard key1ReleaseT <= 0 else { return }
            key1Stage2State = 3
            if let q = Self.keyDiskQuests["MAP002"]?.first(where: { $0.id == 59 }) { spawnSpeakerDisk(q) }
        default:
            break
        }
    }

    /// v4.286: MAP001 ControlKey2Stage1 exact state machine (ctor VA
    /// 0x8B130, process VA 0x8B3A0). The ctor prebuilds 7 Diods (types
    /// 0,0,2,2,2,3,3 = Red,Red,Blue,Blue,Blue,Grey,Grey) and a DigitalNum
    /// board starting at 16 — the full roster. State 1 releases one prebuilt
    /// Diod every 70 ticks (counter 0,70,...,420). State 2 then runs three
    /// death-gated respawn waves, each timer pausing while its gate slot
    /// lives: wave A (+0x1c=3, gate slot 0) spawns Red (960,679) at t=10,
    /// Purple (1062,725) at t=50, Purple (998,732) at t=110; wave B
    /// (+0x1d=3, gate slot 1) spawns Red (1020,667) at t=5, Purple (940,694)
    /// at t=50, Purple (910,746) at t=140; wave C (flags +0x1e..+0x20,
    /// gates slots 2/3/4) spawns Blue (1080,696)/(1127,716)/(972,731) as
    /// each gate dies. Total 16. The board counts living EnemyInfo slots
    /// (16 minus deaths, released or not); at zero the ItemEnergy2 reward
    /// drops at (911,663) and the control deletes itself. Spawn z in the exe
    /// is screen-top based (y + DS:0x7a64 - camY + k); the port keeps the
    /// v4.283 parachute lift 80 with the exe fall rate (z-1 per 4 ticks).
    /// Trigger: exe gates on camera origin (750<camX<920, camY<280); the
    /// port keeps its player-rect approximation (documented deviation).
    private func stepDiodControl() {
        guard stage == "MAP001" else { return }
        // (x, mapY, type) for EnemyInfo slots 0..15 in ctor/wave order.
        let roster: [(CGFloat, CGFloat, Int)] = [
            (950, 679, 0), (1172, 725, 0), (986, 694, 2), (1080, 696, 2),
            (900, 745, 2), (962, 721, 3), (1099, 672, 3),
            (960, 679, 0), (1062, 725, 1), (998, 732, 1),
            (1020, 667, 0), (940, 694, 1), (910, 746, 1),
            (1080, 696, 2), (1127, 716, 2), (972, 731, 2)]
        func slotDead(_ slot: Int) -> Bool {
            let id = diodSlotIds286[slot]
            if id < 0 { return false }   // unreleased slot still counts alive
            return !enemies.contains { $0.id == id && !$0.dead }
        }
        func spawnSlot(_ slot: Int) {
            let r = roster[slot]
            spawnNow283("Diod", r.0, r.1, nil, nil, 0, 38, para: 80, diodType: r.2)
            diodSlotIds286[slot] = enemies.last?.id ?? -1
            GameLog.log("DIODCTRL spawn slot=\(slot) type=\(r.2) pos=(\(Int(r.0)),\(Int(r.1))) state=\(diodState286)")
        }
        if diodState286 == 0 {
            guard px >= 750, px <= 920, sceneY(py) >= 600, sceneY(py) <= 820 else { return }
            diodState286 = 1; diodT286 = 0; diodCtrlT = 0
            buildDiodBoard283()
            GameLog.log("DIODCTRL trigger x=\(Int(px)) stage=MAP001 roster=16")
        }
        if diodState286 == 1 {
            if diodT286 % 70 == 0 && diodT286 <= 420 {
                spawnSlot(diodT286 / 70)
            }
            if diodT286 >= 420 {
                diodState286 = 2; diodT286 = 0
                GameLog.log("DIODCTRL state2 late waves armed")
            } else {
                diodT286 += 1
            }
        } else if diodState286 == 2 {
            // Wave A: gate slot 0, timer +0x04, spawns at 10/50/110.
            if diodWaveA286 > 0 && slotDead(0) {
                let times = [10, 50, 110]
                if diodTimerA286 == times[3 - diodWaveA286] {
                    spawnSlot(10 - diodWaveA286)   // slots 7,8,9
                    diodWaveA286 -= 1
                }
                diodTimerA286 += 1
            }
            // Wave B: gate slot 1, timer +0x18, spawns at 5/50/140.
            if diodWaveB286 > 0 && slotDead(1) {
                let times = [5, 50, 140]
                if diodTimerB286 == times[3 - diodWaveB286] {
                    spawnSlot(13 - diodWaveB286)   // slots 10,11,12
                    diodWaveB286 -= 1
                }
                diodTimerB286 += 1
            }
            // Wave C: gates slots 2/3/4, immediate Blue spawns (slots 13/14/15).
            for k in 0..<3 where diodWaveC286[k] && slotDead(2 + k) {
                diodWaveC286[k] = false
                spawnSlot(13 + k)
            }
        }
        updateDiodBoard283()
        let alive = (0..<16).filter { !slotDead($0) }.count
        if !diodWaveDone && diodState286 >= 1 && alive == 0 {
            diodWaveDone = true
            diodState286 = 3
            dropItem("ItemEnergy2", n: 1, x: 911, y: sceneY(663))   // exe clear reward; KeyDisk56 release unchanged
            for n in diodBoardNodes { n.removeFromParent() }; diodBoardNodes = []
            GameLog.log("DIODCTRL cleared roster=16 stage=MAP001")
        }
    }
    private func buildDiodBoard283() {
        for n in diodBoardNodes { n.removeFromParent() }; diodBoardNodes = []
        // v4.286: DigitalNum board at KeyPlace (836,668): living-slot count
        // (ITEM17 0x121+digit), two digits, starts at 16 (ctor DigitalNum(16)).
        for i in 0..<2 {
            let n = ActorNode(set: "ITEM17"); n.show(0x121)
            n.position = CGPoint(x: 828 + CGFloat(i * 16), y: sceneY(668)); n.zPosition = 2000 - sceneY(668)
            addChild(n); diodBoardNodes.append(n)
        }
        updateDiodBoard283()
    }
    private func updateDiodBoard283() {
        // v4.286: board = 16 - deaths among spawned slots (exe EnemyInfo count).
        let dead = diodSlotIds286.filter { id in id >= 0 && !enemies.contains { $0.id == id && !$0.dead } }.count
        let left = max(0, 16 - dead)
        if diodBoardNodes.count == 2 {
            diodBoardNodes[0].show(0x121 + left / 10)
            diodBoardNodes[1].show(0x121 + left % 10)
        }
    }

    /// v4.283: pang warnings + pending spawns, extracted from stageSpawn so boss
    /// stages tick them too (C: Boss1 Trans1 pair / transform pair never spawned).
    private func stepPending283() {
        guard let cfg = cfg else { return }
        for i in pangs.indices { pangs[i].t += 1; pangs[i].node.isHidden = pangs[i].t < 0; if pangs[i].t >= 0 { pangs[i].node.show(556 + pangs[i].t / 4) } }   // v4.154: EffectPang frame = base + t/4 (process file 0x578B0); v4.191: negative t = delayed warning
        pangs.removeAll { if $0.t > 28 { $0.node.removeFromParent(); return true }; return false }
        for i in pending.indices { pending[i].t -= 1 }
        for p in pending where p.t <= 0 {
            guard let k = cfg.enemies[p.cls], walkable(p.x, p.y) else { continue }
            let node = ActorNode(set: k.set)
            addChild(node)
            nextID += 1
            enemies.append(Enemy(id: nextID, kind: p.cls, node: node, state: Combat.State(hp: p.hp ?? Self.spawnHP(kind: p.cls, stage: stage, k: k)), x: p.x, y: p.y, strong: false))
            let sv = speeds(p.cls, p.sp); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
            enemies[enemies.count - 1].gem = p.gem   // v4.154: variant gem override (disk 59 Trans1 pair: 2)
            if p.cls == "Trans1" { enemies[enemies.count - 1].contactDmg = (p.hp ?? 40) >= 90 ? 5 : 4 }   // v4.228: variant dmg v1=5, v0/v2=4
            enemies[enemies.count - 1].tag = p.tag   // v4.156: ControlKey1Stage2 ambush pair marker
            enemies[enemies.count - 1].patrolLo = p.patrolLo; enemies[enemies.count - 1].patrolHi = p.patrolHi   // v4.170
            if p.respawn { respawnTimers.append((cls: p.cls, x: p.x, y: p.y, sp: p.sp, hp: p.hp, gem: p.gem, patrolLo: p.patrolLo, patrolHi: p.patrolHi, t: 15001)) }   // v4.170: ctor-created control, counter 0
            if p.hp != nil { GameLog.log("PENDING spawn \(p.cls) pos=(\(Int(p.x)),\(Int(sceneY(p.y)))) hp=\(p.hp!) gem=\(p.gem) stage=\(stage)") }
            if p.cls == "Motor" { motorTimers.append((x: p.x, y: p.y, t: 15001)); enemies[enemies.count - 1].mB7 = stage == "MAP004" ? 11 : 10 }   // v4.145: the event Motor also builds a ControlMotor (counter 0); v4.146: heavy-hit threshold follows the HP variant (spawnHP)
            initEnemyZ(enemies.count - 1)   // v4.180
        }
        pending.removeAll { $0.t <= 0 }
    }

    /// v4.283: immediate scripted spawn (ctor-time enemies). y is a map coordinate.
    private func spawnNow283(_ cls: String, _ x: CGFloat, _ mapY: CGFloat, _ sp: [Int]?, _ hp: Int?, _ gem: Int, _ tag: Int, para: Int = 0, diodType: Int = 0) {
        guard let k = cfg?.enemies[cls] else { return }
        let node = ActorNode(set: k.set); addChild(node); nextID += 1
        enemies.append(Enemy(id: nextID, kind: cls, node: node, state: Combat.State(hp: hp ?? Self.spawnHP(kind: cls, stage: stage, k: k)), x: x, y: sceneY(mapY), strong: false))
        let sv = speeds(cls, sp); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        enemies[enemies.count - 1].gem = gem
        enemies[enemies.count - 1].tag = tag
        enemies[enemies.count - 1].diodType = diodType   // v4.286
        enemies[enemies.count - 1].paraT = para * 2   // v4.286: para = spawn lift px; fall state 3 drops z 1 per 4 ticks
        if para > 0 { enemies[enemies.count - 1].lift = CGFloat(para) }
        initEnemyZ(enemies.count - 1)
        GameLog.log("SPAWN283 \(cls) pos=(\(Int(x)),\(Int(mapY))) hp=\(hp ?? -1) tag=\(tag) stage=\(stage)")
    }

    /// v4.283: queue a pang-warned wave spawn (exe counter 14975 -> enemy ~26 ticks later).
    private func queueWave283(_ cls: String, _ x: CGFloat, _ mapY: CGFloat, _ sp: [Int]?, _ hp: Int?, _ gem: Int, _ tag: Int, _ patrolLo: CGFloat = 0, _ patrolHi: CGFloat = 0) {
        pending.append((26, cls, x, sceneY(mapY), sp, hp, gem, tag, patrolLo, patrolHi, false))
        let n = ActorNode(set: "ITEM17"); n.show(556)
        n.position = CGPoint(x: x, y: sceneY(mapY)); n.zPosition = 2000 - sceneY(mapY)
        addChild(n); pangs.append((n, 0))
        GameLog.log("WAVE283 queue \(cls) pos=(\(Int(x)),\(Int(mapY))) tag=\(tag) stage=\(stage)")
    }

    /// v4.283 (A/B): MAP000 Control3/4Stage1 waves + MAP001 jail gem.
    /// Exe (file = symbols addr + 0x36600): createObjects0 builds Control3Stage1
    /// (ctor 0xB22F0, Disc1 (1830,1116) HP45) and Control4Stage1 (ctor 0xB2470,
    /// Stander1 trio) on MAP000, not MAP001 as the pack groups claim. Process
    /// 0xB2350: Disc clear -> Stander1 (1711,1146)/(1919,1158). Process 0xB24F0:
    /// trio down to <=1 -> Trans1 x3 (2164,1100)/(2198,1135)/(2192,1170) patrol
    /// 1100..1170; Trans clear -> Stander1 (2508,1116)/(2325,1180) + Trans1
    /// (2420,1160) patrol 1050..1170 + ItemDrink/ItemEnergy1 x2. Pit despawn
    /// counts as cleared (HQ-wave precedent); re-arms per stage load like the exe.
    private func stepWaves283() {
        stepEffectFx283()
        if stage == "MAP000" {
            if wave3State == 0, !enemies.contains(where: { $0.tag == 31 && !$0.dead }) {
                wave3State = 1
                queueWave283("Stander1", 1711, 1146, [128, 128], 40, 1, 36)
                queueWave283("Stander1", 1919, 1158, [150, 64], 40, 1, 36)
            }
            if wave4State == 0 {
                let trio = enemies.filter { $0.tag >= 32 && $0.tag <= 34 && !$0.dead }.count
                if trio <= 1 {
                    wave4State = 1
                    queueWave283("Trans1", 2164, 1100, [128, 64], 40, 2, 35, 1100, 1170)
                    queueWave283("Trans1", 2198, 1135, [128, 64], 40, 2, 35, 1100, 1170)
                    queueWave283("Trans1", 2192, 1170, [160, 96], 40, 2, 35, 1100, 1170)
                }
            } else if wave4State == 1, !enemies.contains(where: { $0.tag == 35 && !$0.dead }), !pending.contains(where: { $0.tag == 35 }) {
                wave4State = 2
                queueWave283("Stander1", 2508, 1116, [128, 128], 40, 1, 36)
                queueWave283("Stander1", 2325, 1180, [100, 64], 40, 1, 36)
                queueWave283("Trans1", 2420, 1160, [160, 96], 40, 2, 36, 1050, 1170)
                dropItem("ItemDrink", n: 1, x: 2420, y: sceneY(1160))
                dropItem("ItemEnergy1", n: 1, x: 2325, y: sceneY(1120))
                dropItem("ItemEnergy1", n: 1, x: 2305, y: sceneY(1180))
            }
        }
        if stage == "MAP001" {
            // v4.283 (B): Control2Stage1 process (file 0xB21A0) — both jail Tracers
            // dead and DS:0x7aca set -> EffectItem (867,1004) + value-10 Gem
            // (874,1004), flag cleared (persisted), Tracer respawn controls armed.
            if enemies.contains(where: { $0.tag == 30 && !$0.dead }) || pending.contains(where: { $0.tag == 30 }) { jailTracerSeen = true }
            else if jailTracerSeen, !jailGemDone {
                jailGemDone = true
                addGem(874, sceneY(1004), 10)
                let n = ActorNode(set: "ITEM17"); n.show(471)
                n.position = CGPoint(x: 867, y: sceneY(1009)); n.zPosition = 2000 - sceneY(1004)
                addChild(n); effectFx.append((n, 0, 867, sceneY(1009)))
                respawnTimers.append((cls: "Tracer1", x: 917, y: sceneY(988), sp: [128, 128], hp: 40, gem: 2, patrolLo: 0, patrolHi: 0, t: 15001))
                respawnTimers.append((cls: "Tracer1", x: 776, y: sceneY(1004), sp: [150, 64], hp: 40, gem: 2, patrolLo: 0, patrolHi: 0, t: 15001))
                autoSave()
                GameLog.log("JAILGEM drop pos=(874,1004) v=10 stage=MAP001")
            }
        }
    }

    /// v4.283 (B): EffectItem (ctor file 0x58800) — 12 ticks, ITEM17 frames
    /// 471x3,472x3,473x3,474x3, x offsets 0,0,0,-3x6,-7x3, drawn at y+5.
    private func stepEffectFx283() {
        guard !effectFx.isEmpty else { return }
        let frames = [471, 471, 471, 472, 472, 472, 473, 473, 473, 474, 474, 474]
        let offs: [CGFloat] = [0, 0, 0, -3, -3, -3, -3, -3, -3, -7, -7, -7]
        for i in effectFx.indices {
            effectFx[i].t += 1
            let t = effectFx[i].t
            if t < frames.count {
                effectFx[i].node.show(frames[t])
                effectFx[i].node.position = CGPoint(x: effectFx[i].x + offs[t], y: effectFx[i].y)
            }
        }
        effectFx.removeAll { if $0.t >= 12 { $0.node.removeFromParent(); return true }; return false }
    }

    /// v4.283 (F): Control1Boss3 (process file 0xDCE80) — corridor Roaches (tag 37)
    /// all spawned and dead -> Effect_GO (20,90) B3BACK 24 + Effect_GO_ARROW
    /// (40,90) frame 23, fixed-screen, accelerating right then bouncing/decaying.
    private func stepGoArrow283() {
        guard stage == "MAPBOSS3" else { return }
        if goArrowState == 0 {
            let spawned = stageSpawns.filter { $0.tag == 37 && $0.done }.count
            let total = stageSpawns.filter { $0.tag == 37 }.count
            guard total > 0, spawned == total, !enemies.contains(where: { $0.tag == 37 && !$0.dead }) else { return }
            goArrowState = 1; goArrowT = 0; goArrowX = 0; goArrowVX = 0
            for (frame, dx) in [(24, CGFloat(0)), (23, CGFloat(20))] {
                let n = ActorNode(set: "B3BACK"); n.showSprite(frame)
                n.position = CGPoint(x: -size.width / 2 + 20 + dx, y: size.height / 2 - 90)
                n.zPosition = 7000
                cam.addChild(n); goArrowNodes.append(n)
            }
            GameLog.log("GOARROW show stage=MAPBOSS3 roaches=\(total)")
            return
        }
        guard goArrowState == 1 else { return }
        goArrowT += 1
        if goArrowX < 260 { goArrowVX += 0.08; goArrowX += goArrowVX }   // exe accelerating slide
        else { goArrowX = 260 + CGFloat(abs((goArrowT / 6) % 12 - 6)) * 2 }   // bounce/decay cycles
        let goAlpha: CGFloat = goArrowT > 200 ? max(0, 1 - CGFloat(goArrowT - 200) / 30) : 1
        for (i, n) in goArrowNodes.enumerated() {
            let dx: CGFloat = i == 1 ? 20 : 0
            n.position.x = -size.width / 2 + 20 + goArrowX + dx
            n.alpha = goAlpha
        }
        if goArrowT > 230 {
            for n in goArrowNodes { n.removeFromParent() }; goArrowNodes = []
            goArrowState = 2
            GameLog.log("GOARROW done stage=MAPBOSS3")
        }
    }

    private func stageSpawn() {
        guard let cfg = cfg else { return }
        stepKey1Stage2()   // v4.156: ControlKey1Stage2 camera-trigger ambush (MAP002)
        // event groups (exe hard-coded waves): fire once when the player is near one of their spawn points,
        // then each enemy appears after its own delay (ticks = 15000 - ctor arg). Camera conditions not used.
        stepDiodControl()   // v4.228: MAP001 ControlKey2Stage1 timed Diod spawner
        if let groups = Self.eventGroups[stage] {
            for (gi, g) in groups.enumerated() where gi < eventDone.count && !eventDone[gi] {
                if g.ev == "Control2Stage2" { continue }   // v4.190: the arena waves are driven by stepArena, not the proximity event group
                if g.ev == "Control9Stage4" { continue }   // v4.191: the statue fight is driven by stepMap004HQ, not the proximity event group
                if g.ev == "Control3Stage1" || g.ev == "Control4Stage1" || g.ev == "Control5Stage1" { continue }   // v4.283 (A): MAP000 waves, hand-ported in stepWaves283; the pack assigns them to MAP001
                let near = g.spawns.contains { abs(CGFloat($0.x) - px) < max(300, size.width / 2 + 60) && abs(sceneY(CGFloat($0.y)) - py) < max(220, size.height / 2 + 60) }   // v4.214: no pop-in at the expanded edges
                guard near else { continue }
                eventDone[gi] = true
                var seenSpawn = Set<String>()
                for s in g.spawns {
                    // v4.228: Control1Stage3 lists each Trans1 twice (1P/2P branches) — 6 -> 3 in 1P.
                    if g.ev == "Control1Stage3" {
                        let k = "\(s.cls):\(s.x),\(s.y)"
                        if seenSpawn.contains(k) { continue }
                        seenSpawn.insert(k)
                    }
                    // v4.184: EnemyInfo index 0 in the exe ctor args = self-respawn chain.
                    // Control1Stage1's Trans1 (765,1124) and Control1Stage2's Condens pair
                    // (195/310,1209) carry index 0; every other event-group Trans1/Condens
                    // carries 2 or 3 (docs/analysis/event_spawns.json ctor stacks).
                    let chain = (g.ev == "Control1Stage1" && s.cls == "Trans1") || (g.ev == "Control1Stage2" && s.cls == "Condens")
                    if g.ev == "Control1Stage3" {
                        // v4.228: Control1Stage3 Trans1 args — variant 2 (HP 64, gem 3, dmg 4),
                        // speed 128/64, patrol band 800..950 (event_spawns.json ctor stack).
                        pending.append((s.delay, s.cls, CGFloat(s.x), sceneY(CGFloat(s.y)), [128, 64], 64, 3, 0, 800, 950, chain))
                    } else {
                        pending.append((s.delay, s.cls, CGFloat(s.x), sceneY(CGFloat(s.y)), s.sp, nil, 0, g.ev == "Control2Stage1" ? 30 : 0, 0, 0, chain))   // v4.283 (B): tag 30 = jail Tracer pair
                    }
                }
            }
        }
        stepPending283()
        // v4.145: Motor respawn timers (see motorTimers). The replacement is always variant 0 (HP 147):
        // the Motor-ctor-created ControlMotor passes variant byte 0, even for the MAP004 Motor.
        for i in motorTimers.indices {
            motorTimers[i].t -= 1
            guard motorTimers[i].t <= 0 else { continue }
            motorTimers[i].t = 15001
            let m = motorTimers[i]
            guard let k = cfg.enemies["Motor"], walkable(m.x, m.y) else { continue }
            let node = ActorNode(set: k.set)
            addChild(node)
            nextID += 1
            enemies.append(Enemy(id: nextID, kind: "Motor", node: node, state: Combat.State(hp: 147), x: m.x, y: m.y, strong: false))
            enemies[enemies.count - 1].s60 = 128; enemies[enemies.count - 1].s64 = 64   // Motor ctor hardcodes +0x60=128, +0x64=64
            initEnemyZ(enemies.count - 1)   // v4.180
            GameLog.log("MOTOR respawn stage=\(stage) pos=(\(Int(m.x)),\(Int(m.y))) hp=147")
        }
        // v4.170: Trans1/Condens respawn chain (see respawnTimers). Pang warning 26 ticks
        // before the replacement (counter 14975 -> 15001), same pending machinery.
        for i in respawnTimers.indices {
            respawnTimers[i].t -= 1
            let r = respawnTimers[i]
            if r.t == 26 {
                let n = ActorNode(set: "ITEM17"); n.show(556)
                n.position = CGPoint(x: r.x, y: r.y); n.zPosition = 2000 - r.y
                addChild(n); pangs.append((n, 0))
                GameLog.log("RESPAWN pang \(r.cls) pos=(\(Int(r.x)),\(Int(sceneY(r.y)))) stage=\(stage)")
            }
            if r.t <= 0 {
                pending.append((1, r.cls, r.x, r.y, r.sp, r.hp, r.gem, 0, r.patrolLo, r.patrolHi, true))
                GameLog.log("RESPAWN \(r.cls) pos=(\(Int(r.x)),\(Int(sceneY(r.y)))) hp=\(r.hp ?? -1) gem=\(r.gem) stage=\(stage)")
            }
        }
        respawnTimers.removeAll { $0.t <= 0 }
        for i in stageSpawns.indices where !stageSpawns[i].done {
            let s = stageSpawns[i]
            guard abs(s.x - px) < max(300, size.width / 2 + 60), abs(s.y - py) < max(200, size.height / 2 + 60), let k = cfg.enemies[s.cls] else { continue }   // v4.214
            stageSpawns[i].done = true
            let node = ActorNode(set: k.set)
            addChild(node)
            nextID += 1
            // v4.228: per-spawn ctor args (spawnArgs) — Trans1 variant0/speeds/patrol/range,
            // Stander1 strong flag, Nut1/Snow/Enter speeds, Chip1 patrol, Key2, Condens gem 0.
            let sa = Self.spawnArgs["\(stage):\(s.cls):\(Int(s.x)),\(Int(sceneY(s.y)))"]
            enemies.append(Enemy(id: nextID, kind: s.cls, node: node, state: Combat.State(hp: sa?.1 ?? Self.spawnHP(kind: s.cls, stage: stage, k: k)), x: s.x, y: s.y, strong: sa?.7 ?? false))
            let sv = speeds(s.cls, sa?.0 ?? s.sp); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
            if let sa = sa {
                enemies[enemies.count - 1].gem = sa.2
                enemies[enemies.count - 1].patrolLo = sa.3; enemies[enemies.count - 1].patrolHi = sa.4
                enemies[enemies.count - 1].rangeX = sa.5; enemies[enemies.count - 1].rangeY = sa.6
                enemies[enemies.count - 1].patrolXLo = sa.8; enemies[enemies.count - 1].patrolXHi = sa.9
                if s.cls == "Trans1" { enemies[enemies.count - 1].contactDmg = 4 }
            }
            enemies[enemies.count - 1].tag = s.tag   // v4.169: 2 = Stage6Control3 guard Snow
            if s.tag == 2 { enemies[enemies.count - 1].fr = 1571; node.facingLeft = (s.sp?.count ?? 0) > 2 && s.sp![2] == 1; node.show(1571) }
            if s.cls == "Motor" { enemies[enemies.count - 1].mB7 = stage == "MAP004" ? 11 : 10 }   // v4.146: heavy-hit threshold follows the HP variant (spawnHP)
            // v4.184: stage Trans1/Condens are built with EnemyInfo index 0 (createObjects
            // passes esi, zeroed at entry, e.g. file 0x514BE), so each ctor-creates its own
            // respawn control — arm the v4.170 chain timer. Event-spawned copies (tag 3,
            // e.g. Control2Stage2's Trans1 with index 2) do not chain.
            if (s.cls == "Trans1" || s.cls == "Condens") && s.tag != 3 {
                respawnTimers.append((cls: s.cls, x: s.x, y: s.y, sp: sa?.0 ?? s.sp, hp: sa?.1, gem: sa?.2 ?? 0, patrolLo: sa?.3 ?? 0, patrolHi: sa?.4 ?? 0, t: 15001))   // v4.228: replacement keeps variant/speeds/patrol
            }
            initEnemyZ(enemies.count - 1)   // v4.180
        }
    }

    /// Motor frame set (MOTORX, 1374 frames) for the hit-reaction z bounce (frame-record byte e[3]); the x velocity uses lunge().
    private static let motorFrames = Library.frameSet("MOTORX")

    /// Whether a Motor currently cannot be hit (exe +0x35 = 0): heavy reaction (7) throughout, medium (6) once the frame
    /// reaches 432 (t >= 36) or while airborne ([0xbb] — not ported: the port has no enemy falling). Light (5/0x11) stays hittable.
    private static func motorUnhittable(_ e: Enemy) -> Bool {
        guard e.kind == "Motor" else { return false }
        if e.fallT >= 0 { return true }   // v4.181: airborne (+0xbb)
        if e.bs == 7 { return true }
        if e.bs == 6, let f = e.fr, f >= 432 { return true }
        return false
    }

    // v4.199: general enemy hit reactions (exe setAttacked dispatch + process reaction
    // states), following the v4.146 Motor pattern. Evidence (file = symbols.json addr
    // + 0x36600): setAttacked Stander1 0x427F0, Tracer1 0x467E0, Disc1 0x503F0,
    // Nut1 0xCF360, Bolt1 0xD2790, SummonBolt 0xD5820, Piano 0x105990, Snow 0x1167E0,
    // Enter 0x1313A0, Trans1 0x49730, Roach 0x100710, Monitor 0x108820, Mouse
    // 0x11BC90, Condens 0xC7890, WalkBomb 0x118B80. Common shape: melee 0x32 / rocket
    // 0x4e -> light state (front/back by bl == facing byte +0x14), jump/run 0x28-0x2b
    // -> damage tiers, bomb/mine 0x4c/0x4d -> kind-specific state; hold +0x6e freezes
    // the reaction counter while the sprite shakes by +0x7a. Odd states (0x33/0x35/
    // 0x37) flip facing and fall into the even state, so the port flips at entry.
    // Frame bases/divisors below are the handler expressions (e.g. Stander1 0x34
    // handler file 0x41D87 frame 950+counter, +0x35 = 0, airborne; 0x36 file 0x40654
    // frame 163+counter; 0x4a file 0x40F5D frame 650+counter; light front is the word
    // table DS:0x1570, approximated by 75+counter/2). Durations are the handler exit /
    // landing counter thresholds where decoded, else the frame-sequence length.
    // Knockback uses the frame-record impulse (lunge, e[2]) on each new frame and the
    // z bounce (e[3]) for airborne tiers, like Motor; the exe DS velocity tables
    // (e.g. Stander1 medium DS:0x1AB4/0x1ADC) are not reproduced per kind.
    private struct ReactSpec {
        let t1: Int, t2: Int                 // jump/run damage tier thresholds
        let light: (Int, Int, Int)           // frame base, div, duration
        let back: (Int, Int, Int)?           // back-hit light variant, if distinct
        let med: (Int, Int, Int)
        let heavy: (Int, Int, Int)
        let bomb: (Int, Int, Int)
        let medUnhit: Bool, heavyUnhit: Bool, bombUnhit: Bool
        let sndLight: Int, sndMed: Int, sndHeavy: Int, sndBomb: Int
        let holdLight: Int, holdMed: Int, holdHeavy: Int, holdBomb: Int
    }
    private static let reactSpecs: [String: ReactSpec] = [
        // Stander1/Tracer1 share REGISTX reaction frames; thresholds differ (Stander1
        // 2/4, strong +0x89 6/10 handled at entry; Tracer1 3/5).
        "Stander1": ReactSpec(t1: 2, t2: 4, light: (75, 2, 29), back: (105, 1, 58), med: (950, 1, 20), heavy: (163, 1, 28), bomb: (650, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: true, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        "Tracer1": ReactSpec(t1: 3, t2: 5, light: (75, 2, 29), back: (105, 1, 58), med: (950, 1, 20), heavy: (163, 1, 28), bomb: (650, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: true, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        "Disc1": ReactSpec(t1: 2, t2: 4, light: (504, 2, 30), back: (1290, 1, 30), med: (854, 1, 20), heavy: (1073, 1, 28), bomb: (1200, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: true, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 10, holdBomb: 0),
        "Nut1": ReactSpec(t1: 7, t2: 10, light: (770, 2, 20), back: nil, med: (780, 1, 20), heavy: (960, 1, 28), bomb: (1190, 1, 24), medUnhit: false, heavyUnhit: true, bombUnhit: false, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        "Bolt1": ReactSpec(t1: 5, t2: 9, light: (380, 1, 30), back: nil, med: (410, 1, 30), heavy: (480, 1, 30), bomb: (1320, 1, 24), medUnhit: false, heavyUnhit: false, bombUnhit: false, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        "SummonBolt": ReactSpec(t1: 5, t2: 9, light: (380, 1, 30), back: nil, med: (410, 1, 30), heavy: (480, 1, 30), bomb: (1320, 1, 24), medUnhit: false, heavyUnhit: false, bombUnhit: false, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        // Piano sounds are 0x49/0x4a (PIANO1/PIANO2), thresholds 11/18.
        "Piano": ReactSpec(t1: 11, t2: 18, light: (601, 1, 13), back: nil, med: (614, 1, 20), heavy: (646, 1, 28), bomb: (1215, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: false, sndLight: 73, sndMed: 73, sndHeavy: 74, sndBomb: 73, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        // Snow heavy frame is 991 + counter % 27 (handler file 0x114AC6).
        "Snow": ReactSpec(t1: 10, t2: 13, light: (859, 1, 21), back: nil, med: (880, 1, 20), heavy: (991, 1, 28), bomb: (1385, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: false, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        "Enter": ReactSpec(t1: 11, t2: 18, light: (463, 1, 19), back: nil, med: (482, 1, 20), heavy: (552, 1, 28), bomb: (920, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: false, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 0),
        // Trans1 light/medium frames are byte tables (ActEnemyATTACKED1 112..123,
        // ATTACKED3LV1 126..132), approximated by base + t/2; bomb -> heavy state.
        // Thresholds are ctor variant fields +0x83/+0x87 (3/5, 7/10, 4/7), picked by
        // pre-hit HP at entry (the port stores no variant).
        "Trans1": ReactSpec(t1: 4, t2: 7, light: (112, 2, 22), back: nil, med: (126, 2, 41), heavy: (398, 1, 20), bomb: (398, 1, 20), medUnhit: false, heavyUnhit: true, bombUnhit: true, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 8, holdBomb: 8),
        // Roach: single threshold 7, all sounds 0x53 (ROAHIT); bomb -> medium state,
        // rocket -> state 0x0a/0x0b frame 282+counter (setAttacked file 0x10077E).
        "Roach": ReactSpec(t1: 7, t2: 7, light: (838, 1, 16), back: (282, 1, 16), med: (291, 1, 24), heavy: (291, 1, 24), bomb: (291, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: true, sndLight: 83, sndMed: 83, sndHeavy: 83, sndBomb: 83, holdLight: 4, holdMed: 10, holdHeavy: 10, holdBomb: 8),
        // Monitor: single threshold 10; bomb -> medium state. Melee refunds dmg/2 HP
        // in setAttacked (file 0x108862), applied at entry below.
        "Monitor": ReactSpec(t1: 10, t2: 10, light: (574, 1, 17), back: nil, med: (591, 1, 24), heavy: (591, 1, 24), bomb: (591, 1, 24), medUnhit: true, heavyUnhit: true, bombUnhit: true, sndLight: 4, sndMed: 6, sndHeavy: 6, sndBomb: 4, holdLight: 4, holdMed: 12, holdHeavy: 12, holdBomb: 8),
    ]

    /// v4.199: whether a general enemy in a hit reaction currently cannot be hit
    /// (exe +0x35 = 0/4 in the reaction handler).
    private static func reactUnhittable(_ e: Enemy) -> Bool {
        if e.kind == "WalkBomb" && [5, 6, 9, 10].contains(e.bs) { return true }   // v4.286: fuse/roll/explode +0x35 = 4
        return e.react != 0 && e.reactUnhitFrom >= 0 && e.reactT >= e.reactUnhitFrom
    }

    /// v4.199: enter a general hit reaction for a surviving hit; returns the exe hit
    /// sound id, or nil when the kind/attack type has no ported reaction (caller keeps
    /// the generic stun). Mouse/Condens/WalkBomb have Motor-like own state sets.
    private func enemyHitReaction(_ i: Int, attackType: Int, dmg: Int, attackerFacingLeft: Bool) -> Int? {
        let kind = enemies[i].kind
        let backHit = enemies[i].node.facingLeft == (px > enemies[i].x)
        func enter(state: Int, base: Int, div: Int, mod: Int, dur: Int, hold: Int, shake: Int, unhitFrom: Int, air: Bool, snd: Int) -> Int {
            enemies[i].react = state; enemies[i].reactT = 0; enemies[i].reactDur = dur
            enemies[i].reactBase = base; enemies[i].reactDiv = div; enemies[i].reactMod = mod
            enemies[i].reactUnhitFrom = unhitFrom; enemies[i].reactAir = air; enemies[i].reactRoll = 0
            enemies[i].stun = 0; enemies[i].kbVX = 0; enemies[i].lift = 0
            enemies[i].mHold = hold; enemies[i].m7a = shake
            if enemies[i].bs >= 10 || enemies[i].bs == 1 { enemies[i].bs = 0; enemies[i].bt = 0 }   // interrupt the current attack
            enemies[i].fr = base
            reactImpulse(i)
            return snd
        }
        switch kind {
        case "Mouse":
            // setAttacked file 0x11BC90; handlers file 0x11A450 (5), 0x11A8CC (0x11),
            // 0x11A5A8 (6, unhittable once +0xb2 sets — approximated from t 32),
            // 0x11A6EA (7, unhittable, z bounce).
            switch attackType {
            case 0x32, 0x49:
                return backHit ? enter(state: 0x11, base: 1170, div: 2, mod: 16, dur: 32, hold: attackType == 0x32 ? 4 : 0, shake: 1, unhitFrom: -1, air: false, snd: 4)
                               : enter(state: 5, base: 731, div: 2, mod: 9, dur: 18, hold: attackType == 0x32 ? 4 : 0, shake: 1, unhitFrom: -1, air: false, snd: 4)
            case 0x4c, 0x4d, 0x4f, 0x46, 0x47, 0x30:   // v4.227 heavy types ride the bomb/airborne branch
                enemies[i].node.facingLeft = px < enemies[i].x
                return enter(state: 6, base: 750, div: 2, mod: 32, dur: 64, hold: 8, shake: 2, unhitFrom: 32, air: false, snd: 4)
            case 0x28...0x2b:
                if dmg < 10 {
                    return backHit ? enter(state: 0x11, base: 1170, div: 2, mod: 16, dur: 32, hold: 4, shake: 1, unhitFrom: -1, air: false, snd: 4)
                                   : enter(state: 5, base: 731, div: 2, mod: 9, dur: 18, hold: 4, shake: 1, unhitFrom: -1, air: false, snd: 4)
                }
                enemies[i].node.facingLeft = px < enemies[i].x
                if dmg < 15 { return enter(state: 6, base: 750, div: 2, mod: 32, dur: 64, hold: 8, shake: 2, unhitFrom: 32, air: false, snd: 5) }
                return enter(state: 7, base: 791, div: 2, mod: 85, dur: 170, hold: 8, shake: 2, unhitFrom: 0, air: true, snd: 6)
            default: return nil
            }
        case "Condens":
            // setAttacked file 0xC7890; handlers file 0xC6099 (4), 0xC7220 (5),
            // 0xC6505 (6, unhittable, z bounce). All turn to face the player.
            enemies[i].node.facingLeft = px < enemies[i].x
            switch attackType {
            case 0x32, 0x49:
                return enter(state: 4, base: 170, div: 2, mod: 25, dur: 50, hold: 4, shake: 1, unhitFrom: -1, air: false, snd: 4)
            case 0x4c, 0x4d, 0x4f, 0x46, 0x47, 0x30:   // v4.227 heavy types ride the bomb/airborne branch
                return enter(state: 5, base: 196, div: 1, mod: 99, dur: 99, hold: 8, shake: 2, unhitFrom: 20, air: false, snd: 4)
            case 0x28...0x2b:
                if dmg < 3 { return enter(state: 4, base: 170, div: 2, mod: 25, dur: 50, hold: 4, shake: 1, unhitFrom: -1, air: false, snd: 4) }
                if dmg < 4 { return enter(state: 5, base: 196, div: 1, mod: 99, dur: 99, hold: 8, shake: 2, unhitFrom: 20, air: false, snd: 5) }
                return enter(state: 6, base: 296, div: 1, mod: 84, dur: 84, hold: 8, shake: 2, unhitFrom: 0, air: true, snd: 6)
            default: return nil
            }
        case "WalkBomb":
            // v4.286: WalkBomb::setAttacked (VA 0xF2580) subtracts no HP. Non-grown
            // (growth offset < 0x28f): every hit queues state 7 (bounce), whose end
            // advances growth. Grown: jump/run types 0x28..0x2b or dmg > 6 queue
            // state 9 (roll); dmg <= 6 queues state 10 (explode, hold 4, shake 2).
            // Facing flips by attacker side; effect 6 / sound 6.
            enemies[i].node.facingLeft = px > enemies[i].x   // roll/bounce away from the attacker
            enemies[i].stun = 0; enemies[i].kbVX = 0; enemies[i].react = 0
            if enemies[i].wbStage < 3 {
                enemies[i].bs = 7; enemies[i].bt = 0; enemies[i].mHold = 0; enemies[i].m7a = 0
                GameLog.log("WALKBOMB hit stage=\(enemies[i].wbStage) type=\(attackType) dmg=\(dmg) -> bounce/grow pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
            } else if (0x28...0x2b).contains(attackType) || dmg > 6 {
                enemies[i].bs = 9; enemies[i].bt = 0; enemies[i].wbBounce = 9; enemies[i].wbGrav = 0
                enemies[i].mHold = 0; enemies[i].m7a = 0
                GameLog.log("WALKBOMB hit grown type=\(attackType) dmg=\(dmg) -> roll")
            } else {
                enemies[i].bs = 10; enemies[i].bt = 0; enemies[i].mHold = 4; enemies[i].m7a = 2
                GameLog.log("WALKBOMB hit grown type=\(attackType) dmg=\(dmg) -> explode")
            }
            return 6
        default:
            break
        }
        guard let spec = Self.reactSpecs[kind] else { return nil }
        var t1 = spec.t1, t2 = spec.t2
        if kind == "Stander1" && enemies[i].strong { t1 = 6; t2 = 10 }
        if kind == "Trans1" {
            let preHP = enemies[i].state.hp + dmg
            if preHP >= 80 { t1 = 7; t2 = 10 } else if preHP <= 45 { t1 = 3; t2 = 5 }
        }
        func tier(_ s: Int, _ f: (Int, Int, Int), hold: Int, shake: Int, unhit: Bool, air: Bool, snd: Int) -> Int {
            enter(state: s, base: f.0, div: f.1, mod: kind == "Snow" && s == 0x36 ? 27 : 0, dur: f.2, hold: hold, shake: shake, unhitFrom: unhit ? 0 : -1, air: air, snd: snd)
        }
        switch attackType {
        case 0x32, 0x49:
            if kind == "Monitor" && attackType == 0x32 { enemies[i].state.hp += dmg / 2 }   // setAttacked file 0x108862: net melee damage is dmg/2
            if kind == "Roach" && attackType == 0x49 {
                if backHit { enemies[i].node.facingLeft.toggle() }
                return tier(0x0a, spec.back ?? spec.light, hold: 0, shake: 1, unhit: false, air: false, snd: spec.sndLight)
            }
            if backHit, let b = spec.back { return tier(0x33, b, hold: spec.holdLight, shake: 1, unhit: false, air: false, snd: spec.sndLight) }
            if backHit { enemies[i].node.facingLeft.toggle() }   // odd state flips facing into the even state
            return tier(0x32, spec.light, hold: spec.holdLight, shake: 1, unhit: false, air: false, snd: spec.sndLight)
        case 0x4c, 0x4d, 0x4f, 0x46, 0x47, 0x30:   // v4.227 heavy types ride the bomb/airborne branch
            if backHit { enemies[i].node.facingLeft.toggle() }
            return tier(0x4a, spec.bomb, hold: spec.holdBomb, shake: 2, unhit: spec.bombUnhit, air: true, snd: spec.sndBomb)
        case 0x28...0x2b:
            if backHit { enemies[i].node.facingLeft.toggle() }
            if dmg < t1 {
                // Airborne light tier becomes medium in the exe (e.g. Stander1 file
                // 0x4293B: +0x40 == 1 -> 0x34/0x35); the port enemy is grounded here.
                return tier(0x32, spec.light, hold: 0, shake: 1, unhit: false, air: false, snd: spec.sndLight)
            }
            if dmg < t2 { return tier(0x34, spec.med, hold: spec.holdMed, shake: 2, unhit: spec.medUnhit, air: true, snd: spec.sndMed) }
            return tier(0x36, spec.heavy, hold: spec.holdHeavy, shake: 2, unhit: spec.heavyUnhit, air: true, snd: spec.sndHeavy)
        default:
            return nil
        }
    }

    /// v4.199: frame-record impulse for a general reaction (x velocity e[2] via
    /// lunge on each new frame; z bounce e[3] for airborne tiers, like Motor heavy).
    private func reactImpulse(_ i: Int) {
        guard let f = enemies[i].fr else { return }
        lunge(i, frame: f)
        if enemies[i].reactAir, let k = cfg?.enemies[enemies[i].kind], let fs = Library.frameSet(k.set),
           f >= 0, f < fs.frames.count, let e = fs.frames[f].e, e.count > 3, e[3] != 0 {
            let z = e[3] > 127 ? e[3] - 256 : e[3]
            enemies[i].lift = max(0, enemies[i].lift - CGFloat(z))
        }
    }

    /// v4.199: step a general hit reaction. Hold freezes the counter (shake in the
    /// node-position loop); grounded tiers check canFall every tick and airborne
    /// tiers at the end (landing resumes the reaction, v4.181 overlay). WalkBomb
    /// state 9 rolls away and body-checks the player for 13 (state 10 scanAttack
    /// in the exe, file 0x118731; port: contact during the roll explodes it).
    private func stepEnemyReaction(_ i: Int) {
        let t = enemies[i].reactT
        var f = enemies[i].reactBase + t / max(1, enemies[i].reactDiv)
        if enemies[i].reactMod > 0 { f = enemies[i].reactBase + (t / max(1, enemies[i].reactDiv)) % enemies[i].reactMod }
        if enemies[i].fr != f { enemies[i].fr = f; reactImpulse(i) }
        if t >= enemies[i].reactDur {
            let air = enemies[i].reactAir
            enemies[i].react = 0; enemies[i].reactT = 0; enemies[i].fr = nil
            enemies[i].lift = 0; enemies[i].mHold = 0; enemies[i].m7a = 0; enemies[i].reactRoll = 0
            if enemies[i].kind == "Piano" { enemies[i].bs = 0x1E; enemies[i].bt = 0 }
            if air { maybeStartGenericFall(i) }
            return
        }
        if !enemies[i].reactAir && enemies[i].lift == 0 && Self.fallKinds.contains(enemies[i].kind) && enemyCanFall(i) {
            startEnemyFall(i, ret: enemies[i].react, vx: 0); return
        }
        if enemies[i].mHold > 0 { enemies[i].mHold -= 1 } else { enemies[i].reactT += 1 }
    }

    /// Motor::setAttacked (file 0xD9840): picks the hit reaction from the attack type and damage, and returns the exe's
    /// hit sound (playSoundStereo 4/5/6 = HITS/HITM/HITB), or nil when the attack type has no Motor reaction (0x30/0x4f,
    /// unused by the port) — then the caller keeps the generic stun/knockback. The caller only calls this for a surviving
    /// hit (a killing hit goes to death state 0x51 instead, handled by the caller's dead branch).
    /// - Attack types 0x32 (Attack1/2/3) and 0x4e (rocket) -> light, sound 4.
    /// - Attack types 0x4c/0x4d (bomb/mine) -> state 6 (medium), sound 4.
    /// - Attack types 0x28..0x2b (jump/run) -> tiers by damage: < 7 (+0xb3) light, < +0xb7 medium (sound 5), >= +0xb7 heavy (sound 6).
    /// Light is state 0x11 when the Motor faces away from the player (back hit: facingLeft == player on the right) and
    /// state 5 when it faces the player (front hit). Medium/heavy turn the Motor to face the player. The pending state
    /// (+0x41) is applied here at once (the exe applies it at the end of the walk tick); bs/bt start at 0 and the base
    /// frame's impulse is applied immediately (the exe's first reaction tick, [0xad] = -1, treats the base frame as new).
    /// Hold [0x6e] / shake [0x7a]: 4/1 light, 8/2 medium/heavy. The generic stun is cleared (the reaction replaces it).
    private func motorHitReaction(_ i: Int, attackType: Int, dmg: Int) -> String? {
        var state = 0
        var snd = "HITS"
        switch attackType {
        case 0x4f, 0x46, 0x47, 0x30:   // v4.227 Final/catch heavy types
            state = 7; snd = "HITB"
        case 0x32, 0x49:
            let backHit = enemies[i].node.facingLeft == (px > enemies[i].x)
            state = backHit ? 0x11 : 5
            snd = "HITS"
        case 0x4c, 0x4d:
            state = 6
            snd = "HITS"
        case 0x28...0x2b:
            if dmg < 7 {
                let backHit = enemies[i].node.facingLeft == (px > enemies[i].x)
                state = backHit ? 0x11 : 5
                snd = "HITS"
            } else if dmg < enemies[i].mB7 {
                state = 6
                snd = "HITM"
            } else {
                state = 7
                snd = "HITB"
            }
        default:
            return nil
        }
        if state == 6 || state == 7 { enemies[i].node.facingLeft = px < enemies[i].x }   // face the player
        enemies[i].bs = state; enemies[i].bt = 0; enemies[i].stun = 0; enemies[i].lift = 0
        enemies[i].mHold = (state == 5 || state == 0x11) ? 4 : 8
        enemies[i].m7a = (state == 5 || state == 0x11) ? 1 : 2
        enemies[i].fr = Self.motorReactionFrame(state: state, t: 0)
        motorReactionImpulse(i)
        return snd
    }

    /// Frame for a Motor reaction state at tick t (Motor::process, file 0xD7240):
    /// 5: 372 + t/2 % 23 (45 ticks); 0x11: 960 + t/2 % 17 (33 ticks); 6: 396 + t % 108 (107 ticks); 7: 1281 + t/2 % 93 (185 ticks).
    private static func motorReactionFrame(state: Int, t: Int) -> Int {
        switch state {
        case 5: return 372 + (t / 2 % 23)
        case 6: return 396 + (t % 108)
        case 7: return 1281 + (t / 2 % 93)
        case 0x11: return 960 + (t / 2 % 17)
        default: return 0
        }
    }

    /// Duration (ticks) of a Motor reaction state: the exe's exit threshold on t (5: 45, 6: 107, 7: 185, 0x11: 33).
    private static func motorReactionDuration(state: Int) -> Int {
        switch state {
        case 5: return 45
        case 6: return 107
        case 7: return 185
        case 0x11: return 33
        default: return 0
        }
    }

    /// Applies the current reaction frame's impulse (Motor::process frame-record reads): the x velocity (MOTORX e[2],
    /// via lunge(), mirrored when facing left) on a new frame — odd frames only for states 5/0x11 — and, for heavy (7)
    /// and death (0x51, whose frames 1281..1333 are the same sequence's first 53 frames), the z bounce
    /// (e[3]: lift -= byte, peaking at +29 and returning to 0 by frame 1299).
    private func motorReactionImpulse(_ i: Int) {
        guard let f = enemies[i].fr else { return }
        let oddOnly = enemies[i].bs == 5 || enemies[i].bs == 0x11
        if !(oddOnly && f % 2 == 0) { lunge(i, frame: f) }
        if enemies[i].bs == 7 || enemies[i].bs == 0x51, let fs = Self.motorFrames, f >= 0, f < fs.frames.count,
           let e = fs.frames[f].e, e.count > 3, e[3] != 0 {
            let z = e[3] > 127 ? e[3] - 256 : e[3]
            enemies[i].lift = max(0, enemies[i].lift - CGFloat(z))
        }
    }

    /// Motor hit reactions (Motor::process, file 0xD7240). While bs is 5/6/7/0x11 the Motor plays the reaction frames,
    /// moves by the frame-record velocity, and — for heavy (7) — bounces on the frame-record z delta. The hold counter
    /// (mHold, exe +0x6e) freezes the state tick t (the walk tail's t++ is cancelled) while the sprite shakes (see the
    /// node-position loop). Ends at the exe duration -> bs=0 (back to the generic chase, state 0x0a in the exe).
    /// canFall -> state 0x0b (falling) is ported in v4.181 (see startEnemyFall): light/medium
    /// check every tick once grounded, heavy at frame 1298 with the +-2 px/tick drift;
    /// otherwise frame 1298 quakes (type 1, v4.151).
    private func stepMotorReaction(_ i: Int) {
        let bs = enemies[i].bs
        guard bs == 5 || bs == 6 || bs == 7 || bs == 0x11 else { enemies[i].bs = 0; enemies[i].fr = nil; return }
        let f = Self.motorReactionFrame(state: bs, t: enemies[i].bt)
        let isNew = enemies[i].fr != f
        enemies[i].fr = f
        if isNew {
            motorReactionImpulse(i)
            if bs == 7 && f == 1298 {
                if enemyCanFall(i) { startEnemyFall(i, ret: 7, vx: enemies[i].node.facingLeft ? 2 : -2); return }   // v4.181
                startQuake(1)   // v4.151: heavy reaction lands at frame 1298 (Motor::process, file 0xD7240)
            }
        }
        if (bs == 5 || bs == 6 || bs == 0x11) && enemies[i].lift == 0 && enemyCanFall(i) {   // v4.181: state-tail canFall
            startEnemyFall(i, ret: bs, vx: 0); return
        }
        // exe: the exit check uses t before the walk tail's t++; the hold freezes t (t-- cancels t++).
        if enemies[i].bt >= Self.motorReactionDuration(state: bs) {
            enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].fr = nil; enemies[i].lift = 0; enemies[i].mHold = 0; enemies[i].m7a = 0
            return
        }
        if enemies[i].mHold > 0 { enemies[i].mHold -= 1 } else { enemies[i].bt += 1 }
    }

    /// Enemy death. Generic enemies: 12-tick fade, ENEMYDIE + gems at once (port convention).
    /// Motor: the exe death state 0x51 (see startMotorDeath) — the sound and gems are deferred to the
    /// end of the ~114-tick animation, so nothing is taken here.
    private func killEnemy(_ i: Int) {
        if enemies[i].kind == "Boss1" {
            // v4.229: death state 0x51 (frame 1761+t, cap 1813) in stepBoss1;
            // remaining Trans1 are killed, BossEndControl (file 0xABBE0)
            // poses the player and spawns the value-10 gem / ItemEnergy2.
            // No generic drop, no 240-tick timer. Guarded so thunder/bomb
            // paths that reach here without a reaction enter it once.
            guard enemies[i].bState != 0x51 else { return }
            enemies[i].bState = 0x51; enemies[i].bTick = 0; enemies[i].bs = 0; enemies[i].bt = 0
            enemies[i].stun = 0; enemies[i].react = 0; enemies[i].lift = 0
            enemies[i].fr = 1761
            for j in enemies.indices where enemies[j].kind == "Trans1" && !enemies[j].dead {
                enemies[j].dead = true; enemies[j].dying = 12
            }
            bossEndPhase = 1; bossEndT = 0; victoryLock = true; bossClearTimer = max(bossClearTimer, 1)
            GameLog.log("BOSS1 death state 0x51, Trans1 cleared, victory pose locked")
            return
        }
        if enemies[i].kind == "MotorBoss" {
            // v4.171: HP <= 0 does not kill the boss node. The process tail (file
            // 0xE7362) routes it through reaction 52/53 -> 29 (fly home) -> 27 -> 26,
            // then ControlMotorBoss runs the end dialog and the SpecialKey exit; the
            // node is only removed once the key is taken (see the MAPBOSS2 clear
            // branch). Gems/energy come from state 81, not a generic drop.
            if ![25, 26, 27, 28, 29, 52, 53, 81].contains(enemies[i].bState) {
                enemies[i].bState = 52; enemies[i].bTick = 0   // v4.229: thunder path has no reaction call; route into the death chain
            }
            GameLog.log("BOSS2 hp<=0 state=\(enemies[i].bState) pos=(\(Int(enemies[i].x)),\(Int(mapH - enemies[i].y)))")
            return
        }
        if enemies[i].kind == "Cooler" {
            // v4.172: death state 4 (file 0xE1E00) runs in stepCoolers: quake, pangs,
            // sounds, then the node is removed. No gem drop in the exe.
            if enemies[i].bState != 4 { enemies[i].bState = 4; enemies[i].bTick = 0 }   // v4.229: thunder path
            GameLog.log("BOSS3 cooler destroyed pos=(\(Int(enemies[i].x)),\(Int(mapH - enemies[i].y)))")
            return
        }
        if enemies[i].kind == "Megatron" {
            // v4.229: death chain 118 -> 119 -> 116 -> 120 in stepMegatron;
            // NO gem drop (ItemEnergy2 + SpecialKey only).
            if ![116, 118, 119, 120].contains(enemies[i].bState) {
                enemies[i].bState = 118; enemies[i].bTick = 0   // v4.229: thunder path has no reaction call
            }
            bossClearTimer = max(bossClearTimer, 1)
            GameLog.log("BOSS4 hp<=0 death state 118")
            return
        }
        if enemies[i].kind == "Motor" { startMotorDeath(i); return }
        enemies[i].dead = true; enemies[i].dying = 12; Sfx.play("ENEMYDIE"); explodeIfBomb(i); dropGems(i)   // v4.225: invented score system removed (no HUD showed it since v4.223)
    }

    /// Motor death entry (Motor::setAttacked, file 0xD9840, killing hit): pending state 0x51, hold [0x6e]=8,
    /// shake [0x7a]=2, sound 6 (HITB). The death then plays frames 1281+(t/2%53) for ~114 ticks and only at
    /// t>=105 plays ENEMYDIE (41), spawns EffectEnemyDie and drops the gems/items (processItemCreate) —
    /// so unlike other enemies the Motor drops nothing at the killing hit.
    private func startMotorDeath(_ i: Int) {
        enemies[i].dead = true
        enemies[i].dying = 114   // 8 hold ticks + 106 (t=0..105); the end actions fire when this hits 0
        enemies[i].anim = 0      // death tick t (frame = 1281 + (t/2 % 53))
        enemies[i].bs = 0x51
        enemies[i].bt = 0
        enemies[i].fr = 1281
        enemies[i].lift = 0
        enemies[i].mHold = 8
        enemies[i].m7a = 2
        Sfx.play("HITB")
    }

    /// Motor death animation (Motor::process state 0x51, file 0xD8F6F). Frames 1281+(t/2%53) — the first 53
    /// frames of the heavy-reaction sequence — unhittable (+0x35=0; the port's hit tests already skip dead
    /// enemies), hold [0x6e] freezes the frame counter while the sprite shakes (see the node-position loop),
    /// and each new frame applies the MOTORX frame-record impulse (x velocity via lunge, z bounce from e[3]:
    /// lift peaks +29, back to 0 by frame 1299). At frame >= 1293 the exe settles the height (setCurHeight);
    /// at frame >= 1298 it falls (canFall -> state 0x0b return 0x51, v4.181; landing resumes the
    /// death, falling off-screen deletes it without gems) or quakes (EffectQuake type 1, v4.151).
    /// At t>=105 (dying 0) it plays ENEMYDIE (41), spawns
    /// EffectEnemyDie (see playMotorDieEffect) and drops the gems/items (processItemCreate), then despawns.
    private func stepMotorDeath(_ i: Int) {
        enemies[i].dying -= 1
        if enemies[i].dying <= 0 {
            Sfx.play("ENEMYDIE")
            playMotorDieEffect(at: CGPoint(x: enemies[i].x, y: enemies[i].y + enemies[i].lift))
            dropGems(i)
            return
        }
        if enemies[i].mHold > 0 {
            enemies[i].mHold -= 1
            enemies[i].fr = 1281
            return
        }
        let f = 1281 + (enemies[i].anim / 2 % 53)
        if enemies[i].fr != f {
            enemies[i].fr = f
            motorReactionImpulse(i)   // new-frame impulse: x velocity + z bounce (bs 0x51, see below)
            if f == 1298 {
                if enemyCanFall(i) { startEnemyFall(i, ret: 0x51, vx: enemies[i].node.facingLeft ? 2 : -2); return }   // v4.181
                startQuake(1)   // v4.151: death lands at frame 1298 (Motor::process state 0x51, file 0xD8F6F)
            }
        }
        enemies[i].anim += 1
    }

    /// v4.286: WalkBomb growth state machine (process VA 0xF1890, ctor VA
    /// 0xF1030, calcAccel VA 0xF1260, scanTouch VA 0xF1510, setAttacked VA
    /// 0xF2580, scanAttack VA 0xF2600). Growth offset +0xa0 stages
    /// 0/214/429/655; walk frame offset+75+t%20, pose offset+41+t (state 1),
    /// jump offset+96+t (2), landing offset+137+t (4), hit bounce
    /// offset+200+t/2 (7), thunder pose offset+41+t%33 (0x4a, >100 ticks),
    /// roll 802+t%12 (9), growth fuses 815+t (5) / 893+t (6), both >76 ticks
    /// with the effect at t=45. Completing state 7/0x49 advances growth:
    /// stage 0->fuse5->1, 1->fuse6->2, 2->3 directly (pose, no fuse). Fuse
    /// completion scales speeds (s/5)*4 and resets accel to neutral 35/35.
    /// Boxes by stage: hw 4/10/16/16, h 12/24/36/36, depth 2/8/8/8.
    /// scanTouch: exact-z body overlap; non-grown deals 3 and bounces into
    /// growth, grown explodes. Explosion (state 10): player |dx|<50,
    /// |dy|<25, player z in (bomb z-20, bomb z+30), damage 13; enemies in
    /// the same area take 13 (type 0); gems 2 via killEnemy/dropGems.
    private func walkBombBox286(_ stage: Int) -> (hw: CGFloat, h: CGFloat, depth: CGFloat) {
        switch stage {
        case 0: return (4, 12, 2)
        case 1: return (10, 24, 8)
        default: return (16, 36, 8)
        }
    }

    private func walkBombExplode286(_ i: Int) {
        let bx = enemies[i].x, by = enemies[i].y, bz = enemies[i].eZ
        sfxAt(71, x: bx, throttle: 20)   // GROWBOMB
        // Enemy area damage 13 (scanAttack VA 0xF2600), excluding itself.
        for j in enemies.indices where j != i && !enemies[j].dead && enemies[j].fallT < 0 && !Self.reactUnhittable(enemies[j]) {
            let b = box(enemies[j].kind)
            guard abs(enemies[j].x - bx) < b.hw + 30, abs(enemies[j].y - by) < b.depth + 17,
                  abs(enemies[j].eZ - bz) < 30 else { continue }
            var st = enemies[j].state
            _ = Combat.hit(enemy: enemies[j].kind, state: &st, damage: 13, attackType: 0, rng: &rng)
            enemies[j].state = st
            enemies[j].node.flash()
            if st.hp > 0, enemies[j].kind == "WalkBomb" {
                _ = enemyHitReaction(j, attackType: 0, dmg: 13, attackerFacingLeft: bx < enemies[j].x)
            } else if st.hp > 0 {
                enemies[j].stun = max(enemies[j].stun, 10)
            }
            if st.hp <= 0 { killEnemy(j) }
        }
        let pzAbs = CGFloat(floorH(px, py)) + pz
        if abs(px - bx) < 50 && abs(py - by) < 25 && pzAbs > bz - 20 && pzAbs < bz + 30
            && invuln == 0 && godTimer == 0 && !playerDead {
            hurtPlayer(13, fromX: bx)
        }
        enemies[i].state.hp = 0
        killEnemy(i)   // generic death: ENEMYDIE, gems 2 / item cascade (whitelist)
        GameLog.log("WALKBOMB explode stage=\(enemies[i].wbStage) pos=(\(Int(bx)),\(Int(sceneY(by))))")
    }

    private func stepWalkBomb286(_ i: Int, dx: CGFloat, dy: CGFloat) {
        let off = [0, 214, 429, 655][enemies[i].wbStage]
        let t = enemies[i].bt
        func setState(_ s: Int) { enemies[i].bs = s; enemies[i].bt = 0 }
        func frameByte(_ idx: Int) -> Int {
            guard let f = enemies[i].fr, let k = cfg?.enemies["WalkBomb"],
                  let fs = Library.frameSet(k.set), f >= 0, f < fs.frames.count,
                  let e = fs.frames[f].e, e.count > idx else { return 0 }
            return e[idx] > 127 ? e[idx] - 256 : e[idx]
        }
        func growAdvance() {
            // End of state 7 / 0x49 (process VA 0xF1890 growth branch).
            switch enemies[i].wbStage {
            case 0: setState(5)
            case 1: setState(6)
            case 2:
                enemies[i].wbStage = 3
                enemies[i].half = 16
                setState(1)   // final growth: pose, then walk (no fuse)
                GameLog.log("WALKBOMB grown stage=3 pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
            default: setState(0x1e)
            }
            enemies[i].lift = 0
        }
        func fuseDone(_ next: Int) {
            enemies[i].wbStage = next
            enemies[i].s60 = (enemies[i].s60 / 5) * 4
            enemies[i].s64 = (enemies[i].s64 / 5) * 4
            enemies[i].wbAccelX = 35; enemies[i].wbAccelY = 35
            enemies[i].half = next == 1 ? 10 : 16
            setState(0x1e)
            GameLog.log("WALKBOMB fuse done stage=\(next) s60=\(enemies[i].s60) s64=\(enemies[i].s64) pos=(\(Int(enemies[i].x)),\(Int(sceneY(enemies[i].y))))")
        }
        if enemies[i].mHold > 0 { enemies[i].mHold -= 1 }
        switch enemies[i].bs {
        case 0x1e:   // walk: scanTouch first, then calcAccel chase
            enemies[i].fr = off + 75 + t % 20
            enemies[i].lift = 0
            let b = walkBombBox286(enemies[i].wbStage)
            let pzAbs = CGFloat(floorH(px, py)) + pz
            if abs(dx) < b.hw + 8 && abs(dy) < b.depth + 8 && abs(pzAbs - enemies[i].eZ) < 6
                && invuln == 0 && godTimer == 0 && !playerDead {
                sfxAt(70, x: enemies[i].x, throttle: 20)   // TOUCHBOM
                if enemies[i].wbStage >= 3 {
                    setState(10); enemies[i].mHold = 4; enemies[i].m7a = 2
                } else {
                    hurtPlayer(3, fromX: enemies[i].x)   // scanTouch damage 3 (2/3 scale inside)
                    enemies[i].node.facingLeft = px > enemies[i].x
                    setState(7)
                }
                break
            }
            if Int.random(in: 0..<128, using: &rng) == 0 { setState(1); break }   // random pose
            let offsets: [(CGFloat, CGFloat)] = [(0, 0), (-16, -16), (16, -16), (16, 16), (-16, 16)]
            let o = offsets[min(4, max(0, enemies[i].wbVariant))]
            let tx = px + o.0, ty = py - o.1   // map-y offset -> scene y flips
            // calcAccel: accel fields move +-1 toward the target direction, 0..74.
            if tx > enemies[i].x { enemies[i].wbAccelX = min(74, enemies[i].wbAccelX + 1) }
            else if tx < enemies[i].x { enemies[i].wbAccelX = max(0, enemies[i].wbAccelX - 1) }
            if ty > enemies[i].y { enemies[i].wbAccelY = min(74, enemies[i].wbAccelY + 1) }
            else if ty < enemies[i].y { enemies[i].wbAccelY = max(0, enemies[i].wbAccelY - 1) }
            let dirTable = [-7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7]
            let vx = CGFloat(dirTable[enemies[i].wbAccelX / 5] * enemies[i].s60) / 256
            let vy = CGFloat(dirTable[enemies[i].wbAccelY / 5] * enemies[i].s64) / 256
            let nx = enemies[i].x + vx, ny = enemies[i].y + vy
            var blockedX = false
            if vx != 0 {
                if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }
                else {
                    blockedX = true
                    enemies[i].wbAccelX = vx > 0 ? 74 : 0
                }
            }
            if vy != 0 {
                if enemyGroundGate(i, enemies[i].x, ny) { enemies[i].y = ny }
                else { enemies[i].wbAccelY = vy > 0 ? 74 : 0 }
            }
            if vx != 0 { enemies[i].node.facingLeft = vx < 0 }
            // canJump: x blocked and every floor sample <= z+40 -> jump state 2.
            if blockedX, let f = floorMap {
                let my = Int(sceneY(enemies[i].y)), h = enemies[i].half
                let samples = [Int(enemies[i].x) - h, Int(enemies[i].x), Int(enemies[i].x) + h].map { f.z($0, my) }
                if samples.allSatisfy({ CGFloat($0) <= enemies[i].eZ + 40 }) { setState(2); break }
            }
            // canGoDown: spawn flag set and every sample >= z-40 over a drop.
            if enemies[i].wbGoDown && enemyCanFall(i) {
                startEnemyFall(i, ret: 0x1e, vx: 0)
                break
            }
        case 1:   // pose, frame offset+41+t, t>32 -> walk (1/4 repeat)
            enemies[i].fr = off + 41 + min(t, 33)
            if t > 32 {
                if Int.random(in: 0..<4, using: &rng) == 0 { enemies[i].bt = 0 }
                else { setState(0x1e) }
            }
        case 2:   // jump, frame offset+96+t, z -= e[3]; t>30 -> landing/fall
            enemies[i].fr = off + 96 + min(t, 31)
            enemies[i].lift = max(0, enemies[i].lift - CGFloat(frameByte(3)))
            if t > 30 {
                if enemies[i].lift <= 0 { setState(4) }
                else if enemyCanFall(i) { startEnemyFall(i, ret: 4, vx: 0) }
                else { enemies[i].lift = 0; setState(4) }
            }
        case 4:   // landing pose, frame offset+137+t, t>7 -> walk
            enemies[i].fr = off + 137 + min(t, 8)
            enemies[i].lift = 0
            if t > 7 { setState(0x1e) }
        case 5, 6:   // growth fuse, unhittable, effect at t=45, t>76 -> next stage
            enemies[i].fr = (enemies[i].bs == 5 ? 815 : 893) + min(t, 77)
            enemies[i].lift = 0
            if t == 45 { sfxAt(71, x: enemies[i].x, throttle: 20) }   // GROWBOMB
            if t > 76 { fuseDone(enemies[i].bs == 5 ? 1 : 2) }
        case 7:   // hit bounce, frame offset+200+t/2, ends t/2>12 -> growth
            let f = off + 200 + t / 2
            if enemies[i].fr != f {
                enemies[i].fr = f
                lunge(i, frame: f)
                enemies[i].lift = max(0, enemies[i].lift - CGFloat(frameByte(3)))
            }
            if t / 2 > 12 { growAdvance() }
        case 0x49:   // generic airborne hit state, frame offset+147+t, t>19 -> growth
            enemies[i].fr = off + 147 + min(t, 20)
            if t > 19 { growAdvance() }
        case 0x4a, 0x4b:   // thunder pose, frame offset+41+t%33, t>100 -> walk
            enemies[i].fr = off + 41 + t % 33
            enemies[i].lift = 0
            if t > 100 { setState(0x1e) }
        case 9:   // grown roll, frame 802+t%12, unhittable, bounce decay -> explode
            enemies[i].fr = 802 + t % 12
            let speed = CGFloat(24 * enemies[i].s60) / 256
            let dir: CGFloat = enemies[i].node.facingLeft ? -1 : 1
            let nx = enemies[i].x + dir * speed
            if walkable(nx, enemies[i].y) { enemies[i].x = nx }
            else { enemies[i].node.facingLeft.toggle() }
            // Bounce: lift follows the +0xa5/+0xa9 counter pair; landing
            // resets the bounce to the airtime and may flip facing (1/4).
            enemies[i].wbGrav += 1
            enemies[i].lift += CGFloat(enemies[i].wbBounce - enemies[i].wbGrav)
            if enemies[i].lift <= 0 {
                enemies[i].lift = 0
                enemies[i].wbBounce = enemies[i].wbGrav
                enemies[i].wbGrav = 0
                startQuake(0)
                if Int.random(in: 0..<4, using: &rng) == 0 { enemies[i].node.facingLeft.toggle() }
            }
            if enemies[i].wbBounce < 2 || t > 1000 {
                setState(10); enemies[i].mHold = 4; enemies[i].m7a = 2
            }
        case 10:   // explode after the hold counter
            enemies[i].fr = 802 + t % 12
            if enemies[i].mHold == 0 { walkBombExplode286(i); return }
        default:
            setState(0x1e)
        }
        enemies[i].bt += 1
        enemies[i].age += 1
    }

    /// MotorBoss state machine (v4.171): MotorBoss::process (file 0xE4110, jump table
    /// file 0xE3F64), setAttacked (file 0xE7BF0), scanAttack (file 0xE78A0),
    /// IsInArea (file 0xE7CA0), show (file 0xE7490). bState/bTick are the exe state
    /// (+0x42) and counter; bZ is the absolute z (+0x2d), lift is bZ above the floor.
    /// Frame-record bytes: e[2] x velocity, e[3] z delta (z -= e[3] per tick).
    /// No HP phase/transform exists; the only low-HP behaviour is the death chain.
    /// Deviations: no enemy falling (state 19 collapses to landing + return state),
    /// floor probes approximated with walkable(), scanAttack box approximated
    /// (|dx| < 80, |dy| < 14, |z diff| < 40), boss bombs are enemy bombs that only
    /// hurt the player, Diod variants share the port Diod kind.
    private func stepMotorBoss(_ i: Int, dx: CGFloat, dy: CGFloat) {
        let mapY = mapH - enemies[i].y
        let playerMapY = mapH - py
        let floorZ: CGFloat = {
            guard let f = floorMap else { return 345 }
            let h = f.z(Int(enemies[i].x), Int(mapY))
            return f.isReal(h) ? CGFloat(h) : enemies[i].bZ
        }()
        func setState(_ s: Int) { enemies[i].bState = s; enemies[i].bTick = 0 }
        func ground() { enemies[i].bZ = floorZ; enemies[i].lift = 0 }
        func syncLift() { enemies[i].lift = max(0, enemies[i].bZ - floorZ) }
        func frameByte(_ idx: Int) -> Int {
            guard let f = enemies[i].fr, let k = cfg?.enemies["MotorBoss"],
                  let fs = Library.frameSet(k.set), f >= 0, f < fs.frames.count,
                  let e = fs.frames[f].e, e.count > idx else { return 0 }
            return e[idx] > 127 ? e[idx] - 256 : e[idx]
        }
        func scan(_ dmg: Int) {
            // v4.229: scan box is in the facing direction (front -10..80,
            // body overlap allowed) with the existing depth/z checks.
            let pzAbs = floorH(px, py) > 0 ? CGFloat(floorH(px, py)) + pz : pz
            let front = enemies[i].node.facingLeft ? -dx : dx
            if front >= -10 && front < 80 && abs(dy) < 14 && abs(enemies[i].bZ - pzAbs) < 40
                && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(dmg) }
        }
        func facePlayer() { enemies[i].node.facingLeft = dx < 0 }
        // v4.286: summon/bomb floor probe (getZHeight VA 0x16D10): spawn only
        // when the probe floor is below boss z + 20 — camping on a high pillar
        // suppresses summons whose probe point lands on the pillar top.
        func probeOK(_ ox: CGFloat, _ oy: CGFloat) -> Bool {
            guard let f = floorMap else { return true }
            let h = f.z(Int(enemies[i].x + ox), Int(mapY + oy))
            if !f.isReal(h) { return true }
            return CGFloat(h) < enemies[i].bZ + 20
        }
        func moveToward(_ tx: CGFloat, _ tyMap: CGFloat, _ sx: CGFloat, _ sy: CGFloat) {
            let ddx = tx - enemies[i].x, ddy = tyMap - mapY
            if abs(ddx) > 1 { enemies[i].x += ddx > 0 ? min(sx, ddx) : max(-sx, ddx) }
            if abs(ddy) > 0.5 { enemies[i].y -= ddy > 0 ? min(sy, ddy) : max(-sy, ddy) }
        }
        if enemies[i].mHold > 0 { enemies[i].mHold -= 1 }   // +0x6e shake only; process keeps running
        let t = enemies[i].bTick
        switch enemies[i].bState {
        case 1:   // idle, frame 60; after 50 ticks the sequential rolls (file 0xE4135)
            enemies[i].fr = 60; ground()
            if t > 50 {
                if Int.random(in: 0..<7, using: &rng) == 0 { setState(30) }
                else if Int.random(in: 0..<6, using: &rng) == 0 { setState(20) }
                else if Int.random(in: 0..<5, using: &rng) == 0 { setState(21) }
                else { setState(5) }
            }
        case 20:   // show (also the ctor state), frame 30+(t/2)%28, >110 -> walk
            enemies[i].fr = 30 + (t / 2) % 28; ground()
            if t > 110 { setState(30) }
        case 21:   // show, frame 70+(t/2)%67, >130 -> walk
            enemies[i].fr = 70 + (t / 2) % 67; ground()
            if t > 130 { setState(30) }
        case 2:   // dialog pose, frame 70+(t/2)%67, >130 -> 3
            enemies[i].fr = 70 + (t / 2) % 67; ground()
            if t > 130 { setState(3) }
        case 3:   // dialog pose, frame 30+(t/2)%28, >110 -> 2
            enemies[i].fr = 30 + (t / 2) % 28; ground()
            if t > 110 { setState(2) }
        case 4:   // dialog pose, frame 140+(t/2)%64, no self-exit
            enemies[i].fr = 140 + (t / 2) % 64; ground()
        case 30:   // walk, frame t%24; x 1/tick (|dx|>25), y 0.5/tick (file 0xE667B)
            enemies[i].fr = t % 24; ground(); facePlayer()
            let nx = enemies[i].x + (abs(dx) > 25 ? (dx > 0 ? 1 : -1) : 0)
            if walkable(nx, enemies[i].y) { enemies[i].x = nx }
            let ny = enemies[i].y + (abs(dy) > 1 ? (dy > 0 ? 0.5 : -0.5) : 0)
            if walkable(enemies[i].x, ny) { enemies[i].y = ny }
            if abs(dy) <= 6 && abs(dx) < 50 { setState(24) }
            else if abs(dx) < 180 && Int.random(in: 0..<20, using: &rng) == 0 { setState(102) }
            else if t > 200 { setState(5) }
        case 5:   // jump, frame 210+t, z -= e[3]/2, >105 -> 10
            enemies[i].fr = 210 + t
            enemies[i].bZ -= CGFloat(frameByte(3)) / 2; syncLift()
            if t > 105 { setState(10) }
        case 6:   // fall, frame 400+t%12, z-1/tick, land -> 7
            enemies[i].fr = 400 + t % 12
            enemies[i].bZ -= 1
            if enemies[i].bZ <= floorZ { ground(); setState(7) } else { syncLift() }
        case 7:   // landing, frame 833+t, >18 -> idle
            enemies[i].fr = 833 + t; ground()
            if t > 18 { setState(1) }
        case 10:   // rise, frame 320+t, z -= e[3], >21 -> 11 (target z = player z+70, cap 400)
            enemies[i].fr = 320 + t
            enemies[i].bZ -= CGFloat(frameByte(3)); syncLift()
            if t > 21 { setState(11) }
        case 11:   // airborne chase, frame 350+t%12 (file 0xE4F74)
            enemies[i].fr = 350 + t % 12; facePlayer()
            if abs(dx) > 45 { enemies[i].x += dx > 0 ? 2 : -2 }
            if abs(dy) > 1 { enemies[i].y += dy > 0 ? 0.5 : -0.5 }
            let pzAbs = CGFloat(floorH(px, py)) + pz
            let tz = min(470, pzAbs + (pzAbs > 400 ? 10 : 70))
            if enemies[i].bZ < tz { enemies[i].bZ += 1 } else if enemies[i].bZ > tz { enemies[i].bZ -= 1 }
            syncLift()
            if abs(dx) < 50 && abs(dy) <= 6 && abs(enemies[i].bZ - pzAbs) < 25 { setState(22) }
            else if t > 300 { setState(13) }
        case 12:   // airborne reposition to the mirrored point, frame 350+t%12 (file 0xE5199)
            enemies[i].fr = 350 + t % 12
            if t == 0 { enemies[i].bTargetX = 2 * enemies[i].x - px; enemies[i].bTargetY = 2 * mapY - playerMapY }
            moveToward(enemies[i].bTargetX, enemies[i].bTargetY, 2, 0.5); syncLift()
            if t > 50, let area = motorBossArea() { enemies[i].bArea = area; enemies[i].bPhase = 0; setState(105) }
            else if t > 150 { setState(13) }
        case 13:   // descend, frame 370+t, z -= e[3], >26 -> 14
            enemies[i].fr = 370 + t
            enemies[i].bZ -= CGFloat(frameByte(3)); syncLift()
            if t > 26 { setState(14) }
        case 14:   // guard/decision, frame 400+t%13 (file 0xE5534)
            enemies[i].fr = 400 + t % 13; facePlayer()
            enemies[i].bZ -= CGFloat(frameByte(3)); syncLift()
            if Int.random(in: 0..<10, using: &rng) == 0, let area = motorBossArea() {
                enemies[i].bArea = area; enemies[i].bPhase = 0; setState(105)
            } else if t <= 70 {
                let pzAbs = CGFloat(floorH(px, py)) + pz
                if abs(dx) < 50 && abs(dy) <= 6 && abs(enemies[i].bZ - pzAbs) < 25 { setState(23) }
            } else {
                if Int.random(in: 0..<7, using: &rng) == 0 { setState(15) }
                else if Int.random(in: 0..<6, using: &rng) == 0 { setState(16) }
                else if Int.random(in: 0..<5, using: &rng) == 0 { setState(17) }
                else if Int.random(in: 0..<4, using: &rng) == 0 { setState(6) }
            }
        case 15:   // v4.286: Diod summon exact (handler VA 0xBF112): frame 420+t%49, spawn frame 454 only, 3 total, z=boss+20, probe-gated
            enemies[i].fr = 420 + t % 49
            enemies[i].bZ -= CGFloat(frameByte(2)); syncLift()
            if t % 49 == 34 {
                let left = enemies[i].node.facingLeft
                // (probeOx, probeOy, spawnOx, spawnOy, type) by t band and facing;
                // facing-right third summon is type 1 in the exe (asymmetry kept).
                let row: (CGFloat, CGFloat, CGFloat, CGFloat, Int)
                if t < 50 { row = left ? (-35, 3, -15, 0, 2) : (35, 5, 15, 0, 2) }
                else if t < 100 { row = left ? (-57, -12, -57, -15, 1) : (57, -12, 57, -15, 1) }
                else { row = left ? (-82, 9, -85, 15, 3) : (82, 2, 85, 15, 1) }
                if probeOK(row.0, row.1) {
                    spawnBossMinion286(x: enemies[i].x + row.2, mapY: mapY + row.3, type: row.4, zAbs: enemies[i].bZ + 20)
                } else {
                    GameLog.log("BOSS2 summon suppressed probe t=\(t) bossZ=\(Int(enemies[i].bZ))")
                }
            }
            if t > 150 { setState(10) }
        case 16:   // v4.286: bomb attack exact (handler VA 0xBF47D): frame 470+t%57, 3 bombs/cycle, 6 total, z=boss+20, probe-gated
            enemies[i].fr = 470 + t % 57
            enemies[i].bZ -= CGFloat(frameByte(2)); syncLift()
            let left16 = enemies[i].node.facingLeft
            if t % 57 == 26 {
                // Frame 496: one bomb; facing-right offset is (-20,+5) in the exe.
                let row: (CGFloat, CGFloat, Int) = left16 ? (-27, -5, 1) : (-20, 5, 0)
                if probeOK(row.0, row.1) {
                    spawnEnemyBomb286(x: enemies[i].x + row.0, mapY: mapY + row.1, flag: row.2, zAbs: enemies[i].bZ + 20)
                }
            }
            if t % 57 == 45 {
                // Frame 515: two bombs.
                let rows: [(CGFloat, CGFloat, Int)] = left16 ? [(-40, 9, 1), (-47, -9, 1)] : [(40, 9, 0), (47, -9, 0)]
                for row in rows where probeOK(row.0, row.1) {
                    spawnEnemyBomb286(x: enemies[i].x + row.0, mapY: mapY + row.1, flag: row.2, zAbs: enemies[i].bZ + 20)
                }
            }
            if t > 110 { setState(10) }
        case 17:   // v4.286: counterattack exact (handler VA 0xBF702): frame 530+t%62, fixed offsets, 8 bombs + 8 Diods, scan 543..565 dmg 7
            enemies[i].fr = 530 + t % 62
            enemies[i].bZ -= CGFloat(frameByte(2)); syncLift()
            let f = 530 + t % 62
            if f >= 543 && f <= 565 { scan(7) }
            // (bombOx, bombOy, flag, diodOx, diodOy, type), probe = spawn point.
            let table17: [Int: (CGFloat, CGFloat, Int, CGFloat, CGFloat, Int)] = [
                550: (-7, -15, 1, 16, 25, 3),
                555: (29, 10, 0, -52, -17, 1),
                560: (-49, 7, 1, 72, -9, 2),
                565: (60, 2, 0, -90, -1, 1)]
            if let row = table17[f] {
                if probeOK(row.0, row.1) {
                    spawnEnemyBomb286(x: enemies[i].x + row.0, mapY: mapY + row.1, flag: row.2, zAbs: enemies[i].bZ + 20)
                }
                if probeOK(row.3, row.4) {
                    spawnBossMinion286(x: enemies[i].x + row.3, mapY: mapY + row.4, type: row.5, zAbs: enemies[i].bZ + 20)
                }
            }
            if t > 120 { setState(10) }
        case 22:   // frame 1020+t, scan 7 at 1024..1030, >13 -> 14
            enemies[i].fr = 1020 + t; syncLift()
            if (1024...1030).contains(1020 + t) { scan(7) }
            if t > 13 { setState(14) }
        case 23:   // frame 1040+t, scan 7 at 1048..1053, >16 -> 14
            enemies[i].fr = 1040 + t; syncLift()
            if (1048...1053).contains(1040 + t) { scan(7) }
            if t > 16 { setState(14) }
        case 24:   // frame 1060+t, scan 7 at 1068..1076, >22 -> idle
            enemies[i].fr = 1060 + t; ground()
            if (1068...1076).contains(1060 + t) { scan(7) }
            if t > 22 { setState(1) }
        case 102:   // v4.286: heavy attack (handler VA 0xBFAE3), frame 1390+t%36, Prop spawn frame 1423, scan 13 frame>1419, >34 -> 103
            enemies[i].fr = 1390 + t % 36; syncLift()
            if 1390 + t % 36 == 1423 {
                let left = enemies[i].node.facingLeft
                let node = ActorNode(set: "MOTORBS"); node.show(1585); node.facingLeft = left
                let px2 = enemies[i].x + (left ? -80 : 80)
                node.position = CGPoint(x: px2, y: enemies[i].y + enemies[i].lift + 30)
                node.zPosition = 2000 - enemies[i].y
                addChild(node)
                props286.append(Prop286(node: node, x: px2, y: enemies[i].y, z: enemies[i].bZ + 30, left: left))
                GameLog.log("BOSS2 Prop spawn x=\(Int(px2)) z=\(Int(enemies[i].bZ + 30)) left=\(left) area=\(enemies[i].bArea)")
            }
            if 1390 + t % 36 > 1419 { scan(13) }
            if t > 34 { setState(103) }
        case 103:   // frame 1425 hold, >140 -> 104
            enemies[i].fr = 1425; ground()
            if t > 140 { setState(104) }
        case 104:   // frame 1431+t%36, >34 -> 11
            enemies[i].fr = 1431 + t % 36; ground()
            if t > 34 { setState(11) }
        case 105:   // area chase (IsInArea file 0xE7CA0, handler file 0xE6275)
            enemies[i].fr = 350 + t % 12
            let area = enemies[i].bArea
            let phase1: [Int: (CGFloat, CGFloat)] = [1: (110, 446), 2: (205, 448), 3: (295, 455), 4: (390, 454)]
            let phase0X: [Int: CGFloat] = [1: 180, 2: 220, 3: 240, 4: 320]
            if enemies[i].bPhase == 0 {
                let tx = phase0X[area] ?? 246
                moveToward(tx, 340, 2, 1)
                if enemies[i].bZ < 400 { enemies[i].bZ += 2 } else if enemies[i].bZ > 400 { enemies[i].bZ -= 2 }
                if abs(enemies[i].x - tx) <= 2 && abs(mapY - 340) <= 2 && abs(enemies[i].bZ - 400) <= 4 { enemies[i].bPhase = 1 }
            } else if enemies[i].bPhase == 1 {
                let (tx, tz) = phase1[area] ?? (246, 450)
                moveToward(tx, 295, 2, 1)
                if enemies[i].bZ < tz { enemies[i].bZ += 2 } else if enemies[i].bZ > tz { enemies[i].bZ -= 2 }
                if abs(enemies[i].x - tx) <= 2 && abs(mapY - 295) <= 2 && abs(enemies[i].bZ - tz) <= 4 { enemies[i].bPhase = 2 }
            } else {
                enemies[i].node.facingLeft = area >= 3
                setState(102)
            }
            syncLift()
            let pzAbs = CGFloat(floorH(px, py)) + pz
            if enemies[i].bState == 105 && abs(dx) < 50 && abs(dy) <= 6 && abs(enemies[i].bZ - pzAbs) < 25 { setState(22) }
        case 18:   // grounded light reaction, frame 740+t, >11 -> idle
            enemies[i].fr = 740 + t; ground()
            if t > 11 { setState(1) }
        case 50:   // airborne light reaction, frame 660+t, >42 -> 14
            enemies[i].fr = 660 + t; syncLift()
            if t > 42 { setState(14) }
        case 51:   // airborne light reaction, frame 710+t, >27 -> 14
            enemies[i].fr = 710 + t; syncLift()
            if t > 27 { setState(14) }
        case 52:   // strong reaction, frame 760+t, unhittable (file 0xE71C4)
            enemies[i].fr = 760 + t; syncLift()
            if t == 0 { enemies[i].bHitCount += 1 }
            if 760 + t == 770 && enemies[i].state.hp <= 0 { setState(29) }
            else if t > 41 { enemies[i].node.facingLeft.toggle(); setState(12) }
        case 53:   // flip, then 52
            enemies[i].node.facingLeft.toggle(); setState(52)
        case 73:   // frame 600+t, >50 -> 14 (entry source unconfirmed)
            enemies[i].fr = 600 + t; syncLift()
            if t > 50 { setState(14) }
        case 29:   // death: fly home (246,357,z 457), frame 350+t%12 (file 0xE4B06)
            enemies[i].fr = 350 + t % 12
            if t == 0 {
                // v4.198: ControlDiodKiller (ctor file 0xE99A0, process file
                // 0xE99B0, created only here — MotorBoss death state, call file
                // 0xE4B58) forces every live Diod into state 0x49 every 10
                // ticks: the normal blow-up death, frames 42+(t/2)%17, ~33
                // ticks, no gems. Match that instead of the old 12-tick fade.
                for j in enemies.indices where enemies[j].kind == "Diod" && !enemies[j].dead {
                    enemies[j].dead = true; enemies[j].dying = 33; enemies[j].anim = 0; enemies[j].fr = [42, 102, 174, 234][min(3, max(0, enemies[j].diodType))]
                }
                GameLog.log("BOSS2 death state 29, Diods cleared")
            }
            enemies[i].node.facingLeft = enemies[i].x > 246
            moveToward(246, 357, 1.0 / 3.0, 0.5)
            if enemies[i].bZ < 457 { enemies[i].bZ += 1 } else if enemies[i].bZ > 457 { enemies[i].bZ -= 1 }
            syncLift()
            if abs(enemies[i].x - 246) <= 1 && abs(mapY - 357) <= 1 && abs(enemies[i].bZ - 457) <= 1 {
                enemies[i].x = 246; enemies[i].y = sceneY(357); setState(27)
            }
        case 27:   // death pose, frame 1160+(t/2)%87, >170 -> 26
            enemies[i].fr = 1160 + (t / 2) % 87; syncLift()
            if t > 170 { setState(26) }
        case 26:   // death/end pose, frame 1090; v4.287: ControlMotorBoss state 8 fades out/in around the teleport before the end dialog
            enemies[i].fr = 1090; syncLift()
            if boss2EndPhase == 0 && !dialogActive && enemies[i].state.hp <= 0 {
                boss2EndPhase = 3; boss2EndT = 0; victoryLock = true
                GameLog.log("BOSS2 end fade-out start ticks=100")
            }
        case 25:   // end-dialog pose, frame 1090+(t/2)%64
            enemies[i].fr = 1090 + (t / 2) % 64; syncLift()
        case 28:   // frame 1250+(t/2)%29, >56 -> 101
            enemies[i].fr = 1250 + (t / 2) % 29; syncLift()
            if t > 56 { setState(101) }
        case 101:   // frame 1333 hold
            enemies[i].fr = 1333; syncLift()
        case 100:   // frame 1323+(t/2)%65
            enemies[i].fr = 1323 + (t / 2) % 65; syncLift()
        case 81:   // reward pose, frame 1280+(t/2)%28 (file 0xE496A)
            enemies[i].fr = 1280 + (t / 2) % 28; syncLift()
            // v4.229: death gem is value 10 at (290,357) on counter 56 and
            // the ItemEnergy2 lands on counter 220 (file 0xE49D5), replacing
            // the generic force drop (value 7 at t 57 / energy at t 225).
            if t == 56 { addGem(290, sceneY(357), 10); GameLog.log("BOSS2 end gem value10 pos=(290,357)") }
            if t == 220 { dropItem("ItemEnergy2", n: 1, x: enemies[i].x, y: enemies[i].y); GameLog.log("BOSS2 ItemEnergy2 counter=220") }
        default:
            setState(1)
        }
        enemies[i].bTick += 1
        enemies[i].age += 1
        // Airborne rotor sound: process tail (file 0xE7362) plays sound 80 every 60
        // age ticks while airborne (not in state 81).
        if enemies[i].age % 60 == 0 && enemies[i].lift > 0 && enemies[i].bState != 81 { Sfx.playSound(80) }
        // v4.230 (A6): propeller PROP loop while airborne (throttled:
        // one loop player, started/stopped on lift transitions).
        if enemies[i].lift > 0, !enemies[i].dead { Sfx.startLoopSound(81, volumeScale: 0.5) }
        else { Sfx.stopLoopSound(81) }
    }

    /// MotorBoss::IsInArea (file 0xE7CA0): the player is high (z > 440), above
    /// y 310, and inside one of four x bands. Returns the area 1...4 or nil.
    private func motorBossArea() -> Int? {
        let pzAbs = CGFloat(floorH(px, py)) + pz
        let my = mapH - py
        guard pzAbs > 440, my < 310 else { return nil }
        switch px {
        case 273...318: return 1
        case 369...423: return 2
        case 81...135: return 3
        case 186...230: return 4
        default: return nil
        }
    }

    /// v4.286: boss Diod summon (Diod ctor VA 0x88FD0, EnemyInfo index 1,
    /// type 1 Purple / 2 Blue / 3 Grey; z = boss z + 20 so it falls in
    /// state 3, frame fallBase+(t/4)%22, z-1 per 4 ticks).
    private func spawnBossMinion286(x: CGFloat, mapY: CGFloat, type: Int, zAbs: CGFloat) {
        guard let k = cfg?.enemies["Diod"] else { return }
        let node = ActorNode(set: k.set)
        node.position = CGPoint(x: x, y: sceneY(mapY)); node.zPosition = 2000 - sceneY(mapY)
        addChild(node)
        nextID += 1
        enemies.append(Enemy(id: nextID, kind: "Diod", node: node, state: Combat.State(hp: k.hp.first ?? 10), x: x, y: sceneY(mapY), strong: false))
        let sv = speeds("Diod", nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        enemies[enemies.count - 1].diodType = type
        initEnemyZ(enemies.count - 1)
        let lift = max(0, zAbs - enemies[enemies.count - 1].groundZ)
        enemies[enemies.count - 1].lift = lift
        enemies[enemies.count - 1].paraT = Int(lift * 2)
        enemies[enemies.count - 1].eZ = enemies[enemies.count - 1].groundZ + lift
        GameLog.log("BOSS2 summon Diod type=\(type) at (\(Int(x)),\(Int(mapY))) z=\(Int(zAbs)) lift=\(Int(lift))")
    }

    /// v4.286: MotorBoss ItemBomb (ctor VA 0x51C90, process VA 0x51DB0
    /// state 0x15). Flag 1 travels west, flag 0 east; ctor shifts x by
    /// 20 in the travel direction unless that floor is above spawn z.
    /// Bounce parameter +0x3d = 9, x speed 768/256 = 3 px/tick halving
    /// each landing, gravity counter +0x49; explodes when the bounce
    /// parameter drops below 2 or the counter passes 500: damage 16,
    /// box |dx|<40, |dy|<20, |dz|<20 to enemies (type 0x4c) and player.
    private func spawnEnemyBomb286(x: CGFloat, mapY: CGFloat, flag: Int, zAbs: CGFloat) {
        let dir: CGFloat = flag != 0 ? -1 : 1
        var sx = x + dir * 20
        if let f = floorMap {
            let h = f.z(Int(sx), Int(mapY))
            if f.isReal(h) && CGFloat(h) > zAbs { sx = x }
        }
        let node = ActorNode(set: "ITEM17"); node.show(225)
        let sy = sceneY(mapY)
        node.position = CGPoint(x: sx, y: sy); node.zPosition = 2000 - sy
        addChild(node)
        let fh = floorH(sx, sy)
        let floorZ = fh > 0 && fh < 900 ? CGFloat(fh) : zAbs - 20
        var b = Planted(node: node, x: sx, y: sy, t: 0, kind: 2, dir: dir)
        b.z = max(0, zAbs - floorZ)
        b.floorZ = floorZ
        b.apex = 9; b.grav = 0; b.airT = 0; b.speed = 3
        planted.append(b)
        GameLog.log("BOSS2 bomb flag=\(flag) at (\(Int(sx)),\(Int(mapY))) z=\(Int(zAbs)) lift=\(Int(b.z))")
    }

    /// v4.286: Prop boomerang (Prop ctor VA 0xC1740, process VA 0xC17F0,
    /// scan VA 0xC1A70). Spawned by MotorBoss state 102 at frame 1423:
    /// x = boss x +- 80 by facing, z = boss z + 30, frame 1427+t%3.
    /// State 100 (59 ticks): vx from DS:0x546C table (7..0), vz from
    /// DS:0x54FC (0, then +1 from t=35). State 101 (83 ticks): vx returns
    /// via DS:0x54A8 (0..7), vz via DS:0x5538 (+1, 0, -1 after t=20 in
    /// sign); deleted if the boss is in state 103, else state 102 flies
    /// back at 5 px/tick until x leaves -30..540. Scan damage 13 with a
    /// long horizontal bar (prop x +-40 vs player body, |dy| <= depth+5,
    /// z within +-10 of the player body) — this is what punishes pillar
    /// camping in DOS; the port previously had no Prop at all.
    private func stepProps286() {
        let vxOut = [7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,5,5,5,5,5,4,4,4,3,3,3,2,2,1,1,0,0,0,0,0,0,0,0,0,0]
        let vxBack = [0,0,0,0,0,1,1,1,1,1,2,2,2,2,2,3,3,3,3,3,3,3,3,3,3,4,4,4,4,4,4,4,4,4,4,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,7,7,7,7,7,7,7,7,7,7,7,5]
        for i in props286.indices.reversed() {
            var pr = props286[i]
            let dir: CGFloat = pr.left ? -1 : 1
            switch pr.state {
            case 100:
                pr.x += dir * CGFloat(vxOut[min(pr.t, vxOut.count - 1)])
                if pr.t >= 35 { pr.z += 1 }
                pr.t += 1
                if pr.t > 58 { pr.state = 101; pr.t = 0 }
            case 101:
                pr.x -= dir * CGFloat(vxBack[min(pr.t, vxBack.count - 1)])
                let vzTable = pr.t < 15 ? 1 : (pr.t < 37 ? 0 : 1)
                pr.z += pr.t < 20 ? CGFloat(vzTable) : -CGFloat(vzTable)
                pr.t += 1
                if pr.t > 82 {
                    let bossState = enemies.first { $0.kind == "MotorBoss" }?.bState ?? -1
                    if bossState == 103 {
                        pr.node.removeFromParent(); props286.remove(at: i); continue
                    }
                    pr.state = 102; pr.t = 0
                }
            default:   // 102: fly back past the boss
                pr.x -= dir * 5
                pr.t += 1
                if pr.x < -30 || pr.x > 540 {
                    pr.node.removeFromParent(); props286.remove(at: i); continue
                }
            }
            pr.node.show(1427 + pr.t % 3)
            pr.node.facingLeft = pr.left
            let fh = floorH(pr.x, pr.y)
            let lift = fh > 0 && fh < 900 ? max(0, pr.z - CGFloat(fh)) : 0
            pr.node.position = CGPoint(x: pr.x, y: pr.y + lift)
            pr.node.zPosition = 2000 - pr.y
            props286[i] = pr
            // Scan (VA 0xC1A70): damage 13, bar x +-40, depth+5, z +-10.
            let pzAbs = CGFloat(floorH(px, py)) + pz
            if abs(px - pr.x) < 48 && abs(py - pr.y) < 13 && abs(pzAbs - pr.z) < 30
                && invuln == 0 && godTimer == 0 && !playerDead {
                hurtPlayer(13, fromX: pr.x)
                GameLog.log("PROP hit pos=(\(Int(pr.x)),\(Int(sceneY(pr.y)))) z=\(Int(pr.z)) state=\(pr.state)")
            }
        }
    }

    /// Per-frame x velocity of an attack animation: signed byte e[2] of the frame record (exe: table[frame*7+5] << 8 in 24.8 = px per tick),
    /// mirrored when the actor faces left.
    private func lunge(_ i: Int, frame f: Int, scale: Int = 1) {
        guard let k = cfg?.enemies[enemies[i].kind], let fs = Library.frameSet(k.set), f >= 0, f < fs.frames.count,
              let e = fs.frames[f].e, e.count > 2 else { return }
        let b = e[2] > 127 ? e[2] - 256 : e[2]
        guard b != 0 else { return }
        let nx = enemies[i].x + CGFloat(b * scale) * (enemies[i].node.facingLeft ? -1 : 1)
        if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }   // v4.224
    }

    /// Monitor attack = state 9 of Monitor.process (docs/ENEMIES.md): frame 403+t for t 0...89, +0x35 = 0x11,
    /// hit scans while 19 < t < 33 (8 damage) and 55 < t < 59 (12 damage). The exe also moves it with a per-frame x velocity
    /// (table ds 0x7980, not read yet) -- here it stands still; the trigger distance and the 60 tick rest are guesses.
    private func stepMonitorAttack(_ i: Int, dx: CGFloat, dy: CGFloat) {
        enemies[i].bt += 1
        let t = enemies[i].bt
        if t == 1 { enemies[i].node.facingLeft = dx < 0 }
        enemies[i].fr = 403 + min(t, 89)
        lunge(i, frame: 403 + min(t, 89))
        let inWin = (t > 19 && t < 33) ? 8 : ((t > 55 && t < 59) ? 12 : 0)
        if inWin > 0 && abs(dx) < 90 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(inWin) }
        if t > 89 { enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].fr = nil; enemies[i].cooldown = 60 }
    }

    /// Piano attack states (Piano.process, docs/ENEMIES.md). bs is the exe state: 0x14 = frame 406+t, t<=26, hit while 411 < frame < 422 (8 damage);
    /// 0x15 = frame 435+t, t<=51, 12 damage while 440 < frame < 448 or 455 < frame < 467 (lunges with the per-frame x velocity);
    /// 0x16 = frame 489+t, t<=109, 12 damage while 524 < frame < 585. All three end in the chase state 0x1E (v4.129).
    private func stepPianoAttack(_ i: Int, dx: CGFloat, dy: CGFloat) {
        enemies[i].bt += 1
        let t = enemies[i].bt
        let (base, lastT): (Int, Int) = enemies[i].bs == 0x14 ? (406, 26) : (enemies[i].bs == 0x15 ? (435, 51) : (489, 109))
        let f = base + t
        enemies[i].fr = f
        if t == 1 { enemies[i].node.facingLeft = dx < 0 }
        lunge(i, frame: f)
        var dmg = 0
        switch enemies[i].bs {
        case 0x14: if f > 411 && f < 422 { dmg = 8 }
        case 0x15: if (f > 440 && f < 448) || (f > 455 && f < 467) { dmg = 12 }
        default: if f > 524 && f < 585 { dmg = 12 }
        }
        // the exe flags the attack as having hit (+0x85) so that a swing lands once; mimic that with the player's invulnerability frames
        if dmg > 0 && abs(dx) < 80 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(dmg) }
        if t > lastT { enemies[i].bs = 0x1E; enemies[i].bt = 0; enemies[i].fr = nil }
    }

    /// Piano state machine (Piano.process 0xDC770, docs/ENEMIES.md, v4.129). bs is the exe state: 1 idle, 0x10 show,
    /// 0x1E chase, 0x1F fast return, 0x14/0x15/0x16 attacks. No random choice, no cooldown: the attack gate runs only
    /// when age (+0x10, ticks since spawn) is a multiple of 35, and the distance band picks the attack (|dy|<=4 required;
    /// |dx|<50 -> 0x14, 50..59 with age%70==0 -> 0x16, 60..109 -> 0x15). Attacks return to the chase state 0x1E.
    /// States 4 (jump) and 0x0D (fall) are skipped: the port has no terrain height for enemies.
    private func stepPiano(_ i: Int, dx: CGFloat, dy: CGFloat) {
        if enemies[i].bs == 0 { enemies[i].bs = 1; enemies[i].bt = 0 }
        enemies[i].age += 1
        let age = enemies[i].age
        enemies[i].node.facingLeft = dx < 0
        switch enemies[i].bs {
        case 0x14, 0x15, 0x16:
            stepPianoAttack(i, dx: dx, dy: dy)
            return
        case 0x10:
            enemies[i].bt += 1
            enemies[i].fr = 25 + enemies[i].bt % 246
            // exe footstep sounds (Piano.process 0xDC770, playSoundStereo): frame 126/186/203 -> 74 (PIANO2), 143/154/167 -> 73 (PIANO1)
            switch enemies[i].fr {
            case 126, 186, 203: Sfx.playSound(74)
            case 143, 154, 167: Sfx.playSound(73)
            default: break
            }
            if enemies[i].bt > 244 { enemies[i].bs = 1; enemies[i].bt = 0 }
        case 0x1E:
            let vx = CGFloat(enemies[i].s60) / 256, vy = CGFloat(enemies[i].s64) / 256   // exe x1, not the generic x4/x2
            let nx = enemies[i].x + (abs(dx) > 10 ? (dx > 0 ? vx : -vx) : 0)
            let ny = enemies[i].y + (abs(dy) > 1 ? (dy > 0 ? vy : -vy) : 0)
            // v4.281: same height-edge wait as the generic chase —
            // frozen base frame instead of walking in place.
            if enemyHeightStepBlocked(i, nx, ny) { enemies[i].fr = 0 } else {
                let ox = enemies[i].x, oy = enemies[i].y
                if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }   // v4.224
                if enemyGroundGate(i, enemies[i].x, ny) { enemies[i].y = ny }
                enemies[i].fr = (enemies[i].x != ox || enemies[i].y != oy) ? age % 24 : 0
            }
            if abs(dx) > 200 { enemies[i].bs = 0x1F; enemies[i].bt = 0 }
            else if age % 700 == 0 { enemies[i].bs = 1; enemies[i].bt = 0 }
        case 0x1F:
            let vx = CGFloat(enemies[i].s60) * 3 / 256, vy = CGFloat(enemies[i].s64) / 256
            let nx = enemies[i].x + (abs(dx) > 5 ? (dx > 0 ? vx : -vx) : 0)
            let ny = enemies[i].y + (abs(dy) > 5 ? (dy > 0 ? vy : -vy) : 0)
            if enemyHeightStepBlocked(i, nx, ny) { enemies[i].fr = 321 } else {   // v4.281
                let ox = enemies[i].x, oy = enemies[i].y
                if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }   // v4.224
                if enemyGroundGate(i, enemies[i].x, ny) { enemies[i].y = ny }
                enemies[i].fr = 321 + ((enemies[i].x != ox || enemies[i].y != oy) ? age % 22 : 0)
            }
            if abs(dx) < 60 { enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        default: // state 1 (idle): frame 272+t%48
            enemies[i].bt += 1
            enemies[i].fr = 272 + enemies[i].bt % 48
            if age % 500 == 100 { enemies[i].bs = 0x10; enemies[i].bt = 0 }
            else if age % 300 == 200 { enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        }
        // attack gate (states 1/0x10/0x1E, only on age%35==0 ticks)
        guard (enemies[i].bs == 1 || enemies[i].bs == 0x10 || enemies[i].bs == 0x1E), age % 35 == 0, abs(dy) <= 4, !playerDead else { return }
        let adx = abs(dx)
        if adx < 50 { enemies[i].bs = 0x14; enemies[i].bt = 0 }
        else if adx < 60 && age % 70 == 0 { enemies[i].bs = 0x16; enemies[i].bt = 0 }
        else if adx < 110 { enemies[i].bs = 0x15; enemies[i].bt = 0 }
    }

    /// HighQuality state machine (process$:HighQuality 0x2A170, docs/ENEMIES.md, v4.129). bs is the exe state.
    /// No scanAttack exists: the only damage is attack state 0x14 at t==5 (4 damage, once, box |dx|<55, |dy|<20).
    /// States 1/2/0x1E are stationary waits (frames from the ActEnemy tables in docs/analysis/tables_by_class.json,
    /// all identity tables, so frame = base + t: STAND 0..97, STAND2 240..279, SHIELD1 140..236). State 0x19 is the
    /// shield the player triggers by hitting HQ (see applyPlayerHits).
    /// v4.191: the +0x35=4 pose states 0x0A/0x0B (frame 561 + (t/2) % 98, file
    /// 0x50D89), 0x0C (472 + t, ~87 ticks, file 0x50DF8), 0x0F (306 - t, ~24
    /// ticks, file 0x50E67) and 0x0D (STAND2 240 + t % 40, file 0x50F1F) are
    /// the Control8Stage4 dialog poses; unhittable (applyPlayerHits skips them).
    /// v4.145: state 0x22 (runaway) — trigger is the scripted ControlEvent1_2 (process file 0xB37F0), NOT an
    /// HP/distance/timer condition on HQ itself. Its step 1 waits for a grounded player inside the MAP000 rect
    /// x 2607..3200, y 1090..1200 (ctor file 0xB3780); after the scripted sequence its step-4 page 2 sets
    /// HighQualityPTR (the MAP000 HQ) to state 0x22, t=0 (file 0xB3E6A). v4.153 ports the whole cutscene
    /// (stepHQEvent above); the MAP004 HQ is Control8Stage4's (stepMap004HQ, v4.191).
    /// In 0x22 HQ is unhittable (+0x35=0), plays the run frames below, and despawns at t==130 (file 0x50CFA:
    /// HighQualityPTR and the 0x7d34 table slot are cleared; no gems drop). Run frames are the word table at
    /// DS 0x2836 (file 0x152E36), indexed by t % 132.
    private static let hqRunFrames: [Int] = [
        280, 281, 282, 283, 284, 285, 286, 287, 288, 288, 289, 289,
        290, 290, 291, 291, 292, 292, 293, 293, 294, 294, 295, 295,
        296, 296, 297, 297, 298, 298, 299, 299, 300, 300, 301, 301,
        302, 302, 303, 303, 304, 304, 305, 305, 306, 306, 307, 307,
        308, 309, 310, 311, 312, 313, 314, 315, 316, 317, 318, 319,
        320, 320, 320, 320, 320, 320, 320, 320, 321, 321, 322, 322,
        323, 323, 324, 324, 325, 325, 326, 327, 328, 329, 330, 331,
        332, 333, 334, 335, 336, 337, 338, 339, 340, 341, 342, 343,
        343, 343, 343, 344, 345, 346, 347, 348, 349, 350, 351, 352,
        353, 354, 355, 355, 355, 356, 357, 358, 359, 360, 361, 362,
        363, 364, 365, 366, 367, 368, 369, 370, 371, 372, 373, 374,
    ]
    private func stepHighQuality(_ i: Int, dx: CGFloat, dy: CGFloat) {
        if enemies[i].bs == 0 { enemies[i].bs = 1; enemies[i].bt = 0 }
        // v4.153: no rect trigger here any more — ControlEvent1_2 (stepHQEvent) owns the trigger and sets
        // state 0x22 at its step-4 page 2, after the dialog (v4.145 fled HQ straight from the rect).
        enemies[i].node.facingLeft = dx < 0
        let near = abs(dx) < 65 && abs(dy) < 20
        switch enemies[i].bs {
        case 1:
            enemies[i].bt += 1
            enemies[i].fr = enemies[i].bt
            if near { enemies[i].bs = 0x14; enemies[i].bt = 0 }
            else if enemies[i].bt > 96 { enemies[i].hq8b += 1; enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        case 2:
            enemies[i].bt += 1
            enemies[i].fr = 240 + enemies[i].bt
            if near { enemies[i].bs = 0x14; enemies[i].bt = 0 }
            else if enemies[i].bt > 38 { enemies[i].hq8b = 0; enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        case 0x1E:
            enemies[i].bt += 1
            enemies[i].fr = 30
            if near { enemies[i].bs = 0x14; enemies[i].bt = 0 }
            else if enemies[i].bt > 30 { enemies[i].bs = enemies[i].hq8b > 5 ? 2 : 1; enemies[i].bt = 0 }
        case 0x14:
            enemies[i].bt += 1
            let t = enemies[i].bt
            enemies[i].fr = 100 + t
            if t == 1 { Sfx.playSound(44) }   // exe t==0: playSound(44) = HQSWORD (0x2A3E3; t==1 here is the first attack tick)
            if t == 5 && abs(dx) < 55 && abs(dy) < 20 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(4) }
            if t > 36 { enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        case 0x19:
            enemies[i].bt += 1
            enemies[i].fr = 140 + enemies[i].bt
            if enemies[i].bt > 95 { enemies[i].bs = 0x1E; enemies[i].bt = 0 }
        case 0x0A, 0x0B:
            // v4.191: back/statue pose (file 0x50D89), stationary, unhittable.
            enemies[i].bt += 1
            enemies[i].fr = 561 + (enemies[i].bt / 2) % 98
        case 0x0C:
            // v4.191: turn toward the player (file 0x50DF8), then 0x0F.
            enemies[i].bt += 1
            enemies[i].fr = 472 + enemies[i].bt
            if enemies[i].bt > 86 { enemies[i].bs = 0x0F; enemies[i].bt = 0 }
        case 0x0F:
            enemies[i].bt += 1
            enemies[i].fr = 306 - enemies[i].bt
            if enemies[i].bt > 23 { enemies[i].bs = 0x0D; enemies[i].bt = 0 }
        case 0x0D:
            // v4.191: front idle pose (file 0x50F1F, STAND2 loop), stationary.
            enemies[i].bt += 1
            enemies[i].fr = 240 + enemies[i].bt % 40
        case 0x22:
            // v4.145: runaway (see header comment). Unhittable (applyPlayerHits skips bs 0x22); the run
            // frames come from the exe table; at t==130 HQ despawns with no gems and no death sound.
            enemies[i].bt += 1
            let t = enemies[i].bt
            if t <= 131 { enemies[i].fr = Self.hqRunFrames[t % Self.hqRunFrames.count] }
            if t >= 130 { enemies[i].dead = true; enemies[i].dying = 0 }
        default:
            enemies[i].bs = 0x1E; enemies[i].bt = 0
        }
    }

    /// Single-attack enemies (docs/ENEMIES.md): frame = base + t for t in 0..<len, the scan is live while the exe's per-tick
    /// attack-value table says 3 (active ticks), 2 damage per live tick (one hit per swing, the player's invulnerability stands in
    /// for the exe's "already hit" flag +0x87), optional per-tick x velocity (px/tick, mirrored when facing left).
    private static let simpleAttack: [String: (base: Int, len: Int, active: ClosedRange<Int>, dmg: Int, vel: [Int])] = [
        "Stander1": (0, 15, 2...7, 2, []),
        "Tracer1": (0, 15, 2...7, 2, []),
        "Disc1": (250, 41, 20...31, 2, [0, 0, 0, 1, 2, 0, 1, 0, 2, 1, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 4, 0, 0, 1, 1, 0, 2])]
    private func stepSimpleAttack(_ i: Int, dx: CGFloat, dy: CGFloat) {
        guard let a = Self.simpleAttack[enemies[i].kind] else { enemies[i].bs = 0; return }
        enemies[i].bt += 1
        let t = enemies[i].bt - 1
        if t == 0 { enemies[i].node.facingLeft = dx < 0 }
        enemies[i].fr = a.base + min(t, a.len - 1)
        if t < a.vel.count, a.vel[t] != 0 {
            let nx = enemies[i].x + CGFloat(a.vel[t]) * (enemies[i].node.facingLeft ? -1 : 1)
            if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }   // v4.224
        }
        if a.active.contains(t) && abs(dx) < 50 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(a.dmg) }
        if t >= a.len - 1 { enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].fr = nil; enemies[i].cooldown = 45 }
    }

    /// Condens attacks (docs/ENEMIES.md): frame = base + t for t < len, damage while lo < frame < hi (windows from the exe's scan sites,
    /// which animation owns which window is inferred from the frame ranges). Choice, trigger distance and hit box are guesses.
    private static let multiAttack: [String: [(base: Int, len: Int, div: Int, mod: Int, win: [(lo: Int, hi: Int, dmg: Int)])]] = [
        "Condens": [(668, 51, 1, 0, [(668, 700, 5)]),
                    (121, 48, 1, 0, [(142, 145, 2)]),
                    (196, 99, 1, 0, [(261, 277, 1)]),
                    (402, 41, 1, 0, [(403, 412, 6), (412, 436, 6)]),
                    (444, 131, 1, 0, [(455, 480, 3)]),
                    (587, 80, 1, 0, [(644, 664, 5)])],
        // Roach: state 9 (frame 827 + c/2, c = +0x8b per tick, scan while c/2 in 2...6, 8 dmg), the c-indexed attack (frame = c, 0...46,
        // 4 dmg while c in 15...22) and the 838+t attack (8 dmg at t == 5; its length of 12 is inferred from the next frame base)
        "Roach": [(827, 16, 2, 0, [(828, 834, 8)]),
                  (0, 47, 1, 0, [(14, 23, 4)]),
                  (838, 12, 1, 0, [(842, 844, 8)])],
        // Nut1: frame 590 + t (t 0...82), attack table ds 0x5228 live for t 50...82 -> 10 damage; frame 680 + t (t 0...80), table ds 0x527c
        // live for t 50...79 and only while 716 < frame < 741 -> frames 730...740, 4 damage. Both lunge by e[2] * 2 px per tick (exe: << 9).
        "Nut1": [(590, 83, 1, 0, [(639, 673, 10)]),
                 (680, 81, 1, 0, [(729, 741, 4)])],
        // Mouse: frame = base + c % mod with c = +0x84 (per tick). #1 441 mod 54, c < 19, 6 damage on every new frame; #2 580 mod 52, c < 111,
        // 11 damage while 611 < frame < 614; #3 640 mod 89, c < 89, 8 damage for 652 < frame < 700 and 10 damage for 700 < frame < 708.
        "Mouse": [(441, 19, 1, 54, [(440, 520, 6)]),
                  (580, 111, 1, 52, [(611, 614, 11)]),
                  (640, 89, 1, 89, [(652, 700, 8), (700, 708, 10)])],
        // Snow: frame = base + t. #1 619, t <= 66, 10 dmg for 638 < f < 644; #2 688, t <= 142, 4 dmg for 710 < f < 716 and 720 < f < 737, 14 dmg for 757 < f < 772.
        // Trans1: frame/velocity from the 42-entry DS tables (transFrames/transVel), t <= 40, 4 dmg while the attack value is 3 (t 15...25 = frames 73...81).
        "Trans1": [(0, 41, 1, 0, [(72, 82, 4)])],
        // Boss1 (HDD, set HDDBOSS; Boss1::process file 0xA6500; v4.167: frames below are
        // the pre-transform copy — stepMultiAttack adds +0x87 = 1100 after the HP<30
        // state-0x14 transform, file 0xA68C8). #1 state 4 (file 0xA7311): frame 209 + c, scanAttack 6 dmg
        // for 12 < c < 25, ends c > 35. #2/#5 are the two entries of state 0x13 (file 0xA78AA):
        // frame 448 + c, ends c > 113; entered at c == 96 from idle-close (#2, frames 544...562,
        // scanAttack 10 dmg for 95 < c < 109) or at c == 0 from the hit reactions (#5, which
        // also has the c == 46 throw, 8 dmg, and the scanQuakeAttack 6 dmg for 47 < c < 54 —
        // damage 1000+n = hits a grounded player anywhere, window in ticks, not frames).
        // #3 state 0x36 (file 0xA7EF3): frame 288 + counter, counter forced to 13 on entry, so
        // frames 301...405 over 105 ticks; scanAttack 10 dmg for 98 < counter < 112 (frames
        // 387...399), EffectQuake(2) at counter == 24, ends counter > 116. (v4.163 corrected
        // the port's 288 start / 117 ticks.) Entered from setAttacked on heavy damage.
        // #4 state 0x0D (file 0xA77F2): frame 412 + (c/4) % 35, scanQuakeAttack
        // 8 dmg while 0 < c < 11, ends c == 139. Ground quakes wired in v4.157 (stepMultiAttack).
        // #6 state 0x11 (file 0xA6C75, v4.162): frame 107 + c for c 0...67, EffectQuake(1) at
        // c == 16 / 43, no scanAttack/sound/movement at all (frame-record e[2] is 0 throughout
        // 107...174, so lunge is a no-op) — a far-range stomp/taunt, entered from stepEnemies
        // only, never from the close-range pool. Lunge speed from the frame records.
        "Boss1": [(209, 36, 1, 0, [(221, 234, 6)]),
                  (544, 19, 1, 0, [(543, 557, 10)]),
                  (301, 105, 1, 0, [(386, 400, 10)]),
                  (412, 140, 1, 35, [(0, 11, 1008)]),
                  (448, 115, 1, 0, [(47, 54, 1006), (493, 495, 8), (543, 557, 10)]),
                  (107, 68, 1, 0, [])],
        // Megatron (set MEGABOSS, HP 600, ctor 0xFB470): scanAttack/scanAttack2 call sites in process 0xFB830 with frame windows; the base frames come from
        // the process frame expressions (1272, 1291, 1316, 2943). Lengths are the distance to the next base (guess). The real boxes come from the frame's attack part.
        // v4.229: windows narrowed 1 each side (101: 1279-1284, 102:
        // 1305-1308, 103: 1334-1337, 25: 1570-1589, 29: 2914-2929; the
        // live scans are in stepMegatron, this table mirrors them).
        "Megatron": [(1272, 19, 1, 0, [(1278, 1285, 6)]),
                     (1291, 25, 1, 0, [(1304, 1309, 6)]),
                     (1316, 30, 1, 0, [(1333, 1338, 12)]),
                     (2943, 24, 1, 0, [(2952, 2962, 10)]),
                     // v4.42: the two remaining scanAttack/scanAttack2 windows (frame runs found from the empty-frame gaps: 1565..1602 and 2905..2931)
                     (1565, 38, 1, 0, [(1569, 1590, 9)]),
                     (2905, 27, 1, 0, [(2913, 2930, 10)])],
        // Enter (set ENTERKEX, HP 200, ctor 0xF78A0; 15 of them on MAP007): three attack states, frame = base + tick, scanAttack type 0x0D.
        // #1 base 1034 (t <= 32) 10 dmg for 1050 < f < 1061; #2 base 1069 (t <= 28) 10 dmg for 1079 < f < 1097; #3 base 1100 (t <= 71) 4 dmg for 1107 < f < 1116 and 1119 < f < 1164.
        "Enter": [(1034, 33, 1, 0, [(1050, 1061, 10)]),
                  (1069, 29, 1, 0, [(1079, 1097, 10)]),
                  (1100, 72, 1, 0, [(1107, 1116, 4), (1119, 1164, 4)])],
        // v4.228 Motor attack patterns (scanAttack file 0xD9B30): frame 130+t%135 dmg 8/9
        // window 178-232; frame 266+t%105 dmg 3/4 window 300-303, dmg 1/2 304-347;
        // frame 877+t%82 dmg 2 window <949. MAP004 variant +1 on the first two (8/9, 3/4,
        // 1/2 pairs) via stepMultiAttack. Choice among the three is random (exe state
        // selection not decoded); replaces plain contact 4, reactions/death unchanged.
        "Motor": [(130, 135, 1, 0, [(177, 233, 8)]),
                  (266, 105, 1, 0, [(299, 304, 3), (303, 348, 1)]),
                  (877, 82, 1, 0, [(876, 949, 2)])],
        // v4.228 Key2 attacks (scanAttack file 0x12DBB0): dmg 4 at t22-29, dmg 8 at
        // t43-49 of its attack cycle; frame bases are guesses (see cfg injection).
        "Key2": [(0, 30, 1, 0, [(21, 30, 4)]),
                 (30, 50, 1, 0, [(72, 80, 8)])],
        "Snow": [(619, 67, 1, 0, [(638, 644, 10)]),
                 (688, 143, 1, 0, [(710, 716, 4), (720, 737, 4), (757, 772, 14)])]]
    private static let transFrames: [Int] = [64, 64, 65, 65, 66, 66, 67, 67, 68, 68, 69, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 80, 81, 81, 82, 82, 83, 83, 84, 84, 85, 85, 86, 86, 87, 87, 88, 88, 89, 89]
    private static let transVelTicks: Set<Int> = [12, 13, 28, 32, 34, 36, 38]
    private func stepMultiAttack(_ i: Int, dx: CGFloat, dy: CGFloat) {
        guard let list = Self.multiAttack[enemies[i].kind], enemies[i].bs - 10 < list.count else { enemies[i].bs = 0; return }
        let a = list[enemies[i].bs - 10]
        enemies[i].bt += 1
        let t = enemies[i].bt - 1
        if t == 0 { enemies[i].node.facingLeft = dx < 0 }
        var f = a.mod > 0 ? a.base + t % a.mod : a.base + min(t, a.len - 1) / max(1, a.div)
        if enemies[i].kind == "Trans1" {
            f = Self.transFrames[min(t, Self.transFrames.count - 1)]
            if Self.transVelTicks.contains(t) {
                let nx = enemies[i].x + (enemies[i].node.facingLeft ? -1 : 1)
                if enemyGroundGate(i, nx, enemies[i].y) { enemies[i].x = nx }   // v4.224
            }
        }
        if enemies[i].kind == "Boss1" && enemies[i].bs == 13 { f = 412 + (t / 4) % 35 }   // v4.163: exe (c/4) % 35
        enemies[i].fr = enemies[i].kind == "Boss1" ? f + enemies[i].bFrameOff : f   // v4.167: +0x87; windows below still test the pre-offset frame
        if enemies[i].kind == "Boss1" {
            // v4.157: Boss1 ground quakes (EffectQuake ctor file 0x58C70; Boss1::process file 0xA6500,
            // Boss1Badak::process file 0xA9E70). Attack #3 (frame 288 + counter, counter starts
            // at 13, handler file 0xA7EF3): EffectQuake(2) at counter == 24 (call file 0xA7FE5)
            // -> port t 11.
            // Attack #4 (frame 412, state 0x0d) is entered from the body-slam fall (frame 407, handler
            // file 0xA7533): on landing it sets Boss1Badak state 1 or 2 by (x + y) parity (file 0xA7794 /
            // 0xA77A0), and Badak states 1/2 both fire EffectQuake(2) + playSound(77 = B1FALL)
            // (calls file 0xA9EB9 / 0xA9F99); the generic fall state 0x0b (handler file 0xA65DE) likewise
            // fires EffectQuake(2) on landing when the fall counter < 14 (call file 0xA6632), else sets
            // Badak state 3 (ported v4.182; a fall-resumed #4 suppresses the t 0 slam quake below).
            // The slam landing quake fires at attack start (t 0), where its scan window opens.
            // Attack #5 (frame 448 + c, state 0x13; base corrected in v4.162 — 257 is the
            // hit-reaction frame base, file 0xA7C95): Badak state 3 is set at c == 48 (file
            // 0xA7C06), and Badak state 3 fires EffectQuake(1) + B1FALL (call file 0xAA071)
            // -> port t 48. The Badak floor-tile wave itself (42 tile offsets) is not drawn.
            // Attack #6 (frame 107 + c, state 0x11, v4.162): EffectQuake(1) at c == 16 / 43
            // (call file 0xA6CB4) -> port t 16 / 43 (c starts at 0). No sound in the handler.
            let atk = enemies[i].bs - 10
            if atk == 2 && t == 11 { startQuake(2) }
            if atk == 3 && t == 0 {
                if enemies[i].bFallRet == 0x0b { enemies[i].bFallRet = 0x0d }   // v4.182: resumed from fall landing, quake/Badak already fired there
                else { startQuake(2); Sfx.playSound(77); startBadak((Int(enemies[i].x) + Int(mapH - enemies[i].y)) & 1 == 1 ? 1 : 2) }
            }
            if atk == 4 && t == 48 { startQuake(1); Sfx.playSound(77); startBadak(3) }
            if atk == 5 && (t == 16 || t == 43) { startQuake(1) }
        }
        if enemies[i].kind == "Nut1" { lunge(i, frame: f, scale: 2) } else if enemies[i].kind == "Snow" || enemies[i].kind == "Boss1" || enemies[i].kind == "Megatron" { lunge(i, frame: enemies[i].kind == "Boss1" ? f + enemies[i].bFrameOff : f, scale: 1) }
        if enemies[i].kind == "Boss1" && enemies[i].lift == 0 && enemyCanFall(i) {
            // v4.182: Boss1 fall entries — #4/state 0x0d (file 0xA783F: counter +0x93
            // = 6, return +0x97 = 0x0d) and #3/state 0x36 (file 0xA7FAB: counter 0,
            // return 0x36, gated by canMove). Flat MAPBOSS1 never triggers this.
            let atk = enemies[i].bs - 10
            if atk == 3 { startEnemyFall(i, ret: 0x0d, vx: 0, counter: 6); return }
            if atk == 2 && enemyCanMoveGate(i, enemies[i].x, enemies[i].y) { startEnemyFall(i, ret: 0x36, vx: 0, counter: 0); return }
        }
        // v4.229: Boss1 quake attacks #4 (8 dmg, t 1-10) and #5 (6 dmg,
        // t 48-53) use scanQuakeAttack (file 0xA9710), which only hits a
        // grounded player (airborne flag) — jumping dodges both.
        let playerGrounded = jumpT < 0 && fallT < 0 && dropT < 0 && pz == 0
        for w in a.win where w.dmg >= 1000 && t > w.lo && t < w.hi && playerGrounded && invuln == 0 && godTimer == 0 && !playerDead { if enemies[i].kind == "Boss1" { enemies[i].bHitFlag = true }; hurtPlayer(w.dmg - 1000); break }
        // v4.229: Boss1 throw depth +-16 / front 90 widen the pre-filter;
        // depth is tightened back to <14 below for other kinds/scans.
        for w in a.win where w.dmg < 1000 && f > w.lo && f < w.hi && abs(dx) < (enemies[i].kind == "Boss1" ? 90 : 70) && abs(dy) < 17 && invuln == 0 && godTimer == 0 && !playerDead {
            if enemies[i].kind != "Boss1", abs(dy) >= 14 { continue }
            if enemies[i].kind == "Boss1" {
                // v4.229: Boss1 scanAttack (file 0xA8C10) box is in the
                // facing direction with a depth and a z check; the #5 throw
                // (8 dmg) reaches front 0-90 px at depth +-16. Front is
                // measured from the boss centre; -20 allows body overlap.
                // z: |player lift - boss lift| < 40 (interpretation of the
                // exe z interval; a jump apex at pz 48 clears a grounded scan).
                let front = enemies[i].node.facingLeft ? -dx : dx
                let isThrow = enemies[i].bs - 10 == 4 && w.dmg == 8
                if isThrow {
                    guard front >= 0, front <= 90, abs(dy) <= 16, abs(pz - enemies[i].lift) < 40 else { continue }
                } else {
                    guard front >= -20, front < 70, abs(dy) < 14, abs(pz - enemies[i].lift) < 40 else { continue }
                }
            }
            if enemies[i].kind == "Boss1" { enemies[i].bHitFlag = true }
            var dmg = w.dmg
            if enemies[i].kind == "Trans1", enemies[i].contactDmg > 0 { dmg = enemies[i].contactDmg }   // v4.228: variant dmg
            if enemies[i].kind == "Motor", stage == "MAP004", enemies[i].bs < 12 { dmg += 1 }   // v4.228: 8/9, 3/4, 1/2 pairs
            hurtPlayer(dmg); break
        }
        if t >= a.len - 1 {
            if enemies[i].kind == "Boss1" {
                // v4.163: exe attack exits (no generic cooldown). #1/#3/#4 return to idle.
                // v4.167: the #6/#2/#5 exits depend on +0x99. Post-transform: #6 hash
                // odd repeats the stomp, even goes to state 0x12 (file 0xA6CD4); #2/#5
                // wait on the last frame until (boss x + target y - boss y) is odd,
                // then state 0x12 (file 0xA7C3B). Pre-transform: #6 goes to 0x12 on
                // hash % 3 == 0, else idle (file 0xA6D04); #2/#5 return straight to
                // idle with +0x8b reset (file 0xA7C6E).
                let atk = enemies[i].bs - 10
                if atk == 5 {
                    if enemies[i].bTransformed {
                        let parity = (Int(px) + Int(mapH - py) + Int(enemies[i].x) + Int(mapH - enemies[i].y)) & 1
                        if (parity ^ Int.random(in: 0..<2, using: &rng)) == 1 { enemies[i].bt = 0; return }
                        boss1Teleport(i)
                    } else if Int.random(in: 0..<3, using: &rng) == 0 { boss1Teleport(i) } else { boss1Idle(i) }
                } else if atk == 1 || atk == 4 {
                    if enemies[i].bTransformed {
                        let parity = (Int(enemies[i].x) + Int(mapH - py) - Int(mapH - enemies[i].y)) & 1
                        if parity == 0 { enemies[i].bt = a.len - 1; return }
                        boss1Teleport(i)
                    } else { enemies[i].bHitCount = 0; boss1Idle(i) }
                } else { boss1Idle(i) }
            } else { enemies[i].bs = 0; enemies[i].bt = 0; enemies[i].fr = nil; enemies[i].cooldown = 45 }
        }
    }

    /// MegatronBoss (v4.173): ctor file 0x121A70 (state 2, frame 10, facing left,
    /// HP 600, gems 7, home (246,357)); process file 0x121E30 (jump table file
    /// 0x121C4C, states 1..121); setAttacked file 0x1272D0; scanAttack/scanAttack2
    /// files 0x126830/0x126B70. Idle state 1: frame 400+t%98, decision every 25
    /// ticks (file 0x121EDE): rand%100 -> state 28; |dy|<10 and 10<|dx|<70 ->
    /// rand%3 state 101, rand%5 state 105, rand%3 state 25; 70<|dx|<110 ->
    /// rand%3 state 101, rand%3 state 104, rand%3 state 28, rand%5 state 105,
    /// rand%3 state 25; otherwise rand%70 gate -> rand%50 state 30 (walk),
    /// rand%7 state 2, rand%7 state 4, rand%7 state 5, rand%4 state 10.
    /// Attacks: 101 frame 1272+t (scan 6 at 1278..1285), 102 frame 1291+t
    /// (6 at 1304..1309), 103 frame 1316+t (12 at 1333..1338), 25 frame 1565+t
    /// (9 at 1569..1590), 28 frame 2870+t, 29 frame 2905+t (10 at 2913..2930),
    /// 104 frame 2800+t unhittable, 105 frame 2739+t unhittable. Reactions
    /// 6/7/8 frames 847/891/935+t; transition 9 frame 3068+t unhittable; death
    /// 118. v4.176: dash state 20 (frame 1880+t, handler file 0x1230C3, entered
    /// from walk state 30 at file 0x122BCC) and throw chain 55 (frame 308+t, file
    /// 0x124DC9, from state 2 file 0x122259) -> 54 (frame 1101+t, file 0x124B10)
    /// -> 108 (frame 1130+t, file 0x124C47) ported; Event1/2 dialogue ported
    /// (dialogs MAPBOSS4/MAPBOSS4_END). Thunder states 70-75/107 have no state
    /// write anywhere in the exe (static search of +0x42 writes) and
    /// scanThunderAttack (file 0x127610) is only reached virtually — treated as
    /// unreachable in 1P. Deviations: dash/throw entry conditions and damage
    /// approximated; scan boxes approximated (|dx|<70, |dy|<14); guard reaction
    /// not distinct.
    private func stepMegatron(_ i: Int, dx: CGFloat, dy: CGFloat) {
        if enemies[i].mHold > 0 { enemies[i].mHold -= 1 }
        let t = enemies[i].bTick
        func setState(_ s: Int) { enemies[i].bState = s; enemies[i].bTick = 0 }
        func scan(_ dmg: Int) {
            if abs(dx) < 70 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(dmg) }
        }
        func walk(_ speed: CGFloat) {
            enemies[i].node.facingLeft = dx < 0
            let nx = enemies[i].x + (abs(dx) > 20 ? (dx > 0 ? speed : -speed) : 0)
            if walkable(nx, enemies[i].y) { enemies[i].x = nx }
            let ny = enemies[i].y + (abs(dy) > 2 ? (dy > 0 ? 0.5 : -0.5) : 0)
            if walkable(enemies[i].x, ny) { enemies[i].y = ny }
        }
        switch enemies[i].bState {
        case 1:
            enemies[i].fr = 400 + t % 98
            enemies[i].node.facingLeft = dx < 0
            if t > 0 && t % 25 == 0 {
                if Int.random(in: 0..<100, using: &rng) == 0 { setState(28) }
                else if abs(dy) < 10 && abs(dx) > 10 && abs(dx) < 70 {
                    if Int.random(in: 0..<3, using: &rng) == 0 { setState(101) }
                    else if Int.random(in: 0..<5, using: &rng) == 0 { setState(105) }
                    else if Int.random(in: 0..<3, using: &rng) == 0 { setState(25) }
                } else if abs(dx) > 70 && abs(dx) < 110 {
                    if Int.random(in: 0..<3, using: &rng) == 0 { setState(101) }
                    else if Int.random(in: 0..<3, using: &rng) == 0 { setState(104) }
                    else if Int.random(in: 0..<3, using: &rng) == 0 { setState(28) }
                    else if Int.random(in: 0..<5, using: &rng) == 0 { setState(105) }
                    else if Int.random(in: 0..<3, using: &rng) == 0 { setState(25) }
                } else if Int.random(in: 0..<70, using: &rng) == 0 {
                    if Int.random(in: 0..<50, using: &rng) == 0 { setState(30) }
                    else if Int.random(in: 0..<7, using: &rng) == 0 { setState(2) }
                    else if Int.random(in: 0..<7, using: &rng) == 0 { setState(4) }
                    else if Int.random(in: 0..<7, using: &rng) == 0 { setState(5) }
                    else if Int.random(in: 0..<4, using: &rng) == 0 { setState(10) }
                }
            }
        case 2: enemies[i].fr = 499 + t % 41; walk(1); if t > 80 { setState(abs(dx) > 70 && abs(dx) < 170 ? 55 : 1) }   // v4.176: exe state 2 -> 55 (file 0x122259)
        case 3: enemies[i].fr = 541 + t % 46; walk(1); if t > 90 { setState(1) }
        case 4: enemies[i].fr = 588 + t % 46; walk(1); if t > 90 { setState(1) }
        case 5: enemies[i].fr = 817 + t % 27; walk(1.5); if t > 60 { setState(1) }
        case 30: enemies[i].fr = t % 24; walk(1); if t > 90 { setState(abs(dx) > 80 ? 20 : 1) }   // v4.176: exe state 30 -> 20 dash (file 0x122BCC)
        case 20:   // v4.176 dash: frame 1880+t, rushes the player (scanDashAttack file 0x126E90)
            enemies[i].fr = 1880 + t
            enemies[i].node.facingLeft = dx < 0
            let nx = enemies[i].x + (dx > 0 ? 4 : -4)
            if walkable(nx, enemies[i].y) { enemies[i].x = nx }
            if abs(dx) < 40 && abs(dy) < 14 { scan(10) }
            if t >= 30 { setState(1) }
        case 55:   // v4.176 throw wind-up: frame 308+t
            enemies[i].fr = 308 + t; enemies[i].node.facingLeft = dx < 0
            if t >= 40 { setState(54) }
        case 54:   // v4.176 throw: frame 1101+t, unhittable while hit count <= threshold (file 0x124B31)
            enemies[i].fr = 1101 + t; lunge(i, frame: 1101 + t)
            if t >= 28 { setState(108) }
        case 108:   // v4.176 throw follow-through: frame 1130+t
            enemies[i].fr = 1130 + t; lunge(i, frame: 1130 + t)
            if (1140...1160).contains(1130 + t) { scan(10) }
            if t >= 40 { setState(1) }
        case 31: enemies[i].fr = 25 + t % 18; walk(1); if t > 60 { setState(1) }
        case 10:
            if t == 0 { sfxAt(91, x: enemies[i].x) }   // v4.230 (A6): TELEST
            // v4.229: teleport chain 10 -> 11 -> 12/13. State 10 is
            // invulnerable for 15 ticks (file 0x125CA6), then state 11
            // teleports beside the player (file 0x125D03).
            enemies[i].fr = 1646 + t
            if t >= 15 { setState(11) }
        case 11:
            // Teleport to player x +-40 -> state 12, or x +-110 -> state
            // 13 (branch/side criteria not decoded: random branch, side =
            // the side the boss is currently on, facing the player).
            let side: CGFloat = enemies[i].x >= px ? 1 : -1
            if Int.random(in: 0..<2, using: &rng) == 0 {
                enemies[i].x = px + side * 40; enemies[i].y = py; setState(12)
                GameLog.log("BOSS4 teleport near pos=(\(Int(enemies[i].x)),\(Int(mapH - enemies[i].y))) state=12")
            } else {
                enemies[i].x = px + side * 110; enemies[i].y = py; setState(13)
                GameLog.log("BOSS4 teleport far pos=(\(Int(enemies[i].x)),\(Int(mapH - enemies[i].y))) state=13")
            }
            enemies[i].node.facingLeft = enemies[i].x > px
            enemies[i].fr = 2943
            sfxAt(92, x: enemies[i].x)   // v4.230 (A6): TELEEND
        case 12:
            // Frame 2943+t, scan 10 dmg on frames 2953-2961, 27 ticks ->
            // state 25 (file 0x125EF3).
            enemies[i].fr = 2943 + t; lunge(i, frame: 2943 + t)
            if (2953...2961).contains(2943 + t) { scan(10) }
            if t >= 27 { setState(25) }
        case 13:
            // Far teleport lands into state 28 (file 0x125F8A).
            enemies[i].fr = 2870; setState(28)
        case 21:
            // v4.229: state 104 fall branch (file 0x123DC2) — descend
            // until grounded, then wait (state 1). Lift is normally 0 in
            // the port, so 104 usually takes the land branch directly.
            enemies[i].fr = 2823
            enemies[i].lift = max(0, enemies[i].lift - 4)
            if enemies[i].lift <= 0 { setState(1) }
        case 101:
            enemies[i].fr = 1272 + t; lunge(i, frame: 1272 + t)
            if (1279...1284).contains(1272 + t) { scan(6) }   // v4.229: window narrowed 1 each side
            if t >= 18 { setState(102) }
        case 102:
            enemies[i].fr = 1291 + t; lunge(i, frame: 1291 + t)
            if (1305...1308).contains(1291 + t) { scan(6) }   // v4.229
            if t >= 24 { setState(103) }
        case 103:
            enemies[i].fr = 1316 + t; lunge(i, frame: 1316 + t)
            if (1334...1337).contains(1316 + t) { scan(12) }   // v4.229
            if t >= 29 { setState(1) }
        case 25:
            enemies[i].fr = 1565 + t; lunge(i, frame: 1565 + t)
            if (1570...1589).contains(1565 + t) { scan(9) }   // v4.229
            if t >= 37 { setState(1) }
        case 28:
            enemies[i].fr = 2870 + t; lunge(i, frame: 2870 + t)
            if t >= 34 { setState(29) }
        case 29:
            enemies[i].fr = 2905 + t; lunge(i, frame: 2905 + t)
            if (2914...2929).contains(2905 + t) { scan(10) }   // v4.229
            if t >= 26 { setState(1) }
        case 104:
            // v4.229: 14 dmg in a box x +-35 / depth +-8; counter > 23
            // lands to wait (state 1) when grounded, else falls (state
            // 21) (file 0x123DC2). Scan window kept at frames 2810-2823.
            enemies[i].fr = 2800 + t; lunge(i, frame: 2800 + t)
            if (2810...2823).contains(2800 + t), abs(dx) <= 35, abs(dy) <= 8,
               invuln == 0, godTimer == 0, !playerDead { hurtPlayer(14) }
            if t > 23 { setState(enemies[i].lift <= 0 ? 1 : 21) }
        case 105:
            // v4.229: 12 dmg, ~59 ticks (file 0x12326C).
            enemies[i].fr = 2739 + t; lunge(i, frame: 2739 + t)
            if (2750...2770).contains(2739 + t) { scan(12) }
            if t >= 59 { setState(1) }
        case 6: enemies[i].fr = 847 + t; if t > 30 { setState(1) }
        case 7: enemies[i].fr = 891 + t; if t > 30 { setState(1) }
        case 8: enemies[i].fr = 935 + t; if t > 30 { setState(1) }
        case 9: enemies[i].fr = 3068 + t; if t > 60 { setState(1) }
        case 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x4a, 0x4f:
            // v4.229: low-HP reactions 50-55/74/79 have distinct frame
            // areas (1055/1604/1913) and frame-record knockback; the hold
            // (mHold) freezes the counter. On exit, hit counter > 6 arms
            // the invulnerable teleport chain (state 10), and a close-range
            // light reaction (50/51, handler file 0x12474E) counterattacks
            // with state 25. Base-to-state mapping is an interpretation.
            let base = [0x32: 1055, 0x33: 1055, 0x34: 1604, 0x35: 1604,
                        0x36: 1913, 0x37: 1913, 0x4a: 1604, 0x4f: 1913][enemies[i].bState] ?? 1055
            enemies[i].fr = base + t
            if enemies[i].mHold == 0 { lunge(i, frame: base + t) }   // frame-record knockback (not during the hold freeze)
            if enemies[i].mHold > 0 { enemies[i].bTick -= 1 }   // hold freezes the counter (end-of-step += 1 cancels)
            else if t > 25 {
                if enemies[i].bHitCount > 6 {
                    enemies[i].bHitCount = 0; setState(10)
                    GameLog.log("BOSS4 hit counter >6, teleport chain")
                } else if (enemies[i].bState == 0x32 || enemies[i].bState == 0x33), abs(dx) < 70, abs(dy) < 10 {
                    setState(25)
                    GameLog.log("BOSS4 close-range counterattack state 25")
                } else { setState(1) }
            }
        case 118:
            // v4.229: death chain 118 -> 119 (fly home (378,319)) -> 116
            // (event pose: end dialog + SpecialKey) -> 120 (counter > 224
            // spawns ItemEnergy2 at (370,319)). NO gem drop. Durations /
            // frames for 119/116/120 are interpretations (device check).
            enemies[i].fr = 1646 + min(t, 40)
            if t == 1 { startQuake(2); Sfx.playSound(17) }
            if t == 30 { spawnPang(x: enemies[i].x, y: enemies[i].y) }
            if t > 90 { setState(119) }
        case 119:
            enemies[i].fr = 400 + t % 98
            enemies[i].node.facingLeft = enemies[i].x > 378
            let hx: CGFloat = 378, hy = sceneY(319)
            if abs(enemies[i].x - hx) > 2 { enemies[i].x += enemies[i].x < hx ? 2 : -2 } else { enemies[i].x = hx }
            if abs(enemies[i].y - hy) > 1 { enemies[i].y += enemies[i].y < hy ? 1 : -1 } else { enemies[i].y = hy }
            if enemies[i].x == hx, enemies[i].y == hy { setState(116); GameLog.log("BOSS4 death home (378,319), event pose") }
        case 116:
            enemies[i].fr = 499 + t % 41
            if t == 0 {
                startDialog("MAPBOSS4_END")   // ControlBoss4Event2
                dropItem("SpecialKey", n: 1, x: 340, y: sceneY(321))   // v4.228 key drop, kept coherent with the chain
                GameLog.log("BOSS4 SpecialKey dropped pos=(340,321) keys=\(specialKey)")
            }
            if t > 60 { setState(120) }
        case 120:
            enemies[i].fr = 1646 + 40
            if t > 224, bossEndPhase < 2 {
                bossEndPhase = 2
                dropItem("ItemEnergy2", n: 1, x: 370, y: sceneY(319))
                GameLog.log("BOSS4 ItemEnergy2 pos=(370,319) counter>224, no gem")
            }
        default:
            setState(1)
        }
        enemies[i].bTick += 1
        enemies[i].age += 1
    }

    /// Boss3 (v4.172): Boss3::process (file 0xE22D0), Cooler ctor/process/show/
    /// setAttacked/scanBlow (files 0xE1990/0xE1A90/0xE1AF0/0xE1F60/0xE1FA0),
    /// CoolerShow (files 0xE17A0/0xE17F0/0xE1950), RedAlert (files 0xE2060/0xE20B0/
    /// 0xE2170), LaserPortServer/Client (files 0xE0D00/0xE0E40, 0xDFE20/0xDFF50),
    /// Laser (files 0xDF540/0xDF600/0xDFBA0), ControlEndBoss3 (file 0xDD8C0).
    /// Cooler states (+0x1d): 0 idle frame 71 until Boss3 sets +0x55 (event start,
    /// sound 85); 1 spin-up (sound 86 loop, +0x4d 50 counts down in tiers, then 2);
    /// 2 running (frame 71/77 by HP<100 blink, +age%3 while blowing; blow flag
    /// +0x56 turns on after rand%100+120 ticks for 400 ticks, sound 87, scanBlow);
    /// 3 hurt 10 ticks (frame 74, scanBlow continues if blowing); 4 death (quake
    /// type 1 x2, EffectPang x3, sounds 17 and 84, no gems). Boss3 also forces all
    /// living coolers to blow for 400 ticks on its 1380-tick cycle (+0x28) and sets
    /// laser style 6 at timer 200 of 600 (+0x20); destroyed count speeds the
    /// RedAlert (states 1/2/3) and shortens the laser interval (+0x5e 40/15/10).
    /// Laser ports: 9 at x 1281+40i, y 162 and 11 at x 1281+40i, y 250 (client
    /// ctor file 0xDFE20); bolts vx -4.5/0/+4.5, vy +5 (map), 10 damage.
    /// v4.175: art is B3BACK (da3[85] NFS + da4[2] PSP, POWBOSS.PAL da1[10], slot 14
    /// from loadBoss3Stage file 0xDE290) drawn as PSP sprites: cooler 71/74/77-79,
    /// CoolerShow death 80-95, RedAlert 45-47, laser bolts 53-70. LaserPortClient
    /// caps (sprite 25, charging 27-44) are not drawn — the background already
    /// paints the caps. Deviations: scanBlow summed push is applied as direct displacement
    /// (exe sums velocity into the player, whose friction model is not ported);
    /// laser port selection/timing is approximated from the server styles.
    /// v4.229: scanBlow push now sums across coolers (file 0xE1FA0); the
    /// exe sums into player velocity with friction, which the port does
    /// not model, so the summed displacement is applied directly (no cap).
    /// All coolers destroyed: ControlEndBoss3 (file 0xDD8C0) victory pose
    /// + fade over ~200 ticks, then the next stage (no 240-tick timer).
    private func stepCoolers() {
        stepCoolerDeaths()   // v4.175: runs even after the last cooler is removed
        stepCreateRoach()    // v4.179: control runs to counter 280 even if coolers end
        let idxs = enemies.indices.filter { enemies[$0].kind == "Cooler" }
        if idxs.isEmpty {
            if coolerSeen, !playerDead {
                // v4.287: ControlEndBoss3 (ctor VA 0xA7240, process VA
                // 0xA72C0) exact timing. Counter 0..200: palette steps
                // every 8 ticks toward G/B divided by 3 (dark red
                // shift, ported as a stepped red overlay); quake(1)
                // every 8 ticks throughout; after 99, triple
                // EffectPang bursts at counter%50 in {0,2,6,20,30,38,46}
                // around the cooler bank (z 604). At 201 the victory
                // pose (pending 0x48) locks the player — before that
                // the player is free, as in the exe. Fade
                // fadeInOutBlack(300-counter) runs 200..291 and the
                // stage exits at counter 291 (NextStage 7, start 3),
                // before full black. The exe pauses while the player
                // is in a death state (0x3f/0x40), hence !playerDead.
                // Music volume fade is not ported (Bgm.volume is the
                // persisted user setting).
                bossClearTimer += 1
                let t = bossClearTimer
                if t == 1 { GameLog.log("BOSS3 coolers destroyed, ending counter start stage=MAPBOSS3"); Sfx.stopLoopSound(86) }   // v4.230 (A6)
                if t <= 200 { setBossTint(0.38 * CGFloat((t / 8) * 8) / 200) }
                if t % 8 == 0 { startQuake(1) }
                if t > 99, [0, 2, 6, 20, 30, 38, 46].contains(t % 50) {
                    let groups: [Int: [(CGFloat, CGFloat)]] = [
                        0: [(1750, 110), (1700, 130), (1720, 190)],
                        2: [(1720, 120), (1610, 180), (1600, 140)],
                        6: [(1650, 130), (1620, 160), (1710, 210)],
                        20: [(1380, 150), (1350, 190), (1410, 140)],
                        30: [(1550, 130), (1580, 150), (1510, 180)],
                        38: [(1450, 120), (1530, 210), (1620, 148)],
                        46: [(1460, 130), (1540, 180), (1580, 140)]]
                    for (bx, by) in groups[t % 50] ?? [] {
                        let ex = bx + CGFloat(Int.random(in: 0..<128, using: &rng))
                        let ey = by + CGFloat(Int.random(in: 0..<32, using: &rng))
                        spawnPang(x: ex, y: sceneY(ey) + 40)
                    }
                    if t % 50 == 0 || t % 50 == 6 { Sfx.playSound(17) }
                }
                if t == 201 { victoryLock = true; GameLog.log("BOSS3 victory pose counter=201, fade to black") }
                if t > 200 { setBossFade(CGFloat(t - 200) / 100) }
                if t >= 291 { setBossTint(0); GameLog.log("BOSS3 ending exit counter=291"); finishBoss() }
            }
            return
        }
        // Event start: Control2Boss3 dialog done -> Boss3 sets +0x55 on all coolers
        // and RedAlert state 1 (file 0xE232B).
        if !boss3Active, bossWalkDone, !dialogActive {
            boss3Active = true; boss3Timer = 0
            boss3MusicPhase = 2; Bgm.play(11)   // v4.230 (A1): fight track
            Sfx.startLoopSound(86, volumeScale: 0.45)   // v4.230 (A6): cooler spin PWFAN2 loop
            for i in idxs where enemies[i].bState == 0 { enemies[i].bState = 1; Sfx.playSound(85) }
            GameLog.log("BOSS3 event start: coolers spin up")
        }
        let destroyed = 3 - idxs.filter { enemies[$0].bState != 4 }.count
        // Boss3 forced-blow cycle: +0x28 counts to 1380, then every living cooler
        // blows for 400 ticks (file 0xE2626). Only while the event runs.
        if boss3Active {
            boss3Timer += 1
            if boss3Timer == 200 { GameLog.log("BOSS3 laser style 6") }
            if boss3Timer >= 1380 {
                boss3Timer = 0
                for i in idxs where enemies[i].bState == 2 || enemies[i].bState == 3 {
                    enemies[i].bPhase = 1; enemies[i].bArea = 400
                }
                GameLog.log("BOSS3 forced blow 400 ticks")
            }
        }
        var push: CGFloat = 0
        for i in idxs {
            enemies[i].bTick += 1
            let age = enemies[i].bTick
            switch enemies[i].bState {
            case 0:
                enemies[i].fr = 71
            case 1:   // spin-up: +0x49 delay, then +0x4d tiers down to 0 -> state 2
                enemies[i].fr = 71
                if enemies[i].mHold > 0 { enemies[i].mHold -= 1 }
                else if enemies[i].bTargetX <= 0 { enemies[i].bState = 2; enemies[i].bTargetY = 0 }
                else {
                    let c = enemies[i].bTargetX
                    enemies[i].bTargetX = c - (c < 5 ? 1 : (c < 15 ? 2 : (c < 35 ? 3 : 5)))
                    enemies[i].mHold = Int(enemies[i].bTargetX)
                }
            case 2, 3:
                let hurt = enemies[i].bState == 3
                let base = hurt ? 74 : (enemies[i].state.hp < 100 && age % 10 >= 4 ? 77 : 71)
                enemies[i].fr = enemies[i].bPhase == 1 ? base + age % 3 : base
                if enemies[i].bPhase == 1 {
                    // scanBlow (file 0xE1FA0): grounded player, push by distance band.
                    if !playerDead, jumpT < 0, fallT < 0 {
                        let d = enemies[i].x - px
                        push += d > -20 && d < 100 ? 2 : (d >= 100 && d < 200 ? 1 : (d >= 200 && d < 350 ? 0.5 : 0))   // v4.229: scanBlow (file 0xE1FA0) sums across coolers, not strongest-only
                    }
                    enemies[i].bArea -= 1
                    if enemies[i].bArea <= 0 { enemies[i].bPhase = 0; enemies[i].bTargetY = 0 }
                } else if !hurt {
                    enemies[i].bTargetY += 1
                    if enemies[i].bTargetY > CGFloat(120 + Int.random(in: 0..<100, using: &rng)) {
                        enemies[i].bPhase = 1; enemies[i].bArea = 400; Sfx.playSound(87)
                    }
                }
                if hurt {
                    enemies[i].bHitCount -= 1
                    if enemies[i].bHitCount <= 0 { enemies[i].bState = 2 }
                }
            case 4:   // death (file 0xE1E00): one-shot effects, then remove
                if age == 1 {
                    // v4.179: Boss3::process (files 0xE23AE/0xE247D/0xE2548) inlines the
                    // CreateRoach ctor (file 0xE2730) when a Cooler dies while another
                    // Cooler is still alive; type = rand & 1.
                    if idxs.contains(where: { enemies[$0].bState != 4 }) {
                        let type = Int.random(in: 0...1, using: &rng)
                        createRoach.append((type: type, t: 0))
                        GameLog.log("CREATEROACH start type=\(type) stage=MAPBOSS3")
                    }
                    startQuake(1); Sfx.playSound(17)
                    spawnPang(x: enemies[i].x, y: enemies[i].y)
                    // v4.175: Cooler frame 0 triggers CoolerShow state 1 (process file
                    // 0xE17F0): sprites 80-95 fly left/up, blinking, then delete.
                    let dn = ActorNode(set: "B3BACK"); dn.zPosition = 2000 - enemies[i].y; addChild(dn)
                    coolerDeaths.append((node: dn, x: enemies[i].x - 17, top: (mapH - enemies[i].y) - CGFloat(enemies[i].m7a), t: 0))
                    enemies[i].node.isHidden = true
                }
                if age == 3 {
                    spawnPang(x: enemies[i].x - 10, y: enemies[i].y)
                    spawnPang(x: enemies[i].x + 10, y: enemies[i].y)
                    startQuake(1); Sfx.playSound(84)
                }
                if age > 4 { enemies[i].dead = true; enemies[i].dying = 0; enemies[i].node.removeFromParent() }
            default:
                enemies[i].bState = 0
            }
        }
        if push > 0, !playerDead, walkable(px - push, py) { px -= push }
        stepBoss3Lasers(destroyed: destroyed)
        stepRedAlert(destroyed: destroyed)
    }

    /// CreateRoach (ctor file 0xE2730, process file 0xE2750): counter +0x4, type +0xc.
    /// Every 10 ticks an EffectQuake(1). Type 0 spawns Roach (ctor file 0xFE900) at
    /// counters 100 (1532,191), 120 (1592,216), 150 (1436,226), 170 (1362,206), then
    /// ItemEnergy1 at 200 (CPU (1346,240) / FAN (1316,192)). Type 1 spawns Roach at
    /// 200 (1512,194), 220 (1582,216), 240 (1406,240), 260 (1372,206), then
    /// ItemEnergy3 at 270 (CPU (1326,230) / FAN (1356,204)). Deletes after counter 280.
    private func stepCreateRoach() {
        guard !createRoach.isEmpty else { return }
        for i in createRoach.indices {
            createRoach[i].t += 1
            let t = createRoach[i].t
            if t % 10 == 0 { startQuake(1) }
            let roaches: [Int: (CGFloat, CGFloat)] = createRoach[i].type == 0
                ? [100: (1532, 191), 120: (1592, 216), 150: (1436, 226), 170: (1362, 206)]
                : [200: (1512, 194), 220: (1582, 216), 240: (1406, 240), 260: (1372, 206)]
            if let pos = roaches[t] {
                pending.append((1, "Roach", pos.0, sceneY(pos.1), [64, 32], nil, 0, 0, 0, 0, false))
                GameLog.log("CREATEROACH spawn Roach t=\(t) pos=(\(Int(pos.0)),\(Int(pos.1))) stage=MAPBOSS3")
            }
            if createRoach[i].type == 0, t == 200 {
                let pos: (CGFloat, CGFloat) = character == "FAN" ? (1316, 192) : (1346, 240)
                dropItem("ItemEnergy1", n: 1, x: pos.0, y: sceneY(pos.1))
            }
            if createRoach[i].type == 1, t == 270 {
                let pos: (CGFloat, CGFloat) = character == "FAN" ? (1356, 204) : (1326, 230)
                dropItem("ItemEnergy3", n: 1, x: pos.0, y: sceneY(pos.1))
            }
        }
        createRoach.removeAll { $0.t > 280 }
    }

    /// CoolerShow death (process file 0xE17F0, show file 0xE1950): state 1 (20 ticks)
    /// x -= 4, count 0->20; state 2 (20 ticks) x -= 2, count 20->0, then delete.
    /// Sprite 80 + (t/2) % 16; hidden when count % 4 == 0 (state 1) / % 3 == 0 (state 2);
    /// draw offset (-gapX, -count + gapY) from g_CoolerShowGap (DS:0x53D4).
    private func stepCoolerDeaths() {
        let gap: [(CGFloat, CGFloat)] = [(4, 2), (14, 6), (23, 16), (24, 28), (23, 16), (14, 6), (4, 2), (0, 0),
                                         (4, 2), (14, 6), (23, 16), (24, 28), (23, 16), (14, 6), (4, 2), (0, 0)]
        coolerDeaths = coolerDeaths.filter { d in
            var d = d; d.t += 1
            if d.t > 40 { d.node.removeFromParent(); return false }
            d.x -= d.t <= 20 ? 4 : 2
            let count = d.t <= 20 ? d.t : 40 - d.t
            let spr = 80 + (d.t / 2) % 16
            d.node.showSprite(spr)
            d.node.isHidden = count % (d.t <= 20 ? 4 : 3) == 0
            let g = gap[spr - 80]
            d.node.position = CGPoint(x: d.x - g.0, y: sceneY(d.top - CGFloat(count) + g.1))
            return true
        }
    }

    private func spawnPang(x: CGFloat, y: CGFloat) {
        let n = ActorNode(set: "ITEM17"); n.show(556)
        n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y
        addChild(n); pangs.append((n, 0))
    }

    /// LaserPortServer approximation: while the event runs, a bolt leaves a port
    /// near the player's x every interval ticks (40, then 15/10 as coolers fall —
    /// Boss3 writes +0x5e on each destruction, file 0xE23E2). Bolt velocity by
    /// style: vx -4.5/0/+4.5, vy +5 map px/tick; 10 damage (Laser scanAttack).
    private func stepBoss3Lasers(destroyed: Int) {
        if boss3Active, !playerDead {
            let interval = destroyed >= 2 ? 10 : (destroyed == 1 ? 15 : 40)
            if boss3Timer % interval == 0 {
                let top = Int.random(in: 0..<2, using: &rng) == 0
                let ports = top ? 9 : 11
                let near = max(0, min(ports - 1, Int((px - 1281) / 40)))
                let port = max(0, min(ports - 1, near + Int.random(in: -2...2, using: &rng)))
                let x = CGFloat(1281 + 40 * port), my: CGFloat = top ? 162 : 250
                let vx: CGFloat = [-4.5, 0, 4.5][Int.random(in: 0..<3, using: &rng)]
                // v4.175: B3BACK bolt sprite (Laser process file 0xDF600): spawn burst
                // 53-55 diagonal / 62-64 vertical for 3 ticks, then travel 60 / 69.
                let n = ActorNode(set: "B3BACK")
                n.position = CGPoint(x: x - 11, y: sceneY(my)); n.zPosition = 2500
                n.showSprite(vx == 0 ? 62 : 53)
                addChild(n)
                laserBolts.append((node: n, x: x, y: sceneY(my), vx: vx, age: 0))
                sfxAt(89, x: x, throttle: 9)   // v4.230 (A6): LaserPort PWLSHOOT
            }
        }
        laserBolts = laserBolts.filter { b in
            var b = b
            b.age += 1
            b.x += b.vx; b.y -= 5   // map vy +5 = scene y down
            b.node.position = CGPoint(x: b.x - 11, y: b.y)
            b.node.showSprite(b.age < 3 ? (b.vx == 0 ? 62 + b.age : 53 + b.age) : (b.vx == 0 ? 69 : 60))
            if abs(b.x - px) < 14 && abs(b.y - py) < 20 && jumpT < 0 && fallT < 0
                && invuln == 0 && godTimer == 0 && !playerDead {
                hurtPlayer(10); b.node.removeFromParent(); return false
            }
            if b.y < sceneY(320) || b.x < 1200 || b.x > 1800 { b.node.removeFromParent(); return false }
            return true
        }
    }

    /// RedAlert (ctor file 0xE2060 at (1635,183), sprite 45; show file 0xE2170 draws
    /// slot 14 at (x, y-100) = map (1635,83)): alarm light cycling sprites 45-47,
    /// faster as coolers are destroyed (states 1/2/3, process file 0xE20B0).
    private func stepRedAlert(destroyed: Int) {
        guard boss3Active else { redAlertNode?.isHidden = true; return }
        if redAlertNode == nil {
            let n = ActorNode(set: "B3BACK")
            n.position = CGPoint(x: 1635, y: sceneY(83)); n.zPosition = 2500
            addChild(n); redAlertNode = n
        }
        let period = destroyed >= 2 ? 10 : (destroyed == 1 ? 20 : 30)
        redAlertNode?.isHidden = false
        redAlertNode?.showSprite(45 + (boss3Timer / period) % 3)
    }

    /// Ock volley (state 2, 0x1147D9): frame 802 + t % 64, a homing Miss is fired at t == 24, the state ends at t == 44 (+ a guessed 90 tick rest).
    /// Ock does not die at HP 0 the first time: it enters the phase-2 transform (heals to 480); the second time it plays the defeat sequence.
    /// v4.229: Ock phase thresholds (file 0x13BC03) — phase 1 transforms
    /// at HP < 40 (not <= 0), phase 2 is defeated at HP < 4. Checked after
    /// every hit (all hit paths) and again at the top of stepOck. Returns
    /// true for Ocking2 in all cases so killEnemy never runs for it.
    private func ockIntercept(_ i: Int) -> Bool {
        guard enemies[i].kind == "Ocking2" else { return false }
        if enemies[i].bs >= 8 { enemies[i].state.hp = max(1, enemies[i].state.hp); return true }
        if !enemies[i].p2, enemies[i].state.hp < 40 {
            enemies[i].p2 = true; enemies[i].bs = 8; enemies[i].bt = 0
            enemies[i].stun = 0; enemies[i].react = 0; enemies[i].lift = 0
            GameLog.log("BOSS Ock transform hp=\(enemies[i].state.hp) (<40) stage=MAPOCK")
        } else if enemies[i].p2, enemies[i].state.hp < 4 {
            enemies[i].bs = 9; enemies[i].bt = 0
            enemies[i].stun = 0; enemies[i].react = 0
            bossClearTimer = max(bossClearTimer, 1)
            GameLog.log("BOSS Ock defeated hp=\(enemies[i].state.hp) (<4) stage=MAPOCK")
        }
        return true
    }

    private func stepOckVolley(_ i: Int) {
        // v4.229: missiles are 2 volleys of 2 at t 24 and t 44, state
        // duration 64 ticks -> land state 8 (bs 5) (file 0x13ADD6).
        enemies[i].bt += 1
        let t = enemies[i].bt
        enemies[i].fr = 802 + t % 64
        if t == 24 || t == 44 {
            for ox in [CGFloat(-10), 10] {
                let n = SKShapeNode(circleOfRadius: 5); n.fillColor = .orange; n.strokeColor = .red
                addChild(n)
                missiles.append(Missile(node: n, x: enemies[i].x + ox, y: enemies[i].y, vx: 0, vy: 0, ex: 40, ey: 40))
            }
            sfxAt(93, x: enemies[i].x)   // v4.230 (A6): MSSHOOT
            GameLog.log("BOSS Ock missile volley t=\(t) count=2")
        }
        if t >= 64 { enemies[i].bs = 5; enemies[i].bt = 0 }   // exe: state 2 -> 8 (land)
    }

    /// v4.229: Ock Popple projectile — straight vx +-8 at z +34 (drawn
    /// 34 px up), 11 damage. Hit test interpretation: |dx| < 14, |dy| < 16
    /// and player lift pz < 50 (grounded or low jump; the exe scanAttack
    /// z interval is not decoded). Expires off-arena / after 90 ticks.
    private func stepPoppleShots() {
        for i in poppleShots.indices.reversed() {
            var m = poppleShots[i]
            m.t += 1; m.x += m.vx
            m.node.position = CGPoint(x: m.x, y: m.y + 34); m.node.zPosition = 3000
            var gone = m.t > 90 || m.x < 0 || m.x > worldW
            if !playerDead, abs(m.x - px) < 14, abs(m.y - py) < 16, pz < 50 {
                gone = true
                if invuln == 0 && godTimer == 0 { hurtPlayer(11) }
            }
            if gone { m.node.removeFromParent(); poppleShots.remove(at: i) } else { poppleShots[i] = m }
        }
    }

    /// Ock loop (Ocking::process file 0x13A720, jump table file 0x13A5F4).
    /// bs: 0 wait (exe 1/0x11), 1 volley (2), 2 flight patrol (5), 3 taunt
    /// (0xd), 4 rest+heal (4), 5 land (8), 6 drop (6/7), 7 ground attack
    /// (3), 8 transform (0xc), 9 defeat spin (0x12), 10 fall (0x21), 11
    /// pose (0x14), 12 fade (0x15), 13 reposition (9).
    /// v4.229 (audit): wait is stationary 91 ticks, then 1/4 ground attack
    /// / 3/4 flight with the post-flight state preselected at flight start
    /// (missile 50% / taunt 37.5% / rest 12.5%, file 0x13A821); flight
    /// patrol accel 200/256 px/tick^2 toward the x=224 turn, speed cap
    /// +-16, y converges to map 190, z +2/tick to lift 110 (z 410), ends
    /// when z == 410 AND y == 190 AND x in 104-344, phase-1 frame
    /// 1457 - t%21 (file 0x13A8A8); ground attack fires a Popple
    /// projectile (vx +-8, z +34, 11 dmg, scanAttack file 0x13C810), 54
    /// ticks, repeats phase1 max 4 / phase2 max 6 via reposition state 9
    /// (file 0x13AB52); rest heal has no cap. Interpretations: y-converge
    /// rate 1 px/tick, phase-2 flight frame 1437 + t%21, reposition 30
    /// ticks toward the player, projectile shot tick 42 (kept), taunt/rest
    /// exit to land.
    private func stepOck(_ i: Int, dx: CGFloat, dy: CGFloat) {
        // Threshold safety net (hits already check via ockIntercept).
        if enemies[i].bs < 8 { _ = ockIntercept(i) }
        // v4.229: hit reaction 0x32-0x35 overlays the state machine; the
        // hold (5/8 ticks) freezes the reaction counter, then the frame
        // runs out the 20-tick reaction before the state resumes.
        if enemies[i].react != 0, enemies[i].bs < 8 {
            if enemies[i].mHold > 0 { enemies[i].mHold -= 1 }
            else {
                enemies[i].reactT += 1
                enemies[i].fr = enemies[i].reactBase + enemies[i].reactT
                if enemies[i].reactT >= enemies[i].reactDur { enemies[i].react = 0; enemies[i].reactT = 0 }
            }
            return
        }
        enemies[i].bt += 1
        let t = enemies[i].bt
        let phase2 = enemies[i].p2                                    // exe +0x84, set by the transform state 0xc
        func go(_ s: Int) { enemies[i].bs = s; enemies[i].bt = 0 }
        if enemies[i].bs < 8 && enemies[i].cooldown == 0 && enemies[i].lift < 30 && abs(dx) < 34 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead {
            enemies[i].cooldown = 45; hurtPlayer(18)                 // scanBodyAttack 18
        }
        switch enemies[i].bs {
        case 0:                                                       // wait: stationary 91 ticks (file 0x13A821)
            enemies[i].fr = 203 + t % 64
            enemies[i].lift = 0
            if t >= 91 {
                if Int.random(in: 0..<4, using: &rng) == 0 {
                    enemies[i].ockGround = 0; go(7)                   // 1/4 ground attack
                } else {
                    // 3/4 flight; preselect the post-flight state now:
                    // missile 50% / taunt 37.5% / rest 12.5%.
                    let r = Int.random(in: 0..<8, using: &rng)
                    enemies[i].ockNext = r < 4 ? 1 : (r < 7 ? 3 : 4)
                    enemies[i].ockVX = 0
                    go(2)
                }
            }
        case 2:                                                       // flight patrol (exe state 5, file 0x13A8A8)
            enemies[i].fr = phase2 ? 1437 + t % 21 : 1457 - t % 21
            enemies[i].ockVX += (enemies[i].x < 224 ? 200 : -200) / 256
            enemies[i].ockVX = max(-16, min(16, enemies[i].ockVX))
            enemies[i].x += enemies[i].ockVX
            let targetY = sceneY(190)
            if abs(enemies[i].y - targetY) <= 1 { enemies[i].y = targetY }
            else { enemies[i].y += enemies[i].y < targetY ? 1 : -1 }
            enemies[i].lift = min(110, enemies[i].lift + 2)
            if enemies[i].lift >= 110, enemies[i].y == targetY, enemies[i].x >= 104, enemies[i].x <= 344 {
                go(enemies[i].ockNext)
            }
        case 3:                                                       // taunt (exe state 0xd): frame 0x63c + t, 110 ticks
            enemies[i].fr = 1596 + t
            if t > 109 { go(5) }
        case 4:                                                       // rest (exe state 4): frame 0x1fc + t/2, heal 1 per 16 ticks (7 phase 2), NO cap (v4.229)
            enemies[i].fr = 508 + t / 2
            if t % (phase2 ? 7 : 16) == 0 { enemies[i].state.hp += 1 }
            if t / 2 > 98 { go(5) }
        case 5:                                                       // land (exe state 8): frame 0x602 + t%57, 71 ticks
            enemies[i].fr = 1538 + t % 57
            if t > 70 { go(6) }
        case 6:                                                       // drop (exe states 6/7): frame 0x5e1 + t, 18 ticks, lift 110 -> 0
            enemies[i].fr = 1505 + min(t, 18)
            enemies[i].lift = max(0, enemies[i].lift - 110 / 18)   // descend from current lift (transform may enter grounded)
            if t > 18 { enemies[i].lift = 0; go(0) }
        case 8:                                                       // phase 2 transform (exe state 0xc): frame 0x6ab + t, HP +3 every 2 ticks up to 0x1e0, 371 ticks
            enemies[i].fr = 1707 + min(t, 370)
            if t % 2 == 0 { enemies[i].state.hp = min(480, enemies[i].state.hp + 3) }
            if t > 370 { go(6) }
        case 9:                                                       // defeat spin (exe 0x12): frame 0x363 + t for 329 ticks
            enemies[i].fr = 867 + min(t, 329)
            if t > 329 { go(10) }
        case 10:                                                      // fall (exe 0x21): frame 0x4ae, z -= t each tick until it lands
            enemies[i].fr = 1198
            enemies[i].lift = max(0, enemies[i].lift - CGFloat(t))
            if enemies[i].lift <= 0 { startQuake(1); go(11) }   // v4.192: Ocking::process (file 0x13A720) state 0x21 fall -> canStandGround -> EffectQuake(1) (call file 0x13BA1C) -> state 0x14
        case 11:                                                      // after landing (exe 0x14): frame 0x4ae + t for 69 ticks, victory pose
            enemies[i].fr = 1198 + min(t, 68)
            victoryLock = !playerDead
            if t > 69 { go(12) }
        case 12:                                                      // fade out (exe 0x15): 100 ticks, then the end dialog (step())
            enemies[i].node.alpha = max(0, CGFloat(100 - t) / 100)
            setBossFade(CGFloat(t) / 100)
            if t > 99 { enemies[i].dead = true; enemies[i].dying = 1; victoryLock = false }
        case 13:                                                      // reposition (exe state 9): move toward the player, then repeat the ground attack
            if t == 1 { sfxAt(97, x: enemies[i].x) }   // v4.230 (A6): BOSSDASH
            enemies[i].fr = 203 + t % 64
            if abs(dx) > 40 { enemies[i].x += dx > 0 ? 3 : -3 }
            if abs(dy) > 2 { enemies[i].y += dy > 0 ? 1 : -1 }
            if t >= 30 { go(7) }
        default:                                                      // ground attack (exe state 3): frame 0x87f + t (phase 2: 0x81f + t), 54 ticks
            enemies[i].fr = (phase2 ? 2079 : 2175) + min(t, 53)
            enemies[i].lift = 0
            if t == 42 {
                // Popple projectile: vx +-8 toward the player, z +34, 11 dmg.
                let dir: CGFloat = dx >= 0 ? 1 : -1
                let n = SKShapeNode(circleOfRadius: 6); n.fillColor = .purple; n.strokeColor = .white
                addChild(n)
                poppleShots.append(PoppleShot(node: n, x: enemies[i].x, y: enemies[i].y, vx: dir * 8))
                sfxAt(95, x: enemies[i].x)   // v4.230 (A6): POPSHOOT
                GameLog.log("BOSS Ock Popple projectile vx=\(Int(dir * 8)) dmg=11")
            }
            if t >= 54 {
                enemies[i].ockGround += 1
                if enemies[i].ockGround < (phase2 ? 6 : 4) { go(13) }
                else { enemies[i].ockGround = 0; go(0) }
            }
        }
    }

    /// Miss (0xFB280): per axis a steering value e in 0..79 moves one step toward the target with probability 3/4 each tick; speed = (e*18 - 700)/256 px/tick;
    /// hits for 14 (0xFBAD0) inside a ~12x12 box. Expires after 150 ticks (guess; the exe explodes it at e == 10 / 69, i.e. when a steering axis saturates).
    private func stepMissiles() {
        for i in missiles.indices.reversed() {
            var m = missiles[i]
            m.t += 1
            if m.x > px { if Int.random(in: 0..<4, using: &rng) != 0 { m.ex = max(0, m.ex - 1) } } else if m.x < px { if Int.random(in: 0..<4, using: &rng) != 0 { m.ex = min(79, m.ex + 1) } }
            if m.y > py { if Int.random(in: 0..<4, using: &rng) != 0 { m.ey = max(0, m.ey - 1) } } else if m.y < py { if Int.random(in: 0..<4, using: &rng) != 0 { m.ey = min(79, m.ey + 1) } }
            m.x += (CGFloat(m.ex) * 18 - 700) / 256; m.y += (CGFloat(m.ey) * 18 - 700) / 256
            m.node.position = CGPoint(x: m.x, y: m.y); m.node.zPosition = 3000
            var gone = m.t > 150
            if !playerDead, abs(m.x - px) < 14, abs(m.y - py) < 16 {
                gone = true
                if invuln == 0 && godTimer == 0 { hurtPlayer(14) }
            }
            if gone { sfxAt(94, x: m.x, throttle: 10); m.node.removeFromParent(); missiles.remove(at: i) }   // v4.230 (A6): MSBLOW else { missiles[i] = m }
        }
    }

    /// v4.286: WalkBomb explosion area damage lives in walkBombExplode286
    /// (state 10, VA 0xF2131: player |dx|<50, |dy|<25, z window, dmg 13).
    /// killEnemy's generic hook stays a no-op so the blast fires once.
    private func explodeIfBomb(_ i: Int) {
    }

    /// v4.223: optional knockback source x. DOS player setAttacked
    /// separates the player from the attacker (hurt state + slide);
    /// the port had no separation, so a generic-contact enemy stayed
    /// overlapped, re-damaging after the 40-tick invulnerability while
    /// point-blank swings whiffed. Slide ~18px away over the hurt
    /// state (hurtVX applied in stepPlayer .hurt).
    private var hurtVX: CGFloat = 0
    /// v4.242 user-directed difficulty tuning: incoming damage scaled to
    /// 2/3 (enemy/boss contact, attacks, projectiles, and stage hazards
    /// that route through hurtPlayer — saws, armed mines, MAP002 electric
    /// boundary shock; Banana slip uses the same helper). DOS values are
    /// kept at every call site; only the HP subtraction is scaled, so
    /// retuning is this one constant pair. Rounding is to nearest, and a
    /// real hit (dmg > 0) always deals at least 1; the deliberate
    /// hurtPlayer(0) HighQuality counter-hit stays 0. Hurt tier/duration/
    /// invulnerability still key off the unscaled DOS damage, so knockdown
    /// protection in a gang-up is unchanged. Percentage/self-cost
    /// mechanics are NOT scaled: pit DeadFall percent, thunder HP -5,
    /// cave-collapse HP/3 toll.
    private static let incomingDamageScaleNum = 2
    private static let incomingDamageScaleDen = 3
    private func scaledIncomingDamage(_ dmg: Int) -> Int {
        guard dmg > 0 else { return 0 }
        let num = Self.incomingDamageScaleNum, den = Self.incomingDamageScaleDen
        return max(1, (dmg * num * 2 + den) / (2 * den))
    }
    /// v4.227 player hurt tiers: dmg < 4 light (10 ticks), 4...7 medium
    /// (20 ticks, interpretation), >= 8 knockdown + StandUp 44 (74 total,
    /// knockdown 30 interpretation). Airborne hit -> medium. Frame-record
    /// knockback slide always; invulnerability = hurt duration (entry/god
    /// invulnerability preserved via max). Sound tiers light 4 HITS /
    /// mid 6 HITB / heavy 7 HITH (+ 47 ELECBG). Unhittable during thunder
    /// and slip.
    private func hurtPlayer(_ dmg: Int, fromX: CGFloat? = nil) {
        if tagT >= 0 { return }   // v4.243: unhittable until the incoming character lands (world no longer freezes during tag)
        let scaled = scaledIncomingDamage(dmg)   // v4.242: HP loss only; tier below uses raw DOS dmg
        if case .thunder = pstate { return }
        if case .slip = pstate { return }
        if pitDeadT >= 0 { return }   // v4.232: already in A_DeadFall
        if fallT >= 0 {               // v4.232: hit while falling into a pit — damage only, the fall continues (no teleport rescue)
            if godTimer > 0 { return }
            pHP -= scaled; invuln = max(invuln, 20); player.flash()
            if pHP <= 0 { pHP = 0; fallT = -1; pz = 0; pstate = .dead; Sfx.play(character == "FAN" ? "DIE2P" : "DIE1P"); onStatus?("dead"); GameLog.log("DEAD cause=hit-fall dmg=\(scaled) raw=\(dmg) lives=\(lives) stage=\(stage)") }
            else { GameLog.log("HURT fall dmg=\(scaled) raw=\(dmg) hp=\(pHP)", key: "hurt") }
            return
        }
        let airborne = jumpT >= 0 || fallT >= 0
        if heights, inStage, let f = floorMap { if jumpT >= 0 || fallT >= 0 { jumpT = -1; fallT = -1; let h = f.z(Int(px), Int(mapH - py)); if f.isReal(h) { zAbs = CGFloat(h) } else { px = lastGood.x; py = lastGood.y; zAbs = lastGoodZ }; pz = 0 } }
        else if jumpT >= 0 { jumpT = -1; pz = 0; if inStage, !playerLandingOK(), !playerOverPit() { px = lastGood.x; py = lastGood.y } }   // v4.236: hit over a pit falls (idle check starts it), no teleport rescue
        if godTimer > 0 { return }
        landingEndT = 0; pz = 0; enterStand(); lastReleaseDirX = 0   // v4.265: pz reset clears a shock hop interrupted by a hit
        airAttackMove = -1; catchEnemyId = -1; queuedNext = false
        hurtTier = airborne ? 1 : (dmg < 4 ? 0 : (dmg < 8 ? 1 : 2))
        hurtDur = [10, 20, 74][hurtTier]
        pHP -= scaled; invuln = max(invuln, hurtDur)
        let frameVel = CGFloat(abs(player.frameVelX(chr?.hurtBase ?? 488)))
        let slide = max(1.2, frameVel)
        hurtVX = fromX.map { px >= $0 ? slide : -slide } ?? (player.facingLeft ? slide : -slide)
        player.flash()
        if pHP <= 0 {
            pHP = 0; pstate = .dead
            Sfx.play(character == "FAN" ? "DIE2P" : "DIE1P"); onStatus?("dead")
            GameLog.log("DEAD cause=hit dmg=\(scaled) raw=\(dmg) lives=\(lives) pos=(\(Int(px)),\(Int(py))) stage=\(stage.isEmpty ? "flat" : stage)")
        } else {
            pstate = .hurt(0)
            Sfx.playSound([4, 6, 7][hurtTier])
            if hurtTier == 2 { Sfx.playSound(47) }   // ELECBG heavy reaction
            GameLog.log("HURT dmg=\(scaled) raw=\(dmg) tier=\(hurtTier) dur=\(hurtDur) hp=\(pHP)", key: "hurt")
        }
    }

    private func spawn() {
        guard let cfg = cfg else { return }
        let kind = pool[Int.random(in: 0..<pool.count, using: &rng)]
        guard let k = cfg.enemies[kind] else { return }
        let fromLeft = Int.random(in: 0..<2, using: &rng) == 0
        let strong = false   // v4.225: the score%4==3 Stander1 variant was invented with the removed score system
        let x: CGFloat = k.still == true ? CGFloat(Int.random(in: 80..<max(81, Int(size.width) - 80), using: &rng)) : (fromLeft ? -10 : size.width + 10)
        let y = CGFloat(Int.random(in: Int(floorMin)...Int(floorMax), using: &rng))
        let node = ActorNode(set: k.set)
        addChild(node)
        nextID += 1
        let hp = strong ? k.hp[max(0, min(1, k.hp.count - 1))] : (k.hp.first ?? 1)
        enemies.append(Enemy(id: nextID, kind: kind, node: node, state: Combat.State(hp: hp), x: x, y: y, strong: strong))
        let sv = speeds(kind, nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        initEnemyZ(enemies.count - 1)   // v4.180: flat arena, z = BaseHeight
    }

    private func refreshPlayer() {
        guard let c = chr else { return }
        // v4.272: MAP000 east pedestal/terrace visual z (enemy twin
        // above). The fight is on the ground (300); the pedestal
        // structure that appears after the HQ dialogue is the step
        // up to the 364 terrace and the gate above. Drawing the
        // player at the map row put them on the platform front
        // face, floating over the canister. Offset north by
        // floorH-300 in this area only (v4.290: uncapped, camera
        // follows the drawn row);
        // stepping up snaps (the pedestal step), stepping back
        // down decays at fall speed instead of gliding/snap.
        if tickNow != lastVisualZTick {
            lastVisualZTick = tickNow
            let fh = floorH(px, py)
            // v4.290: no 80px cap. The gate shelf / canister top is
            // fh 475, so the DOS draw offset is 175; capping at 80
            // drew the player 95px south, on the canister side wall
            // below the rim, looking stuck/floating and unable to
            // go up (user video). stepFollowCamera now follows the
            // drawn row (py + playerVisualZ) in this area, so the
            // shelf and gate stay in view without the cap.
            var target: CGFloat = (stage == "MAP000" && px > 2550 && fh > 300 && fh < 900)
                ? CGFloat(fh - 300) : 0
            // v4.273: while airborne over higher floor, cap the
            // offset so pz + visualZ never exceeds the higher of
            // jump height and floor step — snapping the full +64
            // the tick the centre crossed the terrace edge drew the
            // sprite climbing the front wall (user video). Feet
            // reach the terrace top exactly as pz falls to the step.
            if jumpT >= 0 { target = min(target, max(0, target - pz)) }
            if target >= playerVisualZ { playerVisualZ = target }
            else { playerVisualZ = max(target, playerVisualZ - 6) }
        }
        player.position = CGPoint(x: px, y: py + pz + playerVisualZ + (dropT >= 0 ? dropZ : 0))   // v4.247: no descent; character materializes at ground point
        if inStage {
            // v4.214: follow/MAPOCK centres are clamped into the map for
            // the current viewport (clampedCamera; small maps like the
            // 336x240 special room centre with black fill), so the
            // expanded view never shows beyond the map edges during play.
            // v4.221: scripted cutscene centres (camOverride) are NOT
            // clamped — the exe pans to an exact DOS view centre and the
            // dialog bubble/speaker composition is authored against it;
            // clamping shifted the actors right of their bubbles whenever
            // the viewport outgrew the framing (Event3 on iPhone: guard
            // at centre+77, bubble tail pointing at empty space). The
            // expanded view may show black beyond the map edge during a
            // cutscene, which is the DOS composition preserved.
            if let o = camOverride {   // v4.153: scripted camera (ControlEvent1_2 pans DS:0x5d72/0x5d76); the follow cam resumes when it clears
                camBase = o; dosViewCentre = nil   // v4.222: a cutscene pan supersedes the entry framing
            } else if stage == "MAPOCK" {
                // v4.185: processBossOckViewBackXY (file 0x5BC90) locks the DOS view at
                // (64,16) every tick; centre of the 320x200 view is map (224,116), i.e.
                // scene (224, mapH-116) = (224,284) on the 496x400 FLOOROCK. Expanded
                // viewports show more around it: iPhone landscape (585 wide > the 496
                // map) centres the room horizontally; iPad landscape (480x360) clamps
                // the centre to (240,220).
                camBase = clampedCamera(CGPoint(x: 224, y: mapH - 116))
            } else {
                // v4.230 (P1): DOS deadzone follow (stepFollowCamera).
                // camBase was seeded from the DOS entry framing in
                // reset(), so there is no hold-then-snap jump; the
                // deadzone simply starts moving the camera when the
                // player leaves the DOS band. dosViewCentre is kept
                // only as the seed record.
                stepFollowCamera()
            }
            cam.position = CGPoint(x: camBase.x, y: camBase.y - quakeShift)   // v4.151: the quake shifts the view up (see stepQuake)
            updateBackdrop()   // v4.223: parallax back layer follows the camera
        }
        player.zPosition = 2000 - py
        player.alpha = tagT >= 0 ? tagAlpha : (invuln > 0 && invuln % 4 < 2 && levelUpT == 0 ? 0.5 : 1)   // v4.247: hidden until beam lands
        if pitLiftT >= 0 { player.show((character == "FAN" ? 2200 : 2213) + (pitLiftT / 2) % 24); return }   // v4.276: A_Lift frame = base + counter%24 (CPU 0x8a5 file 0x94D7D / FAN 0x898 file 0x9F13D; idiv remainder, not quotient) — the helicopter+rotor are parts of the player frame (CPU body 440, rotor 441..448), advancing every DOS tick; half rate at 60 ticks. v4.275 read it as counter/24 and /48, so the rotor barely moved, and FAN used the CPU base (empty frame 2224)
        if dropT >= 0 { if dropHalf { player.show((character == "FAN" ? 1756 : 1741) + max(dropT - 1, 0) % 9) } else { player.show(0) }; return }      // state 0x42 (0x94FC0): entrance frames 1741+counter%9 (CPU) / 1756+counter%9 (FAN), all present in the LV1..SP sets; state 0x41 (0x6e961): frame 0 while dropping in
        if levelUpT > 0 {       // A_LevelUpStart 0x4b212: player frame = 0x361 + counter (+0x12e, 0..0x99), same numbering in every level set
            player.show(0x361 + min(levelUpT - 1, 0x99)); return
        }
        if victoryLock { player.show(c.idle); return }   // v4.229: victory pose (exe state 0x54; frame base not decoded, idle frame used)
        switch pstate {
        case .idle where landingEndT > 0: player.show((character == "FAN" ? 311 : 306) + (16 - landingEndT))   // v4.226: A_Long/ShortRunJumpEnd frames
        case .idle where airAttackMove >= 0: player.show(attackFrame(airAttackMove, min(airAttackT, 20)))   // v4.227
        case .idle where jumpT >= 0 || fallT >= 0: player.show(jumpT >= 0 ? (jumpKind == 1 ? Self.shortFrames[min(jumpT, 30)] + runJumpFrameOffset : jumpKind == 2 ? 266 + runJumpFrameOffset + min(jumpT, 38) : Self.jumpFrame[jumpIdx]) : 150)
        case .idle:
            // v4.226: DOS animation counters, 1 tick/frame (was walkTick/2).
            // Walk CPU 62+counter%30, WalkUp 93+counter%30, Run
            // 124+counter%23; FAN walk 30+counter%44, up 75+counter%44,
            // run 120+counter%32 (A_Run frame exprs, player_states.json).
            // WalkFast/RunFast reuse the same bases. Stand: CPU
            // counter%61, FAN (counter/3)%29, cycling indefinitely.
            // v4.236: v4.226 switched to a guessed "bored pose" frame
            // 61 (CPU) / 29 (FAN) after 900 idle ticks, but those are
            // the EMPTY separator frames after the idle cycle (0 parts
            // in every CPU/FAN level set, verified in the packs), so
            // the player vanished after 15 s idle at 60 ticks/s
            // (user screenshot). Pure-vertical-down has no separate
            // DOS base in the audit, so it uses Walk.
            if moveState == .run {
                player.show(character == "FAN" ? 120 + max(0, runT - 1) % 32 : 124 + max(0, runT - 1) % 23)
            } else if walkTick > 0 {
                let base = walkUp ? (character == "FAN" ? 75 : 93) : c.walkBase
                player.show(base + max(0, walkTick - 1) % max(1, c.walkMod))
            } else {
                player.show(character == "FAN" ? (idleTick / 3) % 29 : idleTick % 61)
            }
        case .attack(let m, let t): player.show(attackFrame(m, t))
        case .shock(let t, _): player.show((character == "FAN" ? 694 : 695) + min(t, 34))   // v4.265: ActFAN/CPUSPARKSHOCK
        case .hurt(let t):
            // v4.227 tiers: light/medium hurt frames; knockdown pose then
            // StandUp (idle cycle) for the last 44 ticks.
            if hurtTier == 2, t >= 30 { player.show(character == "FAN" ? (t - 30) / 3 % 29 : (t - 30) % 61) }
            else { player.show(c.hurtBase + min(t, 19)) }
        case .powering(let charge): player.show((character == "FAN" ? 1519 : 1531) + (charge / 2) % 6)   // A_Powering
        case .catchHold: player.show(character == "FAN" ? 458 : 453)   // A_Catch hold frame
        case .slip(let t): player.show((character == "FAN" ? 1117 : 1127) + min(t, 60))   // v4.199 A_Slip frames
        case .thunder(let t): player.show((character == "FAN" ? 2225 : 2238) + min(t, 41))   // v4.199 A_ThunderAttack frames
        case .tired(_, let t): player.show((character == "FAN" ? 353 : 348) + t % 22)
        case .item(let k, let t): if let a = Self.useAnim[character]?[k] { player.show(a.base + t) }
        case .dead: player.show(c.deadFrame)
        }
    }

    private func updateDebug() {
        guard showDebug else { return }   // v4.201: layer is hidden while off (showDebug didSet), so stale children are invisible; skip the per-tick removeAllChildren
        debugLayer.removeAllChildren()
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: SKColor) {
            let n = SKShapeNode(rect: CGRect(x: x - w / 2, y: y, width: w, height: h))
            n.strokeColor = c; n.fillColor = .clear; debugLayer.addChild(n)
        }
        rect(px, py, 24, 42, .green)
        for e in enemies where !e.dead { let b = box(e.kind); rect(e.x, e.y + e.lift, b.hw * 2, b.h, .red) }   // v4.137: body box rides up with lift
        if case .attack(let m, let t) = pstate, let hp = player.hitPoint() {
            let active = moveSpec(m).scans.contains { t >= $0.lo && t <= $0.hi }
            let d = SKShapeNode(circleOfRadius: 4)
            d.position = CGPoint(x: px + hp.x, y: py + pz + hp.y)   // v4.138: hit point rides up with jump height
            d.fillColor = active ? .red : .yellow; d.strokeColor = .white
            debugLayer.addChild(d)
        }
    }
}
