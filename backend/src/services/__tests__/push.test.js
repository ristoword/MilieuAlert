'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const push = require('../push');

const report = { id: 'r1', type: 'accident', lat: 52.16, lon: 4.49 };
const phone = (id, extra = {}) => ({
  device_id: id,
  token: `token-${id}`,
  lang: 'it',
  lat: 52.17,
  lon: 4.49,
  area_expires_at: new Date(Date.now() + 3600000),
  last_pushed_at: null,
  ...extra,
});

test('avvisa solo chi è vicino, con area valida e non ha segnalato', () => {
  const rows = [
    phone('vicino'),
    phone('autore'),
    phone('lontano', { lat: 52.4 }),
    phone('scaduto', { area_expires_at: new Date(Date.now() - 1000) }),
    phone('appena-avvisato', { last_pushed_at: new Date() }),
  ];
  assert.deepEqual(
    push.pickRecipients(rows, report, 'autore').map((r) => r.device_id),
    ['vicino']
  );
});

test('la posizione salvata è approssimata a circa un chilometro', () => {
  assert.equal(push.coarse(52.163849), 52.16);
});

test('senza chiave Firebase non fa nulla', async () => {
  delete process.env.FIREBASE_SERVICE_ACCOUNT;
  assert.equal(push.isPushConfigured(), false);
  const pool = { query: () => assert.fail('nessuna query') };
  assert.deepEqual(await push.notifyNearby(pool, report, 'x'), { sent: 0 });
});

test('invia la notifica e rimuove le app disinstallate', async () => {
  const { privateKey } = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
    publicKeyEncoding: { type: 'spki', format: 'pem' },
  });
  process.env.FIREBASE_SERVICE_ACCOUNT = JSON.stringify({
    project_id: 'demo',
    client_email: 'push@demo.test',
    private_key: privateKey,
  });
  const deleted = [];
  const pool = {
    query: async (sql, params) => {
      if (sql.startsWith('SELECT')) return { rows: [phone('uno'), phone('due')] };
      if (sql.startsWith('DELETE')) deleted.push(params[0]);
      return { rows: [{ device_id: params[0] }] };
    },
  };
  const messages = [];
  const fetchImpl = async (url, options) => {
    if (url.includes('oauth2')) {
      return { ok: true, json: async () => ({ access_token: 't', expires_in: 3600 }) };
    }
    const { message } = JSON.parse(options.body);
    messages.push(message);
    return message.token === 'token-uno'
      ? { ok: true }
      : { ok: false, status: 404, text: async () => 'UNREGISTERED' };
  };
  try {
    assert.deepEqual(await push.notifyNearby(pool, report, 'x', fetchImpl), { sent: 1 });
    assert.equal(messages[0].notification.title, 'Incidente segnalato vicino a te');
    assert.deepEqual(deleted, ['due']);
  } finally {
    delete process.env.FIREBASE_SERVICE_ACCOUNT;
  }
});
