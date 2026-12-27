import AppKit
import CoreGraphics
import QuickLookThumbnailing

@objc(ThumbnailProvider)
class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let maxSize = request.maximumSize
        let aspect: CGFloat = 0.77 // Portrait document page ratio
        let width = min(maxSize.width, maxSize.height * aspect)
        let height = min(maxSize.height, width / aspect)
        let contextSize = CGSize(width: max(32, floor(width)), height: max(32, floor(height)))

        let text = Self.loadPreviewSnippet(url: request.fileURL)

        let reply = QLThumbnailReply(contextSize: contextSize) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            Self.drawMarkdownPage(text: text, size: contextSize, in: ctx)
            return true
        }
        handler(reply, nil)
    }

    private static func loadPreviewSnippet(url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 8192)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func drawMarkdownPage(text: String, size: CGSize, in ctx: CGContext) {
        // White paper background
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))

        let margin = max(6, size.width * 0.085)
        let contentWidth = size.width - margin * 2
        let baseSize = max(5.0, size.width * 0.036)

        // Strip YAML frontmatter for cleaner page thumbnails
        var lines = text.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            if let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                lines = Array(lines.dropFirst(endIdx + 1))
            }
        }

        let attr = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: baseSize, weight: .regular)
        let h1Font = NSFont.systemFont(ofSize: baseSize * 1.55, weight: .bold)
        let h2Font = NSFont.systemFont(ofSize: baseSize * 1.25, weight: .semibold)
        let codeFont = NSFont.monospacedSystemFont(ofSize: baseSize * 0.88, weight: .regular)

        let fg = NSColor(calibratedWhite: 0.12, alpha: 1.0)
        let muted = NSColor(calibratedWhite: 0.42, alpha: 1.0)
        let accent = NSColor(calibratedRed: 0.04, green: 0.41, blue: 0.85, alpha: 1.0)
        let codeBg = NSColor(calibratedWhite: 0.94, alpha: 1.0)

        var inCode = false
        var lineCount = 0

        for rawLine in lines {
            if lineCount >= 48 { break }
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if trimmed.isEmpty {
                attr.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: baseSize * 0.5)]))
                lineCount += 1
                continue
            }

            let para = NSMutableParagraphStyle()
            para.lineSpacing = baseSize * 0.22
            para.paragraphSpacing = baseSize * 0.25

            if inCode {
                attr.append(NSAttributedString(string: rawLine + "\n", attributes: [
                    .font: codeFont,
                    .foregroundColor: fg,
                    .backgroundColor: codeBg,
                    .paragraphStyle: para,
                ]))
            } else if trimmed.hasPrefix("# ") {
                let title = String(trimmed.dropFirst(2))
                para.paragraphSpacing = baseSize * 0.45
                attr.append(NSAttributedString(string: title + "\n", attributes: [
                    .font: h1Font,
                    .foregroundColor: fg,
                    .paragraphStyle: para,
                ]))
            } else if trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") {
                let title = trimmed.drop(while: { $0 == "#" || $0 == " " })
                para.paragraphSpacing = baseSize * 0.35
                attr.append(NSAttributedString(string: String(title) + "\n", attributes: [
                    .font: h2Font,
                    .foregroundColor: fg,
                    .paragraphStyle: para,
                ]))
            } else if trimmed.hasPrefix("> ") {
                let quote = String(trimmed.dropFirst(2))
                let isAlert = quote.hasPrefix("[!")
                attr.append(NSAttributedString(string: "▎ " + quote + "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: isAlert ? accent : muted,
                    .paragraphStyle: para,
                ]))
            } else {
                let cleaned = trimmed
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "__", with: "")
                    .replacingOccurrences(of: "==", with: "")
                attr.append(NSAttributedString(string: cleaned + "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: fg,
                    .paragraphStyle: para,
                ]))
            }
            lineCount += 1
        }

        let drawRect = CGRect(x: margin, y: margin, width: contentWidth, height: size.height - margin * 2)
        attr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
