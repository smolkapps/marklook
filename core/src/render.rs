use crate::highlight::{escape_html_str, highlight_code};
use pulldown_cmark::{
    Alignment, BlockQuoteKind, CodeBlockKind, CowStr, Event, HeadingLevel, MetadataBlockKind,
    Options, Parser, Tag, TagEnd,
};
use std::fmt::Write;

pub const FLAG_SHOW_FOOTER: u32 = 1 << 0;
pub const FLAG_SHOW_FRONTMATTER: u32 = 1 << 1;
pub const FLAG_LINE_NUMBERS: u32 = 1 << 2;
pub const FLAG_THUMBNAIL_MODE: u32 = 1 << 3;

#[derive(Clone, Copy, Debug)]
pub struct RenderConfig {
    pub show_footer: bool,
    pub show_frontmatter: bool,
    pub line_numbers: bool,
    pub thumbnail_mode: bool,
    pub base_font_size: u16,
}

impl RenderConfig {
    pub fn from_flags(flags: u32, base_font_size: u16) -> Self {
        Self {
            show_footer: (flags & FLAG_SHOW_FOOTER) != 0,
            show_frontmatter: (flags & FLAG_SHOW_FRONTMATTER) != 0,
            line_numbers: (flags & FLAG_LINE_NUMBERS) != 0,
            thumbnail_mode: (flags & FLAG_THUMBNAIL_MODE) != 0,
            base_font_size: if base_font_size == 0 { 15 } else { base_font_size.clamp(10, 28) },
        }
    }
}

impl Default for RenderConfig {
    fn default() -> Self {
        Self {
            show_footer: true,
            show_frontmatter: true,
            line_numbers: false,
            thumbnail_mode: false,
            base_font_size: 15,
        }
    }
}

pub fn render_document(markdown: &str, cfg: RenderConfig) -> String {
    let mut opts = Options::empty();
    opts.insert(Options::ENABLE_TABLES);
    opts.insert(Options::ENABLE_FOOTNOTES);
    opts.insert(Options::ENABLE_STRIKETHROUGH);
    opts.insert(Options::ENABLE_TASKLISTS);
    opts.insert(Options::ENABLE_SMART_PUNCTUATION);
    opts.insert(Options::ENABLE_WIKILINKS);
    opts.insert(Options::ENABLE_MATH);
    opts.insert(Options::ENABLE_YAML_STYLE_METADATA_BLOCKS);
    opts.insert(Options::ENABLE_GFM);
    opts.insert(Options::ENABLE_SUPERSCRIPT);
    opts.insert(Options::ENABLE_SUBSCRIPT);

    let parser = Parser::new_ext(markdown, opts);

    let mut body = String::with_capacity(markdown.len() * 2 + 512);
    let mut in_code_block = false;
    let mut code_lang = String::new();
    let mut code_buf = String::new();

    let mut in_metadata = false;
    let mut metadata_buf = String::new();

    let mut table_alignments: Vec<Alignment> = Vec::new();
    let mut in_table_head = false;
    let mut table_col_idx: usize = 0;

    let mut in_wikilink = false;
    let mut wikilink_target = String::new();
    let mut wikilink_label = String::new();

    // Support Obsidian extended callouts inside plain blockquotes (> [!INFO], [!TODO], etc.)
    let mut pending_blockquote = false;
    let mut pending_blockquote_para = false;

    for event in parser {
        if in_metadata {
            match event {
                Event::End(TagEnd::MetadataBlock(_)) => {
                    in_metadata = false;
                    if cfg.show_frontmatter {
                        render_frontmatter(&metadata_buf, &mut body);
                    }
                    metadata_buf.clear();
                }
                Event::Text(t) | Event::Code(t) => metadata_buf.push_str(&t),
                Event::SoftBreak | Event::HardBreak => metadata_buf.push('\n'),
                _ => {}
            }
            continue;
        }

        if in_code_block {
            match event {
                Event::End(TagEnd::CodeBlock) => {
                    in_code_block = false;
                    render_code_block(&code_buf, &code_lang, cfg.line_numbers, &mut body);
                    code_buf.clear();
                    code_lang.clear();
                }
                Event::Text(t) => code_buf.push_str(&t),
                _ => {}
            }
            continue;
        }

        if in_wikilink {
            match event {
                Event::End(TagEnd::Link) => {
                    in_wikilink = false;
                    let display = if wikilink_label.is_empty() {
                        &wikilink_target
                    } else {
                        &wikilink_label
                    };
                    let _ = write!(
                        body,
                        "<span class=\"ml-wikilink\" title=\"{}\">{}</span>",
                        escape_html_str(&wikilink_target),
                        escape_html_str(display)
                    );
                    wikilink_target.clear();
                    wikilink_label.clear();
                }
                Event::Text(t) | Event::Code(t) => wikilink_label.push_str(&t),
                _ => {}
            }
            continue;
        }

        // Handle deferred plain blockquote to detect Obsidian extended callouts like [!INFO]
        if pending_blockquote {
            match &event {
                Event::Start(Tag::Paragraph) if !pending_blockquote_para => {
                    pending_blockquote_para = true;
                    continue;
                }
                Event::Text(t) if pending_blockquote_para => {
                    if let Some((kind_key, title, rest)) = parse_obsidian_callout(t) {
                        pending_blockquote = false;
                        pending_blockquote_para = false;
                        render_callout_open(kind_key, title, &mut body);
                        body.push_str("<p>");
                        if !rest.is_empty() {
                            render_text_with_highlights(rest, &mut body);
                        }
                        continue;
                    } else {
                        pending_blockquote = false;
                        pending_blockquote_para = false;
                        body.push_str("<blockquote><p>");
                        // fall through to render this text event
                    }
                }
                _ => {
                    pending_blockquote = false;
                    body.push_str("<blockquote>");
                    if pending_blockquote_para {
                        pending_blockquote_para = false;
                        body.push_str("<p>");
                    }
                }
            }
        }

        match event {
            Event::Start(tag) => match tag {
                Tag::MetadataBlock(MetadataBlockKind::YamlStyle)
                | Tag::MetadataBlock(MetadataBlockKind::PlusesStyle) => {
                    in_metadata = true;
                    metadata_buf.clear();
                }
                Tag::Paragraph => body.push_str("<p>"),
                Tag::Heading { level, id, .. } => {
                    let lvl = heading_num(level);
                    if let Some(id_str) = id {
                        let _ = write!(body, "<h{} id=\"{}\">", lvl, escape_html_str(&id_str));
                    } else {
                        let _ = write!(body, "<h{}>", lvl);
                    }
                }
                Tag::BlockQuote(None) => {
                    pending_blockquote = true;
                    pending_blockquote_para = false;
                }
                Tag::BlockQuote(Some(kind)) => {
                    let (key, label) = gfm_alert_meta(kind);
                    render_callout_open(key, label, &mut body);
                }
                Tag::CodeBlock(kind) => {
                    in_code_block = true;
                    code_buf.clear();
                    code_lang = match kind {
                        CodeBlockKind::Fenced(info) => {
                            info.split_whitespace().next().unwrap_or("").to_string()
                        }
                        CodeBlockKind::Indented => String::new(),
                    };
                }
                Tag::List(None) => body.push_str("<ul>"),
                Tag::List(Some(1)) => body.push_str("<ol>"),
                Tag::List(Some(start)) => {
                    let _ = write!(body, "<ol start=\"{}\">", start);
                }
                Tag::Item => body.push_str("<li>"),
                Tag::FootnoteDefinition(name) => {
                    let _ = write!(
                        body,
                        "<div class=\"ml-footnote\" id=\"fn-{}\"><span class=\"ml-fn-label\">[{}]</span> ",
                        escape_html_str(&name),
                        escape_html_str(&name)
                    );
                }
                Tag::Table(aligns) => {
                    table_alignments = aligns;
                    body.push_str("<div class=\"ml-table-wrap\"><table>");
                }
                Tag::TableHead => {
                    in_table_head = true;
                    table_col_idx = 0;
                    body.push_str("<thead><tr>");
                }
                Tag::TableRow => {
                    table_col_idx = 0;
                    body.push_str("<tr>");
                }
                Tag::TableCell => {
                    let tag_name = if in_table_head { "th" } else { "td" };
                    let align = table_alignments
                        .get(table_col_idx)
                        .copied()
                        .unwrap_or(Alignment::None);
                    table_col_idx += 1;
                    match align {
                        Alignment::Left => {
                            let _ = write!(body, "<{} style=\"text-align:left\">", tag_name);
                        }
                        Alignment::Center => {
                            let _ = write!(body, "<{} style=\"text-align:center\">", tag_name);
                        }
                        Alignment::Right => {
                            let _ = write!(body, "<{} style=\"text-align:right\">", tag_name);
                        }
                        Alignment::None => {
                            let _ = write!(body, "<{}>", tag_name);
                        }
                    }
                }
                Tag::Emphasis => body.push_str("<em>"),
                Tag::Strong => body.push_str("<strong>"),
                Tag::Strikethrough => body.push_str("<del>"),
                Tag::Link {
                    link_type,
                    dest_url,
                    title,
                    ..
                } => {
                    if matches!(link_type, pulldown_cmark::LinkType::WikiLink { .. }) {
                        in_wikilink = true;
                        wikilink_target = dest_url.to_string();
                        wikilink_label.clear();
                    } else if title.is_empty() {
                        let _ = write!(body, "<a href=\"{}\">", escape_html_str(&dest_url));
                    } else {
                        let _ = write!(
                            body,
                            "<a href=\"{}\" title=\"{}\">",
                            escape_html_str(&dest_url),
                            escape_html_str(&title)
                        );
                    }
                }
                Tag::Image {
                    dest_url, title, ..
                } => {
                    let _ = write!(
                        body,
                        "<img src=\"{}\" title=\"{}\" alt=\"",
                        escape_html_str(&dest_url),
                        escape_html_str(&title)
                    );
                }
                Tag::HtmlBlock => {}
                Tag::DefinitionList => body.push_str("<dl>"),
                Tag::DefinitionListTitle => body.push_str("<dt>"),
                Tag::DefinitionListDefinition => body.push_str("<dd>"),
                Tag::Superscript => body.push_str("<sup>"),
                Tag::Subscript => body.push_str("<sub>"),
            },
            Event::End(end) => match end {
                TagEnd::Paragraph => body.push_str("</p>\n"),
                TagEnd::Heading(level) => {
                    let _ = writeln!(body, "</h{}>", heading_num(level));
                }
                TagEnd::BlockQuote(_) => body.push_str("</blockquote>\n"),
                TagEnd::List(false) => body.push_str("</ul>\n"),
                TagEnd::List(true) => body.push_str("</ol>\n"),
                TagEnd::Item => body.push_str("</li>\n"),
                TagEnd::FootnoteDefinition => body.push_str("</div>\n"),
                TagEnd::Table => body.push_str("</tbody></table></div>\n"),
                TagEnd::TableHead => {
                    in_table_head = false;
                    body.push_str("</tr></thead><tbody>\n");
                }
                TagEnd::TableRow => body.push_str("</tr>\n"),
                TagEnd::TableCell => {
                    if in_table_head {
                        body.push_str("</th>");
                    } else {
                        body.push_str("</td>");
                    }
                }
                TagEnd::Emphasis => body.push_str("</em>"),
                TagEnd::Strong => body.push_str("</strong>"),
                TagEnd::Strikethrough => body.push_str("</del>"),
                TagEnd::Link => body.push_str("</a>"),
                TagEnd::Image => body.push_str("\" />"),
                TagEnd::CodeBlock | TagEnd::MetadataBlock(_) | TagEnd::HtmlBlock => {}
                TagEnd::DefinitionList => body.push_str("</dl>\n"),
                TagEnd::DefinitionListTitle => body.push_str("</dt>\n"),
                TagEnd::DefinitionListDefinition => body.push_str("</dd>\n"),
                TagEnd::Superscript => body.push_str("</sup>"),
                TagEnd::Subscript => body.push_str("</sub>"),
            },
            Event::Text(text) => render_text_with_highlights(&text, &mut body),
            Event::Code(code) => {
                body.push_str("<code class=\"ml-inline-code\">");
                body.push_str(&escape_html_str(&code));
                body.push_str("</code>");
            }
            Event::InlineMath(math) => render_math(&math, false, &mut body),
            Event::DisplayMath(math) => render_math(&math, true, &mut body),
            Event::Html(html) | Event::InlineHtml(html) => {
                // Allow benign inline/block HTML while stripping <script>
                if !html.to_ascii_lowercase().contains("<script") {
                    body.push_str(&html);
                }
            }
            Event::FootnoteReference(name) => {
                let _ = write!(
                    body,
                    "<sup class=\"ml-fn-ref\"><a href=\"#fn-{}\">[{}]</a></sup>",
                    escape_html_str(&name),
                    escape_html_str(&name)
                );
            }
            Event::SoftBreak => body.push('\n'),
            Event::HardBreak => body.push_str("<br />\n"),
            Event::Rule => body.push_str("<hr />\n"),
            Event::TaskListMarker(checked) => {
                if checked {
                    body.push_str("<input class=\"ml-task\" type=\"checkbox\" checked disabled /> ");
                } else {
                    body.push_str("<input class=\"ml-task\" type=\"checkbox\" disabled /> ");
                }
            }
        }
    }

    wrap_html_document(&body, cfg)
}

fn heading_num(level: HeadingLevel) -> u8 {
    match level {
        HeadingLevel::H1 => 1,
        HeadingLevel::H2 => 2,
        HeadingLevel::H3 => 3,
        HeadingLevel::H4 => 4,
        HeadingLevel::H5 => 5,
        HeadingLevel::H6 => 6,
    }
}

fn render_text_with_highlights(text: &str, out: &mut String) {
    if !text.contains("==") {
        out.push_str(&escape_html_str(text));
        return;
    }
    let mut rest = text;
    while let Some(start) = rest.find("==") {
        out.push_str(&escape_html_str(&rest[..start]));
        let after = &rest[start + 2..];
        if let Some(end) = after.find("==") {
            if end > 0 {
                out.push_str("<mark>");
                out.push_str(&escape_html_str(&after[..end]));
                out.push_str("</mark>");
                rest = &after[end + 2..];
                continue;
            }
        }
        out.push_str("==");
        rest = after;
    }
    out.push_str(&escape_html_str(rest));
}

fn render_math(latex: &str, display: bool, out: &mut String) {
    let style = if display {
        latex2mathml::DisplayStyle::Block
    } else {
        latex2mathml::DisplayStyle::Inline
    };
    match latex2mathml::latex_to_mathml(latex.trim(), style) {
        Ok(mml) => {
            if display {
                out.push_str("<div class=\"ml-math-block\">");
                out.push_str(&mml);
                out.push_str("</div>\n");
            } else {
                out.push_str("<span class=\"ml-math-inline\">");
                out.push_str(&mml);
                out.push_str("</span>");
            }
        }
        Err(_) => {
            if display {
                let _ = write!(
                    out,
                    "<pre class=\"ml-math-fallback\"><code>{}</code></pre>\n",
                    escape_html_str(latex.trim())
                );
            } else {
                let _ = write!(
                    out,
                    "<code class=\"ml-inline-code\">{}</code>",
                    escape_html_str(latex.trim())
                );
            }
        }
    }
}

fn render_code_block(code: &str, lang: &str, line_numbers: bool, out: &mut String) {
    let trimmed = code.strip_suffix('\n').unwrap_or(code);
    out.push_str("<div class=\"ml-code-block\">");
    if !lang.is_empty() {
        let _ = write!(
            out,
            "<div class=\"ml-code-lang\">{}</div>",
            escape_html_str(lang)
        );
    }
    out.push_str("<pre>");
    highlight_code(trimmed, lang, line_numbers, out);
    out.push_str("</pre></div>\n");
}

fn render_frontmatter(raw: &str, out: &mut String) {
    let mut rows: Vec<(&str, &str)> = Vec::new();
    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((k, v)) = trimmed.split_once(':') {
            rows.push((k.trim(), v.trim()));
        }
    }
    if rows.is_empty() {
        return;
    }
    out.push_str("<div class=\"ml-frontmatter\"><table><tbody>");
    for (k, v) in rows {
        let _ = write!(
            out,
            "<tr><th>{}</th><td>{}</td></tr>",
            escape_html_str(k),
            escape_html_str(v)
        );
    }
    out.push_str("</tbody></table></div>\n");
}

fn gfm_alert_meta(kind: BlockQuoteKind) -> (&'static str, &'static str) {
    match kind {
        BlockQuoteKind::Note => ("note", "Note"),
        BlockQuoteKind::Tip => ("tip", "Tip"),
        BlockQuoteKind::Important => ("important", "Important"),
        BlockQuoteKind::Warning => ("warning", "Warning"),
        BlockQuoteKind::Caution => ("caution", "Caution"),
    }
}

fn parse_obsidian_callout<'a>(text: &'a CowStr<'a>) -> Option<(&'static str, &'a str, &'a str)> {
    let s = text.as_ref().trim_start();
    if !s.starts_with("[!") {
        return None;
    }
    let close = s.find(']')?;
    let raw_kind = &s[2..close];
    let key = match raw_kind.to_ascii_lowercase().as_str() {
        "note" => "note",
        "info" | "abstract" | "summary" | "tldr" => "note",
        "tip" | "hint" | "success" | "check" | "done" => "tip",
        "important" | "todo" => "important",
        "warning" | "caution" | "attention" | "question" | "help" | "faq" => "warning",
        "danger" | "error" | "failure" | "fail" | "missing" | "bug" => "caution",
        "example" | "quote" | "cite" => "note",
        _ => return None,
    };
    let after = &s[close + 1..];
    let after = after.strip_prefix('+').or_else(|| after.strip_prefix('-')).unwrap_or(after);
    let (first_line, rest) = match after.find('\n') {
        Some(nl) => (&after[..nl], &after[nl + 1..]),
        None => (after, ""),
    };
    let title = if first_line.trim().is_empty() {
        raw_kind
    } else {
        first_line.trim()
    };
    Some((key, title, rest))
}

fn render_callout_open(kind: &str, title: &str, out: &mut String) {
    let _ = write!(
        out,
        "<blockquote class=\"ml-callout ml-callout-{}\"><div class=\"ml-callout-title\">{}</div>\n",
        kind,
        escape_html_str(title)
    );
}

fn wrap_html_document(body: &str, cfg: RenderConfig) -> String {
    let mut html = String::with_capacity(body.len() + BASE_CSS.len() + 512);
    html.push_str("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\" />\n");
    html.push_str("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n");
    html.push_str("<style>\n");
    let _ = writeln!(html, ":root {{ --ml-font-size: {}px; }}", cfg.base_font_size);
    html.push_str(BASE_CSS);
    if cfg.thumbnail_mode {
        html.push_str("body { padding: 14px 18px; max-width: none; } .ml-footer { display: none; }\n");
    }
    html.push_str("</style>\n</head>\n<body>\n<article class=\"ml-doc\">\n");
    html.push_str(body);
    html.push_str("</article>\n");
    if cfg.show_footer && !cfg.thumbnail_mode {
        html.push_str(
            "<footer class=\"ml-footer\">MarkLook by <strong>SmolkApps</strong> &middot; <a href=\"https://ko-fi.com/msmolkin\">ko-fi.com/msmolkin</a></footer>\n",
        );
    }
    html.push_str("</body>\n</html>\n");
    html
}

const BASE_CSS: &str = r#"
:root {
  color-scheme: light dark;
  --bg: #ffffff;
  --fg: #1f2328;
  --muted: #59636e;
  --border: #d1d9e0;
  --subtle: #f6f8fa;
  --accent: #0969da;
  --mark-bg: #fff3a3;
  --mark-fg: #1f2328;
  --note: #0969da;
  --tip: #1a7f37;
  --important: #8250df;
  --warning: #9a6700;
  --caution: #cf222e;
  --tok-kw: #cf222e;
  --tok-str: #0a3069;
  --tok-cmt: #6e7781;
  --tok-num: #0550ae;
  --tok-fn: #8250df;
  --tok-type: #953800;
  --tok-prop: #116329;
  --tok-meta: #6639ba;
  --tok-add: #116329;
  --tok-del: #cf222e;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0d1117;
    --fg: #e6edf3;
    --muted: #8b949e;
    --border: #30363d;
    --subtle: #161b22;
    --accent: #58a6ff;
    --mark-bg: #5c4813;
    --mark-fg: #f0e6c8;
    --note: #58a6ff;
    --tip: #3fb950;
    --important: #a371f7;
    --warning: #d29922;
    --caution: #f85149;
    --tok-kw: #ff7b72;
    --tok-str: #a5d6ff;
    --tok-cmt: #8b949e;
    --tok-num: #79c0ff;
    --tok-fn: #d2a8ff;
    --tok-type: #ffa657;
    --tok-prop: #7ee787;
    --tok-meta: #d2a8ff;
    --tok-add: #7ee787;
    --tok-del: #ffa198;
  }
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--bg);
  color: var(--fg);
  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
  font-size: var(--ml-font-size);
  line-height: 1.62;
  -webkit-font-smoothing: antialiased;
}
body {
  max-width: 860px;
  margin: 0 auto;
  padding: 28px 34px 36px;
}
h1, h2, h3, h4, h5, h6 {
  margin: 1.35em 0 0.55em;
  font-weight: 600;
  line-height: 1.25;
}
h1 { font-size: 1.85em; padding-bottom: 0.28em; border-bottom: 1px solid var(--border); }
h2 { font-size: 1.42em; padding-bottom: 0.22em; border-bottom: 1px solid var(--border); }
h3 { font-size: 1.18em; }
p { margin: 0 0 0.9em; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
hr { border: 0; border-top: 1px solid var(--border); margin: 1.6em 0; }
ul, ol { padding-left: 1.8em; margin: 0 0 0.95em; }
li { margin: 0.22em 0; }
li > input.ml-task { margin: 0 0.35em 0 -1.35em; vertical-align: middle; }
blockquote {
  margin: 0 0 1em;
  padding: 0.25em 1em;
  color: var(--muted);
  border-left: 3px solid var(--border);
}
blockquote > p:last-child { margin-bottom: 0; }
.ml-callout {
  padding: 0.7em 1em;
  border-radius: 6px;
  background: var(--subtle);
  color: var(--fg);
  border-left: 4px solid var(--note);
}
.ml-callout-title {
  font-weight: 600;
  font-size: 0.92em;
  margin-bottom: 0.3em;
  color: var(--note);
}
.ml-callout-tip { border-left-color: var(--tip); }
.ml-callout-tip .ml-callout-title { color: var(--tip); }
.ml-callout-important { border-left-color: var(--important); }
.ml-callout-important .ml-callout-title { color: var(--important); }
.ml-callout-warning { border-left-color: var(--warning); }
.ml-callout-warning .ml-callout-title { color: var(--warning); }
.ml-callout-caution { border-left-color: var(--caution); }
.ml-callout-caution .ml-callout-title { color: var(--caution); }
mark {
  background: var(--mark-bg);
  color: var(--mark-fg);
  padding: 0.08em 0.28em;
  border-radius: 3px;
}
.ml-wikilink {
  color: var(--accent);
  background: var(--subtle);
  border: 1px solid var(--border);
  border-radius: 4px;
  padding: 0.05em 0.38em;
  font-size: 0.94em;
}
code.ml-inline-code {
  font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
  font-size: 0.87em;
  background: var(--subtle);
  border: 1px solid var(--border);
  border-radius: 4px;
  padding: 0.1em 0.35em;
}
.ml-code-block {
  position: relative;
  margin: 0 0 1.05em;
  background: var(--subtle);
  border: 1px solid var(--border);
  border-radius: 6px;
  overflow: hidden;
}
.ml-code-lang {
  font-family: ui-monospace, "SF Mono", Menlo, monospace;
  font-size: 11px;
  color: var(--muted);
  padding: 4px 12px 0;
  text-transform: lowercase;
}
.ml-code-block pre {
  margin: 0;
  padding: 10px 14px 12px;
  overflow-x: auto;
  font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
  font-size: 0.85em;
  line-height: 1.5;
}
.ml-lines { counter-reset: line; }
.ml-line { display: block; }
.ml-line::before {
  counter-increment: line;
  content: counter(line);
  display: inline-block;
  width: 2.4em;
  margin-right: 0.9em;
  text-align: right;
  color: var(--muted);
  user-select: none;
}
.tok-kw { color: var(--tok-kw); font-weight: 500; }
.tok-str { color: var(--tok-str); }
.tok-cmt { color: var(--tok-cmt); font-style: italic; }
.tok-num { color: var(--tok-num); }
.tok-fn { color: var(--tok-fn); }
.tok-type { color: var(--tok-type); }
.tok-prop { color: var(--tok-prop); }
.tok-meta { color: var(--tok-meta); }
.tok-add { color: var(--tok-add); }
.tok-del { color: var(--tok-del); }
.ml-table-wrap { overflow-x: auto; margin: 0 0 1em; }
table { border-collapse: collapse; width: 100%; font-size: 0.94em; }
th, td { border: 1px solid var(--border); padding: 6px 11px; }
thead th { background: var(--subtle); font-weight: 600; }
.ml-frontmatter {
  margin: 0 0 1.4em;
  background: var(--subtle);
  border: 1px solid var(--border);
  border-radius: 6px;
  overflow: hidden;
}
.ml-frontmatter table { font-size: 0.85em; }
.ml-frontmatter th {
  width: 1%;
  white-space: nowrap;
  color: var(--muted);
  text-align: left;
  font-weight: 600;
  border: 0;
  border-bottom: 1px solid var(--border);
  padding: 5px 12px;
}
.ml-frontmatter td {
  border: 0;
  border-bottom: 1px solid var(--border);
  padding: 5px 12px;
  font-family: ui-monospace, "SF Mono", Menlo, monospace;
}
.ml-frontmatter tr:last-child th, .ml-frontmatter tr:last-child td { border-bottom: 0; }
.ml-math-block { margin: 1em 0; text-align: center; overflow-x: auto; }
img { max-width: 100%; height: auto; border-radius: 4px; }
.ml-footnote { font-size: 0.88em; color: var(--muted); margin: 0.4em 0; }
.ml-footer {
  margin-top: 2.2em;
  padding-top: 0.7em;
  border-top: 1px solid var(--border);
  font-size: 12px;
  color: var(--muted);
  user-select: none;
}
"#;
