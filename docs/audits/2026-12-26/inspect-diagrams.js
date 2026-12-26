// Run in a freshly opened standalone export of tests/fixtures/test-diagrams.md.
// A hit flags geometry for visual inspection. It does not prove that ink was lost.
(async () => {
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  await window.__mdvuRenderDiagrams({all: true});
  const rows = [];
  for (const figure of document.querySelectorAll('article figure.diagram')) {
    figure.scrollIntoView({block: 'center', behavior: 'instant'});
    // MDVu detaches offscreen SVGs. Wait for the intersection and layout callbacks.
    for (let i = 0; i < 6; i++) await frame();
    const id = figure.previousElementSibling?.textContent.match(/\bD\d{3}\b/)?.[0];
    const svg = figure.querySelector('.diagram-content')?.shadowRoot?.querySelector('svg');
    if (!svg || !svg.clientWidth || !svg.clientHeight) {
      rows.push({id, error: 'SVG absent or empty'});
      continue;
    }
    const bounds = svg.getBoundingClientRect();
    const labels = [...svg.querySelectorAll('text')]
      .filter(node => node.textContent.trim())
      .map(node => ({text: node.textContent, rect: node.getBoundingClientRect()}));
    const outside = labels.filter(({rect}) =>
      rect.left < bounds.left - 1 || rect.top < bounds.top - 1 ||
      rect.right > bounds.right + 1 || rect.bottom > bounds.bottom + 1
    ).map(label => label.text);
    const overlaps = [];
    for (let i = 0; i < labels.length; i++) {
      const a = labels[i].rect;
      for (let j = i + 1; j < labels.length; j++) {
        const b = labels[j].rect;
        const w = Math.min(a.right, b.right) - Math.max(a.left, b.left);
        const h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
        const area = Math.min(a.width * a.height, b.width * b.height);
        if (w > 1 && h > 1 && w * h > 0.22 * area) {
          overlaps.push([labels[i].text, labels[j].text]);
        }
      }
    }
    rows.push({
      id, width: svg.clientWidth, height: svg.clientHeight, labels: labels.length,
      foreignObjects: svg.querySelectorAll('foreignObject').length, outside, overlaps
    });
  }
  const flagged = rows.filter(row => row.error || !row.id || !row.labels ||
    row.foreignObjects || row.outside.length || row.overlaps.length);
  const unique = new Set(rows.map(row => row.id)).size;
  return {count: rows.length, unique, passed: rows.length === 80 && unique === 80 && !flagged.length, flagged, rows};
})()
