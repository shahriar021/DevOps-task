const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { createApp } = require('../src/app');

const { server } = createApp({ debugRoutes: true, write: () => {} });
let base;
before(() => new Promise((r) => server.listen(0, () => { base = `http://127.0.0.1:${server.address().port}`; r(); })));
after(() => server.close());

test('GET / returns message, status and version', async () => {
  const body = await (await fetch(`${base}/`)).json();
  assert.strictEqual(body.message, 'Hello from DevOps Task!');
  assert.strictEqual(body.status, 'running');
  assert.ok(body.version);
});
test('GET /health is ok', async () => {
  assert.strictEqual((await fetch(`${base}/health`)).status, 200);
});
test('unknown path is 404', async () => {
  assert.strictEqual((await fetch(`${base}/nope`)).status, 404);
});
test('metrics include requests, errors and latency', async () => {
  await fetch(`${base}/fail`);
  const text = await (await fetch(`${base}/metrics`)).text();
  for (const name of ['http_requests_total', 'http_errors_total', 'http_request_duration_seconds_bucket']) {
    assert.match(text, new RegExp(name));
  }
});
