const crypto = require('crypto');

const FALLBACK = 'fallback-secret-change-me';
let JWT_SECRET = process.env.JWT_SECRET || FALLBACK;

if (JWT_SECRET === FALLBACK && process.env.NODE_ENV === 'production') {
  // Never sign with the public default in production: use a random per-process
  // secret instead. The API stays up, nobody can forge tokens; users just have
  // to log in again after each restart until JWT_SECRET is set on Railway.
  JWT_SECRET = crypto.randomBytes(48).toString('hex');
  console.error(
    '[SECURITY] JWT_SECRET is not set: using a temporary random secret (logins reset on every restart). Set JWT_SECRET on Railway now.'
  );
}

/** Constant-time string comparison (avoids leaking secrets via timing). */
function safeEqual(a, b) {
  const x = Buffer.from(String(a ?? ''));
  const y = Buffer.from(String(b ?? ''));
  if (x.length !== y.length) return false;
  return crypto.timingSafeEqual(x, y);
}

module.exports = { JWT_SECRET, safeEqual };
