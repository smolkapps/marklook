import AppKit
import SwiftUI
import WebKit

@main
struct MarkLookApp: App {
    var body: some Scene {
        WindowGroup("MarkLook") {
            ContentView()
                .frame(minWidth: 780, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @State private var showFooter: Bool
    @State private var showFrontmatter: Bool
    @State private var lineNumbers: Bool
    @State private var baseFontSize: Double

    private static let sampleMarkdown = """
    ---
    title: MarkLook Preview
    author: SmolkApps
    ---

    # MarkLook

    Press **Space** on any `.md` file in Finder to preview formatted Markdown.

    > [!NOTE]
    > Supports GitHub alerts, Obsidian [[Wikilinks]], ==highlights==, tables, and native math $E = mc^2$.

    ```swift
    let reply = QLPreviewReply(dataOfContentType: .html, contentSize: size)
    ```

    | Feature | Status |
    | --- | --- |
    | Quick Look preview | Included |
    | Finder thumbnails | Included |
    """

    init() {
        let s = MarkLookSettings.load()
        _showFooter = State(initialValue: s.showFooter)
        _showFrontmatter = State(initialValue: s.showFrontmatter)
        _lineNumbers = State(initialValue: s.lineNumbers)
        _baseFontSize = State(initialValue: Double(s.baseFontSize))
    }

    private var currentSettings: MarkLookSettings {
        MarkLookSettings(
            showFooter: showFooter,
            showFrontmatter: showFrontmatter,
            lineNumbers: lineNumbers,
            baseFontSize: Int(baseFontSize.rounded())
        )
    }

    private var renderedHTML: String {
        MarkLookBridge.renderHTML(markdown: Self.sampleMarkdown, settings: currentSettings)
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 18) {
                Text("MarkLook")
                    .font(.title2.weight(.semibold))

                Form {
                    Toggle("Show YAML frontmatter", isOn: $showFrontmatter)
                    Toggle("Show code line numbers", isOn: $lineNumbers)
                    Toggle("Show SmolkApps footer", isOn: $showFooter)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Font size")
                            Spacer()
                            Text("\(Int(baseFontSize.rounded())) pt")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $baseFontSize, in: 12...22, step: 1)
                    }
                    .padding(.top, 4)
                }
                .formStyle(.grouped)
                .onChange(of: showFooter) { save() }
                .onChange(of: showFrontmatter) { save() }
                .onChange(of: lineNumbers) { save() }
                .onChange(of: baseFontSize) { save() }

                VStack(alignment: .leading, spacing: 8) {
                    Button("Open Quick Look Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?QuickLook") {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    Link("Support SmolkApps on Ko-fi", destination: URL(string: "https://ko-fi.com/msmolkin")!)
                        .font(.footnote)
                }
                .padding(.horizontal, 4)

                Spacer()
            }
            .padding(18)
            .frame(minWidth: 260, idealWidth: 280, maxWidth: 320)

            HTMLPreviewView(html: renderedHTML)
                .frame(minWidth: 460)
        }
    }

    private func save() {
        currentSettings.save()
    }
}

struct HTMLPreviewView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.setValue(false, forKey: "drawsBackground")
        return wv
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        webView.loadHTMLString(html, baseURL: nil)
    }
}
