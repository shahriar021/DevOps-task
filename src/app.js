const http = require('http');
const client = require('prom-client');

const { version } = require('../package.json');

function createApp({ env = 'development', logLevel = 'info', debugRoutes = false, write = (l) => process.stdout.write(l + '\n') } = {}) {
  const registry = new client.Registry();
  client.collectDefaultMetrics({ register: registry });
  const labelNames = ['method', 'route', 'status'];
  const requests = new client.Counter({ name: 'http_requests_total', help: 'Request count', labelNames, registers: [registry] });
  const errors = new client.Counter({ name: 'http_errors_total', help: '5xx error count', labelNames, registers: [registry] });
  const latency = new client.Histogram({ name: 'http_request_duration_seconds', help: 'Request latency', labelNames, registers: [registry] });

  const levels = { debug: 10, info: 20, warn: 30, error: 40 };
  const log = (level, msg, extra = {}) => {
    if (levels[level] >= (levels[logLevel] || 20)) {
      write(JSON.stringify({ time: new Date().toISOString(), level, msg, env, ...extra }));
    }
  };

  const send = (res, status, body) => {
    res.writeHead(status, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(body));
  };

  const routes = {
    '/': (res) => send(res, 200, { message: 'Hello from DevOps Task!', status: 'running', version }),
    '/health': (res) => send(res, 200, { status: 'ok' }),
    '/metrics': async (res) => {
      res.writeHead(200, { 'Content-Type': registry.contentType });
      res.end(await registry.metrics());
    },
  };
  if (debugRoutes) routes['/fail'] = (res) => send(res, 500, { error: 'test error' });

  const server = http.createServer(async (req, res) => {
    const start = process.hrtime.bigint();
    const path = req.url.split('?')[0];
    const known = req.method === 'GET' && Object.hasOwn(routes, path);
    // Unknown paths share one value so metric and log labels stay small.
    const route = known ? path : 'other';
    res.on('finish', () => {
      const seconds = Number(process.hrtime.bigint() - start) / 1e9;
      const labels = { method: known ? 'GET' : 'other', route, status: res.statusCode };
      requests.inc(labels);
      latency.observe(labels, seconds);
      if (res.statusCode >= 500) errors.inc(labels);
      log(res.statusCode >= 500 ? 'error' : 'info', 'request', { method: req.method, path, route, status: res.statusCode, duration_s: seconds });
    });
    try {
      if (known) await routes[path](res);
      else send(res, 404, { error: 'not found' });
    } catch (err) {
      log('error', 'unhandled', { error: err.message });
      if (!res.headersSent) send(res, 500, { error: 'internal error' });
    }
  });

  return { server, log };
}

module.exports = { createApp };
