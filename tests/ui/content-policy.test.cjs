const test = require('node:test');
const assert = require('node:assert/strict');
const {matchesErrors, checkMedia} = require('./content-policy.js');

test('expected errors match exactly once including CRLF and wildcard messages', () => {
  const a = {source:'A\r\n', message:'specific'}, b = {source:'B'};
  assert.equal(matchesErrors([a,a], [a,b]), false);
  assert.equal(matchesErrors([b,a], [a,b]), true);
  assert.equal(matchesErrors([a,{source:'A'}], [{source:' A '},a]), true);
  assert.equal(matchesErrors([a], []), false);
});

test('missing local images and KaTeX failures must match the fixture', () => {
  const article = {querySelectorAll: selector => selector === 'img' ? [{getAttribute:()=> 'lost.svg'}] : [{}]};
  assert.equal(checkMedia(article, {}).passed, false);
  assert.equal(checkMedia(article, {mathErrors:1, missingImages:['lost.svg']}).passed, true);
});
