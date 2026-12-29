import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { createApp } from '../src/app.js';
import { hashPassword, hashToken, readCookie, verifyPassword } from '../src/auth.js';

const sessions = new Map();
let user;
let dbUp = true;
const pool = {
  async query(sql, args = []) {
    if (!dbUp) throw new Error('secret connection detail');
    if (sql.startsWith('SELECT id')) return { rows: args[0] === user.username ? [user] : [] };
    if (sql.startsWith('INSERT INTO sessions')) return sessions.set(args[0], user.username), { rows: [] };
    if (sql.startsWith('SELECT u.username')) return { rows: sessions.has(args[0]) ? [{ username: sessions.get(args[0]) }] : [] };
    if (sql.startsWith('DELETE FROM sessions WHERE token_hash')) sessions.delete(args[0]);
    return { rows: [] };
  },
};

let server;
let base;
before(async () => {
  user = { id: 1, username: 'demo', password_hash: await hashPassword('right') };
  server = createApp(pool, { cookieSecure: true }).listen(0);
  await new Promise((resolve) => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const login = (body, ip = '10.0.0.1') => fetch(`${base}/api/login`, {
  method: 'POST',
  headers: { 'content-type': 'application/json', 'x-forwarded-for': ip },
  body: JSON.stringify(body),
});

test('password hashing', async () => {
  const hash = await hashPassword('s3cret');
  assert.ok(await verifyPassword('s3cret', hash));
  assert.ok(!(await verifyPassword('other', hash)));
  assert.notEqual(hash, await hashPassword('s3cret'));
});

test('login, me, logout', async () => {
  const res = await login({ username: 'demo', password: 'right' });
  assert.equal(res.status, 200);
  const cookie = res.headers.get('set-cookie');
  assert.match(cookie, /HttpOnly/);
  assert.match(cookie, /Secure/);
  assert.match(cookie, /SameSite=Strict/);
  const token = readCookie(cookie, 'session');
  assert.ok(sessions.has(hashToken(token)) && !sessions.has(token), 'only the hash is stored');

  const headers = { cookie: `session=${token}` };
  assert.deepEqual(await (await fetch(`${base}/api/me`, { headers })).json(), { username: 'demo' });
  assert.equal((await fetch(`${base}/api/logout`, { method: 'POST', headers })).status, 204);
  assert.equal((await fetch(`${base}/api/me`, { headers })).status, 401);
});

test('wrong password and unknown user look the same', async () => {
  const a = await login({ username: 'demo', password: 'wrong' }, '10.0.0.2');
  const b = await login({ username: 'nobody', password: 'wrong' }, '10.0.0.2');
  assert.equal(a.status, 401);
  assert.equal(b.status, 401);
  assert.deepEqual(await a.json(), await b.json());
});

test('rejects bad input', async () => {
  assert.equal((await login({ username: { $ne: 1 }, password: 'x' }, '10.0.0.3')).status, 400);
  assert.equal((await fetch(`${base}/api/login`, { method: 'POST', body: 'username=demo' })).status, 400);
});

test('limits login attempts per client', async () => {
  const codes = [];
  for (let i = 0; i < 11; i += 1) codes.push((await login({ username: '', password: '' }, '10.0.0.4')).status);
  assert.equal(codes.at(-1), 429);
  assert.equal((await login({ username: '', password: '' }, '10.0.0.5')).status, 400);
});

test('database outage: alive, not ready, no details leaked', async () => {
  dbUp = false;
  try {
    assert.equal((await fetch(`${base}/healthz`)).status, 200);
    assert.equal((await fetch(`${base}/readyz`)).status, 503);
    const res = await login({ username: 'demo', password: 'right' }, '10.0.0.6');
    assert.equal(res.status, 500);
    assert.ok(!(await res.text()).includes('secret connection detail'));
  } finally {
    dbUp = true;
  }
});
