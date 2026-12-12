import Foundation

/// Stage height field decoded from FLOOR*.DAT (port of the engine's getZHeight).
/// Header: W, H cells (u32), 300 (u32); then W*H cells of 7 bytes (8x8 px each).
final class FloorMap {
    let w: Int, h: Int
    let wPx: Int, hPx: Int   // v4.201: w*8 / h*8 hoisted (bounds checks in z/attr/convey run per probe)
    private let d: [UInt8]
    // Diagonal masks BlockType1/2 (8x8 index into the 3 extra u16 entries).
    private static let b1: [UInt8] = (0..<64).map { i in UInt8((i % 8) + (i / 8) < 7 ? 1 : 0) }
    private static let b2: [UInt8] = (0..<64).map { i in UInt8((i % 8) > (i / 8) ? 1 : 0) }

    init?(name: String) {
        guard let data = Library.data("Floor/\(name).DAT"), data.count >= 12 else { return nil }
        let b = [UInt8](data)
        func u32(_ o: Int) -> Int { Int(b[o]) | Int(b[o+1]) << 8 | Int(b[o+2]) << 16 | Int(b[o+3]) << 24 }
        w = u32(0); h = u32(4); wPx = w * 8; hPx = h * 8
        guard w > 0, h > 0, w < 4096, h < 4096, b.count >= 12 + w * h * 7 else { return nil }
        d = Array(b[12...])
    }

    /// Stage-mode gap crossing. The exe lets actors jump / ride across chasms (floor value 1 = pit); the port has no z axis, so a pit cell that has real floor on
    /// both sides within `bridgeGap` px (horizontally or vertically) counts as walkable. 0 = off.
    var bridgeGap = 0
    private var bridgeCache: [Int: Bool] = [:]
    func isReal(_ v: Int) -> Bool { !(v == 0 || v == 1 || v == 999 || v == 1999 || v == 3333 || v == 9999 || v == 0x270f) }
    private func bridgeable(_ x: Int, _ y: Int) -> Bool {
        let key = (y >> 2) * 100_000 + (x >> 2)
        if let c = bridgeCache[key] { return c }
        var r = false
        if x >= 0, x < wPx, y >= 0, y < hPx {
            for (ax, ay) in [(1, 0), (0, 1)] {
                var a = 0, b = 0, s = 4
                while s < bridgeGap {
                    if a == 0, isReal(z(x - ax * s, y - ay * s)) { a = s }
                    if b == 0, isReal(z(x + ax * s, y + ay * s)) { b = s }
                    s += 4
                }
                if a > 0, b > 0, a + b <= bridgeGap { r = true; break }
            }
        }
        bridgeCache[key] = r
        return r
    }

    /// Walkable = a real height value (not empty 0, wall 1, or 999/1999/3333/9999 markers).
    func walkable(_ x: Int, _ y: Int) -> Bool {
        let v = z(x, y)
        if v == 1, bridgeGap > 0 { return bridgeable(x, y) }
        return !(v == 0 || v == 1 || v == 999 || v == 1999 || v == 3333 || v == 9999 || v == 0x270f)
    }

    /// Contiguous pit run (floor value 1) through (x,y) along an axis, capped at
    /// `limit` px (v4.224: distinguishes a jumpable cliff gap from the long
    /// bridgeGap crossings flat mode substitutes for elevator/SunkBlock routes).
    func pitRun(_ x: Int, _ y: Int, dx: Int, dy: Int, limit: Int) -> Int {
        guard z(x, y) == 1 else { return 0 }
        var n = 1
        var s = 1
        while n <= limit, z(x + dx * s, y + dy * s) == 1 { n += 1; s += 1 }
        s = 1
        while n <= limit, z(x - dx * s, y - dy * s) == 1 { n += 1; s += 1 }
        return n
    }

    /// Floor-cell attribute byte (cell offset +6; exe getAttrWarp 0x17240 reads it for the
    /// warp/spark/convey checks, ARENA.md:285). Returns 0 outside the map.
    /// Warp cell = (attr >> 2) == 1; spark = (attr & 2) != 0.
    func attr(_ x: Int, _ y: Int) -> Int {
        guard x >= 0, x < wPx, y >= 0, y < hPx else { return 0 }
        return Int(d[((y >> 3) * w + (x >> 3)) * 7 + 6])
    }

    /// v4.265: exe getAttrSpark (file 0x3D760) — electric floor cells.
    /// Flat cell: attr (+6) bit 1 (value 2). Diagonal cell: the sub-entry
    /// selected by the B1/B2 mask tests bit 0 (value 1) when mask == 1 and
    /// bit 1 when mask == 0, exactly as the exe does.
    func spark(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, x < wPx, y >= 0, y < hPx else { return false }
        let o = ((y >> 3) * w + (x >> 3)) * 7
        let v = Int(d[o]) | Int(d[o + 1]) << 8
        let a = Int(d[o + 6])
        if v & 0x8000 != 0 { return a & 2 != 0 }
        let k = (y & 7) * 8 + (x & 7)
        let i = (v >> 8) & 0x40 != 0 ? Int(Self.b1[k]) : Int(Self.b2[k])
        return i == 1 ? a & 1 != 0 : a & 2 != 0
    }

    /// Conveyor attribute byte (exe getAttrConvey, file 0x3D5B0): cell offset +4, or
    /// +5 for the second sub-entry of a diagonal cell (mask index 1). Value =
    /// speed<<4 | direction bits (1 = +x, 2 = -x, 4 = +y, 8 = -y); the exe writes it
    /// with changeAttrConvey (file 0x3D660) over a 60-cell strip, and the same values
    /// are baked into FLOOR0/1/2/3.DAT (0x25/0x35/0x55/0x75 diagonal, 0x31/0x51/0x71
    /// horizontal). Returns 0 outside the map.
    func convey(_ x: Int, _ y: Int) -> Int {
        guard x >= 0, x < wPx, y >= 0, y < hPx else { return 0 }
        if !conveyOverrides.isEmpty, let v = conveyOverrides[(y >> 3) * w + (x >> 3)] { return v }   // v4.201: skip the dictionary probe on stages with no runtime belt strips
        let o = ((y >> 3) * w + (x >> 3)) * 7
        let v = Int(d[o]) | Int(d[o + 1]) << 8
        if v & 0x8000 != 0 { return Int(d[o + 4]) }
        let k = (y & 7) * 8 + (x & 7)
        let i = (v >> 8) & 0x40 != 0 ? Int(Self.b1[k]) : Int(Self.b2[k])
        return Int(d[o + 4 + i])
    }

    /// Runtime belt strips (exe changeAttrConvey, file 0x3D660): 60 contiguous
    /// cells in row-major order from the start cell, value speed<<4 | dirCode
    /// (dir arg 0..8 -> codes 0,9,1,5,4,6,2,10,8). ConveyerController writes
    /// these over the baked attribute (MAP002's second belt exists only here).
    private var conveyOverrides: [Int: Int] = [:]
    func setConveyStrip(x: Int, y: Int, dir: Int, speed: Int) {
        let code = [0, 9, 1, 5, 4, 6, 2, 10, 8][max(0, min(8, dir))]
        let value = (speed << 4) | code
        let start = (y >> 3) * w + (x >> 3)
        for i in 0..<60 where start + i >= 0 && start + i < w * h { conveyOverrides[start + i] = value }
    }

    /// Moving platforms (Elevator): boxes whose height is overridden each tick (exe changeBlockHeight 0x5A240).
    var overrides: [(x0: Int, y0: Int, x1: Int, y1: Int, h: Int, mask: Bool)] = []
    /// Height at pixel (x,y). 1 = outside left/right, 0x270f = outside vertically.
    func z(_ x: Int, _ y: Int) -> Int {
        for o in overrides where x >= o.x0 && x < o.x1 && y >= o.y0 && y < o.y1 {
            if o.mask { let cx = (x - o.x0) >> 3, cy = (y - o.y0) >> 3; if cy == 1 ? cx > 6 : (cx < 1 || cx > 5) { continue } }   // SunkBlock octagon: rows of 7 / 5 / 5 cells (seen in FLOOR4)
            return o.h
        }
        if x < 0 || x >= wPx { return 1 }
        if y < 0 || y >= hPx { return 0x270f }
        let o = ((y >> 3) * w + (x >> 3)) * 7
        let v = Int(d[o]) | Int(d[o+1]) << 8
        if v & 0x8000 != 0 { return v & 0x7fff }
        let k = (y & 7) * 8 + (x & 7)
        let i = (v >> 8) & 0x40 != 0 ? Int(Self.b1[k]) : Int(Self.b2[k])
        let wv = Int(d[o + i * 2]) | Int(d[o + i * 2 + 1]) << 8
        return wv & ((v >> 8) & 0x40 != 0 ? 0x3fff : 0x1fff)
    }
}
