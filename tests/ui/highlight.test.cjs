const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const reader = fs.readFileSync('assets/app.js', 'utf8');
const start = reader.indexOf('const esc=');
const end = reader.indexOf('const documentGeneration=', start);
assert.ok(start >= 0 && end > start);
const script = new vm.Script(reader.slice(start, end) + 'highlightOne(block)');

function highlight(textContent) {
  const block = {textContent, className: 'language-js'};
  // Bound runaway scans independently of the outer test runner.
  script.runInNewContext({block}, {timeout: 2000});
  return block.innerHTML;
}

test('unfinished strings and comments leave adjacent tokens and escaping intact', () => {
  const html = highlight('/* < 3 " const x = \'a\\\'b\'; // note');
  assert.equal(html, '/* &lt; <span class="tok-number">3</span> " <span class="tok-keyword">const</span> x = <span class="tok-string">\'a\\\'b\'</span>; <span class="tok-comment">// note</span>');
  assert.equal(highlight('/* closed */'), '<span class="tok-comment">/* closed */</span>');
});

for (const opener of ['/* ', '\\"', "\\'", '\\`']) {
  test('unfinished code avoids repeated suffix scans for ' + opener, () => {
    const source = opener.repeat(Math.floor(240000 / opener.length));
    assert.equal(highlight(source), source);
  });
}
