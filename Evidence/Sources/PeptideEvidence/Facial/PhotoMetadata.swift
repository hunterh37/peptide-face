import Foundation

/// Fields read from a photo file's EXIF and TIFF metadata. Location (GPS) is never read.
public struct PhotoMetadata: Codable, Sendable, Equatable {
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// Uniform type identifier of the file, for example "public.heic".
    public var fileType: String?
    /// EXIF DateTimeOriginal, "yyyy:MM:dd HH:mm:ss", local time where the photo was taken.
    public var dateTimeOriginal: String?
    public var subsecTimeOriginal: String?
    /// EXIF OffsetTimeOriginal, for example "+01:00".
    public var offsetTimeOriginal: String?
    public var make: String?
    public var model: String?
    public var lensModel: String?
    public var focalLength35mm: Double?
    /// EXIF Flash bit field; bit 0 set means the flash fired.
    public var flash: Int?

    public init(pixelWidth: Int? = nil, pixelHeight: Int? = nil, fileType: String? = nil, dateTimeOriginal: String? = nil,
                subsecTimeOriginal: String? = nil, offsetTimeOriginal: String? = nil, make: String? = nil,
                model: String? = nil, lensModel: String? = nil, focalLength35mm: Double? = nil, flash: Int? = nil) {
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.fileType = fileType
        self.dateTimeOriginal = dateTimeOriginal; self.subsecTimeOriginal = subsecTimeOriginal
        self.offsetTimeOriginal = offsetTimeOriginal; self.make = make; self.model = model
        self.lensModel = lensModel; self.focalLength35mm = focalLength35mm; self.flash = flash
    }

    public var flashFired: Bool? { flash.map { $0 & 1 == 1 } }
}

public enum CaptureTimeSource: String, Codable, Sendable {
    /// EXIF DateTimeOriginal (with its UTC offset when the file has one).
    case exifOriginal = "exif_original"
    /// No capture time in the file: the time PeptideFace stored when the photo was added.
    /// Right for photos taken with the in-app camera, which are saved at once. Wrong for an
    /// imported photo whose file lost its metadata; the app cannot yet tell the two apart.
    case appRecordDate = "app_record_date"
}

public struct PhotoCaptureTime: Codable, Sendable, Equatable {
    public var date: Date
    /// Calendar day of the capture: the EXIF local date where the photo was taken, or the
    /// day of the app's record date in the time zone used at measurement.
    public var localDay: LocalDate
    public var source: CaptureTimeSource
    /// Seconds east of UTC when the file states it.
    public var utcOffsetSeconds: Int?

    public init(date: Date, localDay: LocalDate, source: CaptureTimeSource, utcOffsetSeconds: Int?) {
        self.date = date; self.localDay = localDay; self.source = source; self.utcOffsetSeconds = utcOffsetSeconds
    }
}

public enum CameraLens: String, Codable, Sendable {
    case front, back, unknown
}

/// The camera a photo came from. Photos are compared only with photos from the same setup:
/// lens, focal length and processing change how skin detail looks.
public struct CameraSetup: Codable, Sendable, Equatable, Hashable {
    /// Short stable hash of the description. Exports carry this, not the device model.
    public var key: String
    public var lens: CameraLens
    /// For display on this device, for example "Apple iPhone 15 Pro, front camera 2.69mm f/1.9".
    public var description: String

    public init(key: String, lens: CameraLens, description: String) {
        self.key = key; self.lens = lens; self.description = description
    }
}

extension PhotoMetadata {
    /// Capture time from EXIF, or the app's record date when the file has none.
    public func captureTime(appRecordDate: Date, timeZone: TimeZone) -> PhotoCaptureTime {
        if let exif = Self.parseExifDate(dateTimeOriginal, subseconds: subsecTimeOriginal, offset: offsetTimeOriginal,
                                         fallbackTimeZone: timeZone) {
            return PhotoCaptureTime(date: exif.date, localDay: exif.day, source: .exifOriginal, utcOffsetSeconds: exif.offset)
        }
        return PhotoCaptureTime(date: appRecordDate, localDay: LocalDate(appRecordDate, in: timeZone),
                                source: .appRecordDate, utcOffsetSeconds: nil)
    }

    public var cameraSetup: CameraSetup {
        let parts = [make, model, lensModel].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let lensText = (lensModel ?? "").lowercased()
        let lens: CameraLens = lensText.contains("front") ? .front : lensText.contains("back") ? .back : .unknown
        let descriptor: String
        let description: String
        if parts.isEmpty {
            let dims = [pixelWidth, pixelHeight].compactMap { $0 }.sorted(by: >)
            let size = dims.count == 2 ? "\(dims[0])x\(dims[1])" : "unknown size"
            descriptor = "unknown|\(size)"
            description = "Camera not recorded in the file (\(size.replacingOccurrences(of: "x", with: " × ")) pixels)"
        } else {
            let focal = focalLength35mm.map { String(format: "%.0f", $0) } ?? "?"
            descriptor = parts.joined(separator: "|") + "|\(focal)"
            description = parts.joined(separator: ", ")
        }
        return CameraSetup(key: Self.fnv1a(descriptor), lens: lens, description: description)
    }

    /// "yyyy:MM:dd HH:mm:ss" (+ optional subseconds and "+hh:mm" offset) -> instant and local day.
    static func parseExifDate(_ text: String?, subseconds: String?, offset: String?,
                              fallbackTimeZone: TimeZone) -> (date: Date, day: LocalDate, offset: Int?)? {
        guard let text else { return nil }
        let fields = text.split(whereSeparator: { $0 == ":" || $0 == " " }).map(String.init)
        guard fields.count == 6, let y = Int(fields[0]), let mo = Int(fields[1]), let d = Int(fields[2]),
              let h = Int(fields[3]), let mi = Int(fields[4]), let s = Int(fields[5]),
              (1900...2200).contains(y), (0...23).contains(h), (0...59).contains(mi), (0...60).contains(s),
              let day = LocalDate(String(format: "%04d-%02d-%02d", y, mo, d)) else { return nil }
        let offsetSeconds = parseOffset(offset)
        let zone = offsetSeconds.flatMap { TimeZone(secondsFromGMT: $0) } ?? fallbackTimeZone
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        guard var date = cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)) else {
            return nil
        }
        if let sub = subseconds?.trimmingCharacters(in: .whitespaces), !sub.isEmpty, sub.allSatisfy(\.isNumber),
           let frac = Double("0." + sub) {
            date += frac
        }
        return (date, day, offsetSeconds)
    }

    /// "+hh:mm" / "-hh:mm" -> seconds east of UTC.
    static func parseOffset(_ text: String?) -> Int? {
        guard let t = text?.trimmingCharacters(in: .whitespaces), t.count == 6,
              let sign = t.first, sign == "+" || sign == "-" else { return nil }
        let body = t.dropFirst().split(separator: ":")
        guard body.count == 2, let hh = Int(body[0]), let mm = Int(body[1]), (0...14).contains(hh), (0...59).contains(mm)
        else { return nil }
        return (sign == "-" ? -1 : 1) * (hh * 3600 + mm * 60)
    }

    /// 64-bit FNV-1a, hex. Stable across platforms and launches (unlike `Hasher`).
    static func fnv1a(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
