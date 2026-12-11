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

/// v4.203: full-screen immersive game screen. The scene fills the display
/// (480x270 aspect-fit inside, black bars) and touch controls are overlaid
/// semi-transparent at the bottom corners.
/// v4.204: the finished build has no dev settings at all — the gear button,
/// dev cover, tabs, and Arena pickers/toggles are removed. The scene runs
/// with its normal defaults (Heights/Debug off, SFX/BGM on; title OPTION
/// volume sliders still apply), and character/level/stage come only from
/// the title flow and in-game progression. No game logic changed: same
/// scene, same button actions (SwiftUI Buttons, so simultaneous
/// ATTACK+JUMP for thunder works exactly as before), same JoystickView
/// from v4.201.
struct ArenaView: View {
    @Binding var startRequest: ArenaStartRequest
    var onEnding: (() -> Void)?
    /// v4.132: game over (no lives left) -> title (DOS gameOver -> loadLogo -> title).
    var onGameOver: (() -> Void)?
    @State private var appliedToken = 0
    @State private var scene = ArenaScene(size: CGSize(width: 480, height: 270))
    init(startRequest: Binding<ArenaStartRequest> = .constant(ArenaStartRequest()), onEnding: (() -> Void)? = nil, onGameOver: (() -> Void)? = nil) {
        _startRequest = startRequest
        self.onEnding = onEnding
        self.onGameOver = onGameOver
    }
    /// Apply a title-screen Start once: fresh game (chosen character, Lv1,
    /// requested stage) or CONTINUE (restore the saved run).
    private func applyStartRequest(_ r: ArenaStartRequest) {
        appliedToken = r.token
        if let s = r.save {
            // v4.133: a continue auto-saves back into the slot it came from.
            scene.activeSlot = s.slot
            scene.restoreSave(s)
            GameLog.log("TITLE continue applied slot=\(s.slot) char=\(s.character) level=\(s.level) stage=\(s.stage) token=\(r.token)")
        } else {
            // v4.133: a new game takes a free slot, or the oldest save's slot when
            // both are full. Set before entering the stage so the stage-entry
            // auto-save lands in the right slot.
            scene.activeSlot = SaveStore.slotForNewGame()
            scene.resetProgressForNewGame()   // v4.166: DOS initNewGame pending-flags reset
            scene.character = r.character; scene.level = "1"
            scene.pickStage(r.stage)
            GameLog.log("TITLE start applied slot=\(scene.activeSlot) char=\(r.character) stage=\(r.stage) token=\(r.token)")
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SpriteView(scene: scene).ignoresSafeArea()
            controlsOverlay
        }
        .statusBarHidden(true)
        .onDisappear { Bgm.stop() }
        .onAppear {
            scene.syncBgm()
            scene.onEnding = { onEnding?() }
            scene.onGameOver = { onGameOver?() }
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
        .onChange(of: startRequest.token) { _ in
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
    }

    /// Touch controls overlaid on the game: stick bottom-left, ATTACK
    /// bottom-right, the small buttons in a column just left of ATTACK.
    /// Semi-transparent so the game shows through; same Button actions as
    /// the old layout, so multi-touch (thunder ATTACK+JUMP) is unchanged.
    private var controlsOverlay: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 14) {
                JoystickView { scene.move = $0 }   // v4.201: knob state lives in the child view (see below)
                Spacer()
                VStack(spacing: 6) {
                    smallButton("JUMP", .green) { scene.jumpPressed() }
                    smallButton("BOMB", .orange) { scene.bombPressed() }
                    smallButton("ROCKET", .purple, caption2: true) { scene.rocketPressed() }
                    smallButton("MINE", .blue) { scene.minePressed() }
                    smallButton("CARD", .teal) { scene.cardPressed() }   // v4.139: use a TelephoneCard on a warp cell -> warp select screen
                }
                Button { scene.attackPressed() } label: {
                    Text("ATTACK").font(Font.body.bold()).frame(width: 96, height: 96)
                        .background(Circle().fill(Color.red.opacity(0.5))).foregroundColor(.white.opacity(0.9))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
    }

    private func smallButton(_ label: String, _ color: Color, caption2: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(caption2 ? Font.caption2.bold() : Font.caption.bold())
                .frame(width: 56, height: 38)
                .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.45)))
                .foregroundColor(.white.opacity(0.9))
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
