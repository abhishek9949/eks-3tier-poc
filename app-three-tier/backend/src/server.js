import { createApp } from './app.js';
import { appPool } from './db.js';

const pool = appPool();
const app = createApp(pool, {
  cookieSecure: process.env.COOKIE_SECURE === 'true',
  trustProxyHops: Number(process.env.TRUST_PROXY_HOPS ?? 1),
  version: process.env.APP_VERSION,
});
const server = app.listen(8080, () => console.log(JSON.stringify({ level: 'info', msg: 'listening', port: 8080 })));

// Spot nodes can disappear with two minutes' notice, so finish in-flight requests first.
process.on('SIGTERM', () => server.close(() => pool.end().then(() => process.exit(0))));
