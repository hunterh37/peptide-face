import Foundation

/// Version stamps carried by every result so a stored or exported result can be
/// traced to the code and contract that produced it.
public enum PeptideEvidenceVersion {
    /// Version of the serialisable input/output contracts in Contracts.swift and Results.swift.
    /// Bump the major version for breaking changes.
    public static let contracts = "1.0.0"
    /// Version of the deterministic analysis rules (assessment, aggregation, comparison).
    public static let analysis = "1.0.0"
    /// Evidence bundle schema major version this code can read.
    public static let supportedBundleSchemaMajor = 1
}

/// JSON coding shared by bundle, contracts, fixtures and the local cache.
/// Dates are ISO 8601 with optional fractional seconds; keys are sorted so
/// files are stable under version control.
public enum PEJSON {
    public static func encoder(pretty: Bool = true) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(formatDate(date))
        }
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = parseDate(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid ISO 8601 date: \(s)")
            }
            return date
        }
        return d
    }

    public static func formatDate(_ date: Date) -> String { formatters.format(date) }

    public static func parseDate(_ s: String) -> Date? { formatters.parse(s) }

    private static let formatters = ISO8601Formatters()

    /// Compact coding for the on-device cache files (not a public contract): dates as
    /// seconds since 1970, which is several times faster than ISO 8601 strings.
    static func cacheEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }

    static func cacheDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}

/// Formatters are expensive to create, so one of each is shared under a lock.
final class ISO8601Formatters: @unchecked Sendable {
    private let lock = NSLock()
    private let fractional: ISO8601DateFormatter
    private let whole: ISO8601DateFormatter

    init() {
        fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
    }

    func format(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return fractional.string(from: date)
    }

    func parse(_ s: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return fractional.date(from: s) ?? whole.date(from: s)
    }
}
