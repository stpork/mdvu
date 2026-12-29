use crate::navigator::{compute_diagram_cache_key, DiagramCache};
use crate::pipeline::FastScan;
use pulldown_cmark::{
    html, CodeBlockKind, CowStr, Event, HeadingLevel, Options, Parser, Tag, TagEnd,
};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TocEntry {
    pub level: u8,
    pub title: String,
    pub id: String,
}

#[derive(Debug, Clone)]
pub struct RenderedDocument {
    pub body: String,
    pub title: Option<String>,
    pub toc: Vec<TocEntry>,
    /// Runtime flags are set only for diagrams still awaiting an SVG.
    pub has_mermaid: bool,
    pub has_plantuml: bool,
    pub has_math: bool,
}

pub fn escape_html(input: &str) -> String {
    if !input
        .bytes()
        .any(|b| matches!(b, b'&' | b'<' | b'>' | b'"' | b'\''))
    {
        return input.to_string();
    }
    let mut out = String::with_capacity(input.len() + 16);
    for c in input.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(c),
        }
    }
    out
}

fn unescape_html(input: &str) -> String {
    if !FastScan::contains_ascii(input, b'&') {
        return input.to_string();
    }
    input
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
}

fn strip_html_tags(input: &str) -> String {
    if !FastScan::contains_ascii(input, b'<') {
        return input.to_string();
    }
    let mut out = String::with_capacity(input.len());
    let mut in_tag = false;
    for c in input.chars() {
        if c == '<' {
            in_tag = true;
        } else if c == '>' && in_tag {
            in_tag = false;
        } else if !in_tag {
            out.push(c);
        }
    }
    out
}

pub(crate) fn base_slug(title: &str) -> String {
    let clean: String = title
        .to_lowercase()
        .chars()
        .filter(|c| c.is_alphanumeric() || c.is_whitespace() || *c == '-' || *c == '_')
        .collect();
    let slug = clean.split_whitespace().collect::<Vec<_>>().join("-");
    if slug.is_empty() {
        "section".to_string()
    } else {
        slug
    }
}

// GFM Security Tagfilter: disarm script, iframe, textarea, title, xmp, noembed, noframes, plaintext
// Note: <style> is explicitly preserved per MDVu spec.
static DISALLOWED_TAG_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"(?s)<(/?)((?i-u:script|iframe|textarea|title|xmp|noembed|noframes|plaintext))([/ \t\r\n][^>]*|)>"#).unwrap()
});

static HTML_COMMENT: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?s)<!--.*?(?:-->|\z)").unwrap());
static HTML_HEADING: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?s)<[hH]([1-6])([ \t\r\n][^>]*)?>(.*?)</[hH]([1-6])[ \t\r\n]*>").unwrap()
});
static HTML_ID: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"[ \t\r\n][iI][dD][ \t]*=[ \t]*(?:"([^"]+)"|'([^']+)'|([^ \t\r\n>]+))"#).unwrap()
});

fn apply_tagfilter<'a>(raw_html: CowStr<'a>) -> CowStr<'a> {
    if !FastScan::contains_ascii(&raw_html, b'<') {
        return raw_html;
    }
    match DISALLOWED_TAG_RE.replace_all(&raw_html, |caps: &regex::Captures| {
        let slash = &caps[1];
        let tag_name = &caps[2];
        let rest = &caps[3];
        format!("&lt;{slash}{tag_name}{rest}>")
    }) {
        std::borrow::Cow::Borrowed(_) => raw_html,
        std::borrow::Cow::Owned(s) => CowStr::Boxed(s.into_boxed_str()),
    }
}

pub struct MarkdownParser {
    pub diagram_theme: String,
    pub enable_diagrams: bool,
}

fn diagram(renderer: &str, theme: &str, source: &str, needs_engine: &mut bool) -> Event<'static> {
    let key = compute_diagram_cache_key(renderer, theme, source);
    let html = if let Some(svg) = DiagramCache::global().read_shared(&key) {
        format!(
            r#"<figure class="diagram diagram-rendered" data-renderer="{renderer}" data-cache-key="{key}">{svg}</figure>"#
        )
    } else {
        *needs_engine = true;
        // Lazy dispatch may run after the window theme changed, before the next
        // document arrives. Render with the same resolved theme as this key.
        let theme_attr = match theme {
            "light" => r#" data-diagram-theme="light""#,
            "dark" => r#" data-diagram-theme="dark""#,
            _ => "",
        };
        format!(
            r#"<figure class="diagram diagram-pending" data-renderer="{renderer}" data-cache-key="{key}"{theme_attr}><pre>{}</pre><div class="diagram-status">Rendering diagram…</div></figure>"#,
            escape_html(source)
        )
    };
    Event::Html(html.into())
}

fn linkify_text<'a>(finder: &linkify::LinkFinder, text: CowStr<'a>) -> Event<'a> {
    use std::fmt::Write;
    let mut out = String::new();
    let mut last = 0;
    for link in finder.links(&text) {
        let raw = link.as_str();
        let prefix = if *link.kind() == linkify::LinkKind::Email {
            "mailto:"
        } else if raw.starts_with("www.") {
            "https://"
        } else if raw.contains("://") {
            ""
        } else {
            continue;
        };
        out.push_str(&escape_html(&text[last..link.start()]));
        let label = escape_html(raw);
        let _ = write!(out, r#"<a href="{prefix}{label}">{label}</a>"#);
        last = link.end();
    }
    if last == 0 {
        return Event::Text(text);
    }
    out.push_str(&escape_html(&text[last..]));
    Event::Html(out.into())
}

#[derive(Default)]
struct Headings {
    html_block: String,
    level: Option<HeadingLevel>,
    text: String,
    explicit: Option<String>,
    entries: Vec<TocEntry>,
    counts: HashMap<String, usize>,
    used: HashSet<String>,
}

impl Headings {
    fn observe(&mut self, event: &Event<'_>) {
        match event {
            Event::Start(Tag::Heading { level, id, .. }) => {
                self.level = Some(*level);
                self.explicit = id.as_ref().map(ToString::to_string);
                self.text.clear();
            }
            Event::Text(text) | Event::Code(text) if self.level.is_some() => {
                self.text.push_str(text)
            }
            Event::SoftBreak | Event::HardBreak if self.level.is_some() => self.text.push('\n'),
            Event::End(TagEnd::Heading(_)) => {
                let Some(level) = self.level.take() else {
                    return;
                };
                let title = self.text.trim().to_owned();
                let explicit = self.explicit.take();
                self.insert(level as u8, title, explicit);
            }
            // pulldown-cmark can split a raw heading (or a comment) across lines.
            Event::Html(raw)
                if !self.html_block.is_empty()
                    || raw.contains("<h")
                    || raw.contains("<H")
                    || raw.contains("<!--") =>
            {
                self.html_block.push_str(raw);
            }
            Event::End(TagEnd::HtmlBlock) if !self.html_block.is_empty() => {
                let block = std::mem::take(&mut self.html_block);
                let visible = HTML_COMMENT.replace_all(&block, "");
                for caps in HTML_HEADING.captures_iter(&visible) {
                    if caps[1] != caps[4] {
                        continue;
                    }
                    let id = caps
                        .get(2)
                        .and_then(|attrs| HTML_ID.captures(attrs.as_str()))
                        .and_then(|attrs| {
                            attrs
                                .iter()
                                .skip(1)
                                .flatten()
                                .next()
                                .map(|m| unescape_html(m.as_str()))
                        });
                    let title = unescape_html(&strip_html_tags(&caps[3])).trim().to_owned();
                    self.insert(caps[1].as_bytes()[0] - b'0', title, id);
                }
            }
            _ => {}
        }
    }

    fn insert(&mut self, level: u8, title: String, explicit: Option<String>) {
        let base = explicit.unwrap_or_else(|| base_slug(&title));
        let count = self.counts.entry(base.clone()).or_default();
        let id = loop {
            let id = if *count == 0 {
                base.clone()
            } else {
                format!("{base}-{count}")
            };
            *count += 1;
            if self.used.insert(id.clone()) {
                break id;
            }
        };
        self.entries.push(TocEntry { level, title, id });
    }
}

// Recognize a callout only at the start of a real block quote. Keep its title
// in the Markdown event stream so inline code and emphasis stay intact.
#[derive(Clone, Copy)]
enum Callout {
    Aside,
    Details,
}
impl Callout {
    fn open(line: &str) -> Option<(Self, usize, String)> {
        let marker = line.strip_prefix('>')?.trim_start().strip_prefix("[!")?;
        let (kind, tail) = marker.split_once(']')?;
        if kind.is_empty() || !kind.bytes().all(|b| b.is_ascii_alphabetic()) {
            return None;
        }
        let (mode, open, tail) = match tail.as_bytes().first() {
            Some(b'+') => (Self::Details, " open", &tail[1..]),
            Some(b'-') => (Self::Details, "", &tail[1..]),
            _ => (Self::Aside, "", tail),
        };
        let title = tail.trim_start();
        let kind = kind.to_ascii_lowercase();
        let (container, heading) = match mode {
            Self::Details => ("details", "summary"),
            Self::Aside => ("aside", "div"),
        };
        let mut html = format!(
            r#"<{container} class="callout callout-{kind}"{open}><{heading} class="callout-title">"#
        );
        if title.is_empty() {
            let mut label = kind;
            label[..1].make_ascii_uppercase();
            html.push_str(&label);
        }
        Some((mode, line.len() - title.len(), html))
    }

    fn title_end(self, paragraph: bool) -> Event<'static> {
        let end = match (self, paragraph) {
            (Self::Aside, true) => "</div><div><p>",
            (Self::Aside, false) => "</div><div>",
            (Self::Details, true) => "</summary><div><p>",
            (Self::Details, false) => "</summary><div>",
        };
        Event::Html(end.into())
    }
    fn close(self) -> Event<'static> {
        Event::Html(
            match self {
                Self::Aside => "</div></aside>\n",
                Self::Details => "</div></details>\n",
            }
            .into(),
        )
    }
}

fn events(source: &str) -> Parser<'_> {
    Parser::new_ext(
        source,
        Options::ENABLE_TABLES
            | Options::ENABLE_FOOTNOTES
            | Options::ENABLE_STRIKETHROUGH
            | Options::ENABLE_TASKLISTS
            | Options::ENABLE_HEADING_ATTRIBUTES,
    )
}

pub(crate) fn headings_only(source: &str) -> Vec<TocEntry> {
    let mut headings = Headings::default();
    for event in events(source) {
        headings.observe(&event);
    }
    headings.entries
}

// Keep escape-heavy blocks bounded without making the HTML writer dispatch
// a pair of small writes per entity. Slice only at UTF-8 boundaries.
fn code_chunk<'a>(remaining: &mut &'a str) -> Event<'a> {
    let end = remaining.floor_char_boundary(16 * 1024);
    let (chunk, tail) = remaining.split_at(end);
    *remaining = tail;
    if memchr::memchr3(b'&', b'<', b'>', chunk.as_bytes()).is_none() {
        return Event::Html(chunk.into());
    }
    let mut out = Vec::with_capacity(chunk.len() * 3);
    for &byte in chunk.as_bytes() {
        match byte {
            b'&' => out.extend_from_slice(b"&amp;"),
            b'<' => out.extend_from_slice(b"&lt;"),
            b'>' => out.extend_from_slice(b"&gt;"),
            _ => out.push(byte),
        }
    }
    Event::Html(
        String::from_utf8(out)
            .expect("only ASCII bytes replaced")
            .into(),
    )
}

impl MarkdownParser {
    pub fn new(diagram_theme: &str) -> Self {
        Self {
            diagram_theme: diagram_theme.to_string(),
            enable_diagrams: true,
        }
    }

    pub fn with_options(diagram_theme: &str, enable_diagrams: bool) -> Self {
        Self {
            diagram_theme: diagram_theme.to_string(),
            enable_diagrams,
        }
    }

    pub fn render(&self, source: &str) -> RenderedDocument {
        let mut headings = Headings::default();
        let mut inside_code_block: Option<String> = None;
        let mut code_buffer = String::new();

        let mut has_mermaid = false;
        let mut has_plantuml = false;
        let mut has_math = false;
        let mut in_math = false;
        let mut in_anchor = false;
        let diagram_theme = &self.diagram_theme;
        let enable_diagrams = self.enable_diagrams;

        let mut link_depth = 0usize;
        let mut finder = linkify::LinkFinder::new();
        finder.url_must_have_scheme(false);
        finder.kinds(&[linkify::LinkKind::Url, linkify::LinkKind::Email]);
        let mut quotes = Vec::new();
        let mut title_start = None;
        let mut input = events(source).into_offset_iter();
        let mut pending = "";
        let stream = std::iter::from_fn(|| {
            if !pending.is_empty() {
                return Some(code_chunk(&mut pending));
            }
            input.find_map(|(event, range)| {
                if let Event::Start(Tag::BlockQuote(_)) = event {
                    let line = source[range.clone()].lines().next().unwrap_or("");
                    if let Some((kind, offset, html)) = Callout::open(line) {
                        quotes.push(Some(kind));
                        title_start = Some((kind, range.start + offset));
                        return Some(Event::Html(html.into()));
                    }
                    quotes.push(None);
                }
                if let Event::End(TagEnd::BlockQuote(_)) = event {
                    title_start = None;
                    if let Some(kind) = quotes.pop().flatten() {
                        return Some(kind.close());
                    }
                }
                if let Some((kind, start)) = title_start {
                    match event {
                        Event::Start(Tag::Paragraph) => return None,
                        Event::SoftBreak | Event::HardBreak | Event::End(TagEnd::Paragraph) => {
                            title_start = None;
                            return Some(kind.title_end(!matches!(event, Event::End(_))));
                        }
                        Event::Text(ref text) if range.start < start && start < range.end => {
                            // The folding marker may share a text event with the title.
                            // Remove only the parsed prefix, preserving signs in the title.
                            let prefix = &source[range.start..start];
                            let title = text.strip_prefix(prefix).unwrap_or(text);
                            return Some(Event::Text(title.to_owned().into()));
                        }
                        _ if range.end <= start => return None,
                        _ => {}
                    }
                }
                headings.observe(&event);
                match event {
                    Event::Html(raw) => {
                        has_math |= raw.contains("<div class=\"math-display\">")
                            || raw.contains("<span class=\"math-inline\">");
                        Some(Event::Html(apply_tagfilter(raw)))
                    }
                    Event::InlineHtml(raw) => {
                        if raw.starts_with("<span class=\"math-inline\">")
                            || raw.starts_with("<div class=\"math-display\">")
                        {
                            has_math = true;
                            in_math = true;
                        } else if in_math && matches!(raw.as_ref(), "</span>" | "</div>") {
                            in_math = false;
                        } else if raw.get(..2).is_some_and(|s| s.eq_ignore_ascii_case("<a"))
                            && raw
                                .as_bytes()
                                .get(2)
                                .is_some_and(|c| *c == b'>' || c.is_ascii_whitespace())
                        {
                            in_anchor = true;
                        } else if raw
                            .strip_suffix('>')
                            .is_some_and(|s| s.trim_end().eq_ignore_ascii_case("</a"))
                        {
                            in_anchor = false;
                        }
                        Some(Event::InlineHtml(apply_tagfilter(raw)))
                    }
                    Event::Start(Tag::CodeBlock(kind)) => {
                        let lang = match kind {
                            CodeBlockKind::Fenced(info) => info
                                .split_whitespace()
                                .next()
                                .unwrap_or("")
                                .to_ascii_lowercase(),
                            CodeBlockKind::Indented => String::new(),
                        };
                        if matches!(lang.as_str(), "math" | "latex" | "katex")
                            || (enable_diagrams
                                && matches!(
                                    lang.as_str(),
                                    "mermaid" | "zenuml" | "plantuml" | "puml" | "dot" | "graphviz"
                                ))
                        {
                            inside_code_block = Some(lang);
                            code_buffer.clear();
                            None
                        } else {
                            inside_code_block = Some(String::new());
                            let start = if lang.is_empty() {
                                "<pre><code>".to_owned()
                            } else {
                                format!(r#"<pre><code class="language-{}">"#, escape_html(&lang))
                            };
                            Some(Event::Html(start.into()))
                        }
                    }
                    Event::End(TagEnd::CodeBlock) => {
                        let clean_lang = inside_code_block.take()?;
                        if clean_lang.is_empty() {
                            return Some(Event::Html("</code></pre>".into()));
                        }
                        let trimmed_code = code_buffer.trim_matches(|c| c == '\n' || c == '\r');

                        if enable_diagrams && (clean_lang == "mermaid" || clean_lang == "zenuml") {
                            let diagram_source = if clean_lang == "zenuml"
                                && trimmed_code.lines().next().map(str::trim) != Some("zenuml")
                            {
                                CowStr::from(format!("zenuml\n{trimmed_code}"))
                            } else {
                                CowStr::from(trimmed_code)
                            };
                            Some(diagram(
                                "mermaid",
                                diagram_theme,
                                &diagram_source,
                                &mut has_mermaid,
                            ))
                        } else if enable_diagrams
                            && matches!(
                                clean_lang.as_str(),
                                "plantuml" | "puml" | "dot" | "graphviz"
                            )
                        {
                            let source = if matches!(clean_lang.as_str(), "dot" | "graphviz") {
                                CowStr::from(format!("@startdot\n{trimmed_code}\n@enddot"))
                            } else {
                                CowStr::from(trimmed_code)
                            };
                            Some(diagram(
                                "plantuml",
                                diagram_theme,
                                &source,
                                &mut has_plantuml,
                            ))
                        } else {
                            has_math = true;
                            let html = format!(
                                "<div class=\"math-display\">{}</div>",
                                escape_html(trimmed_code)
                            );
                            Some(Event::Html(html.into()))
                        }
                    }
                    Event::Text(text) if inside_code_block.is_some() => {
                        if inside_code_block.as_deref() == Some("") {
                            if let CowStr::Borrowed(raw) = text {
                                if raw.len() >= 1024 {
                                    pending = raw;
                                    return Some(code_chunk(&mut pending));
                                }
                            }
                            Some(Event::Text(text))
                        } else {
                            code_buffer.push_str(&text);
                            None
                        }
                    }
                    Event::Start(Tag::Link { .. } | Tag::Image { .. }) => {
                        link_depth += 1;
                        Some(event)
                    }
                    Event::End(TagEnd::Link | TagEnd::Image) => {
                        link_depth = link_depth.saturating_sub(1);
                        Some(event)
                    }
                    Event::Text(text)
                        if link_depth == 0
                            && !in_anchor
                            && !in_math
                            && headings.level.is_none()
                            && memchr::memchr3(b'@', b'.', b':', text.as_bytes()).is_some() =>
                    {
                        Some(linkify_text(&finder, text))
                    }
                    _ => Some(event),
                }
            })
        });

        let mut html_out = String::with_capacity(source.len() + source.len() / 2);
        html::push_html(&mut html_out, stream);

        let toc = headings.entries;
        let doc_title = toc
            .iter()
            .find(|h| h.level == 1 && !h.title.is_empty())
            .map(|h| h.title.clone());

        RenderedDocument {
            body: html_out,
            title: doc_title,
            toc,
            has_mermaid,
            has_plantuml,
            has_math,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn streamed_code_matches_html_writer_across_utf8_and_chunk_boundaries() {
        let parser = MarkdownParser::new("light");
        for size in [1022, 1023, 1024, 16381, 16382, 16383, 16384, 32767] {
            let prefix = "x".repeat(size);
            for code in [
                prefix.clone(),
                format!("{prefix}🦊Привет &<> \"' </code><script>&lt;"),
                format!("{prefix}{}", "é&<abcd>\n".repeat(4096)),
            ] {
                let markdown = format!("~~~text\n{code}\n~~~\n\nAfter *code*.");
                let mut expected = String::new();
                html::push_html(&mut expected, events(&markdown));
                let rendered = parser.render(&markdown);
                assert_eq!(
                    rendered.body.trim_end(),
                    expected.trim_end(),
                    "prefix {size}"
                );
            }
        }
    }

    #[test]
    fn test_tagfilter_disarms_script_while_preserving_style() {
        let md = "<style>body { color: red; }</style>\n\n<script>alert(1)</script>\n\n<iframe src=\"evil.com\"></iframe>";
        let parser = MarkdownParser::new("light");
        let doc = parser.render(md);
        assert!(doc.body.contains("<style>body { color: red; }</style>"));
        assert!(!doc.body.contains("<script>"));
        assert!(doc.body.contains("&lt;script>alert(1)&lt;/script>"));
        assert!(!doc.body.contains("<iframe"));
        assert!(doc
            .body
            .contains("&lt;iframe src=\"evil.com\">&lt;/iframe>"));
    }

    #[test]
    fn test_tagfilter_disarms_inline_and_multiline_script() {
        let md =
            "Inline <script>alert(1)</script> here and <script\nsrc=\"malicious.js\">\n</script>";
        let parser = MarkdownParser::new("light");
        let doc = parser.render(md);
        assert!(!doc.body.contains("<script"));
        assert!(doc.body.contains("&lt;script>"));
        assert!(doc.body.contains("&lt;script\nsrc=\"malicious.js\">"));
        assert!(doc.body.contains("&lt;/script>"));
    }

    #[test]
    fn test_tagfilter_does_not_break_safe_or_custom_tags() {
        let md = "<scripting>custom tag</scripting> and <div>allowed block</div>";
        let parser = MarkdownParser::new("light");
        let doc = parser.render(md);
        assert!(doc.body.contains("<scripting>"));
        assert!(doc.body.contains("<div>allowed block</div>"));
    }

    #[test]
    fn test_duplicate_heading_slug_generation_and_inline_code() {
        let md = "# Introduction\n\n## Section\n\n## Section\n\n## Section\n\n## Section 1\n\n## Using `mdvu`\n";
        let parser = MarkdownParser::new("light");
        let doc = parser.render(md);
        let ids: Vec<&str> = doc.toc.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(
            ids,
            vec![
                "introduction",
                "section",
                "section-1",
                "section-2",
                "section-1-1",
                "using-mdvu"
            ]
        );
        assert_eq!(doc.toc[5].title, "Using mdvu");
    }

    #[test]
    fn test_diagram_cache_key_collision_resistance() {
        let key1 = compute_diagram_cache_key("mermaid", "light", "graph TD\n  A --> B");
        let key2 = compute_diagram_cache_key("mermaid", "light", "graph TD\n  C --> D");
        assert_eq!(key1.len(), 64);
        assert_ne!(key1, key2);
    }

    #[test]
    fn test_raw_html_h1_title_extraction() {
        let parser = MarkdownParser::new("light");
        let doc =
            parser.render("<h1><img src=\"icon.png\" alt=\"icon\"/> Document &lt;Special&gt;</h1>");
        assert_eq!(doc.title.as_deref(), Some("Document <Special>"));
    }
    #[test]
    fn standalone_zenuml_reuses_mermaid_renderer_and_cache_key() {
        let parser = MarkdownParser::new("light");
        let body = "Reader.open() {\n  Viewer.parse()\n}";
        let mermaid = parser.render(&format!("```mermaid\nzenuml\n{body}\n```"));
        for source in [
            format!("```zenuml\n{body}\n```"),
            format!("```zenuml\nzenuml\n{body}\n```"),
        ] {
            let standalone = parser.render(&source);
            assert!(standalone.has_mermaid);
            assert!(!standalone.has_plantuml);
            assert_eq!(standalone.body, mermaid.body);
        }
    }
}
