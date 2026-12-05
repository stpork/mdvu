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
        return core.renderToString(source, onSuccess, onError, options);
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
