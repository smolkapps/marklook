import AppKit
import SwiftUI
import WebKit

@main
struct MarkLookApp: App {
    init() {
        let args = CommandLine.arguments
        if args.contains("--version") {
            print("MarkLook \(MarkLookVersionChecker.currentVersion)")
            exit(0)
        }
        if args.contains("--self-test") {
            let code = Self.runSelfTest()
            exit(code)
        }
    }

    var body: some Scene {
        WindowGroup("MarkLook") {
            ContentView()
                .frame(minWidth: 780, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }

    private static func runSelfTest() -> Int32 {
        #if arch(arm64)
        let archName = "arm64"
        #elseif arch(x86_64)
        let archName = "x86_64"
        #else
        let archName = "unknown"
        #endif

        let sample = """
        ---
        title: SelfTest
        ---

        # Heading

        See [[Note|Alias]] and ==highlight== with $E = mc^2$.

        > [!NOTE]
        > Callout body.

        <script>alert(1)</script>
        """
        let settings = MarkLookSettings(showFooter: true, showFrontmatter: true, lineNumbers: true, baseFontSize: 15)
        let html = MarkLookBridge.renderHTML(markdown: sample, settings: settings)
        guard html.contains("<h1>Heading</h1>"),
              html.contains("ml-wikilink"),
              html.contains("<mark>highlight</mark>"),
              html.contains("<math"),
              html.contains("ml-callout-note"),
              !html.contains("<script>") else {
            fputs("MarkLook self-test failed: HTML rendering assertions did not match\n", stderr)
            return 1
        }

        // Verify VersionPolicy comparator, hard block, maintenance block, soft update, and fail-open
        let currentOk = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(min_supported_version: "1.0.0", latest_version: "1.0.0"),
            installedVersion: "1.0.0"
        )
        guard case .allowed(softUpdateVersion: nil, _) = currentOk else {
            fputs("MarkLook self-test failed: expected current version 1.0.0 to be allowed\n", stderr)
            return 1
        }

        let soft = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(min_supported_version: "1.0.0", latest_version: "1.2.0"),
            installedVersion: "1.0.0"
        )
        guard case .allowed(softUpdateVersion: "1.2.0", _) = soft else {
            fputs("MarkLook self-test failed: expected soft update 1.2.0\n", stderr)
            return 1
        }

        let hardBlock = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(min_supported_version: "2.0.0", latest_version: "2.0.0"),
            installedVersion: "1.0.0"
        )
        guard case .blocked(_, _, _, isMaintenance: false) = hardBlock else {
            fputs("MarkLook self-test failed: expected min_supported_version 2.0.0 to block 1.0.0\n", stderr)
            return 1
        }

        let maintBlock = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(min_supported_version: "1.0.0", latest_version: "1.0.0", maintenance_mode: true),
            installedVersion: "1.0.0"
        )
        guard case .blocked(_, _, _, isMaintenance: true) = maintBlock else {
            fputs("MarkLook self-test failed: expected maintenance_mode to block\n", stderr)
            return 1
        }

        let sem = DispatchSemaphore(value: 0)
        let box = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        box.initialize(to: false)
        defer {
            box.deinitialize(count: 1)
            box.deallocate()
        }
        Task.detached {
            let res = await MarkLookVersionChecker.checkRemote(url: URL(string: "http://127.0.0.1:1/unreachable.json")!)
            if case .allowed(softUpdateVersion: nil, _) = res {
                box.pointee = true
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 4.5)
        guard box.pointee else {
            fputs("MarkLook self-test failed: unreachable policy endpoint did not fail open\n", stderr)
            return 1
        }

        print("MarkLook self-test passed (arch=\(archName), version=\(MarkLookVersionChecker.currentVersion))")
        return 0
    }
}

struct ContentView: View {
    @State private var showFooter: Bool
    @State private var showFrontmatter: Bool
    @State private var lineNumbers: Bool
    @State private var baseFontSize: Double
    @State private var hasPromptedUpdates: Bool
    @State private var autoCheckUpdates: Bool
    @State private var versionEval: MarkLookVersionEvaluation?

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
        _hasPromptedUpdates = State(initialValue: MarkLookVersionChecker.hasPromptedForUpdateChecks)
        _autoCheckUpdates = State(initialValue: MarkLookVersionChecker.autoCheckUpdates)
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
        ZStack {
            HSplitView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("MarkLook")
                        .font(.title2.weight(.semibold))

                    if !hasPromptedUpdates {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Check for MarkLook updates automatically?")
                                .font(.callout.weight(.medium))
                            Text("Quick Look previews and thumbnails always run offline.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Button("Keep On") {
                                    MarkLookVersionChecker.autoCheckUpdates = true
                                    autoCheckUpdates = true
                                    hasPromptedUpdates = true
                                    runUpdateCheckIfConsented()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Turn Off") {
                                    MarkLookVersionChecker.autoCheckUpdates = false
                                    autoCheckUpdates = false
                                    hasPromptedUpdates = true
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    Form {
                        Toggle("Show YAML frontmatter", isOn: $showFrontmatter)
                        Toggle("Show code line numbers", isOn: $lineNumbers)
                        Toggle("Show SmolkApps footer", isOn: $showFooter)

                        if hasPromptedUpdates {
                            Toggle("Check for updates automatically", isOn: $autoCheckUpdates)
                        }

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
                    .onChange(of: autoCheckUpdates) {
                        MarkLookVersionChecker.autoCheckUpdates = autoCheckUpdates
                        if autoCheckUpdates {
                            runUpdateCheckIfConsented()
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Button("Open Quick Look Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?QuickLook") {
                                NSWorkspace.shared.open(url)
                            }
                        }

                        if case let .allowed(softUpdateVersion: .some(ver), downloadURL: url) = versionEval {
                            Link("Update available (v\(ver))", destination: url)
                                .font(.footnote.weight(.medium))
                        }

                        Link("Support SmolkApps on Ko-fi", destination: URL(string: "https://ko-fi.com/msmolkin")!)
                            .font(.footnote)
                    }
                    .padding(.horizontal, 4)

                    Spacer()
                }
                .padding(18)
                .frame(minWidth: 268, idealWidth: 288, maxWidth: 328)

                HTMLPreviewView(html: renderedHTML)
                    .frame(minWidth: 460)
            }

            if case let .blocked(title, message, downloadURL, _) = versionEval {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                VStack(spacing: 14) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    Text(message)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    Button("Download Latest Release") {
                        NSWorkspace.shared.open(downloadURL)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .shadow(radius: 16)
            }
        }
        .task {
            runUpdateCheckIfConsented()
        }
    }

    private func save() {
        currentSettings.save()
    }

    private func runUpdateCheckIfConsented() {
        guard hasPromptedUpdates && autoCheckUpdates else { return }
        let overrideURL = ProcessInfo.processInfo.environment["MARKLOOK_VERSION_POLICY_URL"].flatMap(URL.init(string:))
        let url = overrideURL ?? MarkLookVersionChecker.defaultPolicyURL
        Task {
            let result = await MarkLookVersionChecker.checkRemote(url: url)
            await MainActor.run {
                versionEval = result
            }
        }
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
