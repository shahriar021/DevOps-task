const { createApp } = require('./app');

const port = Number(process.env.PORT || 8080);
const { server, log } = createApp({
  env: process.env.APP_ENV,
  logLevel: process.env.LOG_LEVEL,
  debugRoutes: process.env.DEBUG_ROUTES === 'true',
});

server.listen(port, () => log('info', 'started', { port }));

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    log('info', 'shutting down', { signal });
    server.close(() => process.exit(0));
    server.closeIdleConnections();
    setTimeout(() => process.exit(1), 10000).unref();
  });
}
