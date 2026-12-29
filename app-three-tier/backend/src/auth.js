import { createHash, randomBytes, scrypt, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';

const derive = promisify(scrypt);
const COST = { N: 2 ** 15, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };

export async function hashPassword(password) {
  const salt = randomBytes(16);
  const key = await derive(password, salt, 32, COST);
  return `${salt.toString('base64')}:${key.toString('base64')}`;
}

export async function verifyPassword(password, stored) {
  const [salt, key] = stored.split(':').map((part) => Buffer.from(part, 'base64'));
  return timingSafeEqual(key, await derive(password, salt, key.length, COST));
}

// Verified against when the user does not exist, so response time does not reveal valid usernames.
export const DUMMY_HASH = await hashPassword(randomBytes(16).toString('hex'));

export const newToken = () => randomBytes(32).toString('base64url');
// Only the hash is stored: a leaked sessions table cannot be replayed.
export const hashToken = (token) => createHash('sha256').update(token).digest('hex');

export function readCookie(header, name) {
  for (const part of (header ?? '').split(';')) {
    const [key, ...value] = part.trim().split('=');
    if (key === name) return value.join('=');
  }
  return undefined;
}
