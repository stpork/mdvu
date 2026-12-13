#!/usr/bin/env python3
"""Print separate core, platform and Swift coverage; never hide unexecuted GUI code."""
import json
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
report = root / 'target/coverage'
report.mkdir(parents=True, exist_ok=True)
core = report / 'rust.lcov'
windows = report / 'windows.lcov'
for name, path, source_dir in [
    ('Rust core', core if core.exists() else windows, '/src/core/src/'),
    ('Rust Windows frontend', windows if windows.exists() else core, '/src/windows/src/'),
]:
    covered = total = 0
    if path.exists():
        for record in path.read_text().split('end_of_record'):
            fields = dict(line.split(':', 1) for line in record.splitlines() if ':' in line)
            if source_dir in fields.get('SF', '').replace('\\', '/'):
                covered += int(fields['LH'])
                total += int(fields['LF'])
    print(f'{name}: {covered}/{total} executable lines ({covered / total:.2%})' if total else f'{name}: no data')
# SwiftPM exposes LLVM JSON on standard builders; Xcode-backed SwiftPM stores it in .build/out.
paths = ([report / 'swift.json'] if (report / 'swift.json').exists() else list((root / '.build').glob('**/codecov/*.json')))
for path in paths:
    payload = json.loads(path.read_text())
    covered = total = 0
    for file in payload.get('data', [{}])[0].get('files', []):
        if not pathlib.Path(file.get('filename', '')).is_relative_to(root / 'src/macos'): continue
        summary = file['summary']['lines']; covered += summary['covered']; total += summary['count']
    if total:
        print(f'Swift application: {covered}/{total} executable lines ({covered / total:.2%}) [{path}]')
        break
else:
    print('Swift JSON: unavailable; inspect the native Swift coverage artifacts in .build.')
