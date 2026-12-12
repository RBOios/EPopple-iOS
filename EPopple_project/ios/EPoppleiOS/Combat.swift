import Foundation

// Combat rules recovered from POPPLE.EXE (see docs/BOSS_RULES.md, docs/HITBOX.md).
// All values/branches come from disassembly of each class's setAttacked; nothing is tuned by hand.

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

struct EnemyStat: Codable { let sig: String; let hp: [Int] }

struct PlayerMove {
    let name: String
    let field: String      // DS field holding the damage, e.g. "0x161"
    let attackType: Int    // code passed to scanAttack in the original
    /// v4.227: full move list (ArenaScene.moveSpec owns timing/geometry;
    /// this table documents fields/types). JumpAttack/JumpMoveAttack
    /// fields swap by character (CPU 0x16c/0x16b, FAN 0x16b/0x16c).
    static let all: [PlayerMove] = [
        PlayerMove(name: "Attack1", field: "0x161", attackType: 0x32),
        PlayerMove(name: "Attack2", field: "0x162", attackType: 0x32),
        PlayerMove(name: "Attack3", field: "0x163", attackType: 0x32),
        PlayerMove(name: "Attack4", field: "0x164", attackType: 0x32),
        PlayerMove(name: "Final", field: "0x166", attackType: 0x32),
        PlayerMove(name: "LastFinal", field: "0x167", attackType: 0x32),
        PlayerMove(name: "CatchFront", field: "0x168", attackType: 0x46),
        PlayerMove(name: "CatchBack", field: "0x169", attackType: 0x47),
        PlayerMove(name: "CatchMiddle", field: "0x16a", attackType: 0x30),
        PlayerMove(name: "JumpMoveAttack", field: "0x16b", attackType: 0x29),
        PlayerMove(name: "JumpAttack", field: "0x16c", attackType: 0x28),
        PlayerMove(name: "RunAttack", field: "0x16d", attackType: 0x2a),
        PlayerMove(name: "RunJumpAttack", field: "0x16e", attackType: 0x2b),
        PlayerMove(name: "PowerAttack", field: "0x161", attackType: 0x32),
        PlayerMove(name: "RocketPunch", field: "+0x89", attackType: 0x49),
    ]
}

enum Combat {
    static let maxHP = ["Enter": 200, "MegatronBoss": 600]
    static let damageTable: [String: [String: Int]] = Library.load([String: [String: Int]].self, "Data/_player_damage.json") ?? [:]

    /// Per-enemy state that persists between hits.
    struct State { var hp: Int; var megatronTransitionDone = false }

    /// Applies one hit. Returns the new HP (may be <= 0).
    static func hit(enemy: String, state: inout State, damage: Int, attackType: Int, rng: inout SplitMix64) -> Int {
        switch enemy {
        case "Enter":
            // rand()%3==0 and attack type != 0x30  -> guard: only 1 damage
            if Int.random(in: 0..<3, using: &rng) == 0 && attackType != 0x30 {
                state.hp -= 1
            } else {
                state.hp -= damage
            }
        case "MegatronBoss", "Megatron":   // v4.173: Arena kind is "Megatron"; the phase rules were never applied before
            if Int.random(in: 0..<7, using: &rng) == 0 { state.hp -= 1; break }
            let hp = state.hp
            if hp > 400 {
                state.hp -= damage / 3
            } else if hp > 350 {
                state.hp -= damage / 2
            } else if hp > 300 {
                state.hp -= damage / 2
                if state.hp < 300 && !state.megatronTransitionDone {
                    state.megatronTransitionDone = true
                    state.hp -= damage / 2
                }
            } else {
                state.hp -= damage
            }
        case "WalkBomb":
            // v4.286: WalkBomb::setAttacked (VA 0xF2580) subtracts no HP ever;
            // the ctor HP field is 60 but hits only advance growth (non-grown)
            // or trigger roll/explode (grown). Death is the explosion itself.
            break
        default:
            state.hp -= damage   // Stander1, Tracer1, Trans1, Disc1, Boss1, MotorBoss, ... : plain subtraction
        }
        return state.hp
    }

    /// Number of hits needed to kill, or nil if the damage can never kill (e.g. Megatron with damage 1..2 above 400 HP).
    static func hitsToKill(enemy: String, hp: Int, damage: Int, attackType: Int, seed: UInt64, cap: Int = 5000) -> Int? {
        var rng = SplitMix64(seed: seed)
        var st = State(hp: hp)
        var n = 0
        while st.hp > 0 && n < cap {
            n += 1
            _ = hit(enemy: enemy, state: &st, damage: damage, attackType: attackType, rng: &rng)
        }
        return st.hp > 0 ? nil : n
    }

    struct Summary { let min: Int; let avg: Double; let max: Int; let impossible: Int }

    static func simulate(enemy: String, hp: Int, damage: Int, attackType: Int, trials: Int) -> Summary {
        var results: [Int] = []
        var impossible = 0
        for t in 0..<trials {
            if let n = hitsToKill(enemy: enemy, hp: hp, damage: damage, attackType: attackType, seed: UInt64(t) &+ 1) {
                results.append(n)
            } else { impossible += 1 }
        }
        guard !results.isEmpty else { return Summary(min: 0, avg: 0, max: 0, impossible: impossible) }
        return Summary(min: results.min()!, avg: Double(results.reduce(0, +)) / Double(results.count),
                       max: results.max()!, impossible: impossible)
    }

    /// Player damage for a character ("CPU"/"FAN"), level ("1".."5","Sp") and move.
    /// v4.226: PowerGlove (while its 1000-tick timer runs) doubles damage
    /// fields 0x161-0x167 and 0x16b-0x16e (audit); catch (0x168-0x16a) and
    /// thunder (0x16f) are not doubled. The rocket field (+0x89) is doubled
    /// at its call site in ArenaScene.stepRockets.
    static func playerDamage(char: String, level: String, move: PlayerMove, glove: Bool) -> Int {
        let base = damageTable["Player\(char)Level\(level)"]?[move.field] ?? 0
        let doubled: Set<String> = ["0x161", "0x162", "0x163", "0x164", "0x165", "0x166", "0x167", "0x16b", "0x16c", "0x16d", "0x16e"]
        return glove && doubled.contains(move.field) ? base * 2 : base
    }

    static func enemies() -> [(name: String, hp: [Int])] {
        let stats = Library.load([String: EnemyStat].self, "Data/_enemy_stats.json") ?? [:]
        return stats.filter { !$0.value.hp.isEmpty && !$0.key.hasPrefix("Player") && !$0.key.hasPrefix("Hint") }
            .map { (name: $0.key, hp: $0.value.hp) }.sorted { $0.name < $1.name }
    }
}
