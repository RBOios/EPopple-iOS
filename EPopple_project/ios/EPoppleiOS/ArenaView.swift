import SwiftUI
import SpriteKit

/// v4.131: a start request from the title screen (1P GAME -> character select).
/// The App owns one and bumps `token` on every Start; ArenaView applies it once
/// (fresh game: chosen character, Lv1, Stage 0 / MAP000) and ignores repeats.
struct ArenaStartRequest: Equatable {
    var character = "CPU"
    var stage = ""
    var token = 0
    /// v4.132: CONTINUE payload — when set, the scene restores this saved run instead of starting fresh.
    var save: SaveData? = nil
}

struct ArenaView: View {
    @Binding var startRequest: ArenaStartRequest
    var onEnding: (() -> Void)?
    /// v4.132: game over (no lives left) -> title (DOS gameOver -> loadLogo -> title).
    var onGameOver: (() -> Void)?
    @State private var appliedToken = 0
    init(startRequest: Binding<ArenaStartRequest> = .constant(ArenaStartRequest()), onEnding: (() -> Void)? = nil, onGameOver: (() -> Void)? = nil) {
        _startRequest = startRequest
        self.onEnding = onEnding
        self.onGameOver = onGameOver
    }
    /// Apply a title-screen Start once: character + Lv1 + stage, via the same
    /// @State setters the pickers use (so their onChange handlers drive the scene).
    /// If the stage is already selected the onChange would not fire, so pick it directly.
    private func applyStartRequest(_ r: ArenaStartRequest) {
        appliedToken = r.token
        if let s = r.save {
            // v4.133: a continue auto-saves back into the slot it came from.
            scene.activeSlot = s.slot
            scene.restoreSave(s)
            character = s.character; level = s.level; stage = s.stage
            GameLog.log("TITLE continue applied slot=\(s.slot) char=\(s.character) level=\(s.level) stage=\(s.stage) token=\(r.token)")
        } else {
            // v4.133: a new game takes a free slot, or the oldest save's slot when
            // both are full. Set before the stage assignment so the stage-entry
            // auto-save lands in the right slot.
            scene.activeSlot = SaveStore.slotForNewGame()
            scene.resetProgressForNewGame()   // v4.166: DOS initNewGame pending-flags reset
            scene.character = r.character; scene.level = "1"
            character = r.character; level = "1"
            if stage == r.stage { scene.pickStage(r.stage) } else { stage = r.stage }
            GameLog.log("TITLE start applied slot=\(scene.activeSlot) char=\(r.character) stage=\(r.stage) token=\(r.token)")
        }
    }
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
                JoystickView { scene.move = $0 }   // v4.201: knob state lives in the child view (see below)
                VStack(spacing: 8) {
                    Button { scene.jumpPressed() } label: { Text("JUMP").font(Font.caption.bold()).frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.8))).foregroundColor(.white) }
                    Button { scene.bombPressed() } label: { Text("BOMB").font(Font.caption.bold()).frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.85))).foregroundColor(.white) }
                    Button { scene.rocketPressed() } label: { Text("ROCKET").font(Font.caption2.bold()).frame(width: 56, height: 36).background(RoundedRectangle(cornerRadius: 8).fill(Color.purple.opacity(0.8))).foregroundColor(.white) }
                    Button { scene.minePressed() } label: { Text("MINE").font(Font.caption.bold()).frame(width: 56, height: 44).background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.8))).foregroundColor(.white) }
                    Button { scene.cardPressed() } label: { Text("CARD").font(Font.caption.bold()).frame(width: 56, height: 36).background(RoundedRectangle(cornerRadius: 8).fill(Color.teal.opacity(0.85))).foregroundColor(.white) }   // v4.139: use a TelephoneCard on a warp cell -> warp select screen
                }
                Button { scene.attackPressed() } label: {
                    Text("ATTACK").font(Font.body.bold()).frame(width: 100, height: 100)
                        .background(Circle().fill(Color.red.opacity(0.8))).foregroundColor(.white)
                }
            }
            Text("Rules from the exe: Atr==3 attack window, last-part hit point, level damage, enemy HP. Speeds/AI/contact damage of Trans1/Condens/HighQuality are guesses.")
                .font(.caption2).foregroundColor(.secondary).padding(.horizontal)
            Spacer()
        }
        .onDisappear { Bgm.stop() }
        .onAppear {
            scene.level = level; scene.syncBgm()
            scene.onStageChange = { stage = $0 }; scene.onLevelChange = { level = $0 }
            scene.onEnding = { onEnding?() }
            scene.onGameOver = { onGameOver?() }
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
        .onChange(of: startRequest.token) { _ in
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
    }
}

/// v4.201: the stick knob offset is @State of this child view only. It used to be
/// @State of ArenaView, so every drag event (60-120/s while moving) re-evaluated
/// the whole ArenaView body — SpriteView, all pickers/toggles and buttons — on
/// the main thread, competing with the SpriteKit frame. Gesture maths and the
/// values sent to the scene are unchanged.
private struct JoystickView: View {
    var onMove: (CGVector) -> Void
    @State private var stick = CGSize.zero
    var body: some View {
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
            onMove(CGVector(dx: dx * k / r, dy: -dy * k / r))
        }.onEnded { _ in stick = .zero; onMove(.zero) })
    }
}
