import SwiftUI

/// v4.131: intro slideshow (DOS: playLogo -> playVisual, before the title).
///
/// The original plays two FLI movies: Byte.pop (90 frames, "BYTE SHOCK!" logo) and
/// Scene.pop (855 frames, 14 fps, ~61 s, CD track 2, skippable with Enter/Esc/click).
/// The port shows the decoded sample frames as a slideshow instead of the full FLI
/// (855 frames would be ~40 MB of PNGs): logo 10 frames x 0.45 s (~4.5 s, DOS ~5.1 s),
/// intro 36 frames x 1.0 s (~36 s, DOS ~61 s — compressed, documented in ARENA.md).
/// Tap anywhere to skip to the title, as in the original.
///
/// Palette note (analysis open point #11): the samples were decoded with the FLI's
/// internal palette. The exe swaps in SCENE1~6.PAL at frames 159/247/397/486/677;
/// whether the external palettes match the internal one is unconfirmed, so the
/// samples are used as decoded and the switch points are only marked by the extra
/// frames 159/247/397/486/677 in the list.
struct IntroView: View {
    var onDone: () -> Void
    @State private var index = 0
    @State private var finished = false
    @State private var gamepadHandlerID: UUID?   // v4.217: A/B/Menu skips, like tap

    /// (image path, seconds on screen), logo first then intro.
    private var steps: [(String, Double)] {
        TitleArt.logoFrames.map { ("intro_logo/byte_\($0).png", 0.45) } +
        TitleArt.sceneFrames.map { ("intro_scene/scene_\($0).png", 1.0) }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if index < steps.count {
                TitleArt.view(steps[index].0)
                    .aspectRatio(320.0 / 200.0, contentMode: .fit)
                    .id(index) // new identity per frame so the opacity transition crossfades
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: index)
            }
            VStack {
                Spacer()
                Text("탭하면 스킵 · tap to skip")
                    .font(.caption).foregroundColor(.white.opacity(0.6))
                    .padding(.bottom, 24)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish(skipped: true) }
        .onAppear {
            GameLog.log("INTRO start (logo 10 + scene 36 frames, track 2)")
            Bgm.play(2)
            if gamepadHandlerID == nil {
                gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
                buttonDown: { [self] button in
                    if button == .a || button == .b || button == .menu { finish(skipped: true) }
                    }
                ))
            }
        }
        .onDisappear {
            Bgm.stop()
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
        }
        .task {
            for (i, step) in steps.enumerated() {
                if Task.isCancelled { return }
                index = i
                try? await Task.sleep(nanoseconds: UInt64(step.1 * 1_000_000_000))
            }
            if !Task.isCancelled { finish(skipped: false) }
        }
    }

    private func finish(skipped: Bool) {
        guard !finished else { return }
        finished = true
        GameLog.log("INTRO done skipped=\(skipped)")
        onDone()
    }
}
