import Foundation

public struct MarkLookSettings {
    public static let suiteName = "4R42A425CK.org.smolkin.marklook"

    public var showFooter: Bool
    public var showFrontmatter: Bool
    public var lineNumbers: Bool
    public var baseFontSize: Int

    public static func load() -> MarkLookSettings {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let showFooter = defaults.object(forKey: "showFooter") as? Bool ?? true
        let showFrontmatter = defaults.object(forKey: "showFrontmatter") as? Bool ?? true
        let lineNumbers = defaults.object(forKey: "lineNumbers") as? Bool ?? false
        let baseFontSize = defaults.object(forKey: "baseFontSize") as? Int ?? 15
        return MarkLookSettings(
            showFooter: showFooter,
            showFrontmatter: showFrontmatter,
            lineNumbers: lineNumbers,
            baseFontSize: max(11, min(24, baseFontSize))
        )
    }

    public func save() {
        let defaults = UserDefaults(suiteName: Self.suiteName) ?? .standard
        defaults.set(showFooter, forKey: "showFooter")
        defaults.set(showFrontmatter, forKey: "showFrontmatter")
        defaults.set(lineNumbers, forKey: "lineNumbers")
        defaults.set(baseFontSize, forKey: "baseFontSize")
        defaults.synchronize()
    }

    public var flags: UInt32 {
        var f: UInt32 = 0
        if showFooter { f |= UInt32(MARKLOOK_FLAG_SHOW_FOOTER) }
        if showFrontmatter { f |= UInt32(MARKLOOK_FLAG_SHOW_FRONTMATTER) }
        if lineNumbers { f |= UInt32(MARKLOOK_FLAG_LINE_NUMBERS) }
        return f
    }
}

public enum MarkLookBridge {
    public static func renderHTML(data: Data, settings: MarkLookSettings = .load(), thumbnail: Bool = false) -> Data {
        var flags = settings.flags
        if thumbnail {
            flags |= UInt32(MARKLOOK_FLAG_THUMBNAIL_MODE)
        }
        var outLen: Int = 0
        let ptr: UnsafeMutablePointer<UInt8>? = data.withUnsafeBytes { rawBuf in
            let base = rawBuf.bindMemory(to: UInt8.self).baseAddress
            return marklook_render_html(
                base,
                data.count,
                flags,
                UInt16(settings.baseFontSize),
                &outLen
            )
        }
        guard let ptr = ptr, outLen > 0 else {
            return Data()
        }
        let result = Data(bytes: ptr, count: outLen)
        marklook_free(ptr, outLen)
        return result
    }

    public static func renderHTML(markdown: String, settings: MarkLookSettings = .load()) -> String {
        let htmlData = renderHTML(data: Data(markdown.utf8), settings: settings)
        return String(decoding: htmlData, as: UTF8.self)
    }
}
