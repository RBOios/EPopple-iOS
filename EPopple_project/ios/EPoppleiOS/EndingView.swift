import SwiftUI

/// v4.131: ending (DOS: playBossOckStageEnd -> playEnding -> showEnding).
///
/// The original plays Popple.da6 (519 frames, 14 fps, ~37 s, NO skip — the loop has
/// no checkKey) and then 12 stills (ENF1/ED1/ED2/ENF2/ED3/ED4/ENF3/ED5/ED6/ENF4/ED7/ED8,
/// each fade-in 100 ticks -> show 320 ticks -> fade-out 100 ticks, CD track 17).
/// The port shows the decoded da6 samples as a slideshow (20 frames x 1.0 s, ~20 s,
/// DOS ~37 s — compressed) and then the 12 stills (fade 0.8 s + hold 2.0 s + fade
/// 0.8 s each, ~43 s; the DOS tick rate is unconfirmed, so the tick timings are an
/// estimate — see ARENA.md v4.131). Track 17 plays from the start (the exe resumes
/// it from the boss-fight position; that offset is not reproduced).
///
/// Product decisions (differ from DOS, documented in ARENA.md v4.131):
/// - Tap to skip is allowed (DOS has no skip, but a ~60 s unskippable ending on
///   iOS is poor usability).
/// - ENF5 is NOT shown (the exe never displays it on a fresh boot->ending path).
/// - v4.230: the FLI section is WAV-only (B1BREAK at frame 225, FIRE loop
///   from frame >235); CD track 17 starts at the stills, loop:false.
/// - After the ending the app returns to the title. DOS exits the program instead,
///   which iOS cannot reproduce.
struct EndingView: View {
    var onDone: () -> Void
    @State private var fliIndex = 0
    @State private var stillIndex = -1
    @State private var stillOpacity = 0.0
    @State private var finished = false
    @State private var gamepadHandlerID: UUID?   // v4.217: A/B/Menu skips, like tap

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if stillIndex < 0, fliIndex < TitleArt.endingFrames.count {
                TitleArt.view("ending_fli/da6_\(TitleArt.endingFrames[fliIndex]).png")
                    .aspectRatio(320.0 / 200.0, contentMode: .fit)
                    .id(fliIndex)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: fliIndex)
            }
            if stillIndex >= 0 {
                TitleArt.view("ending_stills/still_\(TitleArt.endingStills[stillIndex]).png")
                    .aspectRatio(640.0 / 480.0, contentMode: .fit)
                    .opacity(stillOpacity)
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
            GameLog.log("ENDING start (da6 20 frames WAV-only + 12 stills, track 17)")
            Bgm.stop()   // v4.230: no music over the FLI section
            if gamepadHandlerID == nil {
                gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
                buttonDown: { [self] button in
                    if button == .a || button == .b || button == .menu { finish(skipped: true) }
                    }
                ))
            }
        }
        .onDisappear {
            Bgm.stop(); Sfx.stopAll()   // v4.230: FIRE loop must not outlive the ending
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
        }
        .task {
            for i in TitleArt.endingFrames.indices {
                if Task.isCancelled { return }
                fliIndex = i
                // v4.230: DOS ending FLI audio — B1BREAK at frame 225,
                // FIRE loop from frame >235 (first sample past it: 240).
                if TitleArt.endingFrames[i] == 225 { Sfx.play("B1BREAK") }
                if TitleArt.endingFrames[i] > 235 { Sfx.startLoop("FIRE") }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if Task.isCancelled { return }
            Sfx.stopLoop("FIRE")
            Bgm.play(17, loop: false)   // v4.230: track 17 at the stills only
            for i in TitleArt.endingStills.indices {
                if Task.isCancelled { return }
                stillIndex = i
                withAnimation(.easeInOut(duration: 0.8)) { stillOpacity = 1 }
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                if Task.isCancelled { return }
                withAnimation(.easeInOut(duration: 0.8)) { stillOpacity = 0 }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            if !Task.isCancelled { finish(skipped: false) }
        }
    }

    private func finish(skipped: Bool) {
        guard !finished else { return }
        finished = true
        GameLog.log("ENDING done skipped=\(skipped)")
        onDone()
    }
}
