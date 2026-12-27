# MarkLook

Fast, native macOS Quick Look **Preview** and **Thumbnail** extensions for Markdown files, built by **SmolkApps**.

## Why MarkLook

- **10–45× faster rendering** than Lua/MathJax-based Quick Look plugins (`pulldown-cmark` + native Rust single-pass syntax highlighter + native HTML5 MathML via `latex2mathml`, zero JavaScript runtime).
- **4.6 MB total app bundle** (`1.9 MB` Preview extension, `88 KB` Thumbnail extension, `698 KB` CLI).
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
| App bundle size | 63 MB | 4.6 MB | **13.7× smaller** |
| CLI binary size | 12.8 MB | 698 KB | **18.3× smaller** |
| Finder Thumbnails (`QLThumbnailProvider`) | Not included | Included | — |

## Build

Requires Rust (`cargo`) and Xcode Command Line Tools (`swiftc`, `codesign`).

```bash
./macos/build.sh
```

Output: `build/MarkLook.app` (contains `MarkLookPreview.appex`, `MarkLookThumbnail.appex`, and `Contents/Resources/marklook-cli`).

## Support

Built by **SmolkApps**. Support development at [ko-fi.com/msmolkin](https://ko-fi.com/msmolkin).

## License

MIT — see [LICENSE](LICENSE).
