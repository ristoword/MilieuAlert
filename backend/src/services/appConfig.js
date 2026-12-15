/**
 * Switches the app reads at start, so a feature can be turned off for all
 * users without a new release.
 *
 * MAPBOX_ENABLED=false on the server sends every app back to the old map.
 */
function flag(value, fallback) {
  if (value == null || String(value).trim() === '') return fallback;
  const v = String(value).trim().toLowerCase();
  if (['0', 'false', 'off', 'no'].includes(v)) return false;
  if (['1', 'true', 'on', 'yes'].includes(v)) return true;
  return fallback;
}

function appConfig(env = process.env) {
  return {
    mapbox: flag(env.MAPBOX_ENABLED, true),
  };
}

module.exports = { appConfig, flag };
