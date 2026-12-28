use std::ffi::{CStr, CString};
use std::sync::OnceLock;

pub static MARKDOWN_CSS: &str = include_str!("../../../assets/markdown.css");
pub static APP_JS: &str = include_str!("../../../assets/app.js");

pub const RUNTIME_MANIFEST: &str = include_str!("../../../scripts/runtime-assets/manifest.json");

fn runtime_metadata(name: &str) -> Option<&'static serde_json::Value> {
    static MANIFEST: OnceLock<Option<serde_json::Value>> = OnceLock::new();
    MANIFEST
        .get_or_init(|| serde_json::from_str(RUNTIME_MANIFEST).ok())
        .as_ref()?
        .get("assets")?
        .get(name)
}

static MARKDOWN_CSS_C: OnceLock<Option<CString>> = OnceLock::new();
static APP_JS_C: OnceLock<Option<CString>> = OnceLock::new();
static MERMAID_SOURCE: OnceLock<Option<CString>> = OnceLock::new();
static MERMAID_JS: OnceLock<Option<CString>> = OnceLock::new();
static PLANTUML_JS: OnceLock<Option<CString>> = OnceLock::new();
static KATEX_JS: OnceLock<Option<CString>> = OnceLock::new();

// Universal macOS packages share reader and engine assets between CPU slices.
#[cfg(feature = "bundle-assets")]
fn bundle_bytes(file: &str) -> Option<Vec<u8>> {
    // macOS may report the Homebrew command symlink as the executable.
    let executable = std::env::current_exe().ok()?.canonicalize().ok()?;
    let resources = executable.parent()?.parent()?.join("Resources");
    std::fs::read(resources.join(file)).ok()
}

fn runtime_bytes(name: &str) -> Option<std::borrow::Cow<'static, [u8]>> {
    #[cfg(feature = "bundle-assets")]
    return bundle_bytes(&format!("{name}.br")).map(std::borrow::Cow::Owned);
    #[cfg(not(feature = "bundle-assets"))]
    Some(std::borrow::Cow::Borrowed(match name {
        "mermaid" => include_bytes!("../../../assets/mermaid.br"),
        "plantuml" => include_bytes!("../../../assets/plantuml.br"),
        "katex" => include_bytes!("../../../assets/katex.br"),
        _ => return None,
    }))
}

fn runtime(name: &str) -> Option<CString> {
    let size = runtime_metadata(name)?["sourceBytes"].as_u64()?;
    decompress_brotli(&runtime_bytes(name)?, size)
}

#[cfg(target_os = "macos")]
fn decompress_brotli(bytes: &[u8], size: u64) -> Option<CString> {
    // libcompression supports Brotli on macOS 12 and later.
    #[link(name = "compression")]
    unsafe extern "C" {
        fn compression_decode_buffer(
            dst: *mut u8,
            dst_size: usize,
            src: *const u8,
            src_size: usize,
            scratch: *mut std::ffi::c_void,
            algorithm: u32,
        ) -> usize;
    }
    const COMPRESSION_BROTLI: u32 = 0xb02;
    let size = usize::try_from(size).ok()?;
    // The API returns dst_size on overflow. One spare byte distinguishes that
    // case from an exact fit and supplies the C string's terminator.
    let mut output = vec![0; size.checked_add(1)?];
    // SAFETY: the two disjoint buffers remain valid for the specified lengths.
    let written = unsafe {
        compression_decode_buffer(
            output.as_mut_ptr(),
            output.len(),
            bytes.as_ptr(),
            bytes.len(),
            std::ptr::null_mut(),
            COMPRESSION_BROTLI,
        )
    };
    if written == 0 || written != size {
        return None;
    }
    CString::from_vec_with_nul(output).ok()
}

#[cfg(not(target_os = "macos"))]
fn decompress_brotli(bytes: &[u8], size: u64) -> Option<CString> {
    use std::io::Read;

    let reader = brotli_decompressor::Decompressor::new(bytes, 64 * 1024);
    let mut output = Vec::with_capacity(usize::try_from(size.checked_add(1)?).ok()?);
    reader.take(size + 1).read_to_end(&mut output).ok()?;
    if output.is_empty() || output.len() as u64 != size {
        return None;
    }
    CString::new(output).ok()
}

pub fn get_markdown_css_c_str() -> Option<&'static CStr> {
    MARKDOWN_CSS_C
        .get_or_init(|| {
            #[cfg(feature = "bundle-assets")]
            let bytes = bundle_bytes("markdown.css")?;
            #[cfg(not(feature = "bundle-assets"))]
            let bytes = MARKDOWN_CSS;
            CString::new(bytes).ok()
        })
        .as_deref()
}

pub fn get_app_js_c_str() -> Option<&'static CStr> {
    APP_JS_C
        .get_or_init(|| {
            #[cfg(feature = "bundle-assets")]
            let bytes = bundle_bytes("app.js")?;
            #[cfg(not(feature = "bundle-assets"))]
            let bytes = APP_JS;
            CString::new(bytes).ok()
        })
        .as_deref()
}

/// Native workers evaluate the bundle directly; HTML exports need the escaped loader below.
pub fn get_mermaid_source_c_str() -> Option<&'static CStr> {
    MERMAID_SOURCE.get_or_init(|| runtime("mermaid")).as_deref()
}

pub fn get_mermaid_source() -> Result<&'static str, &'static str> {
    get_mermaid_source_c_str()
        .and_then(|s| s.to_str().ok())
        .ok_or("Failed to decompress Mermaid bundle")
}

// Stream the quoted source into the page. A second cached copy is only
// needed by older ABI clients which request the full loader explicitly.
pub(crate) fn append_mermaid_loader(out: &mut String, source: &str) {
    use std::fmt::Write;
    out.push_str("(()=>{const load=()=>window.__mdvuLoadMermaid(\"");
    let mut last = 0;
    for (i, b) in source.bytes().enumerate() {
        if b > 31 && !matches!(b, b'<' | b'"' | b'\\') {
            continue;
        }
        out.push_str(&source[last..i]);
        match b {
            b'"' => out.push_str("\\\""),
            b'\\' => out.push_str("\\\\"),
            b'\n' => out.push_str("\\n"),
            b'\r' => out.push_str("\\r"),
            b'\t' => out.push_str("\\t"),
            _ => {
                let _ = write!(out, "\\u{b:04x}");
            }
        }
        last = i + 1;
    }
    out.push_str(&source[last..]);
    out.push_str("\");if(window.__mdvuLoadMermaid)load();else document.addEventListener('DOMContentLoaded',load,{once:true})})();");
}

pub fn get_mermaid_c_str() -> Option<&'static CStr> {
    MERMAID_JS
        .get_or_init(|| {
            let source = get_mermaid_source().ok()?;
            let mut out = String::with_capacity(source.len() + source.len() / 8);
            append_mermaid_loader(&mut out, source);
            CString::new(out).ok()
        })
        .as_deref()
}

pub fn get_plantuml_c_str() -> Option<&'static CStr> {
    PLANTUML_JS.get_or_init(|| runtime("plantuml")).as_deref()
}

pub fn get_katex_c_str() -> Option<&'static CStr> {
    KATEX_JS.get_or_init(|| runtime("katex")).as_deref()
}

pub fn get_mermaid_js() -> Result<&'static str, &'static str> {
    get_mermaid_c_str()
        .and_then(|cs| cs.to_str().ok())
        .ok_or("Failed to decompress Mermaid bundle")
}

pub fn get_plantuml_js() -> Result<&'static str, &'static str> {
    get_plantuml_c_str()
        .and_then(|cs| cs.to_str().ok())
        .ok_or("Failed to decompress PlantUML bundle")
}

pub fn get_katex_js() -> Result<&'static str, &'static str> {
    get_katex_c_str()
        .and_then(|cs| cs.to_str().ok())
        .ok_or("Failed to decompress KaTeX bundle")
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bounded_brotli_decoder_requires_the_complete_expected_output() {
        let bytes = b"\x0f\x06\x80Hello, world!\x03";
        assert_eq!(
            decompress_brotli(bytes, 13).unwrap().as_bytes(),
            b"Hello, world!"
        );
        assert!(decompress_brotli(&bytes[..bytes.len() - 1], 13).is_none());
        assert!(decompress_brotli(bytes, 5).is_none());
        assert!(decompress_brotli(bytes, 100).is_none());
        assert!(decompress_brotli(b"", 0).is_none());
    }
    #[test]
    fn native_mermaid_uses_raw_source_and_exports_keep_the_html_safe_loader() {
        let source = get_mermaid_source().unwrap();
        assert_eq!(
            source.len(),
            serde_json::from_str::<serde_json::Value>(RUNTIME_MANIFEST).unwrap()["assets"]
                ["mermaid"]["sourceBytes"]
                .as_u64()
                .unwrap() as usize
        );
        let export = get_mermaid_js().unwrap();
        assert!(export.contains("window.__mdvuLoadMermaid("));
        assert!(!export.contains('<'));
        assert_eq!(get_mermaid_source().unwrap().as_ptr(), source.as_ptr());
    }
}
