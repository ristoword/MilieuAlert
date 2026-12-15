const express = require('express');
const rateLimit = require('express-rate-limit');
const pool = require('../db/pool');
const { AREA_TTL_MS, coarse, isPushConfigured } = require('../services/push');

const router = express.Router();

const limiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 60,
  standardHeaders: true,
  legacyHeaders: false,
});

function deviceFrom(req) {
  const raw = req.body?.device_id || req.headers['x-device-id'] || '';
  const id = String(raw).trim().slice(0, 64);
  return id.length >= 8 ? id : null;
}

/** Opt in, or refresh the last approximate area. */
router.post('/register', limiter, async (req, res) => {
  // Nothing is stored while notifications cannot be sent.
  if (!isPushConfigured()) {
    return res.status(503).json({ error: 'Push notifications not available' });
  }
  const deviceId = deviceFrom(req);
  const token = String(req.body?.token || '').trim();
  const lat = Number(req.body?.lat);
  const lon = Number(req.body?.lon);
  const lang = String(req.body?.lang || 'en').slice(0, 2);
  if (!deviceId || token.length < 20 || token.length > 4096) {
    return res.status(400).json({ error: 'Invalid device or token' });
  }
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    return res.status(400).json({ error: 'Invalid coordinates' });
  }
  try {
    await pool.query('DELETE FROM push_devices WHERE area_expires_at < NOW()');
    // A reinstalled app keeps no old copy of the same token.
    await pool.query('DELETE FROM push_devices WHERE token = $1 AND device_id <> $2', [
      token,
      deviceId,
    ]);
    await pool.query(
      `INSERT INTO push_devices (device_id, token, lang, lat, lon, area_expires_at, updated_at)
       VALUES ($1, $2, $3, $4, $5, $6, NOW())
       ON CONFLICT (device_id) DO UPDATE SET
         token = EXCLUDED.token,
         lang = EXCLUDED.lang,
         lat = EXCLUDED.lat,
         lon = EXCLUDED.lon,
         area_expires_at = EXCLUDED.area_expires_at,
         updated_at = NOW()`,
      [deviceId, token, lang, coarse(lat), coarse(lon), new Date(Date.now() + AREA_TTL_MS)]
    );
    res.json({ ok: true });
  } catch (err) {
    console.error('push register failed:', err.message);
    res.status(500).json({ error: 'Failed to register' });
  }
});

/** Opt out: the token and area are deleted at once. */
router.post('/unregister', limiter, async (req, res) => {
  const deviceId = deviceFrom(req);
  if (!deviceId) return res.status(400).json({ error: 'Device id required' });
  try {
    await pool.query('DELETE FROM push_devices WHERE device_id = $1', [deviceId]);
    res.json({ ok: true });
  } catch (err) {
    console.error('push unregister failed:', err.message);
    res.status(500).json({ error: 'Failed to unregister' });
  }
});

module.exports = router;
