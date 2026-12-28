use crate::highlight::{escape_html_str, highlight_code};
use crate::sanitize::{escape_attr_str, sanitize_url, HtmlSanitizer};
use pulldown_cmark::{
    Alignment, BlockQuoteKind, CodeBlockKind, Event, HeadingLevel, MetadataBlockKind, Options,
    Parser, Tag, TagEnd,
};
use std::fmt::Write;

pub const FLAG_SHOW_FOOTER: u32 = 1 << 0;
pub const FLAG_SHOW_FRONTMATTER: u32 = 1 << 1;
pub const FLAG_LINE_NUMBERS: u32 = 1 << 2;
pub const FLAG_THUMBNAIL_MODE: u32 = 1 << 3;

pub const THEME_SHIFT: u32 = 4;
pub const THEME_MASK: u32 = 0x7 << THEME_SHIFT;
pub const THEME_GITHUB: u32 = 0 << THEME_SHIFT;
pub const THEME_PAPER: u32 = 1 << THEME_SHIFT;
pub const THEME_CONTRAST: u32 = 2 << THEME_SHIFT;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Theme {
    GitHub,
    WarmPaper,
    HighContrast,
}

impl Theme {
    pub fn from_flags(flags: u32) -> Self {
        match (flags & THEME_MASK) >> THEME_SHIFT {
            1 => Theme::WarmPaper,
            2 => Theme::HighContrast,
            _ => Theme::GitHub,
        }
    }

    pub fn css_name(self) -> &'static str {
        match self {
            Theme::GitHub => "github",
            Theme::WarmPaper => "paper",
            Theme::HighContrast => "contrast",
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct RenderConfig {
    pub show_footer: bool,
    pub show_frontmatter: bool,
    pub line_numbers: bool,
    pub thumbnail_mode: bool,
    pub base_font_size: u16,
    pub theme: Theme,
}

impl RenderConfig {
    pub fn from_flags(flags: u32, base_font_size: u16) -> Self {
        Self {
            show_footer: (flags & FLAG_SHOW_FOOTER) != 0,
            show_frontmatter: (flags & FLAG_SHOW_FRONTMATTER) != 0,
            line_numbers: (flags & FLAG_LINE_NUMBERS) != 0,
            thumbnail_mode: (flags & FLAG_THUMBNAIL_MODE) != 0,
            base_font_size: if base_font_size == 0 {
                15
            } else {
                base_font_size.clamp(10, 28)
            },
            theme: Theme::from_flags(flags),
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
            theme: Theme::GitHub,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum BqState {
    Pending,
    PendingPara,
    Open,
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
    let mut sanitizer = HtmlSanitizer::new();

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

    let mut link_depth: usize = 0;
    let mut md_link_emitted: Vec<bool> = Vec::new();

    // Buffered image alt state so inline formatting/code/highlights never break alt="..."
    let mut image_depth: usize = 0;
    let mut image_dest = String::new();
    let mut image_title = String::new();
    let mut image_alt_buf = String::new();

    // Stack for arbitrary nested blockquotes + Obsidian callouts
    let mut bq_stack: Vec<BqState> = Vec::new();
    // Buffer consecutive Event::Text tokens at the start of a blockquote paragraph because
    // pulldown-cmark splits `[`, `!KIND`, `]` across multiple Text events.
    let mut pending_callout_buf = String::new();
    // Lazy paragraph open right after an Obsidian callout header so empty callouts emit no <p></p>
    let mut callout_deferred_para = false;
    let mut skip_leading_callout_break = false;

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

        if image_depth > 0 {
            match event {
                Event::Start(Tag::Image { .. }) => {
                    image_depth += 1;
                }
                Event::End(TagEnd::Image) => {
                    image_depth -= 1;
                    if image_depth == 0 {
                        render_sanitized_image(
                            &image_dest,
                            &image_title,
                            &image_alt_buf,
                            &mut body,
                        );
                        image_dest.clear();
                        image_title.clear();
                        image_alt_buf.clear();
                    }
                }
                Event::Text(t)
                | Event::Code(t)
                | Event::InlineMath(t)
                | Event::DisplayMath(t)
                | Event::InlineHtml(t)
                | Event::Html(t) => {
                    image_alt_buf.push_str(&t);
                }
                Event::SoftBreak | Event::HardBreak => {
                    image_alt_buf.push(' ');
                }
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
                        escape_attr_str(&wikilink_target),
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
        if let Some(top_state) = bq_stack.last().copied() {
            match top_state {
                BqState::Pending => match &event {
                    Event::Start(Tag::Paragraph) => {
                        *bq_stack.last_mut().unwrap() = BqState::PendingPara;
                        continue;
                    }
                    Event::End(TagEnd::BlockQuote(_)) => {
                        bq_stack.pop();
                        body.push_str("<blockquote></blockquote>\n");
                        continue;
                    }
                    _ => {
                        *bq_stack.last_mut().unwrap() = BqState::Open;
                        body.push_str("<blockquote>");
                    }
                },
                BqState::PendingPara => match &event {
                    Event::Text(t) => {
                        let candidate = if pending_callout_buf.is_empty() {
                            t.trim_start().starts_with('[')
                        } else {
                            pending_callout_buf.len() + t.len() <= 256
                                && !pending_callout_buf.contains('\n')
                        };
                        if candidate {
                            pending_callout_buf.push_str(t);
                            continue;
                        } else if !pending_callout_buf.is_empty() {
                            pending_callout_buf.push_str(t);
                            let buf = std::mem::take(&mut pending_callout_buf);
                            *bq_stack.last_mut().unwrap() = BqState::Open;
                            if let Some((kind_key, title, rest)) = parse_obsidian_callout_str(&buf) {
                                render_callout_open(kind_key, &title, &mut body);
                                if !rest.is_empty() {
                                    body.push_str("<p>");
                                    render_inline_text(
                                        rest,
                                        link_depth > 0 || sanitizer.in_anchor(),
                                        &mut body,
                                    );
                                    callout_deferred_para = false;
                                    skip_leading_callout_break = false;
                                } else {
                                    callout_deferred_para = true;
                                    skip_leading_callout_break = true;
                                }
                            } else {
                                body.push_str("<blockquote><p>");
                                render_inline_text(
                                    &buf,
                                    link_depth > 0 || sanitizer.in_anchor(),
                                    &mut body,
                                );
                            }
                            continue;
                        } else {
                            *bq_stack.last_mut().unwrap() = BqState::Open;
                            body.push_str("<blockquote><p>");
                        }
                    }
                    _ => {
                        *bq_stack.last_mut().unwrap() = BqState::Open;
                        if !pending_callout_buf.is_empty() {
                            let buf = std::mem::take(&mut pending_callout_buf);
                            if let Some((kind_key, title, rest)) = parse_obsidian_callout_str(&buf) {
                                render_callout_open(kind_key, &title, &mut body);
                                if !rest.is_empty() {
                                    body.push_str("<p>");
                                    render_inline_text(
                                        rest,
                                        link_depth > 0 || sanitizer.in_anchor(),
                                        &mut body,
                                    );
                                    callout_deferred_para = false;
                                    skip_leading_callout_break = false;
                                } else {
                                    callout_deferred_para = true;
                                    skip_leading_callout_break = true;
                                }
                            } else {
                                body.push_str("<blockquote><p>");
                                render_inline_text(
                                    &buf,
                                    link_depth > 0 || sanitizer.in_anchor(),
                                    &mut body,
                                );
                            }
                            // Fall through to handle the triggering event (SoftBreak, End(Paragraph), etc.)
                        } else if matches!(&event, Event::End(TagEnd::Paragraph)) {
                            body.push_str("<blockquote><p></p>\n");
                            continue;
                        } else {
                            body.push_str("<blockquote><p>");
                        }
                    }
                },
                BqState::Open => {}
            }
        }

        // If inside a callout right after `[!KIND] Title`, skip the single softbreak and
        // lazily open `<p>` only if real body content follows.
        if callout_deferred_para {
            match &event {
                Event::SoftBreak | Event::HardBreak if skip_leading_callout_break => {
                    skip_leading_callout_break = false;
                    continue;
                }
                Event::End(TagEnd::Paragraph) => {
                    callout_deferred_para = false;
                    skip_leading_callout_break = false;
                    continue;
                }
                _ => {
                    callout_deferred_para = false;
                    skip_leading_callout_break = false;
                    body.push_str("<p>");
                }
            }
        }

        // Suppress inline content inside dropped dangerous raw HTML tags (<script>...</script>)
        if sanitizer.is_dropping() {
            match &event {
                Event::Html(html) | Event::InlineHtml(html) => {
                    sanitizer.sanitize_fragment_with_context(&html, link_depth > 0, &mut body);
                    continue;
                }
                Event::Start(Tag::Link { .. }) => {
                    // Track suppressed Markdown links so their matching TagEnd::Link stays paired
                    // even if the dropped HTML tag closes before the link ends.
                    md_link_emitted.push(false);
                    continue;
                }
                Event::End(TagEnd::Link) => {
                    // Always close any Markdown link opened before the dropped HTML element began.
                    if md_link_emitted.pop() == Some(true) {
                        link_depth = link_depth.saturating_sub(1);
                        body.push_str("</a>");
                    }
                    continue;
                }
                Event::End(
                    TagEnd::Paragraph
                    | TagEnd::Heading(_)
                    | TagEnd::Item
                    | TagEnd::TableCell
                    | TagEnd::BlockQuote(_)
                    | TagEnd::HtmlBlock
                    | TagEnd::FootnoteDefinition
                    | TagEnd::DefinitionListTitle
                    | TagEnd::DefinitionListDefinition,
                ) => {
                    sanitizer.reset_inline_drop(&mut body);
                    // Fall through to close the Markdown block cleanly
                }
                Event::Text(_)
                | Event::Code(_)
                | Event::SoftBreak
                | Event::HardBreak
                | Event::InlineMath(_)
                | Event::DisplayMath(_)
                | Event::FootnoteReference(_)
                | Event::TaskListMarker(_)
                | Event::Rule
                | Event::Start(
                    Tag::Emphasis
                    | Tag::Strong
                    | Tag::Strikethrough
                    | Tag::Superscript
                    | Tag::Subscript
                    | Tag::Image { .. },
                )
                | Event::End(
                    TagEnd::Emphasis
                    | TagEnd::Strong
                    | TagEnd::Strikethrough
                    | TagEnd::Superscript
                    | TagEnd::Subscript
                    | TagEnd::Image,
                ) => {
                    continue;
                }
                _ => {}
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
                        let _ = write!(body, "<h{} id=\"{}\">", lvl, escape_attr_str(&id_str));
                    } else {
                        let _ = write!(body, "<h{}>", lvl);
                    }
                }
                Tag::BlockQuote(None) => {
                    bq_stack.push(BqState::Pending);
                }
                Tag::BlockQuote(Some(kind)) => {
                    let (key, label) = gfm_alert_meta(kind);
                    render_callout_open(key, label, &mut body);
                    bq_stack.push(BqState::Open);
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
                        escape_attr_str(&name),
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
                            let _ = write!(body, "<{} class=\"ml-align-left\">", tag_name);
                        }
                        Alignment::Center => {
                            let _ = write!(body, "<{} class=\"ml-align-center\">", tag_name);
                        }
                        Alignment::Right => {
                            let _ = write!(body, "<{} class=\"ml-align-right\">", tag_name);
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
                    } else if link_depth > 0 || sanitizer.in_anchor() {
                        // Suppress nested Markdown <a> when already inside a Markdown or raw HTML anchor.
                        md_link_emitted.push(false);
                    } else {
                        md_link_emitted.push(true);
                        link_depth += 1;
                        let effective_dest: std::borrow::Cow<'_, str> =
                            if matches!(link_type, pulldown_cmark::LinkType::Email)
                                && !dest_url.to_ascii_lowercase().starts_with("mailto:")
                            {
                                std::borrow::Cow::Owned(format!("mailto:{}", dest_url))
                            } else {
                                std::borrow::Cow::Borrowed(dest_url.as_ref())
                            };
                        if let Some(safe_href) = sanitize_url(&effective_dest, false) {
                            if title.is_empty() {
                                let _ = write!(body, "<a href=\"{}\">", escape_attr_str(&safe_href));
                            } else {
                                let _ = write!(
                                    body,
                                    "<a href=\"{}\" title=\"{}\">",
                                    escape_attr_str(&safe_href),
                                    escape_attr_str(&title)
                                );
                            }
                        } else if title.is_empty() {
                            body.push_str("<a>");
                        } else {
                            let _ = write!(body, "<a title=\"{}\">", escape_attr_str(&title));
                        }
                    }
                }
                Tag::Image {
                    dest_url, title, ..
                } => {
                    image_depth = 1;
                    image_dest = dest_url.to_string();
                    image_title = title.to_string();
                    image_alt_buf.clear();
                }
                Tag::HtmlBlock => {}
                Tag::DefinitionList => body.push_str("<dl>"),
                Tag::DefinitionListTitle => body.push_str("<dt>"),
                Tag::DefinitionListDefinition => body.push_str("<dd>"),
                Tag::Superscript => body.push_str("<sup>"),
                Tag::Subscript => body.push_str("<sub>"),
            },
            Event::End(end) => match end {
                TagEnd::Paragraph => {
                    sanitizer.reset_inline_drop(&mut body);
                    body.push_str("</p>\n");
                }
                TagEnd::Heading(level) => {
                    sanitizer.reset_inline_drop(&mut body);
                    let _ = writeln!(body, "</h{}>", heading_num(level));
                }
                TagEnd::BlockQuote(_) => {
                    sanitizer.reset_inline_drop(&mut body);
                    bq_stack.pop();
                    body.push_str("</blockquote>\n");
                }
                TagEnd::List(false) => body.push_str("</ul>\n"),
                TagEnd::List(true) => body.push_str("</ol>\n"),
                TagEnd::Item => {
                    sanitizer.reset_inline_drop(&mut body);
                    body.push_str("</li>\n");
                }
                TagEnd::FootnoteDefinition => {
                    sanitizer.reset_inline_drop(&mut body);
                    body.push_str("</div>\n");
                }
                TagEnd::Table => body.push_str("</tbody></table></div>\n"),
                TagEnd::TableHead => {
                    in_table_head = false;
                    body.push_str("</tr></thead><tbody>\n");
                }
                TagEnd::TableRow => body.push_str("</tr>\n"),
                TagEnd::TableCell => {
                    sanitizer.reset_inline_drop(&mut body);
                    if in_table_head {
                        body.push_str("</th>");
                    } else {
                        body.push_str("</td>");
                    }
                }
                TagEnd::Emphasis => body.push_str("</em>"),
                TagEnd::Strong => body.push_str("</strong>"),
                TagEnd::Strikethrough => body.push_str("</del>"),
                TagEnd::Link => {
                    if md_link_emitted.pop() == Some(true) {
                        link_depth = link_depth.saturating_sub(1);
                        body.push_str("</a>");
                    }
                }
                TagEnd::Image => {}
                TagEnd::HtmlBlock => {
                    sanitizer.reset_inline_drop(&mut body);
                }
                TagEnd::CodeBlock | TagEnd::MetadataBlock(_) => {}
                TagEnd::DefinitionList => body.push_str("</dl>\n"),
                TagEnd::DefinitionListTitle => {
                    sanitizer.reset_inline_drop(&mut body);
                    body.push_str("</dt>\n");
                }
                TagEnd::DefinitionListDefinition => {
                    sanitizer.reset_inline_drop(&mut body);
                    body.push_str("</dd>\n");
                }
                TagEnd::Superscript => body.push_str("</sup>"),
                TagEnd::Subscript => body.push_str("</sub>"),
            },
            Event::Text(text) => {
                render_inline_text(&text, link_depth > 0 || sanitizer.in_anchor(), &mut body)
            }
            Event::Code(code) => {
                body.push_str("<code class=\"ml-inline-code\">");
                body.push_str(&escape_html_str(&code));
                body.push_str("</code>");
            }
            Event::InlineMath(math) => render_math(&math, false, &mut body),
            Event::DisplayMath(math) => render_math(&math, true, &mut body),
            Event::Html(html) | Event::InlineHtml(html) => {
                sanitizer.sanitize_fragment_with_context(&html, link_depth > 0, &mut body);
            }
            Event::FootnoteReference(name) => {
                if link_depth > 0 || sanitizer.in_anchor() {
                    let _ = write!(
                        body,
                        "<sup class=\"ml-fn-ref\">[{}]</sup>",
                        escape_html_str(&name)
                    );
                } else {
                    let _ = write!(
                        body,
                        "<sup class=\"ml-fn-ref\"><a href=\"#fn-{}\">[{}]</a></sup>",
                        escape_attr_str(&name),
                        escape_html_str(&name)
                    );
                }
            }
            Event::SoftBreak => body.push('\n'),
            Event::HardBreak => body.push_str("<br />\n"),
            Event::Rule => body.push_str("<hr />\n"),
            Event::TaskListMarker(checked) => {
                if checked {
                    body.push_str(
                        "<input class=\"ml-task\" type=\"checkbox\" checked disabled /> ",
                    );
                } else {
                    body.push_str("<input class=\"ml-task\" type=\"checkbox\" disabled /> ");
                }
            }
        }
    }

    while let Some(emitted) = md_link_emitted.pop() {
        if emitted {
            link_depth = link_depth.saturating_sub(1);
            body.push_str("</a>");
        }
    }
    sanitizer.reset_inline_drop(&mut body);
    wrap_html_document(&body, cfg)
}

fn render_sanitized_image(dest_url: &str, title: &str, alt: &str, out: &mut String) {
    let clean_alt = alt.split_whitespace().collect::<Vec<_>>().join(" ");
    out.push_str("<img");
    if let Some(safe_src) = sanitize_url(dest_url, true) {
        let _ = write!(out, " src=\"{}\"", escape_attr_str(&safe_src));
    }
    if !title.is_empty() {
        let _ = write!(out, " title=\"{}\"", escape_attr_str(title));
    }
    let _ = write!(out, " alt=\"{}\" />", escape_attr_str(&clean_alt));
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

/// Renders inline Markdown text with Obsidian `==highlights==`, Obsidian `#tags` pills,
/// and GFM bare-URL autolinks (`https://...` / `http://...`), skipping nested links/tags
/// when already inside an `<a>` element.
fn render_inline_text(text: &str, in_link: bool, out: &mut String) {
    if !text.contains("==") {
        render_urls_and_tags(text, in_link, out);
        return;
    }
    let mut rest = text;
    while let Some(start) = rest.find("==") {
        render_urls_and_tags(&rest[..start], in_link, out);
        let after = &rest[start + 2..];
        if let Some(end) = after.find("==") {
            if end > 0 {
                out.push_str("<mark>");
                render_urls_and_tags(&after[..end], in_link, out);
                out.push_str("</mark>");
                rest = &after[end + 2..];
                continue;
            }
        }
        out.push_str("==");
        rest = after;
    }
    render_urls_and_tags(rest, in_link, out);
}

fn render_urls_and_tags(text: &str, in_link: bool, out: &mut String) {
    if in_link || (!text.contains('#') && !text.contains("http://") && !text.contains("https://")) {
        out.push_str(&escape_html_str(text));
        return;
    }

    let bytes = text.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    let mut plain_start = 0;
    // Watermark for rejected bare-URL runs so non-matching http:// runs are never rescanned (O(N)).
    let mut url_dead_until: usize = 0;

    while i < len {
        // 1. Bare URL autolink: http:// or https:// at a clean boundary
        if i >= url_dead_until
            && bytes[i] == b'h'
            && (text[i..].starts_with("https://") || text[i..].starts_with("http://"))
            && is_url_boundary(text, i)
        {
            match scan_bare_url(text, i) {
                BareUrlScan::Matched { url, end_idx } => {
                    if let Some(safe_href) = sanitize_url(url, false) {
                        if plain_start < i {
                            out.push_str(&escape_html_str(&text[plain_start..i]));
                        }
                        let _ = write!(
                            out,
                            "<a href=\"{}\">{}</a>",
                            escape_attr_str(&safe_href),
                            escape_html_str(url)
                        );
                        i = end_idx;
                        plain_start = i;
                        continue;
                    } else {
                        url_dead_until = end_idx;
                    }
                }
                BareUrlScan::Rejected { raw_end } => {
                    url_dead_until = raw_end;
                }
            }
        }

        // 2. Obsidian #tag pill at a clean boundary
        if bytes[i] == b'#' && is_tag_boundary(text, i) {
            if let Some((tag_slice, end_idx)) = scan_obsidian_tag(text, i) {
                if plain_start < i {
                    out.push_str(&escape_html_str(&text[plain_start..i]));
                }
                let _ = write!(
                    out,
                    "<span class=\"ml-tag\">{}</span>",
                    escape_html_str(tag_slice)
                );
                i = end_idx;
                plain_start = i;
                continue;
            }
        }

        let ch = text[i..].chars().next().unwrap();
        i += ch.len_utf8();
    }

    if plain_start < len {
        out.push_str(&escape_html_str(&text[plain_start..]));
    }
}

fn is_url_boundary(text: &str, idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    match text[..idx].chars().next_back() {
        Some(c) => c.is_whitespace() || matches!(c, '(' | '[' | '{' | '<' | ',' | ';'),
        None => true,
    }
}

enum BareUrlScan<'a> {
    Matched { url: &'a str, end_idx: usize },
    Rejected { raw_end: usize },
}

fn scan_bare_url(text: &str, start: usize) -> BareUrlScan<'_> {
    let rest = &text[start..];
    let scheme_len = if rest.starts_with("https://") {
        8
    } else if rest.starts_with("http://") {
        7
    } else {
        return BareUrlScan::Rejected { raw_end: start + 1 };
    };

    // Scan authority (host[:port]) up to `/`, `?`, `#`, whitespace, or any non-authority char.
    // Stopping immediately at `,`, `;`, `(`, `)`, etc. avoids merging `http://a,https://good.test`
    // into one URL and keeps rejected-URL runs strictly O(N).
    let bytes = rest.as_bytes();
    let mut auth_end = scheme_len;
    while auth_end < bytes.len() {
        let b = bytes[auth_end];
        if b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b':') {
            auth_end += 1;
        } else {
            break;
        }
    }

    let raw_auth = &rest[scheme_len..auth_end];
    let has_path = auth_end < bytes.len() && matches!(bytes[auth_end], b'/' | b'?' | b'#');
    let trimmed_auth = if has_path {
        raw_auth
    } else {
        raw_auth.trim_end_matches(|c| matches!(c, '.' | ':'))
    };

    if !is_valid_bare_url_authority(trimmed_auth) {
        return BareUrlScan::Rejected {
            raw_end: start + auth_end,
        };
    }

    let mut end = if has_path {
        let mut e = auth_end;
        for ch in rest[auth_end..].chars() {
            if ch.is_whitespace()
                || matches!(ch, '<' | '>' | '"' | '\'' | '{' | '}' | '|' | '\\' | '^' | '`')
            {
                break;
            }
            e += ch.len_utf8();
        }
        e
    } else {
        scheme_len + trimmed_auth.len()
    };

    let mut candidate = &rest[..end];
    if has_path {
        // Pre-count delimiter balances once so trimming stays strictly O(N).
        let mut paren_opens: usize = 0;
        let mut paren_closes: usize = 0;
        let mut bracket_opens: usize = 0;
        let mut bracket_closes: usize = 0;
        for &b in candidate.as_bytes() {
            match b {
                b'(' => paren_opens += 1,
                b')' => paren_closes += 1,
                b'[' => bracket_opens += 1,
                b']' => bracket_closes += 1,
                _ => {}
            }
        }
        // Trim common trailing sentence punctuation and unbalanced closing parens/brackets
        while let Some(last) = candidate.chars().next_back() {
            let should_strip = match last {
                '.' | ',' | ';' | ':' | '!' | '?' => true,
                ')' if paren_closes > paren_opens => {
                    paren_closes -= 1;
                    true
                }
                ']' if bracket_closes > bracket_opens => {
                    bracket_closes -= 1;
                    true
                }
                _ => false,
            };
            if should_strip {
                candidate = &candidate[..candidate.len() - last.len_utf8()];
            } else {
                break;
            }
        }
        end = candidate.len();
    }

    BareUrlScan::Matched {
        url: candidate,
        end_idx: start + end,
    }
}

fn is_valid_bare_url_authority(auth: &str) -> bool {
    if auth.is_empty() {
        return false;
    }
    let (host, port) = match auth.rsplit_once(':') {
        Some((h, p)) => (h, Some(p)),
        None => (auth, None),
    };
    if let Some(p) = port {
        if p.is_empty() || p.len() > 5 || !p.bytes().all(|b| b.is_ascii_digit()) {
            return false;
        }
    }
    if host.is_empty()
        || !host.contains('.')
        || host.starts_with('.')
        || host.ends_with('.')
        || host.contains("..")
        || host.contains(':')
    {
        return false;
    }
    host.split('.')
        .all(|label| !label.is_empty() && !label.starts_with('-') && !label.ends_with('-'))
}

fn is_tag_boundary(text: &str, idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    match text[..idx].chars().next_back() {
        Some(c) => {
            c.is_whitespace()
                || matches!(c, '(' | '[' | '{' | ',' | ';' | '—' | '–' | '·' | '•')
        }
        None => true,
    }
}

fn scan_obsidian_tag(text: &str, hash_idx: usize) -> Option<(&str, usize)> {
    let after = &text[hash_idx + 1..];
    if after.is_empty() {
        return None;
    }
    let mut end = 0;
    for ch in after.chars() {
        if ch.is_alphanumeric() || matches!(ch, '_' | '-' | '/') {
            end += ch.len_utf8();
        } else {
            break;
        }
    }
    let mut body = &after[..end];
    // Trim trailing slashes/hyphens
    while body.ends_with('/') || body.ends_with('-') {
        body = &body[..body.len() - 1];
    }
    if body.is_empty() || body.starts_with('/') || body.contains("//") {
        return None;
    }
    // Must contain at least one letter (so #123 issue numbers are not tags)
    if !body.chars().any(|c| c.is_alphabetic()) {
        return None;
    }
    // Exclude CSS hex color literals (#fff, #ffff, #0969da, #1f2328ff)
    if matches!(body.len(), 3 | 4 | 6 | 8) && body.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let full_end = hash_idx + 1 + body.len();
    Some((&text[hash_idx..full_end], full_end))
}

const MAX_MATH_LEN: usize = 8_192;

fn render_math(latex: &str, display: bool, out: &mut String) {
    let trimmed = latex.trim();
    let style = if display {
        latex2mathml::DisplayStyle::Block
    } else {
        latex2mathml::DisplayStyle::Inline
    };
    let converted = if trimmed.len() <= MAX_MATH_LEN {
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            latex2mathml::latex_to_mathml(trimmed, style)
        }))
        .ok()
        .and_then(Result::ok)
    } else {
        None
    };

    match converted {
        Some(mml) => {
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
        None => {
            if display {
                let _ = write!(
                    out,
                    "<pre class=\"ml-math-fallback\"><code>{}</code></pre>\n",
                    escape_html_str(trimmed)
                );
            } else {
                let _ = write!(
                    out,
                    "<code class=\"ml-inline-code\">{}</code>",
                    escape_html_str(trimmed)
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

enum FmValue {
    Scalar(String),
    Multiline(Vec<String>),
    List(Vec<String>),
}

fn strip_yaml_quotes(s: &str) -> &str {
    let t = s.trim();
    if t.len() >= 2
        && ((t.starts_with('"') && t.ends_with('"')) || (t.starts_with('\'') && t.ends_with('\'')))
    {
        &t[1..t.len() - 1]
    } else {
        t
    }
}

fn parse_inline_yaml_list(v: &str) -> Option<Vec<String>> {
    let t = v.trim();
    if !(t.starts_with('[') && t.ends_with(']')) {
        return None;
    }
    let inner = t[1..t.len() - 1].trim();
    if inner.is_empty() {
        return Some(Vec::new());
    }
    let mut items = Vec::new();
    let mut quote: Option<char> = None;
    let mut escaped = false;
    let mut start = 0;

    for (idx, ch) in inner.char_indices() {
        if escaped {
            escaped = false;
            continue;
        }
        match quote {
            Some(q) => {
                if q == '"' && ch == '\\' {
                    escaped = true;
                } else if ch == q {
                    quote = None;
                }
            }
            None => {
                if ch == '"' || ch == '\'' {
                    quote = Some(ch);
                } else if ch == ',' {
                    let item = strip_yaml_quotes(&inner[start..idx]).to_string();
                    if !item.is_empty() {
                        items.push(item);
                    }
                    start = idx + 1;
                }
            }
        }
    }
    let last = strip_yaml_quotes(&inner[start..]).to_string();
    if !last.is_empty() {
        items.push(last);
    }
    Some(items)
}

fn render_frontmatter(raw: &str, out: &mut String) {
    let mut rows: Vec<(String, FmValue)> = Vec::new();
    let lines: Vec<&str> = raw.lines().collect();
    let mut idx = 0;

    while idx < lines.len() {
        let line = lines[idx];
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            idx += 1;
            continue;
        }

        // Only parse top-level keys (indent == 0, not list items)
        let indent = line.len() - line.trim_start_matches([' ', '\t']).len();
        if indent > 0 || trimmed.starts_with("- ") || trimmed == "-" {
            idx += 1;
            continue;
        }

        let Some((raw_k, raw_v)) = line.split_once(':') else {
            idx += 1;
            continue;
        };
        let key = raw_k.trim().to_string();
        if key.is_empty() {
            idx += 1;
            continue;
        }
        let val = raw_v.trim();
        idx += 1;

        if matches!(val, "|" | "|-" | "|+" | ">" | ">-" | ">+") {
            let folded = val.starts_with('>');
            let mut block_lines: Vec<String> = Vec::new();
            while idx < lines.len() {
                let next = lines[idx];
                let next_indent = next.len() - next.trim_start_matches([' ', '\t']).len();
                if next.trim().is_empty() {
                    block_lines.push(String::new());
                    idx += 1;
                } else if next_indent > 0 {
                    block_lines.push(next.trim().to_string());
                    idx += 1;
                } else {
                    break;
                }
            }
            while block_lines.last().is_some_and(|l| l.is_empty()) {
                block_lines.pop();
            }
            if folded {
                let joined = block_lines
                    .into_iter()
                    .filter(|l| !l.is_empty())
                    .collect::<Vec<_>>()
                    .join(" ");
                rows.push((key, FmValue::Scalar(joined)));
            } else {
                rows.push((key, FmValue::Multiline(block_lines)));
            }
        } else if val.is_empty() {
            // Collect indented block list items or indented sub-lines
            let mut list_items: Vec<String> = Vec::new();
            let mut sub_lines: Vec<String> = Vec::new();
            while idx < lines.len() {
                let next = lines[idx];
                let nt = next.trim();
                if nt.is_empty() {
                    idx += 1;
                    continue;
                }
                if nt.starts_with('#') {
                    idx += 1;
                    continue;
                }
                let next_indent = next.len() - next.trim_start_matches([' ', '\t']).len();
                if next_indent == 0 && !nt.starts_with("- ") && nt != "-" {
                    break;
                }
                if let Some(item) = nt.strip_prefix("- ") {
                    let clean = strip_yaml_quotes(item);
                    if !clean.is_empty() {
                        list_items.push(clean.to_string());
                    }
                } else {
                    sub_lines.push(nt.to_string());
                }
                idx += 1;
            }
            if !list_items.is_empty() {
                rows.push((key, FmValue::List(list_items)));
            } else if !sub_lines.is_empty() {
                rows.push((key, FmValue::Multiline(sub_lines)));
            } else {
                rows.push((key, FmValue::Scalar(String::new())));
            }
        } else if let Some(items) = parse_inline_yaml_list(val) {
            rows.push((key, FmValue::List(items)));
        } else {
            rows.push((key, FmValue::Scalar(strip_yaml_quotes(val).to_string())));
        }
    }

    if rows.is_empty() {
        return;
    }

    out.push_str("<div class=\"ml-frontmatter\"><table><tbody>");
    for (k, v) in rows {
        let is_tag_key = matches!(k.to_ascii_lowercase().as_str(), "tags" | "tag");
        let _ = write!(out, "<tr><th>{}</th><td>", escape_html_str(&k));
        match v {
            FmValue::Scalar(s) => {
                out.push_str(&escape_html_str(&s));
            }
            FmValue::Multiline(lines) => {
                for (i, l) in lines.iter().enumerate() {
                    if i > 0 {
                        out.push_str("<br />");
                    }
                    out.push_str(&escape_html_str(l));
                }
            }
            FmValue::List(items) => {
                if is_tag_key {
                    for (i, item) in items.iter().enumerate() {
                        if i > 0 {
                            out.push(' ');
                        }
                        let _ = write!(
                            out,
                            "<span class=\"ml-fm-tag\">{}</span>",
                            escape_html_str(item)
                        );
                    }
                } else {
                    out.push_str(&escape_html_str(&items.join(", ")));
                }
            }
        }
        out.push_str("</td></tr>");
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

fn default_callout_label(raw_kind: &str) -> String {
    match raw_kind.to_ascii_lowercase().as_str() {
        "tldr" => "TL;DR".to_string(),
        "faq" => "FAQ".to_string(),
        other => {
            let mut chars = other.chars();
            match chars.next() {
                Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
                None => String::new(),
            }
        }
    }
}

fn parse_obsidian_callout_str<'a>(text: &'a str) -> Option<(&'static str, String, &'a str)> {
    let s = text.trim_start();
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
    let after = after
        .strip_prefix('+')
        .or_else(|| after.strip_prefix('-'))
        .unwrap_or(after);
    let (first_line, rest) = match after.find('\n') {
        Some(nl) => (&after[..nl], &after[nl + 1..]),
        None => (after, ""),
    };
    let title = if first_line.trim().is_empty() {
        default_callout_label(raw_kind)
    } else {
        first_line.trim().to_string()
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
    let theme_css = match cfg.theme {
        Theme::GitHub => THEME_GITHUB_CSS,
        Theme::WarmPaper => THEME_PAPER_CSS,
        Theme::HighContrast => THEME_CONTRAST_CSS,
    };
    let mut html = String::with_capacity(body.len() + BASE_CSS.len() + theme_css.len() + 640);
    html.push_str("<!DOCTYPE html>\n<html lang=\"en\" data-theme=\"");
    html.push_str(cfg.theme.css_name());
    html.push_str("\">\n<head>\n<meta charset=\"utf-8\" />\n");
    html.push_str("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n");
    html.push_str(
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none';\" />\n",
    );
    html.push_str("<style>\n");
    let _ = writeln!(html, ":root {{ --ml-font-size: {}px; }}", cfg.base_font_size);
    html.push_str(theme_css);
    html.push_str(BASE_CSS);
    if cfg.thumbnail_mode {
        html.push_str(
            "body { padding: 14px 18px; max-width: none; } .ml-footer { display: none; }\n",
        );
    }
    html.push_str("</style>\n</head>\n<body>\n<article class=\"ml-doc\">\n");
    html.push_str(body);
    html.push_str("</article>\n");
    if cfg.show_footer && !cfg.thumbnail_mode {
        #[cfg(feature = "mas")]
        html.push_str("<footer class=\"ml-footer\">MarkLook by <strong>SmolkApps</strong></footer>\n");
        #[cfg(not(feature = "mas"))]
        html.push_str(
            "<footer class=\"ml-footer\">MarkLook by <strong>SmolkApps</strong> &middot; <a href=\"https://ko-fi.com/msmolkin\">ko-fi.com/msmolkin</a></footer>\n",
        );
    }
    html.push_str("</body>\n</html>\n");
    html
}

const THEME_GITHUB_CSS: &str = r#"
:root {
  color-scheme: light dark;
  --font-body: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
  --bg: #ffffff;
  --fg: #1f2328;
  --muted: #59636e;
  --border: #d1d9e0;
  --subtle: #f6f8fa;
  --accent: #0969da;
  --tag-bg: #ddf4ff;
  --tag-fg: #0550ae;
  --tag-border: #b6e3ff;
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
    --tag-bg: #12263a;
    --tag-fg: #79c0ff;
    --tag-border: #1f4264;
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
"#;

const THEME_PAPER_CSS: &str = r#"
:root {
  color-scheme: light dark;
  --font-body: "New York", Georgia, "Iowan Old Style", -apple-system, serif;
  --bg: #faf7f0;
  --fg: #26221c;
  --muted: #685f52;
  --border: #ddd4c3;
  --subtle: #f1ebe0;
  --accent: #8f3d1e;
  --tag-bg: #efe4d3;
  --tag-fg: #6b2d14;
  --tag-border: #d9c6ad;
  --mark-bg: #f6e18b;
  --mark-fg: #26221c;
  --note: #275d8b;
  --tip: #2c6e49;
  --important: #6c4675;
  --warning: #9a5b13;
  --caution: #a92828;
  --tok-kw: #9e2a2b;
  --tok-str: #285943;
  --tok-cmt: #7c7265;
  --tok-num: #1d4e89;
  --tok-fn: #6c4675;
  --tok-type: #8f3d1e;
  --tok-prop: #2c6e49;
  --tok-meta: #6c4675;
  --tok-add: #2c6e49;
  --tok-del: #a92828;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #1c1916;
    --fg: #ebe5da;
    --muted: #a69c8e;
    --border: #3a342d;
    --subtle: #25211d;
    --accent: #e09165;
    --tag-bg: #32281f;
    --tag-fg: #ebad88;
    --tag-border: #513e2f;
    --mark-bg: #5c4b18;
    --mark-fg: #f7ebd2;
    --note: #7ab3e0;
    --tip: #6fc291;
    --important: #c9a0dc;
    --warning: #e0ad58;
    --caution: #e87c7c;
    --tok-kw: #eb8a82;
    --tok-str: #9ad1b0;
    --tok-cmt: #9d9284;
    --tok-num: #8ec0e8;
    --tok-fn: #d5b4e8;
    --tok-type: #f0b07a;
    --tok-prop: #9ad1b0;
    --tok-meta: #d5b4e8;
    --tok-add: #9ad1b0;
    --tok-del: #eb8a82;
  }
}
"#;

const THEME_CONTRAST_CSS: &str = r#"
:root {
  color-scheme: light dark;
  --font-body: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
  --bg: #ffffff;
  --fg: #000000;
  --muted: #333333;
  --border: #000000;
  --subtle: #f2f2f2;
  --accent: #0044cc;
  --tag-bg: #e6f0ff;
  --tag-fg: #002b80;
  --tag-border: #0044cc;
  --mark-bg: #ffe600;
  --mark-fg: #000000;
  --note: #0044cc;
  --tip: #006622;
  --important: #5a189a;
  --warning: #7a4400;
  --caution: #b30000;
  --tok-kw: #b30000;
  --tok-str: #004499;
  --tok-cmt: #444444;
  --tok-num: #004499;
  --tok-fn: #5a189a;
  --tok-type: #7a3800;
  --tok-prop: #006622;
  --tok-meta: #5a189a;
  --tok-add: #006622;
  --tok-del: #b30000;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #000000;
    --fg: #ffffff;
    --muted: #d0d0d0;
    --border: #ffffff;
    --subtle: #141414;
    --accent: #7cc4ff;
    --tag-bg: #0b2239;
    --tag-fg: #b3ddff;
    --tag-border: #7cc4ff;
    --mark-bg: #ffe600;
    --mark-fg: #000000;
    --note: #7cc4ff;
    --tip: #5ce68a;
    --important: #d7a6ff;
    --warning: #ffd166;
    --caution: #ff8585;
    --tok-kw: #ff8f8f;
    --tok-str: #9ad1ff;
    --tok-cmt: #c2c2c2;
    --tok-num: #7cc4ff;
    --tok-fn: #e0b3ff;
    --tok-type: #ffc285;
    --tok-prop: #7ef2a4;
    --tok-meta: #e0b3ff;
    --tok-add: #7ef2a4;
    --tok-del: #ff8f8f;
  }
}
"#;

const BASE_CSS: &str = r#"
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--bg);
  color: var(--fg);
  font-family: var(--font-body);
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
  unicode-bidi: plaintext;
}
h1 { font-size: 1.85em; padding-bottom: 0.28em; border-bottom: 1px solid var(--border); }
h2 { font-size: 1.42em; padding-bottom: 0.22em; border-bottom: 1px solid var(--border); }
h3 { font-size: 1.18em; }
p, li { margin: 0 0 0.9em; unicode-bidi: plaintext; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
hr { border: 0; border-top: 1px solid var(--border); margin: 1.6em 0; }
ul, ol { padding-inline-start: 1.8em; margin: 0 0 0.95em; }
li { margin: 0.22em 0; }
li > input.ml-task { margin-inline-start: -1.35em; margin-inline-end: 0.35em; vertical-align: middle; }
blockquote {
  margin: 0 0 1em;
  padding: 0.25em 1em;
  color: var(--muted);
  border-inline-start: 3px solid var(--border);
}
blockquote > p:last-child { margin-bottom: 0; }
.ml-callout {
  padding: 0.7em 1em;
  border-radius: 6px;
  background: var(--subtle);
  color: var(--fg);
  border-inline-start: 4px solid var(--note);
}
.ml-callout-title {
  font-weight: 600;
  font-size: 0.92em;
  margin-bottom: 0.3em;
  color: var(--note);
}
.ml-callout-tip { border-inline-start-color: var(--tip); }
.ml-callout-tip .ml-callout-title { color: var(--tip); }
.ml-callout-important { border-inline-start-color: var(--important); }
.ml-callout-important .ml-callout-title { color: var(--important); }
.ml-callout-warning { border-inline-start-color: var(--warning); }
.ml-callout-warning .ml-callout-title { color: var(--warning); }
.ml-callout-caution { border-inline-start-color: var(--caution); }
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
.ml-tag, .ml-fm-tag {
  display: inline-block;
  color: var(--tag-fg);
  background: var(--tag-bg);
  border: 1px solid var(--tag-border);
  border-radius: 999px;
  padding: 0.02em 0.5em;
  font-size: 0.86em;
  font-weight: 500;
  line-height: 1.4;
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
  direction: ltr;
  text-align: left;
}
.ml-lines { counter-reset: line; }
.ml-line { display: block; }
.ml-line::before {
  counter-increment: line;
  content: counter(line);
  display: inline-block;
  width: 2.4em;
  margin-inline-end: 0.9em;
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
.ml-align-left { text-align: left; }
.ml-align-center { text-align: center; }
.ml-align-right { text-align: right; }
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
  text-align: start;
  font-weight: 600;
  border: 0;
  border-bottom: 1px solid var(--border);
  padding: 5px 12px;
  vertical-align: top;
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
