import AppKit
import QuickLookUI
import UniformTypeIdentifiers

@objc(PreviewProvider)
class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 2 * 1024 * 1024 // 2 MiB Quick Look budget

    private static func readBoundedMarkdown(from url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Read up to maxPreviewBytes + 1 to detect whether truncation occurred.
        var data = (try handle.read(upToCount: maxPreviewBytes + 1)) ?? Data()
        if data.count <= maxPreviewBytes {
            return data
        }
        data = data.prefix(maxPreviewBytes)
        // Trim any partial multi-byte UTF-8 sequence at the cut boundary.
        while !data.isEmpty, (data.last! & 0xC0) == 0x80 {
            data.removeLast()
        }
        if let last = data.last, last >= 0xC0 {
            data.removeLast()
        }
        let notice = "\n\n---\n\n*Preview truncated at 2 MB for Quick Look performance. Open the file in your editor to view the full document.*\n"
        data.append(Data(notice.utf8))
        return data
    }

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let data = try Self.readBoundedMarkdown(from: request.fileURL)
        let htmlData = MarkLookBridge.renderHTML(data: data, settings: .load(), thumbnail: false)
        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 860, height: 960)
        ) { _ in
            return htmlData
        }
        reply.stringEncoding = .utf8
        return reply
    }
}
