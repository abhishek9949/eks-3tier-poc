import { readFileSync } from 'node:fs';
import pg from 'pg';
import { Signer } from '@aws-sdk/rds-signer';

const { DB_HOST, DB_PORT = '5432', DB_NAME = 'app', DB_USER, DB_PASSWORD, DB_CA_FILE, AWS_REGION } = process.env;

const base = {
  host: DB_HOST,
  port: Number(DB_PORT),
  database: DB_NAME,
  connectionTimeoutMillis: 5000,
  // With a CA file the server certificate and hostname are both verified. Local compose has no TLS.
  ssl: DB_CA_FILE ? { ca: readFileSync(DB_CA_FILE, 'utf8') } : false,
};

// In AWS there is no database password: each new connection gets a 15-minute IAM token.
// DB_PASSWORD is only set by docker compose.
export function appPool() {
  const signer = new Signer({ hostname: DB_HOST, port: Number(DB_PORT), username: DB_USER, region: AWS_REGION ?? 'local' });
  const pool = new pg.Pool({
    ...base,
    user: DB_USER,
    password: DB_PASSWORD ?? (() => signer.getAuthToken()),
    max: 5,
  });
  pool.on('error', (err) => console.error(JSON.stringify({ level: 'error', msg: 'idle db client', error: err.message })));
  return pool;
}

export const adminClient = ({ username, password }) => new pg.Client({ ...base, user: username, password });
