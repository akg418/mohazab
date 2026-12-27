import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Mohazab, censor, check, languages } from '../src/index.js';
import { mohazab } from '../src/express.js';
import { score } from '../src/score.js';

const spec = (name) => JSON.parse(readFileSync(new URL(`../../../spec/${name}.json`, import.meta.url)));
const cases = spec('conformance');
const row = (m) => [m.word, m.match, m.language, m.severity, m.category, m.directed];

test('conformance', () => {
  const f = new Mohazab();
  for (const [text, expected] of cases) {
    assert.deepEqual(f.find(text).map(row), expected, text);
  }
});

test('option cases', () => {
  for (const [options, text, expected, masked] of spec('options')) {
    const f = new Mohazab(options);
    assert.deepEqual([f.find(text).map(row), f.censor(text)], [expected, masked], `${JSON.stringify(options)} ${text}`);
  }
  assert.throws(() => new Mohazab({ categories: ['xx'] }), RangeError);
});

test('score', () => {
  for (const [text, expected] of spec('scores')) assert.ok(Math.abs(score(text) - expected) < 1e-3, text);
});

test('words added after use are found', () => {
  const f = new Mohazab();
  assert.equal(f.check('foobar'), false);
  f.add('foobar');
  assert.equal(f.check('foobar'), true);
});

test('options', () => {
  assert.equal(new Mohazab({ languages: ['ar'] }).check('fuck'), false);
  assert.equal(new Mohazab({ languages: ['tr'] }).check('bok'), true);
  assert.equal(check('bok'), false);
  assert.equal(new Mohazab({ minSeverity: 3 }).check('damn'), false);
  assert.equal(new Mohazab({ words: ['foobar'] }).check('f00bar'), true);
  assert.equal(new Mohazab({ allow: ['damn'] }).check('damn'), false);
  assert.throws(() => new Mohazab({ languages: ['xx'] }), RangeError);
  assert.equal(languages.length, 50);
});

test('censor', () => {
  assert.equal(censor('what the fuck'), 'what the ****');
  assert.equal(censor('what the fuck', '[x]'), 'what the [x]');
  assert.equal(censor('what the fuck', (m) => m.language), 'what the en');
  assert.equal(censor(null), '');
});

test('hostile input stays fast', () => {
  const f = new Mohazab();
  const start = performance.now();
  for (const s of ['a', 'f*', 'fu', 'f ', 'k0s ', '*', 's$5', 'ك', 'f.', 'a@4', 'i1!|', 'a*', '***a']) f.find(s.repeat(4000));
  assert.ok(performance.now() - start < 10000);
});

test('time grows linearly', () => {
  const f = new Mohazab({ quran: true });
  const time = (s) => Math.min(...[1, 2, 3].map(() => { const t = performance.now(); f.find(s); return performance.now() - t; }));
  for (const s of ['b ', 'و ', '草', 'a', 'k0s ', '***a', 'class ', 'damn', 'damn class ', 'idiot', 'idiot ']) {
    f.find(s.repeat(1000));
    let ratio; // 8 when linear, 64 when quadratic; a busy machine gets more tries
    for (let i = 0; i < 5 && !(ratio < 24); i++) ratio = time(s.repeat(16000)) / time(s.repeat(2000));
    assert.ok(ratio < 24, `${s}: ${ratio}`);
  }
});

test('express middleware', () => {
  const run = (options, body) => {
    const req = { body }, res = { setHeader() {}, end(b) { this.body = b; } };
    let nexted = false;
    mohazab(options)(req, res, () => { nexted = true; });
    return { req, res, nexted };
  };
  assert.equal(run({}, { a: 'hi' }).nexted, true);
  assert.equal(run({}, { a: { b: ['fuck'] } }).res.statusCode, 422);
  assert.equal(run({ mode: 'censor' }, { a: 'fuck' }).req.body.a, '****');
  assert.equal(run({ fields: ['title'] }, { a: 'fuck' }).nexted, true);
  const secrets = { user: { password: 'shit 1', newPassword: 'shit' }, accessToken: 'shit', api_key: ['shit'] };
  assert.deepEqual(run({ mode: 'censor' }, structuredClone(secrets)).req.body, secrets);
  assert.equal(run({}, structuredClone(secrets)).nexted, true);
  assert.equal(run({ mode: 'censor' }, { passage: 'shit' }).req.body.passage, '****');
  assert.deepEqual(run({}, { signature: 'you shit', secretary: 'shit' }).res.statusCode, 422);
  assert.equal(run({}, { secretary: 'shit' }).res.statusCode, 422);
  assert.equal(run({}, { signature: 'sha256=shit0123456789abcdef' }).nexted, true);
  assert.equal(run({}, { a: 'a*'.repeat(6000), b: ['a*'.repeat(6000)] }).res.statusCode, 413);
  assert.equal(run({ mode: 'censor', maxLength: 5 }, { a: 'hello!' }).res.statusCode, 413);
  assert.equal(run({ fields: ['title'] }, { title: 'hi', a: 'x'.repeat(30000) }).nexted, true);
});
