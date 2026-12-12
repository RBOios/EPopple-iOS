import SwiftUI

/// Appends a line to Documents/launch.log (visible in the Files app because UIFileSharingEnabled is on).
/// If the app dies at launch, the last line tells which step was reached.
enum Breadcrumb {
    static func log(_ s: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("launch.log")
        let line = "\(Date()) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Diagnostic game log (v4.128): same file as the breadcrumbs (Documents/launch.log, visible in the Files app),
/// so the user only ever has to send one file. Event-level lines only, never per tick/frame; repeated events
/// are capped at one line per key per second, so logging costs nothing in frame time.
/// Rotation: over 1 MB the oldest part is dropped, keeping roughly the last 500 KB.
enum GameLog {
    static let maxBytes = 1_048_576
    static let keepBytes = 512_000
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
    private static var lastByKey: [String: Date] = [:]
    /// v4.244: background warm-up can log (RES misses) off the main
    /// thread; serialize file access + the throttle table.
    private static let lock = NSLock()
    // v4.201: resolved once (the Documents directory never moves); was a
    // FileManager lookup on every log line.
    private static let url: URL? =
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("launch.log")
    /// - Parameter key: when given, at most one line per second is written for that key.
    static func log(_ msg: String, key: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let key = key {
            let now = Date()
            if let last = lastByKey[key], now.timeIntervalSince(last) < 1.0 { return }
            lastByKey[key] = now
        }
        guard let url = url else { return }
        let line = "\(fmt.string(from: Date())) \(msg)\n"
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
            rotate(url: url, size: size)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
    private static func rotate(url: URL, size: Int) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        h.seek(toFileOffset: UInt64(max(0, size - keepBytes)))
        var tail = h.readDataToEndOfFile()
        try? h.close()
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail[(nl + 1)...] }
        var head = Data("...[log rotated, kept last ~500KB]\n".utf8)
        head.append(tail)
        try? head.write(to: url, options: .atomic)
    }
}

@main
struct EPoppleApp: App {
    /// v4.131: DOS order is logo -> intro -> title -> game -> ending -> exit.
    /// The title is the first screen; Start opens the game; the ending returns
    /// to the title (DOS exits the program instead, which iOS cannot reproduce).
    /// v4.203/v4.204: no tab bar or dev settings in the finished build —
    /// the game is full-screen with overlay controls only.
    @State private var showTitle = true
    @State private var showIntro = true
    @State private var showEnding = false
    @State private var startRequest = ArenaStartRequest()
    /// v4.132/v4.133: the saved runs for the title's CONTINUE buttons; reloaded
    /// whenever the title reappears (after the ending, after a game over, after a run).
    @State private var saves: [SaveData] = []
    init() {
        Breadcrumb.log("launch; resources=\(Library.root.path) exists=\(FileManager.default.fileExists(atPath: Library.root.path))")
        GameLog.log("LAUNCH v4.248")
        _ = GamepadManager.shared   // v4.217: register connect/disconnect + scan already-connected pads at launch
        Library.logInventory()
        saves = SaveStore.loadAll()   // v4.133: also migrates a v4.132 EPoppleSave.json into slot 1
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if showTitle {
                    if showIntro {
                        IntroView(onDone: { showIntro = false; GameLog.log("INTRO done -> TITLE") })
                    } else {
                        TitleView(
                            onStart: { ch in
                                startRequest = ArenaStartRequest(character: ch, stage: "MAP000", token: startRequest.token + 1)
                                showTitle = false
                            },
                            saves: saves,
                            onContinue: { s in
                                startRequest = ArenaStartRequest(character: s.character, stage: s.stage, token: startRequest.token + 1, save: s)
                                showTitle = false
                                GameLog.log("TITLE continue slot=\(s.slot) char=\(s.character) stage=\(s.stage)")
                            },
                            onReplayIntro: { showIntro = true }
                        )
                    }
                } else {
                    ArenaView(startRequest: $startRequest, onEnding: {
                        GameLog.log("ENDING trigger from Arena (MAPOCK clear)")
                        showEnding = true
                    }, onGameOver: {
                        GameLog.log("GAMEOVER -> TITLE")
                        saves = SaveStore.loadAll()
                        showTitle = true; showIntro = false
                    })
                }
            }
            .statusBarHidden(true)
            .fullScreenCover(isPresented: $showEnding) {
                EndingView(onDone: { showEnding = false; showTitle = true; showIntro = false; GameLog.log("ENDING done -> TITLE") })
            }
            .onChange(of: showTitle) { if $0 { saves = SaveStore.loadAll() } }   // v4.132/v4.133: refresh CONTINUE whenever the title reappears
        }
    }
}
