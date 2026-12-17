import CoreGraphics
import Foundation
import simd

/// Match the Song (6.4): the colours of the song playing, taken from its
/// cover.
///
/// Sixteen colours for a 4 by 4 mesh, row by row from the top left: the few
/// colours that make the cover, each roughly where it sits on the cover. They
/// are what `SongVideoMaker` paints as slowly moving colours.
///
/// This is the demo the owner approved on 2026-12-17
/// (`diagnostics/music-colours-2026-12-17`), moved here unchanged: the same
/// sampling, the same eight colours, the same three bright accents and the
/// same tuning. He asked for it to stay exactly as it was ("The one that you
/// created is nice. Don't think about that."), dark cover borders included, so
/// nothing here may be "improved" without asking him first.
public enum SongPalette {
    /// The mesh is 4 by 4.
    public static let side = 4

    /// For a song with no cover: a calm dark blue.
    public static let midnight: [SIMD3<Float>] = {
        let hex: [UInt32] = [0x0B1026, 0x141A3D, 0x1D1B4F, 0x0E2A44,
                             0x18224F, 0x2A1E5C, 0x123B5A, 0x0F2D46,
                             0x0D2240, 0x23305F, 0x1B3F63, 0x101C3A,
                             0x0A1430, 0x15264A, 0x0E1E3C, 0x080E22]
        return hex.map { SIMD3(Float(($0 >> 16) & 255), Float(($0 >> 8) & 255), Float($0 & 255)) / 255 }
    }()

    /// A fixed soft light over the 16 points, so the motion still shows on a
    /// cover that is mostly one colour.
    static let shade: [Float] = [1.06, 0.98, 1.03, 0.95,
                                 0.97, 1.08, 0.94, 1.02,
                                 1.04, 0.93, 1.07, 0.99,
                                 0.96, 1.03, 0.97, 0.92]

    /// The 16 colours for a cover, in sRGB from 0 to 1.
    public static func colours(from image: CGImage) -> [SIMD3<Float>] {
        let size = 48, n = size * size, k = 8
        var px = [UInt8](repeating: 0, count: n * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return midnight }
        let drawn: Bool = px.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return midnight }
        let pts: [SIMD3<Float>] = (0..<n).map { SIMD3(Float(px[$0 * 4]), Float(px[$0 * 4 + 1]), Float(px[$0 * 4 + 2])) / 255 }

        // k-means, started from colours as far apart as possible, so a small
        // bright part of the cover gets a colour of its own.
        var mean = SIMD3<Float>(repeating: 0)
        for p in pts { mean += p }
        mean /= Float(n)
        var centers = [pts.min { simd_distance_squared($0, mean) < simd_distance_squared($1, mean) }!]
        var nearest = pts.map { simd_distance_squared($0, centers[0]) }
        while centers.count < k {
            let i = nearest.indices.max { nearest[$0] < nearest[$1] }!
            centers.append(pts[i])
            for j in 0..<n { nearest[j] = min(nearest[j], simd_distance_squared(pts[j], pts[i])) }
        }
        var labels = [Int](repeating: 0, count: n)
        for _ in 0..<14 {
            for j in 0..<n {
                var best = 0
                var bestD = Float.infinity
                for (ci, c) in centers.enumerated() {
                    let d = simd_distance_squared(pts[j], c)
                    if d < bestD { bestD = d; best = ci }
                }
                labels[j] = best
            }
            var sums = [SIMD3<Float>](repeating: .zero, count: k)
            var counts = [Int](repeating: 0, count: k)
            for j in 0..<n { sums[labels[j]] += pts[j]; counts[labels[j]] += 1 }
            for ci in 0..<k where counts[ci] > 0 { centers[ci] = sums[ci] / Float(counts[ci]) }
        }

        // Each of the 16 parts of the cover takes its main colour.
        let cellPx = size / side, cells = side * side
        var share = [[Int]](repeating: [Int](repeating: 0, count: k), count: cells)
        var where_ = [SIMD2<Float>](repeating: .zero, count: k)
        var total = [Int](repeating: 0, count: k)
        for y in 0..<size {
            for x in 0..<size {
                let c = labels[y * size + x]
                share[(y / cellPx) * side + x / cellPx][c] += 1
                where_[c] += SIMD2(Float(x) / Float(cellPx), Float(y) / Float(cellPx))
                total[c] += 1
            }
        }
        for c in 0..<k where total[c] > 0 { where_[c] /= Float(total[c]) }
        var chosen = share.map { row in row.indices.max { row[$0] < row[$1] }! }

        // The bright colours that make the cover (a gold helmet, coloured
        // planets on black) are kept even when they are small: up to three,
        // each given a few parts around where it sits on the cover.
        func vivid(_ c: Int) -> Float { let (_, s, v) = hsb(centers[c]); return s * v }
        var accents: [Int] = []
        for c in (0..<k).filter({ total[$0] > 0 }).sorted(by: { vivid($0) * Float(total[$0]).squareRoot() > vivid($1) * Float(total[$1]).squareRoot() }) where accents.count < 3 {
            let p = Float(total[c]) / Float(n)
            guard vivid(c) >= 0.16, p >= 0.006,
                  accents.allSatisfy({ simd_distance(centers[$0], centers[c]) > 0.22 }) else { continue }
            accents.append(c)
        }
        for c in accents {
            let p = Float(total[c]) / Float(n)
            let want = min(4, max(1, Int((p * Float(cells) * 2.5).rounded())))
            var have = chosen.filter { $0 == c }.count
            let order = (0..<cells).sorted { a, b in
                func key(_ cell: Int) -> Float {
                    let centre = SIMD2(Float(cell % side) + 0.5, Float(cell / side) + 0.5)
                    return Float(share[cell][c]) / Float(cellPx * cellPx) - 0.05 * simd_distance(centre, where_[c])
                }
                return key(a) > key(b)
            }
            for cell in order where have < want {
                let current = chosen[cell]
                if current == c || accents.contains(current) || chosen.filter({ $0 == current }).count <= 1 { continue }
                chosen[cell] = c
                have += 1
            }
        }
        return chosen.enumerated().map { tune(centers[$0.element], cell: $0.offset, accent: accents.contains($0.element)) }
    }

    /// A little richer, never glaring white, never flat black.
    static func tune(_ c: SIMD3<Float>, cell: Int, accent: Bool) -> SIMD3<Float> {
        var (h, s, v) = hsb(c)
        if s > 0.12 { s = min(1, s * (accent ? 1.25 : 1.15) + 0.03) }
        if accent { v = max(v, 0.5) }
        v = min(v * 0.95, 0.82) * shade[cell]
        v = min(0.86, max(0.06, v))
        return rgb(h, s, v)
    }

    static func hsb(_ c: SIMD3<Float>) -> (h: Float, s: Float, v: Float) {
        let mx = max(c.x, max(c.y, c.z)), mn = min(c.x, min(c.y, c.z)), d = mx - mn
        var h: Float = 0
        if d > 1e-5 {
            if mx == c.x { h = (c.y - c.z) / d }
            else if mx == c.y { h = (c.z - c.x) / d + 2 }
            else { h = (c.x - c.y) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx > 0 ? d / mx : 0, mx)
    }

    static func rgb(_ h: Float, _ s: Float, _ v: Float) -> SIMD3<Float> {
        let i = floor(h * 6), f = h * 6 - i
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch Int(i) % 6 {
        case 0: return SIMD3(v, t, p)
        case 1: return SIMD3(q, v, p)
        case 2: return SIMD3(p, v, t)
        case 3: return SIMD3(p, q, v)
        case 4: return SIMD3(t, p, v)
        default: return SIMD3(v, p, q)
        }
    }

    // MARK: - The name of a set of colours

    /// Each colour rounded to the 256 steps a video has, so the colours a
    /// song is remembered with, its video's name and the video itself all
    /// agree. Half a step is far below what anyone can see.
    public static func quantized(_ colours: [SIMD3<Float>]) -> [SIMD3<Float>] {
        colours.map { colour in
            SIMD3(
                (max(0, min(1, colour.x)) * 255).rounded() / 255,
                (max(0, min(1, colour.y)) * 255).rounded() / 255,
                (max(0, min(1, colour.z)) * 255).rounded() / 255
            )
        }
    }

    /// A short name for a set of colours, the same for the same colours, and
    /// what a song's video is saved under. Two songs whose covers come out
    /// the same share one video. Each colour is rounded to 1/255 first, so a
    /// value that differs only in the last bits of a float still finds it.
    public static func key(for colours: [SIMD3<Float>]) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(colours.count * 3)
        for colour in colours {
            for channel in [colour.x, colour.y, colour.z] {
                bytes.append(UInt8(max(0, min(255, (channel * 255).rounded()))))
            }
        }
        // FNV-1a, 64 bits: stable between runs and between Macs, unlike
        // Swift's own hashing, which changes every launch.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx", hash)
    }
}

/// How the colours move. The demo let the inner points drift on two slow
/// waves that never quite repeat; a song's video has to loop without a seam,
/// so here both waves turn once in exactly one loop of the video. The size of
/// the drift and where each point starts are the demo's own. The waves turn about
/// twice as fast as the demo's (0.42 a second where the demo had 0.21
/// sideways and 0.17 up and down): at the demo's pace the colours looked
/// still unless watched for a while.
public enum SongMotion {
    /// One loop of a song's video.
    public static let seconds = 15
    /// Full HD: the colours are soft enough that 4K would look no different,
    /// and this keeps each video about 5 MB, made in about two seconds.
    public static let width = 1920
    public static let height = 1080
    /// Plenty for colours this soft: a point moves under four pixels a frame
    /// on a 1920 pixel wide screen.
    public static let framesPerSecond = 20
    public static var frameCount: Int { seconds * framesPerSecond }

    /// The quick video shown while a new song's loop is being made: the same
    /// loop at a quarter of the frames, made in under half a second, so the
    /// colours change about a second after the song does. Its frames are the
    /// full loop's every fourth, at the same moments, so the full one takes
    /// over from it without a change.
    public static let quickFramesPerSecond = 5

    /// How many frames one loop has at `fps` frames a second.
    public static func frameCount(fps: Int) -> Int { seconds * fps }

    /// The 16 points of the mesh at a moment of the loop, `angle` from 0 to
    /// 2 pi. The inner points drift; the edge points slide along their edge;
    /// the corners stay put.
    public static func points(angle: Double) -> [SIMD2<Float>] {
        var result: [SIMD2<Float>] = []
        result.reserveCapacity(16)
        for row in 0..<4 {
            for col in 0..<4 {
                var x = Float(col) / 3, y = Float(row) / 3
                let i = Double(row * 4 + col)
                if col != 0 && col != 3 { x += Float(0.09 * sin(angle + i * 1.7)) }
                if row != 0 && row != 3 { y += Float(0.09 * cos(angle + i * 2.3)) }
                result.append(SIMD2(x, y))
            }
        }
        return result
    }

    /// The angle of one frame of the loop.
    public static func angle(frame: Int) -> Double {
        angle(frame: frame, fps: framesPerSecond)
    }

    /// The angle of one frame of a loop made at `fps` frames a second.
    public static func angle(frame: Int, fps: Int) -> Double {
        2 * Double.pi * Double(frame) / Double(frameCount(fps: fps))
    }
}
