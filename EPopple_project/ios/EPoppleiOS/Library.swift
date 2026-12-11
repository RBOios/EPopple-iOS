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

    /// true = use the upscaled copies under Resources/HD (falls back to the original if missing).
    /// The HD layer mixes 2x and 4x assets (v4.189), so the scale divisor is derived per asset
    /// (see hdDivisor) instead of assuming everything is 2x.
    static var hd: Bool = UserDefaults.standard.bool(forKey: "hd") {
        didSet { UserDefaults.standard.set(hd, forKey: "hd") }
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
        if let t = cache[relPath] { return t }
        if missing.contains(relPath) { return nil }
        guard let d = data(relPath), let img = UIImage(data: d) else {
            missing.insert(relPath)
            if logMiss { GameLog.log("RES texture missing \(relPath)", key: "tex:\(relPath)") }
            return nil
        }
        let t = SKTexture(image: img)
        t.filteringMode = .nearest
        cache[relPath] = t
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
        if let c = divisorCache[relPath] { return c }
        var div: CGFloat = 2
        if let sdWidth = pngPixelWidth(relPath), sdWidth > 0 {
            div = max(1, (hdWidth / sdWidth).rounded())
        }
        divisorCache[relPath] = div
        return div
    }

    /// Texture plus its logical (original-pixel) size: the HD copy's pixel size over its scale divisor.
    static func textureWithSize(_ relPath: String) -> (SKTexture, CGSize)? {
        if hd, let t = texture("HD/" + relPath, logMiss: false) {
            let div = hdDivisor(relPath, hdWidth: t.size().width)
            return (t, CGSize(width: t.size().width / div, height: t.size().height / div))
        }
        if hd, hdMissLogged.insert(relPath).inserted { GameLog.log("RES HD missing \(relPath) -> SD fallback", key: "hd:\(relPath)") }   // v4.201: once per asset (was a log call, string build + key check, on every lookup of an HD-less asset)
        guard let t = texture(relPath) else { return nil }
        return (t, t.size())
    }

    static func partTexture(set: String, index: Int) -> (SKTexture, CGSize)? {
        let rel = "Sprites/\(set)/\(set)_" + String(format: "%04d", index) + ".png"
        // Player sets: part 174 (glove) carries a rectangular 50%-black halo that shows as a broken
        // box on bright backgrounds (Boss 4). Strip those halo pixels (and solidify translucent coloured rims) once and cache the result.
        if set.hasPrefix("CPULV") || set.hasPrefix("FANLV") {
            let key = "clean2:" + rel + (hd ? ":hd" : "")
            if let c = cleanCache[key] { return c }
            var tint: (h: CGFloat, s: CGFloat, v: CGFloat)? = nil
            if set.hasPrefix("CPULV"), let hp = handParts(set), index == hp.ball,
               let g = textureWithSize("Sprites/\(set)/\(set)_" + String(format: "%04d", hp.glove) + ".png"),
               let gp = pixels(stripHalo(g.0.cgImage()) ?? g.0.cgImage()) {
                tint = meanHSV(gp, minValue: 40)
            }
            if let r = textureWithSize(rel), let out = stripHalo(r.0.cgImage(), tint: tint) {
                let t = SKTexture(cgImage: out); t.filteringMode = .nearest
                cleanCache[key] = (t, r.1)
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
        if let cached = frameImageCache[key] { return cached }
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
        frameImageCache[key] = image
        return image
    }

    /// Idle frame 62 of a CPU set: parts[0] is the right (glove) hand, parts[3] the left hand. The art ships them in different colours
    /// (Lv1: teal left / red right), which reads as a mismatched pair, so the left hand gets recoloured to the glove's hue.
    private static var handPartsCache: [String: (glove: Int, ball: Int)?] = [:]   // v4.201
    private static func handParts(_ set: String) -> (glove: Int, ball: Int)? {
        // v4.201: cached (including nil). partTexture evaluates handParts before
        // the index check, so this used to JSON-parse the whole frame-set file
        // (thousands of frames) once per distinct player part on first use.
        if let c = handPartsCache[set] { return c }
        var result: (glove: Int, ball: Int)? = nil
        if let d = data("Data/\(set).json"),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let fr = o["frames"] as? [[String: Any]], fr.count > 62,
           let p = fr[62]["p"] as? [Int], p.count >= 12 {
            result = (p[0], p[9])
        }
        handPartsCache[set] = result
        return result
    }

    private static func pixels(_ cg: CGImage) -> [UInt8]? {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private static func rgb2hsv(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> (h: CGFloat, s: CGFloat, v: CGFloat) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h: CGFloat = 0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
            h /= 6; if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    private static func hsv2rgb(_ h: CGFloat, _ s: CGFloat, _ v: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let i = Int(h * 6) % 6, f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i { case 0: return (v, t, p); case 1: return (q, v, p); case 2: return (p, v, t)
        case 3: return (p, q, v); case 4: return (t, p, v); default: return (v, p, q) }
    }

    /// Mean hue/sat/value of the opaque, non-outline pixels.
    private static func meanHSV(_ buf: [UInt8], minValue: Int) -> (h: CGFloat, s: CGFloat, v: CGFloat)? {
        var r = 0, g = 0, b = 0, n = 0
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] == 255 && Int(max(buf[i], buf[i + 1], buf[i + 2])) >= minValue {
            r += Int(buf[i]); g += Int(buf[i + 1]); b += Int(buf[i + 2]); n += 1
        }
        guard n > 0 else { return nil }
        return rgb2hsv(CGFloat(r) / CGFloat(n) / 255, CGFloat(g) / CGFloat(n) / 255, CGFloat(b) / CGFloat(n) / 255)
    }

    private static func stripHalo(_ cg: CGImage, tint: (h: CGFloat, s: CGFloat, v: CGFloat)? = nil) -> CGImage? {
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
        if let t = tint, let own = meanHSV(buf, minValue: 40) {
            // keep the sprite's own light/dark ramp, move it onto the glove's hue and saturation
            let k = own.v > 0 ? t.v / own.v : 1
            for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] == 255 {
                let v0 = rgb2hsv(CGFloat(buf[i]) / 255, CGFloat(buf[i + 1]) / 255, CGFloat(buf[i + 2]) / 255)
                if Int(max(buf[i], buf[i + 1], buf[i + 2])) < 40 { continue }   // keep the dark outline
                let c = hsv2rgb(t.h, t.s, min(1, v0.v * k))
                buf[i] = UInt8(c.0 * 255); buf[i + 1] = UInt8(c.1 * 255); buf[i + 2] = UInt8(c.2 * 255)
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
