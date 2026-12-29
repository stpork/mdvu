use mdvu_core::*;
use std::ffi::{CStr, CString};
use std::path::Path;
fn body(s: &str) -> RenderedDocument {
    render_markdown_body(s, MarkdownDialect::Obsidian, false, "light", true).0
}

#[test]
fn fast_scans_preserve_unicode_and_literal_tokens() {
    let text = "Åä 中文 العربية [!NOTE] $math$ ```code```";
    assert!(FastScan::contains_token(text, "[!"));
    assert!(FastScan::contains_token(text, "中文"));
    assert!(FastScan::count_ascii(text, b'$', 2));
    assert!(!FastScan::contains_ascii(text, b'%'));
    assert!(!FastScan::contains_token(text, "missing"));
}

#[test]
fn parser_and_html_escaping_preserve_utf8_at_vector_boundaries() {
    let parser = MarkdownParser::new("light");
    for offset in 0..65 {
        let prefix = "x".repeat(offset);
        let text = format!("{prefix}Å中文😀 & < >");
        let document = parser.render(&format!("`{text}`"));
        assert_eq!(
            document.body,
            format!("<p><code>{prefix}Å中文😀 &amp; &lt; &gt;</code></p>\n"),
            "offset {offset}"
        );
        let link = parser.render(&format!(
            "[label](https://example.test/{prefix}a\"b?c=d&e=f)"
        ));
        assert!(link.body.contains("a%22b?c=d&amp;e=f"), "offset {offset}");
    }
}

#[test]
fn combined_inline_pass_preserves_math_code_links_and_attributes() {
    let rendered =
        body("{++H~2~O++} {>>t^2^<<} $x^{++y++}$ `H~2~O` [H~2~O](https://example.com/~user)");
    assert!(rendered
        .body
        .contains("<ins class=\"critic-add\">H<sub>2</sub>O</ins>"));
    assert!(rendered.body.contains("title=\"t^2^\""));
    assert!(rendered.body.contains("t<sup>2</sup>"));
    assert!(rendered.body.contains("x^{++y++}"));
    assert!(rendered.body.contains("<code>H~2~O</code>"));
    assert!(rendered
        .body
        .contains("href=\"https://example.com/~user\">H~2~O</a>"));
}

#[test]
fn display_math_does_not_consume_following_markdown_extensions() {
    for math in [
        "$$x^{++y++}$$",
        "$$\nx^{++y++}\n+y\n$$",
        "inline $x^{++y++}$",
    ] {
        let doc = body(&format!(
            "{math}\n\n<div class=\"editorial\">\n\n{{++Added++}} H~2~O x^2^\n\n</div>"
        ));
        assert!(doc.body.contains("x^{++y++}"), "{}", doc.body);
        assert!(
            doc.body
                .contains("<ins class=\"critic-add\">Added</ins> H<sub>2</sub>O x<sup>2</sup>"),
            "{}",
            doc.body
        );
    }
}

#[test]
fn document_execution_is_nonce_isolated() {
    let a = make_html(
        "<img src=x onerror=alert(1)>",
        "test",
        "light",
        false,
        None,
        false,
    );
    let b = make_html("", "test", "light", false, None, false);
    let nonce = |s: &str| {
        s.split("name=\"mdvu-script-nonce\" content=\"")
            .nth(1)
            .unwrap()
            .split('"')
            .next()
            .unwrap()
            .to_string()
    };
    assert_ne!(nonce(&a), nonce(&b));
    assert!(a.contains(&format!("script-src 'nonce-{}'", nonce(&a))));
    assert!(!a.contains("'unsafe-inline'; script"));
    assert!(a.contains(&format!("<script nonce=\"{}\">", nonce(&a))));
    assert!(a.contains("frame-src about:; object-src 'none'; form-action 'none'"));
}
#[test]
fn fence_language_cannot_create_an_attribute() {
    let d = body("```x\" onmouseover=\"alert(1)\ntext\n```");
    assert!(!d.body.contains(" onmouseover=\""));
    assert!(d.body.contains("&quot;"));
}
#[test]
fn fence_metadata_does_not_disable_diagrams_or_math() {
    for (language, source) in [
        ("mermaid", "graph TD; A-->B"),
        ("plantuml", "Alice -> Bob"),
        ("puml", "Alice -> Bob"),
        ("zenuml", "A->B: Hello"),
        ("math", "x^2"),
        ("latex", "x^2"),
        ("katex", "x^2"),
        ("rust", "let x = 1;"),
    ] {
        let plain = body(&format!("```{language}\n{source}\n```"));
        for info in [
            format!("{language} title=\"Demo\""),
            format!("{}\t{{#example}}", language.to_uppercase()),
        ] {
            let annotated = body(&format!("```{info}\n{source}\n```"));
            assert_eq!(annotated.body, plain.body, "{info}");
            assert_eq!(annotated.has_mermaid, plain.has_mermaid);
            assert_eq!(annotated.has_plantuml, plain.has_plantuml);
            assert_eq!(annotated.has_math, plain.has_math);
        }
    }
}
#[test]
fn extension_transforms_preserve_all_code_and_destinations() {
    for input in [
        "`[[Target]]`",
        "`{++literal++}`",
        "    $x$\n",
        "> ```text\n> $x$ [[Target]]\n> ```",
        "<a href=\"https://example.org/$a$\">link</a>",
    ] {
        let (prepared, _) =
            MarkdownPipeline::new(MarkdownDialect::Obsidian, false).preprocess(input);
        assert_eq!(prepared, input, "{input}");
    }
}
#[test]
fn wiki_links_with_spaces_and_unicode_are_links() {
    let d = body("[[Architecture Overview|Design]]\n\n![[assets/схема light.png]]");
    assert!(d.body.contains("href=\"Architecture%20Overview.md\""));
    assert!(d.body.contains("src=\"assets/"));
    assert!(d.body.contains("%20light.png\""));
    assert!(!d.body.contains("![["));
}
#[test]
fn gfm_links_are_not_nested_and_code_is_literal() {
    let d = body("https://example.org test@example.org www.example.org [existing](https://example.org) `https://example.org`");
    assert!(d.body.contains("href=\"https://example.org\""));
    assert!(d.body.contains("href=\"mailto:test@example.org\""));
    assert!(d.body.contains("href=\"https://www.example.org\""));
    assert!(!d.body.contains("<a href=\"https://example.org\"><a"));
    assert!(d.body.contains("<code>https://example.org</code>"));
}
#[test]
fn math_scanner_handles_large_unmatched_input() {
    // Previously 96 KB took seconds and scaled quadratically. This input also runs in debug CI.
    let s = "$a ".repeat(100_000);
    let start = std::time::Instant::now();
    let (prepared, _) = MarkdownPipeline::new(MarkdownDialect::Generic, false).preprocess_cow(&s);
    assert_eq!(prepared, s);
    assert!(
        start.elapsed().as_secs() < 5,
        "unmatched math must be bounded"
    );
    assert!(body("$a+b$ and $$c+d$$").has_math);
}
#[test]
fn frontmatter_preserves_first_key_with_both_line_endings() {
    for nl in ["\n", "\r\n"] {
        let s = format!("---{nl}dialect: obsidian{nl}---{nl}[[Target]]");
        let (doc, dialect) =
            render_markdown_body(&s, MarkdownDialect::Generic, false, "light", false);
        assert_eq!(dialect, MarkdownDialect::Obsidian);
        assert!(doc.body.contains("href=\"Target.md\""));
        assert!(!body(&format!("---{nl}")).body.is_empty());
    }
}
#[test]
fn file_urls_preserve_reserved_characters() {
    let root = tempfile::tempdir().unwrap();
    let dir = root.path().join("vault #1 %literal");
    std::fs::create_dir(&dir).unwrap();
    let file = dir.join("note.md");
    std::fs::write(&file, "# Note").unwrap();
    let base = get_base_url_for_file(&file).unwrap();
    assert!(base.contains("%23"));
    assert!(base.contains("%25literal"));
    assert!(base.contains("%20"));
    assert!(base.ends_with('/'));
    assert!(!get_base_url_for_file(Path::new("relative/note.md"))
        .unwrap()
        .contains(' '));
}
#[test]
fn operating_system_launches_only_web_and_mail() {
    for s in [
        "https://example.org",
        "http://example.org",
        "mailto:user@example.org",
    ] {
        assert!(navigator::is_external_url(s));
    }
    for s in [
        "file:///C:/Windows/notepad.exe",
        "C:\\Windows\\notepad.exe",
        "javascript:alert(1)",
        "ms-settings:",
        "https://example.org\nfile:test",
    ] {
        assert!(!navigator::is_external_url(s));
    }
}
#[test]
fn cache_rejects_spaced_handlers_and_oversized_svg() {
    for s in [
        "<svg onload =\"alert(1)\"></svg>",
        "<svg><image ONERROR\n=\"alert(1)\"/></svg>",
        "<svg><script >x</script></svg>",
    ] {
        assert!(!DiagramCache::is_safe_svg(s));
    }
    assert!(!DiagramCache::is_safe_svg(&format!(
        "<svg>{}</svg>",
        "x".repeat(10_000_000)
    )));
}
#[test]
fn ffi_preserves_nul_and_render_options() {
    use mdvu_core::ffi::*;
    let source =
        b"---\ndialect: obsidian\n---\n[[Target]]\n\0\n# After\n```mermaid\ngraph TD\nA-->B\n```";
    let generic = CString::new("generic").unwrap();
    unsafe {
        let doc = mdvu_render_to_html_bytes(
            source.as_ptr().cast(),
            source.len(),
            std::ptr::null(),
            generic.as_ptr(),
            std::ptr::null(),
            false,
            std::ptr::null(),
            false,
            false,
            false,
        );
        assert!(!doc.is_null());
        let html = CStr::from_ptr(mdvu_document_get_html(doc))
            .to_str()
            .unwrap();
        assert!(html.contains("Target.md"));
        assert!(html.contains("After"));
        assert!(!CStr::from_ptr(mdvu_document_get_body(doc))
            .to_str()
            .unwrap()
            .contains("diagram-pending"));
        mdvu_document_free(doc);
        assert!(mdvu_render_body_bytes(
            std::ptr::null(),
            1,
            std::ptr::null(),
            false,
            std::ptr::null(),
            true
        )
        .is_null());
        let doc = mdvu_render_body_bytes(
            [0xffu8].as_ptr().cast(),
            1,
            std::ptr::null(),
            false,
            std::ptr::null(),
            true,
        );
        assert!(doc.is_null());
    }
}

#[test]
fn ffi_ownership_nulls_flags_assets_and_legacy_clients() {
    use mdvu_core::ffi::*;
    let source = CString::new(
        "# Title\n\n$x$\n\n```mermaid\ngraph TD\nA-->B\n```\n\n```puml\nAlice->Bob\n```",
    )
    .unwrap();
    let dialect = CString::new("gfm").unwrap();
    unsafe {
        assert!(!mdvu_version().is_null());
        for ptr in [
            mdvu_get_markdown_css(),
            mdvu_get_app_js(),
            mdvu_get_mermaid_js(),
            mdvu_get_plantuml_js(),
            mdvu_get_katex_js(),
        ] {
            assert!(!CStr::from_ptr(ptr).to_bytes().is_empty());
        }
        for ptr in [
            mdvu_document_get_html(std::ptr::null()),
            mdvu_document_get_body(std::ptr::null()),
            mdvu_document_get_title(std::ptr::null()),
            mdvu_document_get_dialect(std::ptr::null()),
            mdvu_document_get_toc_json(std::ptr::null()),
        ] {
            assert!(ptr.is_null());
        }
        assert!(!mdvu_document_has_mermaid(std::ptr::null()));
        assert!(!mdvu_document_has_plantuml(std::ptr::null()));
        assert!(!mdvu_document_has_math(std::ptr::null()));
        mdvu_document_free(std::ptr::null_mut());
        let doc = mdvu_render_to_html(
            source.as_ptr(),
            std::ptr::null(),
            dialect.as_ptr(),
            std::ptr::null(),
            true,
            std::ptr::null(),
            true,
        );
        assert!(mdvu_document_has_mermaid(doc));
        assert!(mdvu_document_has_plantuml(doc));
        assert!(mdvu_document_has_math(doc));
        assert_eq!(
            CStr::from_ptr(mdvu_document_get_title(doc))
                .to_str()
                .unwrap(),
            "Title"
        );
        assert_eq!(
            CStr::from_ptr(mdvu_document_get_dialect(doc))
                .to_str()
                .unwrap(),
            "gfm"
        );
        assert!(CStr::from_ptr(mdvu_document_get_toc_json(doc))
            .to_str()
            .unwrap()
            .contains("title"));
        mdvu_document_free(doc);
        let doc = mdvu_render_body(
            source.as_ptr(),
            dialect.as_ptr(),
            true,
            std::ptr::null(),
            false,
        );
        assert!(!mdvu_document_has_mermaid(doc));
        mdvu_document_free(doc);
        assert!(mdvu_render_body(
            std::ptr::null(),
            std::ptr::null(),
            false,
            std::ptr::null(),
            true
        )
        .is_null());
        assert!(mdvu_render_to_html(
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null(),
            false,
            std::ptr::null(),
            false
        )
        .is_null());
    }
}
#[test]
fn public_render_paths_and_selective_standalone_assets() {
    let (html, doc) = render_markdown(
        "# Title",
        None,
        MarkdownDialect::Gfm,
        "",
        false,
        None,
        false,
    );
    assert_eq!(doc.title.as_deref(), Some("Title"));
    assert!(html.contains("data-theme=\"system\""));
    let (html, _) = render_markdown_with_options(
        "$x$",
        Some("Override"),
        MarkdownDialect::Generic,
        true,
        "dark",
        true,
        Some("file:///tmp/"),
        true,
    );
    assert!(html.contains("<title>Override</title>"));
    assert!(html.contains("<base href=\"file:///tmp/\">"));
    assert!(html.len() > 200_000 && html.len() < 1_000_000);
    let doc = MarkdownParser::with_options("light", false)
        .render("```text\n<script>literal</script>\n```\n\n## !\n\n> [!NOTE] plain");
    assert!(doc.body.contains("&lt;script&gt;literal"));
}

#[test]
fn math_source_is_not_reprocessed_as_superscript() {
    let doc = body("$a^b+c^d$ and $H~2~O$");
    assert!(doc.body.contains("a^b+c^d"));
    assert!(doc.body.contains("H~2~O"));
    assert!(!doc.body.contains("<sup>"));
    assert!(!doc.body.contains("<sub>"));
}

#[test]
fn thematic_breaks_and_metadata_do_not_hide_content() {
    for s in [
        "---\n\nKeep\n\n---\n\nAfter",
        "---\n---\n# Keep\n\n---\n\nAfter",
        "---\n# Keep\n\ndialect: obsidian\n---\nAfter",
    ] {
        assert!(body(s).body.contains("Keep"));
    }
    let metadata = body("---\r\ntitle: a | b\r\n---\n\n# End");
    assert!(
        metadata.body.contains("<td>a | b</td>"),
        "{}",
        metadata.body
    );
}

#[test]
fn code_and_math_are_literal_even_with_markdown_delimiters() {
    assert!(body("    !!! note\n    literal").body.contains("!!! note"));
    let code = body("~~~text\n\n~~~example\n!!! tip\n    Unchanged\n\n~~~");
    assert!(code
        .body
        .contains(">\n~~~example\n!!! tip\n    Unchanged\n\n</code>"));
    let doc = body(r"$a*b*c$ and $\{ x \}$ and $x_1+y_2$");
    for literal in ["a*b*c", r"\{ x \}", "x_1+y_2"] {
        assert!(doc.body.contains(literal), "{}", doc.body);
    }
    assert!(!body("\x60math-inline\x60 and math-display").has_math);
    assert_eq!(
        body(r#"<a href="https://example.org">www.example.org</a>"#)
            .body
            .matches("<a ")
            .count(),
        1
    );
}

#[test]
fn wiki_links_folding_and_toc_preserve_intent() {
    let doc = body("[[#My Section|label]]\n\n![[audio.mp3]]");
    assert!(doc.body.contains(r##"href="#my-section">label"##));
    assert!(doc.body.contains("href=\"audio.mp3\""));
    for (marker, attr) in [("+", " open"), ("-", "")] {
        let doc = body(&format!("> [!NOTE]{marker} Title\n> Body"));
        assert!(doc.body.contains(&format!(
            "<details class=\"callout callout-note\"{attr}><summary class=\"callout-title\">Title</summary>"
        )));
        assert!(doc.body.contains("Body"));
        let marked = body(&format!("> [!NOTE]{marker} + Пример **текста**\n> Body"));
        assert!(marked
            .body
            .contains(">+ Пример <strong>текста</strong></summary>"));
    }
    let s = "[TOC]\n\n## Test\n";
    assert_eq!(body(s).body, body(&s.replace('\n', "\r\n")).body);
}

#[test]
fn raw_headings_span_lines_but_ignore_commented_markup() {
    let source = "<!-- <h1>Hidden</h1> -->\n\n<div>\n<!--\n<h1>Hidden too</h1>\n-->\n<h1 id='intro'>\nTitle &amp; <em>more</em>\n</h1>\n<H2>Visible</H2>\n</div>\n\n<!-- <h1>Unclosed</h1>";
    let doc = body(source);
    assert_eq!(doc.title.as_deref(), Some("Title & more"));
    for entries in [
        doc.toc,
        markdown_toc(source, MarkdownDialect::Obsidian, false),
    ] {
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].id, "intro");
        assert_eq!(entries[0].title, "Title & more");
        assert_eq!(entries[1].title, "Visible");
    }
}

#[test]
fn obsidian_targets_are_literal_even_with_inline_extensions() {
    let html = body("[[H~2~O]] [[A^2^|alias]] [[$name$]] ![[H~2~O.png]] H~2~O $x$ $[[y]]$").body;
    for attr in [
        r#"href="H~2~O.md""#,
        r#"href="A^2^.md""#,
        r#"href="$name$.md""#,
        r#"src="H~2~O.png""#,
    ] {
        assert!(html.contains(attr), "{html}");
    }
    assert!(html.contains("H<sub>2</sub>O"));
    assert_eq!(html.matches("math-inline").count(), 2);
    assert!(!html.contains("y.md"));
}

#[test]
fn toc_only_matches_full_render_and_ffi() {
    let source = "# Same {#custom}\n\n# Same\n\n## Other {#custom}\n\n# Å **ä** \x60b\x60 \0 ![pic](file)\n\n~~~\n# no\n~~~";
    let entries = markdown_toc(source, MarkdownDialect::Obsidian, false);
    let expected = serde_json::to_string(&body(source).toc).unwrap();
    assert_eq!(serde_json::to_string(&entries).unwrap(), expected);
    assert_eq!(entries[2].id, "custom-1");
    assert_eq!(entries.len(), 4);
    unsafe {
        let doc = mdvu_core::ffi::mdvu_toc_bytes(
            source.as_ptr().cast(),
            source.len(),
            std::ptr::null(),
            false,
        );
        assert!(!doc.is_null());
        assert_eq!(
            CStr::from_ptr(mdvu_core::ffi::mdvu_document_get_toc_json(doc))
                .to_str()
                .unwrap(),
            expected
        );
        mdvu_core::ffi::mdvu_document_free(doc);
        assert!(
            mdvu_core::ffi::mdvu_toc_bytes(std::ptr::null(), 1, std::ptr::null(), false).is_null()
        );
    }
}

#[test]
fn commented_frontmatter_still_selects_the_document_dialect() {
    for newline in ["\n", "\r\n"] {
        let source = [
            "---",
            "# settings",
            "dialect: obsidian",
            "---",
            "[[Target]]",
        ]
        .join(newline);
        let (doc, dialect) =
            render_markdown_body(&source, MarkdownDialect::Generic, false, "light", false);
        assert_eq!(dialect, MarkdownDialect::Obsidian);
        assert!(doc.body.contains("href=\"Target.md\""));
    }
}

#[test]
fn display_math_classification_tracks_newlines_after_previous_pairs() {
    let source = "Read $$a_b$$ and $$c_d$$.\n\n$$e_f$$\n\n Read $$g_h$$.";
    let (prepared, _) =
        MarkdownPipeline::new(MarkdownDialect::Generic, false).preprocess_cow(source);
    assert!(prepared.contains("a&#95;b"));
    assert!(prepared.contains("c&#95;d"));
    assert!(prepared.contains(">e_f</div>"));
    assert!(prepared.contains("g&#95;h"));
}

#[test]
fn tilde_fences_preserve_literal_text_and_nearby_markup() {
    let doc = body("~~~text\nx~2~\n~~~\n\n~~old~~ and H~2~O and {++new++}");
    assert!(doc.body.contains("x~2~"));
    assert!(doc.body.contains("<del>old</del>"));
    assert!(doc.body.contains("H<sub>2</sub>O"));
    assert!(doc.body.contains(r#"<ins class="critic-add">new</ins>"#));
    let url = body("See https://example.org/a~~b~~c");
    assert!(url.body.contains(r#"href="https://example.org/a~~b~~c""#));
}

#[test]
fn admonition_prefilter_distinguishes_inline_tokens_and_indented_openers() {
    let doc = body("inline :::note\n\n    :::note\n\n   :::note[Title]\r\nBody\r\n:::\r\n");
    assert_eq!(doc.body.matches("<aside").count(), 1);
    assert!(doc.body.contains("Title"));
    assert!(doc.body.contains("inline :::note"));
    assert!(doc.body.contains("<code>:::note"));
}

#[test]
fn indented_code_does_not_extend_a_colon_admonition() {
    for indent in ["    ", "\t"] {
        let doc = body(&format!(
            ":::note\n{indent}```\n{indent}x\n{indent}```\n:::\n\nAfter"
        ));
        let (callout, rest) = doc.body.split_once("</aside>").expect("closed callout");
        assert!(callout.contains("x"), "{}", doc.body);
        assert!(rest.contains("<p>After</p>"), "{}", doc.body);
    }
}

#[test]
fn multiline_heading_keeps_the_browser_word_boundary() {
    for separator in ["\n", "  \n", "\\\r\n"] {
        let source = format!("First{separator}*second*\n===\n\n## First second\n");
        let rendered = body(&source);
        let toc = markdown_toc(&source, MarkdownDialect::Obsidian, false);
        for entries in [&toc, &rendered.toc] {
            assert_eq!(entries[0].title, "First\nsecond");
            assert_eq!(entries[0].id, "first-second");
            assert_eq!(entries[1].id, "first-second-1");
        }
    }
}

#[test]
fn pending_diagram_carries_only_resolved_cache_themes() {
    let source = "```mermaid\ngraph TD; ColdAudit-->Pending\n```";
    for theme in ["light", "dark", "system", "auto"] {
        let rendered = MarkdownParser::new(theme).render(source);
        assert!(rendered.has_mermaid);
        if matches!(theme, "light" | "dark") {
            assert!(rendered
                .body
                .contains(&format!("data-diagram-theme=\"{theme}\"")));
        } else {
            assert!(!rendered.body.contains("data-diagram-theme"));
        }
    }
}
