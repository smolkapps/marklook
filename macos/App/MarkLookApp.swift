import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

extension Notification.Name {
    static let markLookOpenFile = Notification.Name("org.smolkin.marklook.openFile")
    static let markLookReloadFile = Notification.Name("org.smolkin.marklook.reloadFile")
    static let markLookResetSample = Notification.Name("org.smolkin.marklook.resetSample")
}

private var appCurrentVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.6"
}

private final class LockedResult<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        storage = initial
    }

    func set(_ value: T) {
        lock.lock()
        storage = value
        lock.unlock()
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

@main
struct MarkLookApp: App {
    init() {
        let args = CommandLine.arguments
        if args.contains("--version") {
            print("MarkLook \(appCurrentVersion)")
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
                .frame(minWidth: 820, minHeight: 560)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Markdown File…") {
                    NotificationCenter.default.post(name: .markLookOpenFile, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Reload File") {
                    NotificationCenter.default.post(name: .markLookReloadFile, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Show Sample Document") {
                    NotificationCenter.default.post(name: .markLookResetSample, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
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
        tags:
          - obsidian
          - rust
        aliases: ["Alpha, Beta", Gamma]
        summary: |
          Line one
          Line two
        ---

        # Heading

        See [[Note|Alias]], ==highlight==, #project/marklook, #0969da, <hello@example.com>, $E = mc^2$, and malformed math $\\middle x$.

        > [!NOTE]
        > Callout body.

        > Outer
        > > [!TIP]
        > > Nested tip.

        ![A **bold** `code "quoted"` <tag> alt](diagram.png)

        <p>AT&amp;T &mdash; 1 &lt; 2</p>

        <script>alert(1)</script>
        <img src="x" onerror="alert(2)">
        <svg onload="alert(3)"></svg>
        <iframe src="https://evil.example"></iframe>
        <style>body { display: none; }</style>

        [bad](javascript:alert(4))
        """

        let settings = MarkLookSettings(
            showFooter: true,
            showFrontmatter: true,
            lineNumbers: true,
            baseFontSize: 15,
            theme: .github
        )
        let html = MarkLookBridge.renderHTML(markdown: sample, settings: settings)
        let lower = html.lowercased()
        let article = html.components(separatedBy: "<article class=\"ml-doc\">").dropFirst().first ?? ""
        let checks: [(String, Bool)] = [
            ("h1", article.contains("<h1>Heading</h1>")),
            ("wikilink", article.contains("ml-wikilink")),
            ("mark", article.contains("<mark>highlight</mark>")),
            ("obsidian-tag", article.contains("<span class=\"ml-tag\">#project/marklook</span>")),
            ("no-hex-tag", !article.contains("<span class=\"ml-tag\">#0969da</span>")),
            ("email-mailto", article.contains("href=\"mailto:hello@example.com\"")),
            ("fm-tag", article.contains("<span class=\"ml-fm-tag\">obsidian</span>")),
            ("fm-quoted-comma", article.contains("Alpha, Beta, Gamma")),
            ("fm-multiline", article.contains("Line one<br />Line two")),
            ("mathml", article.contains("<math")),
            ("malformed-math-fallback", article.contains("\\middle x")),
            ("raw-html-entities", article.contains("AT&amp;T &mdash; 1 &lt; 2") && !article.contains("&amp;amp;")),
            ("callout-note", article.contains("<blockquote class=\"ml-callout ml-callout-note\">")),
            ("callout-tip", article.contains("<blockquote class=\"ml-callout ml-callout-tip\">")),
            ("img-alt-escaped", article.contains("alt=\"A bold code &quot;quoted&quot; &lt;tag&gt; alt\"")),
            ("csp-header", html.contains("Content-Security-Policy") && html.contains("default-src 'none'")),
            ("no-script", !lower.contains("<script")),
            ("no-onerror", !lower.contains("onerror")),
            ("no-onload", !lower.contains("onload")),
            ("no-svg", !lower.contains("<svg")),
            ("no-iframe", !lower.contains("<iframe")),
            ("no-js-url", !lower.contains("javascript:")),
            ("no-raw-style", !lower.contains("body { display: none")),
        ]

        for (name, ok) in checks where !ok {
            fputs("MarkLook self-test failed on check '\(name)'\n", stderr)
            return 1
        }

        // Verify zero-JS themes
        let paperHTML = MarkLookBridge.renderHTML(
            markdown: "# Paper",
            settings: MarkLookSettings(theme: .paper)
        )
        let contrastHTML = MarkLookBridge.renderHTML(
            markdown: "# Contrast",
            settings: MarkLookSettings(theme: .contrast)
        )
        guard paperHTML.contains("data-theme=\"paper\""),
              paperHTML.contains("#faf7f0"),
              contrastHTML.contains("data-theme=\"contrast\""),
              contrastHTML.contains("#0044cc") else {
            fputs("MarkLook self-test failed: theme CSS assertions did not match\n", stderr)
            return 1
        }

        // Verify 200 KB document renders cleanly
        let chunk = "## Section\n\nText with [[Link]], ==mark==, #swift and `inline`.\n\n```swift\nlet x = 42\n```\n\n"
        let largeDoc = String(repeating: chunk, count: 2400)
        let largeHTML = MarkLookBridge.renderHTML(markdown: largeDoc, settings: settings)
        guard largeHTML.utf8.count > 200_000 else {
            fputs("MarkLook self-test failed: 200 KB document output unexpectedly small\n", stderr)
            return 1
        }

        // Verify SafeFileReader: regular file, symlink-to-regular, directory, FIFO (non-blocking), size limit, UTF-8 truncation
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("marklook-selftest-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        } catch {
            fputs("MarkLook self-test failed: could not create temp dir: \(error)\n", stderr)
            return 1
        }
        defer { try? fm.removeItem(at: tmpDir) }

        let regURL = tmpDir.appendingPathComponent("note.md")
        let linkURL = tmpDir.appendingPathComponent("link.md")
        let fifoURL = tmpDir.appendingPathComponent("pipe.md")
        let utf8URL = tmpDir.appendingPathComponent("utf8.md")
        let sampleData = Data("# Hello".utf8)
        let utf8Data = Data("ab😀cd".utf8) // 'a'(1) 'b'(1) '😀'(4 bytes: 2..5) 'c'(6) 'd'(7)
        do {
            try sampleData.write(to: regURL)
            try fm.createSymbolicLink(at: linkURL, withDestinationURL: regURL)
            try utf8Data.write(to: utf8URL)
        } catch {
            fputs("MarkLook self-test failed: could not stage test files: \(error)\n", stderr)
            return 1
        }
        let mkfifoRC = fifoURL.path.withCString { Darwin.mkfifo($0, 0o600) }
        guard mkfifoRC == 0 else {
            fputs("MarkLook self-test failed: mkfifo failed with errno \(errno)\n", stderr)
            return 1
        }

        guard let regRes = try? SafeFileReader.readRegularFile(at: regURL, maxBytes: 1024, truncateIfLarger: false),
              regRes.data == sampleData, !regRes.truncated else {
            fputs("MarkLook self-test failed: regular file read failed\n", stderr)
            return 1
        }
        guard let linkRes = try? SafeFileReader.readRegularFile(at: linkURL, maxBytes: 1024, truncateIfLarger: false),
              linkRes.data == sampleData, !linkRes.truncated else {
            fputs("MarkLook self-test failed: symlink to regular file read failed\n", stderr)
            return 1
        }
        do {
            _ = try SafeFileReader.readRegularFile(at: tmpDir, maxBytes: 1024, truncateIfLarger: false)
            fputs("MarkLook self-test failed: expected directory read to fail\n", stderr)
            return 1
        } catch SafeFileReadError.isDirectory {
            // expected
        } catch {
            fputs("MarkLook self-test failed: unexpected directory error: \(error)\n", stderr)
            return 1
        }
        do {
            _ = try SafeFileReader.readRegularFile(at: fifoURL, maxBytes: 1024, truncateIfLarger: false)
            fputs("MarkLook self-test failed: expected FIFO read to fail without blocking\n", stderr)
            return 1
        } catch SafeFileReadError.notRegularFile {
            // expected
        } catch {
            fputs("MarkLook self-test failed: unexpected FIFO error: \(error)\n", stderr)
            return 1
        }
        do {
            _ = try SafeFileReader.readRegularFile(at: regURL, maxBytes: 3, truncateIfLarger: false)
            fputs("MarkLook self-test failed: expected oversized file to throw exceedsLimit\n", stderr)
            return 1
        } catch SafeFileReadError.exceedsLimit(maxBytes: 3) {
            // expected
        } catch {
            fputs("MarkLook self-test failed: unexpected limit error: \(error)\n", stderr)
            return 1
        }
        guard let truncRes = try? SafeFileReader.readRegularFile(at: utf8URL, maxBytes: 4, truncateIfLarger: true),
              truncRes.truncated,
              truncRes.data == Data("ab".utf8) else {
            fputs("MarkLook self-test failed: UTF-8 boundary truncation failed\n", stderr)
            return 1
        }

        #if !MARKLOOK_MAS
        // Verify VersionPolicy comparator, literal app_id matching, deployed maintenance schema, canonical path-scoped HTTPS URL allowlist, hard/maintenance blocks, i18n, and fail-open
        let currentOk = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "marklook", min_supported_version: "1.1.0", latest_version: "1.1.6"),
            installedVersion: "1.1.6"
        )
        guard case .allowed(softUpdateVersion: nil, _) = currentOk else {
            fputs("MarkLook self-test failed: expected current version 1.1.6 to be allowed\n", stderr)
            return 1
        }

        let wrongApp = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "other-app", min_supported_version: "9.9.9", latest_version: "9.9.9", maintenance_mode: true),
            installedVersion: "1.1.6"
        )
        let missingApp = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: nil, min_supported_version: "9.9.9", latest_version: "9.9.9", maintenance_mode: true),
            installedVersion: "1.1.6"
        )
        let blankApp = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "   ", min_supported_version: "9.9.9", latest_version: "9.9.9", maintenance_mode: true),
            installedVersion: "1.1.6"
        )
        let upperApp = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "MARKLOOK", min_supported_version: "9.9.9", latest_version: "9.9.9", maintenance_mode: true),
            installedVersion: "1.1.6"
        )
        let paddedApp = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: " marklook ", min_supported_version: "9.9.9", latest_version: "9.9.9", maintenance_mode: true),
            installedVersion: "1.1.6"
        )
        guard wrongApp == nil, missingApp == nil, blankApp == nil, upperApp == nil, paddedApp == nil else {
            fputs("MarkLook self-test failed: expected non-literal app_id policies to be ignored\n", stderr)
            return 1
        }

        let insecureURL = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "marklook", min_supported_version: "1.0.0", latest_version: "1.2.0", store_url_fallback: "http://evil.example/payload"),
            installedVersion: "1.1.6"
        )
        guard case let .allowed(softUpdateVersion: "1.2.0", downloadURL: safeURL) = insecureURL,
              safeURL == MarkLookVersionChecker.defaultDownloadURL else {
            fputs("MarkLook self-test failed: expected insecure store_url_fallback to fall back to default HTTPS URL\n", stderr)
            return 1
        }

        let rejectedURLs = [
            "https://github.com/other/repo/releases/download/v1/bad.dmg",
            "https://smolkapps.com/",
            "https://smolkapps.com/other",
            "https://smolkapps.com/marklook/../other",
            "https://github.com/smolkapps/marklook/../../other/repo",
            "https://smolkapps.com/marklook/%2E%2E/other",
            "https://smolkapps.com/marklook/%2e%2e%2fother",
            "https://smolkapps.com/marklook/%2500",
            "https://smolkapps.com/marklook/x%2500y",
            "https://github.com/smolkapps/marklook/x%252500y",
            "https://smolkapps.com/marklook/./other",
            "https://smolkapps.com:8443/marklook/",
            "https://apps.apple.com/app/id123",
            "https://apps.apple.com/zz/app/id6852961598",
            "https://apps.apple.com/xx/app/marklook/id6852961598",
            "https://apps.apple.com/aa/app/id6852961598",
            "https://user:pass@github.com/smolkapps/marklook",
        ]
        for bad in rejectedURLs {
            let resolved = MarkLookVersionChecker.validatedDownloadURL(bad)
            guard resolved == MarkLookVersionChecker.defaultDownloadURL else {
                fputs("MarkLook self-test failed: unsafe URL '\(bad)' was not rejected (got \(resolved.absoluteString))\n", stderr)
                return 1
            }
        }

        let acceptedURLs = [
            "https://github.com/smolkapps/marklook/releases/download/v1.1.6/MarkLook-1.1.6.dmg",
            "https://smolkapps.com/marklook/",
            "https://smolkapps.com/apps/marklook/",
            "https://apps.apple.com/us/app/marklook/id6852961598",
            "https://apps.apple.com/gb/app/marklook-quick-look/id6852961598?mt=12#info",
        ]
        for good in acceptedURLs {
            let resolved = MarkLookVersionChecker.validatedDownloadURL(good)
            guard resolved.absoluteString == good else {
                fputs("MarkLook self-test failed: valid URL '\(good)' was altered/rejected (got \(resolved.absoluteString))\n", stderr)
                return 1
            }
        }

        // Verify exact deployed API JSON schema (nested maintenance object + download_url)
        let liveShapeMaintOn = """
        {
          "app_id": "marklook",
          "latest_version": "1.1.6",
          "min_supported_version": "1.1.0",
          "blocked_versions": [],
          "maintenance": {
            "enabled": true,
            "title": "Scheduled Maintenance",
            "message": "Update service offline briefly."
          },
          "download_url": "https://github.com/smolkapps/marklook/releases/download/v1.1.6/MarkLook-1.1.6.dmg"
        }
        """
        guard let decodedOn = try? JSONDecoder().decode(MarkLookVersionPolicy.self, from: Data(liveShapeMaintOn.utf8)),
              case let .blocked(
                title: "Scheduled Maintenance",
                message: "Update service offline briefly.",
                downloadURL: maintDL,
                isMaintenance: true
              ) = MarkLookVersionChecker.evaluate(policy: decodedOn, installedVersion: "1.1.6"),
              maintDL.absoluteString == "https://github.com/smolkapps/marklook/releases/download/v1.1.6/MarkLook-1.1.6.dmg" else {
            fputs("MarkLook self-test failed: nested maintenance.enabled=true or download_url did not evaluate properly\n", stderr)
            return 1
        }

        let liveShapeMaintOff = liveShapeMaintOn.replacingOccurrences(of: "\"enabled\": true", with: "\"enabled\": false")
        guard let decodedOff = try? JSONDecoder().decode(MarkLookVersionPolicy.self, from: Data(liveShapeMaintOff.utf8)),
              case let .allowed(softUpdateVersion: nil, downloadURL: allowedDL) = MarkLookVersionChecker.evaluate(policy: decodedOff, installedVersion: "1.1.6"),
              allowedDL.absoluteString == "https://github.com/smolkapps/marklook/releases/download/v1.1.6/MarkLook-1.1.6.dmg" else {
            fputs("MarkLook self-test failed: nested maintenance.enabled=false did not allow current version\n", stderr)
            return 1
        }

        let hardBlock = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "marklook", min_supported_version: "2.0.0", latest_version: "2.0.0"),
            installedVersion: "1.1.4"
        )
        guard case .blocked(_, _, _, isMaintenance: false) = hardBlock else {
            fputs("MarkLook self-test failed: expected min_supported_version 2.0.0 to block 1.1.4\n", stderr)
            return 1
        }

        let explicitBlock = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(app_id: "marklook", min_supported_version: "1.0.0", latest_version: "1.2.0", blocked_versions: ["1.1.4"]),
            installedVersion: "1.1.4"
        )
        guard case .blocked(_, _, _, isMaintenance: false) = explicitBlock else {
            fputs("MarkLook self-test failed: expected blocked_versions to block 1.1.4\n", stderr)
            return 1
        }

        let i18nMaint = MarkLookVersionChecker.evaluate(
            policy: MarkLookVersionPolicy(
                app_id: "marklook",
                min_supported_version: "1.0.0",
                latest_version: "1.1.4",
                maintenance_mode: true,
                i18n: ["ja": ["maintenance_title": "メンテナンス中"]]
            ),
            installedVersion: "1.1.4",
            preferredLocale: "ja"
        )
        guard case .blocked(title: "メンテナンス中", _, _, isMaintenance: true) = i18nMaint else {
            fputs("MarkLook self-test failed: expected localized maintenance_mode override\n", stderr)
            return 1
        }

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResult<Bool>(false)
        Task.detached {
            let res = await MarkLookVersionChecker.checkRemote(url: URL(string: "http://127.0.0.1:1/unreachable.json")!)
            if res == nil {
                box.set(true)
            }
            sem.signal()
        }
        let waitRes = sem.wait(timeout: .now() + 4.5)
        guard waitRes == .success, box.get() else {
            fputs("MarkLook self-test failed: unreachable policy endpoint did not return nil fail-open\n", stderr)
            return 1
        }
        #endif

        #if MARKLOOK_MAS
        let flavor = "mas"
        #else
        let flavor = "direct"
        #endif
        print("MarkLook self-test passed (arch=\(archName), version=\(appCurrentVersion), flavor=\(flavor))")
        return 0
    }
}

struct ContentView: View {
    @State private var showFooter: Bool
    @State private var showFrontmatter: Bool
    @State private var lineNumbers: Bool
    @State private var baseFontSize: Double
    @State private var theme: MarkLookTheme
    #if !MARKLOOK_MAS
    @State private var hasPromptedUpdates: Bool
    @State private var autoCheckUpdates: Bool
    @State private var versionEval: MarkLookVersionEvaluation?
    @State private var updateCheckTask: Task<Void, Never>?
    @State private var updateCheckGen: Int = 0
    #endif

    @State private var openedFileURL: URL?
    @State private var openedMarkdown: String?
    @State private var loadErrorMessage: String?
    @State private var isDropTargeted = false
    @State private var selectionGen: UInt64 = 0

    private static let supportedExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdx", "rmd", "qmd", "mdc", "txt"
    ]

    private static let sampleMarkdown = """
    ---
    title: MarkLook Quick Look Preview
    author: SmolkApps
    tags:
      - obsidian
      - markdown
      - quick-look
    ---

    # MarkLook

    Press **Space** on any `.md`, `.mdx`, `.rmd`, `.qmd`, or `.mdc` file in Finder to preview formatted Markdown. Drop a Markdown file onto this window or press **Cmd+O** to inspect it directly.

    > [!NOTE]
    > Supports GitHub alerts, Obsidian [[Wikilinks]], [[Architecture|aliased links]], ==highlights==, #obsidian/notes, task lists, tables, and native HTML5 math $E = mc^2$.

    $$
    \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}
    $$

    - [x] Offline Rust renderer with zero JavaScript runtime
    - [x] Finder Quick Look preview and page thumbnails
    - [ ] Try switching themes in the sidebar (GitHub, Warm Paper, High Contrast)

    ```swift
    let reply = QLPreviewReply(dataOfContentType: .html, contentSize: size)
    ```

    | Capability | Quick Look | Finder Thumbnails |
    | --- | :---: | :---: |
    | YAML frontmatter & GFM tables | Full card + tables | Headings & body snippet |
    | Obsidian callouts & MathML | Included | Formatted snippet |
    """

    init() {
        let s = MarkLookSettings.load()
        _showFooter = State(initialValue: s.showFooter)
        _showFrontmatter = State(initialValue: s.showFrontmatter)
        _lineNumbers = State(initialValue: s.lineNumbers)
        _baseFontSize = State(initialValue: Double(s.baseFontSize))
        _theme = State(initialValue: s.theme)
        #if !MARKLOOK_MAS
        _hasPromptedUpdates = State(initialValue: MarkLookVersionChecker.hasPromptedForUpdateChecks)
        _autoCheckUpdates = State(initialValue: MarkLookVersionChecker.autoCheckUpdates)
        #endif
    }

    private var isBlocked: Bool {
        #if !MARKLOOK_MAS
        if case .blocked = versionEval { return true }
        #endif
        return false
    }

    private var currentSettings: MarkLookSettings {
        MarkLookSettings(
            showFooter: showFooter,
            showFrontmatter: showFrontmatter,
            lineNumbers: lineNumbers,
            baseFontSize: Int(baseFontSize.rounded()),
            theme: theme
        )
    }

    private var activeMarkdown: String {
        openedMarkdown ?? Self.sampleMarkdown
    }

    private var renderedHTML: String {
        MarkLookBridge.renderHTML(markdown: activeMarkdown, settings: currentSettings)
    }

    var body: some View {
        ZStack {
            HSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("MarkLook")
                                .font(.title2.weight(.semibold))
                            Text("v\(appCurrentVersion) · Quick Look & Thumbnails")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        #if !MARKLOOK_MAS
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
                                        cancelUpdateCheck()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        #endif

                        Form {
                            Picker("Preview theme", selection: $theme) {
                                ForEach(MarkLookTheme.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }

                            Toggle("Show YAML frontmatter", isOn: $showFrontmatter)
                            Toggle("Show code line numbers", isOn: $lineNumbers)
                            Toggle("Show SmolkApps footer", isOn: $showFooter)

                            #if !MARKLOOK_MAS
                            if hasPromptedUpdates {
                                Toggle("Check for updates automatically", isOn: $autoCheckUpdates)
                            }
                            #endif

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
                        .onChange(of: theme) { save() }
                        .onChange(of: showFooter) { save() }
                        .onChange(of: showFrontmatter) { save() }
                        .onChange(of: lineNumbers) { save() }
                        .onChange(of: baseFontSize) { save() }
                        #if !MARKLOOK_MAS
                        .onChange(of: autoCheckUpdates) {
                            MarkLookVersionChecker.autoCheckUpdates = autoCheckUpdates
                            if autoCheckUpdates {
                                runUpdateCheckIfConsented()
                            } else {
                                cancelUpdateCheck()
                            }
                        }
                        #endif

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Quick Look Setup")
                                .font(.footnote.weight(.semibold))
                            Text("Press Space on any Markdown file in Finder. If another Markdown extension renders instead, disable it in Quick Look settings so MarkLook handles .md files.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 8) {
                                Button("Open File…") {
                                    openFilePanel()
                                }
                                Button("Quick Look Settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?QuickLook") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                            }
                            .controlSize(.small)

                            #if !MARKLOOK_MAS
                            if case let .allowed(softUpdateVersion: .some(ver), downloadURL: url) = versionEval {
                                Link("Update available (v\(ver))", destination: url)
                                    .font(.footnote.weight(.medium))
                            }

                            Link("Support SmolkApps on Ko-fi", destination: URL(string: "https://ko-fi.com/msmolkin")!)
                                .font(.footnote)
                            #endif
                        }
                        .padding(.horizontal, 4)
                    }
                    .padding(18)
                }
                .frame(minWidth: 276, idealWidth: 296, maxWidth: 340)

                VStack(spacing: 0) {
                    if let url = openedFileURL {
                        HStack(spacing: 10) {
                            Text(url.lastPathComponent)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Reload") {
                                loadMarkdownFile(url: url)
                            }
                            .controlSize(.small)
                            Button("Sample") {
                                resetToSample()
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(nsColor: .windowBackgroundColor))
                        Divider()
                    }

                    if let err = loadErrorMessage {
                        HStack(spacing: 8) {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                            Spacer()
                            Button("Dismiss") {
                                loadErrorMessage = nil
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.08))
                        Divider()
                    }

                    HTMLPreviewView(html: renderedHTML)
                        .overlay {
                            if isDropTargeted && !isBlocked {
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.accentColor, lineWidth: 2)
                                    .background(Color.accentColor.opacity(0.08))
                                    .overlay(
                                        Text("Drop Markdown file to preview")
                                            .font(.headline)
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 10)
                                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                    )
                                    .padding(10)
                            }
                        }
                }
                .frame(minWidth: 480)
            }
            .disabled(isBlocked)
            .allowsHitTesting(!isBlocked)

            #if !MARKLOOK_MAS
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
            #endif
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard !isBlocked else { return false }
            return handleFileDrop(providers: providers)
        }
        .onOpenURL { url in
            guard !isBlocked else { return }
            if url.isFileURL {
                loadMarkdownFile(url: url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .markLookOpenFile)) { _ in
            guard !isBlocked else { return }
            openFilePanel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .markLookReloadFile)) { _ in
            guard !isBlocked else { return }
            if let url = openedFileURL {
                loadMarkdownFile(url: url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .markLookResetSample)) { _ in
            guard !isBlocked else { return }
            resetToSample()
        }
        #if !MARKLOOK_MAS
        .task {
            runUpdateCheckIfConsented()
        }
        #endif
    }

    private func save() {
        currentSettings.save()
    }

    private func openFilePanel() {
        guard !isBlocked else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Open Markdown File"
        var types: [UTType] = [.plainText]
        for ext in Self.supportedExtensions {
            if let ut = UTType(filenameExtension: ext) {
                types.append(ut)
            }
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            loadMarkdownFile(url: url)
        }
    }

    private func resetToSample() {
        selectionGen &+= 1
        openedFileURL = nil
        openedMarkdown = nil
        loadErrorMessage = nil
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        guard !isBlocked else { return false }
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        selectionGen &+= 1
        let gen = selectionGen
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let fileURL = url, fileURL.isFileURL else { return }
            DispatchQueue.main.async {
                guard !isBlocked, gen == selectionGen else { return }
                loadMarkdownFile(url: fileURL, expectedGeneration: gen)
            }
        }
        return true
    }

    private func loadMarkdownFile(url: URL, expectedGeneration: UInt64? = nil) {
        guard !isBlocked else { return }
        if let expectedGeneration {
            guard expectedGeneration == selectionGen else { return }
        } else {
            selectionGen &+= 1
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let maxBytes = 10 * 1024 * 1024
        do {
            let result = try SafeFileReader.readRegularFile(
                at: url,
                maxBytes: maxBytes,
                truncateIfLarger: false
            )
            openedMarkdown = String(decoding: result.data, as: UTF8.self)
            openedFileURL = url
            loadErrorMessage = nil
        } catch let err as SafeFileReadError {
            loadErrorMessage = err.errorDescription
        } catch {
            loadErrorMessage = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    #if !MARKLOOK_MAS
    private func cancelUpdateCheck() {
        updateCheckGen += 1
        updateCheckTask?.cancel()
        updateCheckTask = nil
    }

    private func runUpdateCheckIfConsented() {
        guard hasPromptedUpdates && autoCheckUpdates else { return }
        updateCheckGen += 1
        let gen = updateCheckGen
        updateCheckTask?.cancel()
        #if DEBUG
        let overrideURL = ProcessInfo.processInfo.environment["MARKLOOK_VERSION_POLICY_URL"].flatMap(URL.init(string:))
        let url = overrideURL ?? MarkLookVersionChecker.defaultPolicyURL
        #else
        let url = MarkLookVersionChecker.defaultPolicyURL
        #endif
        updateCheckTask = Task {
            let result = await MarkLookVersionChecker.checkRemote(url: url)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard gen == updateCheckGen, autoCheckUpdates else { return }
                // Preserve existing state (especially .blocked) on transient nil errors
                if let result {
                    versionEval = result
                }
            }
        }
    }
    #endif
}

struct HTMLPreviewView: NSViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.setValue(false, forKey: "drawsBackground")
        return wv
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        webView.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .other,
               let url = navigationAction.request.url,
               url.scheme?.lowercased() == "about" {
                decisionHandler(.allow)
                return
            }
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               ["https", "http", "mailto"].contains(scheme) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.cancel)
        }
    }
}
