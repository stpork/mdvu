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
        .chars()
        .filter(|c| c.is_alphanumeric() || c.is_whitespace() || *c == '-' || *c == '_')
        .flat_map(char::to_lowercase)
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

static RAW_H1_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)<(?i-u:h1)(?:[ \t\r\n][^>]*)?>(.*?)</(?i-u:h1)>"#).unwrap());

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
    let html = if let Some(svg) = DiagramCache::global().read(&key) {
        format!(
            r#"<figure class="diagram diagram-rendered" data-renderer="{renderer}" data-cache-key="{key}">{svg}</figure>"#
        )
    } else {
        *needs_engine = true;
        format!(
            r#"<figure class="diagram diagram-pending" data-renderer="{renderer}" data-cache-key="{key}"><pre>{}</pre><div class="diagram-status">Rendering diagram…</div></figure>"#,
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
            Event::End(TagEnd::Heading(_)) => {
                let Some(level) = self.level.take() else {
                    return;
                };
                let title = self.text.trim().to_owned();
                let base = self.explicit.take().unwrap_or_else(|| base_slug(&title));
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
                self.entries.push(TocEntry {
                    level: level as u8,
                    title,
                    id,
                });
            }
            _ => {}
        }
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
        let stream = events(source).filter_map(|event| {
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
                    } else if raw.eq_ignore_ascii_case("</a>") {
                        in_anchor = false;
                    }
                    Some(Event::InlineHtml(apply_tagfilter(raw)))
                }
                Event::Start(Tag::CodeBlock(CodeBlockKind::Fenced(lang))) => {
                    inside_code_block = Some(lang.to_string());
                    code_buffer.clear();
                    None
                }
                Event::Start(Tag::CodeBlock(CodeBlockKind::Indented)) => {
                    inside_code_block = Some(String::new());
                    code_buffer.clear();
                    None
                }
                Event::End(TagEnd::CodeBlock) => {
                    let lang = inside_code_block.take()?;
                    let clean_lang = lang
                        .split_whitespace()
                        .next()
                        .unwrap_or("")
                        .to_ascii_lowercase();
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
                    } else if clean_lang == "math" || clean_lang == "latex" || clean_lang == "katex"
                    {
                        has_math = true;
                        let html = format!(
                            "<div class=\"math-display\">{}</div>",
                            escape_html(trimmed_code)
                        );
                        Some(Event::Html(html.into()))
                    } else {
                        let class_attr = if clean_lang.is_empty() {
                            String::new()
                        } else {
                            format!(" class=\"language-{}\"", escape_html(&clean_lang))
                        };
                        let html = format!(
                            "<pre><code{class_attr}>{}</code></pre>",
                            escape_html(&code_buffer)
                        );
                        Some(Event::Html(html.into()))
                    }
                }
                Event::Text(ref text) if inside_code_block.is_some() => {
                    code_buffer.push_str(text);
                    None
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
        });

        let mut html_out = String::with_capacity(source.len() + source.len() / 2);
        html::push_html(&mut html_out, stream);

        let toc = headings.entries;
        let mut doc_title = toc
            .iter()
            .find(|h| h.level == 1 && !h.title.is_empty())
            .map(|h| h.title.clone());
        let final_body = Self::replace_callout_blocks(html_out);

        if doc_title.is_none()
            && (FastScan::contains_token(&final_body, "<h1")
                || FastScan::contains_token(&final_body, "<H1"))
        {
            if let Some(caps) = RAW_H1_RE.captures(&final_body) {
                if let Some(m) = caps.get(1) {
                    let cleaned = unescape_html(&strip_html_tags(m.as_str()))
                        .trim()
                        .to_string();
                    if !cleaned.is_empty() {
                        doc_title = Some(cleaned);
                    }
                }
            }
        }

        RenderedDocument {
            body: final_body,
            title: doc_title,
            toc,
            has_mermaid,
            has_plantuml,
            has_math,
        }
    }

    fn replace_callout_blocks(input: String) -> String {
        let marker = "MDVU-CALLOUT-";
        if !FastScan::contains_token(&input, marker) {
            return input;
        }

        let mut result = String::with_capacity(input.len());
        let mut cursor = 0;

        while let Some(marker_rel) = input[cursor..].find(marker) {
            let marker_pos = cursor + marker_rel;

            let search_back_start = if marker_pos > cursor + 200 {
                let mut s = marker_pos - 200;
                while s < marker_pos && !input.is_char_boundary(s) {
                    s += 1;
                }
                s
            } else {
                cursor
            };

            let Some(bq_rel) = input[search_back_start..marker_pos].rfind("<blockquote>") else {
                result.push_str(&input[cursor..marker_pos + marker.len()]);
                cursor = marker_pos + marker.len();
                continue;
            };
            let bq_start = search_back_start + bq_rel;

            let mut scan = marker_pos + marker.len();
            let mut depth = 0;
            let mut bq_end = None;

            while scan < input.len() {
                if let Some(next_lt) = input[scan..].find('<') {
                    let tag_pos = scan + next_lt;
                    let rem = &input[tag_pos..];
                    if rem.starts_with("<blockquote>") {
                        depth += 1;
                        scan = tag_pos + 12;
                    } else if rem.starts_with("</blockquote>") {
                        if depth == 0 {
                            bq_end = Some(tag_pos);
                            break;
                        }
                        depth -= 1;
                        scan = tag_pos + 13;
                    } else {
                        scan = tag_pos + 1;
                    }
                } else {
                    break;
                }
            }

            let Some(bq_end_pos) = bq_end else {
                result.push_str(&input[cursor..marker_pos + marker.len()]);
                cursor = marker_pos + marker.len();
                continue;
            };

            let marker_end = marker_pos + marker.len();
            let Some(strong_end_rel) = input[marker_end..bq_end_pos].find("</strong>") else {
                result.push_str(&input[cursor..marker_end]);
                cursor = marker_end;
                continue;
            };
            let strong_end_pos = marker_end + strong_end_rel;
            let callout_type = input[marker_end..strong_end_pos]
                .trim()
                .to_ascii_lowercase();

            let fold = callout_type.ends_with(['+', '-']);
            let open = if callout_type.ends_with('+') {
                " open"
            } else {
                ""
            };
            let callout_type = callout_type.trim_end_matches(['+', '-']);
            if callout_type.is_empty() || !callout_type.bytes().all(|b| b.is_ascii_alphabetic()) {
                result.push_str(&input[cursor..marker_end]);
                cursor = marker_end;
                continue;
            }

            let Some(p_end_rel) = input[strong_end_pos..bq_end_pos].find("</p>") else {
                result.push_str(&input[cursor..marker_end]);
                cursor = marker_end;
                continue;
            };
            let p_end_pos = strong_end_pos + p_end_rel;
            let raw_title = input[strong_end_pos + 9..p_end_pos].trim();
            let title = if raw_title.is_empty() {
                let mut c = callout_type.chars();
                match c.next() {
                    None => String::new(),
                    Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
                }
            } else {
                raw_title.to_string()
            };

            let body = input[p_end_pos + 4..bq_end_pos].trim_start_matches(['\n', '\r']);
            let processed_body = if FastScan::contains_token(body, "MDVU-CALLOUT-") {
                Self::replace_callout_blocks(body.to_string())
            } else {
                body.to_string()
            };

            result.push_str(&input[cursor..bq_start]);
            let (container, heading) = if fold {
                ("details", "summary")
            } else {
                ("aside", "div")
            };
            result.push_str(&format!(
                "<{container} class=\"callout callout-{callout_type}\"{open}><{heading} class=\"callout-title\">{title}</{heading}><div>{processed_body}</div></{container}>"
            ));

            cursor = bq_end_pos + 13;
        }

        result.push_str(&input[cursor..]);
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
