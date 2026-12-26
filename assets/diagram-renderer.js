// Runs in the native renderer WebView, never in the reading document.
(()=>{'use strict';
window.requestAnimationFrame=callback=>setTimeout(()=>callback(performance.now()),0);
const send=value=>{value.session=window.__mdvuRendererSession||'';if(window.webkit?.messageHandlers?.diagramResult)window.webkit.messageHandlers.diagramResult.postMessage(value);else window.chrome.webview.postMessage(JSON.stringify(value))};
window.__mdvuRunDiagramJob=async job=>{
const start=performance.now();let result;
try{
let svg;
if(job.renderer==='mermaid'){
mermaid.mdvuInitialize(job.dark);
svg=(await mermaid.render('mdvu-worker-diagram',job.source)).svg;
}else if(job.renderer==='plantuml'){
svg=await new Promise((resolve,reject)=>PlantUML.renderToString(job.source.split(/\r?\n/),value=>value?resolve(value):reject(new Error('PlantUML returned empty output')),error=>reject(new Error(error)),{dark:job.dark}));
window.__mdvuValidateDiagramSVG('plantuml',svg);
}else throw new Error('Unknown diagram renderer');
if(typeof svg!=='string'||svg.length>10000000||(svg.length>3333333&&new TextEncoder().encode(svg).length>10000000))throw new Error('Diagram output exceeds 10 MB');
result={id:job.id,svg,ms:performance.now()-start,type:job.source.split('\n')[0]};
}catch(error){result={id:job.id,error:String(error.message||error),ms:performance.now()-start,type:job.source.split('\n')[0]}}
finally{document.body.replaceChildren()}
send(result);
};
send({ready:true});
})();
