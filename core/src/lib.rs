pub mod highlight;
pub mod render;

use render::{render_document, RenderConfig};
use std::slice;

/// C FFI entry point: renders UTF-8 Markdown bytes into a complete UTF-8 HTML document.
#[no_mangle]
pub unsafe extern "C" fn marklook_render_html(
    input_ptr: *const u8,
    input_len: usize,
    flags: u32,
    base_font_size: u16,
    out_len: *mut usize,
) -> *mut u8 {
    let input = if input_ptr.is_null() || input_len == 0 {
        ""
    } else {
        let bytes = slice::from_raw_parts(input_ptr, input_len);
        match std::str::from_utf8(bytes) {
            Ok(s) => s,
            Err(_) => {
                // Lossy fallback for non-UTF-8 files
                let owned = String::from_utf8_lossy(bytes).into_owned();
                let cfg = RenderConfig::from_flags(flags, base_font_size);
                let html = render_document(&owned, cfg);
                return into_raw_buf(html, out_len);
            }
        }
    };

    let cfg = RenderConfig::from_flags(flags, base_font_size);
    let html = render_document(input, cfg);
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
    use render::{FLAG_LINE_NUMBERS, FLAG_SHOW_FOOTER, FLAG_SHOW_FRONTMATTER};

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
    }

    #[test]
    fn renders_yaml_frontmatter_and_respects_toggle() {
        let md = "---\ntitle: Hello\ntags: [a, b]\n---\n\n# Heading\n";
        let with_fm = render_document(md, RenderConfig::default());
        assert!(with_fm.contains("class=\"ml-frontmatter\""));
        assert!(with_fm.contains("<th>title</th><td>Hello</td>"));

        let no_fm = render_document(md, RenderConfig::from_flags(0, 15));
        assert!(!no_fm.contains("class=\"ml-frontmatter\""));
    }

    #[test]
    fn renders_gfm_and_obsidian_callouts() {
        let md = "> [!NOTE]\n> GFM note.\n\n> [!BUG] Crash\n> Obsidian bug callout.\n";
        let html = render_document(md, RenderConfig::default());
        assert!(html.contains("ml-callout-note"));
        assert!(html.contains("ml-callout-caution"));
        assert!(html.contains("Crash"));
    }

    #[test]
    fn highlights_code_and_supports_line_numbers() {
        let md = "```rust\nfn main() { let x = 42; }\n```\n";
        let html = render_document(
            md,
            RenderConfig::from_flags(FLAG_SHOW_FOOTER | FLAG_SHOW_FRONTMATTER | FLAG_LINE_NUMBERS, 15),
        );
        assert!(html.contains("tok-kw"));
        assert!(html.contains("tok-num"));
        assert!(html.contains("ml-line"));
    }

    #[test]
    fn footer_credits_smolkapps_and_kofi_and_is_toggleable() {
        let md = "# Test";
        let with_footer = render_document(md, RenderConfig::from_flags(FLAG_SHOW_FOOTER, 15));
        assert!(with_footer.contains("SmolkApps"));
        assert!(with_footer.contains("https://ko-fi.com/msmolkin"));

        let without_footer = render_document(md, RenderConfig::from_flags(0, 15));
        assert!(!without_footer.contains("ko-fi.com/msmolkin"));
    }

    #[test]
    fn strips_script_tags_and_handles_ffi_roundtrip() {
        let md = "<script>alert(1)</script>\n\n# Safe";
        let mut out_len: usize = 0;
        unsafe {
            let ptr = marklook_render_html(md.as_ptr(), md.len(), FLAG_SHOW_FOOTER, 15, &mut out_len);
            assert!(!ptr.is_null());
            let slice = slice::from_raw_parts(ptr, out_len);
            let s = std::str::from_utf8(slice).unwrap();
            assert!(!s.contains("<script>"));
            assert!(s.contains("<h1>Safe</h1>"));
            marklook_free(ptr, out_len);
        }
    }
}
