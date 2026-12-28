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
        let settings = MarkLookSettings.load()

        let reply = QLThumbnailReply(contextSize: contextSize) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            Self.drawMarkdownPage(text: text, theme: settings.theme, size: contextSize, in: ctx)
            return true
        }
        handler(reply, nil)
    }

    private static func loadPreviewSnippet(url: URL) -> String {
        guard let result = try? SafeFileReader.readRegularFile(
            at: url,
            maxBytes: 8192,
            truncateIfLarger: true
        ) else {
            return ""
        }
        return String(decoding: result.data, as: UTF8.self)
    }

    private static func cleanInlineMarkdown(_ line: String) -> String {
        var s = line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "==", with: "")
        // Simplify Obsidian [[Target|Alias]] -> Alias and [[Target]] -> Target
        while let open = s.range(of: "[["),
              let close = s.range(of: "]]", range: open.upperBound..<s.endIndex) {
            let inner = s[open.upperBound..<close.lowerBound]
            let display = inner.split(separator: "|", maxSplits: 1).last.map(String.init) ?? String(inner)
            s.replaceSubrange(open.lowerBound..<close.upperBound, with: display)
        }
        return s
    }

    static func drawMarkdownPage(text: String, theme: MarkLookTheme, size: CGSize, in ctx: CGContext) {
        let paperColor: NSColor
        let fg: NSColor
        let muted: NSColor
        let accent: NSColor
        let codeBg: NSColor

        switch theme {
        case .paper:
            paperColor = NSColor(calibratedRed: 0.98, green: 0.97, blue: 0.94, alpha: 1.0)
            fg = NSColor(calibratedRed: 0.15, green: 0.13, blue: 0.11, alpha: 1.0)
            muted = NSColor(calibratedRed: 0.41, green: 0.37, blue: 0.32, alpha: 1.0)
            accent = NSColor(calibratedRed: 0.56, green: 0.24, blue: 0.12, alpha: 1.0)
            codeBg = NSColor(calibratedRed: 0.94, green: 0.92, blue: 0.88, alpha: 1.0)
        case .contrast:
            paperColor = .white
            fg = .black
            muted = NSColor(calibratedWhite: 0.2, alpha: 1.0)
            accent = NSColor(calibratedRed: 0.0, green: 0.27, blue: 0.80, alpha: 1.0)
            codeBg = NSColor(calibratedWhite: 0.93, alpha: 1.0)
        case .github:
            paperColor = .white
            fg = NSColor(calibratedWhite: 0.12, alpha: 1.0)
            muted = NSColor(calibratedWhite: 0.42, alpha: 1.0)
            accent = NSColor(calibratedRed: 0.04, green: 0.41, blue: 0.85, alpha: 1.0)
            codeBg = NSColor(calibratedWhite: 0.94, alpha: 1.0)
        }

        ctx.setFillColor(paperColor.cgColor)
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
                let quote = Self.cleanInlineMarkdown(String(trimmed.dropFirst(2)))
                let isAlert = quote.hasPrefix("[!")
                attr.append(NSAttributedString(string: "▎ " + quote + "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: isAlert ? accent : muted,
                    .paragraphStyle: para,
                ]))
            } else {
                let cleaned = Self.cleanInlineMarkdown(trimmed)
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
