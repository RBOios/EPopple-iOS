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
/// v4.206: controls follow the Android reference layout — joystick +
/// character-swap button bottom-left; item / 공격 (attack) / 점프 (jump)
/// round buttons bottom-right. Item tap uses the selected item
/// (bomb/mine/rocket/card), long-press cycles the selection, so every
/// pre-v4.206 action stays reachable; ATTACK+JUMP simultaneous press
/// (thunder) is unchanged (same SwiftUI Buttons).
/// v4.204: the finished build has no dev settings at all — the gear button,
/// dev cover, tabs, and Arena pickers/toggles are removed. The scene runs
/// with its normal defaults (Heights/Debug off, SFX/BGM on; title OPTION
/// volume sliders still apply), and character/level/stage come only from
/// the title flow and in-game progression. No game logic changed: same
/// scene, same button actions (SwiftUI Buttons, so simultaneous
/// ATTACK+JUMP for thunder works exactly as before), same JoystickView
/// from v4.201.
/// v4.207: attack/jump buttons show the current character/form's attack
/// and mid-jump sprite frames above their Korean labels, like the Android
/// reference; swapping or levelling up updates them via ArenaControlState.
/// v4.208: the item button likewise shows the selected item's pickup
/// sprite (ITEM17) above its name+count label, dimmed when the count is 0.
/// v4.209: the swap button shows the other character's idle sprite at
/// their stored level/form (the select/portrait_*.png files it used before
/// are purple decoration shapes, not portraits).
/// v4.211: all four round buttons use a white 50% fill (user request,
/// replacing the teal/red/green/dark fills) with dark labels for contrast,
/// and the swap button shrinks its sprite so the 교대 label sits inside
/// the circle like the other buttons' labels.
/// v4.206: overlay state pushed by the scene on change (swap character,
/// item counts/selection). A class so the scene callback can write it.
final class ArenaControlModel: ObservableObject {
    @Published var state = ArenaControlState()
}

struct ArenaView: View {
    @Binding var startRequest: ArenaStartRequest
    var onEnding: (() -> Void)?
    /// v4.132: game over (no lives left) -> title (DOS gameOver -> loadLogo -> title).
    var onGameOver: (() -> Void)?
    @State private var appliedToken = 0
    @State private var scene = ArenaScene(size: CGSize(width: 480, height: 270))
    @StateObject private var controls = ArenaControlModel()
    @State private var suppressItemUntil = Date.distantPast   // v4.206: long-press cycle must not also fire item use on release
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
            let model = controls
            scene.onControlState = { [weak model] in model?.state = $0 }
            scene.publishControlState(force: true)
            scene.syncBgm()
            scene.onEnding = { onEnding?() }
            scene.onGameOver = { onGameOver?() }
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
        .onChange(of: startRequest.token) { _ in
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
    }

    /// Touch controls overlaid on the game, Android-reference layout:
    /// joystick + swap bottom-left, item/attack/jump round buttons
    /// bottom-right, semi-transparent so the game shows through. Sizes
    /// shrink on narrow (portrait phone) widths so nothing overlaps.
    private var controlsOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let stick: CGFloat = min(120, max(84, w * 0.27))
            let btn: CGFloat = min(88, max(60, w * 0.19))
            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    JoystickView(size: stick) { scene.move = $0 }   // v4.201: knob state lives in the child view (see below)
                    swapButton(diameter: btn * 0.72)
                    Spacer()
                    itemButton(diameter: btn)
                    actionButton("공격", frame: controls.state.character == "FAN" ? 1550 : 1559,
                                 diameter: btn) { scene.attackPressed() }
                    actionButton("점프", frame: 158,
                                 diameter: btn) { scene.jumpPressed() }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    /// Character swap: shows the character you will become — their idle
    /// sprite (CPU frame 62 / FAN frame 30, the _arena.json idle frames)
    /// in their stored level/form set, via the same Library.frameImage
    /// path as the attack/jump buttons. Tap swaps in place.
    /// v4.211: sprite shrunk to the upper part of the circle with the 교대
    /// label inside at the bottom, matching the attack/jump buttons'
    /// internal layout; white 50% fill with a dark label.
    private func swapButton(diameter: CGFloat) -> some View {
        let other = controls.state.character == "FAN" ? "CPU" : "FAN"
        return Button { scene.swapPressed() } label: {
            VStack(spacing: 0) {
                if let img = formImage(character: other, level: controls.state.otherLevel,
                                       frame: other == "FAN" ? 30 : 62) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: diameter * 0.66, height: diameter * 0.55)
                        .opacity(0.95)
                }
                Text("교대")
                    .font(Font.caption.bold())
                    .foregroundColor(.black.opacity(0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
        }
        .accessibilityLabel("캐릭터 교대")
    }

    /// Item button: selected item's pickup sprite (ITEM17 frames, the same
    /// art as the in-world pickups) over a small name+count label; tap uses
    /// it, long-press cycles bomb -> mine -> rocket -> card. Count 0 dims
    /// the sprite (greyscale + faded), label, and border so the button
    /// reads as empty but stays recognisable (and cyclable); the white
    /// 50% fill (v4.211) is the same either way. Selection/counts arrive via
    /// ArenaControlState, so pickup auto-select, cycling, using the last
    /// one, and character swap (shared selection) all refresh the image.
    private func itemButton(diameter: CGFloat) -> some View {
        let names = ["폭탄", "지뢰", "로켓", "카드"]
        let frames = [224, 193, 219, 323]   // ITEM17: ItemBomb / ItemMine1 / ItemRocketPunch / TelephoneCard (ArenaScene.itemAnim bases)
        let counts = [controls.state.bombs, controls.state.mines, controls.state.rockets, controls.state.cards]
        let sel = min(max(controls.state.selectedItem, 0), 3)
        let empty = counts[sel] <= 0
        return Button {
            if Date() < suppressItemUntil { return }   // release after a cycle long-press
            scene.itemPressed()
        } label: {
            VStack(spacing: 0) {
                if let img = Library.frameImage(set: "ITEM17", frame: frames[sel]) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: diameter * 0.72, height: diameter * 0.52)
                        .saturation(empty ? 0 : 1)
                        .opacity(empty ? 0.3 : 1)
                }
                Text("\(names[sel]) \(counts[sel])")
                    .font(Font.caption.bold())
                    .foregroundColor(.black.opacity(empty ? 0.35 : 0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(empty ? 0.35 : 0.7), lineWidth: 2))
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            suppressItemUntil = Date().addingTimeInterval(0.6)
            scene.cycleItemPressed()
        })
        .accessibilityLabel("아이템 \(names[sel]) \(counts[sel])개, 길게 눌러 교체")
    }

    /// A character/form's sprite set, using the same naming/fallback rule
    /// as ArenaScene.rebuildPlayer (CPULV1X...CPULV5X/CPULVSPX, FAN
    /// likewise). Used for the current form (attack/jump) and the inactive
    /// character's stored form (swap button).
    private func formImage(character: String, level: String, frame: Int) -> UIImage? {
        let character = character == "FAN" ? "FAN" : "CPU"
        let level = level == "Sp" ? "SP" : level
        return Library.frameImage(set: character + "LV" + level + "X", frame: frame)
            ?? Library.frameImage(set: character + "LV1X", frame: frame)
    }

    private func actionButtonImage(frame: Int) -> UIImage? {
        formImage(character: controls.state.character, level: controls.state.level, frame: frame)
    }

    /// Attack/jump button with the current character's sprite over a small
    /// Korean label. v4.211: white 50% fill (was red/green) with a dark
    /// label for contrast on the light fill. Button geometry and the
    /// SwiftUI Button action are unchanged from v4.206, preserving
    /// simultaneous attack+jump input.
    private func actionButton(_ label: String, frame: Int, diameter: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                if let img = actionButtonImage(frame: frame) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: diameter * 0.78, height: diameter * 0.62)
                }
                Text(label)
                    .font(Font.caption.bold())
                    .foregroundColor(.black.opacity(0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
        }
        .accessibilityLabel(label)
    }
}

/// v4.201: the stick knob offset is @State of this child view only. It used to be
/// @State of ArenaView, so every drag event (60-120/s while moving) re-evaluated
/// the whole ArenaView body — SpriteView, all pickers/toggles and buttons — on
/// the main thread, competing with the SpriteKit frame. Gesture maths and the
/// values sent to the scene are unchanged.
private struct JoystickView: View {
    var size: CGFloat = 120
    var onMove: (CGVector) -> Void
    @State private var stick = CGSize.zero
    var body: some View {
        ZStack {
            Circle().fill(Color.gray.opacity(0.25)).frame(width: size, height: size)
            Circle().fill(Color.gray.opacity(0.6)).frame(width: size * 0.37, height: size * 0.37).offset(stick)
        }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            let r: CGFloat = size / 3
            let dx = g.translation.width, dy = g.translation.height
            let len = max(1, hypot(dx, dy))
            let k = min(1, r / len)
            stick = CGSize(width: dx * k, height: dy * k)
            onMove(CGVector(dx: dx * k / r, dy: -dy * k / r))
        }.onEnded { _ in stick = .zero; onMove(.zero) })
    }
}
