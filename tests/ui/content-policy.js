// Shared by the native WebKit and WebView2 runners.
function matchesErrors(actual, expected) {
  const normalize = value => (value || '').replace(/\r\n/g, '\n').trim();
  const remaining = actual.slice();
  // Match exact messages before source-only entries, consuming every hit once.
  const ordered = expected.slice().sort((a,b) => Number(!!b.message) - Number(!!a.message));
  for (const known of ordered) {
    const index = remaining.findIndex(e => normalize(known.source) === normalize(e.source)
      && (!known.message || known.message === e.message));
    if (index < 0) return false;
    remaining.splice(index, 1);
  }
  return !remaining.length;
}

function checkMedia(article, expected) {
  const mathErrors = article.querySelectorAll('.katex-error').length;
  const images = [...article.querySelectorAll('img')].map(img => ({
    src: img.getAttribute('src'), loaded: img.complete && img.naturalWidth > 0
  }));
  const missing = images.filter(image => !image.loaded && !/^https?:/i.test(image.src)).map(image => image.src);
  const missingSet = [...new Set(missing)].sort();
  const passed = mathErrors === (expected.mathErrors || 0)
    && JSON.stringify(missingSet) === JSON.stringify([...(expected.missingImages || [])].sort());
  return {mathErrors, images, passed};
}

if (typeof module !== 'undefined') module.exports = {matchesErrors, checkMedia};
