import UIKit
import SpriteKit

// MARK: - JSON models (same files as the Unity skeleton)

struct FrameJSON: Codable { var p: [Int]; var e: [Int]? }
struct FrameSetJSON: Codable { var set: String; var spriteCount: Int; var frames: [FrameJSON] }
struct SetList: Codable { var sets: [String] }
struct StageList: Codable { var stages: [String] }
struct EffectFrame: Codable { var file: String; var time: Double }
struct EffectClip: Codable, Identifiable { var name: String; var fps: Double; var frames: [EffectFrame]; var id: String { name } }
struct EffectList: Codable { var clips: [EffectClip] }

/// A named frame range (walk, attack, ...) the user marks in the Frames tab.
struct AnimRange: Codable, Identifiable, Equatable {
    var name: String
    var start: Int
    var end: Int
    var fps: Double
    var loop: Bool
    var id: String { name }
}
struct AnimTable: Codable { var set: String; var ranges: [AnimRange] }

// MARK: - Library

enum Library {
    /// The data folder must NOT be called "Resources" inside the .app: CFBundle treats a root-level "Resources" directory as a
    /// macOS-style (version 1) bundle layout and then cannot find Info.plist ("Failed to get bundle ID" at install, crash at launch).
    /// CI renames ios/Resources -> ios/GameData before building (see build-ios.yml).
    static let root: URL = {
        let base = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        let g = base.appendingPathComponent("GameData", isDirectory: true)
        return FileManager.default.fileExists(atPath: g.path) ? g : base.appendingPathComponent("Resources", isDirectory: true)
    }()

    /// Archives (tools/make_pack.py): gameN.pack = everything except HD, hdN.pack = HD/. Loose files are the fallback.
    final class Pack {
        private let blob: Data
        private(set) var index: [String: (off: Int, len: Int)] = [:]
        init?(url: URL) {
            guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count >= 8,
                  d.prefix(4) == Data("EPPK".utf8) else { return nil }
            blob = d
            func u32(_ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 | Int(d[d.startIndex + o + 2]) << 16 | Int(d[d.startIndex + o + 3]) << 24 }
            let n = u32(4); var p = 8
            for _ in 0..<n {
                guard p + 2 <= d.count else { return nil }
                let l = Int(d[d.startIndex + p]) | Int(d[d.startIndex + p + 1]) << 8; p += 2
                guard p + l + 8 <= d.count, let name = String(data: d.subdata(in: (d.startIndex + p)..<(d.startIndex + p + l)), encoding: .utf8) else { return nil }
                p += l
                index[name] = (u32(p), u32(p + 4)); p += 8
            }
        }
        func data(_ rel: String) -> Data? {
            guard let e = index[rel], e.off + e.len <= blob.count else { return nil }
            return blob.subdata(in: (blob.startIndex + e.off)..<(blob.startIndex + e.off + e.len))
        }
    }
    /// Every *.pack in the data folder (game1.pack, game2.pack, ..., hd1.pack, ...); split so each file stays under GitHub's 25 MB web-upload limit.
    private static let packs: [Pack] = {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasSuffix(".pack") }.sorted()
        return names.compactMap { Pack(url: root.appendingPathComponent($0)) }
    }()

    /// Bytes of a resource by path relative to the data folder (pack first, then loose file).
    static func data(_ relPath: String) -> Data? {
        for p in packs { if let d = p.data(relPath) { return d } }
        return try? Data(contentsOf: root.appendingPathComponent(relPath))
    }
    static func exists(_ relPath: String) -> Bool {
        if packs.contains(where: { $0.index[relPath] != nil }) { return true }
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(relPath).path)
    }

    /// One-line startup inventory for the diagnostic log (v4.128): which packs loaded and how many entries,
    /// how many sprite sets / stages the JSON tables list, and whether HD is on.
    static func logInventory() {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasSuffix(".pack") }.sorted()
        let total = packs.reduce(0) { $0 + $1.index.count }
        var note = ""
        if names.count != packs.count { note = " WARN dir=\(names.count) loaded=\(packs.count)" }
        GameLog.log("RES packs=\(names.joined(separator: ",")) total=\(total) sets=\(setNames().count) stages=\(stageNames().count) hd=\(hd)\(note)")
    }

    static func load<T: Decodable>(_ type: T.Type, _ relPath: String) -> T? {
        guard let data = data(relPath) else { GameLog.log("RES json missing \(relPath)", key: "json:\(relPath)"); return nil }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { GameLog.log("RES json decode fail \(relPath): \(error.localizedDescription)", key: "jsondec:\(relPath)"); return nil }
    }

    static func setNames() -> [String] { load(SetList.self, "Data/_sets.json")?.sets ?? [] }
    static func stageNames() -> [String] { load(StageList.self, "Data/_stages.json")?.stages ?? [] }
    private static let spawnTable: [String: [SpawnJSON]] = load([String: [SpawnJSON]].self, "Data/_spawns.json") ?? [:]
    private static let triggerTable: [String: [TriggerJSON]] = load([String: [TriggerJSON]].self, "Data/_triggers.json") ?? [:]
    private static let attackActiveTable: [String: [Int]] = load([String: [Int]].self, "Data/_attack_active.json") ?? [:]

    private static let trashTable: [String: [[Int]]] = load([String: [[Int]]].self, "Data/_trash.json") ?? [:]
    /// Trash1 ctor args per spawn, in spawn order: [variant 0-3, flip 0/1]
    static func trash(_ stage: String) -> [[Int]] { trashTable[stage] ?? [] }
    private static let elevatorTable: [String: [ElevatorJSON]] = load([String: [ElevatorJSON]].self, "Data/_elevators.json") ?? [:]
    /// Elevator ctor args (0x59EC0): block x,y, height range lo..hi (exe +0x22/+0x26), frame, period.
    /// v4.127: `base` = spawn z + hi (from docs/analysis/spawns.json); the sprite's top is drawn at DOS (x, base-h).
    static func elevators(_ stage: String) -> [ElevatorJSON] { elevatorTable[stage] ?? [] }
    private static let sunkTable: [String: [SunkJSON]] = load([String: [SunkJSON]].self, "Data/_sunk.json") ?? [:]
    /// SunkBlock ctor args (0xC5A20): x,y, lo..hi height range, initial height.
    /// v4.127: `frame` = PSP sprite index in the stage BACK set (MAP004=13, MAP007=109, from spawns.json args[2]);
    /// `base` = spawn z + hi (event blocks: y+302, empirical — see NEXT_ANALYSIS §1).
    static func sunk(_ stage: String) -> [SunkJSON] { sunkTable[stage] ?? [] }
    static func spawns(_ stage: String) -> [SpawnJSON] { spawnTable[stage] ?? [] }
    static func triggers(_ stage: String) -> [TriggerJSON] { triggerTable[stage] ?? [] }
    /// Frames in which the player attack scan is active (Atr == 3). Keys "CPU"/"FAN". Verified on LV1 sets only.
    private static let attackActiveCPU: Set<Int> = Set(attackActiveTable["CPU"] ?? [])
    private static let attackActiveFAN: Set<Int> = Set(attackActiveTable["FAN"] ?? [])
    static func attackActive(_ set: String) -> Set<Int> {
        // v4.201: cached sets (was rebuilt from the table on every call)
        if set.hasPrefix("CPU") { return attackActiveCPU }
        if set.hasPrefix("FAN") { return attackActiveFAN }
        return []
    }
    static func effects() -> [EffectClip] { load(EffectList.self, "Data/_effects.json")?.clips ?? [] }
    private static var frameSetCache: [String: FrameSetJSON] = [:]
    /// v4.244: stage-entry warm-up decodes/composes on background queues
    /// (the v4.243 synchronous warm-up blocked the main thread and
    /// stretched NOW LOADING past its 0.9 s). All Library caches are
    /// therefore guarded by this lock; only the dictionary/set access
    /// is locked, decode/composition happens outside it so parallel
    /// warm-up jobs actually run in parallel. Duplicate concurrent
    /// loads of the same key are benign (last store wins, same bytes).
    private static let cacheLock = NSLock()
    private static func withCacheLock<T>(_ body: () -> T) -> T {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return body()
    }
    /// Parsed frame sets are large (thousands of frames); cache them so spawning an actor does not re-parse the JSON.
    static func frameSet(_ name: String) -> FrameSetJSON? {
        if let c = withCacheLock({ frameSetCache[name] }) { return c }
        guard let f = load(FrameSetJSON.self, "Data/\(name).json") else { return nil }
        withCacheLock { frameSetCache[name] = f }
        return f
    }

    static func sfxNames() -> [String] {
        let dir = root.appendingPathComponent("Audio")
        var files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for p in packs { files += p.index.keys.filter { $0.hasPrefix("Audio/") }.map { String($0.dropFirst(6)) } }
        return Array(Set(files.filter { $0.hasSuffix(".flac") })).sorted()
    }

    /// true = use the upscaled copies under Resources/HD (falls back to the original if missing).
    /// The HD layer mixes 2x and 4x assets (v4.189), so the scale divisor is derived per asset
    /// (see hdDivisor) instead of assuming everything is 2x.
    /// v4.244: lock-guarded so background warm-up can read it while the
    /// title OPTION toggle writes it on the main thread.
    private static let hdLock = NSLock()
    private static var hdValue: Bool = UserDefaults.standard.bool(forKey: "hd")
    static var hd: Bool {
        get { hdLock.lock(); defer { hdLock.unlock() }; return hdValue }
        set {
            hdLock.lock(); hdValue = newValue; hdLock.unlock()
            UserDefaults.standard.set(newValue, forKey: "hd")
        }
    }

    private static var cache: [String: SKTexture] = [:]
    /// v4.201: paths known to be absent. Bundle contents never change at runtime,
    /// so a miss is permanent; without this, every retry re-scanned all pack
    /// indexes and attempted a loose-file read (e.g. a missing HD copy or a
    /// frame part with no PNG, retried on every ActorNode.show).
    private static var missing: Set<String> = []

    /// Pixel-art texture (nearest filtering). `relPath` is relative to Resources/, with extension.
    static func texture(_ relPath: String) -> SKTexture? { texture(relPath, logMiss: true) }
    private static func texture(_ relPath: String, logMiss: Bool) -> SKTexture? {
        if let t = withCacheLock({ cache[relPath] }) { return t }
        if withCacheLock({ missing.contains(relPath) }) { return nil }
        guard let d = data(relPath), let img = UIImage(data: d) else {
            withCacheLock { _ = missing.insert(relPath) }
            if logMiss { GameLog.log("RES texture missing \(relPath)", key: "tex:\(relPath)") }
            return nil
        }
        let t = SKTexture(image: img)
        t.filteringMode = .nearest
        withCacheLock { cache[relPath] = t }
        return t
    }

    private static var divisorCache: [String: CGFloat] = [:]
    private static var hdMissLogged: Set<String> = []   // v4.201

    /// Pixel width of a PNG resource from its IHDR header, without decoding the image.
    private static func pngPixelWidth(_ relPath: String) -> CGFloat? {
        guard let d = data(relPath), d.count >= 24,
              d.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { return nil }
        let w = (Int(d[d.startIndex + 16]) << 24) | (Int(d[d.startIndex + 17]) << 16)
            | (Int(d[d.startIndex + 18]) << 8) | Int(d[d.startIndex + 19])
        return w > 0 ? CGFloat(w) : nil
    }

    /// HD scale divisor for an asset: round(hdPixelWidth / sdPixelWidth), so 2x assets divide
    /// by 2 and 4x assets by 4. Defaults to 2 when the SD counterpart is missing or unreadable.
    private static func hdDivisor(_ relPath: String, hdWidth: CGFloat) -> CGFloat {
        if let c = withCacheLock({ divisorCache[relPath] }) { return c }
        var div: CGFloat = 2
        if let sdWidth = pngPixelWidth(relPath), sdWidth > 0 {
            div = max(1, (hdWidth / sdWidth).rounded())
        }
        withCacheLock { divisorCache[relPath] = div }
        return div
    }

    /// Texture plus its logical (original-pixel) size: the HD copy's pixel size over its scale divisor.
    static func textureWithSize(_ relPath: String) -> (SKTexture, CGSize)? {
        if hd, let t = texture("HD/" + relPath, logMiss: false) {
            let div = hdDivisor(relPath, hdWidth: t.size().width)
            return (t, CGSize(width: t.size().width / div, height: t.size().height / div))
        }
        // v4.243: HD-miss is negative-cached (missing set above + this set)
        // and no longer logged per asset: a stage entry produced a burst of
        // synchronous launch.log file writes (open/stat/write per asset)
        // during READY, contributing to the stage-start stutter. The SD
        // fallback itself is unchanged.
        if hd { withCacheLock { _ = hdMissLogged.insert(relPath) } }
        guard let t = texture(relPath) else { return nil }
        return (t, t.size())
    }

    static func partTexture(set: String, index: Int) -> (SKTexture, CGSize)? {
        let rel = "Sprites/\(set)/\(set)_" + String(format: "%04d", index) + ".png"
        // Player sets: part 174 (glove) carries a rectangular 50%-black halo that shows as a broken
        // box on bright backgrounds (Boss 4). Strip those halo pixels (and solidify translucent coloured rims) once and cache the result.
        if set.hasPrefix("CPULV") || set.hasPrefix("FANLV") {
            let key = "clean2:" + rel + (hd ? ":hd" : "")
            if let c = withCacheLock({ cleanCache[key] }) { return c }
            // v4.235: the teal Lv1 glove parts in the packs were recoloured to the DOS
            // glove colours (CPU red / FAN blue) in the assets themselves, so the old
            // one-part runtime tint workaround is gone; only halo stripping remains.
            if let r = textureWithSize(rel), let out = stripHalo(r.0.cgImage()) {
                let t = SKTexture(cgImage: out); t.filteringMode = .nearest
                withCacheLock { cleanCache[key] = (t, r.1) }
                return (t, r.1)
            }
        }
        return textureWithSize(rel)
    }

    private static var cleanCache: [String: (SKTexture, CGSize)] = [:]

    private static var frameImageCache: [String: UIImage] = [:]

    /// v4.207: one composed actor frame as a UIImage for SwiftUI controls.
    /// Uses the same part textures (and therefore the same SD/HD choice and
    /// player-part halo cleanup) as ActorNode, preserving frame part order
    /// and top-left part coordinates. Results are cached per set/frame/HD
    /// mode because SwiftUI may rebuild the button label repeatedly.
    static func frameImage(set: String, frame: Int) -> UIImage? {
        let key = "\(set):\(frame):\(hd ? "hd" : "sd")"
        if let cached = withCacheLock({ frameImageCache[key] }) { return cached }
        guard let frameSet = frameSet(set), frame >= 0, frame < frameSet.frames.count else { return nil }

        let values = frameSet.frames[frame].p
        var parts: [(image: UIImage, origin: CGPoint, logicalSize: CGSize)] = []
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        var renderScale: CGFloat = 1

        for offset in stride(from: 0, to: values.count - 2, by: 3) {
            let index = values[offset]
            let origin = CGPoint(x: CGFloat(values[offset + 1]), y: CGFloat(values[offset + 2]))
            guard let (texture, logicalSize) = partTexture(set: set, index: index),
                  logicalSize.width > 0, logicalSize.height > 0 else { continue }
            let cgImage = texture.cgImage()
            let scale = max(1, CGFloat(cgImage.width) / logicalSize.width,
                               CGFloat(cgImage.height) / logicalSize.height)
            parts.append((UIImage(cgImage: cgImage), origin, logicalSize))
            minX = min(minX, origin.x)
            minY = min(minY, origin.y)
            maxX = max(maxX, origin.x + logicalSize.width)
            maxY = max(maxY, origin.y + logicalSize.height)
            renderScale = max(renderScale, scale)
        }
        // v4.244: composed frames are only ever shown small (HUD icon
        // ~20 scene units, control buttons ~58 pt), so cap the render
        // scale at 2x: HD 4x composition cost quarters with no visible
        // loss at those sizes, and warm-up of the 23-32 frame HUD run
        // cycle gets proportionally cheaper.
        renderScale = min(renderScale, 2)
        guard !parts.isEmpty, maxX > minX, maxY > minY else { return nil }

        let logicalBounds = CGSize(width: maxX - minX, height: maxY - minY)
        let pixelBounds = CGSize(width: logicalBounds.width * renderScale,
                                 height: logicalBounds.height * renderScale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: pixelBounds, format: format).image { context in
            context.cgContext.interpolationQuality = .none
            for part in parts {
                let rect = CGRect(x: (part.origin.x - minX) * renderScale,
                                  y: (part.origin.y - minY) * renderScale,
                                  width: part.logicalSize.width * renderScale,
                                  height: part.logicalSize.height * renderScale)
                part.image.draw(in: rect)
            }
        }
        withCacheLock { frameImageCache[key] = image }
        return image
    }

    private static var frameTextureCache: [String: (SKTexture, CGSize)] = [:]

    /// v4.243: composed frame as a cached SKTexture. The HUD run icon
    /// used to wrap the cached frameImage in a fresh SKTexture every
    /// 2 ticks (a GPU upload per animation frame, forever), and the
    /// first run cycle composed 23-32 frames during READY. Cache the
    /// texture itself so the cycle is a dictionary hit after warm-up.
    static func frameTexture(set: String, frame: Int) -> (SKTexture, CGSize)? {
        let key = "\(set):\(frame):\(hd ? "hd" : "sd")"
        if let c = withCacheLock({ frameTextureCache[key] }) { return c }
        guard let img = frameImage(set: set, frame: frame) else { return nil }
        let t = SKTexture(image: img)
        t.filteringMode = .nearest
        let out = (t, img.size)
        withCacheLock { frameTextureCache[key] = out }
        return out
    }

    /// v4.243: GPU-upload textures ahead of first use (stage entry,
    /// under the NOW LOADING screen) so the first rendered frames do
    /// not pay decode/upload per texture during READY.
    static func preloadTextures(_ textures: [SKTexture]) {
        preloadTextures(textures) { }
    }
    /// v4.244: async GPU upload with completion (SpriteKit does the
    /// decode/upload off the main thread); warm-up logs its duration
    /// from the completion instead of blocking NOW LOADING.
    static func preloadTextures(_ textures: [SKTexture], completion: @escaping () -> Void) {
        guard !textures.isEmpty else { completion(); return }
        SKTexture.preload(textures, withCompletionHandler: completion)
    }

    /// Idle frame 62 of a CPU set: parts[0] is the right (glove) hand, parts[3] the left hand. The art ships them in different colours
    private static func stripHalo(_ cg: CGImage) -> CGImage? {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var changed = false
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Int(buf[i + 3])
            guard a > 0 && a < 255 else { continue }
            if buf[i] < 8 && buf[i + 1] < 8 && buf[i + 2] < 8 {
                buf[i] = 0; buf[i + 1] = 0; buf[i + 2] = 0; buf[i + 3] = 0   // translucent black halo/shadow: drop
            } else {
                // translucent coloured edge (the red glove's anti-aliased rim): make it solid so it does not look dotted/pink
                for k in 0..<3 { buf[i + k] = UInt8(min(255, Int(buf[i + k]) * 255 / a)) }
                buf[i + 3] = 255
            }
            changed = true
        }
        return changed ? ctx.makeImage() : cg
    }

    /// Full stage image, honoring the HD switch. Returns (image, scale divisor).
    static func stageImage(_ name: String) -> (UIImage, CGFloat)? {
        if hd, let d = data("HD/Stages/\(name).png"), let i = UIImage(data: d) {
            let hdWidth = CGFloat(i.cgImage?.width ?? Int(i.size.width * i.scale))
            return (i, hdDivisor("Stages/\(name).png", hdWidth: hdWidth))
        }
        if hd { GameLog.log("RES HD missing Stages/\(name).png -> SD fallback", key: "hd:Stages/\(name).png") }
        if let d = data("Stages/\(name).png"), let i = UIImage(data: d) { return (i, 1) }
        GameLog.log("RES stage image missing \(name)", key: "stageimg:\(name)")
        return nil
    }

    /// File URL for audio playback (extracted from the pack into the caches folder when needed).
    static func audioURL(_ file: String) -> URL? {
        let loose = root.appendingPathComponent("Audio/\(file)")
        if FileManager.default.fileExists(atPath: loose.path) { return loose }
        guard let d = data("Audio/\(file)") else { GameLog.log("RES audio missing \(file)", key: "audio:\(file)"); return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: tmp.path) { try? d.write(to: tmp) }
        return tmp
    }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
}

struct SpawnJSON: Codable { let cls: String; let x: Int; let y: Int; let delay: Int?; let ev: Bool?; let n: Int?; let sp: [Int]? }

struct ElevatorJSON: Codable { let x: Int; let y: Int; let lo: Int; let hi: Int; let frame: Int; let period: Int; let base: Int? }

struct SunkJSON: Codable { let x: Int; let y: Int; let lo: Int; let hi: Int; let cur: Int; let frame: Int?; let base: Int? }

struct GateJSON: Codable { let x: Int; let y: Int; let codes: [Int]; let start: Int; let face: Int }

struct EventGroupJSON: Codable {
    struct Spawn: Codable { let cls: String; let x: Int; let y: Int; let delay: Int; let sp: [Int]? }
    let ev: String
    // "conds" (camera-origin comparisons) exist in the JSON but their direction is unreliable; not decoded.
    let spawns: [Spawn]
}

struct TriggerJSON: Codable { let cls: String; let x0: Int; let x1: Int; let y0: Int; let y1: Int }
