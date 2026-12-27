import AppKit
import QuickLookUI
import UniformTypeIdentifiers

@objc(PreviewProvider)
class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let data = try Data(contentsOf: request.fileURL, options: .mappedIfSafe)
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
