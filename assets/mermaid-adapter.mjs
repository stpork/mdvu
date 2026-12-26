import './diagram-output.js';

// Both the isolated WebView and standalone exports use the same initialization.
export function configureMermaid(engine) {
  let theme;
  engine.mdvuInitialize = dark => {
    const next = dark ? 'dark' : 'default';
    if (theme === next) return;
    engine.initialize({
      startOnLoad: false, securityLevel: 'strict', maxTextSize: 1_000_000,
      maxEdges: 10_000, theme: next, themeVariables: {background:'transparent'},
      suppressErrorRendering: true,
    });
    theme = next;
  };
  const render = engine.render.bind(engine);
  engine.render = async (...args) => {
    const output = await render(...args);
    globalThis.__mdvuValidateDiagramSVG('mermaid', output.svg);
    return output;
  };
  return engine;
}
