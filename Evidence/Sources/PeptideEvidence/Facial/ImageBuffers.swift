import Foundation

/// One channel of `Float` samples, row-major, top-left origin.
public struct Plane: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var values: [Float]

    public init(width: Int, height: Int, values: [Float]) {
        precondition(width > 0 && height > 0 && values.count == width * height, "plane size mismatch")
        self.width = width
        self.height = height
        self.values = values
    }

    public init(width: Int, height: Int, repeating value: Float = 0) {
        self.init(width: width, height: height, values: [Float](repeating: value, count: width * height))
    }

    public var count: Int { width * height }

    public subscript(x: Int, y: Int) -> Float {
        get { values[y * width + x] }
        set { values[y * width + x] = newValue }
    }

    /// Element-wise combination of two planes of the same size.
    public func combined(with other: Plane, _ f: (Float, Float) -> Float) -> Plane {
        precondition(width == other.width && height == other.height, "plane size mismatch")
        var out = [Float](repeating: 0, count: count)
        values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                out.withUnsafeMutableBufferPointer { o in
                    for i in 0..<o.count { o[i] = f(a[i], b[i]) }
                }
            }
        }
        return Plane(width: width, height: height, values: out)
    }

    public func mapped(_ f: (Float) -> Float) -> Plane {
        Plane(width: width, height: height, values: values.map(f))
    }
}

/// Upright 8-bit sRGB pixels, interleaved R, G, B, row-major, top-left origin.
/// Orientation has already been applied; colour has been converted to sRGB.
public struct RGB8Image: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count == width * height * 3, "image size mismatch")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Builds an image from a per-pixel function returning (r, g, b).
    public init(width: Int, height: Int, _ f: (Int, Int) -> (UInt8, UInt8, UInt8)) {
        var px = [UInt8](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = f(x, y)
                let i = (y * width + x) * 3
                px[i] = r; px[i + 1] = g; px[i + 2] = b
            }
        }
        self.init(width: width, height: height, pixels: px)
    }

    /// The three channels as float planes with values 0...255 (still gamma encoded).
    public func planes() -> [Plane] {
        let n = width * height
        var r = [Float](repeating: 0, count: n), g = r, b = r
        pixels.withUnsafeBufferPointer { p in
            for i in 0..<n {
                r[i] = Float(p[3 * i]); g[i] = Float(p[3 * i + 1]); b[i] = Float(p[3 * i + 2])
            }
        }
        return [Plane(width: width, height: height, values: r), Plane(width: width, height: height, values: g),
                Plane(width: width, height: height, values: b)]
    }

    /// Rounds three planes (0...255) back into an 8-bit image.
    public init(planes p: [Plane]) {
        precondition(p.count == 3 && p[1].width == p[0].width && p[2].width == p[0].width
                     && p[1].height == p[0].height && p[2].height == p[0].height, "need three equal planes")
        let n = p[0].count
        var px = [UInt8](repeating: 0, count: n * 3)
        for c in 0..<3 {
            p[c].values.withUnsafeBufferPointer { v in
                for i in 0..<n { px[3 * i + c] = UInt8(max(0, min(255, v[i].rounded()))) }
            }
        }
        self.init(width: p[0].width, height: p[0].height, pixels: px)
    }
}

// MARK: - Netpbm files (developer tools and tests only; the app decodes with ImageIO)

public enum NetpbmError: Error, CustomStringConvertible {
    case malformed(String)
    public var description: String {
        switch self { case .malformed(let s): return "Malformed image file: \(s)" }
    }
}

public enum Netpbm {
    /// Binary PPM (P6, maxval 255).
    public static func readPPM(_ data: Data) throws -> RGB8Image {
        var header = HeaderReader(data: data)
        guard try header.token() == "P6" else { throw NetpbmError.malformed("not a binary PPM (P6)") }
        guard let w = Int(try header.token()), let h = Int(try header.token()), let maxval = Int(try header.token()),
              w > 0, h > 0, maxval == 255 else { throw NetpbmError.malformed("bad PPM header") }
        let start = header.offset + 1 // one whitespace byte after maxval
        guard data.count >= start + w * h * 3 else { throw NetpbmError.malformed("PPM truncated") }
        return RGB8Image(width: w, height: h, pixels: [UInt8](data[(data.startIndex + start)..<(data.startIndex + start + w * h * 3)]))
    }

    public static func ppmData(_ image: RGB8Image) -> Data {
        var d = Data("P6\n\(image.width) \(image.height)\n255\n".utf8)
        d.append(contentsOf: image.pixels)
        return d
    }

    /// Portable float map. "PF" = 3 channels, "Pf" = 1 channel. Rows are stored bottom to
    /// top; a negative scale means little-endian. Returns the channels as planes.
    public static func readPFM(_ data: Data) throws -> [Plane] {
        var header = HeaderReader(data: data)
        let kind = try header.token()
        let channels: Int
        switch kind {
        case "PF": channels = 3
        case "Pf": channels = 1
        default: throw NetpbmError.malformed("not a PFM file")
        }
        guard let w = Int(try header.token()), let h = Int(try header.token()), let scale = Double(try header.token()),
              w > 0, h > 0 else { throw NetpbmError.malformed("bad PFM header") }
        let start = header.offset + 1
        let n = w * h * channels
        guard data.count >= start + n * 4 else { throw NetpbmError.malformed("PFM truncated") }
        let littleEndian = scale < 0
        var planes = (0..<channels).map { _ in Plane(width: w, height: h) }
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!.advanced(by: start)
            for row in 0..<h {
                let y = h - 1 - row
                for x in 0..<w {
                    for c in 0..<channels {
                        var bits = base.loadUnaligned(fromByteOffset: ((row * w + x) * channels + c) * 4, as: UInt32.self)
                        bits = littleEndian ? UInt32(littleEndian: bits) : UInt32(bigEndian: bits)
                        planes[c][x, y] = Float(bitPattern: bits)
                    }
                }
            }
        }
        return planes
    }

    public static func pfmData(_ planes: [Plane]) -> Data {
        precondition(planes.count == 1 || planes.count == 3, "PFM holds 1 or 3 channels")
        let w = planes[0].width, h = planes[0].height
        var d = Data("\(planes.count == 3 ? "PF" : "Pf")\n\(w) \(h)\n-1.0\n".utf8)
        d.reserveCapacity(d.count + w * h * planes.count * 4)
        for row in 0..<h {
            let y = h - 1 - row
            for x in 0..<w {
                for p in planes {
                    var bits = p[x, y].bitPattern.littleEndian
                    withUnsafeBytes(of: &bits) { d.append(contentsOf: $0) }
                }
            }
        }
        return d
    }

    private struct HeaderReader {
        let data: Data
        var offset = 0
        init(data: Data) { self.data = data }

        mutating func token() throws -> String {
            let bytes = data
            func byte(_ i: Int) -> UInt8 { bytes[bytes.startIndex + i] }
            while offset < bytes.count {
                let b = byte(offset)
                if b == UInt8(ascii: "#") {
                    while offset < bytes.count && byte(offset) != UInt8(ascii: "\n") { offset += 1 }
                } else if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                    offset += 1
                } else { break }
            }
            var s = ""
            while offset < bytes.count {
                let b = byte(offset)
                if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 { break }
                s.append(Character(UnicodeScalar(b)))
                offset += 1
            }
            guard !s.isEmpty else { throw NetpbmError.malformed("header ended early") }
            return s
        }
    }
}
