const test = require('node:test');
const assert = require('node:assert');
const { appConfig } = require('../appConfig');

test('mapbox is on when nothing is set', () => {
  assert.equal(appConfig({}).mapbox, true);
});

test('MAPBOX_ENABLED=false turns mapbox off', () => {
  for (const v of ['false', 'FALSE', '0', 'off', ' no ']) {
    assert.equal(appConfig({ MAPBOX_ENABLED: v }).mapbox, false, v);
  }
});

test('unknown values keep mapbox on', () => {
  assert.equal(appConfig({ MAPBOX_ENABLED: 'maybe' }).mapbox, true);
  assert.equal(appConfig({ MAPBOX_ENABLED: 'true' }).mapbox, true);
});
