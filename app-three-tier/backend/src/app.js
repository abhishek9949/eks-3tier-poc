import express from 'express';
import { rateLimit } from 'express-rate-limit';
import { DUMMY_HASH, hashToken, newToken, readCookie, verifyPassword } from './auth.js';

const SESSION_HOURS = 8;
const COOKIE = 'session';

export function createApp(pool, { cookieSecure, trustProxyHops = 1, version = 'dev' } = {}) {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', trustProxyHops);
  app.use(express.json({ limit: '10kb' }));
  app.use('/api', (_req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });

  const cookieOptions = { httpOnly: true, sameSite: 'strict', secure: cookieSecure, path: '/' };

  // Liveness never touches the database: a DB outage must not restart every pod.
  app.get('/healthz', (_req, res) => res.json({ status: 'ok', version }));
  app.get('/readyz', async (_req, res) => {
    try {
      await pool.query('SELECT 1');
      res.json({ status: 'ready' });
    } catch {
      res.status(503).json({ status: 'database unavailable' });
    }
  });

  const loginLimit = rateLimit({
    windowMs: 60_000,
    limit: 10, // per client IP, per pod
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: 'Too many attempts. Try again in a minute.' },
  });

  app.post('/api/login', loginLimit, async (req, res) => {
    const { username, password } = req.body ?? {};
    if (typeof username !== 'string' || typeof password !== 'string' || !username || !password || password.length > 256) {
      return res.status(400).json({ error: 'Username and password are required.' });
    }
    const { rows } = await pool.query('SELECT id, username, password_hash FROM users WHERE username = $1', [username]);
    const ok = await verifyPassword(password, rows[0]?.password_hash ?? DUMMY_HASH);
    if (!rows[0] || !ok) {
      console.log(JSON.stringify({ level: 'warn', msg: 'login failed', ip: req.ip }));
      return res.status(401).json({ error: 'Incorrect username or password.' });
    }
    const token = newToken();
    await pool.query('DELETE FROM sessions WHERE expires_at < now()');
    await pool.query(
      'INSERT INTO sessions (token_hash, user_id, expires_at) VALUES ($1, $2, now() + make_interval(hours => $3))',
      [hashToken(token), rows[0].id, SESSION_HOURS],
    );
    console.log(JSON.stringify({ level: 'info', msg: 'login ok', userId: rows[0].id }));
    res.cookie(COOKIE, token, { ...cookieOptions, maxAge: SESSION_HOURS * 3_600_000 });
    res.json({ username: rows[0].username });
  });

  app.get('/api/me', async (req, res) => {
    const token = readCookie(req.headers.cookie, COOKIE);
    if (!token) return res.status(401).json({ error: 'Not signed in.' });
    const { rows } = await pool.query(
      'SELECT u.username FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = $1 AND s.expires_at > now()',
      [hashToken(token)],
    );
    if (!rows[0]) return res.status(401).json({ error: 'Not signed in.' });
    res.json({ username: rows[0].username });
  });

  app.post('/api/logout', async (req, res) => {
    const token = readCookie(req.headers.cookie, COOKIE);
    if (token) await pool.query('DELETE FROM sessions WHERE token_hash = $1', [hashToken(token)]);
    res.clearCookie(COOKIE, cookieOptions);
    res.status(204).end();
  });

  // eslint-disable-next-line no-unused-vars -- Express identifies error handlers by their four arguments
  app.use((err, _req, res, _next) => {
    const status = err.status >= 400 && err.status < 500 ? err.status : 500;
    if (status === 500) console.error(JSON.stringify({ level: 'error', msg: err.message }));
    res.status(status).json({ error: status === 500 ? 'Something went wrong.' : 'Invalid request.' });
  });

  return app;
}
