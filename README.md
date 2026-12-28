# MarkLook

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 14.0+ Universal](https://img.shields.io/badge/macOS-14.0%2B%20Universal%20(arm64%20%2B%20x86__64)-black.svg)](https://github.com/smolkapps/marklook/releases/latest)
[![Zero JavaScript](https://img.shields.io/badge/Renderer-Rust%20%2B%20HTML5%20MathML%20(Zero%20JS)-0969da.svg)](https://smolkapps.com/marklook/)

Fast, native macOS Quick Look **Preview** (`QLPreviewProvider`) and **Finder Thumbnail** (`QLThumbnailProvider`) extensions for Markdown files — written in Rust and Swift with zero JavaScript, strict HTML sanitization, Obsidian vault support, and native HTML5 MathML.

**Website & setup guide:** [smolkapps.com/marklook](https://smolkapps.com/marklook/) · **Latest release:** [v1.1.0](https://github.com/smolkapps/marklook/releases/latest)

<p align="center">
  <img src="docs/screenshots/marklook-demo.gif" alt="MarkLook macOS Quick Look Markdown preview walkthrough across Light, Dark, and Warm Paper themes plus Finder thumbnails" width="800" />
</p>

## Screenshots

| System Light | System Dark |
|---|---|
| ![MarkLook Quick Look Light preview showing YAML frontmatter, Obsidian wikilinks, highlights, tags, callouts, native MathML, and syntax-highlighted Rust code](docs/screenshots/preview-light.png) | ![MarkLook Quick Look Dark preview adapting automatically to macOS Dark Mode](docs/screenshots/preview-dark.png) |

| Warm Paper + Line Numbers | CoreGraphics Finder Thumbnails (632 KB Universal) |
|---|---|
| ![MarkLook Warm Paper theme with optional code line numbers](docs/screenshots/preview-paper.png) | ![MarkLook Finder Thumbnails rendering formatted pages in Light, Dark, and Warm Paper themes](docs/screenshots/finder-thumbnails.png) |

## Install

### Homebrew Cask

```bash
brew install --cask smolkapps/tap/marklook
```

### Direct Download (Signed & Double-Notarized Universal DMG)

1. Download **`MarkLook-1.1.0.dmg`** (`3.4 MiB` / `3,569,861` bytes) from [GitHub Releases](https://github.com/smolkapps/marklook/releases/latest) (`arm64` + `x86_64` Universal, macOS 14.0 Sonoma or later, Apple Developer ID signed, double-notarized, and stapled).
2. Drag **`MarkLook.app`** into **`/Applications`**.
3. Open **`MarkLook.app`** once so macOS registers both extensions (you can also open or drag-and-drop any `.md` file straight into the host window and switch themes).
4. Select any Markdown file in Finder and press **Space**.

> **Verify signature & checksum before opening:**
> ```bash
> shasum -a 256 MarkLook-1.1.0.dmg
> # Expected v1.1.0 SHA-256: 0ac121e96cdc3da7b284e7f9af9f53503b44aad9ef231d516527639c892f35f6
> spctl -a -vvv -t open --context context:primary-signature MarkLook-1.1.0.dmg
> xcrun stapler validate MarkLook-1.1.0.dmg
> ```

If another Markdown Quick Look plugin is installed, choose extension priority in **System Settings → General → Login Items & Extensions → Quick Look**, or run:

```bash
qlmanage -r && qlmanage -r cache
```

## What's New in v1.1.0

- **Strict HTML allowlist sanitizer + Content-Security-Policy:** Replaces substring filtering with a state-machine HTML sanitizer (`core/src/sanitize.rs`) that strips `<script>`, `<style>`, `<iframe>`, `<svg>`, `<object>`, `<embed>`, event-handler attributes (`on*`), `javascript:` / `vbscript:` / `data:` URLs, and embeds a strict `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none';">` header alongside `WKWebViewConfiguration.defaultWebpagePreferences.allowsContentJavaScript = false`.
- **Safe image `alt` escaping:** Nested inline formatting inside Markdown image alt text is buffered and HTML-escaped cleanly instead of emitting broken markup inside `alt="..."`.
- **Richer Obsidian + GFM support:** Multi-line and list YAML frontmatter, nested GitHub Alerts & Obsidian callouts (`> > [!TIP]`), Obsidian `#tags` pills, `[[Wikilinks]]`, `[[Page|Alias]]`, `==highlights==`, bare-URL autolinks, and CJK/RTL/Unicode logical CSS.
- **3 built-in zero-JS themes + interactive host app:** Switch between **GitHub**, **Warm Paper**, and **High Contrast** (persisted via App Group `4R42A425CK.org.smolkin.marklook`), open real `.md` files with `Cmd+O` or drag-and-drop, and inspect Quick Look extension registration status directly in `MarkLook.app`.
- **Expanded file extensions:** `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdx`, `.rmd`, `.qmd`, and `.mdc` (Cursor rules).
- **Decoupled 632 KB Universal Finder Thumbnail extension:** `MarkLookThumbnail.appex` renders formatted pages with native CoreGraphics without linking the Rust engine, staying well inside macOS Quick Look thumbnail memory budgets.

## Benchmarks (Reproducible)

Run the exact benchmark yourself on your Mac:

```bash
./scripts/benchmark.sh
```

Measured on **macOS 27.0 (Apple M5 Max, `arm64`)**, median of 10 runs after 1 warmup run, using the signed Universal `marklook-cli` (`v1.1.0`, `1,565,552` bytes) from `MarkLook.app`:

| Workload | Input Size | Median Render | Min Render | Throughput |
|---|---:|---:|---:|---:|
| Small note | 34 B | **2.3 ms** | 2.1 ms | — |
| Feature probe (frontmatter, callouts, math, code) | 918 B | **2.5 ms** | 2.4 ms | — |
| Large spec (400 code blocks) | 67,889 B | **3.0 ms** | 2.7 ms | **21.9 MiB/s** |
| Extra-large spec (800 code blocks) | 123,503 B | **3.3 ms** | 3.2 ms | **36.0 MiB/s** |

### Bundle Footprint (Signed & Notarized Universal `arm64` + `x86_64`)

| Component | Size |
|---|---:|
| `MarkLook-1.1.0.dmg` (ULMO compressed, double-notarized) | **3.4 MiB** (`3,569,861` bytes) |
| `MarkLook.app` (installed Universal bundle) | **9.9 MiB** (`10,176` KB) |
| `MarkLookPreview.appex` (Rust + Swift Quick Look preview) | **3.71 MiB** (`3,796` KB) |
| `MarkLookThumbnail.appex` (CoreGraphics Finder thumbnails) | **632 KB** (`0.62 MiB`) |
| `marklook-cli` (Universal command-line renderer) | **1.49 MiB** (`1,565,552` bytes) |

## Supported Syntax & Extensions

- **File extensions:** `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdx`, `.rmd`, `.qmd`, `.mdc`
- **GitHub Flavored Markdown:** Tables, task lists, strikethrough, footnotes, bare-URL autolinks, fenced code blocks with native single-pass Rust syntax highlighting (Rust, Swift, Go, Python, JS/TS, C/C++, Java, Kotlin, SQL, JSON, YAML, TOML, HTML/CSS, Bash/Zsh, Markdown, Diff)
- **Obsidian Vaults:** YAML frontmatter tables (including multi-line values and tag lists), `[[Wikilinks]]`, `[[Page|Alias]]`, `==highlights==`, `#tags`, nested GitHub Alerts (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`), and Obsidian callouts (`[!INFO]`, `[!TODO]`, `[!SUCCESS]`, `[!QUESTION]`, `[!FAILURE]`, `[!BUG]`, `[!EXAMPLE]`, `[!QUOTE]`)
- **Math:** Inline `$...$` and display `$$...$$` LaTeX compiled offline to native HTML5 `<math>` (MathML) via `latex2mathml`
- **Privacy:** Quick Look Preview and Finder Thumbnail extensions have zero network entitlements and make zero network requests. The host `MarkLook.app` optionally checks `https://smolkapps.com/api/versions/marklook.json` on launch for version updates — no telemetry, no analytics, no document uploads. See [Privacy Policy](https://smolkapps.com/marklook/privacy/).

## CLI Usage

`MarkLook.app` bundles a standalone Universal CLI at `/Applications/MarkLook.app/Contents/Resources/marklook-cli`:

```bash
marklook-cli README.md > preview.html
marklook-cli --theme paper --line-numbers --font-size 16 notes.md > notes.html
marklook-cli --version
```

## Build & Test from Source

Requires Rust (`cargo` with `aarch64-apple-darwin` and `x86_64-apple-darwin` targets) and Xcode Command Line Tools (`swiftc`, `codesign`).

```bash
# Run Rust unit + security sanitizer tests
cargo test --manifest-path core/Cargo.toml

# Build Universal (arm64 + x86_64) app bundle -> build/MarkLook.app
./macos/build.sh

# Run Swift + FFI host self-test
./build/MarkLook.app/Contents/MacOS/MarkLook --self-test

# Package compressed ULMO DMG -> build/MarkLook-1.1.0.dmg
./macos/package_dmg.sh

# Run reproducible benchmarks
./scripts/benchmark.sh
```

Output: `build/MarkLook.app` containing `MarkLookPreview.appex`, `MarkLookThumbnail.appex`, and `Contents/Resources/marklook-cli`.

## Support & License

- **Website & troubleshooting:** [smolkapps.com/marklook/support](https://smolkapps.com/marklook/support/)
- **Optional support:** [ko-fi.com/msmolkin](https://ko-fi.com/msmolkin)
- **License:** MIT — see [LICENSE](LICENSE).
