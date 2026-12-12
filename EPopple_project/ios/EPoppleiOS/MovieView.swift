import SwiftUI
import AVFoundation

/// v4.267: full-motion playback of the DOS FLI movies, converted to H.264 mp4
/// by tools/export_movie.py (Byte.pop -> Title/intro_logo.mp4, Scene.pop ->
/// Title/intro_scene.mp4, Popple.da6 -> Title/ending.mp4; 640x400 nearest x2,
/// original frame rates, no audio track -- WAV/CD cues stay in the app).
/// Replaces the v4.131 PNG slideshow, which stepped at 0.45 s / 1.0 s per
/// sample frame and looked choppy. The slideshow remains as a fallback in
/// IntroView/EndingView if an mp4 is missing from the bundle.
enum FliMovie {
    /// Loose file under Resources/Title/ (nil if missing -> slideshow fallback).
    static func url(_ name: String) -> URL? {
        let u = Library.root.appendingPathComponent("Title/" + name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
}

/// One AVPlayer reused across segments (logo -> scene), with timed sound cues
/// (LOGO2, ending B1BREAK/FIRE) fired from a periodic time observer and an
/// end-of-item callback per segment.
final class FliPlayer: ObservableObject {
    let player = AVPlayer()
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var cues: [(time: Double, fired: Bool, action: () -> Void)] = []
    private var onEnd: (() -> Void)?

    /// Pre-create (and start loading) an item so the next segment starts
    /// without a stall when the current one ends.
    func prepare(_ url: URL) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        asset.loadValuesAsynchronously(forKeys: ["playable", "duration"]) {}
        let item = AVPlayerItem(asset: asset,
                                automaticallyLoadedAssetKeys: ["playable", "duration"])
        item.preferredForwardBufferDuration = 10
        return item
    }

    func play(_ item: AVPlayerItem, cues: [(Double, () -> Void)] = [],
              onEnd: @escaping () -> Void) {
        clearObservers()
        self.cues = cues.map { (time: $0.0, fired: false, action: $0.1) }
        self.onEnd = onEnd
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in self?.segmentEnded() }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            GameLog.log("MOVIE failed \(String(describing: note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey]))")
            self?.segmentEnded()   // never wedge on a broken file
        }
        if !self.cues.isEmpty {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
                queue: .main
            ) { [weak self] t in
                guard let self else { return }
                let now = CMTimeGetSeconds(t)
                for i in self.cues.indices where !self.cues[i].fired && now >= self.cues[i].time {
                    self.cues[i].fired = true
                    self.cues[i].action()
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func segmentEnded() {
        let end = onEnd
        onEnd = nil
        clearObservers()
        end?()
    }

    func stop() {
        onEnd = nil
        clearObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func clearObservers() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        endObserver = nil
        failObserver = nil
        timeObserver = nil
    }
}

/// AVPlayerLayer host: aspect-fit (320x200 -> letterboxed on black, like the
/// slideshow), no controls.
struct FliMovieView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
