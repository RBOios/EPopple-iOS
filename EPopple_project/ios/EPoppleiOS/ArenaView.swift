import SwiftUI
import SpriteKit

struct ArenaView: View {
    @State private var scene = ArenaScene(size: CGSize(width: 480, height: 270))
    @State private var character = "CPU"
    @State private var level = "1"
    @State private var mix = ""
    @State private var stage = ""
    @State private var sfx = true
    @State private var bgm = true
    @State private var heights = false
    @State private var glove = false
    @State private var debug = false
    @State private var stick = CGSize.zero
    private let levels = ["1", "2", "3", "4", "5", "Sp"]
    private let stages = [("", "Flat arena"), ("MAP000", "Stage 0"), ("MAP001", "Stage 1"), ("MAP002", "Stage 2"), ("MAP003", "Stage 3"), ("MAP004", "Stage 4"), ("MAP006", "Stage 6"), ("MAP007", "Stage 7"), ("MAPBOSS1", "Boss 1 (HDD)"), ("MAPBOSS2", "Boss 2 (Motor)"), ("MAPBOSS3", "Boss 3 (Roach run)"), ("MAPBOSS4", "Boss 4 (Megatron)"), ("MAPOCK", "Final: Ock (placeholder)")]
    private let mixes = [("", "All enemies"), ("MAP000", "Stage 0"), ("MAP001", "Stage 1"), ("MAP002", "Stage 2"), ("MAP003", "Stage 3"), ("BOSSES", "Boss dummies (static)")]

    var body: some View {
        VStack(spacing: 6) {
            SpriteView(scene: scene).aspectRatio(480.0 / 270.0, contentMode: .fit)
            Picker("Character", selection: $character) { Text("CPU").tag("CPU"); Text("FAN").tag("FAN") }
                .pickerStyle(.segmented).padding(.horizontal)
                .onChange(of: character) { v in scene.character = v }
            Picker("Level", selection: $level) { ForEach(levels, id: \.self) { Text($0).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal)
                .onChange(of: level) { v in if scene.level != v { scene.level = v; scene.reset() } }
            Picker("Mode", selection: $stage) { ForEach(stages, id: \.0) { Text($0.1).tag($0.0) } }
                .pickerStyle(.menu).onChange(of: stage) { v in scene.pickStage(v) }
            HStack {
                Picker("Enemy mix", selection: $mix) { ForEach(mixes, id: \.0) { Text($0.1).tag($0.0) } }
                    .onChange(of: mix) { v in scene.stageMix = v }
                Toggle("Glove x2", isOn: $glove).toggleStyle(.button).onChange(of: glove) { scene.glove = $0 }
                Toggle("Debug", isOn: $debug).toggleStyle(.button).onChange(of: debug) { scene.showDebug = $0 }
                Toggle("Heights", isOn: $heights).toggleStyle(.button).onChange(of: heights) { scene.heights = $0 }
                Toggle("SFX", isOn: $sfx).toggleStyle(.button).onChange(of: sfx) { Sfx.enabled = $0 }
                Toggle("BGM", isOn: $bgm).toggleStyle(.button).onChange(of: bgm) { Bgm.enabled = $0; if $0 { scene.syncBgm() } }
            }.padding(.horizontal)
            HStack(spacing: 30) {
                ZStack {
                    Circle().fill(Color.gray.opacity(0.25)).frame(width: 120, height: 120)
                    Circle().fill(Color.gray.opacity(0.6)).frame(width: 44, height: 44).offset(stick)
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let r: CGFloat = 40
                    let dx = g.translation.width, dy = g.translation.height
                    let len = max(1, hypot(dx, dy))
                    let k = min(1, r / len)
                    stick = CGSize(width: dx * k, height: dy * k)
                    scene.move = CGVector(dx: dx * k / r, dy: -dy * k / r)
                }.onEnded { _ in stick = .zero; scene.move = .zero })
                VStack(spacing: 8) {
                    Button { scene.jumpPressed() } label: { Text("JUMP").font(.caption).bold().frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.8))).foregroundColor(.white) }
                    Button { scene.bombPressed() } label: { Text("BOMB").font(.caption).bold().frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.85))).foregroundColor(.white) }
                    Button { scene.rocketPressed() } label: { Text("ROCKET").font(.caption2).bold().frame(width: 56, height: 36).background(RoundedRectangle(cornerRadius: 8).fill(Color.purple.opacity(0.8))).foregroundColor(.white) }
                    Button { scene.minePressed() } label: { Text("MINE").font(.caption).bold().frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.8))).foregroundColor(.white) }
                }
                Button { scene.attackPressed() } label: {
                    Text("ATTACK").bold().frame(width: 100, height: 100)
                        .background(Circle().fill(Color.red.opacity(0.8))).foregroundColor(.white)
                }
            }
            Text("Rules from the exe: Atr==3 attack window, last-part hit point, level damage, enemy HP. Speeds/AI/contact damage of Trans1/Condens/HighQuality are guesses.")
                .font(.caption2).foregroundColor(.secondary).padding(.horizontal)
            Spacer()
        }
        .onDisappear { Bgm.stop() }
        .onAppear { scene.level = level; scene.syncBgm(); scene.onStageChange = { stage = $0 }; scene.onLevelChange = { level = $0 } }
    }
}
