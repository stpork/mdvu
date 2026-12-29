#!/usr/bin/env python3
"""Run the native macOS UI on every Markdown fixture; retain checks, profiles and screenshots."""
import argparse, csv, ctypes, hashlib, json, os, pathlib, platform, re, subprocess, tempfile, time
root = pathlib.Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument('binary', nargs='?', default='dist/mdvu.app/Contents/MacOS/mdvu')
parser.add_argument('--output', default='test-results/macos')
parser.add_argument('--fixture', action='append', help='Fixture path relative to tests/fixtures; repeat to select documents')
parser.add_argument('--fixture-root', default='tests/fixtures', help='Directory containing the selected fixtures')
parser.add_argument('--audit-script', help='Use a specific content audit instead of the UI control matrix')
parser.add_argument('--fail-fast', action='store_true', help='Run the largest fixture first and stop on failure')
parser.add_argument('--timer-only', action='store_true', help='CI correctness checks without screenshots or frame timing')
parser.add_argument('--snapshots', action='store_true', help='Also capture screenshots in timer mode (requires an unlocked screen)')
parser.add_argument('--warm-passes', type=int, default=1, choices=range(1,21), help='Repeat scrolling to separate first-use layout from steady warm frames')
parser.add_argument('--controls', choices=['representative','all','none'], default='representative', help='Full UI matrix on representative documents, every fixture, or none')
parser.add_argument('--resume', action='store_true', help='Preserve passed fixtures from the same executable and Rust library')
args = parser.parse_args()
report_only = args.timer_only and not args.snapshots
os.chdir(root)
output = pathlib.Path(args.output).resolve(); output.mkdir(parents=True, exist_ok=True)
binary = pathlib.Path(args.binary).resolve()
fixture_root = pathlib.Path(args.fixture_root).resolve()
fixtures = [fixture_root/name for name in args.fixture] if args.fixture else sorted(fixture_root.rglob('*.md'))
if not fixtures: parser.error("No Markdown fixtures selected")
if args.fail_fast: fixtures.sort(key=lambda path: -path.stat().st_size)
class RUsage(ctypes.Structure):
    _fields_ = [('uuid',ctypes.c_uint8*16)] + [(name,ctypes.c_uint64) for name in ('user','system','idle','interrupt','pageins','wired','resident','footprint','start','exit','childUser','childSystem','childIdle','childInterrupt','childPageins','childElapsed','diskRead','diskWrite')]
libproc=ctypes.CDLL('/usr/lib/libproc.dylib')
libproc.proc_pid_rusage.argtypes=[ctypes.c_int,ctypes.c_int,ctypes.c_void_p]
def footprint(pid):
    usage=RUsage()
    return usage.footprint if libproc.proc_pid_rusage(pid,2,ctypes.byref(usage))==0 else None
def processes():
    data = subprocess.check_output(['/bin/ps','-axo','pid=,ppid=,rss=,time=,comm='], text=True)
    result = {}
    for line in data.splitlines():
        fields = line.strip().split(None,4)
        if len(fields) != 5: continue
        pid, parent, rss, cpu, command = fields
        seconds = 0.0
        for part in cpu.split(':'): seconds = seconds*60+float(part)
        result[int(pid)] = {'parent':int(parent),'rssBytes':int(rss)*1024,'cpuMs':seconds*1000,'command':command}
    return result
expected_errors=json.loads((root/'tests/ui/expected-diagram-errors.json').read_text())
control_fixtures=json.loads((root/'tests/ui/control-fixtures.json').read_text())
ui_source=f'window.__mdvuWarmPasses={args.warm_passes};\n'+(root/'tests/ui/check-controls.js').read_text()+'\n'+(root/'tests/ui/check-fixture.js').read_text()
if args.audit_script:
    ui_source = (root/'assets/diagram-output.js').read_text()+'\n'+pathlib.Path(args.audit_script).read_text()
if args.timer_only:
    ui_source="""window.__mdvuTimingMode='timer';
(() => {
    let next = 0, pending = false;
    const callbacks = new Map();
    window.requestAnimationFrame = callback => {
        callbacks.set(++next, callback);
        if (!pending) {
            pending = true;
            window.webkit.messageHandlers.uiControl.postMessage('auditFrame');
        }
        return next;
    };
    window.cancelAnimationFrame = id => callbacks.delete(id);
    window.__mdvuAuditFrame = () => {
        pending = false;
        const now = performance.now();
        for (const id of [...callbacks.keys()]) {
            const callback = callbacks.get(id);
            callbacks.delete(id);
            if (callback) callback(now);
        }
    };
})();
""" + ui_source
policy = json.loads((root/'tests/ui/content-policy.json').read_text())
ui_source = (root/'tests/ui/content-policy.js').read_text() + '\n' + ui_source
def audit_script(name):
    settings = {
        'ContentPolicy': policy.get(name, {}),
        'FullControlAudit': args.controls == 'all' or args.controls == 'representative' and name in control_fixtures,
        'AuditIdleProbe': name == 'test-heavy.md',
        'ExpectedDiagramErrors': expected_errors.get(name, []),
    }
    return ''.join(f'window.__mdvu{key}={json.dumps(value)};\n' for key, value in settings.items()) + ui_source
requested = {path.relative_to(fixture_root).as_posix(): path for path in fixtures}
def script_hash(name):
    return hashlib.sha256(audit_script(name).encode()).hexdigest()
results = {'binary':str(binary),'binarySha256':hashlib.sha256(binary.read_bytes()).hexdigest(),'fixtureRoot':str(fixture_root),'macOS':platform.mac_ver()[0],'machine':platform.machine(),'warmPasses':args.warm_passes,'fixtures':[], 'memoryNote':'App RSS is sampled directly. WebKit RSS includes only processes newly created during this isolated fixture run; XPC services may have parent PID 1. Shared pages can be counted more than once.'}
core = binary.parent.parent/'Frameworks/libmdvu_core.dylib'
results['coreSha256'] = hashlib.sha256(core.read_bytes()).hexdigest() if core.exists() else None
# SwiftPM resources and bundle-assets builds can change without relinking either binary.
resources = binary.parent.parent / 'Resources'
results['resourceSha256'] = {
    file.relative_to(resources).as_posix(): hashlib.sha256(file.read_bytes()).hexdigest()
    for file in sorted(resources.rglob('*')) if file.is_file()
} if binary.parent.name == 'MacOS' else {}
results['runtimeManifest'] = json.loads((root/'scripts/runtime-assets/manifest.json').read_text())
results['auditSha256'] = hashlib.sha256(ui_source.encode()).hexdigest()
results['controls'] = args.controls
results['reportOnly'] = report_only
if args.resume and (output/'results.json').exists():
    previous = json.loads((output/'results.json').read_text())
    if any(previous.get(key) != results[key] for key in ('binarySha256','coreSha256','resourceSha256','runtimeManifest','warmPasses','auditSha256','controls','fixtureRoot','reportOnly')):
        raise SystemExit('Cannot resume: build or benchmark settings changed')
    for item in previous['fixtures']:
        key = item['fixture']
        if key not in requested or not item['passed'] or item.get('scriptSha256') != script_hash(key):
            continue
        if not report_only:
            image = output / (key[:-3].replace('/', '__') + '.png')
            if item.get('screenshot') != str(image) or not image.is_file():
                continue
        if item.get('fixtureSha256') == hashlib.sha256(requested[key].read_bytes()).hexdigest():
            results['fixtures'].append(item)
    # A fully reused subset never enters the body of the loop below.
    (output/'results.json').write_text(json.dumps(results, ensure_ascii=False, indent=2))
for fixture in fixtures:
    name = fixture.relative_to(fixture_root).as_posix()
    if any(item['fixture'] == name for item in results['fixtures']): continue
    stem = name[:-3].replace('/','__')
    image, diagnostic = output/(stem+'.png'), output/(stem+'-ui.json')
    for path in [image,diagnostic]: path.unlink(missing_ok=True)
    check_script=output/(stem+'-check.js')
    check_script.write_text(audit_script(name))
    before = set(processes()); start = time.perf_counter()
    env = dict(os.environ, MDVU_PROFILE='1', MDVU_UI_SCRIPT=str(check_script), MDVU_UI_RESULT_FILE=str(diagnostic))
    env['MDVU_UI_REPORT_ONLY'] = '1' if report_only else '0'
    samples = []
    # Each launch needs a cold cache. Never remove a caller's existing directory.
    with tempfile.TemporaryDirectory(dir=output, prefix='mdvu-cache-') as cache, (output/(stem+'-stderr.log')).open('w') as log:
        env['MDVU_CACHE_DIR'] = cache
        process = subprocess.Popen([str(binary),'--theme','light','--snapshot',str(image),str(fixture)], stdout=log, stderr=log, env=env)
        while process.poll() is None and time.perf_counter()-start < 180:
            all_processes = processes(); own = all_processes.get(process.pid,{})
            webkit = {pid: info for pid,info in all_processes.items() if pid not in before and 'com.apple.WebKit.' in info['command']}
            physical=[footprint(pid) for pid in [process.pid,*webkit]]
            samples.append({'elapsedMs':(time.perf_counter()-start)*1000,'appRssBytes':own.get('rssBytes',0),'appCpuMs':own.get('cpuMs',0),'webkitRssBytes':sum(p['rssBytes'] for p in webkit.values()),'webkitCpuMs':sum(p['cpuMs'] for p in webkit.values()),'webkitProcesses':len(webkit),'physicalFootprintBytes':sum(physical) if all(p is not None for p in physical) else None,'processMemory':{pid:{'rssBytes':p['rssBytes'],'physicalFootprintBytes':physical[i+1]} for i,(pid,p) in enumerate(webkit.items())}})
            time.sleep(.25)
        if process.poll() is None:
            for pid in [process.pid,*webkit]:
                try: subprocess.run(['/usr/bin/sample',str(pid),'1','-file',str(output/(stem+f'-timeout-{pid}.txt'))],stdout=log,stderr=log,timeout=10)
                except subprocess.TimeoutExpired: pass
            process.kill(); process.wait()
    ui = json.loads(diagnostic.read_text()) if diagnostic.exists() else None
    profile = (output/(stem+'-stderr.log')).read_text()
    phases = {name:float(value) for name,value in re.findall(r'mdvu.profile\s+(\S+)\s+[\d.]+ ms\s+total\s+([\d.]+) ms',profile)}
    result = {'fixture':name,'scriptSha256':script_hash(name),'fixtureSha256':hashlib.sha256(fixture.read_bytes()).hexdigest(),'bytes':fixture.stat().st_size,'exit':process.returncode,'elapsedMs':(time.perf_counter()-start)*1000,'phases':phases,'ui':ui,'screenshot':str(image) if image.exists() else None,'samples':samples,'passed':process.returncode==0 and (report_only or image.exists()) and bool(ui and ui.get('passed'))}
    results['fixtures'].append(result)
    (output/'results.json').write_text(json.dumps(results,ensure_ascii=False,indent=2))
    if samples:
        with (output/(stem+'-processes.csv')).open('w') as f:
            writer=csv.DictWriter(f,fieldnames=samples[0]);writer.writeheader();writer.writerows(samples)
    print(f"{name}: {'PASS' if result['passed'] else 'FAIL'}; {result['elapsedMs']:.0f} ms",flush=True)
    if not result['passed']: print(profile[-12000:],flush=True)
    if args.fail_fast and not result['passed']: break
raise SystemExit(0 if all(item['passed'] for item in results['fixtures']) else 1)
