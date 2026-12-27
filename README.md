# MarkLook

Fast, native macOS Quick Look **Preview** and **Thumbnail** extensions for Markdown files, built by **SmolkApps**.

## Install

### Homebrew Cask

```bash
brew install --cask smolkapps/tap/marklook
```

### Direct Download (Notarized Universal DMG)

1. Download **`MarkLook-1.0.0.dmg`** from [GitHub Releases](https://github.com/smolkapps/marklook/releases/latest) (`arm64` + `x86_64` Universal, macOS 14.0 Sonoma or later, Apple Developer ID signed & notarized).
2. Drag **`MarkLook.app`** into **`/Applications`**.
3. Open **`MarkLook.app`** once so macOS registers the Quick Look Preview and Finder Thumbnail extensions, then press **Space** on any `.md` file in Finder.

If another Markdown Quick Look plugin (such as QLMarkdown) is installed, manage extension priority in **System Settings → General → Login Items & Extensions → Quick Look**.

## Why MarkLook

- **10–45× faster rendering** than Lua/MathJax-based Quick Look plugins (`pulldown-cmark` + native Rust single-pass syntax highlighter + native HTML5 MathML via `latex2mathml`, zero JavaScript runtime).
- **Compact Universal bundle** (Apple Silicon `arm64` + Intel `x86_64`, zero external runtimes, 100% offline Quick Look & Thumbnail extensions).
- **Finder Thumbnails included** (`QLThumbnailProvider`): renders formatted Markdown pages in Finder icons, Column View, and Gallery View instead of raw plain text.
- **Obsidian + GitHub Flavored Markdown**:
  - YAML frontmatter rendered as a compact metadata table
  - Obsidian `[[Wikilinks]]`, `[[Page|Alias]]`, and `==highlights==`
  - GitHub Alerts (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`) and Obsidian callouts (`[!INFO]`, `[!TODO]`, `[!SUCCESS]`, `[!QUESTION]`, `[!FAILURE]`, `[!BUG]`, `[!EXAMPLE]`, `[!QUOTE]`)
  - Native LaTeX math (`$...$` and `$$...$$`) compiled directly to HTML5 `<math>` (MathML) with zero JavaScript
  - Automatic Light & Dark mode (`prefers-color-scheme`)
  - Configurable SmolkApps footer (`ko-fi.com/msmolkin`), frontmatter table, code line numbers, and base font size

## Benchmarks (macOS 15.7.9, CLI end-to-end median of 5 runs)

| Workload | QLMarkdown 1.5.7 | MarkLook 1.0.0 | Speedup |
|---|---:|---:|---:|
| Small (38 B) | 220.7 ms | 16.7 ms | **13.2×** |
| Feature probe (663 B) | 191.3 ms | 18.5 ms | **10.4×** |
| Large (100 KB, 400 code blocks) | 828.8 ms | 18.5 ms | **44.9×** |
| Single-arch app bundle size | 63 MB | 4.6 MB | **13.7× smaller** |
| Single-arch CLI binary size | 12.8 MB | 698 KB | **18.3× smaller** |
| Finder Thumbnails (`QLThumbnailProvider`) | Not included | Included | — |

## Build from Source

Requires Rust (`cargo` with `aarch64-apple-darwin` and `x86_64-apple-darwin` targets) and Xcode Command Line Tools (`swiftc`, `codesign`).

```bash
# Universal (arm64 + x86_64) build -> build/MarkLook.app
./macos/build.sh

# Native single-architecture dev build
UNIVERSAL=0 ./macos/build.sh

# Package compressed DMG -> build/MarkLook-1.0.0.dmg
./macos/package_dmg.sh
```

Output: `build/MarkLook.app` (contains `MarkLookPreview.appex`, `MarkLookThumbnail.appex`, and `Contents/Resources/marklook-cli`).

## Support

Built by **SmolkApps**. Support development at [ko-fi.com/msmolkin](https://ko-fi.com/msmolkin).

## License

MIT — see [LICENSE](LICENSE).
