import AppKit
import QuickLookUI
import UniformTypeIdentifiers

@objc(PreviewProvider)
class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 2 * 1024 * 1024 // 2 MiB Quick Look budget

    private static func readBoundedMarkdown(from url: URL) throws -> Data {
        let result = try SafeFileReader.readRegularFile(
            at: url,
            maxBytes: maxPreviewBytes,
            truncateIfLarger: true
        )
        if !result.truncated {
            return result.data
        }
        var data = result.data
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
