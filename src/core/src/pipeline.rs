use regex::{Captures, Regex};
use std::borrow::Cow;
use std::sync::LazyLock;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum MarkdownDialect {
    #[default]
    Generic,
    Commonmark,
    Gfm,
    Obsidian,
    Docusaurus,
    Mkdocs,
    Hugo,
}

impl MarkdownDialect {
    pub fn from_str_name(s: &str) -> Option<Self> {
        let clean = s.trim().to_ascii_lowercase().replace(['-', '_'], "");
        match clean.as_str() {
            "generic" | "default" | "auto" | "automatic" => Some(Self::Generic),
            "commonmark" | "cm" => Some(Self::Commonmark),
            "gfm" | "github" => Some(Self::Gfm),
            "obsidian" => Some(Self::Obsidian),
            "docusaurus" => Some(Self::Docusaurus),
            "mkdocs" => Some(Self::Mkdocs),
            "hugo" => Some(Self::Hugo),
            _ => None,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Generic => "generic",
            Self::Commonmark => "commonmark",
            Self::Gfm => "gfm",
            Self::Obsidian => "obsidian",
            Self::Docusaurus => "docusaurus",
            Self::Mkdocs => "mkdocs",
            Self::Hugo => "hugo",
        }
    }
}

pub struct FastScan;

impl FastScan {
    #[inline(always)]
    pub fn contains_ascii(s: &str, ascii: u8) -> bool {
        memchr::memchr(ascii, s.as_bytes()).is_some()
    }

    #[inline(always)]
    pub fn count_ascii(s: &str, ascii: u8, at_least: usize) -> bool {
        let mut count = 0;
        for _ in memchr::memchr_iter(ascii, s.as_bytes()) {
            count += 1;
            if count >= at_least {
                return true;
            }
        }
        false
    }

    #[inline(always)]
    pub fn contains_token(haystack: &str, token: &str) -> bool {
        if token.is_empty() {
            return true;
        }
        if token.len() == 1 {
            return Self::contains_ascii(haystack, token.as_bytes()[0]);
        }
        memchr::memmem::find(haystack.as_bytes(), token.as_bytes()).is_some()
    }
}

pub struct MarkdownDocumentDirective;

static COMMENT_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)<!--(.*?)-->").unwrap());
static DIRECTIVE_IN_COMMENT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"(?:(?i-u:dialect|markdown[-_]dialect)[ \t]*[:=][ \t]*|--(?i-u:dialect)[ \t]+)["'`]?([a-zA-Z_-]+)["'`]?|(?:^|[^a-zA-Z0-9_])(?i-u:in)[ \t]+["'`]?([a-zA-Z_-]+)["'`]?[ \t]+(?i-u:dialect)(?:$|[^a-zA-Z0-9_])"#).unwrap()
});

impl MarkdownDocumentDirective {
    pub fn extract_dialect(source: &str) -> Option<MarkdownDialect> {
        if let Some(dialect) = Self::extract_from_front_matter(source) {
            return Some(dialect);
        }

        let prefix = if source.len() > 4096 {
            let mut end = 4096;
            while end > 0 && !source.is_char_boundary(end) {
                end -= 1;
            }
            &source[..end]
        } else {
            source
        };

        let trimmed = prefix.trim_start();
        if trimmed.starts_with("<!--") {
            if let Some(caps) = COMMENT_RE.captures(trimmed) {
                let comment_content = caps.get(1)?.as_str();
                if let Some(dir_caps) = DIRECTIVE_IN_COMMENT_RE.captures(comment_content) {
                    let val = dir_caps
                        .get(1)
                        .or_else(|| dir_caps.get(2))
                        .map(|m| m.as_str())?;
                    return MarkdownDialect::from_str_name(val);
                }
            }
        }

        None
    }

    fn extract_from_front_matter(source: &str) -> Option<MarkdownDialect> {
        let (yaml, _) = front_matter(source)?;
        for line in yaml.lines() {
            if let Some((k, v)) = line.split_once(':') {
                let key = k.trim().to_ascii_lowercase();
                if key == "dialect"
                    || key == "markdown-dialect"
                    || key == "markdown_dialect"
                    || key == "mode"
                {
                    if let Some(d) = MarkdownDialect::from_str_name(v.trim()) {
                        return Some(d);
                    }
                }
            }
        }
        None
    }
}

// Only consume a leading flat mapping. If the opening line is a thematic
// break, an unsupported YAML construct must not hide a section of the document.
fn front_matter(source: &str) -> Option<(&str, &str)> {
    let tail = source
        .strip_prefix("---\n")
        .or_else(|| source.strip_prefix("---\r\n"))?;
    let mut offset = 0;
    let mut keys = 0;
    for raw in tail.split_inclusive('\n') {
        let line = raw.trim_end_matches(['\n', '\r']);
        if line == "---" {
            return (keys > 0).then(|| (&tail[..offset], &tail[offset + raw.len()..]));
        }
        // A heading before any fields is more likely a Markdown section.
        if keys == 0 && offset > 0 && line.trim().is_empty() {
            return None;
        }
        if !line.trim().is_empty() && !line.starts_with('#') {
            if keys > 0 && line.starts_with("  - ") {
                offset += raw.len();
                continue;
            }
            let (key, value) = line.split_once(':')?;
            if key.is_empty()
                || !key
                    .chars()
                    .all(|c| c.is_alphanumeric() || matches!(c, '_' | '-' | '.'))
                || (!value.is_empty() && !value.starts_with([' ', '\t']))
            {
                return None;
            }
            keys += 1;
        }
        offset += raw.len();
    }
    None
}

pub struct CodeFenceScanner;

impl CodeFenceScanner {
    pub fn process<F>(source: &str, mut transform: F) -> String
    where
        F: FnMut(&str) -> String,
    {
        Self::process_cow(source, |chunk| Cow::Owned(transform(chunk))).into_owned()
    }

    pub fn process_cow<'a, F>(source: &'a str, transform: F) -> Cow<'a, str>
    where
        F: FnMut(&'a str) -> Cow<'a, str>,
    {
        Self::scan(source, false, transform)
    }

    fn scan<'a, F>(source: &'a str, math: bool, mut transform: F) -> Cow<'a, str>
    where
        F: FnMut(&'a str) -> Cow<'a, str>,
    {
        use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};
        let parser = Parser::new_ext(source, Options::ENABLE_TABLES);
        let mut ranges: Vec<_> = parser
            .reference_definitions()
            .iter()
            .map(|(_, def)| def.span.clone())
            .collect();
        if !math {
            // Split before escaped extension openers. CommonMark removes the backslash.
            for i in memchr::memchr_iter(b'\\', source.as_bytes()) {
                if matches!(source.as_bytes().get(i + 1), Some(b'[' | b'{' | b'!'))
                    && source.as_bytes()[..i]
                        .iter()
                        .rev()
                        .take_while(|&&b| b == b'\\')
                        .count()
                        % 2
                        == 0
                {
                    ranges.push(i..i + 2);
                }
            }
        }
        let mut block_start = None;
        let mut protected_depth = 0usize;
        for (event, range) in parser.into_offset_iter() {
            match event {
                Event::Start(Tag::CodeBlock(_) | Tag::Link { .. } | Tag::Image { .. }) => {
                    if protected_depth == 0 {
                        block_start = Some(range.start);
                    }
                    protected_depth += 1;
                }
                Event::End(TagEnd::CodeBlock | TagEnd::Link | TagEnd::Image) => {
                    protected_depth = protected_depth.saturating_sub(1);
                    if protected_depth == 0 {
                        if let Some(start) = block_start.take() {
                            ranges.push(start..range.end);
                        }
                    }
                }
                // A comparison such as $a<b>c$ looks like an inline tag.
                Event::InlineHtml(ref raw)
                    if math
                        && raw
                            .strip_prefix('<')
                            .and_then(|s| s.strip_suffix('>'))
                            .is_some_and(|s| s.bytes().all(|c| c.is_ascii_alphabetic())) => {}
                Event::Html(ref raw) | Event::InlineHtml(ref raw) if block_start.is_none() => {
                    let closing = if raw.starts_with("<span class=\"math-inline\">") {
                        Some("</span>")
                    } else if raw.starts_with("<div class=\"math-display\">") {
                        Some("</div>")
                    } else {
                        None
                    };
                    // A block event can already contain the entire formula. Looking
                    // past its closing tag would hide Markdown up to an unrelated div.
                    let end = closing
                        .filter(|tag| !raw.contains(tag))
                        .and_then(|tag| {
                            source[range.end..]
                                .find(tag)
                                .map(|n| range.end + n + tag.len())
                        })
                        .unwrap_or(range.end);
                    ranges.push(range.start..end);
                }
                Event::Code(_) if block_start.is_none() => ranges.push(range),
                _ => {}
            }
        }
        ranges.sort_unstable_by_key(|r| r.start);
        let mut merged: Vec<std::ops::Range<usize>> = Vec::with_capacity(ranges.len());
        for r in ranges {
            if let Some(last) = merged.last_mut().filter(|last| last.end >= r.start) {
                last.end = last.end.max(r.end);
            } else {
                merged.push(r)
            }
        }
        let mut ranges = merged;
        // An insertion can contain a complete link. Keep destination and label
        // protected, but replace paired delimiters on either side of the link.
        let mut additions = Vec::new();
        if !math
            && FastScan::contains_token(source, "{++")
            && FastScan::contains_token(source, "](")
        {
            for pair in CRITIC_ADD_RE.find_iter(source) {
                let first = ranges.partition_point(|r| r.end <= pair.start());
                let end = ranges.partition_point(|r| r.start < pair.end());
                if first < end
                    && ranges[first].start >= pair.start() + 3
                    && ranges[end - 1].end <= pair.end() - 3
                {
                    additions.push((pair.start(), r#"<ins class="critic-add">"#));
                    additions.push((pair.end() - 3, "</ins>"));
                }
            }
            ranges.extend(additions.iter().map(|(pos, _)| *pos..pos + 3));
            ranges.sort_unstable_by_key(|r| r.start);
        }
        // A bare URL is otherwise parsed as strike/subscript when the path
        // contains tildes. Leave existing links, literal code and definitions alone.
        let mut urls = Vec::new();
        if FastScan::contains_token(source, "://")
            && memchr::memchr3(b'~', b'^', b'$', source.as_bytes()).is_some()
        {
            let finder = linkify::LinkFinder::new();
            for link in finder.links(source) {
                if !link.as_str().contains(['~', '^', '$']) || !link.as_str().contains("://") {
                    continue;
                }
                let index = ranges.partition_point(|r| r.end <= link.start());
                if ranges.get(index).is_none_or(|r| r.start >= link.end()) {
                    urls.push(link.start()..link.end());
                }
            }
            if !urls.is_empty() {
                ranges.extend(urls.iter().cloned());
                ranges.sort_unstable_by_key(|r| r.start);
            }
        }
        let mut urls = urls.into_iter().peekable();
        let mut additions = additions.into_iter().peekable();
        let mut output: Option<String> = None;
        let mut cursor = 0;
        for range in ranges
            .into_iter()
            .chain(std::iter::once(source.len()..source.len()))
        {
            if range.start < cursor {
                continue;
            }
            let chunk = &source[cursor..range.start];
            let changed = transform(chunk);
            let replacement = additions
                .next_if(|(pos, _)| *pos == range.start)
                .map(|(_, html)| html);
            let url = urls.next_if(|url| url.start == range.start).is_some();
            if (url || replacement.is_some() || !matches!(changed, Cow::Borrowed(_)))
                && output.is_none()
            {
                let mut out = String::with_capacity(source.len());
                out.push_str(&source[..cursor]);
                output = Some(out);
            }
            if let Some(out) = &mut output {
                out.push_str(&changed);
                if url {
                    out.push('<')
                }
                out.push_str(replacement.unwrap_or(&source[range.clone()]));
                if url {
                    out.push('>')
                }
            }
            cursor = range.end;
        }
        output.map(Cow::Owned).unwrap_or(Cow::Borrowed(source))
    }
}

pub struct MarkdownPipeline {
    dialect: MarkdownDialect,
    is_dialect_explicit: bool,
}

static OBSIDIAN_EMBED_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"!\[\[([^\]]+)\]\]"#).unwrap());
static OBSIDIAN_WIKILINK_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"\[\[([^\]|#\r\n]*)(#[^\]|\r\n]+)?(?:\|([^\]]+))?\]\]"#).unwrap()
});
static GITLAB_TOC_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?m)^[ \t]*(?:\[\[_TOC_\]\]|\[TOC\])[ \t]*\r?$"#).unwrap());
static MKDOCS_START_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"^([ \t]*)(\!{3}|\?{3}\+|\?{3})[ \t]+([a-zA-Z]+)(?:[ \t]+"([^"\n\r]*)")?[ \t]*$"#)
        .unwrap()
});
static COLON_START_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"^([ \t]*):{3,4}([a-zA-Z]+)(?:\[([^\]\n\r]*)\])?[ \t]*$"#).unwrap()
});
static COLON_END_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"^[ \t]*:{3,4}[ \t]*$"#).unwrap());

static CRITIC_SUB_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)\{\~\~(.*?)\~>(.*?)\~\~\}"#).unwrap());
static CRITIC_ADD_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)\{\+\+(.*?)\+\+\}"#).unwrap());
static CRITIC_DEL_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)\{--(.*?)--\}"#).unwrap());
static CRITIC_MARK_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)\{==(.*?)==\}"#).unwrap());
static CRITIC_COMMENT_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?s)\{>>(.*?)<<\}"#).unwrap());

use crate::parser::escape_html;

fn apply<'a>(value: Cow<'a, str>, stage: impl FnOnce(&str) -> Cow<'_, str>) -> Cow<'a, str> {
    match value {
        Cow::Borrowed(s) => stage(s),
        Cow::Owned(s) => match stage(&s) {
            Cow::Borrowed(_) => Cow::Owned(s),
            Cow::Owned(next) => Cow::Owned(next),
        },
    }
}

impl MarkdownPipeline {
    pub fn new(dialect: MarkdownDialect, is_dialect_explicit: bool) -> Self {
        Self {
            dialect,
            is_dialect_explicit,
        }
    }

    pub fn effective_dialect(&self, source: &str) -> MarkdownDialect {
        if self.is_dialect_explicit {
            self.dialect
        } else {
            MarkdownDocumentDirective::extract_dialect(source).unwrap_or(self.dialect)
        }
    }

    pub fn preprocess(&self, source: &str) -> (String, MarkdownDialect) {
        let (cow, dialect) = self.preprocess_cow(source);
        (cow.into_owned(), dialect)
    }

    pub fn preprocess_cow<'a>(&self, source: &'a str) -> (Cow<'a, str>, MarkdownDialect) {
        let dialect = self.effective_dialect(source);

        let mut value = Self::preprocess_frontmatter(source);
        value = apply(value, Self::preprocess_admonitions);
        value = apply(value, |s| Self::preprocess_math(s, dialect));
        value = apply(value, |s| Self::preprocess_extensions(s, dialect));
        (value, dialect)
    }

    fn preprocess_frontmatter(source: &str) -> Cow<'_, str> {
        let Some((yaml, rest)) = front_matter(source) else {
            return Cow::Borrowed(source);
        };
        let mut table = String::from("**Document metadata**\n\n| Field | Value |\n|---|---|\n");
        for line in yaml.lines().filter(|s| !s.starts_with('#')) {
            let (k, v) = if let Some(item) = line.strip_prefix("  - ") {
                ("↳", item)
            } else if let Some(pair) = line.split_once(':') {
                pair
            } else {
                continue;
            };
            table.push_str("| ");
            table.push_str(k);
            table.push_str(" | ");
            table.push_str(&v.trim().replace('\\', "\\\\").replace('|', "\\|"));
            table.push_str(" |\n");
        }
        table.push('\n');
        table.push_str(rest);
        Cow::Owned(table)
    }

    fn preprocess_extensions(source: &str, dialect: MarkdownDialect) -> Cow<'_, str> {
        let wiki = dialect == MarkdownDialect::Obsidian && FastScan::contains_token(source, "[[");
        let toc = FastScan::contains_token(source, "[TOC]")
            || FastScan::contains_token(source, "[[_TOC_]]");
        let inline = Self::has_critic_markup(source)
            || FastScan::count_ascii(source, b'^', 2)
            || Self::needs_tilde_scan(source);
        if !wiki && !toc && !inline {
            return Cow::Borrowed(source);
        }
        CodeFenceScanner::process_cow(source, |chunk| {
            let mut value = Cow::Borrowed(chunk);
            if toc && chunk.contains("TOC") {
                let offset = chunk.as_ptr() as usize - source.as_ptr() as usize;
                value=GITLAB_TOC_RE.replace_all(chunk,|caps:&Captures| {
                    let matched=caps.get(0).unwrap();
                    let a=offset+matched.start();
                    let b=offset+matched.end();
                    if (a>0 && source.as_bytes()[a-1]!=b'\n') || (b<source.len() && source.as_bytes()[b]!=b'\n') {
                        return matched.as_str().to_string()
                    }
                    "<p class=\"toc-placeholder\"><a href=\"#mdvu-toc-panel\">Table of Contents</a></p>\n".to_string()
                });
            }
            if wiki && value.contains("[[") {
                value = apply(value, Self::preprocess_obsidian);
                if inline {
                    // Protect generated links just like ordinary Markdown links.
                    return apply(value, |s| {
                        CodeFenceScanner::process_cow(s, Self::preprocess_inline_markup)
                    });
                }
            } else if inline {
                value = apply(value, Self::preprocess_inline_markup);
            }
            value
        })
    }

    // Runs of tildes are code fences or strikethrough, never a subscript
    // delimiter. Bare URLs still need protection from strikethrough.
    fn needs_tilde_scan(source: &str) -> bool {
        let bytes = source.as_bytes();
        let mut positions = memchr::memchr_iter(b'~', bytes);
        let Some(first) = positions.next() else {
            return false;
        };
        let Some(second) = positions.next() else {
            return false;
        };
        second != first + 1
            || positions.any(|i| bytes[i - 1] != b'~' && bytes.get(i + 1) != Some(&b'~'))
            || FastScan::contains_token(source, "://")
    }

    fn preprocess_admonitions(source: &str) -> Cow<'_, str> {
        // Check a possible opener at its byte offset. A stray ::: inside a
        // large code block should not require splitting the entire file.
        let bytes = source.as_bytes();
        let has_opener = ["!!!", "???", ":::"].iter().any(|token| {
            memchr::memmem::find_iter(bytes, token.as_bytes()).any(|pos| {
                let mut start = pos;
                while start > 0 && pos - start < 3 && matches!(bytes[start - 1], b' ' | b'\t') {
                    start -= 1;
                }
                if start > 0 && bytes[start - 1] != b'\n' {
                    return false;
                }
                let line = source[start..].lines().next().unwrap_or_default();
                MKDOCS_START_RE.is_match(line) || COLON_START_RE.is_match(line)
            })
        });
        if !has_opener {
            return Cow::Borrowed(source);
        }

        use pulldown_cmark::{CodeBlockKind, Event, Parser, Tag};
        enum State {
            Plain,
            MkDocs(usize),
            Colon,
        }
        let mut protected = Parser::new(source)
            .into_offset_iter()
            .filter_map(|(event, span)| {
                matches!(
                    event,
                    Event::Start(Tag::HtmlBlock | Tag::CodeBlock(CodeBlockKind::Fenced(_)))
                )
                .then_some(span)
            })
            .peekable();
        let mut state = State::Plain;
        let mut output = String::with_capacity(source.len());
        let mut offset = 0;
        for raw in source.split_inclusive('\n') {
            let line = raw.trim_end_matches(['\r', '\n']);
            while protected.peek().is_some_and(|span| span.end <= offset) {
                protected.next();
            }
            let literal = protected
                .peek()
                .is_some_and(|span| span.start < offset + raw.len());
            offset += raw.len();
            match &mut state {
                State::MkDocs(blank) => {
                    if let Some(content) = line
                        .strip_prefix("    ")
                        .or_else(|| line.strip_prefix('\t'))
                    {
                        for _ in 0..*blank {
                            output.push_str(">\n")
                        }
                        *blank = 0;
                        output.push_str("> ");
                        output.push_str(content);
                        output.push('\n');
                        continue;
                    }
                    if line.trim().is_empty() {
                        *blank += 1;
                        continue;
                    }
                    output.push_str("\n<!-- -->\n\n");
                    state = State::Plain;
                }
                State::Colon => {
                    if !literal && COLON_END_RE.is_match(line) {
                        state = State::Plain;
                        output.push_str("\n<!-- -->\n\n");
                    } else {
                        output.push_str("> ");
                        output.push_str(raw)
                    }
                    continue;
                }
                State::Plain => {}
            }
            if literal || line.starts_with("    ") || line.trim_start_matches(' ').starts_with('\t')
            {
                output.push_str(raw);
                continue;
            }
            let (kind, fold, title) = if let Some(caps) = MKDOCS_START_RE.captures(line) {
                state = State::MkDocs(0);
                let fold = match &caps[2] {
                    "???+" => "+",
                    "???" => "-",
                    _ => "",
                };
                (caps[3].to_ascii_uppercase(), fold, caps.get(4))
            } else if let Some(caps) = COLON_START_RE.captures(line) {
                state = State::Colon;
                (caps[2].to_ascii_uppercase(), "", caps.get(3))
            } else {
                output.push_str(raw);
                continue;
            };
            output.push_str(&format!("> [!{kind}]{fold}"));
            if let Some(title) = title {
                output.push(' ');
                output.push_str(title.as_str())
            }
            output.push('\n');
        }
        Cow::Owned(output)
    }

    fn preprocess_obsidian(chunk: &str) -> Cow<'_, str> {
        let mut text: Cow<'_, str> = Cow::Borrowed(chunk);
        if FastScan::contains_token(&text, "![[") {
            if let Cow::Owned(replaced) = OBSIDIAN_EMBED_RE.replace_all(&text, |caps: &Captures| {
                let (target, caption) = caps[1].split_once('|').unwrap_or((&caps[1], ""));
                let label = if caption.is_empty() || caption.parse::<u32>().is_ok() {
                    target
                } else {
                    caption
                };
                let path = target.split('#').next().unwrap_or(target);
                let media_link = path.rsplit_once('.').is_some_and(|(_, ext)| {
                    matches!(
                        ext.to_ascii_lowercase().as_str(),
                        "mp3"
                            | "wav"
                            | "ogg"
                            | "m4a"
                            | "flac"
                            | "opus"
                            | "mp4"
                            | "webm"
                            | "mov"
                            | "pdf"
                    )
                });
                let prefix = if media_link { "" } else { "!" };
                format!(
                    "{prefix}[{}](<{}>)",
                    label.replace('[', "\\[").replace(']', "\\]"),
                    encode_destination(target)
                )
            }) {
                text = Cow::Owned(replaced);
            }
        }
        if FastScan::contains_token(&text, "[[") {
            if let Cow::Owned(replaced) =
                OBSIDIAN_WIKILINK_RE.replace_all(&text, |caps: &Captures| {
                    let target_base = &caps[1];
                    let anchor = caps.get(2).map(|m| m.as_str()).unwrap_or("");
                    if target_base.is_empty() && anchor.is_empty() {
                        return caps[0].to_owned();
                    }
                    let label = caps
                        .get(3)
                        .map(|m| m.as_str())
                        .filter(|s| !s.is_empty())
                        .unwrap_or(if target_base.is_empty() {
                            &anchor[1..]
                        } else {
                            target_base
                        });
                    let fragment = if target_base.is_empty() {
                        format!("#{}", crate::parser::base_slug(&anchor[1..]))
                    } else {
                        anchor.to_owned()
                    };
                    let target = if target_base.is_empty()
                        || crate::navigator::is_markdown_file(std::path::Path::new(target_base))
                    {
                        target_base.to_string()
                    } else {
                        format!("{target_base}.md")
                    };
                    format!(
                        "[{}](<{}>)",
                        label.replace('[', "\\[").replace(']', "\\]"),
                        encode_destination(&format!("{target}{fragment}"))
                    )
                })
            {
                text = Cow::Owned(replaced);
            }
        }
        text
    }

    fn has_critic_markup(source: &str) -> bool {
        let bytes = source.as_bytes();
        memchr::memchr_iter(b'{', bytes)
            .any(|i| matches!(bytes.get(i + 1), Some(b'+' | b'-' | b'~' | b'=' | b'>')))
    }

    fn preprocess_critic_markup(source: &str) -> Cow<'_, str> {
        if !Self::has_critic_markup(source) {
            return Cow::Borrowed(source);
        }

        let mut text: Cow<'_, str> = Cow::Borrowed(source);
        if FastScan::contains_token(&text, "{~") {
            if let Cow::Owned(replaced) = CRITIC_SUB_RE.replace_all(
                &text,
                "<del class=\"critic-del\">$1</del><ins class=\"critic-add\">$2</ins>",
            ) {
                text = Cow::Owned(replaced);
            }
        }
        if FastScan::contains_token(&text, "{+") {
            if let Cow::Owned(replaced) =
                CRITIC_ADD_RE.replace_all(&text, "<ins class=\"critic-add\">$1</ins>")
            {
                text = Cow::Owned(replaced);
            }
        }
        if FastScan::contains_token(&text, "{-") {
            if let Cow::Owned(replaced) =
                CRITIC_DEL_RE.replace_all(&text, "<del class=\"critic-del\">$1</del>")
            {
                text = Cow::Owned(replaced);
            }
        }
        if FastScan::contains_token(&text, "{=") {
            if let Cow::Owned(replaced) =
                CRITIC_MARK_RE.replace_all(&text, "<mark class=\"critic-mark\">$1</mark>")
            {
                text = Cow::Owned(replaced);
            }
        }
        if FastScan::contains_token(&text, "{>") {
            if let Cow::Owned(replaced) = CRITIC_COMMENT_RE.replace_all(&text, |caps: &Captures| {
                let comment = &caps[1];
                let safe_title = escape_html(comment);
                format!("<span class=\"critic-comment\" title=\"{safe_title}\">💬 {comment}</span>")
            }) {
                text = Cow::Owned(replaced);
            }
        }
        text
    }

    fn preprocess_inline_markup(source: &str) -> Cow<'_, str> {
        if !Self::has_critic_markup(source)
            && !FastScan::count_ascii(source, b'~', 2)
            && !FastScan::count_ascii(source, b'^', 2)
        {
            return Cow::Borrowed(source);
        }
        apply(
            Self::preprocess_critic_markup(source),
            Self::scan_sub_sup_underline,
        )
    }

    /// Single-pass scanner for `^^underline^^`, `^sup^`, and `~sub~` that safely skips:
    /// - Inline backticks `` `...` ``
    /// - Rendered math blocks `<span class="math-inline">...</span>` and `<div class="math-display">...</div>`
    /// - HTML tags `<...>` (e.g. URLs with `~user`)
    fn scan_sub_sup_underline(input: &str) -> Cow<'_, str> {
        let bytes = input.as_bytes();
        let len = bytes.len();
        let mut result: Option<String> = None;
        let mut i = 0;
        let mut last_copied = 0;

        while i < len {
            let b = bytes[i];

            // 1. Skip inline code spans: `...`
            if b == b'`' {
                let mut scan = i;
                while scan < len && bytes[scan] == b'`' {
                    scan += 1;
                }
                let tick_count = scan - i;
                let mut search = scan;
                let mut found_close = None;
                while search + tick_count <= len {
                    if bytes[search..search + tick_count]
                        .iter()
                        .all(|&c| c == b'`')
                        && (search + tick_count == len || bytes[search + tick_count] != b'`')
                    {
                        found_close = Some(search + tick_count);
                        break;
                    }
                    search += 1;
                }
                i = found_close.unwrap_or(scan);
                continue;
            }

            // 2. Skip math spans/divs and HTML tags
            if b == b'<' {
                let rem = &input[i..];
                if rem.starts_with("<span class=\"math-inline\">") {
                    if let Some(end_rel) = rem.find("</span>") {
                        i += end_rel + 7;
                        continue;
                    }
                } else if rem.starts_with("<div class=\"math-display\">") {
                    if let Some(end_rel) = rem.find("</div>") {
                        i += end_rel + 6;
                        continue;
                    }
                }
                // Skip up to closing '>' of HTML tag on the same line
                let mut tag_end = i + 1;
                while tag_end < len && bytes[tag_end] != b'>' && bytes[tag_end] != b'\n' {
                    tag_end += 1;
                }
                if tag_end < len && bytes[tag_end] == b'>' {
                    i = tag_end + 1;
                    continue;
                }
            }

            // 3. Skip escaped character
            if b == b'\\' {
                i += 2;
                continue;
            }

            // 4. Check for ^^underline^^
            if b == b'^' && i + 1 < len && bytes[i + 1] == b'^' {
                let content_start = i + 2;
                let mut j = content_start;
                let mut found_close = None;
                while j + 1 < len {
                    let bj = bytes[j];
                    if bj == b'\n' || bj == b'\r' {
                        break;
                    }
                    if bj == b'^' && bytes[j + 1] == b'^' && j > content_start {
                        found_close = Some(j);
                        break;
                    }
                    j += 1;
                }
                if let Some(close_idx) = found_close {
                    let out = result.get_or_insert_with(|| String::with_capacity(len + 32));
                    out.push_str(&input[last_copied..i]);
                    out.push_str("<u>");
                    out.push_str(&input[content_start..close_idx]);
                    out.push_str("</u>");
                    i = close_idx + 2;
                    last_copied = i;
                    continue;
                } else {
                    i += 2;
                    continue;
                }
            }

            // 5. Check for single ^sup^ or ~sub~ (no internal whitespace)
            if b == b'^' || b == b'~' {
                let prev_is_delim = i > 0 && bytes[i - 1] == b;
                let next_is_delim = i + 1 < len && bytes[i + 1] == b;
                if !prev_is_delim && !next_is_delim {
                    let mut j = i + 1;
                    let mut found_close = None;
                    while j < len {
                        let bj = bytes[j];
                        if bj.is_ascii_whitespace() || bj == b'<' || bj == b'`' {
                            break;
                        }
                        if bj == b {
                            let next_next = j + 1 < len && bytes[j + 1] == b;
                            if !next_next && j > i + 1 {
                                found_close = Some(j);
                            }
                            break;
                        }
                        j += 1;
                    }
                    if let Some(close_idx) = found_close {
                        let tag = if b == b'^' { "sup" } else { "sub" };
                        let out = result.get_or_insert_with(|| String::with_capacity(len + 32));
                        out.push_str(&input[last_copied..i]);
                        out.push('<');
                        out.push_str(tag);
                        out.push('>');
                        out.push_str(&input[i + 1..close_idx]);
                        out.push_str("</");
                        out.push_str(tag);
                        out.push('>');
                        i = close_idx + 1;
                        last_copied = i;
                        continue;
                    }
                }
            }

            i += 1;
        }

        match result {
            Some(mut out) => {
                if last_copied < len {
                    out.push_str(&input[last_copied..]);
                }
                Cow::Owned(out)
            }
            None => Cow::Borrowed(input),
        }
    }

    fn preprocess_math(source: &str, dialect: MarkdownDialect) -> Cow<'_, str> {
        if !FastScan::count_ascii(source, b'$', 2) {
            return Cow::Borrowed(source);
        }

        CodeFenceScanner::scan(source, true, |chunk| {
            if !FastScan::count_ascii(chunk, b'$', 2) {
                return Cow::Borrowed(chunk);
            }
            Self::scan_math_in_chunk(chunk, dialect)
        })
    }

    fn scan_math_in_chunk(chunk: &str, dialect: MarkdownDialect) -> Cow<'_, str> {
        let bytes = chunk.as_bytes();
        // A filename may contain dollars. A formula opened before a link-like
        // sequence still owns its contents, e.g. $[[x]]$.
        let mut links = (dialect == MarkdownDialect::Obsidian && chunk.contains("[["))
            .then(|| OBSIDIAN_WIKILINK_RE.find_iter(chunk).peekable());
        let (mut cursor, mut copied) = (0, 0);
        let mut display_prefix_end = 0;
        let mut display_line_is_blank = true;
        let mut output: Option<String> = None;
        while cursor < bytes.len() {
            if bytes[cursor] == b'[' {
                if let Some(links) = &mut links {
                    while links.peek().is_some_and(|m| m.start() < cursor) {
                        links.next();
                    }
                    if let Some(link) = links.next_if(|m| m.start() == cursor) {
                        cursor = link.end();
                        continue;
                    }
                }
            }
            if bytes[cursor] == b'\\' {
                cursor += 2;
                continue;
            }
            if bytes[cursor] == b'$' {
                let display = bytes.get(cursor + 1) == Some(&b'$');
                let start = cursor + if display { 2 } else { 1 };
                // Inspect only the next unescaped delimiter. A rejected inline
                // closer may itself open a formula after a currency amount.
                let mut scan = start;
                let mut close = None;
                while scan < bytes.len() {
                    match bytes[scan] {
                        b'\\' => {
                            scan += 2;
                            continue;
                        }
                        b'\n' | b'\r' if !display => break,
                        b'$' if display && bytes.get(scan + 1) == Some(&b'$') => {
                            close = Some(scan);
                            break;
                        }
                        b'$' if !display => {
                            if scan > start
                                && !bytes[start].is_ascii_whitespace()
                                && !bytes[scan - 1].is_ascii_whitespace()
                                && bytes.get(scan + 1) != Some(&b'$')
                            {
                                close = Some(scan)
                            }
                            break;
                        }
                        _ => {}
                    }
                    scan += 1;
                }
                if let Some(end) = close {
                    let out = output.get_or_insert_with(|| String::with_capacity(chunk.len() + 64));
                    out.push_str(&chunk[copied..cursor]);
                    let tex = &chunk[start..end];
                    if display {
                        out.push_str("<div class=\"math-display\">");
                    } else {
                        out.push_str("<span class=\"math-inline\">");
                    }
                    // Block HTML is emitted verbatim by CommonMark. Inline
                    // HTML still passes through Markdown's emphasis parser.
                    let block = if display {
                        // Each slice covers only text not examined for an earlier
                        // display pair. A newline resets the whitespace state.
                        let prefix = &chunk[display_prefix_end..cursor];
                        if let Some((_, line)) = prefix.rsplit_once('\n') {
                            display_line_is_blank = line.trim().is_empty();
                        } else {
                            display_line_is_blank &= prefix.trim().is_empty();
                        }
                        display_prefix_end = cursor;
                        display_line_is_blank
                    } else {
                        false
                    };
                    if block {
                        out.push_str(&escape_html(tex.trim()));
                    } else {
                        // Entities survive the inline Markdown pass as literal TeX.
                        for c in escape_html(if display { tex.trim() } else { tex }).chars() {
                            match c {
                                '\\' => out.push_str("&#92;"),
                                '*' => out.push_str("&#42;"),
                                '_' => out.push_str("&#95;"),
                                '~' => out.push_str("&#126;"),
                                '[' => out.push_str("&#91;"),
                                ']' => out.push_str("&#93;"),
                                '|' => out.push_str("&#124;"),
                                '\x60' => out.push_str("&#96;"),
                                _ => out.push(c),
                            }
                        }
                    }
                    out.push_str(if display { "</div>" } else { "</span>" });
                    cursor = end + if display { 2 } else { 1 };
                    if block
                        && bytes
                            .get(cursor)
                            .is_some_and(|b| matches!(b, b'\r' | b'\n'))
                    {
                        out.push('\n');
                    }
                    copied = cursor;
                    continue;
                }
                if display {
                    cursor += 2;
                    continue;
                }
            }
            cursor += 1;
        }
        match output {
            Some(mut out) => {
                out.push_str(&chunk[copied..]);
                Cow::Owned(out)
            }
            None => Cow::Borrowed(chunk),
        }
    }
}

fn encode_destination(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for ch in value.chars() {
        match ch {
            '%' => out.push_str("%25"),
            '?' => out.push_str("%3F"),
            ' ' => out.push_str("%20"),
            '<' => out.push_str("%3C"),
            '>' => out.push_str("%3E"),
            '"' => out.push_str("%22"),
            '\n' => out.push_str("%0A"),
            '\r' => out.push_str("%0D"),
            '\t' => out.push_str("%09"),
            _ => out.push(ch),
        }
    }
    out
}
