// Signs in through the frontend the way a browser does. Exits non-zero on the first surprise.
import assert from 'node:assert/strict';
import { GetSecretValueCommand, SecretsManagerClient } from '@aws-sdk/client-secrets-manager';

const { BASE_URL, DEMO_USER_SECRET_ARN, DEMO_USER_PASSWORD } = process.env;

async function demoPassword() {
  if (!DEMO_USER_SECRET_ARN) return DEMO_USER_PASSWORD; // local only
  const { SecretString } = await new SecretsManagerClient({}).send(new GetSecretValueCommand({ SecretId: DEMO_USER_SECRET_ARN }));
  return JSON.parse(SecretString).password;
}

const call = (path, options = {}) => fetch(BASE_URL + path, { signal: AbortSignal.timeout(10_000), ...options });
const login = (password) => call('/api/login', {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ username: 'demo', password }),
});

const page = await call('/');
assert.equal(page.status, 200, 'login page');
assert.match(page.headers.get('content-security-policy') ?? '', /default-src 'none'/, 'security headers');
assert.equal((await call('/api/me')).status, 401, 'anonymous request is refused');
assert.equal((await login('not-the-password')).status, 401, 'wrong password is refused');

const res = await login(await demoPassword());
assert.equal(res.status, 200, 'sign in');
const headers = { cookie: res.headers.get('set-cookie').split(';')[0] };
assert.deepEqual(await (await call('/api/me', { headers })).json(), { username: 'demo' }, 'session works');
assert.equal((await call('/api/logout', { method: 'POST', headers })).status, 204, 'sign out');
assert.equal((await call('/api/me', { headers })).status, 401, 'session is gone after sign out');
console.log('smoke test passed');
