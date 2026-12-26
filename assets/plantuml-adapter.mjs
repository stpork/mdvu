// TeaVM leaves some captions outside its zero-based viewport. Correct these
// layouts before caching, without creating a DOM or measuring the reader.
function fitPlantUML(svg, type, dark) {
  if (typeof svg !== 'string' || !['regex', 'packetdiag', 'salt', 'gantt'].includes(type)) return svg;
  if (dark && type === 'regex') {
    // Named groups keep their default light background even with white labels.
    svg = svg.replace(/(<rect\b[^>]*?) fill="#E8E8FF" stroke="#E8E8FF"/g, '$1 fill="#343451" stroke="#343451"');
  }
  const root = svg.match(/^<svg\b[^>]*>/)?.[0];
  const box = root?.match(/\bviewBox="0 0 (\d+(?:\.\d+)?) (\d+(?:\.\d+)?)"/);
  if (!box) return svg;
  let left = 0, top = 0;
  for (const [tag] of svg.matchAll(/<(?:text|rect)\b[^>]*>/g)) {
    for (const [, axis, value] of tag.matchAll(/\s([xy])="(-\d+(?:\.\d+)?)"/g)) {
      if (axis === 'x') left = Math.min(left, Math.floor(Number(value)));
      else top = Math.min(top, Math.floor(Number(value)));
    }
  }
  // Allow for stroke width and fractional font descenders at both edges.
  const pad = 2;
  const width = Number(box[1]) - left + 2 * pad;
  const height = Number(box[2]) - top + 2 * pad;
  const fitted = root.replace(box[0], `viewBox="${left - pad} ${top - pad} ${width} ${height}"`)
    .replace(/ width="[\d.]+"/, ` width="${width}"`)
    .replace(/ height="[\d.]+"/, ` height="${height}"`);
  return fitted + svg.slice(root.length);
}

// PlantUML's browser port omits its DOT factory; reuse the already bundled Viz runtime.
export function createPlantUMLRenderer(core, viz) {
  let instance;
  const sharedViz = {...viz, instance:() => instance ||= viz.instance().catch(error => { instance = null; throw error; })};
  globalThis.PLANTUML_VIZ = sharedViz;
  return {
    ...core,
    renderToString(lines, onSuccess, onError, options = {}) {
      const startDirective = /^\s*@start([a-z]+)\b/i;
      const start = lines.findIndex(line => startDirective.test(line));
      const type = start === -1 ? 'uml' : lines[start].match(startDirective)[1].toLowerCase();
      // The TeaVM port echoes the formula as monospace text for these directives.
      if (type === 'math' || type === 'latex') {
        onError('Standalone PlantUML math typesetting is unavailable in the offline renderer');
        return;
      }
      if (type !== 'dot') {
        const source = start === -1 ? ['@startuml', ...lines, '@enduml'] : [...lines];
        if (options.dark && !source.some(line => /^\s*skinparam\s+backgroundColor/i.test(line))) {
          source.splice(Math.max(start, 0) + 1, 0, 'skinparam backgroundColor transparent');
        }
        return core.renderToString(source, svg => onSuccess(fitPlantUML(svg, type, options.dark)), onError, options);
      }
      let end = lines.length - 1;
      while (end > start && !/^\s*@enddot\s*$/i.test(lines[end])) end--;
      if (end === start) { onError('Missing @enddot'); return; }
      const color = options.dark ? '#e0e0e0' : '#202020';
      sharedViz.instance().then(engine => engine.renderString(lines.slice(start + 1, end).join('\n'), {
        format:'svg', graphAttributes:{bgcolor:'transparent',color,fontcolor:color},
        nodeAttributes:{color,fontcolor:color}, edgeAttributes:{color,fontcolor:color}
      })).then(onSuccess, error => onError(String(error.message || error)));
    }
  };
}
