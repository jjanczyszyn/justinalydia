// node tests/viewer-request.test.mjs : checks infra/viewer-request.js without AWS.
import fs from 'node:fs'; import vm from 'node:vm'; import assert from 'node:assert/strict';
const ctx = {}; vm.createContext(ctx);
vm.runInContext(fs.readFileSync(new URL('../infra/viewer-request.js', import.meta.url), 'utf8'), ctx);
const run = (uri, ua = 'Mozilla/5.0 Safari', host = 'justinalydia.com') =>
  ctx.handler({ request: { uri, headers: { 'user-agent': { value: ua }, host: { value: host } } } });
assert.equal(run('/').uri, '/index.html');
assert.equal(run('/learning/catalan/').uri, '/learning/catalan/index.html');
assert.equal(run('/learning/catalan/lesson-3.html').uri, '/learning/catalan/lesson-3.html');
assert.equal(run('/zoom').statusCode, 301);
assert.equal(run('/zoom').headers.location.value, '/zoom/');
assert.equal(run('/', 'Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)').statusCode, 403);
assert.equal(run('/learning/', 'ClaudeBot/1.0').statusCode, 403);
assert.equal(run('/', 'CCBot/2.0').statusCode, 403);
assert.equal(run('/', 'Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko; compatible; bytespider)').statusCode, 403);
assert.equal(run('/robots.txt', 'GPTBot').uri, '/robots.txt');
assert.equal(run('/', 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)').uri, '/index.html');
assert.equal(run('/', 'Mozilla/5.0 (compatible; bingbot/2.0)').uri, '/index.html');
assert.equal(run('/', 'Mozilla/5.0 (Macintosh) Applebot/0.1').uri, '/index.html');
assert.equal(run('/', 'Mozilla/5.0 (iPhone)', 'www.justinalydia.com').headers.location.value, 'https://justinalydia.com/');
console.log('viewer-request: all checks pass');

// The shared fleet function blocks the same bots and passes everything else through.
const fleetSrc = fs.readFileSync(new URL('../fleet/ai-bot-block.js', import.meta.url), 'utf8');
const siteSrc = fs.readFileSync(new URL('../infra/viewer-request.js', import.meta.url), 'utf8');
const rx = s => s.match(/var BLOCKED = (\/.*?\/i);/)[1];
assert.equal(rx(fleetSrc), rx(siteSrc), 'fleet and site bot lists differ');
const f = {}; vm.createContext(f); vm.runInContext(fleetSrc, f);
const frun = (uri, ua) => f.handler({ request: { uri, headers: { 'user-agent': { value: ua } } } });
assert.equal(frun('/x', 'GPTBot').statusCode, 403);
assert.equal(frun('/robots.txt', 'GPTBot').uri, '/robots.txt');
assert.equal(frun('/x', 'Mozilla/5.0 (compatible; Googlebot/2.1)').uri, '/x');
assert.equal(frun('/x', 'Mozilla/5.0 Safari').uri, '/x');
console.log('fleet ai-bot-block: all checks pass');
