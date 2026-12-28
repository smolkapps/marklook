# MarkLook

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 14.0+ Universal](https://img.shields.io/badge/macOS-14.0%2B%20Universal%20(arm64%20%2B%20x86__64)-black.svg)](https://github.com/smolkapps/marklook/releases/latest)
[![Zero JavaScript](https://img.shields.io/badge/Renderer-Rust%20%2B%20HTML5%20MathML%20(Zero%20JS)-0969da.svg)](https://smolkapps.com/marklook/)

Fast, native macOS Quick Look **Preview** (`QLPreviewProvider`) and **Finder Thumbnail** (`QLThumbnailProvider`) extensions for Markdown files — written in Rust and Swift with zero JavaScript, strict HTML sanitization, Obsidian vault support, and native HTML5 MathML.

**Website & setup guide:** [smolkapps.com/marklook](https://smolkapps.com/marklook/) · **Latest release:** [v1.1.6](https://github.com/smolkapps/marklook/releases/latest)

<p align="center">
  <img src="docs/screenshots/marklook-demo.gif" alt="MarkLook macOS Quick Look Markdown preview walkthrough across Light, Dark, and Warm Paper themes plus Finder thumbnails" width="800" />
</p>

## Screenshots

| System Light | System Dark |
|---|---|
| ![MarkLook Quick Look Light preview showing YAML frontmatter, Obsidian wikilinks, highlights, tags, callouts, native MathML, and syntax-highlighted Rust code](docs/screenshots/preview-light.png) | ![MarkLook Quick Look Dark preview adapting automatically to macOS Dark Mode](docs/screenshots/preview-dark.png) |

| Warm Paper + Line Numbers | CoreGraphics Finder Thumbnails (672 KB Universal) |
|---|---|
| ![MarkLook Warm Paper theme with optional code line numbers](docs/screenshots/preview-paper.png) | ![Finder Icon View showcase displaying real CoreGraphics Markdown thumbnails rendered by MarkLookThumbnail.appex in System Light and Warm Paper themes](docs/screenshots/finder-thumbnails.png) |

## Install

### Homebrew Cask

```bash
brew install --cask smolkapps/tap/marklook
```

### Direct Download (Signed & Double-Notarized Universal DMG)

1. Download **`MarkLook-1.1.6.dmg`** (`3.5 MiB` / `3,671,072` bytes) from [GitHub Releases](https://github.com/smolkapps/marklook/releases/latest) (`arm64` + `x86_64` Universal, macOS 14.0 Sonoma or later, Apple Developer ID signed, double-notarized, and stapled).
2. Drag **`MarkLook.app`** into **`/Applications`**.
3. Open **`MarkLook.app`** once so macOS registers both extensions (you can also open or drag-and-drop any `.md` file straight into the host window and switch themes).
4. Select any Markdown file in Finder and press **Space**.

> **Verify signature & checksum before opening:**
> ```bash
> shasum -a 256 MarkLook-1.1.6.dmg
> # Expected v1.1.6 SHA-256: 2beb75fefd398f00d969b8bc5e40870fdd64236542738ab53ca89d352dd013a3
> spctl -a -vvv -t open --context context:primary-signature MarkLook-1.1.6.dmg
> xcrun stapler validate MarkLook-1.1.6.dmg
> ```

If another Markdown Quick Look plugin is installed, choose extension priority in **System Settings → General → Login Items & Extensions → Quick Look**, or run:

```bash
qlmanage -r && qlmanage -r cache
```

## What's New in v1.1.6

- **Panic-isolated LaTeX MathML & FFI boundary:** Wraps `latex2mathml` and the C FFI entry point in `std::panic::catch_unwind` with an `8 KiB` math input cap so unsupported LaTeX macros (such as `\middle`) gracefully fall back to escaped source code instead of terminating Quick Look or `MarkLook.app`.
- **Linear-time adversarial hardening & bounded Quick Look reads:** Enforces `O(N)` scanning across the HTML sanitizer (`16 KiB` tag-scan cap, bounded entity decode), bare-URL autolinker, and `QLPreviewProvider` (`2 MiB` bounded read with UTF-8 boundary alignment and a truncation notice).
- **Cleaner HTML & syntax rendering:** Prevents double-escaping HTML entities (`&mdash;`, `&amp;`, `&#8212;`) in raw HTML text, enforces non-nested, balanced `<a>` anchors across raw HTML, Markdown links, dropped HTML elements (`<script>`, `<style>`, `<iframe>`, `<svg>`), footnotes, and block boundaries, stops bare-URL authority scans cleanly at host delimiters, adds `mailto:` prefixes to email autolinks, balances multiline token `<span>` tags when `--line-numbers` is enabled, and handles quoted commas in inline YAML frontmatter lists.
- **Hardened host app & opt-in update policy:** Opens `http:`/`https:`/`mailto:` links clicked in the in-app preview via `NSWorkspace` while blocking unexpected navigations, validates opened file descriptors (`O_NONBLOCK` + `fstat` regular-file check, rejecting directories, FIFOs, and special files without blocking while following symlinks only to regular files) with a `10 MiB` cap and generation-guarded drag-and-drop/reset handling, validates opt-in `VersionPolicy` responses (literal `app_id == "marklook"`, deployed `maintenance.enabled` and `download_url` schema, canonical path-scoped HTTPS download allowlist (rejecting dot-segments, multi-encoded traversal/NUL/control bytes, custom ports, bare site root, and non-ISO or unrelated Apple Store paths), and active-block preservation across transient errors), and provides a clean `MAS=1` build configuration.
- **Strict HTML allowlist sanitizer + Content-Security-Policy:** Strips `<script>`, `<style>`, `<iframe>`, `<svg>`, `<object>`, `<embed>`, event-handler attributes (`on*`), and `javascript:` / `vbscript:` / unsafe `data:` URLs, paired with `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none';">` (blocking scripts and remote tracking pixels) and `allowsContentJavaScript = false`.
- **3 built-in zero-JS themes + interactive host app:** Switch between **GitHub**, **Warm Paper**, and **High Contrast** (persisted via App Group `4R42A425CK.org.smolkin.marklook`), open real `.md` files with `Cmd+O` or drag-and-drop, and jump directly to Quick Look settings in System Settings.
- **Expanded file extensions & decoupled 672 KB Thumbnail extension:** Supports `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdx`, `.rmd`, `.qmd`, and `.mdc` (Cursor rules), with `MarkLookThumbnail.appex` drawing formatted pages directly via CoreGraphics without linking the Rust core.

## Benchmarks (Reproducible)

Run the exact benchmark yourself on your Mac:

```bash
./scripts/benchmark.sh
```

Measured on **macOS 27.0 (Apple M5 Max, `arm64`)**, median of 10 runs after 1 warmup run, using the signed Universal `marklook-cli` (`v1.1.6`, `1,631,344` bytes) from `MarkLook.app`:

| Workload | Input Size | Median Render | Min Render | Throughput |
|---|---:|---:|---:|---:|
| Small note | 34 B | **2.3 ms** | 2.0 ms | — |
| Feature probe (frontmatter, callouts, math, code) | 918 B | **2.4 ms** | 2.2 ms | — |
| Large spec (400 code blocks) | 67,889 B | **2.9 ms** | 2.7 ms | **22.3 MiB/s** |
| Extra-large spec (800 code blocks) | 123,503 B | **3.5 ms** | 3.2 ms | **33.7 MiB/s** |

### Bundle Footprint (Signed & Notarized Universal `arm64` + `x86_64`)

| Component | Size |
|---|---:|
| `MarkLook-1.1.6.dmg` (ULMO compressed, double-notarized) | **3.5 MiB** (`3,671,072` bytes) |
| `MarkLook.app` (installed Universal bundle) | **10.4 MiB** (`10,680` KB) |
| `MarkLookPreview.appex` (Rust + Swift Quick Look preview) | **3.85 MiB** (`3,944` KB) |
| `MarkLookThumbnail.appex` (CoreGraphics Finder thumbnails) | **672 KB** (`0.66 MiB`) |
| `marklook-cli` (Universal command-line renderer) | **1.56 MiB** (`1,631,344` bytes) |

## Supported Syntax & Extensions

- **File extensions:** `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdx`, `.rmd`, `.qmd`, `.mdc`
- **GitHub Flavored Markdown:** Tables, task lists, strikethrough, footnotes, bare-URL and `mailto:` autolinks, fenced code blocks with native single-pass Rust syntax highlighting (Rust, Swift, Go, Python, JS/TS, C/C++, Java, Kotlin, C#, Zig, Ruby, PHP, SQL, JSON, YAML, TOML, HTML/XML/CSS, Bash/Zsh, Diff)
- **Obsidian Vaults:** YAML frontmatter tables (including multi-line values and quote-aware tag lists), `[[Wikilinks]]`, `[[Page|Alias]]`, `==highlights==`, `#tags`, nested GitHub Alerts (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`), and Obsidian callouts (`[!INFO]`, `[!TODO]`, `[!SUCCESS]`, `[!QUESTION]`, `[!FAILURE]`, `[!BUG]`, `[!EXAMPLE]`, `[!QUOTE]`)
- **Math:** Inline `$...$` and display `$$...$$` LaTeX compiled offline to native HTML5 `<math>` (MathML) via panic-isolated `latex2mathml`
- **Privacy:** Both sandboxed Quick Look Preview and Finder Thumbnail extensions have zero network entitlements and make zero network requests, and the bundled Hardened Runtime `marklook-cli` runs completely offline. The direct-download host `MarkLook.app` prompts on first launch before enabling optional read-only version checks against `https://smolkapps.com/api/versions/marklook.json` — no telemetry, no analytics, no document uploads. See [Privacy Policy](https://smolkapps.com/marklook/privacy/).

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
# Run Rust unit, panic-isolation, O(N) adversarial, and HTML sanitizer tests
cargo test --manifest-path core/Cargo.toml

# Build Universal (arm64 + x86_64) app bundle -> build/MarkLook.app
./macos/build.sh

# Run Swift + FFI host self-test
./build/MarkLook.app/Contents/MacOS/MarkLook --self-test

# Package compressed ULMO DMG -> build/MarkLook-1.1.6.dmg
./macos/package_dmg.sh

# Run reproducible benchmarks
./scripts/benchmark.sh
```

Output: `build/MarkLook.app` containing `MarkLookPreview.appex`, `MarkLookThumbnail.appex`, and `Contents/Resources/marklook-cli`.

## Support & License

- **Website & troubleshooting:** [smolkapps.com/marklook/support](https://smolkapps.com/marklook/support/)
- **Optional support:** [ko-fi.com/msmolkin](https://ko-fi.com/msmolkin)
- **License:** MIT — see [LICENSE](LICENSE).
