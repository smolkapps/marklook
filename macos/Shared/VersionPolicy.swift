import Foundation

public struct MarkLookMaintenancePolicy: Codable, Equatable {
    public var enabled: Bool?
    public var title: String?
    public var message: String?

    public init(enabled: Bool? = nil, title: String? = nil, message: String? = nil) {
        self.enabled = enabled
        self.title = title
        self.message = message
    }
}

public struct MarkLookVersionPolicy: Codable, Equatable {
    public var app_id: String?
    public var min_supported_version: String
    public var latest_version: String
    public var blocked_versions: [String]?
    public var maintenance: MarkLookMaintenancePolicy?
    public var maintenance_mode: Bool?
    public var download_url: String?
    public var store_url_fallback: String?
    public var maintenance_title: String?
    public var maintenance_message: String?
    public var hard_update_title: String?
    public var hard_update_message: String?
    public var i18n: [String: [String: String]]?
}

public enum MarkLookVersionEvaluation: Equatable {
    case allowed(softUpdateVersion: String?, downloadURL: URL)
    case blocked(title: String, message: String, downloadURL: URL, isMaintenance: Bool)
}

public enum MarkLookVersionChecker {
    public static let expectedAppId = "marklook"
    public static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.6"
    }
    public static let defaultPolicyURL = URL(string: "https://smolkapps.com/api/versions/marklook.json")!
    public static let defaultDownloadURL = URL(string: "https://github.com/smolkapps/marklook/releases/latest")!
    private static let allowedDownloadHosts: Set<String> = [
        "smolkapps.com",
        "www.smolkapps.com",
        "github.com",
        "apps.apple.com",
    ]

    private static let promptedKey = "updateCheckPrompted"
    private static let autoCheckKey = "autoCheckUpdates"

    public static var hasPromptedForUpdateChecks: Bool {
        let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
        return d.bool(forKey: promptedKey)
    }

    public static var autoCheckUpdates: Bool {
        get {
            let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
            return d.object(forKey: autoCheckKey) as? Bool ?? true
        }
        set {
            let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
            d.set(newValue, forKey: autoCheckKey)
            d.set(true, forKey: promptedKey)
        }
    }

    private static func isValidAppleStoreSlug(_ segment: String) -> Bool {
        !segment.isEmpty && segment.utf8.allSatisfy { b in
            (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 45
        }
    }

    private static let validCountryCodes: Set<String> = Set(
        Locale.Region.isoRegions.compactMap { region in
            let code = region.identifier.lowercased()
            guard code.utf8.count == 2,
                  code.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) else {
                return nil
            }
            return code
        }
    )

    private static func isValidCountryCode(_ segment: String) -> Bool {
        validCountryCodes.contains(segment)
    }

    private static func isAllowedAppleStorePath(_ lowerPath: String) -> Bool {
        let segs = lowerPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        switch segs.count {
        case 2:
            return segs[0] == "app" && segs[1] == "id6852961598"
        case 3:
            if segs[0] == "app" {
                return isValidAppleStoreSlug(segs[1]) && segs[2] == "id6852961598"
            }
            return isValidCountryCode(segs[0]) && segs[1] == "app" && segs[2] == "id6852961598"
        case 4:
            return isValidCountryCode(segs[0])
                && segs[1] == "app"
                && isValidAppleStoreSlug(segs[2])
                && segs[3] == "id6852961598"
        default:
            return false
        }
    }

    private static func containsControlOrPathMeta(_ segment: String) -> Bool {
        if segment == "." || segment == ".." {
            return true
        }
        for b in segment.utf8 {
            if b == 47 || b == 92 || b < 0x20 || b == 0x7f {
                return true
            }
        }
        return false
    }

    private static func hasUnsafePathSyntax(percentEncodedPath: String, decodedPath: String) -> Bool {
        let lowerRaw = percentEncodedPath.lowercased()
        if lowerRaw.contains("\\")
            || lowerRaw.contains("//")
            || lowerRaw.contains("%2e")
            || lowerRaw.contains("%2f")
            || lowerRaw.contains("%5c")
            || lowerRaw.contains("%00") {
            return true
        }
        if decodedPath.contains("\\")
            || decodedPath.contains("//")
            || decodedPath.utf8.contains(where: { $0 < 0x20 || $0 == 0x7f }) {
            return true
        }
        for rawSeg in percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false) {
            var current = String(rawSeg)
            if containsControlOrPathMeta(current) {
                return true
            }
            var converged = false
            for _ in 0..<8 {
                guard let next = current.removingPercentEncoding else {
                    return true
                }
                if next == current {
                    converged = true
                    break
                }
                current = next
                if containsControlOrPathMeta(current) {
                    return true
                }
            }
            if !converged {
                return true
            }
        }
        for seg in decodedPath.split(separator: "/", omittingEmptySubsequences: false) {
            if containsControlOrPathMeta(String(seg)) {
                return true
            }
        }
        return false
    }

    public static func validatedDownloadURL(_ raw: String?) -> URL {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              let host = components.host?.lowercased(),
              allowedDownloadHosts.contains(host),
              let url = components.url else {
            return defaultDownloadURL
        }

        let rawPath = components.percentEncodedPath
        let decodedPath = components.path
        if hasUnsafePathSyntax(percentEncodedPath: rawPath, decodedPath: decodedPath) {
            return defaultDownloadURL
        }

        let standardized = url.standardized
        guard let canon = URLComponents(url: standardized, resolvingAgainstBaseURL: false),
              canon.scheme?.lowercased() == "https",
              canon.user == nil,
              canon.password == nil,
              canon.port == nil,
              canon.host?.lowercased() == host,
              canon.path == decodedPath,
              !hasUnsafePathSyntax(percentEncodedPath: canon.percentEncodedPath, decodedPath: canon.path) else {
            return defaultDownloadURL
        }

        let lowerPath = canon.path.lowercased()
        if host == "github.com" {
            guard lowerPath == "/smolkapps/marklook" || lowerPath.hasPrefix("/smolkapps/marklook/") else {
                return defaultDownloadURL
            }
        } else if host == "smolkapps.com" || host == "www.smolkapps.com" {
            guard lowerPath == "/marklook"
                || lowerPath.hasPrefix("/marklook/")
                || lowerPath == "/apps/marklook"
                || lowerPath.hasPrefix("/apps/marklook/") else {
                return defaultDownloadURL
            }
        } else if host == "apps.apple.com" {
            guard isAllowedAppleStorePath(lowerPath) else {
                return defaultDownloadURL
            }
        } else {
            return defaultDownloadURL
        }

        return standardized
    }

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> Int {
        let cleanL = lhs.split(separator: "-").first.map(String.init) ?? lhs
        let cleanR = rhs.split(separator: "-").first.map(String.init) ?? rhs
        let partsL = cleanL.split(separator: ".").map { Int($0) ?? 0 }
        let partsR = cleanR.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(partsL.count, partsR.count)
        for idx in 0..<count {
            let a = idx < partsL.count ? partsL[idx] : 0
            let b = idx < partsR.count ? partsR[idx] : 0
            if a < b { return -1 }
            if a > b { return 1 }
        }
        return 0
    }

    private static func localizedOverride(
        policy: MarkLookVersionPolicy,
        key: String,
        preferredLocale: String?
    ) -> String? {
        if let map = policy.i18n, let tag = preferredLocale ?? Bundle.main.preferredLocalizations.first {
            if let exact = map[tag]?[key], !exact.isEmpty {
                return exact
            }
            let lang = String(tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(tag))
            if let base = map[lang]?[key], !base.isEmpty {
                return base
            }
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Evaluates a decoded policy. Returns `nil` unless `app_id` literally equals `"marklook"`.
    public static func evaluate(
        policy: MarkLookVersionPolicy,
        installedVersion: String = currentVersion,
        preferredLocale: String? = nil
    ) -> MarkLookVersionEvaluation? {
        guard let appId = policy.app_id, appId == expectedAppId else {
            return nil
        }

        let preferredURL = nonEmpty(policy.download_url) ?? nonEmpty(policy.store_url_fallback)
        let targetURL = validatedDownloadURL(preferredURL)

        let isMaintenance = (policy.maintenance?.enabled == true) || (policy.maintenance_mode == true)
        if isMaintenance {
            let title = localizedOverride(policy: policy, key: "maintenance_title", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.maintenance?.title)
                ?? nonEmpty(policy.maintenance_title)
                ?? String(localized: "MarkLook Maintenance")
            let msg = localizedOverride(policy: policy, key: "maintenance_message", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.maintenance?.message)
                ?? nonEmpty(policy.maintenance_message)
                ?? String(localized: "MarkLook update services are temporarily undergoing maintenance.")
            return .blocked(title: title, message: msg, downloadURL: targetURL, isMaintenance: true)
        }

        let isBlockedVersion = (policy.blocked_versions ?? []).contains(installedVersion)
        let isBelowMinimum = compareSemVer(installedVersion, policy.min_supported_version) < 0
        if isBlockedVersion || isBelowMinimum {
            let title = localizedOverride(policy: policy, key: "hard_update_title", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.hard_update_title)
                ?? String(localized: "Update Required")
            let msg = localizedOverride(policy: policy, key: "hard_update_message", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.hard_update_message)
                ?? String(localized: "Please install the latest version of MarkLook to continue using the preferences app.")
            return .blocked(title: title, message: msg, downloadURL: targetURL, isMaintenance: false)
        }

        if compareSemVer(installedVersion, policy.latest_version) < 0 {
            return .allowed(softUpdateVersion: policy.latest_version, downloadURL: targetURL)
        }
        return .allowed(softUpdateVersion: nil, downloadURL: targetURL)
    }

    /// Fetches remote policy. Returns `nil` on transient network/HTTP/decode error or mismatched `app_id`
    /// so cold offline launches stay fail-open without wiping an already-active blocked state.
    public static func checkRemote(
        url: URL = defaultPolicyURL,
        installedVersion: String = currentVersion
    ) async -> MarkLookVersionEvaluation? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 3.0
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            let decoded = try JSONDecoder().decode(MarkLookVersionPolicy.self, from: data)
            return evaluate(policy: decoded, installedVersion: installedVersion)
        } catch {
            return nil
        }
    }
}
