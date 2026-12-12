import SwiftUI
import SpriteKit
import UIKit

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

/// v4.203: full-screen immersive game screen with touch controls overlaid
/// semi-transparent at the bottom corners.
/// v4.214: the scene viewport expands to the display aspect instead of
/// letterboxing 480x270 — wider screens show more map horizontally,
/// taller screens more vertically (never less than 480x270; see
/// ArenaScene.setViewport for the formula and caps).
/// v4.206: controls follow the Android reference layout — joystick +
/// character-swap button bottom-left; item / 공격 (attack) / 점프 (jump)
/// round buttons bottom-right. Item tap uses the selected item
/// (bomb/mine/rocket/card + timed power/speed/roller/shoes, v4.226),
/// long-press cycles the selection, so every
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
/// sprite (ITEM17) above its name+count label.
/// v4.230 (user request): count 0 / none held shows ONLY the plain white
/// translucent circle — no sprite, label, or count (replaces the v4.208
/// greyscale dim). Picking an item up makes the image appear; cycling to
/// a 0-count item shows the empty circle. A running timed-item timer
/// still shows image + seconds even at count 0 (v4.226).
/// v4.209: the swap button shows the other character's idle sprite at
/// their stored level/form (the select/portrait_*.png files it used before
/// are purple decoration shapes, not portraits).
/// v4.211: all four round buttons use a white 50% fill (user request,
/// replacing the teal/red/green/dark fills) with dark labels for contrast,
/// and the swap button shrinks its sprite so the 교대 label sits inside
/// the circle like the other buttons' labels.
/// v4.212: the four buttons move into an Xbox-style diamond cluster
/// bottom-right (user request, Xbox virtual-pad reference): top = 교대
/// (swap, moved from beside the joystick), left = 아이템 (item),
/// right = 공격 (attack), bottom = 점프 (jump). The joystick stays
/// bottom-left, now alone. Uniform diameters; adjacent centres are
/// 1.06 diameters apart and each button's hit area is its circle
/// (contentShape), so the circles never overlap and simultaneous
/// attack (right) + jump (bottom) presses register as two buttons.
/// v4.213: diamond buttons shrunk 25% (user request — too big): the
/// diameter formula is scaled by 0.75 (cap 78 -> 58.5pt, floor 52 ->
/// 39pt) and the in-button labels are now diameter-relative instead of
/// fixed caption size so they cannot overflow the smaller circles.
/// Geometry ratios, anchor, fills, sprites, and actions unchanged.
/// v4.214: per-device-class layout presets (user direction: phone and pad
/// layouts separate, not one shared formula). Every idiom-tuned number —
/// viewport expansion caps and overlay control sizing/anchoring — lives
/// here so each device class can be tuned independently.
/// - Phone landscape expands the viewport width (height 270 fixed);
///   phone portrait keeps the 480x270 viewport letterboxed (a tall-slit
///   expansion would show a narrow column of map; letterboxed, the game
///   sits centred with the controls below it like a handheld).
/// - Pad landscape expands the height (width 480 fixed, 4:3 -> 480x360);
///   pad portrait expands to the 480x480 cap with top/bottom bars.
/// - Pad controls are larger in absolute pt (bigger screen, longer thumb
///   travel); phone values are the user-tuned v4.213 numbers unchanged.
struct EPoppleLayout {
    var maxViewportWidth: CGFloat    // cap when expanding width (aspect >= 16:9)
    var maxViewportHeight: CGFloat   // cap when expanding height (aspect < 16:9)
    var portraitLetterbox: Bool      // aspect < 1 keeps 480x270 instead of expanding height
    var joystickCap: CGFloat
    var joystickFloor: CGFloat
    var joystickWidthCoeff: CGFloat
    var buttonCap: CGFloat           // diamond button diameter
    var buttonFloor: CGFloat
    var buttonWidthCoeff: CGFloat
    var buttonHeightCoeff: CGFloat
    var margin: CGFloat              // horizontal control margin, added to the safe-area inset
    var bottomMargin: CGFloat        // added to the bottom safe-area inset (home indicator)

    static let phone = EPoppleLayout(
        maxViewportWidth: 640, maxViewportHeight: 360, portraitLetterbox: true,
        joystickCap: 120, joystickFloor: 84, joystickWidthCoeff: 0.27,
        buttonCap: 58.5, buttonFloor: 39, buttonWidthCoeff: 0.1275, buttonHeightCoeff: 0.15,
        margin: 16, bottomMargin: 16)
    static let pad = EPoppleLayout(
        maxViewportWidth: 640, maxViewportHeight: 480, portraitLetterbox: false,
        joystickCap: 150, joystickFloor: 110, joystickWidthCoeff: 0.20,
        buttonCap: 72, buttonFloor: 52, buttonWidthCoeff: 0.09, buttonHeightCoeff: 0.11,
        margin: 24, bottomMargin: 24)
    static var current: EPoppleLayout {
        UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    }
}

/// v4.206: overlay state pushed by the scene on change (swap character,
/// item counts/selection). A class so the scene callback can write it.
final class ArenaControlModel: ObservableObject {
    @Published var state = ArenaControlState()
}

/// v4.217: virtual-pad visibility + gamepad item-button timing.
/// With a physical controller connected the pad fades out after 3 s
/// without touch; any touch fades it back in (that first touch only
/// reveals — the controls are not hit-testable while hidden, and
/// ArenaView suppresses the warp-marker tap for the revealing touch).
/// Without a controller the pad is always visible, as before.
final class ArenaPadModel: ObservableObject {
    @Published private(set) var padVisible = true
    private var controllerConnected = false
    private var touchActive = false
    private var hideWork: DispatchWorkItem?

    func setControllerConnected(_ connected: Bool) {
        controllerConnected = connected
        if connected {
            scheduleHide()
        } else {
            hideWork?.cancel(); hideWork = nil
            show()
        }
    }

    func touchBegan() {
        touchActive = true
        hideWork?.cancel(); hideWork = nil
        show()
    }

    func touchEnded() {
        touchActive = false
        scheduleHide()
    }

    private func show() {
        if !padVisible {
            withAnimation(.easeInOut(duration: 0.3)) { padVisible = true }
        }
    }

    private func scheduleHide() {
        hideWork?.cancel(); hideWork = nil
        guard controllerConnected, !touchActive else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.controllerConnected, !self.touchActive else { return }
            withAnimation(.easeInOut(duration: 0.3)) { self.padVisible = false }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    // Gamepad X (item): tap uses on release, holding 0.45 s cycles —
    // the same contract as the touch item button (v4.206), so a cycle
    // never also fires item use.
    private var itemWork: DispatchWorkItem?
    private var itemLongPressed = false

    func gamepadItemDown(scene: ArenaScene) {
        itemLongPressed = false
        itemWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak scene] in
            guard let self = self, let scene = scene else { return }
            self.itemLongPressed = true
            scene.cycleItemPressed()
        }
        itemWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func gamepadItemUp(scene: ArenaScene) {
        itemWork?.cancel(); itemWork = nil
        if !itemLongPressed { scene.itemPressed() }
        itemLongPressed = false
    }

    /// Controller disconnected mid-hold: drop the pending cycle/use.
    func gamepadReset() {
        itemWork?.cancel(); itemWork = nil
        itemLongPressed = false
    }
}

struct ArenaView: View {
    @Binding var startRequest: ArenaStartRequest
    var onEnding: (() -> Void)?
    /// v4.132: game over (no lives left) -> title (DOS gameOver -> loadLogo -> title).
    var onGameOver: (() -> Void)?
    @State private var appliedToken = 0
    @State private var scene = ArenaScene(size: CGSize(width: 480, height: 270))
    @StateObject private var controls = ArenaControlModel()
    @StateObject private var pad = ArenaPadModel()   // v4.217: virtual-pad auto-hide + gamepad item timing
    @ObservedObject private var gamepad = GamepadManager.shared
    @State private var gamepadHandlerID: UUID?
    @State private var suppressItemUntil = Date.distantPast   // v4.206: long-press cycle must not also fire item use on release
    @State private var attackTouchDown = false   // v4.227 hold tracking
    @State private var jumpTouchDown = false
    @State private var loadingImage: UIImage?   // v4.222: DOS NOW LOADING screen, shown on every stage load
    @State private var loadingWork: DispatchWorkItem?
    init(startRequest: Binding<ArenaStartRequest> = .constant(ArenaStartRequest()), onEnding: (() -> Void)? = nil, onGameOver: (() -> Void)? = nil) {
        _startRequest = startRequest
        self.onEnding = onEnding
        self.onGameOver = onGameOver
    }
    /// Apply a title-screen Start once: fresh game (chosen character, Lv1,
    /// requested stage) or CONTINUE (restore the saved run).
    /// v4.222: DOS NOW LOADING screen. Exe: showNowLoading (file
    /// 0x627A0) picks (time % 4) of NOW1/NOW2/NOW3/NOW5.PCX
    /// (da1[44..47], 320x200) and every stage loader calls it first,
    /// so it is up for the whole load — game start, CONTINUE, gates,
    /// warp, boss and special-room entries alike. The port loads
    /// synchronously, so the screen is held for a fixed 0.9 s with
    /// the scene paused (DOS duration was the CD/HDD load time).
    private func showNowLoading(_ why: String) {
        guard loadingImage == nil else { return }   // start request + stage-change callback fire together
        let names = ["now1", "now2", "now3", "now5"]
        let name = names[Int(Date().timeIntervalSince1970) % 4]
        loadingImage = TitleArt.image("nowloading/\(name).png")
        GameLog.log("NOWLOADING \(name) \(why)")
        scene.isPaused = true
        loadingWork?.cancel()
        let work = DispatchWorkItem { [scene] in scene.isPaused = false }
        loadingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            work.perform()
            loadingImage = nil
        }
    }

    private func applyStartRequest(_ r: ArenaStartRequest) {
        appliedToken = r.token
        showNowLoading(r.save != nil ? "continue" : "start")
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

    /// v4.217: physical controller mapping mirrors the diamond —
    /// A (bottom) jump, B (right) attack, X (left) item, Y (top) swap;
    /// LB/RB cycle the selected item backward/forward; left stick and
    /// dpad feed scene.controllerMove (OR-combined with the touch
    /// joystick in ArenaScene.move). Buttons call the exact same scene
    /// entry points as the touch buttons, so dialogue advance (B),
    /// warp select (stick/dpad + B confirm), and thunder (B+A pressed
    /// together, via the scene's 6-tick window) work unchanged.
    private func installGamepadHandler() {
        guard gamepadHandlerID == nil else { return }
        let scene = scene
        let pad = pad
        gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
            move: { scene.controllerMove = $0 },
            buttonDown: { button in
                switch button {
                case .a: scene.jumpPressed()
                case .b: scene.attackPressed()
                case .x: pad.gamepadItemDown(scene: scene)
                case .y: scene.swapPressed()
                case .leftShoulder: scene.cycleItemPressed(backward: true)
                case .rightShoulder: scene.cycleItemPressed()
                case .menu: break
                }
            },
            buttonUp: { button in
                // v4.227: attack/jump hold state (Powering, tired gate, thunder chord)
                if button == .x { pad.gamepadItemUp(scene: scene) }
                if button == .b { scene.attackReleased() }
                if button == .a { scene.jumpReleased() }
            },
            reset: { pad.gamepadReset(); scene.attackReleased(); scene.jumpReleased() }
        ))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // v4.214: feed the full display size (safe area ignored, like
            // the SpriteView) to the scene so its viewport matches the
            // device aspect; rotation/resize updates it live. The controls
            // overlay keeps its own safe-area GeometryReader below.
            GeometryReader { geo in
                Color.clear
                    .onAppear { scene.setViewport(for: geo.size, safeArea: (geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing, geo.safeAreaInsets.top, geo.safeAreaInsets.bottom)) }
                    .onChange(of: geo.size) { _ in scene.setViewport(for: geo.size, safeArea: (geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing, geo.safeAreaInsets.top, geo.safeAreaInsets.bottom)) }
                    // 180-degree rotation keeps the size but flips the notch side:
                    .onChange(of: geo.safeAreaInsets) { _ in scene.setViewport(for: geo.size, safeArea: (geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing, geo.safeAreaInsets.top, geo.safeAreaInsets.bottom)) }
            }
            .ignoresSafeArea()
            SpriteView(scene: scene).ignoresSafeArea()
            controlsOverlay
            if let img = loadingImage {
                ZStack {
                    Color.black
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                }
                .ignoresSafeArea()
            }
        }
        // v4.217: passive touch observation for pad auto-hide. The
        // revealing touch only reveals: controls are not hit-testable
        // while hidden, and the warp-marker tap is suppressed briefly.
        .background(TouchActivityTracker(
            onTouchBegan: {
                if !pad.padVisible {
                    scene.warpTapSuppressedUntil = Date().addingTimeInterval(0.35)
                }
                pad.touchBegan()
            },
            onTouchEnded: { pad.touchEnded() }
        ))
        .statusBarHidden(true)
        .onDisappear {
            loadingWork?.cancel(); loadingWork = nil; loadingImage = nil; scene.isPaused = false
            Bgm.stop()
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
            pad.gamepadReset()
            scene.controllerMove = .zero
            scene.touchMove = .zero
        }
        .onAppear {
            let model = controls
            scene.onControlState = { [weak model] in model?.state = $0 }
            scene.publishControlState(force: true)
            scene.syncBgm()
            scene.onStageChange = { stage in showNowLoading("stage \(stage)") }
            scene.onEnding = { onEnding?() }
            scene.onGameOver = { onGameOver?() }
            installGamepadHandler()
            pad.setControllerConnected(gamepad.isConnected)
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
        .onChange(of: gamepad.isConnected) { connected in
            pad.setControllerConnected(connected)
        }
        .onChange(of: pad.padVisible) { visible in
            // While hidden, block warp-marker taps outright; the touch
            // that reveals the pad then only reveals (0.35 s guard).
            scene.warpTapSuppressedUntil = visible
                ? Date().addingTimeInterval(0.35)
                : .distantFuture
        }
        .onChange(of: startRequest.token) { _ in
            if startRequest.token != appliedToken { applyStartRequest(startRequest) }
        }
    }

    /// Touch controls overlaid on the game: joystick bottom-left alone,
    /// and the four round buttons in an Xbox-style diamond cluster
    /// bottom-right (v4.212) — top 교대 (swap), left 아이템 (item),
    /// right 공격 (attack), bottom 점프 (jump) — semi-transparent so the
    /// game shows through. Sizes shrink on narrow (portrait phone) widths
    /// and short (landscape phone) heights so nothing overlaps.
    private var controlsOverlay: some View {
        // v4.214: the reader spans the full display (ignoresSafeArea) and
        // the anchors are inset explicitly by geo.safeAreaInsets + the
        // idiom margin, so the joystick/diamond never touch the notch /
        // Dynamic Island side edge or the home-indicator edge, in either
        // landscape orientation. (Before v4.214 this reader had no
        // ignoresSafeArea, so SwiftUI already laid it out inside the safe
        // area with a flat 16pt margin — clear of the notch, but implicit
        // and identical on phone/pad. The map/HUD side is handled in
        // ArenaScene.setViewport/layoutViewport.)
        GeometryReader { geo in
            let layout = EPoppleLayout.current
            let w = geo.size.width
            let h = geo.size.height
            let stick: CGFloat = min(layout.joystickCap, max(layout.joystickFloor, w * layout.joystickWidthCoeff))
            // Uniform diamond diameter; the cluster is 2.5 diameters across
            // (see diamondCluster). Phone: v4.213 values (cap 58.5pt);
            // pad: larger cap/floor for the bigger screen.
            let btn: CGFloat = min(layout.buttonCap, max(layout.buttonFloor, min(w * layout.buttonWidthCoeff, h * layout.buttonHeightCoeff)))
            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    JoystickView(size: stick) { scene.touchMove = $0 }   // v4.201: knob state lives in the child view; v4.217: touch vector is OR-combined with the gamepad's in ArenaScene.move
                    Spacer()
                    diamondCluster(diameter: btn)
                }
                .padding(.leading, geo.safeAreaInsets.leading + layout.margin)
                .padding(.trailing, geo.safeAreaInsets.trailing + layout.margin)
                .padding(.bottom, geo.safeAreaInsets.bottom + layout.bottomMargin)
            }
        }
        .ignoresSafeArea()
        // v4.217: fade out while a physical controller is connected and
        // the screen is untouched (ArenaPadModel); HUD is scene-space
        // and always stays. Not hit-testable while hidden, so the
        // revealing touch cannot press a button or grab the joystick.
        .opacity(pad.padVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: pad.padVisible)
        .allowsHitTesting(pad.padVisible)
    }

    /// v4.213: in-button label size scales with the button diameter
    /// (was fixed Font.caption, ~12pt, which would crowd/overflow the
    /// 25%-smaller circles — sprite + label must fit the diameter).
    /// ~0.16 diameters, clamped to 9...12pt for readability.
    private func labelFont(diameter: CGFloat) -> Font {
        Font.system(size: min(12, max(9, diameter * 0.16)), weight: .bold)
    }

    /// Xbox-style diamond: four uniform buttons at top/left/right/bottom
    /// around a centre, anchored by the enclosing HStack to the
    /// bottom-right corner. Centre-to-button pitch is 0.75 diameters, so
    /// adjacent centres are ~1.06 diameters apart — circles nearly
    /// touching with a slight gap, like the reference, and never
    /// overlapping (hit areas are the circles, see contentShape in each
    /// button), so simultaneous attack+jump presses stay two touches.
    /// Cluster bounding box is 2.5 diameters square.
    private func diamondCluster(diameter: CGFloat) -> some View {
        let pitch = diameter * 0.75
        return ZStack {
            swapButton(diameter: diameter)
                .offset(x: 0, y: -pitch)
            itemButton(diameter: diameter)
                .offset(x: -pitch, y: 0)
            holdActionButton("공격", frame: controls.state.character == "FAN" ? 1550 : 1559,
                             diameter: diameter, down: $attackTouchDown,
                             onDown: { scene.attackPressed() }, onUp: { scene.attackReleased() })
                .offset(x: pitch, y: 0)
            holdActionButton("점프", frame: 158,
                             diameter: diameter, down: $jumpTouchDown,
                             onDown: { scene.jumpPressed() }, onUp: { scene.jumpReleased() })
                .offset(x: 0, y: pitch)
        }
        .frame(width: diameter * 2.5, height: diameter * 2.5)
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
                    .font(labelFont(diameter: diameter))
                    .foregroundColor(.black.opacity(0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
            .contentShape(Circle())   // v4.212: circular hit area, diamond neighbours never overlap
        }
        .accessibilityLabel("캐릭터 교대")
    }

    /// Item button: selected item's pickup sprite (ITEM17 frames, the same
    /// art as the in-world pickups) over a small name+count label; tap uses
    /// it, long-press cycles bomb -> mine -> rocket -> card -> power ->
    /// speed -> roller -> shoes (timed items only while count > 0,
    /// v4.226; while a timer runs the label shows seconds left instead of
    /// the count). v4.230 (user request): count 0 with no timer shows
    /// ONLY the plain white translucent circle (same fill/border as the
    /// other buttons) — no sprite, name, or count; it stays tappable and
    /// long-press cyclable, and picking an item up makes the image
    /// appear. Selection/counts arrive via
    /// ArenaControlState, so pickup auto-select, cycling, using the last
    /// one, and character swap (shared selection) all refresh the image.
    private func itemButton(diameter: CGFloat) -> some View {
        let names = ["폭탄", "지뢰", "로켓", "카드", "파워", "스피드", "롤러", "신발"]
        let frames = [224, 193, 219, 323, 245, 271, 112, 121]   // ITEM17 pickup bases (ArenaScene.itemAnim)
        let counts = [controls.state.bombs, controls.state.mines, controls.state.rockets, controls.state.cards,
                      controls.state.powerGloves, controls.state.speedGloves, controls.state.rollers, controls.state.jumpShoes]
        let timerSecs = [0, 0, controls.state.rocketTimerSec, 0,
                         controls.state.powerGloveTimerSec, controls.state.speedGloveTimerSec, controls.state.rollerTimerSec, controls.state.jumpShoesTimerSec]
        let sel = min(max(controls.state.selectedItem, 0), 7)
        let empty = counts[sel] <= 0 && timerSecs[sel] <= 0
        return Button {
            if Date() < suppressItemUntil { return }   // release after a cycle long-press
            scene.itemPressed()
        } label: {
            VStack(spacing: 0) {
                if !empty {
                    if let img = Library.frameImage(set: "ITEM17", frame: frames[sel]) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: diameter * 0.72, height: diameter * 0.52)
                    }
                    Text(timerSecs[sel] > 0 ? "\(names[sel]) \(timerSecs[sel])s" : "\(names[sel]) \(counts[sel])")
                        .font(labelFont(diameter: diameter))
                        .foregroundColor(.black.opacity(0.85))
                }
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
            .contentShape(Circle())   // v4.212: circular hit area, diamond neighbours never overlap
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            suppressItemUntil = Date().addingTimeInterval(0.6)
            scene.cycleItemPressed()
        })
        .accessibilityLabel("아이템 \(names[sel]) \(counts[sel])개\(timerSecs[sel] > 0 ? ", \(timerSecs[sel])초 남음" : ""), 길게 눌러 교체")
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
                    .font(labelFont(diameter: diameter))
                    .foregroundColor(.black.opacity(0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.white.opacity(0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
            .contentShape(Circle())   // v4.212: circular hit area, diamond neighbours never overlap
        }
        .accessibilityLabel(label)
    }

    /// v4.227: attack/jump button with press AND release events (hold =
    /// Powering / tired gate / thunder chord). Same circle geometry and
    /// art as actionButton; a zero-distance drag reports down once and
    /// up on release, preserving simultaneous attack+jump touches.
    private func holdActionButton(_ label: String, frame: Int, diameter: CGFloat,
                                  down: Binding<Bool>,
                                  onDown: @escaping () -> Void, onUp: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            if let img = actionButtonImage(frame: frame) {
                Image(uiImage: img)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: diameter * 0.78, height: diameter * 0.62)
            }
            Text(label)
                .font(labelFont(diameter: diameter))
                .foregroundColor(.black.opacity(0.85))
        }
        .frame(width: diameter, height: diameter)
        .background(Circle().fill(Color.white.opacity(down.wrappedValue ? 0.75 : 0.5)))
        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                if !down.wrappedValue { down.wrappedValue = true; onDown() }
            }
            .onEnded { _ in
                down.wrappedValue = false; onUp()
            })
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
