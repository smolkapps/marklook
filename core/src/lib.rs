pub mod highlight;
pub mod render;
pub mod sanitize;

use render::{render_document, RenderConfig};
use std::slice;

/// C FFI entry point: renders UTF-8 Markdown bytes into a complete UTF-8 HTML document.
/// Catches any unexpected panic so unwinding never crosses the `extern "C"` boundary.
#[no_mangle]
pub unsafe extern "C" fn marklook_render_html(
    input_ptr: *const u8,
    input_len: usize,
    flags: u32,
    base_font_size: u16,
    out_len: *mut usize,
) -> *mut u8 {
    let res = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let cfg = RenderConfig::from_flags(flags, base_font_size);
        if input_ptr.is_null() || input_len == 0 {
            return render_document("", cfg);
        }
        let bytes = slice::from_raw_parts(input_ptr, input_len);
        match std::str::from_utf8(bytes) {
            Ok(s) => render_document(s, cfg),
            Err(_) => {
                let owned = String::from_utf8_lossy(bytes).into_owned();
                render_document(&owned, cfg)
            }
        }
    }));

    let html = res.unwrap_or_else(|_| {
        String::from(
            "<!DOCTYPE html><html><head><meta charset=\"utf-8\" /><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none';\" /></head><body><p>Preview unavailable.</p></body></html>\n",
        )
    });
    into_raw_buf(html, out_len)
}

unsafe fn into_raw_buf(html: String, out_len: *mut usize) -> *mut u8 {
    let mut bytes = html.into_bytes().into_boxed_slice();
    let len = bytes.len();
    let ptr = bytes.as_mut_ptr();
    std::mem::forget(bytes);
    if !out_len.is_null() {
        *out_len = len;
    }
    ptr
}

/// Frees a buffer previously returned by `marklook_render_html`.
#[no_mangle]
pub unsafe extern "C" fn marklook_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        let _ = Box::from_raw(slice::from_raw_parts_mut(ptr, len));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use render::{
        FLAG_LINE_NUMBERS, FLAG_SHOW_FOOTER, FLAG_SHOW_FRONTMATTER, THEME_CONTRAST, THEME_GITHUB,
        THEME_PAPER,
    };

    #[test]
    fn renders_obsidian_wikilinks_and_highlights() {
        let md = "See [[Design Doc]] and [[Design Doc|the spec]] with ==key point==.";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("class=\"ml-wikilink\""));
        assert!(html.contains(">Design Doc</span>"));
        assert!(html.contains(">the spec</span>"));
        assert!(html.contains("<mark>key point</mark>"));
    }

    #[test]
    fn renders_native_mathml_without_js() {
        let md = "Inline $E = mc^2$ and block:\n\n$$\n\\frac{a}{b}\n$$\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("<math"));
        assert!(html.contains("<mfrac>"));
        assert!(!html.contains("<script"));
        assert!(html.contains("Content-Security-Policy"));
        assert!(html.contains("default-src 'none'"));
    }

    #[test]
    fn renders_yaml_frontmatter_edge_cases() {
        let md = r#"---
# comment ignored
title: "Hello: World"
tags:
  - obsidian
  - quick-look
aliases: [Alpha, "Beta Note"]
description: |
  First summary line
  Second summary line
summary: >
  Folded line one
  folded line two
---

# Heading
"#;
        let with_fm = render_document(md, RenderConfig::default());
        assert!(with_fm.contains("class=\"ml-frontmatter\""));
        assert!(with_fm.contains("<th>title</th><td>Hello: World</td>"));
        assert!(with_fm.contains("<span class=\"ml-fm-tag\">obsidian</span>"));
        assert!(with_fm.contains("<span class=\"ml-fm-tag\">quick-look</span>"));
        assert!(with_fm.contains("<th>aliases</th><td>Alpha, Beta Note</td>"));
        assert!(with_fm.contains("First summary line<br />Second summary line"));
        assert!(with_fm.contains("Folded line one folded line two"));

        let no_fm = render_document(md, RenderConfig::from_flags(0, 15));
        assert!(!no_fm.contains("class=\"ml-frontmatter\""));

        let empty_fm = "---\n# only comment\n---\n\nBody\n";
        let empty_html = render_document(empty_fm, RenderConfig::default());
        assert!(!empty_html.contains("class=\"ml-frontmatter\""));
    }

    #[test]
    fn renders_gfm_and_nested_obsidian_callouts() {
        let md = "> [!NOTE]\n> GFM note.\n\n> [!BUG] Crash\n> Obsidian bug callout.\n\n> Outer\n> > [!TIP]\n> > Nested tip.\n\n> [!INFO]\n";
        let html = render_document(md, RenderConfig::default());
        let article = html.split("<article class=\"ml-doc\">").nth(1).unwrap();
        assert!(article.contains("<blockquote class=\"ml-callout ml-callout-note\">"));
        assert!(article.contains("<blockquote class=\"ml-callout ml-callout-caution\"><div class=\"ml-callout-title\">Crash</div>"));
        assert!(article.contains("<blockquote class=\"ml-callout ml-callout-tip\">"));
        assert!(article.contains("Nested tip."));
        assert!(article.contains("<div class=\"ml-callout-title\">Info</div>"));
        // Empty callout should not leave dangling empty <p></p>
        assert!(!article.contains("<div class=\"ml-callout-title\">Info</div>\n<p></p>"));
    }

    #[test]
    fn blocks_all_xss_vectors_and_preserves_benign_html() {
        let md = r#"
<script>alert('block')</script>
Inline <SCRIPT>alert('inline')</SCRIPT> safe text.
<img src="x" onerror="alert(1)" alt="pic">
<svg onload="alert(2)"><script>alert(3)</script></svg>
<iframe src="https://evil.example">fallback</iframe>
<style>body { display: none; }</style>
<object data="evil.swf"></object>
<embed src="evil.swf">
<form action="https://evil.example"><input name="x"></form>
<meta http-equiv="refresh" content="0;url=https://evil.example">
<base href="https://evil.example/">
<a href="javascript:alert(1)" onclick="alert(2)">bad raw link</a>
<a href="&#106;&#97;vascript:alert(3)">entity js</a>

[md js](JaVaScRiPt:alert(4))
[md tab js](<java&#9;script:alert(5)>)
[md vb](vbscript:msgbox(1))
[md data](data:text/html,<script>alert(6)</script>)
![bad svg](data:image/svg+xml;base64,PHN2Zz4=)
![ok png](data:image/png;base64,iVBORw0KGgo=)

<embed src="after.swf"><details open><summary>Release Notes</summary><p>Clean HTML works.</p></details>
"#;
        let html = render_document(md, RenderConfig::default());
        let lower = html.to_ascii_lowercase();
        assert!(!lower.contains("<script"));
        assert!(!lower.contains("alert("));
        assert!(!lower.contains("onerror"));
        assert!(!lower.contains("onclick"));
        assert!(!lower.contains("onload"));
        assert!(!lower.contains("<svg"));
        assert!(!lower.contains("<iframe"));
        assert!(!lower.contains("<object"));
        assert!(!lower.contains("<embed"));
        assert!(!lower.contains("<form"));
        assert!(!lower.contains("<base"));
        assert!(!lower.contains("http-equiv=\"refresh\""));
        assert!(!lower.contains("body { display: none"));
        assert!(!lower.contains("javascript:"));
        assert!(!lower.contains("vbscript:"));
        assert!(!lower.contains("data:text/html"));
        assert!(!lower.contains("data:image/svg+xml"));
        // Benign raster data URI & details/summary survive cleanly
        assert!(html.contains("src=\"data:image/png;base64,iVBORw0KGgo=\""));
        assert!(html.contains("<details open=\"\"><summary>Release Notes</summary>"));
        assert!(html.contains("Clean HTML works."));

        // JS `<` comparison inside <script> must not swallow following benign content
        let js_lt = render_document(
            "<script>if (a < b) { alert(1); }</script>\n\nAfter script **visible**.",
            RenderConfig::default(),
        );
        assert!(!js_lt.contains("<script"));
        assert!(!js_lt.contains("alert(1)"));
        assert!(js_lt.contains("After script <strong>visible</strong>."));

        // Inline <script> wrapping Markdown link must not emit stray <a>
        let inline_script = render_document(
            "Before <script>var u = [x](https://evil.example);</script> after.",
            RenderConfig::default(),
        );
        assert!(!inline_script.contains("evil.example"));
        assert!(inline_script.contains("Before"));
        assert!(inline_script.contains("after."));
    }

    #[test]
    fn escapes_image_alt_with_inline_formatting_and_quotes() {
        let md = r#"![A **bold** ==highlighted== `code "quoted"` <tag> alt](diagram.png "My \"Title\"")"#;
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains(
            "<img src=\"diagram.png\" title=\"My &quot;Title&quot;\" alt=\"A bold ==highlighted== code &quot;quoted&quot; &lt;tag&gt; alt\" />"
        ));
        // Must NEVER leak <strong>, <mark>, or <code class="..."> inside alt="..."
        assert!(!html.contains("alt=\"<"));
        assert!(!html.contains("ml-inline-code\""));
    }

    #[test]
    fn renders_obsidian_tags_without_false_positives() {
        let md = r#"
# Heading Not A Tag

Working on #obsidian and #project/marklook and #macOS-26 and #日本語.
Do NOT tag hex colors #fff, #0969da, #1f2328, #ff00aa80, issue #42, URL https://example.com/#section, or `#code-tag`.
"#;
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("<span class=\"ml-tag\">#obsidian</span>"));
        assert!(html.contains("<span class=\"ml-tag\">#project/marklook</span>"));
        assert!(html.contains("<span class=\"ml-tag\">#macOS-26</span>"));
        assert!(html.contains("<span class=\"ml-tag\">#日本語</span>"));
        // None of the false positives may become .ml-tag
        assert!(!html.contains("<span class=\"ml-tag\">#fff</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#0969da</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#1f2328</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#ff00aa80</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#42</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#section</span>"));
        assert!(!html.contains("<span class=\"ml-tag\">#code-tag</span>"));
        // Bare URL autolink works cleanly
        assert!(html.contains("<a href=\"https://example.com/#section\">https://example.com/#section</a>"));
    }

    #[test]
    fn supports_zero_js_themes_and_line_numbers() {
        let md = "```rust\nfn main() { let x = 42; }\n```\n";
        let gh = render_document(
            md,
            RenderConfig::from_flags(
                FLAG_SHOW_FOOTER | FLAG_SHOW_FRONTMATTER | FLAG_LINE_NUMBERS | THEME_GITHUB,
                15,
            ),
        );
        assert!(gh.contains("data-theme=\"github\""));
        assert!(gh.contains("tok-kw"));
        assert!(gh.contains("tok-num"));
        assert!(gh.contains("ml-line"));

        let paper = render_document(md, RenderConfig::from_flags(THEME_PAPER, 15));
        assert!(paper.contains("data-theme=\"paper\""));
        assert!(paper.contains("#faf7f0"));

        let contrast = render_document(md, RenderConfig::from_flags(THEME_CONTRAST, 15));
        assert!(contrast.contains("data-theme=\"contrast\""));
        assert!(contrast.contains("#0044cc"));
    }

    #[test]
    fn handles_unicode_cjk_rtl_and_utf8_in_code_blocks() {
        let md = "# 日本語とעברית والعربية\n\n```\nplain code café 日本語 🚀\n```\n\n```rust\nlet s = \"escaped \\é and \\日本語\";\n```\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("日本語とעברית والعربية"));
        assert!(html.contains("plain code café 日本語 🚀"));
        assert!(html.contains("escaped \\é and \\日本語"));
    }

    #[test]
    fn handles_gfm_tasklists_and_large_200kb_doc() {
        let mut md = String::from("# Benchmark\n\n- [x] Done\n- [ ] Todo\n\n");
        let chunk = "## Section\n\nSee [[Note|Link]] with ==highlight== and #rust at https://smolkapps.com/marklook/.\n\n```rust\nfn fib(n: u64) -> u64 { if n < 2 { n } else { fib(n-1) + fib(n-2) } }\n```\n\n";
        while md.len() < 205_000 {
            md.push_str(chunk);
        }
        let html = render_document(&md, RenderConfig::default());
        assert!(html.len() > 200_000);
        assert!(html.contains("type=\"checkbox\" checked disabled"));
        assert!(html.contains("type=\"checkbox\" disabled"));
        assert!(html.contains("href=\"https://smolkapps.com/marklook/\""));
    }

    #[test]
    fn footer_credits_smolkapps_and_respects_mas_feature() {
        let md = "# Test";
        let with_footer = render_document(md, RenderConfig::from_flags(FLAG_SHOW_FOOTER, 15));
        assert!(with_footer.contains("SmolkApps"));
        #[cfg(feature = "mas")]
        assert!(!with_footer.contains("ko-fi.com"));
        #[cfg(not(feature = "mas"))]
        assert!(with_footer.contains("https://ko-fi.com/msmolkin"));

        let without_footer = render_document(md, RenderConfig::from_flags(0, 15));
        assert!(!without_footer.contains("ko-fi.com/msmolkin"));
        assert!(!without_footer.contains("<footer"));
    }

    #[test]
    fn malformed_latex_middle_and_oversized_math_never_panic() {
        let md = "Inline $\\middle x$ and block:\n\n$$\n\\middle {a}\n$$\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("\\middle x"));
        assert!(html.contains("\\middle {a}"));
        assert!(!html.contains("<script"));

        let giant = format!("${}$", "x+".repeat(6000));
        let giant_html = render_document(&giant, RenderConfig::default());
        assert!(giant_html.contains("ml-inline-code"));
    }

    #[test]
    fn adversarial_inputs_stay_linear_without_quadratic_blowup() {
        let start = std::time::Instant::now();
        let parens = format!("https://example.com/{}", ")".repeat(50_000));
        let lts = format!("{}>", "<".repeat(50_000));
        let amps = format!("<a title=\"{}\">x</a>", "&".repeat(50_000));
        let rejected_urls = format!("{}#kept", "http://a,".repeat(4_000));
        let md = format!("{parens}\n\n{lts}\n\n{amps}\n\n{rejected_urls}\n");
        let html = render_document(&md, RenderConfig::default());
        let elapsed = start.elapsed();
        assert!(html.contains("https://example.com/"));
        assert!(html.contains("<span class=\"ml-tag\">#kept</span>"));
        assert!(
            elapsed.as_millis() < 1500,
            "Adversarial linear-time test took too long: {:?}",
            elapsed
        );
    }

    #[test]
    fn preserves_raw_html_entities_and_prevents_nested_anchors() {
        let md = "<p>AT&amp;T &mdash; 1 &lt; 2 &amp; a & b &#8212; &#x2014;</p>\n\n[outer <a href=\"https://b.example\">inner</a>](https://a.example)\n\n<a href=\"https://a.example\">https://b.example</a>\n\n<a href=\"https://outer.example\">[inner md](https://inner.example)</a>\n\n<a href=\"https://outer2.example\">[before</a> after](https://inner2.example)\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("AT&amp;T &mdash; 1 &lt; 2 &amp; a &amp; b &#8212; &#x2014;"));
        assert!(!html.contains("&amp;amp;"));
        assert!(!html.contains("&amp;mdash;"));
        // Outer Markdown link stays, nested raw <a> suppressed
        assert!(html.contains("<a href=\"https://a.example\">outer inner</a>"));
        // Bare URL inside raw <a> must not emit a nested <a>
        assert!(html.contains("<a href=\"https://a.example\">https://b.example</a>"));
        assert!(!html.contains("<a href=\"https://b.example\">"));
        // Outer raw <a> stays, nested Markdown link suppressed (both open and close)
        assert!(html.contains("<a href=\"https://outer.example\">inner md</a>"));
        assert!(!html.contains("<a href=\"https://inner.example\">"));
        assert!(!html.contains("<a href=\"https://inner2.example\">"));
        // Balanced <a> / </a> counts across the entire document body
        let body = html.split("<article").nth(1).unwrap();
        assert_eq!(body.matches("<a ").count() + body.matches("<a>").count(), body.matches("</a>").count());
    }

    #[test]
    fn enforces_strict_anchor_balance_and_authority_bounds_on_adversarial_cases() {
        let cases = [
            "<a href=\"https://a.test\">[^1]</a>\n\n[^1]: abc",
            "<a href=\"https://a.test\"/> [md](https://b.test)",
            "x <a href=\"https://a.test\">unclosed\n\n[next](https://b.test)",
            "[<a href=\"https://a.test\">raw](https://b.test) <a href=\"https://c.test\">later</a> [md](https://d.test)",
            "<a href=\"https://a.test\">[a <a href=\"https://b.test\">b</a> c](https://c.test)</a>",
            "<a href=\"https://a.test\">[before</a> after](https://b.test)</a> [next](https://n.test)",
            "[orphan </a> still](https://b.test)</a>",
            "<a href=\"https://a.test\">https://b.test [ref][x] <https://b.test> <a@b.test></a>\n\n[x]: https://b.test",
            "<div><a href=\"https://a.test\">unclosed block</div>\n\n[next](https://b.test)",
        ];
        for input in cases {
            let html = render_document(input, RenderConfig::from_flags(0, 15));
            let article = html
                .split("<article class=\"ml-doc\">")
                .nth(1)
                .unwrap()
                .split("</article>")
                .next()
                .unwrap();
            let mut depth: i32 = 0;
            let mut peak: i32 = 0;
            let mut min_depth: i32 = 0;
            let bytes = article.as_bytes();
            let mut i = 0;
            while i < bytes.len() {
                if article[i..].starts_with("<a ") || article[i..].starts_with("<a>") {
                    depth += 1;
                    peak = peak.max(depth);
                    i += 2;
                } else if article[i..].starts_with("</a>") {
                    depth -= 1;
                    min_depth = min_depth.min(depth);
                    i += 4;
                } else {
                    i += 1;
                }
            }
            assert_eq!(depth, 0, "Unbalanced <a> in output for {input:?}: {article}");
            assert!(peak <= 1, "Nested <a> (peak={peak}) for {input:?}: {article}");
            assert_eq!(min_depth, 0, "Stray </a> (min={min_depth}) for {input:?}: {article}");
        }

        // Verify [<a href=a>raw](b) <a href=c>later</a> [md](d) keeps all three distinct links intact
        let interleaved = render_document(
            "[<a href=\"https://a.test\">raw](https://b.test) <a href=\"https://c.test\">later</a> [md](https://d.test)",
            RenderConfig::from_flags(0, 15),
        );
        assert!(interleaved.contains("<a href=\"https://b.test\">raw</a> <a href=\"https://c.test\">later</a> <a href=\"https://d.test\">md</a>"));

        // Verify bare-URL authority stops at `,` / `;` instead of swallowing `#kept` or next URL
        let comma_url = render_document("http://a,#kept,https://good.test", RenderConfig::from_flags(0, 15));
        assert!(comma_url.contains("http://a,<span class=\"ml-tag\">#kept</span>,<a href=\"https://good.test\">https://good.test</a>"));
        let semi_url = render_document("http://a;https://good.test", RenderConfig::from_flags(0, 15));
        assert!(semi_url.contains("http://a;<a href=\"https://good.test\">https://good.test</a>"));

        // Verify dropped HTML tags inside Markdown links close the link cleanly and never suppress the next link
        for drop_tag in ["script", "style", "iframe", "svg"] {
            let dropped_link_md = format!(
                "[one <{t}>](https://a.test) hidden</{t}>\n\n[two](https://b.test)\n",
                t = drop_tag
            );
            let html = render_document(&dropped_link_md, RenderConfig::from_flags(0, 15));
            let article = html.split("<article class=\"ml-doc\">").nth(1).unwrap().split("</article>").next().unwrap();
            assert!(
                article.contains("<a href=\"https://a.test\">one </a>"),
                "Expected closed first link for <{drop_tag}>: {article}"
            );
            assert!(
                article.contains("<a href=\"https://b.test\">two</a>"),
                "Expected intact second link after <{drop_tag}>: {article}"
            );
            assert!(!article.contains("hidden"), "Dropped text leaked for <{drop_tag}>: {article}");
        }

        // Verify footnote reference inside dropped raw HTML tag is suppressed
        let dropped_fn = render_document(
            "x <style>[^1]</style> y\n\n[^1]: test\n",
            RenderConfig::from_flags(0, 15),
        );
        let dropped_fn_article = dropped_fn.split("<article class=\"ml-doc\">").nth(1).unwrap().split("</article>").next().unwrap();
        assert!(
            !dropped_fn_article.contains("ml-fn-ref"),
            "Footnote reference leaked out of dropped <style>: {dropped_fn_article}"
        );

        // Verify Markdown link opened inside inline dropped tag does not corrupt subsequent links
        let inside_drop = render_document(
            "Before <script>[bad](https://bad.test)</script> [good](https://good.test)",
            RenderConfig::from_flags(0, 15),
        );
        assert!(!inside_drop.contains("bad.test"));
        assert!(inside_drop.contains("<a href=\"https://good.test\">good</a>"));

        // Verify HTML block <script> followed by paragraph link renders cleanly
        let block_drop = render_document(
            "<script>[bad](https://bad.test)</script>\n\n[good](https://good.test)",
            RenderConfig::from_flags(0, 15),
        );
        assert!(!block_drop.contains("bad.test"));
        assert!(block_drop.contains("<a href=\"https://good.test\">good</a>"));
    }

    #[test]
    fn email_autolinks_emit_mailto_scheme() {
        let md = "Contact <hello@example.com> today.";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("<a href=\"mailto:hello@example.com\">hello@example.com</a>"));
    }

    #[test]
    fn inline_yaml_list_preserves_quoted_commas() {
        let md = "---\naliases: [\"Alpha, Beta\", 'One, Two', Plain]\n---\n\n# Body\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("<th>aliases</th><td>Alpha, Beta, One, Two, Plain</td>"));
        let md_tags = "---\ntags: [\"alpha, beta\", gamma]\n---\n\n# Body\n";
        let html_tags = render_document(md_tags, RenderConfig::default());
        assert!(html_tags.contains("<span class=\"ml-fm-tag\">alpha, beta</span>"));
        assert!(html_tags.contains("<span class=\"ml-fm-tag\">gamma</span>"));
    }

    #[test]
    fn multiline_syntax_highlighting_with_line_numbers_balances_spans() {
        let md = "```rust\n/* comment line 1\ncomment line 2 */\nfn main() {}\n```\n";
        let html = render_document(md, RenderConfig::from_flags(FLAG_LINE_NUMBERS, 15));
        let lines_section = html.split("<code class=\"ml-code ml-lines\">").nth(1).unwrap();
        let lines_section = lines_section.split("</code>").next().unwrap();
        let line_chunks: Vec<&str> = lines_section.lines().collect();
        assert_eq!(line_chunks.len(), 3);
        for chunk in line_chunks {
            assert!(chunk.starts_with("<span class=\"ml-line\">"));
            assert!(chunk.ends_with("</span>"));
            let opens = chunk.matches("<span").count();
            let closes = chunk.matches("</span>").count();
            assert_eq!(opens, closes, "Unbalanced spans on line: {chunk}");
        }
    }

    #[test]
    fn ffi_handles_non_utf8_lossy_and_script_stripping() {
        let mut raw = b"<script>alert(1)</script>\n\n# Safe ".to_vec();
        raw.extend_from_slice(&[0xff, 0xfe]);
        let mut out_len: usize = 0;
        unsafe {
            let ptr = marklook_render_html(raw.as_ptr(), raw.len(), FLAG_SHOW_FOOTER, 15, &mut out_len);
            assert!(!ptr.is_null());
            let slice = slice::from_raw_parts(ptr, out_len);
            let s = std::str::from_utf8(slice).unwrap();
            assert!(!s.contains("<script"));
            assert!(s.contains("<h1>Safe "));
            assert!(s.contains('\u{FFFD}'));
            marklook_free(ptr, out_len);
        }
    }
}
