import Foundation

public enum MarkLookTheme: String, CaseIterable, Identifiable {
    case github
    case paper
    case contrast

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .github: return "GitHub"
        case .paper: return "Warm Paper"
        case .contrast: return "High Contrast"
        }
    }

    public var flagBits: UInt32 {
        switch self {
        case .github: return 0 << 4
        case .paper: return 1 << 4
        case .contrast: return 2 << 4
        }
    }
}

public struct MarkLookSettings: Equatable {
    public static let suiteName = "4R42A425CK.org.smolkin.marklook"

    public var showFooter: Bool
    public var showFrontmatter: Bool
    public var lineNumbers: Bool
    public var baseFontSize: Int
    public var theme: MarkLookTheme

    public init(
        showFooter: Bool = true,
        showFrontmatter: Bool = true,
        lineNumbers: Bool = false,
        baseFontSize: Int = 15,
        theme: MarkLookTheme = .github
    ) {
        self.showFooter = showFooter
        self.showFrontmatter = showFrontmatter
        self.lineNumbers = lineNumbers
        self.baseFontSize = max(11, min(24, baseFontSize))
        self.theme = theme
    }

    public static func load() -> MarkLookSettings {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let showFooter = defaults.object(forKey: "showFooter") as? Bool ?? true
        let showFrontmatter = defaults.object(forKey: "showFrontmatter") as? Bool ?? true
        let lineNumbers = defaults.object(forKey: "lineNumbers") as? Bool ?? false
        let baseFontSize = defaults.object(forKey: "baseFontSize") as? Int ?? 15
        let themeRaw = defaults.string(forKey: "theme") ?? MarkLookTheme.github.rawValue
        let theme = MarkLookTheme(rawValue: themeRaw) ?? .github
        return MarkLookSettings(
            showFooter: showFooter,
            showFrontmatter: showFrontmatter,
            lineNumbers: lineNumbers,
            baseFontSize: max(11, min(24, baseFontSize)),
            theme: theme
        )
    }

    public func save() {
        let defaults = UserDefaults(suiteName: Self.suiteName) ?? .standard
        defaults.set(showFooter, forKey: "showFooter")
        defaults.set(showFrontmatter, forKey: "showFrontmatter")
        defaults.set(lineNumbers, forKey: "lineNumbers")
        defaults.set(baseFontSize, forKey: "baseFontSize")
        defaults.set(theme.rawValue, forKey: "theme")
        defaults.synchronize()
    }

    public var flags: UInt32 {
        var f: UInt32 = theme.flagBits
        if showFooter { f |= 1 << 0 }
        if showFrontmatter { f |= 1 << 1 }
        if lineNumbers { f |= 1 << 2 }
        return f
    }
}
