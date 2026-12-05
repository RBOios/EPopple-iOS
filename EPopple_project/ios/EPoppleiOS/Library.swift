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

    static func load<T: Decodable>(_ type: T.Type, _ relPath: String) -> T? {
        guard let data = data(relPath) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func setNames() -> [String] { load(SetList.self, "Data/_sets.json")?.sets ?? [] }
    static func stageNames() -> [String] { load(StageList.self, "Data/_stages.json")?.stages ?? [] }
    private static let spawnTable: [String: [SpawnJSON]] = load([String: [SpawnJSON]].self, "Data/_spawns.json") ?? [:]
    private static let triggerTable: [String: [TriggerJSON]] = load([String: [TriggerJSON]].self, "Data/_triggers.json") ?? [:]
    private static let attackActiveTable: [String: [Int]] = load([String: [Int]].self, "Data/_attack_active.json") ?? [:]

    static func spawns(_ stage: String) -> [SpawnJSON] { spawnTable[stage] ?? [] }
    static func triggers(_ stage: String) -> [TriggerJSON] { triggerTable[stage] ?? [] }
    /// Frames in which the player attack scan is active (Atr == 3). Keys "CPU"/"FAN". Verified on LV1 sets only.
    static func attackActive(_ set: String) -> Set<Int> {
        if set.hasPrefix("CPU") { return Set(attackActiveTable["CPU"] ?? []) }
        if set.hasPrefix("FAN") { return Set(attackActiveTable["FAN"] ?? []) }
        return []
    }
    static func effects() -> [EffectClip] { load(EffectList.self, "Data/_effects.json")?.clips ?? [] }
    private static var frameSetCache: [String: FrameSetJSON] = [:]
    /// Parsed frame sets are large (thousands of frames); cache them so spawning an actor does not re-parse the JSON.
    static func frameSet(_ name: String) -> FrameSetJSON? {
        if let c = frameSetCache[name] { return c }
        guard let f = load(FrameSetJSON.self, "Data/\(name).json") else { return nil }
        frameSetCache[name] = f
        return f
    }

    static func sfxNames() -> [String] {
        let dir = root.appendingPathComponent("Audio")
        var files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for p in packs { files += p.index.keys.filter { $0.hasPrefix("Audio/") }.map { String($0.dropFirst(6)) } }
        return Array(Set(files.filter { $0.hasSuffix(".flac") })).sorted()
    }

    /// true = use the 2x Scale2x-upscaled copies under Resources/HD (falls back to the original if missing).
    static var hd: Bool = UserDefaults.standard.bool(forKey: "hd") {
        didSet { UserDefaults.standard.set(hd, forKey: "hd") }
    }

    private static var cache: [String: SKTexture] = [:]

    /// Pixel-art texture (nearest filtering). `relPath` is relative to Resources/, with extension.
    static func texture(_ relPath: String) -> SKTexture? {
        if let t = cache[relPath] { return t }
        guard let d = data(relPath), let img = UIImage(data: d) else { return nil }
        let t = SKTexture(image: img)
        t.filteringMode = .nearest
        cache[relPath] = t
        return t
    }

    /// Texture plus its logical (original-pixel) size. The HD copy is 2x, so its logical size is half.
    static func textureWithSize(_ relPath: String) -> (SKTexture, CGSize)? {
        if hd, let t = texture("HD/" + relPath) {
            return (t, CGSize(width: t.size().width / 2, height: t.size().height / 2))
        }
        guard let t = texture(relPath) else { return nil }
        return (t, t.size())
    }

    static func partTexture(set: String, index: Int) -> (SKTexture, CGSize)? {
        let rel = "Sprites/\(set)/\(set)_" + String(format: "%04d", index) + ".png"
        // Player sets: part 174 (glove) carries a rectangular 50%-black halo that shows as a broken
        // box on bright backgrounds (Boss 4). Strip those halo pixels (and solidify translucent coloured rims) once and cache the result.
        if set.hasPrefix("CPULV") || set.hasPrefix("FANLV") {
            let key = "clean:" + rel + (hd ? ":hd" : "")
            if let c = cleanCache[key] { return c }
            if let r = textureWithSize(rel), let out = stripHalo(r.0.cgImage()) {
                let t = SKTexture(cgImage: out); t.filteringMode = .nearest
                cleanCache[key] = (t, r.1)
                return (t, r.1)
            }
        }
        return textureWithSize(rel)
    }

    private static var cleanCache: [String: (SKTexture, CGSize)] = [:]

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
        if hd, let d = data("HD/Stages/\(name).png"), let i = UIImage(data: d) { return (i, 2) }
        if let d = data("Stages/\(name).png"), let i = UIImage(data: d) { return (i, 1) }
        return nil
    }

    /// File URL for audio playback (extracted from the pack into the caches folder when needed).
    static func audioURL(_ file: String) -> URL? {
        let loose = root.appendingPathComponent("Audio/\(file)")
        if FileManager.default.fileExists(atPath: loose.path) { return loose }
        guard let d = data("Audio/\(file)") else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: tmp.path) { try? d.write(to: tmp) }
        return tmp
    }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
}

struct SpawnJSON: Codable { let cls: String; let x: Int; let y: Int; let delay: Int?; let ev: Bool?; let n: Int?; let sp: [Int]? }

struct GateJSON: Codable { let x: Int; let y: Int; let codes: [Int]; let start: Int; let face: Int }

struct EventGroupJSON: Codable {
    struct Spawn: Codable { let cls: String; let x: Int; let y: Int; let delay: Int }
    let ev: String
    // "conds" (camera-origin comparisons) exist in the JSON but their direction is unreliable; not decoded.
    let spawns: [Spawn]
}

struct TriggerJSON: Codable { let cls: String; let x0: Int; let x1: Int; let y0: Int; let y1: Int }
