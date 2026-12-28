use crate::assets::{get_katex_js, get_mermaid_source, get_plantuml_js};
use crate::parser::escape_html;

#[allow(clippy::too_many_arguments)] // Preserve the public rendering API.
pub fn make_html_selective(
    body: &str,
    title: &str,
    theme: &str,
    full_width: bool,
    base_url: Option<&str>,
    embed_katex: bool,
    embed_mermaid: bool,
    embed_plantuml: bool,
) -> String {
    PageOptions {
        title,
        theme,
        full_width,
        base_url,
        embed_katex,
        embed_mermaid,
        embed_plantuml,
    }
    .build(body)
    .unwrap_or_else(|error| format!("<p>{}</p>", escape_html(error)))
}

pub(crate) struct PageOptions<'a> {
    pub title: &'a str,
    pub theme: &'a str,
    pub full_width: bool,
    pub base_url: Option<&'a str>,
    pub embed_katex: bool,
    pub embed_mermaid: bool,
    pub embed_plantuml: bool,
}

impl PageOptions<'_> {
    pub fn build(self, body: &str) -> Result<String, &'static str> {
        use std::fmt::Write;
        let Self {
            title,
            theme,
            full_width,
            base_url,
            embed_katex,
            embed_mermaid,
            embed_plantuml,
        } = self;
        let mut random = [0u8; 16];
        getrandom::fill(&mut random).expect("OS randomness is required for document isolation");
        let nonce: String = random.iter().map(|b| format!("{b:02x}")).collect();
        let base_tag = match base_url {
            Some(url) => format!("<base href=\"{}\">", escape_html(url)),
            None => String::new(),
        };

        let full_width_class = if full_width { "full-width" } else { "" };
        let theme_val = if theme.is_empty() { "system" } else { theme };

        let katex = embed_katex.then(get_katex_js).transpose()?;
        let mermaid = embed_mermaid.then(get_mermaid_source).transpose()?;
        let plantuml = embed_plantuml.then(get_plantuml_js).transpose()?;
        let policy =
            include_str!("../../../assets/document-policy.html").replace("__NONCE__", &nonce);
        #[cfg(not(feature = "bundle-assets"))]
        let (app_js, markdown_css) = (crate::assets::APP_JS, crate::assets::MARKDOWN_CSS);
        #[cfg(feature = "bundle-assets")]
        let (app_js, markdown_css) = (
            crate::assets::get_app_js_c_str()
                .and_then(|text| text.to_str().ok())
                .ok_or("Missing or invalid app.js")?,
            crate::assets::get_markdown_css_c_str()
                .and_then(|text| text.to_str().ok())
                .ok_or("Missing or invalid markdown.css")?,
        );
        let mut out = String::with_capacity(
            body.len()
                + app_js.len()
                + markdown_css.len()
                + 2048
                + katex.map_or(0, str::len)
                + mermaid.map_or(0, |s| s.len() + s.len() / 8)
                + plantuml.map_or(0, str::len),
        );
        let _ = write!(
            out,
            r#"<!doctype html>
<html class="{full_width_class}" data-theme="{escaped_theme}">
<head>
    <meta charset="utf-8">
    {policy}
    {base_tag}
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>{escaped_title}</title>
    <style>{markdown_css}</style>
    <script nonce="{nonce}">{app_js}</script>
</head>
<body>
    <article>{body}</article>
    "#,
            escaped_title = escape_html(title),
            escaped_theme = escape_html(theme_val),
        );
        for (source, loader) in [(katex, false), (mermaid, true), (plantuml, false)] {
            if let Some(script) = source {
                let _ = write!(out, r#"<script nonce="{nonce}">"#);
                if loader {
                    crate::assets::append_mermaid_loader(&mut out, script)
                } else {
                    out.push_str(script)
                }
                out.push_str("</script>\n");
            }
        }
        out.push_str("\n</body>\n</html>");
        Ok(out)
    }
}

pub fn make_html(
    body: &str,
    title: &str,
    theme: &str,
    full_width: bool,
    base_url: Option<&str>,
    embed_diagram_engines: bool,
) -> String {
    make_html_selective(
        body,
        title,
        theme,
        full_width,
        base_url,
        embed_diagram_engines,
        embed_diagram_engines,
        embed_diagram_engines,
    )
}
