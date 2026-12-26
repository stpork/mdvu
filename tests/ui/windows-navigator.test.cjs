const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('src/windows/src/shell.js','utf8');
test('selection reuses the tree and reveals ancestors after 100 switches', () => {
  const events=[];
  const ancestor = {
    style:{display:'none'},parentElement:{closest:()=>null},
    previousElementSibling:{querySelector:()=>({classList:{add:name=>events.push(name)}})}
  };
  const entry = {
    classList:{add:name=>events.push(name)},
    closest:()=>ancestor,scrollIntoView:()=>events.push('scroll')
  };
  const start = source.indexOf('  const vaultFiles =');
  const end = source.indexOf('  // Setup Vault',start);
  assert.ok(start>0 && end>start);
  const api = vm.runInNewContext(source.slice(start,end)+';({selectVaultFile,vaultFiles})',{
    document:{querySelector:()=>({classList:{remove:name=>events.push('-'+name)}})}
  });
  api.vaultFiles.set('C:/docs/a.md',entry);
  for(let i=0;i<100;i++) api.selectVaultFile('C:\\docs\\a.md');
  assert.equal(ancestor.style.display,'block');
  assert.equal(events.length,400);
  assert.deepEqual(events.slice(-4),['-active','active','expanded','scroll']);
});
