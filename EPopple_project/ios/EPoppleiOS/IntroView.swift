import SwiftUI

/// v4.267: intro movies (DOS: playLogo -> playVisual, before the title),
/// played full-motion from H.264 mp4 conversions of the original FLI files
/// (tools/export_movie.py): Byte.pop logo (90 frames @ 17.5 fps, ~5.1 s) then
/// Scene.pop intro (855 frames @ 14 fps, ~61 s, CD track 2), tap/gamepad to
/// skip, as in the original. LOGO1/LOGO2 WAVs play over the logo (v4.230);
/// track 2 starts with the scene and does not loop.
///
/// v4.131 showed decoded sample PNGs as a slideshow (logo 10 x 0.45 s, intro
/// 36 x 1.0 s), which looked choppy; that path remains only as a fallback if
/// an mp4 is missing from the bundle.
///
/// Palette: FLI-internal (see export_movie.py -- the exe's external
/// SCENE1~6.PAL swaps land on black cut frames / frames where the FLI's own
/// palette chunk already applies, so colours match the original).
struct IntroView: View {
    var onDone: () -> Void
    @StateObject private var movie = FliPlayer()
    @State private var index = 0
    @State private var finished = false
    @State private var gamepadHandlerID: UUID?   // v4.217: A/B/Menu skips, like tap

    private var logoURL: URL? { FliMovie.url("intro_logo.mp4") }
    private var sceneURL: URL? { FliMovie.url("intro_scene.mp4") }
    private var useMovie: Bool { logoURL != nil && sceneURL != nil }

    /// Slideshow fallback steps: (image path, seconds on screen), logo first.
    private var steps: [(String, Double)] {
        TitleArt.logoFrames.map { ("intro_logo/byte_\($0).png", 0.45) } +
        TitleArt.sceneFrames.map { ("intro_scene/scene_\($0).png", 1.0) }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if useMovie {
                FliMovieView(player: movie.player)
                    .ignoresSafeArea()
            } else if index < steps.count {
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
            // v4.230: DOS playLogo plays the LOGO1/LOGO2 WAVs (da2[52]/[53],
            // ~2.1 s / ~2.0 s) over the Byte.pop logo; CD track 2 starts
            // only with the Scene.pop intro and does not loop.
            Bgm.stop()
            if gamepadHandlerID == nil {
                gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
                buttonDown: { [self] button in
                    if button == .a || button == .b || button == .menu { finish(skipped: true) }
                    }
                ))
            }
            if useMovie, let logoURL, let sceneURL {
                GameLog.log("INTRO start (mp4 logo+scene, LOGO1/2 + track 2)")
                let sceneItem = movie.prepare(sceneURL)   // preload while logo plays
                Sfx.play("LOGO1")
                movie.play(movie.prepare(logoURL),
                           cues: [(2.25, { Sfx.play("LOGO2") })]) {
                    guard !finished else { return }
                    Bgm.play(2, loop: false)
                    movie.play(sceneItem) { finish(skipped: false) }
                }
            } else {
                GameLog.log("INTRO start (slideshow fallback, LOGO1/2 + track 2)")
            }
        }
        .onDisappear {
            movie.stop()
            Bgm.stop(); Sfx.stopAll()
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
        }
        .task {
            if useMovie { return }   // mp4 path is driven by FliPlayer callbacks
            for (i, step) in steps.enumerated() {
                if Task.isCancelled { return }
                index = i
                if i == 0 { Sfx.play("LOGO1") }
                if i == 5 { Sfx.play("LOGO2") }   // second half of the logo (~2.25 s in)
                if i == TitleArt.logoFrames.count { Bgm.play(2, loop: false) }   // scene steps only
                try? await Task.sleep(nanoseconds: UInt64(step.1 * 1_000_000_000))
            }
            if !Task.isCancelled { finish(skipped: false) }
        }
    }

    private func finish(skipped: Bool) {
        guard !finished else { return }
        finished = true
        movie.stop()
        GameLog.log("INTRO done skipped=\(skipped)")
        onDone()
    }
}
