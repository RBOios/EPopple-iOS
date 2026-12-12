import SwiftUI

/// v4.267: ending FLI section played full-motion from an H.264 mp4 conversion
/// of Popple.da6 (tools/export_movie.py; 519 frames @ 14 fps, ~37 s), then the
/// 12 stills (ENF1/ED1/ED2/ENF2/ED3/ED4/ENF3/ED5/ED6/ENF4/ED7/ED8, fade
/// 0.8 s + hold 2.0 s + fade 0.8 s each; DOS fade-in 100 -> show 320 ->
/// fade-out 100 ticks, tick rate unconfirmed -- estimate, see ARENA.md
/// v4.131). The v4.131 sample-PNG slideshow (20 x 1.0 s) remains only as a
/// fallback if ending.mp4 is missing from the bundle.
///
/// DOS order (playBossOckStageEnd -> playEnding -> showEnding): da6 FLI has
/// NO skip in the original; tap-to-skip is a port usability decision.
/// - ENF5 is NOT shown (the exe never displays it on a fresh boot->ending path).
/// - v4.230: the FLI section is WAV-only (B1BREAK at frame 225, FIRE loop
///   from frame >235); CD track 17 starts at the stills, loop:false.
/// - After the ending the app returns to the title. DOS exits the program instead,
///   which iOS cannot reproduce.
struct EndingView: View {
    var onDone: () -> Void
    @StateObject private var movie = FliPlayer()
    @State private var fliIndex = 0
    @State private var stillIndex = -1
    @State private var stillOpacity = 0.0
    @State private var finished = false
    @State private var flashOpacity = 1.0   // v4.283: purple flash before the FLI (video 85:30)
    @State private var gamepadHandlerID: UUID?   // v4.217: A/B/Menu skips, like tap

    private var movieURL: URL? { FliMovie.url("ending.mp4") }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // v4.283 (E): FLI is a small centred inset in the original (320x200
            // inside 640x480), not fullscreen — ~62% of the smaller fit dimension.
            GeometryReader { geo in
                let w = min(geo.size.width, geo.size.height * 1.6) * 0.62
                ZStack {
                    if stillIndex < 0, movieURL != nil {
                        FliMovieView(player: movie.player)
                            .frame(width: w, height: w / 1.6)
                    } else if stillIndex < 0, fliIndex < TitleArt.endingFrames.count {
                        TitleArt.view("ending_fli/da6_\(TitleArt.endingFrames[fliIndex]).png")
                            .frame(width: w, height: w / 1.6)
                            .id(fliIndex)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: fliIndex)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            Color.purple.opacity(flashOpacity).ignoresSafeArea().allowsHitTesting(false)   // v4.283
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
            withAnimation(.easeOut(duration: 0.4)) { flashOpacity = 0 }   // v4.283 purple flash
            Bgm.stop()   // v4.230: no music over the FLI section
            if gamepadHandlerID == nil {
                gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
                buttonDown: { [self] button in
                    if button == .a || button == .b || button == .menu { finish(skipped: true) }
                    }
                ))
            }
            if let movieURL {
                GameLog.log("ENDING start (mp4 da6 WAV-only + 12 stills, track 17)")
                // v4.230 cues at 14 fps: B1BREAK frame 225, FIRE loop frame >235.
                movie.play(movie.prepare(movieURL), cues: [
                    (225.0 / 14.0, { Sfx.play("B1BREAK") }),
                    (236.0 / 14.0, { Sfx.startLoop("FIRE") }),
                ]) {
                    guard !finished else { return }
                    Sfx.stopLoop("FIRE")
                    Bgm.play(17, loop: false)   // v4.230: track 17 at the stills only
                    Task { await runStills() }
                }
            } else {
                GameLog.log("ENDING start (slideshow fallback + 12 stills, track 17)")
            }
        }
        .onDisappear {
            movie.stop()
            Bgm.stop(); Sfx.stopAll()   // v4.230: FIRE loop must not outlive the ending
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
        }
        .task {
            if movieURL != nil { return }   // mp4 path is driven by FliPlayer callbacks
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
            await runStills()
        }
    }

    private func runStills() async {
        for i in TitleArt.endingStills.indices {
            if finished { return }
            stillIndex = i
            // v4.283 (E): DOS fade 100 + show 320 + fade 100 ticks at ~70 Hz
            // = 1.43 + 4.57 + 1.43 s per still (video 7-7.5 s), was 3.6 s.
            withAnimation(.easeInOut(duration: 1.43)) { stillOpacity = 1 }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if finished { return }
            withAnimation(.easeInOut(duration: 1.43)) { stillOpacity = 0 }
            try? await Task.sleep(nanoseconds: 1_430_000_000)
        }
        if !finished { finish(skipped: false) }
    }

    private func finish(skipped: Bool) {
        guard !finished else { return }
        finished = true
        movie.stop()
        GameLog.log("ENDING done skipped=\(skipped)")
        onDone()
    }
}
