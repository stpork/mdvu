#!/usr/bin/env python3
"""Rebuild the shared offline engines from locked npm packages (see ARCHITECTURE.md)."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / 'scripts/runtime-assets'
BUILD = ROOT / 'target/runtime-assets'
expected = json.loads((LOCK / 'package.json').read_text())['packageManager']
actual = 'npm@' + subprocess.check_output(['npm', '--version'], text=True).strip()
if actual != expected:
    raise SystemExit(f'Expected {expected}, found {actual}. Run npx --yes --package={expected} -c "python3 scripts/update-renderer-assets.py"')
BUILD.mkdir(parents=True, exist_ok=True)
for name in ('package.json', 'package-lock.json'):
    shutil.copyfile(LOCK / name, BUILD / name)
subprocess.run(['npm', 'ci', '--prefix', str(BUILD), '--ignore-scripts', '--no-audit', '--no-fund'], check=True)
modules = BUILD / 'node_modules'
stdlib = json.loads((LOCK / 'stdlib-lock.json').read_text())
def download_stdlib(url):
    # A shared GitHub runner can hit the raw CDN's connection limit. Both
    # endpoints identify the same tag. The pinned digest is mandatory on either.
    mirror = url.replace("https://raw.githubusercontent.com/plantuml/plantuml/",
                         "https://cdn.jsdelivr.net/gh/plantuml/plantuml@")
    for attempt, endpoint in enumerate((url, mirror, url, mirror)):
        try:
            with urllib.request.urlopen(endpoint, timeout=30) as response:
                return response.read()
        except (urllib.error.URLError, TimeoutError) as error:
            if attempt == 3:
                raise
            print(f"Standard library fetch failed ({error}), retrying", flush=True)
            time.sleep(2**attempt)


for name, library in stdlib.items():
    source = download_stdlib(library['url'])
    if hashlib.sha256(source).hexdigest() != library['sha256']:
        raise ValueError(f'Stdlib integrity mismatch: {name}')
    (BUILD / (name + '.min.js')).write_bytes(source)
esbuild = ['node', str(modules / 'esbuild/bin/esbuild')]

def bundle(entry, output, *options):
    subprocess.run(esbuild + [str(entry), '--bundle', '--format=iife', '--platform=browser',
                             '--target=es2022', '--minify', '--outfile=' + str(output), *options], check=True)
    return output.read_bytes()

entry = BUILD / 'mermaid-entry.mjs'
entry.write_text("import mermaid from 'mermaid';\nimport elkLayouts from '@mermaid-js/layout-elk';\n"
                 "mermaid.registerLayoutLoaders(elkLayouts);\nimport {configureMermaid} from '../../assets/mermaid-adapter.mjs';\nglobalThis.mermaid=configureMermaid(mermaid);\n")
mermaid = bundle(entry, BUILD / 'mermaid.js')
entry = BUILD / 'plantuml-entry.mjs'
entry.write_text("import * as Viz from '@viz-js/viz';\nimport * as PlantUML from '@plantuml/core';\nimport './node_modules/@plantuml/core/themes.js';\n"
                 + ''.join(f"import './{name}.min.js';\n" for name in stdlib)
                 + "import '../../assets/diagram-output.js';\n"
                 + "import {createPlantUMLRenderer} from '../../assets/plantuml-adapter.mjs';\n"
                 + "globalThis.PlantUML=createPlantUMLRenderer(PlantUML,Viz);\n"
                 + "globalThis.__pl_script_state=globalThis.__pl_script_state||Object.create(null);\n"
                 + ''.join(f"globalThis.__pl_script_state['{name}.min.js']={{state:'loaded'}};\n" for name in stdlib))
# Viz embeds its WASM. A fixed module URL also works in standalone about:blank
# documents; it is an identifier, never a network dependency.
plantuml = bundle(entry, BUILD / 'plantuml.js',
                  '--define:import.meta.url="https://mdvu-runtime.invalid/viz.js"')
katex = (modules / 'katex/dist/katex.min.js').read_bytes()
manifest = {'compression': 'Brotli / .br, quality 11, lgwin 24', 'packages': {}, 'stdlib': stdlib, 'assets': {}}
for name in json.loads((BUILD / 'package.json').read_text())['dependencies']:
    package = json.loads((modules / name / 'package.json').read_text())
    manifest['packages'][name] = package['version']
for name, source in [('mermaid', mermaid), ('plantuml', plantuml), ('katex', katex)]:
    # Use Node's built-in encoder, already available for esbuild.
    compressed = subprocess.run(['node', '-e', """
        const fs = require('node:fs');
        const z = require('node:zlib');
        const source = fs.readFileSync(0);
        const packed = z.brotliCompressSync(source, {params: {
            [z.constants.BROTLI_PARAM_QUALITY]: 11,
            [z.constants.BROTLI_PARAM_LGWIN]: 24,
        }});
        if (!z.brotliDecompressSync(packed).equals(source)) throw Error('Brotli round trip failed');
        fs.writeFileSync(1, packed);
    """], input=source, stdout=subprocess.PIPE, check=True).stdout
    (ROOT / 'assets' / (name + '.br')).write_bytes(compressed)
    manifest['assets'][name] = {'sourceBytes': len(source), 'compressedBytes': len(compressed),
                              'sha256': hashlib.sha256(compressed).hexdigest()}
    print(f'{name}: {len(source):,} -> {len(compressed):,} bytes', flush=True)
(LOCK / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
