import SwiftUI

struct CombatView: View {
    @State private var char = "CPU"
    @State private var level = "1"
    @State private var moveIdx = 0
    @State private var glove = false
    @State private var enemyIdx = 0
    @State private var hpIdx = 0
    @State private var trials = 1000.0
    @State private var result = ""

    private let enemies = Combat.enemies()
    private let levels = ["1", "2", "3", "4", "5", "Sp"]

    private var hpChoices: [Int] { enemies.isEmpty ? [] : enemies[min(enemyIdx, enemies.count - 1)].hp }

    var body: some View {
        NavigationView {
            Form {
                Section("Player") {
                    Picker("Character", selection: $char) { Text("CPU").tag("CPU"); Text("FAN").tag("FAN") }.pickerStyle(.segmented)
                    Picker("Level", selection: $level) { ForEach(levels, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                    Picker("Move", selection: $moveIdx) {
                        ForEach(PlayerMove.all.indices, id: \.self) { Text(PlayerMove.all[$0].name).tag($0) }
                    }
                    Toggle("Power glove (x2 on Attack1/2)", isOn: $glove)
                }
                Section("Enemy") {
                    if enemies.isEmpty {
                        Text("Data/_enemy_stats.json not found")
                    } else {
                        Picker("Enemy", selection: $enemyIdx) {
                            ForEach(enemies.indices, id: \.self) { Text(enemies[$0].name).tag($0) }
                        }
                        if hpChoices.count > 1 {
                            Picker("HP variant", selection: $hpIdx) {
                                ForEach(hpChoices.indices, id: \.self) { Text("\(hpChoices[$0])").tag($0) }
                            }.pickerStyle(.segmented)
                        }
                    }
                    Stepper("Trials: \(Int(trials))", value: $trials, in: 100...10000, step: 100)
                }
                Section {
                    Button("Simulate") { run() }
                    Text(result).font(.system(.body, design: .monospaced))
                }
            }
            .navigationTitle("Combat")
            .onChange(of: enemyIdx) { _ in hpIdx = 0 }
        }
    }

    private func run() {
        guard !enemies.isEmpty else { return }
        let e = enemies[min(enemyIdx, enemies.count - 1)]
        let hp = e.hp[min(hpIdx, e.hp.count - 1)]
        let move = PlayerMove.all[moveIdx]
        let dmg = Combat.playerDamage(char: char, level: level, move: move, glove: glove)
        guard dmg > 0 else { result = "damage = 0 for this move/level"; return }
        let s = Combat.simulate(enemy: e.name, hp: hp, damage: dmg, attackType: move.attackType, trials: Int(trials))
        let ceil = Int((Double(hp) / Double(dmg)).rounded(.up))
        result = "\(e.name) HP \(hp), damage \(dmg)\n"
            + (s.impossible == Int(trials) ? "cannot be killed with this damage" :
               "hits  min \(s.min)  avg \(String(format: "%.1f", s.avg))  max \(s.max)\nplain ceil(HP/dmg) = \(ceil)")
            + (s.impossible > 0 && s.impossible < Int(trials) ? "\nunkillable runs: \(s.impossible)" : "")
    }
}
