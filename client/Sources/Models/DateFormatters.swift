import Foundation

/// Thread-safe `"yyyy-MM-dd"` ISO day formatter with separate UTC and local-timezone paths
/// (zero per-call `DateFormatter()` allocations and zero shared `.timeZone` mutation).
enum IsoDayFormatter {
    private static let lock = NSLock()
    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let localFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func stringUTC(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return utcFormatter.string(from: date)
    }

    static func dateUTC(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return utcFormatter.date(from: string)
    }

    static func stringLocal(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return localFormatter.string(from: date)
    }

    static func dateLocal(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return localFormatter.date(from: string)
    }
}

/// Thread-safe cached `ISO8601DateFormatter` helpers (eliminating per-call formatter allocations
/// across HealthKit query fallbacks and extension summary date parsing).
enum ISO8601DateFormatters {
    private static let lock = NSLock()

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let standardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let sqliteSpaceFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let sqliteTFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    static func string(from date: Date, fractionalSeconds: Bool = false) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalSeconds
            ? fractionalFormatter.string(from: date)
            : standardFormatter.string(from: date)
    }

    static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let d = fractionalFormatter.date(from: trimmed) {
            return d
        }
        return standardFormatter.date(from: trimmed)
    }

    /// Parses RFC3339 / ISO-8601 timestamps (with or without fractional seconds) as well as
    /// naive UTC SQLite timestamps (`yyyy-MM-dd HH:mm:ss` / `yyyy-MM-dd'T'HH:mm:ss`).
    static func parseFlexibleUTC(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let d = fractionalFormatter.date(from: trimmed) {
            return d
        }
        if let d = standardFormatter.date(from: trimmed) {
            return d
        }
        if let d = sqliteSpaceFormatter.date(from: trimmed) {
            return d
        }
        return sqliteTFormatter.date(from: trimmed)
    }
}
