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
/// (thunder) is unchanged.
/// v4.233: touch input rebuilt after the RBOFF (Ragnarok Battle
/// Offline iOS) VirtualPad: ONE UIKit multitouch layer receives every
/// finger and binds it to the nearest control (capture radius wider
/// than the drawn circles), sliding a finger between buttons switches
/// the press, touchesCancelled/releaseAll never leave a stuck press,
/// and attack/jump get RBOFF's min-hold (0.10 s) + re-press gap
/// (0.05 s) + owed re-press so rapid taps are never swallowed. The
/// SwiftUI circles/joystick are visuals only (allowsHitTesting false).
/// Swap now fires on touch-down (was Button release); item tap still
/// uses on release and long-press (0.45 s) still cycles.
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
    var buttonPitchCoeff: CGFloat    // v4.253: cluster centre -> button centre, in diameters
    var margin: CGFloat              // horizontal control margin, added to the safe-area inset
    var joystickMargin: CGFloat      // v4.236: joystick-only leading margin (phone stick moved inward at user request; diamond keeps `margin`)
    var bottomMargin: CGFloat        // added to the bottom safe-area inset (home indicator)

    static let phone = EPoppleLayout(
        maxViewportWidth: 640, maxViewportHeight: 360, portraitLetterbox: true,
        joystickCap: 120, joystickFloor: 84, joystickWidthCoeff: 0.27,
        buttonCap: 52, buttonFloor: 36, buttonWidthCoeff: 0.1133, buttonHeightCoeff: 0.1333, buttonPitchCoeff: 1.06,
        margin: 16, joystickMargin: 28, bottomMargin: 16)
    static let pad = EPoppleLayout(
        maxViewportWidth: 640, maxViewportHeight: 480, portraitLetterbox: false,
        joystickCap: 150, joystickFloor: 110, joystickWidthCoeff: 0.20,
        buttonCap: 64, buttonFloor: 46, buttonWidthCoeff: 0.08, buttonHeightCoeff: 0.0978, buttonPitchCoeff: 1.06,
        margin: 24, joystickMargin: 24, bottomMargin: 24)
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

/// v4.238: cheat letter pad state. DOS cheats are typed on the keyboard
/// during a stage (processCheatKey in every playStage* loop); the port
/// shows a letter pad in-game instead. A class so the gamepad menu
/// handler can toggle it too.
final class ArenaCheatModel: ObservableObject {
    @Published var showPad = false
    @Published var typed = ""
    @Published var toast: String?
    private var toastWork: DispatchWorkItem?

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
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
    @StateObject private var touch = ArenaTouchController()   // v4.233: RBOFF-style UIKit multitouch layer state
    @StateObject private var cheat = ArenaCheatModel()   // v4.238: DOS cheat letter pad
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
        // v4.243: warm the stage working set on the next run-loop tick,
        // after the NOW LOADING image has rendered and while the scene
        // is paused (stage build below is synchronous, so by then the
        // stage exists). Moves first-use decode/upload out of READY.
        DispatchQueue.main.async { [scene] in scene.warmUpStageAssets() }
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
    /// warp transit skip (B), and thunder (B+A pressed
    /// together, via the scene's 6-tick window) work unchanged.
    private func installGamepadHandler() {
        guard gamepadHandlerID == nil else { return }
        let scene = scene
        let pad = pad
        let cheat = cheat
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
                case .menu: cheat.showPad.toggle()   // v4.238: open/close the cheat letter pad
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
            itemBarOverlay   // v4.287: DOS item-select bar (stays up with a gamepad); v4.290: slots tappable to select
            cheatOverlay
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
            touch.releaseAll()   // v4.233: no stuck touch press across screens
            scene.controllerMove = .zero
            scene.touchMove = .zero
        }
        .onAppear {
            let model = controls
            scene.onControlState = { [weak model] in model?.state = $0 }
            scene.publishControlState(force: true)
            scene.syncBgm()
            scene.onStageChange = { stage in
                showNowLoading("stage \(stage)")
                DispatchQueue.main.async { [scene] in scene.warmUpStageAssets() }   // v4.243: see applyStartRequest
            }
            scene.onEnding = { onEnding?() }
            scene.onGameOver = { onGameOver?() }
            touch.scene = scene   // v4.233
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
        // v4.238: pause while the cheat pad is open (typing on DOS did not
        // pause, but tapping letters with the game running would get the
        // player killed); the NOW LOADING pause wins if both are up.
        .onChange(of: cheat.showPad) { open in
            if open {
                touch.releaseAll()
                scene.isPaused = true
            } else if loadingImage == nil {
                scene.isPaused = false
            }
        }
    }

    /// v4.238: DOS cheat entry, adapted to touch. The original is typed
    /// on the keyboard during a stage; here a small 치트 button (or the
    /// gamepad menu button) opens a letter pad and the same codes are
    /// tapped in. A completed code applies at once, closes the pad and
    /// toasts the effect (DOS itself gives no feedback).
    private var cheatOverlay: some View {
        ZStack {
            VStack {
                HStack {
                    Spacer()
                    Button("치트") { cheat.showPad = true }
                        .font(.caption.bold())
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.black.opacity(0.35))
                        .cornerRadius(10)
                }
                Spacer()
            }
            .padding(.top, 6).padding(.trailing, 12)
            if let toast = cheat.toast {
                VStack {
                    Text(toast)
                        .font(.headline.bold())
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Color.black.opacity(0.55))
                        .cornerRadius(12)
                    Spacer()
                }
                .padding(.top, 44)
                .allowsHitTesting(false)
            }
            if cheat.showPad {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 8) {
                    Text("치트 입력").font(.headline.bold()).foregroundColor(.white)
                    Text(cheat.typed.isEmpty ? "—" : cheat.typed)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundColor(.yellow)
                        .frame(minHeight: 26)
                    ForEach(["ABCDEFGHIJ", "KLMNOPQRST", "UVWXYZ"], id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(Array(row), id: \.self) { ch in
                                Button(String(ch)) { cheatTap(ch) }
                                    .font(.body.bold())
                                    .foregroundColor(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.18))
                                    .cornerRadius(8)
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        Button("지우기") { cheat.typed = "" }
                        Button("닫기") { cheat.showPad = false }
                    }
                    .font(.body.bold()).foregroundColor(.white)
                    Text("EPQKQ 체력회복 · EPEK 글러브/로켓/롤러 · EPWHAEJ 폭탄/지뢰\nEPANWJR 무적 · EPRHDWK 잔기+1 · EPAHWHFL 전부")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                }
                .padding(14)
                .background(Color.black.opacity(0.75))
                .cornerRadius(16)
            }
        }
    }

    private func cheatTap(_ ch: Character) {
        cheat.typed.append(ch)
        if cheat.typed.count > 10 { cheat.typed.removeFirst(cheat.typed.count - 10) }
        if let label = scene.cheatLetter(ch) {
            cheat.typed = ""
            cheat.showPad = false
            cheat.showToast(label)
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
        // landscape orientation.
        // v4.233: geometry is computed as absolute centres (same anchors
        // as the old HStack/VStack layout) and handed to the UIKit touch
        // layer; the SwiftUI visuals are positioned on those centres and
        // do not hit-test.
        GeometryReader { geo in
            let layout = EPoppleLayout.current
            let w = geo.size.width
            let h = geo.size.height
            let stick: CGFloat = min(layout.joystickCap, max(layout.joystickFloor, w * layout.joystickWidthCoeff))
            let btn: CGFloat = min(layout.buttonCap, max(layout.buttonFloor, min(w * layout.buttonWidthCoeff, h * layout.buttonHeightCoeff)))
            // v4.253 (user request, emulator-pad reference): buttons are
            // smaller and clearly separated. pitch (cluster centre ->
            // button centre) is 1.06 diameters, so adjacent centres are
            // ~1.5 diameters apart and the edge gap is ~0.5 diameters
            // (phone: 52pt buttons, ~78pt adjacent pitch, ~26pt gap).
            let pitch = btn * layout.buttonPitchCoeff
            let clusterHalf = pitch + btn / 2   // cluster edge -> centre
            let stickCentre = CGPoint(x: geo.safeAreaInsets.leading + layout.joystickMargin + stick / 2,
                                      y: h - geo.safeAreaInsets.bottom - layout.bottomMargin - stick / 2)
            // Right/bottom button edges sit exactly `margin` inside the
            // safe area (as before); the wider diamond grows left/up.
            let clusterCentre = CGPoint(x: w - geo.safeAreaInsets.trailing - layout.margin - clusterHalf,
                                        y: h - geo.safeAreaInsets.bottom - layout.bottomMargin - clusterHalf)
            // Order: 0 swap (top), 1 item (left), 2 attack (right), 3 jump (bottom)
            let centres = [CGPoint(x: clusterCentre.x, y: clusterCentre.y - pitch),
                           CGPoint(x: clusterCentre.x - pitch, y: clusterCentre.y),
                           CGPoint(x: clusterCentre.x + pitch, y: clusterCentre.y),
                           CGPoint(x: clusterCentre.x, y: clusterCentre.y + pitch)]
            let padLayout = ArenaPadLayout(joystickCentre: stickCentre, joystickSize: stick,
                                           buttonCentres: centres,
                                           buttonSpacing: pitch * CGFloat(2).squareRoot())
            ZStack {
                ArenaTouchLayer(layout: padLayout, controller: touch)
                    .frame(width: w, height: h)
                    .position(x: w / 2, y: h / 2)
                joystickVisual(size: stick)
                    .position(stickCentre)
                    .allowsHitTesting(false)
                swapButton(diameter: btn)
                    .position(centres[0])
                    .allowsHitTesting(false)
                itemButton(diameter: btn)
                    .position(centres[1])
                    .allowsHitTesting(false)
                actionButton("공격", frame: controls.state.character == "FAN" ? 1550 : 1559,
                             diameter: btn, lit: touch.litButtons[2])
                    .position(centres[2])
                    .allowsHitTesting(false)
                actionButton("점프", frame: 158, diameter: btn, lit: touch.litButtons[3])
                    .position(centres[3])
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
        }
        .ignoresSafeArea()
        // v4.217: fade out while a physical controller is connected and
        // the screen is untouched (ArenaPadModel); HUD is scene-space
        // and always stays. Not hit-testable while hidden, so the
        // revealing touch cannot press a button or grab the joystick.
        .opacity(pad.padVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: pad.padVisible)
        .allowsHitTesting(pad.padVisible)
        .onChange(of: pad.padVisible) { visible in
            if !visible { touch.releaseAll() }   // v4.233: hiding mid-press releases everything (RBOFF releaseAll)
        }
    }

    /// v4.287: DOS ItemSelectScreen (ctor VA 0x76F10, process VA
    /// 0x770E0, show VA 0x77BC0) adapted to iOS. The DOS bar is a
    /// five-slot circular carousel at the bottom (slot x offsets
    /// -60/-30/0/+30/+60, selected in the centre, ITEM17 icon +
    /// count digits under it, placeholder slots when fewer than five
    /// items are owned, ITEMCHAN sound 36 on cycle). Port: the same
    /// five-slot carousel over the existing cycle order (bomb/mine/
    /// rocket/card always, timed items while owned or running),
    /// centred in the gap between joystick and diamond when it fits,
    /// otherwise centred above the control row (portrait phone).
    /// v4.290: tapping a slot selects that item directly (only
    /// the bar itself hit-tests; the rest of the overlay is
    /// transparent), and it sits outside the fading virtual pad so
    /// gamepad LB/RB cycling stays visible. Tap=use / long-press=
    /// cycle on the item button and gamepad cycle are unchanged.
    private var itemBarOverlay: some View {
        GeometryReader { geo in
            let layout = EPoppleLayout.current
            let w = geo.size.width
            let h = geo.size.height
            let stick: CGFloat = min(layout.joystickCap, max(layout.joystickFloor, w * layout.joystickWidthCoeff))
            let btn: CGFloat = min(layout.buttonCap, max(layout.buttonFloor, min(w * layout.buttonWidthCoeff, h * layout.buttonHeightCoeff)))
            let pitch = btn * layout.buttonPitchCoeff
            let clusterHalf = pitch + btn / 2
            let stickCentre = CGPoint(x: geo.safeAreaInsets.leading + layout.joystickMargin + stick / 2,
                                      y: h - geo.safeAreaInsets.bottom - layout.bottomMargin - stick / 2)
            let clusterCentre = CGPoint(x: w - geo.safeAreaInsets.trailing - layout.margin - clusterHalf,
                                        y: h - geo.safeAreaInsets.bottom - layout.bottomMargin - clusterHalf)
            let gapLeft = stickCentre.x + stick / 2
            let gapRight = clusterCentre.x - clusterHalf
            let gapW = gapRight - gapLeft
            let inGap = gapW >= 5 * 34 + 16
            let slot: CGFloat = inGap ? min(40, (gapW - 16) / 5)
                : min(36, max(26, (w - geo.safeAreaInsets.leading - geo.safeAreaInsets.trailing - 32) / 5))
            let barW = slot * 5 + 12
            let barH = slot * 1.35
            let centreX = inGap ? (gapLeft + gapRight) / 2 : w / 2
            let controlsTop = min(stickCentre.y - stick / 2, clusterCentre.y - clusterHalf)
            let centreY = inGap
                ? h - geo.safeAreaInsets.bottom - layout.bottomMargin - barH / 2
                : controlsTop - 8 - barH / 2
            itemBar(slot: slot, barW: barW, barH: barH)
                .position(x: centreX, y: centreY)
        }
        .ignoresSafeArea()
    }

    private func itemBar(slot: CGFloat, barW: CGFloat, barH: CGFloat) -> some View {
        let frames = [224, 193, 219, 323, 245, 271, 112, 121]   // ITEM17 pickup bases (same as itemButton)
        let counts = [controls.state.bombs, controls.state.mines, controls.state.rockets, controls.state.cards,
                      controls.state.powerGloves, controls.state.speedGloves, controls.state.rollers, controls.state.jumpShoes]
        let timerSecs = [0, 0, controls.state.rocketTimerSec, 0,
                         controls.state.powerGloveTimerSec, controls.state.speedGloveTimerSec, controls.state.rollerTimerSec, controls.state.jumpShoesTimerSec]
        let sel = min(max(controls.state.selectedItem, 0), 7)
        // Existing cycle order; the selected timed item stays in the
        // carousel while its timer runs even at count 0.
        var order = (0..<8).filter { $0 < 4 || counts[$0] > 0 || $0 == sel }
        while order.count < 5 { order.append(-1) }   // DOS placeholder slots (types 0x26-0x28)
        let selPos = order.firstIndex(of: sel) ?? 0
        let visible = (-2...2).map { off -> Int in
            let n = order.count
            return order[((selPos + off) % n + n) % n]
        }
        return HStack(spacing: 0) {
            ForEach(visible.indices, id: \.self) { pos in
                let idx = visible[pos]
                let isSel = pos == 2
                VStack(spacing: 1) {
                    if idx >= 0, let img = Library.frameImage(set: "ITEM17", frame: frames[idx]) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: slot * (isSel ? 0.92 : 0.72), height: slot * (isSel ? 0.78 : 0.6))
                            .opacity(counts[idx] <= 0 && timerSecs[idx] <= 0 ? 0.4 : 1)
                    } else {
                        Circle().fill(Color.white.opacity(0.15))
                            .frame(width: slot * 0.3, height: slot * 0.3)
                            .frame(height: slot * 0.6)
                    }
                    Text(idx >= 0 ? (timerSecs[idx] > 0 ? "\(timerSecs[idx])s" : "\(counts[idx])") : " ")
                        .font(Font.system(size: min(12, max(9, slot * 0.32)), weight: .bold))
                        .foregroundColor(isSel ? .yellow : .white)
                        .shadow(color: .black, radius: 1)
                }
                .frame(width: slot, height: barH - 8)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(isSel ? Color.yellow.opacity(0.22) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(isSel ? Color.yellow.opacity(0.9) : Color.clear, lineWidth: 2))
                .contentShape(Rectangle())
                .onTapGesture { if idx >= 0 { scene.selectItemPressed(idx) } }   // v4.290: tap slot to select
            }
        }
        .frame(width: barW, height: barH)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.35), lineWidth: 1))
        .accessibilityLabel("아이템 바, 선택 \(sel + 1)번")
    }

    /// v4.233: joystick visual only; the knob offset comes from the
    /// touch controller (centre-based analog vector, RBOFF-style).
    private func joystickVisual(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color.gray.opacity(0.25)).frame(width: size, height: size)
            Circle().fill(Color.gray.opacity(0.6)).frame(width: size * 0.37, height: size * 0.37)
                .offset(touch.stickOffset)
        }
        .frame(width: size, height: size)
    }

    /// v4.213: in-button label size scales with the button diameter
    /// (was fixed Font.caption, ~12pt, which would crowd/overflow the
    /// 25%-smaller circles — sprite + label must fit the diameter).
    /// ~0.16 diameters, clamped to 9...12pt for readability.
    private func labelFont(diameter: CGFloat) -> Font {
        Font.system(size: min(12, max(9, diameter * 0.16)), weight: .bold)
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
        // v4.240 (user request): partner down -> manual tag is blocked
        // (ArenaScene.swapPressed guard), so the button reads as
        // switched off: dark fill, greyscaled faint sprite, dim label.
        // Reviving the partner restores the normal white 50% look.
        let down = controls.state.partnerDown
        return VStack(spacing: 0) {
                if let img = formImage(character: other, level: controls.state.otherLevel,
                                       frame: other == "FAN" ? 30 : 62) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: diameter * 0.66, height: diameter * 0.55)
                        .saturation(down ? 0 : 1)
                        .opacity(down ? 0.35 : 0.95)
                }
                Text("교대")
                    .font(labelFont(diameter: diameter))
                    .foregroundColor(down ? .white.opacity(0.45) : .black.opacity(0.85))
            }
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(down ? Color.black.opacity(0.45)
                                           : Color.white.opacity(touch.litButtons[0] ? 0.75 : 0.5)))
            .overlay(Circle().stroke(Color.white.opacity(down ? 0.25 : 0.7), lineWidth: 2))
            .accessibilityLabel(down ? "캐릭터 교대 불가, 파트너 다운" : "캐릭터 교대")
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
        return VStack(spacing: 0) {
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
            .background(Circle().fill(Color.white.opacity(touch.litButtons[1] ? 0.75 : 0.5)))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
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

    /// Attack/jump button visual (sprite over Korean label, white 50%
    /// fill brightening while lit). v4.233: touch handling lives in
    /// ArenaTouchController; this only draws.
    private func actionButton(_ label: String, frame: Int, diameter: CGFloat, lit: Bool) -> some View {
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
        .background(Circle().fill(Color.white.opacity(lit ? 0.75 : 0.5)))
        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
        .accessibilityLabel(label)
    }
}

/// v4.233: RBOFF-style touch input (adapted from RBOFFios
/// VirtualPad.swift PadTouchController/PadTouchView, user-supplied
/// source). One UIKit multitouch layer receives every finger and binds
/// it to the nearest control:
/// - capture radius wider than the drawn circles (buttons: 0.65x the
///   neighbour-centre spacing, joystick: 1.6x its radius — RBOFF's
///   buttonCapture/dpadCapture), so gaps and circle edges still press;
/// - sliding a finger between buttons switches the press;
/// - attack/jump keep RBOFF's minHold 0.10 s + reGap 0.05 s + owed
///   re-press, so a very fast re-tap is delivered as a separate press
///   instead of being swallowed by the previous hold;
/// - lit state has RBOFF's 0.18 s minimum so short taps visibly flash;
/// - touchesCancelled and releaseAll() (pad hide / screen exit) never
///   leave a stuck press.
/// EPopple adaptations: the joystick stays analog (centre-based
/// vector, 0.08 deadzone); swap fires on touch-down; item keeps its
/// contract (tap = use on release, 0.45 s hold = cycle, no use after
/// a cycle). Button indices: 0 swap, 1 item, 2 attack, 3 jump.
struct ArenaPadLayout {
    var joystickCentre = CGPoint.zero
    var joystickSize: CGFloat = 0
    var buttonCentres = [CGPoint](repeating: .zero, count: 4)
    var buttonSpacing: CGFloat = 0   // neighbour centre distance

    static let joystickCapture: CGFloat = 1.6   // RBOFF dpadCapture
    // v4.253: was RBOFF's 0.78; at the wider 1.5-diameter spacing that
    // reach (1.17 diameters) would eat warp-marker taps well outside
    // the cluster. 0.65 gives reach ~0.97 diameters: the gap midpoint
    // between adjacent buttons (0.75 diameters from each centre) is
    // still covered, so sliding attack<->jump never drops, and the
    // nearest-centre assignment resolves overlaps.
    static let buttonCapture: CGFloat = 0.65

    var joystickReach: CGFloat { joystickSize / 2 * Self.joystickCapture }
    var buttonReach: CGFloat { buttonSpacing * Self.buttonCapture }

    func inJoystick(_ p: CGPoint) -> Bool {
        hypot(p.x - joystickCentre.x, p.y - joystickCentre.y) <= joystickReach
    }
    func nearestButton(_ p: CGPoint) -> Int? {
        var best = -1
        var bestD = CGFloat.greatestFiniteMagnitude
        for (i, c) in buttonCentres.enumerated() {
            let d = hypot(p.x - c.x, p.y - c.y)
            if d < bestD { bestD = d; best = i }
        }
        return (best >= 0 && bestD <= buttonReach) ? best : nil
    }
}

final class ArenaTouchController: ObservableObject {
    static let deadzone: CGFloat = 0.08        // RBOFF PadTouchController.deadzone
    static let minHold: TimeInterval = 0.10    // RBOFF: a quick tap still holds the key this long
    static let reGap: TimeInterval = 0.05      // RBOFF: minimum released gap so a re-tap reads as a new press
    static let minLit: TimeInterval = 0.18     // RBOFF: minimum lit time
    static let itemLongPress: TimeInterval = 0.45

    weak var scene: ArenaScene?
    @Published private(set) var litButtons = [Bool](repeating: false, count: 4)
    @Published private(set) var stickOffset = CGSize.zero

    private var joystickTouch: ObjectIdentifier?
    private var buttonTouch: [ObjectIdentifier: Int] = [:]   // finger -> button (-1 = none)
    private var want = [Bool](repeating: false, count: 4)    // a finger is on the button now
    private var owed = [Bool](repeating: false, count: 4)    // an undelivered re-press (attack/jump)
    private var keyDown = [Bool](repeating: false, count: 4) // press delivered to the scene (attack/jump)
    private var downAt = [Date](repeating: .distantPast, count: 4)
    private var lastUp = [Date](repeating: .distantPast, count: 4)
    private var litUntil = [Date](repeating: .distantPast, count: 4)
    private var itemWork: DispatchWorkItem?
    private var itemLongPressed = false

    private func later(_ s: TimeInterval, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, s), execute: f)
    }

    // MARK: touch events (ArenaTouchView)
    func touchBegan(_ id: ObjectIdentifier, at p: CGPoint, layout L: ArenaPadLayout) {
        if joystickTouch == nil && L.inJoystick(p) {
            joystickTouch = id
            updateJoystick(p, L)
            return
        }
        buttonTouch[id] = L.nearestButton(p) ?? -1
        refreshButtons()
    }
    func touchMoved(_ id: ObjectIdentifier, at p: CGPoint, layout L: ArenaPadLayout) {
        if id == joystickTouch {
            updateJoystick(p, L)
        } else if buttonTouch[id] != nil {
            buttonTouch[id] = L.nearestButton(p) ?? -1   // slide to another button = that button presses
            refreshButtons()
        }
    }
    func touchEnded(_ id: ObjectIdentifier) {
        if id == joystickTouch {
            joystickTouch = nil
            scene?.touchMove = .zero
            if stickOffset != .zero { stickOffset = .zero }
        } else if buttonTouch.removeValue(forKey: id) != nil {
            refreshButtons()
        }
    }
    /// Pad hidden / screen exit: release everything (RBOFF releaseAll).
    func releaseAll() {
        joystickTouch = nil
        buttonTouch.removeAll()
        scene?.touchMove = .zero
        if stickOffset != .zero { stickOffset = .zero }
        itemWork?.cancel(); itemWork = nil; itemLongPressed = false
        for i in 0..<4 {
            want[i] = false; owed[i] = false
            if keyDown[i] { keyDown[i] = false; lastUp[i] = Date(); deliverUp(i) }
            litUntil[i] = .distantPast
            if litButtons[i] { litButtons[i] = false }
        }
    }

    // MARK: joystick (analog, centre-based)
    private func updateJoystick(_ p: CGPoint, _ L: ArenaPadLayout) {
        let r = max(1, L.joystickSize / 3)   // full deflection at 1/3 diameter, as the old drag stick
        var dx = (p.x - L.joystickCentre.x) / r
        var dy = -(p.y - L.joystickCentre.y) / r   // scene y is up
        let mag = hypot(dx, dy)
        if mag < Self.deadzone { dx = 0; dy = 0 }
        else if mag > 1 { dx /= mag; dy /= mag }
        scene?.touchMove = CGVector(dx: dx, dy: dy)
        let off = CGSize(width: dx * r, height: -dy * r)
        if off != stickOffset { stickOffset = off }
    }

    // MARK: buttons
    private func refreshButtons() {
        var counts = [Int](repeating: 0, count: 4)
        for b in buttonTouch.values where b >= 0 { counts[b] += 1 }
        for i in 0..<4 { setWant(i, counts[i] > 0) }
    }
    private func setWant(_ i: Int, _ on: Bool) {
        guard want[i] != on else { return }
        want[i] = on
        if on {
            if keyDown[i] { owed[i] = true }   // re-pressed before the previous hold released: deliver again after the gap
            litUntil[i] = Date().addingTimeInterval(Self.minLit)
        }
        switch i {
        case 0:   // swap: fire on touch-down
            if on { scene?.swapPressed() }
        case 1:   // item: hold 0.45 s cycles, release uses (unless cycled)
            if on {
                itemLongPressed = false
                itemWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.want[1] else { return }
                    self.itemLongPressed = true
                    self.scene?.cycleItemPressed()
                }
                itemWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.itemLongPress, execute: work)
            } else {
                itemWork?.cancel(); itemWork = nil
                if !itemLongPressed { scene?.itemPressed() }
                itemLongPressed = false
            }
        default:  // attack / jump: RBOFF min-hold + owed re-press
            syncKey(i)
        }
        syncLit(i)
    }
    /// Match the delivered press to want/owed (RBOFF syncKey). Safe to
    /// call repeatedly; timers re-enter here.
    private func syncKey(_ i: Int) {
        let now = Date()
        if keyDown[i] {
            guard !want[i] || owed[i] else { return }
            let wait = downAt[i].addingTimeInterval(Self.minHold).timeIntervalSince(now)
            if wait > 0 { later(wait) { [weak self] in self?.syncKey(i) }; return }
            keyDown[i] = false; lastUp[i] = now
            deliverUp(i)
        }
        if want[i] || owed[i] {
            let wait = lastUp[i].addingTimeInterval(Self.reGap).timeIntervalSince(now)
            if wait > 0 { later(wait) { [weak self] in self?.syncKey(i) }; return }
            owed[i] = false
            keyDown[i] = true; downAt[i] = now
            deliverDown(i)
            if !want[i] { later(Self.minHold) { [weak self] in self?.syncKey(i) } }
        }
    }
    private func deliverDown(_ i: Int) {
        if i == 2 { scene?.attackPressed() } else if i == 3 { scene?.jumpPressed() }
    }
    private func deliverUp(_ i: Int) {
        if i == 2 { scene?.attackReleased() } else if i == 3 { scene?.jumpReleased() }
    }
    private func syncLit(_ i: Int) {
        let on = want[i] || Date() < litUntil[i]
        if litButtons[i] != on { litButtons[i] = on }
        if on && !want[i] {
            later(litUntil[i].timeIntervalSinceNow + 0.01) { [weak self] in self?.syncLit(i) }
        }
    }
}

/// Full-screen transparent UIKit multitouch layer (RBOFF PadTouchView).
/// Only touches starting inside a control's capture radius are taken;
/// the rest pass through to the SpriteKit scene (warp-marker taps).
final class ArenaTouchView: UIView {
    var layout = ArenaPadLayout()
    var controller: ArenaTouchController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        layout.inJoystick(point) || layout.nearestButton(point) != nil
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { controller?.touchBegan(ObjectIdentifier(t), at: t.location(in: self), layout: layout) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { controller?.touchMoved(ObjectIdentifier(t), at: t.location(in: self), layout: layout) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { controller?.touchEnded(ObjectIdentifier(t)) }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { controller?.touchEnded(ObjectIdentifier(t)) }
    }
}

struct ArenaTouchLayer: UIViewRepresentable {
    let layout: ArenaPadLayout
    let controller: ArenaTouchController
    func makeUIView(context: Context) -> ArenaTouchView {
        let v = ArenaTouchView()
        v.controller = controller
        v.layout = layout
        return v
    }
    func updateUIView(_ v: ArenaTouchView, context: Context) {
        v.controller = controller
        v.layout = layout
    }
}

