const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

function historyHarness() {
  const shell = fs.readFileSync('src/windows/src/gui_shell.rs', 'utf8');
  const start = shell.indexOf('  const historyPositions = [];');
  const end = shell.indexOf('  // Intercept article link clicks', start);
  assert.ok(start >= 0 && end > start);
  const frames = [];
  const anchors = [];
  const reader = {
    scrollTop: 0,
    scrollHeight: 4200,
    clientHeight: 200,
    scrollTo({top}) { this.scrollTop = top; },
  };
  const window = {
    __mdvuScrollToFragment(fragment) {
      anchors.push(fragment);
      reader.scrollTop = 300;
      return true;
    },
  };
  vm.runInNewContext(shell.slice(start, end).replaceAll('{{', '{').replaceAll('}}', '}'), {
    window,
    document: {
      getElementById: id => id === 'mdvu-main-content' ? reader : null,
      querySelector: () => null,
    },
    renderVault() {},
    requestAnimationFrame: callback => frames.push(callback),
  });
  const flush = () => {
    while (frames.length) frames.shift()();
  };
  const update = (historyIndex, fields = {}, settle = true) => {
    window.__mdvuUpdateDocument({historyIndex, ...fields});
    if (settle) flush();
  };
  return {reader, anchors, update, flush};
}

test('reopening a current entry preserves the forward position and its precedence over the fragment', () => {
  const {reader, anchors, update} = historyHarness();
  update(0);
  update(1, {fragment: 'goal'});
  assert.equal(reader.scrollTop, 300);
  reader.scrollTop = 1200;
  update(0, {historyNavigation: true});
  update(0);
  update(1, {historyNavigation: true, fragment: 'goal'});
  assert.equal(reader.scrollTop, 1200);
  assert.deepEqual(anchors, ['goal']);
  update(0, {historyNavigation: true});
  update(1, {historyTruncateFrom: 1});
  update(0, {historyNavigation: true});
  update(1, {historyNavigation: true});
  assert.equal(reader.scrollTop, 0);
});

test('a superseded restoration does not replace the target entry’s saved position', () => {
  const {reader, update} = historyHarness();
  update(0);
  reader.scrollTop = 210;
  update(1);
  reader.scrollTop = 1200;
  update(0, {historyNavigation: true});
  update(1, {historyNavigation: true}, false);
  update(0, {historyNavigation: true});
  assert.equal(reader.scrollTop, 210);
  update(1, {historyNavigation: true});
  assert.equal(reader.scrollTop, 1200);
});

test('a preserving update retains an initial fragment whose scroll frame has not run', () => {
  const {reader, anchors, update} = historyHarness();
  update(1, {fragment: 'goal'}, false);
  update(1, {preserveScroll: true});
  assert.equal(reader.scrollTop, 300);
  assert.deepEqual(anchors, ['goal']);
});
