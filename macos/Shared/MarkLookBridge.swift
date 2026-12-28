import Foundation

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
