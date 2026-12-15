'use strict';

/**
 * Push alerts for drivers whose app is closed. A phone that opted in leaves its
 * last approximate area (about 1 km), valid for a few hours; a new report close
 * to it sends one notification through Firebase Cloud Messaging (HTTP v1).
 * Does nothing until FIREBASE_SERVICE_ACCOUNT is set.
 */

const jwt = require('jsonwebtoken');
const { haversineMeters, bboxDelta } = require('./hazards');

const PUSH_RADIUS_METERS = 10000;
const AREA_TTL_MS = 12 * 3600 * 1000;
/** At most one notification per phone in this window. */
const PUSH_COOLDOWN_MS = 10 * 60 * 1000;
const MAX_RECIPIENTS = 500;

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

const TITLES = {
  it: {
    camera_fixed: 'Autovelox segnalato vicino a te',
    camera_mobile: 'Autovelox mobile segnalato vicino a te',
    accident: 'Incidente segnalato vicino a te',
    jam: 'Coda segnalata vicino a te',
    police: 'Polizia segnalata vicino a te',
    road_closed: 'Strada chiusa segnalata vicino a te',
    lez_extra: 'Zona ambientale segnalata vicino a te',
    body: 'Segnalazione di un conducente. Apri MilieuAlert per vederla.',
  },
  nl: {
    camera_fixed: 'Flitser gemeld bij jou in de buurt',
    camera_mobile: 'Mobiele flitser gemeld bij jou in de buurt',
    accident: 'Ongeval gemeld bij jou in de buurt',
    jam: 'File gemeld bij jou in de buurt',
    police: 'Politie gemeld bij jou in de buurt',
    road_closed: 'Afgesloten weg gemeld bij jou in de buurt',
    lez_extra: 'Milieuzone gemeld bij jou in de buurt',
    body: 'Melding van een bestuurder. Open MilieuAlert om die te zien.',
  },
  en: {
    camera_fixed: 'Speed camera reported near you',
    camera_mobile: 'Mobile speed camera reported near you',
    accident: 'Accident reported near you',
    jam: 'Traffic jam reported near you',
    police: 'Police reported near you',
    road_closed: 'Road closure reported near you',
    lez_extra: 'Low emission zone reported near you',
    body: 'Reported by a driver. Open MilieuAlert to see it.',
  },
};

function pushText(type, lang) {
  const set = TITLES[lang] || TITLES.en;
  return { title: set[type] || set.accident, body: set.body };
}

/** Two decimals are about a kilometre: enough to alert, not to follow someone. */
function coarse(value) {
  return Math.round(Number(value) * 100) / 100;
}

function parseServiceAccount(raw) {
  if (!raw) return null;
  try {
    const text = raw.trim().startsWith('{')
      ? raw
      : Buffer.from(raw, 'base64').toString('utf8');
    const account = JSON.parse(text);
    if (!account.project_id || !account.client_email || !account.private_key) {
      return null;
    }
    return account;
  } catch (_) {
    return null;
  }
}

function serviceAccount() {
  return parseServiceAccount(process.env.FIREBASE_SERVICE_ACCOUNT);
}

function isPushConfigured() {
  return serviceAccount() !== null;
}

/** Phones to alert for a report: in range, area still valid, not the author. */
function pickRecipients(rows, report, reporterDeviceId, now = Date.now()) {
  return rows
    .filter((r) => r.device_id !== reporterDeviceId)
    .filter((r) => new Date(r.area_expires_at).getTime() > now)
    .filter(
      (r) =>
        !r.last_pushed_at ||
        now - new Date(r.last_pushed_at).getTime() >= PUSH_COOLDOWN_MS
    )
    .filter(
      (r) =>
        haversineMeters(r.lat, r.lon, report.lat, report.lon) <=
        PUSH_RADIUS_METERS
    )
    .slice(0, MAX_RECIPIENTS);
}

let cachedToken = null;

async function accessToken(account, fetchImpl) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.email === account.client_email && cachedToken.exp > now + 60) {
    return cachedToken.value;
  }
  const tokenUri = account.token_uri || 'https://oauth2.googleapis.com/token';
  const assertion = jwt.sign(
    { iss: account.client_email, scope: SCOPE, aud: tokenUri, iat: now, exp: now + 3600 },
    account.private_key,
    { algorithm: 'RS256' }
  );
  const res = await fetchImpl(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) throw new Error(`push auth HTTP ${res.status}`);
  const data = await res.json();
  cachedToken = {
    email: account.client_email,
    value: data.access_token,
    exp: now + (data.expires_in || 3600),
  };
  return cachedToken.value;
}

/** Returns 'sent', 'gone' (the app was removed) or 'failed'. */
async function sendOne(account, recipient, report, fetchImpl) {
  const { title, body } = pushText(report.type, recipient.lang);
  const res = await fetchImpl(
    `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${await accessToken(account, fetchImpl)}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: {
          token: recipient.token,
          notification: { title, body },
          data: { reportId: String(report.id), type: report.type },
          // Old road alerts are useless: drop them if the phone is offline.
          android: { priority: 'HIGH', ttl: '900s' },
        },
      }),
      signal: AbortSignal.timeout(10000),
    }
  );
  if (res.ok) return 'sent';
  // Only "unregistered" removes a phone; other errors may be ours.
  const text = await res.text().catch(() => '');
  return res.status === 404 || text.includes('UNREGISTERED') ? 'gone' : 'failed';
}

async function notifyNearby(pool, report, reporterDeviceId, fetchImpl = fetch) {
  const account = serviceAccount();
  if (!account) return { sent: 0 };
  const delta = bboxDelta(PUSH_RADIUS_METERS);
  // A degree of longitude shrinks towards the poles.
  const lonDelta = delta / Math.max(0.2, Math.cos((report.lat * Math.PI) / 180));
  const found = await pool.query(
    `SELECT device_id, token, lang, lat, lon, area_expires_at, last_pushed_at
       FROM push_devices
      WHERE area_expires_at > NOW()
        AND lat BETWEEN $1 AND $2
        AND lon BETWEEN $3 AND $4
      ORDER BY last_pushed_at ASC NULLS FIRST
      LIMIT 2000`,
    [report.lat - delta, report.lat + delta, report.lon - lonDelta, report.lon + lonDelta]
  );
  let sent = 0;
  for (const recipient of pickRecipients(found.rows, report, reporterDeviceId)) {
    // Claim the slot first, so two reports at once cannot both notify.
    const claim = await pool.query(
      `UPDATE push_devices SET last_pushed_at = NOW()
        WHERE device_id = $1
          AND (last_pushed_at IS NULL OR last_pushed_at <= $2)
        RETURNING device_id`,
      [recipient.device_id, new Date(Date.now() - PUSH_COOLDOWN_MS)]
    );
    if (!claim.rows.length) continue;
    try {
      const result = await sendOne(account, recipient, report, fetchImpl);
      if (result === 'sent') sent++;
      if (result === 'gone') {
        await pool.query('DELETE FROM push_devices WHERE device_id = $1', [
          recipient.device_id,
        ]);
      }
    } catch (err) {
      console.error('push send failed:', err.message);
    }
  }
  return { sent };
}

module.exports = {
  PUSH_RADIUS_METERS,
  AREA_TTL_MS,
  PUSH_COOLDOWN_MS,
  pushText,
  coarse,
  parseServiceAccount,
  isPushConfigured,
  pickRecipients,
  notifyNearby,
};
