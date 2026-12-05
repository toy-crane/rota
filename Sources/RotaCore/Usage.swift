import CommonCrypto
import Foundation

/// claude.ai's usage response for one organization.
public struct Usage: Equatable, Sendable, Codable {
    public struct Bucket: Equatable, Sendable, Codable {
        /// Percent used, 0–100.
        public let used: Double
        public let resetsAt: Date?
        public init(used: Double, resetsAt: Date?) { self.used = used; self.resetsAt = resetsAt }
        public var isAtLimit: Bool { used >= 100 }
    }
    /// The current-session (5-hour) limit.
    public let session: Bucket?
    public let week: Bucket?
    /// Weekly limits that apply to one model, in the order claude.ai lists them; empty when the plan has none.
    public let models: [ModelLimit]

    /// A weekly limit for one model, such as "Fable".
    public struct ModelLimit: Equatable, Sendable, Codable {
        public let name: String
        public let bucket: Bucket
        /// The share of the weekly limit this model may use, in percent ("up to 50%"); nil when not reported.
        public let allowancePercent: Double?
        public init(name: String, bucket: Bucket, allowancePercent: Double? = nil) {
            self.name = name; self.bucket = bucket; self.allowancePercent = allowancePercent
        }
    }

    public init(session: Bucket?, week: Bucket?, models: [ModelLimit] = [], limitResets: [LimitReset]? = nil) {
        self.session = session; self.week = week; self.models = models; self.limitResets = limitResets
    }

    public struct LimitReset: Equatable, Sendable, Codable {
        public let name: String
        public let remaining: UInt32
        public let expiresAt: Date?
        public init(name: String, remaining: UInt32, expiresAt: Date?) {
            self.name = name; self.remaining = remaining; self.expiresAt = expiresAt
        }
    }

    /// Usable when fetched, with expiry checked again when displaying them. Nil means unavailable.
    public let limitResets: [LimitReset]?

    // Saved usage from before model limits existed has no `models`; it decodes as none.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        session = try values.decodeIfPresent(Bucket.self, forKey: .session)
        week = try values.decodeIfPresent(Bucket.self, forKey: .week)
        models = try values.decodeIfPresent([ModelLimit].self, forKey: .models) ?? []
        limitResets = try values.decodeIfPresent([LimitReset].self, forKey: .limitResets)
    }

    public init(json: Data) throws {
        guard let body = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
            throw UsageFailure.unexpected
        }
        session = Self.bucket(body["five_hour"])
        week = Self.bucket(body["seven_day"])
        models = Self.modelLimits(body)
        let resetStatus = body["cedar_ember"] as? [String: Any]
        limitResets = (resetStatus?["grants"] as? [Any])?.compactMap(Self.limitReset)
    }

    private static func limitReset(_ value: Any) -> LimitReset? {
        guard let grant = value as? [String: Any],
              let usable = grant["usable_now"] as? NSNumber, CFGetTypeID(usable) == CFBooleanGetTypeID(), usable.boolValue,
              let count = grant["resets_left"] as? NSNumber, CFGetTypeID(count) != CFBooleanGetTypeID(),
              let remaining = UInt32(exactly: count.doubleValue), remaining > 0 else { return nil }

        let expiresAt: Date?
        if let expiry = grant["ends_at"], !(expiry is NSNull) {
            guard let stamp = expiry as? String, let parsed = date(stamp) else { return nil }
            expiresAt = parsed
        } else {
            expiresAt = nil
        }

        let name: String
        let windows = Set(grant["clears"] as? [String] ?? [])
        switch windows {
        case let full where full.contains("five_hour") && full.contains("seven_day"):
            name = "Full reset"
        case ["five_hour"]:
            name = "5-hour reset"
        case ["seven_day"]:
            name = "Weekly reset"
        case ["seven_day_overage_included"], ["five_hour", "seven_day_overage_included"]:
            name = "Fable reset"
        default:
            let label = (grant["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            name = label.flatMap { $0.isEmpty ? nil : $0 } ?? "Limit reset"
        }
        return LimitReset(name: name, remaining: remaining, expiresAt: expiresAt)
    }

    /// `weekly_scoped` entries of `limits` that name a model. Anything unexpected here yields fewer or no
    /// model limits and never affects Session or Week.
    static func modelLimits(_ body: [String: Any]) -> [ModelLimit] {
        guard let limits = body["limits"] as? [Any] else { return [] }
        let shares = body["weekly_scoped_shares"] as? [Any] ?? []
        return limits.enumerated().compactMap { index, value in
            guard let limit = value as? [String: Any], limit["kind"] as? String == "weekly_scoped",
                  let scope = limit["scope"] as? [String: Any], let model = scope["model"] as? [String: Any],
                  let name = (model["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let bucket = bucket(["utilization": limit["percent"] as Any, "resets_at": limit["resets_at"] as Any])
            else { return nil }
            let allowance = shares.lazy.compactMap { $0 as? [String: Any] }
                .first { ($0["limit_index"] as? NSNumber)?.intValue == index }
                .flatMap { $0["allowance_percent_of_weekly"] as? NSNumber }
                .flatMap { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue.isFinite ? min(100, max(0, $0.doubleValue)) : nil }
            return ModelLimit(name: name, bucket: bucket, allowancePercent: allowance)
        }
    }

    static func bucket(_ value: Any?) -> Bucket? {
        guard let object = value as? [String: Any], let number = object["utilization"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return Bucket(used: min(100, max(0, number.doubleValue)), resetsAt: (object["resets_at"] as? String).flatMap(date))
    }

    /// resets_at can carry fractional seconds, which ISO8601DateFormatter does not accept by default.
    static func date(_ text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }
}

public enum UsageText {
    /// Percent used, as Claude shows it.
    public static func percent(_ used: Double) -> String {
        if used <= 0 { return "0%" }
        if used >= 100 { return "100%" }
        if used < 1 { return "<1%" }
        return "\(Int(used.rounded()))%"
    }

    /// When a reset happens, for the panel: the time until it within a day ("1시간 12분"), otherwise the
    /// weekday and time ("목 21:00"), which is easier to read for a reset days away.
    public static func resetLabel(_ date: Date, from now: Date, timeZone: TimeZone = .current) -> String {
        guard date.timeIntervalSince(now) >= 24 * 60 * 60 else { return until(date, from: now) }
        return format(date, "E HH:mm", timeZone: timeZone)
    }

    /// Time until a reset: "1시간 12분", "13분", "2일 2시간".
    public static func until(_ date: Date, from now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return "곧" }
        let days = minutes / 1440, hours = minutes % 1440 / 60, rest = minutes % 60
        if days > 0 { return hours > 0 ? "\(days)일 \(hours)시간" : "\(days)일" }
        if hours > 0 { return rest > 0 ? "\(hours)시간 \(rest)분" : "\(hours)시간" }
        return "\(rest)분"
    }

    /// A day such as "12월 11일", for when a limit reset expires.
    public static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
        format(date, "M월 d일", timeZone: timeZone)
    }

    static func format(_ date: Date, _ pattern: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

public enum UsageSchedule {
    public static let interval: TimeInterval = 120
    public static let onOpen: TimeInterval = 60

    /// Usage refreshes every 2 minutes, and when the panel opens if it is older than 1 minute.
    public static func isDue(lastAttempt: Date?, now: Date, panelOpening: Bool) -> Bool {
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= (panelOpening ? onOpen : interval)
    }
}

public enum CookieCrypto {
    /// Chromium's macOS cookie key: the Keychain password stretched with PBKDF2-SHA1.
    public static func key(password: Data) -> Data {
        var key = Data(count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        let status = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     passwordBytes.bindMemory(to: Int8.self).baseAddress, password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                     keyBytes.bindMemory(to: UInt8.self).baseAddress, kCCKeySizeAES128)
            }
        }
        return status == kCCSuccess ? key : Data()
    }

    static func sha256(_ data: Data) -> Data {
        var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        digest.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), out.bindMemory(to: UInt8.self).baseAddress) }
        }
        return digest
    }

    /// AES-128-CBC with an IV of 16 spaces after a "v10" prefix. From cookie database
    /// version 24 the plaintext starts with the SHA-256 of the cookie's host.
    public static func decrypt(_ encrypted: Data, key: Data, host: String, schema: Int) -> String? {
        guard encrypted.count > 3, encrypted.prefix(3) == Data("v10".utf8), key.count == kCCKeySizeAES128 else { return nil }
        let body = Data(encrypted.dropFirst(3))
        let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
        var out = Data(count: body.count + kCCBlockSizeAES128)
        var written = 0
        let capacity = out.count
        let status = out.withUnsafeMutableBytes { outBytes in
            body.withUnsafeBytes { bodyBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                bodyBytes.baseAddress, body.count, outBytes.baseAddress, capacity, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        var plain = out.prefix(written)
        if schema >= 24 {
            guard plain.count >= 32, plain.prefix(32) == sha256(Data(host.utf8)) else { return nil }
            plain = plain.dropFirst(32)
        }
        return String(data: plain, encoding: .utf8)
    }

    static let sessionCookies: Set<String> = ["sessionKey", "sessionKeyV3", "sessionKeyLC", "sessionKeyV3LC",
                                              "lastActiveOrg", "routingHint", "anthropic-device-id"]

    /// Only the session cookies the usage request needs; browser and analytics cookies stay out.
    public static func header(_ signIn: SignIn, key: Data) -> String? {
        var parts: [String] = []
        var hasSession = false
        for row in signIn.cookies {
            guard let name = row["name"]?.text, sessionCookies.contains(name), let host = row["host_key"]?.text else { continue }
            let value: String?
            if let encrypted = row["encrypted_value"]?.blob, !encrypted.isEmpty {
                value = decrypt(encrypted, key: key, host: host, schema: signIn.cookieSchema)
            } else {
                value = row["value"]?.text
            }
            guard let value, !value.isEmpty else { continue }
            if name == "sessionKey" { hasSession = true }
            parts.append("\(name)=\(value)")
        }
        return hasSession ? parts.joined(separator: "; ") : nil
    }
}

public enum UsageFailure: Error, Equatable, Sendable {
    case signInAgain, blocked, http(Int), offline, unexpected, keychain(String)

    /// Shown on hover over the account's usage.
    public var reason: String {
        switch self {
        case .signInAgain: return "저장된 로그인이 더는 통하지 않습니다. 설정 창에서 이 계정을 다시 추가해 주세요."
        case .blocked: return "claude.ai가 요청을 거부했습니다."
        case .http(let status): return "claude.ai가 사용량을 돌려주지 않았습니다(HTTP \(status))."
        case .offline: return "claude.ai가 응답하지 않았습니다."
        case .unexpected: return "claude.ai가 예상과 다른 형식으로 사용량을 보냈습니다."
        case .keychain(let text): return text
        }
    }
}
