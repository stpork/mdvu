const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('src/windows/src/shell.js','utf8');
test('selection reuses the tree and reveals ancestors after 100 switches', () => {
  const events=[];
  const ancestor = {
    style:{display:'none'},parentElement:{closest:()=>null},
    previousElementSibling:{setAttribute(name, value) { this[name] = value; }, querySelector:()=>({classList:{add:name=>events.push(name)}})}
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
  assert.equal(ancestor.previousElementSibling['aria-expanded'], 'true');
  assert.equal(events.length,400);
  assert.deepEqual(events.slice(-4),['-active','active','expanded','scroll']);
});

test('folders and files use keyboard controls and a double click toggles only once', () => {
  const folder = {
    nextElementSibling: {style: {display: 'block'}},
    addEventListener(type, handler) { this[type] = handler; },
    querySelector: () => ({classList: {toggle() {}}}),
    setAttribute(name, value) { this[name] = value; },
  };
  const tree = {
    querySelector: () => null,
    querySelectorAll: selector => selector === '.nav-folder-header' ? [folder] : [],
  };
  const window = {
    __mdvuBootstrap: {items: [{is_dir:true, name:'root', children:[{name:'a.md',path:'a.md'}]}]},
    addEventListener() {},
  };
  vm.runInNewContext(source, {
    document: {getElementById: id => id === 'mdvu-nav-tree' ? tree : null},
    window, matchMedia: () => ({addEventListener() {}}),
  });
  assert.match(tree.innerHTML, /<button [^>]*nav-folder-header/);
  assert.match(tree.innerHTML, /<button [^>]*nav-file/);
  folder.click({detail:1}); folder.click({detail:2});
  assert.equal(folder.nextElementSibling.style.display, 'none');
  assert.equal(folder['aria-expanded'], 'false');
  folder.click({detail:0});
  assert.equal(folder.nextElementSibling.style.display, 'block');
  window.__mdvuNavMode = 'list';
  window.__mdvuUpdateNavigator(window.__mdvuInitialVault);
  assert.match(tree.innerHTML, /<button [^>]*nav-file/);
});
