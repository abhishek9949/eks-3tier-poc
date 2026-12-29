// Runs before every rollout (Argo CD sync hook) as the only workload that can read the master password.
import { randomBytes } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { GetSecretValueCommand, PutSecretValueCommand, SecretsManagerClient } from '@aws-sdk/client-secrets-manager';
import { hashPassword } from './auth.js';
import { adminClient } from './db.js';

const { DB_MASTER_SECRET_ARN, DB_MASTER_USER, DB_MASTER_PASSWORD, DEMO_USER_SECRET_ARN, DEMO_USER_PASSWORD, DB_PASSWORD } = process.env;
const dir = new URL('../migrations/', import.meta.url);
const secrets = () => new SecretsManagerClient({});

async function masterCredentials() {
  if (!DB_MASTER_SECRET_ARN) return { username: DB_MASTER_USER, password: DB_MASTER_PASSWORD }; // local only
  const { SecretString } = await secrets().send(new GetSecretValueCommand({ SecretId: DB_MASTER_SECRET_ARN }));
  return JSON.parse(SecretString);
}

// Generated on first run, then read back, so no human or Terraform state ever holds it.
async function demoPassword() {
  if (!DEMO_USER_SECRET_ARN) return DEMO_USER_PASSWORD; // local only
  try {
    const { SecretString } = await secrets().send(new GetSecretValueCommand({ SecretId: DEMO_USER_SECRET_ARN }));
    return JSON.parse(SecretString).password;
  } catch (err) {
    if (err.name !== 'ResourceNotFoundException') throw err; // the secret exists but has no value yet
    const password = randomBytes(18).toString('base64url');
    await secrets().send(new PutSecretValueCommand({
      SecretId: DEMO_USER_SECRET_ARN,
      SecretString: JSON.stringify({ username: 'demo', password }),
    }));
    return password;
  }
}

const db = adminClient(await masterCredentials());
await db.connect();
try {
  await db.query('SELECT pg_advisory_lock(424242)'); // two rollouts cannot migrate at once
  await db.query('CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())');
  const { rows } = await db.query('SELECT name FROM schema_migrations');
  const done = new Set(rows.map((r) => r.name));

  for (const name of readdirSync(dir).filter((f) => f.endsWith('.sql')).sort()) {
    if (done.has(name)) continue;
    await db.query('BEGIN');
    try {
      await db.query(readFileSync(new URL(name, dir), 'utf8'));
      await db.query('INSERT INTO schema_migrations (name) VALUES ($1)', [name]);
      await db.query('COMMIT');
    } catch (err) {
      await db.query('ROLLBACK');
      throw new Error(`${name}: ${err.message}`);
    }
    console.log(`applied ${name}`);
  }

  // RDS has the rds_iam role, which switches app_user to token logins. Plain Postgres does not.
  const iam = await db.query("SELECT 1 FROM pg_roles WHERE rolname = 'rds_iam'");
  if (iam.rowCount) await db.query('GRANT rds_iam TO app_user');
  else await db.query(`ALTER ROLE app_user PASSWORD ${db.escapeLiteral(DB_PASSWORD)}`);

  await db.query(
    `INSERT INTO users (username, password_hash) VALUES ('demo', $1)
     ON CONFLICT (username) DO UPDATE SET password_hash = EXCLUDED.password_hash`,
    [await hashPassword(await demoPassword())],
  );
  console.log('migrations complete');
} finally {
  await db.end();
}
