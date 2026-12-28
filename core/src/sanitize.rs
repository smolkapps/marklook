/// Strict attribute escaping (escapes &, <, >, ", ').
pub fn escape_attr_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

/// Validates a URL for use in `href` (`is_image == false`) or `src` (`is_image == true`).
/// Blocks `javascript:`, `vbscript:`, `data:text/html`, `data:image/svg+xml`, `file:`, etc.
pub fn sanitize_url(raw: &str, is_image: bool) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    // Strip ASCII whitespace and control chars for scheme inspection
    // (browsers ignore tabs/newlines/control characters inside URL schemes).
    let normalized: String = trimmed
        .chars()
        .filter(|c| !c.is_ascii_control() && !c.is_ascii_whitespace())
        .collect();
    if normalized.is_empty() {
        return None;
    }

    // Relative URLs: fragment, path-absolute (not protocol-relative //), or no colon before / ? #
    if normalized.starts_with('#') {
        return Some(trimmed.to_string());
    }
    if normalized.starts_with('/') && !normalized.starts_with("//") {
        return Some(trimmed.to_string());
    }
    if normalized.starts_with("./") || normalized.starts_with("../") {
        return Some(trimmed.to_string());
    }

    let first_delim = normalized.find(|c| matches!(c, ':' | '/' | '?' | '#'));
    match first_delim {
        None => {
            // Bare relative path like "diagram.png" or "README.md"
            return Some(trimmed.to_string());
        }
        Some(pos) if normalized.as_bytes()[pos] != b':' => {
            // Slash/query/fragment appears before any colon -> relative path
            if normalized.starts_with("//") {
                // Disallow protocol-relative URLs in offline preview
                return None;
            }
            return Some(trimmed.to_string());
        }
        Some(pos) => {
            let scheme = normalized[..pos].to_ascii_lowercase();
            let rest = &normalized[pos + 1..];
            if is_image {
                match scheme.as_str() {
                    "http" | "https" => Some(trimmed.to_string()),
                    "data" => {
                        let lower_rest = rest.to_ascii_lowercase();
                        if lower_rest.starts_with("image/png;")
                            || lower_rest.starts_with("image/jpeg;")
                            || lower_rest.starts_with("image/jpg;")
                            || lower_rest.starts_with("image/gif;")
                            || lower_rest.starts_with("image/webp;")
                            || lower_rest.starts_with("image/avif;")
                        {
                            Some(trimmed.to_string())
                        } else {
                            None
                        }
                    }
                    _ => None,
                }
            } else {
                match scheme.as_str() {
                    "http" | "https" | "mailto" | "tel" => Some(trimmed.to_string()),
                    _ => None,
                }
            }
        }
    }
}

/// Stateful allowlist HTML sanitizer for raw HTML chunks emitted by Markdown parsers.
#[derive(Default, Debug)]
pub struct HtmlSanitizer {
    /// Stack of dangerous container elements whose inner content is being dropped
    /// (e.g. `script`, `style`, `svg`, `math`, `iframe`, `object`, `template`, `noscript`).
    dropped_stack: Vec<String>,
    /// LIFO stack of raw HTML `<a>` tags currently open (`true` = emitted, `false` = suppressed).
    anchor_stack: Vec<bool>,
    /// Number of emitted (`true`) raw HTML `<a>` elements currently open.
    emitted_anchors: usize,
}

impl HtmlSanitizer {
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns true if currently suppressing content inside a dangerous raw HTML tag.
    pub fn is_dropping(&self) -> bool {
        !self.dropped_stack.is_empty()
    }

    /// Returns true if currently inside an emitted raw HTML `<a>` tag.
    pub fn in_anchor(&self) -> bool {
        self.emitted_anchors > 0
    }

    /// Closes any unclosed emitted raw HTML `<a>` tags and resets inline dropped/anchor
    /// state at block boundaries so an unclosed `<script>` or `<a>` cannot leak across blocks.
    pub fn reset_inline_drop(&mut self, out: &mut String) {
        self.dropped_stack.clear();
        while self.emitted_anchors > 0 {
            out.push_str("</a>");
            self.emitted_anchors -= 1;
        }
        self.anchor_stack.clear();
    }

    /// Sanitizes a raw HTML fragment (block or inline) using a strict tag & attribute allowlist.
    pub fn sanitize_fragment(&mut self, input: &str, out: &mut String) {
        self.sanitize_fragment_with_context(input, false, out);
    }

    /// Sanitizes a raw HTML fragment while respecting whether the enclosing Markdown context
    /// is already inside an `<a>` link (preventing nested `<a>` elements).
    pub fn sanitize_fragment_with_context(
        &mut self,
        input: &str,
        outer_in_link: bool,
        out: &mut String,
    ) {
        let bytes = input.as_bytes();
        let len = bytes.len();
        let last_gt = input.rfind('>');
        let mut i = 0;

        while i < len {
            if self.is_dropping() {
                // Inside dropped raw-text containers (<script>, <style>, <svg>, etc.),
                // do NOT let a JS `<` operator (`if (a < b)`) swallow a subsequent `</script>`.
                let Some(rel_lt) = input[i..].find('<') else {
                    break;
                };
                i += rel_lt;
                if i + 1 < len && bytes[i + 1] == b'/' {
                    if let Some(tag_end) = find_tag_end(input, i, last_gt) {
                        let inner = &input[i + 1..tag_end];
                        self.process_tag(inner, outer_in_link, out);
                        i = tag_end + 1;
                        continue;
                    }
                }
                i += 1;
                continue;
            }

            if bytes[i] == b'<' {
                // HTML comment <!-- ... --> : always strip completely
                if input[i..].starts_with("<!--") {
                    if let Some(end) = input[i + 4..].find("-->") {
                        i = i + 4 + end + 3;
                    } else {
                        i = len;
                    }
                    continue;
                }

                // Processing instructions / declarations (<!DOCTYPE ...>, <?xml ...?>) : strip
                if i + 1 < len && (bytes[i + 1] == b'!' || bytes[i + 1] == b'?') {
                    if let Some(end) = input[i + 2..].find('>') {
                        i = i + 2 + end + 1;
                    } else {
                        i = len;
                    }
                    continue;
                }

                // Locate tag end `>` respecting quoted attribute values in bounded O(1) amortized time
                if let Some(tag_end) = find_tag_end(input, i, last_gt) {
                    let inner = &input[i + 1..tag_end];
                    self.process_tag(inner, outer_in_link, out);
                    i = tag_end + 1;
                    continue;
                } else {
                    // Malformed unclosed `<`: escape it if not dropping
                    if !self.is_dropping() {
                        out.push_str("&lt;");
                    }
                    i += 1;
                    continue;
                }
            }

            // Text between tags — preserve valid HTML character references without double-escaping
            let next_lt = input[i..].find('<').map(|p| i + p).unwrap_or(len);
            if !self.is_dropping() {
                escape_html_preserving_entities(&input[i..next_lt], out);
            }
            i = next_lt;
        }
    }

    fn process_tag(&mut self, inner: &str, outer_in_link: bool, out: &mut String) {
        let trimmed = inner.trim();
        if trimmed.is_empty() {
            return;
        }

        let is_closing = trimmed.starts_with('/');
        let rest = if is_closing {
            trimmed[1..].trim_start()
        } else {
            trimmed
        };

        let name_end = rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || c == '-' || c == ':'))
            .unwrap_or(rest.len());
        if name_end == 0 {
            return;
        }
        let tag_name = rest[..name_end].to_ascii_lowercase();
        let after_name = &rest[name_end..];

        let is_self_closing = !is_closing && trimmed.ends_with('/');

        if is_closing {
            if let Some(pos) = self.dropped_stack.iter().rposition(|t| t == &tag_name) {
                self.dropped_stack.truncate(pos);
                return;
            }
            if self.is_dropping() {
                return;
            }
            if tag_name == "a" {
                match self.anchor_stack.pop() {
                    Some(true) => {
                        self.emitted_anchors = self.emitted_anchors.saturating_sub(1);
                    }
                    Some(false) | None => {
                        return;
                    }
                }
            }
            if is_allowed_tag(&tag_name) && !is_void_tag(&tag_name) {
                out.push_str("</");
                out.push_str(&tag_name);
                out.push('>');
            }
            return;
        }

        // Opening tag
        if is_drop_content_tag(&tag_name) {
            if !is_self_closing && !is_void_tag(&tag_name) {
                self.dropped_stack.push(tag_name);
            }
            return;
        }

        if self.is_dropping() {
            return;
        }

        if !is_allowed_tag(&tag_name) {
            return;
        }

        if tag_name == "a" {
            // `<a>` is not a void element in HTML5, so even `<a href="..."/>` opens an anchor.
            if outer_in_link || self.emitted_anchors > 0 {
                self.anchor_stack.push(false);
                return;
            }
            self.anchor_stack.push(true);
            self.emitted_anchors += 1;
        }

        let attr_slice = if is_self_closing {
            after_name.trim_end().strip_suffix('/').unwrap_or(after_name)
        } else {
            after_name
        };

        let attrs = parse_attributes(attr_slice);
        out.push('<');
        out.push_str(&tag_name);

        for (attr_name, attr_val) in attrs {
            if let Some(clean_val) = sanitize_attribute(&tag_name, &attr_name, &attr_val) {
                out.push(' ');
                out.push_str(&attr_name);
                out.push_str("=\"");
                out.push_str(&escape_attr_str(&clean_val));
                out.push('"');
            }
        }

        if is_void_tag(&tag_name) {
            out.push_str(" />");
        } else {
            out.push('>');
        }
    }
}

/// Escapes `<`, `>`, `"` unconditionally and `&` unless it begins a syntactically valid
/// HTML character reference (`&name;`, `&#123;`, `&#x1F;`), preventing double-escaping of
/// benign entities inside raw HTML text while staying strictly O(N).
fn escape_html_preserving_entities(s: &str, out: &mut String) {
    let bytes = s.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        match bytes[i] {
            b'<' => {
                out.push_str("&lt;");
                i += 1;
            }
            b'>' => {
                out.push_str("&gt;");
                i += 1;
            }
            b'"' => {
                out.push_str("&quot;");
                i += 1;
            }
            b'&' => {
                if let Some(end) = valid_entity_end(bytes, i) {
                    out.push_str(&s[i..=end]);
                    i = end + 1;
                } else {
                    out.push_str("&amp;");
                    i += 1;
                }
            }
            _ => {
                let ch = s[i..].chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        }
    }
}

fn valid_entity_end(bytes: &[u8], amp_idx: usize) -> Option<usize> {
    let len = bytes.len();
    let max_end = (amp_idx + 34).min(len);
    let rel_semi = bytes[amp_idx + 1..max_end].iter().position(|&b| b == b';')?;
    let body = &bytes[amp_idx + 1..amp_idx + 1 + rel_semi];
    if body.is_empty() {
        return None;
    }
    let valid = if body[0] == b'#' {
        if body.len() >= 3 && (body[1] == b'x' || body[1] == b'X') {
            body.len() <= 8
                && body[2..].iter().all(|b| b.is_ascii_hexdigit())
                && std::str::from_utf8(&body[2..])
                    .ok()
                    .and_then(|h| u32::from_str_radix(h, 16).ok())
                    .and_then(char::from_u32)
                    .is_some()
        } else if body.len() >= 2 {
            body.len() <= 8
                && body[1..].iter().all(|b| b.is_ascii_digit())
                && std::str::from_utf8(&body[1..])
                    .ok()
                    .and_then(|d| d.parse::<u32>().ok())
                    .and_then(char::from_u32)
                    .is_some()
        } else {
            false
        }
    } else {
        body.len() >= 2
            && body.len() <= 32
            && body[0].is_ascii_alphabetic()
            && body[1..].iter().all(|b| b.is_ascii_alphanumeric())
    };
    if valid {
        Some(amp_idx + 1 + rel_semi)
    } else {
        None
    }
}

const MAX_TAG_SCAN_BYTES: usize = 16_384;

fn find_tag_end(s: &str, start: usize, last_gt: Option<usize>) -> Option<usize> {
    let gt_limit = last_gt?;
    if start >= gt_limit {
        return None;
    }
    let bytes = s.as_bytes();
    let end_limit = bytes.len().min(start + MAX_TAG_SCAN_BYTES);
    let mut i = start + 1;
    let mut quote: Option<u8> = None;
    while i < end_limit {
        let b = bytes[i];
        match quote {
            Some(q) => {
                if b == q {
                    quote = None;
                }
            }
            None => {
                if b == b'"' || b == b'\'' {
                    quote = Some(b);
                } else if b == b'<' {
                    // Valid HTML tags never contain an unquoted `<`; abort immediately in O(1)
                    return None;
                } else if b == b'>' {
                    return Some(i);
                }
            }
        }
        i += 1;
    }
    None
}

fn parse_attributes(s: &str) -> Vec<(String, String)> {
    let mut attrs = Vec::new();
    let bytes = s.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        while i < len && (bytes[i].is_ascii_whitespace() || bytes[i] == b'/') {
            i += 1;
        }
        if i >= len {
            break;
        }

        let name_start = i;
        while i < len
            && !bytes[i].is_ascii_whitespace()
            && bytes[i] != b'='
            && bytes[i] != b'>'
            && bytes[i] != b'/'
        {
            i += 1;
        }
        if i == name_start {
            i += 1;
            continue;
        }
        let name = s[name_start..i].to_ascii_lowercase();

        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }

        let value = if i < len && bytes[i] == b'=' {
            i += 1;
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i >= len {
                String::new()
            } else if bytes[i] == b'"' || bytes[i] == b'\'' {
                let q = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != q {
                    i += 1;
                }
                let raw_val = &s[val_start..i];
                if i < len && bytes[i] == q {
                    i += 1;
                }
                decode_basic_entities(raw_val)
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'>' {
                    i += 1;
                }
                decode_basic_entities(&s[val_start..i])
            }
        } else {
            String::new()
        };

        attrs.push((name, value));
    }

    attrs
}

/// Decodes common HTML entities (including numeric `&#x6a;` / `&#106;`) so encoded
/// `javascript:` payloads cannot slip past `sanitize_url`. Bounded to O(N) time.
fn decode_basic_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let bytes = s.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        if bytes[i] == b'&' {
            let search_end = (i + 1 + 13).min(len);
            if let Some(semi) = bytes[i + 1..search_end].iter().position(|&b| b == b';') {
                let ent = &s[i + 1..i + 1 + semi];
                if let Some(decoded) = decode_entity(ent) {
                    out.push(decoded);
                    i += 1 + semi + 1;
                    continue;
                }
            }
        }
        let ch = s[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn decode_entity(ent: &str) -> Option<char> {
    if let Some(hex) = ent.strip_prefix("#x").or_else(|| ent.strip_prefix("#X")) {
        let code = u32::from_str_radix(hex, 16).ok()?;
        return char::from_u32(code);
    }
    if let Some(dec) = ent.strip_prefix('#') {
        let code = dec.parse::<u32>().ok()?;
        return char::from_u32(code);
    }
    match ent.to_ascii_lowercase().as_str() {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        "colon" => Some(':'),
        "tab" => Some('\t'),
        "newline" => Some('\n'),
        "nbsp" => Some('\u{00A0}'),
        _ => None,
    }
}

fn is_drop_content_tag(tag: &str) -> bool {
    matches!(
        tag,
        "script"
            | "style"
            | "iframe"
            | "object"
            | "embed"
            | "applet"
            | "svg"
            | "math"
            | "template"
            | "noscript"
            | "textarea"
            | "title"
            | "xmp"
            | "noembed"
            | "noframes"
            | "frameset"
            | "frame"
            | "head"
    )
}

fn is_void_tag(tag: &str) -> bool {
    matches!(
        tag,
        "area"
            | "base"
            | "br"
            | "col"
            | "embed"
            | "frame"
            | "hr"
            | "img"
            | "input"
            | "link"
            | "meta"
            | "param"
            | "source"
            | "track"
            | "wbr"
    )
}

fn is_allowed_tag(tag: &str) -> bool {
    matches!(
        tag,
        "a" | "abbr"
            | "b"
            | "bdi"
            | "bdo"
            | "blockquote"
            | "br"
            | "caption"
            | "cite"
            | "code"
            | "col"
            | "colgroup"
            | "dd"
            | "del"
            | "details"
            | "dfn"
            | "div"
            | "dl"
            | "dt"
            | "em"
            | "figcaption"
            | "figure"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "hr"
            | "i"
            | "img"
            | "ins"
            | "kbd"
            | "li"
            | "mark"
            | "ol"
            | "p"
            | "picture"
            | "pre"
            | "q"
            | "rp"
            | "rt"
            | "ruby"
            | "s"
            | "samp"
            | "small"
            | "source"
            | "span"
            | "strong"
            | "sub"
            | "summary"
            | "sup"
            | "table"
            | "tbody"
            | "td"
            | "tfoot"
            | "th"
            | "thead"
            | "time"
            | "tr"
            | "u"
            | "ul"
            | "var"
            | "wbr"
    )
}

fn sanitize_attribute(tag: &str, name: &str, val: &str) -> Option<String> {
    // Hard ban on all event handlers, inline styles, and dangerous attributes
    if name.starts_with("on")
        || matches!(
            name,
            "style" | "srcdoc" | "formaction" | "action" | "xmlns" | "class" | "http-equiv"
        )
    {
        return None;
    }

    match (tag, name) {
        ("a", "href") => sanitize_url(val, false),
        ("img", "src") => sanitize_url(val, true),
        ("source", "srcset") => sanitize_url(val.split_whitespace().next().unwrap_or(""), true),
        ("source", "media") => {
            if val
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '(' | ')' | ':' | '-' | ' '))
            {
                Some(val.to_string())
            } else {
                None
            }
        }
        ("details", "open") => Some(String::new()),
        (_, "align") => match val.to_ascii_lowercase().as_str() {
            "left" | "right" | "center" | "justify" => Some(val.to_ascii_lowercase()),
            _ => None,
        },
        (_, "valign") => match val.to_ascii_lowercase().as_str() {
            "top" | "middle" | "bottom" | "baseline" => Some(val.to_ascii_lowercase()),
            _ => None,
        },
        (_, "dir") => match val.to_ascii_lowercase().as_str() {
            "ltr" | "rtl" | "auto" => Some(val.to_ascii_lowercase()),
            _ => None,
        },
        (_, "width") | (_, "height") | ("td" | "th", "colspan" | "rowspan") | ("ol", "start") => {
            let trimmed = val.trim();
            if !trimmed.is_empty()
                && trimmed.len() <= 8
                && trimmed
                    .chars()
                    .all(|c| c.is_ascii_digit() || c == '%')
            {
                Some(trimmed.to_string())
            } else {
                None
            }
        }
        ("th", "scope") => match val.to_ascii_lowercase().as_str() {
            "col" | "row" | "colgroup" | "rowgroup" => Some(val.to_ascii_lowercase()),
            _ => None,
        },
        (_, "alt" | "title" | "datetime" | "lang") => Some(val.to_string()),
        (_, "id") => {
            if !val.is_empty()
                && val.len() <= 128
                && val
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | ':'))
            {
                Some(val.to_string())
            } else {
                None
            }
        }
        _ => None,
    }
}
