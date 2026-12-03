import SpriteKit
import UIKit

/// Draws one frame (a list of sprite parts) of a sprite set and exposes the engine's attack hit point.
final class ActorNode: SKNode {
    let setName: String
    private let data: FrameSetJSON?
    private var cache: [Int: (SKTexture, CGSize)] = [:]
    private(set) var frameIndex = -1
    var facingLeft = false { didSet { xScale = facingLeft ? -1 : 1 } }

    init(set: String) {
        setName = set
        data = Library.frameSet(set)
        super.init()
    }
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    func show(_ f: Int) {
        guard let d = data, f >= 0, f < d.frames.count, f != frameIndex else { return }
        frameIndex = f
        removeAllChildren()
        let p = d.frames[f].p
        for i in 0..<(p.count / 3) {
            let idx = p[i * 3]
            var entry = cache[idx]
            if entry == nil, let t = Library.partTexture(set: setName, index: idx) { cache[idx] = t; entry = t }
            guard let e = entry else { continue }
            let n = SKSpriteNode(texture: e.0)
            n.anchorPoint = CGPoint(x: 0, y: 1)
            n.size = e.1
            n.position = CGPoint(x: p[i * 3 + 1], y: -p[i * 3 + 2])
            n.zPosition = CGFloat(i)
            addChild(n)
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

    func flash() {
        for case let s as SKSpriteNode in children { s.color = .red; s.colorBlendFactor = 0.7 }
        run(SKAction.sequence([SKAction.wait(forDuration: 0.12), SKAction.run { [weak self] in
            for case let s as SKSpriteNode in self?.children ?? [] { s.colorBlendFactor = 0 }
        }]), withKey: "flash")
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
    let enemies: [String: EnemyKind]
}

final class ArenaScene: SKScene {
    // ---- tuning (rules from the exe are in Combat.swift / docs; speeds are NOT recovered, these are guesses) ----
    private let tickRate = 30.0
    private let walkSpeed: CGFloat = 2.5
    private let floorMin: CGFloat = 50, floorMax: CGFloat = 190

    // ---- public controls ----
    var move = CGVector(dx: 0, dy: 0)
    var level = "1" { didSet { if oldValue != level { rebuildPlayer() } } }
    var glove = false
    var showDebug = false { didSet { debugLayer.isHidden = !showDebug } }
    /// "CPU" or "FAN"; changing it rebuilds the player and restarts.
    var character = "CPU" { didSet { if oldValue != character { rebuildPlayer(); reset() } } }
    /// Stage name ("MAP001"...) whose spawn list weights the enemy mix; "" = all kinds equally.
    var stageMix = "" { didSet { if oldValue != stageMix { buildPool(); reset() } } }
    var onStatus: ((String) -> Void)?
    var onStageChange: ((String) -> Void)?
    /// "" = flat arena; "MAP001".. = stage mode (scrolling map, FLOOR collision, spawn list).
    var stage = "" { didSet { if oldValue != stage { buildStage(); reset() } } }

    private enum PState { case idle, attack(Int, Int), hurt(Int), dead, item(Int, Int) }  // item(0 bomb | 1 mine, tick)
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
        var bs = 0, bt = 0     // MotorBoss approximate AI: state (0 idle, 1 show, 2 walk, 3 attack) and tick
        var fr: Int? = nil     // frame override
    }
    private static let speedTable: [String: (Int, Int)] = ["Stander1": (32, 40), "Tracer1": (40, 50), "Disc1": (40, 40), "Trans1": (192, 128), "Condens": (128, 64), "Motor": (128, 64), "Roach": (64, 32), "Mouse": (128, 192), "Monitor": (200, 80)]
    private func speeds(_ kind: String, _ sp: [Int]?) -> (Int, Int) {
        if let sp = sp, sp.count >= 2 { return (sp[0], sp[1]) }
        return Self.speedTable[kind] ?? (64, 40)
    }
    private var nextID = 0

    private let cfg: ArenaConfig? = Library.load(ArenaConfig.self, "Data/_arena.json")
    private let atr: [String: [Int]] = Library.load([String: [Int]].self, "Data/_atr_tables.json") ?? [:]
    private let bodies: [String: HitboxFile.Box] = Library.load(HitboxFile.self, "Data/_hitboxes.json")?.body ?? [:]
    private var player = ActorNode(set: "CPULV1X")
    private let debugLayer = SKNode()
    private let hud = SKLabelNode(fontNamed: "Menlo")
    private var enemies: [Enemy] = []
    private var pool: [String] = ["Stander1"]
    private var rng = SplitMix64(seed: 2024)
    private var pstate: PState = .idle
    private var queuedNext = false
    private var hitThisAttack = Set<Int>()   // enemy ids already hit by the current swing
    private var px: CGFloat = 120, py: CGFloat = 110
    private var pHP = 50, maxHP = 50
    private var invuln = 0
    private var walkTick = 0
    private var score = 0
    private var spawnTimer = 30
    private var acc = 0.0, last = 0.0
    // stage mode
    private let cam = SKCameraNode()
    private var bg: SKSpriteNode?
    private var floorMap: FloorMap?
    private var mapW: CGFloat = 480, mapH: CGFloat = 270
    private var stageSpawns: [(cls: String, x: CGFloat, y: CGFloat, done: Bool, sp: [Int]?)] = []
    private var arenaFloor: SKShapeNode?
    private static let eventGroups = Library.load([String: [EventGroupJSON]].self, "Data/_event_groups.json") ?? [:]
    private var eventDone: [Bool] = []
    private var pending: [(t: Int, cls: String, x: CGFloat, y: CGFloat)] = []
    // pickups: ItemEnergy1/2/3 heal 25/100/50 % of max HP (process code: maxHP*pct/100 added to HP)
    private static let energyPct = ["ItemEnergy1": 25, "ItemEnergy2": 100, "ItemEnergy3": 50]
    // ItemPowerGlove1 -> inventory type 0x22 (power glove), ItemGod -> status object, +0x13e = 0x4b0 (1200 ticks) on the player
    private static let godTicks = 1200
    private var godTimer = 0
    // frames from the exe: Energy1 = 14 + t%14, Energy2 = 5 + t%8, Energy3 = 29 + t%14 (set ITEM17)
    private static let itemAnim: [String: (base: Int, n: Int)] = ["ItemEnergy1": (14, 14), "ItemEnergy2": (5, 8), "ItemEnergy3": (29, 14), "ItemPowerGlove1": (245, 25), "ItemGod": (229, 16), "ItemBomb": (224, 1), "ItemMine1": (193, 4)]
    private var itemTick = 0
    // inventory (player +0xa0 list, count cap 99): bombs = type 0x20, mines = type 0x21
    private(set) var bombs = 0, mines = 0
    // PlayerCPU/FAN A_ThrowBomb / A_DropMine: frame base, release tick, last tick (from the exe)
    private static let useAnim: [String: [(base: Int, release: Int, end: Int)]] = [
        "CPU": [(1622, 23, 32), (1709, 20, 29)],
        "FAN": [(1618, 27, 46), (1720, 20, 33)]]
    private struct Planted { let node: ActorNode; var x: CGFloat; let y: CGFloat; var t: Int; let kind: Int; let dir: CGFloat }
    private var planted: [Planted] = []
    private var items: [(cls: String, x: CGFloat, y: CGFloat, node: ActorNode?, n: Int)] = []
    private var inStage: Bool { floorMap != nil }
    private var worldW: CGFloat { inStage ? mapW : size.width }

    private var chr: ArenaConfig.Char? { cfg?.chars[character] }

    override init(size: CGSize) {
        super.init(size: size)
        Breadcrumb.log("ArenaScene init start cfg=\(cfg != nil)")
        scaleMode = .aspectFit
        backgroundColor = SKColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1)
        rebuildPlayer()
        Breadcrumb.log("ArenaScene player built")
        addChild(debugLayer); debugLayer.zPosition = 5000; debugLayer.isHidden = true
        hud.fontSize = 12; hud.horizontalAlignmentMode = .left; hud.position = CGPoint(x: 8, y: size.height - 18); hud.zPosition = 6000
        addChild(hud)
        let floor = SKShapeNode(rect: CGRect(x: 0, y: floorMin - 8, width: size.width, height: floorMax - floorMin + 60))
        floor.fillColor = SKColor(white: 0.25, alpha: 1); floor.strokeColor = .clear; floor.zPosition = -10
        addChild(floor); arenaFloor = floor
        addChild(cam); camera = cam
        hud.removeFromParent(); cam.addChild(hud)
        hud.position = CGPoint(x: -size.width / 2 + 8, y: size.height / 2 - 18)
        buildPool()
        Breadcrumb.log("ArenaScene pool built")
        reset()
        Breadcrumb.log("ArenaScene init done")
    }
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    private func rebuildPlayer() {
        player.removeFromParent()
        // level sets (CPULV1X..5X, CPULVSPX) share frame numbering and hit points with LV1; only decoration parts differ
        let levelSet = character + "LV" + (level == "Sp" ? "SP" : level) + "X"
        let useSet = Library.frameSet(levelSet) != nil ? levelSet : (chr?.set ?? "CPULV1X")
        player = ActorNode(set: useSet)
        addChild(player)
    }

    /// Enemy kinds available in the arena, weighted by how often the stage's spawn list contains them.
    private func buildPool() {
        let kinds = (cfg.map { Array($0.enemies.keys) } ?? ["Stander1"]).sorted()
        var p: [String] = []
        if stageMix.isEmpty {
            p = kinds
        } else {
            for s in Library.spawns(stageMix) where kinds.contains(s.cls) { p.append(s.cls) }
        }
        pool = p.isEmpty ? ["Stander1"] : p
    }

    /// Maps a stage-map pixel (y down) to scene coordinates (y up).
    private func sceneY(_ mapY: CGFloat) -> CGFloat { mapH - mapY }
    private func walkable(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let f = floorMap else { return true }
        return f.walkable(Int(x), Int(mapH - y))
    }

    private func buildStage() {
        bg?.removeFromParent(); bg = nil; floorMap = nil; stageSpawns = []
        for it in items { it.node?.removeFromParent() }; items = []
        arenaFloor?.isHidden = false
        cam.position = CGPoint(x: size.width / 2, y: size.height / 2)
        guard !stage.isEmpty else { return }
        let n = stage.replacingOccurrences(of: "MAP", with: "FLOOR")
        guard let f = FloorMap(name: n) else { return }
        let (path, _) = Library.stagePath(stage)
        guard let ui = UIImage(contentsOfFile: path) else { return }
        let img = SKTexture(image: ui)
        floorMap = f
        mapW = CGFloat(f.w * 8); mapH = CGFloat(f.h * 8)
        let node = SKSpriteNode(texture: img)
        node.anchorPoint = .zero; node.size = CGSize(width: mapW, height: mapH)
        node.zPosition = -100; addChild(node); bg = node
        arenaFloor?.isHidden = true
        let kinds = Set(cfg?.enemies.keys.map { $0 } ?? [])
        eventDone = Array(repeating: false, count: Self.eventGroups[stage]?.count ?? 0)
        pending = []
        stageSpawns = Library.spawns(stage).filter { kinds.contains($0.cls) }
            .map { (cls: $0.cls, x: CGFloat($0.x), y: sceneY(CGFloat($0.y)), done: false, sp: $0.sp) }
    }

    private func rebuildItems() {
        for it in items { it.node?.removeFromParent() }
        items = []
        guard inStage else { return }
        for sp in Library.spawns(stage) where Self.itemAnim[sp.cls] != nil {
            let n = ActorNode(set: "ITEM17")
            n.show(Self.itemAnim[sp.cls]!.base)
            let x = CGFloat(sp.x), y = sceneY(CGFloat(sp.y))
            n.position = CGPoint(x: x, y: y); n.zPosition = 2000 - y
            addChild(n)
            items.append((sp.cls, x, y, n, sp.n ?? 1))
        }
    }

    private func stepItems() {
        itemTick += 1
        for it in items { if let a = Self.itemAnim[it.cls] { it.node?.show(a.base + itemTick / 3 % a.n) } }
        guard !playerDead else { return }
        for i in items.indices.reversed() {
            let it = items[i]
            guard abs(it.x - px) < 22, abs(it.y - py) < 14 else { continue }
            let n = max(1, it.n)
            if let pct = Self.energyPct[it.cls] { pHP = min(maxHP, pHP + maxHP * pct / 100) }
            else if it.cls == "ItemPowerGlove1" { glove = true }
            else if it.cls == "ItemGod" { godTimer = Self.godTicks }
            else if it.cls == "ItemBomb" { bombs = min(99, bombs + n) }
            else if it.cls == "ItemMine1" { mines = min(99, mines + n) }
            it.node?.removeFromParent(); items.remove(at: i)
        }
    }

    // NextStage codes (table at ds 0x32b0): 2 Stage0, 3 Stage1, 4 Stage2, 6 Stage3, 7 Stage4, 10 Stage6, 12 Stage7 (others are boss / event / warp screens not in the port)
    private static let codeToMap = [2: "MAP000", 3: "MAP001", 4: "MAP002", 6: "MAP003", 7: "MAP004", 10: "MAP006", 12: "MAP007"]
    private static let gateTable = Library.load([String: [GateJSON]].self, "Data/_gates.json") ?? [:]
    private var arrivedFromCode = 0
    private var gateGrace = 0
    private var carry = false

    private func stepGates() {
        if gateGrace > 0 { gateGrace -= 1; return }
        guard let gates = Self.gateTable[stage] else { return }
        for g in gates where abs(CGFloat(g.x) - px) < 20 && abs(sceneY(CGFloat(g.y)) - py) < 14 {
            guard let code = g.codes.first(where: { Self.codeToMap[$0] != nil }), let target = Self.codeToMap[code],
                  let mine = Self.codeToMap.first(where: { $0.value == stage })?.key else {
                onStatus?("gate -> boss/event stage (not in port): codes \(g.codes)"); gateGrace = 120; return
            }
            arrivedFromCode = mine; carry = true
            stage = target                       // didSet rebuilds the stage and resets the player at the matching gate
            onStageChange?(target)
            return
        }
    }

    private func stageStart() -> CGPoint {
        // arrive at the gate of the new stage that leads back to the stage we came from
        if arrivedFromCode != 0, let g = Self.gateTable[stage]?.first(where: { $0.codes.contains(arrivedFromCode) }) {
            return CGPoint(x: CGFloat(g.x) + (g.face == 1 ? -40 : 40), y: sceneY(CGFloat(g.y)))
        }
        if let g = Library.spawns(stage).first(where: { $0.cls == "StageGate" }) {
            return CGPoint(x: CGFloat(g.x) + 40, y: sceneY(CGFloat(g.y)))
        }
        return CGPoint(x: 120, y: sceneY(mapH - 100))
    }

    func reset() {
        for e in enemies { e.node.removeFromParent() }
        if inStage {
            eventDone = eventDone.map { _ in false }; pending = []; rebuildItems()
            stageSpawns = stageSpawns.map { ($0.cls, $0.x, $0.y, false, $0.sp) }
            let s = stageStart(); px = s.x; py = s.y
        } else { px = 120; py = 110 }
        enemies = []
        if carry { carry = false; gateGrace = 90; _ = loadMaxHP(); pHP = min(pHP, maxHP) }
        else { pHP = loadMaxHP(); godTimer = 0; bombs = 0; mines = 0; arrivedFromCode = 0 }
        invuln = 0; for p in planted { p.node.removeFromParent() }; planted = []; pstate = .idle; score = 0; spawnTimer = 30
        hitThisAttack = []; queuedNext = false
        rng = SplitMix64(seed: 2024)
        refreshPlayer()
    }

    private func loadMaxHP() -> Int {
        maxHP = Combat.damageTable["Player\(character)Level\(level)"]?["0x160"] ?? 50
        return maxHP
    }
    private var playerDead: Bool { if case .dead = pstate { return true } else { return false } }

    // MARK: input
    func attackPressed() {
        let combo = chr?.attacks.count ?? 0
        switch pstate {
        case .idle: startAttack(0)
        case .attack(let m, let t) where t >= 2 && m < combo - 1: queuedNext = true
        case .dead: reset()
        default: break
        }
    }

    func bombPressed() { startUse(0) }
    func minePressed() { startUse(1) }
    private func startUse(_ k: Int) {
        guard case .idle = pstate, k == 0 ? bombs > 0 : mines > 0, Self.useAnim[character] != nil else { return }
        pstate = .item(k, 0)
    }

    /// Bomb: damage 16 to enemies within dx<40, depth<20 (ItemBomb.scanAttack). Mine: damage 12 within dx<20, depth<10 (ItemMine1.scanStepOn).
    private func blast(x: CGFloat, y: CGFloat, kind: Int) -> Bool {
        let (dmg, rx, ry, type): (Int, CGFloat, CGFloat, Int) = kind == 0 ? (16, 40, 20, 0x4c) : (12, 20, 10, 0x4d)
        var any = false
        for i in enemies.indices where !enemies[i].dead {
            guard abs(enemies[i].x - x) < rx, abs(enemies[i].y - y) < ry else { continue }
            any = true
            var st = enemies[i].state
            _ = Combat.hit(enemy: enemies[i].kind, state: &st, damage: dmg, attackType: type, rng: &rng)
            enemies[i].state = st
            enemies[i].stun = 10
            enemies[i].node.flash()
            if st.hp <= 0 { enemies[i].dead = true; enemies[i].dying = 12; score += 1 }
        }
        if kind == 0 || any {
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
                // thrown bomb (ItemBomb ctor: vx = 0x300/256 = 3 px/tick in facing dir, bouncing; the process scans enemies every tick).
                // Port: fly 3 px/tick, explode on first enemy in the scan box or at a wall / after 40 ticks (those two are guesses).
                planted[i].x += planted[i].dir * 3
                let b = planted[i]
                b.node.position.x = b.x
                b.node.show(225 + (b.t / 8) % 3)
                let hit = enemies.contains { !$0.dead && abs($0.x - b.x) < 40 && abs($0.y - b.y) < 20 }
                if hit || b.t >= 40 || !walkable(b.x, b.y) {
                    _ = blast(x: b.x, y: b.y, kind: 0); b.node.removeFromParent(); planted.remove(at: i)
                }
                continue
            }
            let p = planted[i]
            do {
                p.node.show(193 + (p.t / 3) % 4)   // mine frames (cycle length guessed)
                if blast(x: p.x, y: p.y, kind: 1) { p.node.removeFromParent(); planted.remove(at: i) }
            }
        }
    }

    private func startAttack(_ m: Int) {
        pstate = .attack(m, 0); queuedNext = false; hitThisAttack = []
    }

    private func attackTable(_ m: Int) -> [Int] {
        guard let a = chr?.attacks, m < a.count else { return [] }
        return atr[a[m].table] ?? []
    }
    private func attackEnd(_ m: Int) -> Int {
        let t = attackTable(m)
        let end = t.firstIndex(of: 0) ?? t.count
        guard let a = chr?.attacks, m < a.count else { return 0 }
        return min(end, a[m].cap ?? end)
    }
    private func attackFrame(_ m: Int, _ tick: Int) -> Int {
        guard let a = chr?.attacks, m < a.count else { return 0 }
        return a[m].base + min(tick, a[m].maxOff)
    }

    // MARK: loop
    override func update(_ currentTime: TimeInterval) {
        if last == 0 { last = currentTime }
        acc += min(currentTime - last, 0.25); last = currentTime
        while acc >= 1.0 / tickRate { acc -= 1.0 / tickRate; step() }
    }

    private func step() {
        stepPlayer()
        stepEnemies()
        spawnTimer -= 1
        stepPlanted()
        if inStage { stageSpawn(); stepItems(); stepGates() }
        else if spawnTimer <= 0 && enemies.filter({ !$0.dead }).count < 4 { spawn(); spawnTimer = 90 }
        refreshPlayer()
        updateDebug()
        hud.text = "\(character) HP \(pHP)/\(maxHP)  KO \(score)  Lv\(level)" + (glove ? " glove" : "") + (godTimer > 0 ? " GOD \(godTimer / 30)s" : "") + (bombs + mines > 0 ? " B\(bombs) M\(mines)" : "")
    }

    private func stepPlayer() {
        if invuln > 0 { invuln -= 1 }
        if godTimer > 0 { godTimer -= 1 }
        switch pstate {
        case .dead: return
        case .hurt(let t):
            pstate = t >= 19 ? .idle : .hurt(t + 1)
        case .item(let k, let t):
            guard let a = Self.useAnim[character]?[k] else { pstate = .idle; break }
            if t == a.release {
                let dir: CGFloat = player.facingLeft ? -1 : 1
                let node = ActorNode(set: "ITEM17"); node.show(k == 0 ? 224 : 193)
                let x = px + dir * 20, y = py
                node.position = CGPoint(x: x, y: y); node.zPosition = 2000 - y; addChild(node)
                planted.append(Planted(node: node, x: x, y: y, t: 0, kind: k, dir: dir))
                if k == 0 { bombs = max(0, bombs - 1) } else { mines = max(0, mines - 1) }
            }
            pstate = t >= a.end ? .idle : .item(k, t + 1)
        case .attack(let m, let t):
            let table = attackTable(m)
            if t < table.count, table[t] == 3 { applyPlayerHits(move: m) }
            let combo = chr?.attacks.count ?? 0
            if t + 1 >= attackEnd(m) {
                if queuedNext && m < combo - 1 { startAttack(m + 1) } else { pstate = .idle }
            } else { pstate = .attack(m, t + 1) }
        case .idle:
            if hypot(move.dx, move.dy) > 0.15 {
                let nx = max(10, min(worldW - 10, px + move.dx * walkSpeed))
                let ny = py + move.dy * walkSpeed * 0.6
                if inStage {
                    if walkable(nx, py) { px = nx }
                    if walkable(px, ny) { py = ny }
                } else {
                    px = nx
                    py = max(floorMin, min(floorMax, ny))
                }
                if abs(move.dx) > 0.15 { player.facingLeft = move.dx < 0 }
                walkTick += 1
            } else { walkTick = 0 }
        }
    }

    private func box(_ kind: String) -> (hw: CGFloat, h: CGFloat, depth: CGFloat) {
        let b = bodies[kind] ?? bodies["Stander1"]
        return (CGFloat(b?.halfW ?? 12), CGFloat(b?.h ?? 38), CGFloat(b?.depth ?? 8))
    }

    private func applyPlayerHits(move m: Int) {
        guard let hp = player.hitPoint(), m < PlayerMove.all.count else { return }
        let hx = px + hp.x, hy = py + hp.y
        let mv = PlayerMove.all[m]
        let dmg = Combat.playerDamage(char: character, level: level, move: mv, glove: glove)
        for i in enemies.indices where !enemies[i].dead && !hitThisAttack.contains(enemies[i].id) {
            let e = enemies[i]
            let b = box(e.kind)
            // glove width allowance (+12) and depth slack (+8) are guesses; the engine adds its own +4 shift
            guard abs(e.x - hx) <= b.hw + 12, abs(e.y - py) <= b.depth + 8, hy >= e.y - 24, hy <= e.y + b.h + 24 else { continue }
            hitThisAttack.insert(e.id)
            var st = enemies[i].state
            _ = Combat.hit(enemy: e.kind, state: &st, damage: dmg, attackType: mv.attackType, rng: &rng)
            enemies[i].state = st
            enemies[i].stun = 10
            enemies[i].x += player.facingLeft ? -6 : 6
            e.node.flash()
            if st.hp <= 0 { enemies[i].dead = true; enemies[i].dying = 12; score += 1 }
        }
    }

    private func stepEnemies() {
        for i in enemies.indices {
            if enemies[i].dead {
                enemies[i].dying -= 1
                enemies[i].node.alpha = max(0, CGFloat(enemies[i].dying) / 12)
                continue
            }
            if enemies[i].cooldown > 0 { enemies[i].cooldown -= 1 }
            if enemies[i].stun > 0 { enemies[i].stun -= 1; continue }
            let dx = px - enemies[i].x, dy = py - enemies[i].y
            if enemies[i].kind == "MotorBoss" { stepMotor(i, dx: dx, dy: dy); continue }
            if cfg?.enemies[enemies[i].kind]?.still == true { enemies[i].node.facingLeft = dx < 0; continue }   // boss dummies
            if inStage && (abs(dx) > 320 || abs(dy) > 220) { continue }
            let reach = box(enemies[i].kind).hw + 14
            if abs(dx) > reach || abs(dy) > 4 {
                let vx = CGFloat(enemies[i].s60) * 4 / 256, vy = CGFloat(enemies[i].s64) * 2 / 256   // px per tick, from exe
                let nx = enemies[i].x + (abs(dx) > 1 ? (dx > 0 ? vx : -vx) : 0)
                let ny = enemies[i].y + (abs(dy) > 1 ? (dy > 0 ? vy : -vy) : 0)
                if walkable(nx, enemies[i].y) { enemies[i].x = nx }
                if walkable(enemies[i].x, ny) { enemies[i].y = ny }
                enemies[i].anim += 1
            } else if enemies[i].cooldown == 0 && invuln == 0 && godTimer == 0 && !playerDead {
                enemies[i].cooldown = 45
                let k = cfg?.enemies[enemies[i].kind]
                let dmg = k.map { enemies[i].strong ? $0.contact[max(0, min(1, $0.contact.count - 1))] : ($0.contact.first ?? 3) } ?? 3
                hurtPlayer(dmg)
            }
            enemies[i].node.facingLeft = dx < 0
        }
        enemies.removeAll { e in
            if e.dead && e.dying <= 0 { e.node.removeFromParent(); return true }
            return false
        }
        for e in enemies {
            e.node.position = CGPoint(x: e.x, y: e.y)
            e.node.zPosition = 2000 - e.y
            if let f = e.fr { e.node.show(f) } else if let k = cfg?.enemies[e.kind] { e.node.show(k.walkBase + (e.anim / 2) % max(1, k.walkMod)) }
        }
    }

    /// Spawns stage enemies (positions from the exe's spawn list) when the player comes near.
    private func stageSpawn() {
        guard let cfg = cfg else { return }
        // event groups (exe hard-coded waves): fire once when the player is near one of their spawn points,
        // then each enemy appears after its own delay (ticks = 15000 - ctor arg). Camera conditions not used.
        if let groups = Self.eventGroups[stage] {
            for (gi, g) in groups.enumerated() where gi < eventDone.count && !eventDone[gi] {
                let near = g.spawns.contains { abs(CGFloat($0.x) - px) < 300 && abs(sceneY(CGFloat($0.y)) - py) < 220 }
                guard near else { continue }
                eventDone[gi] = true
                for s in g.spawns { pending.append((s.delay, s.cls, CGFloat(s.x), sceneY(CGFloat(s.y)))) }
            }
        }
        for i in pending.indices { pending[i].t -= 1 }
        for p in pending where p.t <= 0 {
            guard let k = cfg.enemies[p.cls], walkable(p.x, p.y) else { continue }
            let node = ActorNode(set: k.set)
            addChild(node)
            nextID += 1
            enemies.append(Enemy(id: nextID, kind: p.cls, node: node, state: Combat.State(hp: k.hp.first ?? 1), x: p.x, y: p.y, strong: false))
            let sv = speeds(p.cls, nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        }
        pending.removeAll { $0.t <= 0 }
        for i in stageSpawns.indices where !stageSpawns[i].done {
            let s = stageSpawns[i]
            guard abs(s.x - px) < 300, abs(s.y - py) < 200, let k = cfg.enemies[s.cls] else { continue }
            stageSpawns[i].done = true
            let node = ActorNode(set: k.set)
            addChild(node)
            nextID += 1
            enemies.append(Enemy(id: nextID, kind: s.cls, node: node, state: Combat.State(hp: k.hp.first ?? 1), x: s.x, y: s.y, strong: false))
            let sv = speeds(s.cls, s.sp); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
        }
    }

    /// MotorBoss, APPROXIMATE (docs/BOSS_MOTOR.md): idle frame 60 for 50 ticks, then a show animation (state 20/21, frame 30+(t/2)%28)
    /// or a walk toward the player (frame 350+t%12); attack state 17 = frame 530+t%62 with hit scans at t=20 and t=25 (7 damage).
    /// Walk speed, the choice weights and the hit box are guesses; the exe's full branch table is not decoded yet.
    private func stepMotor(_ i: Int, dx: CGFloat, dy: CGFloat) {
        enemies[i].bt += 1
        let t = enemies[i].bt
        enemies[i].node.facingLeft = dx < 0
        switch enemies[i].bs {
        case 0:
            enemies[i].fr = 60
            if t > 50 {
                enemies[i].bt = 0
                enemies[i].bs = Int.random(in: 0..<4, using: &rng) == 0 ? 1 : 2
            }
        case 1:
            enemies[i].fr = 30 + (t / 2) % 28
            if t > 110 { enemies[i].bt = 0; enemies[i].bs = 0 }
        case 2:
            enemies[i].fr = 350 + t % 12
            let vx: CGFloat = 2, vy: CGFloat = 0.5   // guess (exe: +0x60/3 and +0x64 in 24.8 per tick looks too slow to be the whole story)
            let nx = enemies[i].x + (abs(dx) > 40 ? (dx > 0 ? vx : -vx) : 0)
            let ny = enemies[i].y + (abs(dy) > 4 ? (dy > 0 ? vy : -vy) : 0)
            if walkable(nx, enemies[i].y) { enemies[i].x = nx }
            if walkable(enemies[i].x, ny) { enemies[i].y = ny }
            if (abs(dx) <= 60 && abs(dy) <= 6) || t > 150 { enemies[i].bt = 0; enemies[i].bs = abs(dx) <= 80 ? 3 : 0 }
        default:
            enemies[i].fr = 530 + t % 62
            if (t == 20 || t == 25) && abs(dx) < 80 && abs(dy) < 14 && invuln == 0 && godTimer == 0 && !playerDead { hurtPlayer(7) }
            if t >= 62 { enemies[i].bt = 0; enemies[i].bs = 0 }
        }
    }

    private func hurtPlayer(_ dmg: Int) {
        if godTimer > 0 { return }
        pHP -= dmg; invuln = 40
        player.flash()
        if pHP <= 0 { pHP = 0; pstate = .dead; onStatus?("dead") } else { pstate = .hurt(0) }
    }

    private func spawn() {
        guard let cfg = cfg else { return }
        let kind = pool[Int.random(in: 0..<pool.count, using: &rng)]
        guard let k = cfg.enemies[kind] else { return }
        let fromLeft = Int.random(in: 0..<2, using: &rng) == 0
        let strong = kind == "Stander1" && score > 0 && score % 4 == 3
        let x: CGFloat = k.still == true ? CGFloat(Int.random(in: 80..<max(81, Int(size.width) - 80), using: &rng)) : (fromLeft ? -10 : size.width + 10)
        let y = CGFloat(Int.random(in: Int(floorMin)...Int(floorMax), using: &rng))
        let node = ActorNode(set: k.set)
        addChild(node)
        nextID += 1
        let hp = strong ? k.hp[max(0, min(1, k.hp.count - 1))] : (k.hp.first ?? 1)
        enemies.append(Enemy(id: nextID, kind: kind, node: node, state: Combat.State(hp: hp), x: x, y: y, strong: strong))
        let sv = speeds(kind, nil); enemies[enemies.count - 1].s60 = sv.0; enemies[enemies.count - 1].s64 = sv.1
    }

    private func refreshPlayer() {
        guard let c = chr else { return }
        player.position = CGPoint(x: px, y: py)
        if inStage {
            let cx = max(size.width / 2, min(mapW - size.width / 2, px))
            let cy = max(size.height / 2, min(mapH - size.height / 2, py + 40))
            cam.position = CGPoint(x: cx, y: cy)
        }
        player.zPosition = 2000 - py
        player.alpha = invuln > 0 && invuln % 4 < 2 ? 0.5 : 1
        switch pstate {
        case .idle: player.show(walkTick > 0 ? c.walkBase + (walkTick / 2) % max(1, c.walkMod) : c.idle)
        case .attack(let m, let t): player.show(attackFrame(m, t))
        case .hurt(let t): player.show(c.hurtBase + min(t, 19))
        case .item(let k, let t): if let a = Self.useAnim[character]?[k] { player.show(a.base + t) }
        case .dead: player.show(c.deadFrame)
        }
    }

    private func updateDebug() {
        debugLayer.removeAllChildren()
        guard showDebug else { return }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: SKColor) {
            let n = SKShapeNode(rect: CGRect(x: x - w / 2, y: y, width: w, height: h))
            n.strokeColor = c; n.fillColor = .clear; debugLayer.addChild(n)
        }
        rect(px, py, 24, 42, .green)
        for e in enemies where !e.dead { let b = box(e.kind); rect(e.x, e.y, b.hw * 2, b.h, .red) }
        if case .attack(let m, let t) = pstate, let hp = player.hitPoint() {
            let table = attackTable(m)
            let active = t < table.count && table[t] == 3
            let d = SKShapeNode(circleOfRadius: 4)
            d.position = CGPoint(x: px + hp.x, y: py + hp.y)
            d.fillColor = active ? .red : .yellow; d.strokeColor = .white
            debugLayer.addChild(d)
        }
    }
}
