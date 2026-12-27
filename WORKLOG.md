# MarkLook Worklog

## Goal
1. Fix broken `.md` Quick Look previews on macOS (`MBP.local`) that had reverted to plain text.
2. Disable the `QLMarkdown` SBAREX donate footer.
3. Build a clean-room, significantly faster and more capable SmolkApps replacement (**MarkLook**, `org.smolkin.marklook`) with `SmolkApps` + `ko-fi.com/msmolkin` attribution for public distribution, push to `smolkapps/marklook`, and hand off to a T3 Code project on `macstudio` for live publishing.

## Actions & Verified Results
- **2026-12-27 (MBP.local):**
  - Diagnosed broken `.md` Quick Look previews: Homebrew Cask updated `QLMarkdown.app` to `1.5.7` on `2026-10-08` with `com.apple.quarantine` set; `pluginkit` unregistered `org.sbarex.QLMarkdown.QLExtension`.
  - Unquarantined `QLMarkdown.app`, re-registered via `lsregister` + `pluginkit`, and disabled its footer (`about = false` in `group.org.sbarex.qlmarkdown`).
  - Benchmarked `QLMarkdown` 1.5.7: 63 MB bundle, 220.7 ms (38 B) / 828.8 ms (100 KB), no `QLThumbnailProvider`, fails Obsidian `[[Wikilinks]]` and `==highlights==`.
  - Built `marklook-core` (Rust `pulldown-cmark` 0.13 + `latex2mathml` + fast single-pass syntax highlighter): 7/7 unit tests passing, 698 KB CLI, **13.2×–44.9× faster** than `qlmarkdown_cli` (16.7 ms small / 18.5 ms 100 KB).
  - Built native macOS `MarkLook.app` (4.6 MB total) with `MarkLookPreview.appex` (1.9 MB, `QLPreviewProvider` data-based HTML) and `MarkLookThumbnail.appex` (88 KB, `QLThumbnailProvider`).
  - Installed `/Applications/MarkLook.app` on `MBP.local`, enabled both extensions via `pluginkit`, disabled `org.sbarex.QLMarkdown.QLExtension`, and verified live `MarkLookPreview` (2.2 MB RSS, 40 ms launch) and live `MarkLookThumbnail` PNG via `QLThumbnailGenerator`.

## Next Steps (Live Publishing on `macstudio`)
1. Add universal (`arm64` + `x86_64`) build support in `macos/build.sh` and create a proper `AppIcon.icns`.
2. Build, sign with Developer ID Application (`4R42A425CK`), and notarize `MarkLook.app` + DMG on `macstudio`.
3. Create GitHub Release (`v1.0.0`) on `smolkapps/marklook` with notarized DMG + SHA256 + Homebrew Cask formula.
4. Publish landing page / SmolkApps portfolio entry and update `STATUS.md` in `smolkapps/new-app-publisher-agent`.
