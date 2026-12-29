const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const shell = fs.readFileSync('src/windows/src/shell.js', 'utf8');

function setup(dark = false) {
  const calls = [], handlers = {};
  const zoom = {
    value: '100%', defaultValue: '100%',
    addEventListener(type, handler) { handlers[type] = handler; },
    blur() { if (this.value !== this.defaultValue) handlers.change(); },
  };
  const media = {matches:dark, addEventListener(type, handler) { this[type] = handler; }};
  const window = {
    __mdvuBootstrap: {}, addEventListener() {},
    ipc: {postMessage: message => calls.push(message)},
    __mdvuRenderDiagrams: () => calls.push('render'),
  };
  vm.runInNewContext(shell, {
    document: {documentElement: {dataset: {}}, getElementById: id => id === 'mdvu-zoom-val' ? zoom : null, querySelector: () => null},
    window, matchMedia: () => media,
  });
  return {calls, window, media, zoom, key: key => handlers.keydown({key, preventDefault() {}})};
}

test('shell reports the initial theme once and subsequent changes separately', () => {
  for (const dark of [true, false]) {
    const {calls, media} = setup(dark);
    assert.deepEqual(calls, ['shell_ready:' + (dark ? 'dark' : 'light')]);
    media.matches = !dark;
    media.change();
    assert.equal(calls[1], 'system_theme:' + (dark ? 'light' : 'dark'));
  }
});

test('theme changes do not force the outgoing article to render all diagrams', () => {
  const {calls, window} = setup();
  calls.length = 0;
  window.__mdvuSetTheme('dark');
  assert.deepEqual(calls, []);
});

test('zoom commits once on Enter or blur and Escape restores the last confirmed value', () => {
  const {calls, window, zoom, key} = setup();
  calls.length = 0;
  zoom.value = '150%';
  key('Enter');
  assert.deepEqual(calls, ['set_zoom:150%']);
  window.__mdvuSetZoom(1.5, '150%');
  zoom.value = '175%';
  key('Escape');
  assert.equal(zoom.value, '150%');
  zoom.value = '200%';
  zoom.blur();
  assert.deepEqual(calls, ['set_zoom:150%', 'set_zoom:200%']);
});
