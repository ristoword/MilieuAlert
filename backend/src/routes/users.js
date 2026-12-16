const express = require('express');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const pool = require('../db/pool');
const { authenticateToken } = require('../middleware/auth');
const { computeEntitlement, serializeUser } = require('../services/entitlement');
const {
  PROFILE_COLUMNS,
  attachEntitlement,
  clientTrialHeader,
} = require('../services/trialStore');

const router = express.Router();
const { JWT_SECRET } = require('../config/secrets');

async function loadVehicles(userId) {
  const vehicles = await pool.query(
    'SELECT * FROM user_vehicles WHERE user_id = $1 ORDER BY is_default DESC',
    [userId]
  );
  return vehicles.rows;
}

async function upsertVehicle(userId, vehicle) {
  if (!vehicle || typeof vehicle !== 'object') return;
  const type = vehicle.type || vehicle.vehicle_type;
  const fuel = vehicle.fuelType || vehicle.fuel_type;
  const euro = vehicle.euroClass || vehicle.euro_class;
  if (!type || !fuel || !euro) return;

  const plate = vehicle.licensePlate || vehicle.license_plate || null;
  const country = vehicle.country || vehicle.vehicle_country || null;

  const existing = await pool.query(
    'SELECT id FROM user_vehicles WHERE user_id = $1 AND is_default = TRUE LIMIT 1',
    [userId]
  );

  if (existing.rows.length > 0) {
    await pool.query(
      `UPDATE user_vehicles SET
         vehicle_type = $1,
         fuel_type = $2,
         euro_class = $3,
         license_plate = $4,
         vehicle_country = $5
       WHERE id = $6`,
      [type, fuel, euro, plate, country, existing.rows[0].id]
    );
    return;
  }

  await pool.query(
    `INSERT INTO user_vehicles
       (user_id, vehicle_type, fuel_type, euro_class, license_plate, vehicle_country, is_default)
     VALUES ($1, $2, $3, $4, $5, $6, TRUE)`,
    [userId, type, fuel, euro, plate, country]
  );
}

function withEntitlement(user) {
  const entitlement = computeEntitlement(user);
  return { ...serializeUser(user, entitlement), entitlement, user: serializeUser(user, entitlement) };
}

async function getProfileHandler(req, res) {
  try {
    const result = await pool.query(
      `SELECT ${PROFILE_COLUMNS} FROM users WHERE id = $1`,
      [req.user.id]
    );

    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }

    const user = await attachEntitlement(result.rows[0], clientTrialHeader(req));
    const vehicles = await loadVehicles(req.user.id);
    res.json({ ...withEntitlement(user), vehicles });
  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
}

async function updateProfileHandler(req, res) {
  try {
    const userId = req.user.id;
    const {
      display_name,
      phone,
      preferred_language,
      country,
      marketing_consent,
      email,
      password,
      vehicle,
    } = req.body || {};

    const current = await pool.query('SELECT * FROM users WHERE id = $1', [userId]);
    if (current.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }

    // Changing email or password needs the current password (a stolen token alone
    // must not be enough to take over the account).
    const emailChanging =
      typeof email === 'string' &&
      email.trim() &&
      email.trim().toLowerCase() !== String(current.rows[0].email).toLowerCase();
    const passwordChanging = typeof password === 'string' && password.length > 0;
    if (emailChanging || passwordChanging) {
      const supplied = req.body && req.body.current_password;
      const okPwd =
        typeof supplied === 'string' &&
        supplied.length > 0 &&
        (await bcrypt.compare(supplied, current.rows[0].password_hash));
      if (!okPwd) {
        return res
          .status(403)
          .json({ error: 'Current password is required', code: 'current_password_required' });
      }
    }

    let nextEmail = current.rows[0].email;
    if (typeof email === 'string' && email.trim()) {
      const normalized = email.trim().toLowerCase();
      if (normalized !== String(current.rows[0].email).toLowerCase()) {
        const clash = await pool.query(
          'SELECT id FROM users WHERE LOWER(email) = $1 AND id <> $2',
          [normalized, userId]
        );
        if (clash.rows.length > 0) {
          return res.status(409).json({ error: 'Email already registered' });
        }
        nextEmail = normalized;
      }
    }

    let passwordHash = current.rows[0].password_hash;
    let passwordChanged = false;
    if (typeof password === 'string' && password.length > 0) {
      if (password.length < 8) {
        return res.status(400).json({ error: 'Password must be at least 8 characters' });
      }
      passwordHash = await bcrypt.hash(password, 12);
      passwordChanged = true;
    }

    const language = preferred_language
      ? String(preferred_language).toLowerCase()
      : null;

    const result = await pool.query(
      `UPDATE users SET
        display_name = COALESCE($1, display_name),
        phone = COALESCE($2, phone),
        preferred_language = COALESCE($3, preferred_language),
        country = COALESCE($4, country),
        marketing_consent = COALESCE($5, marketing_consent),
        email = $6,
        password_hash = $7,
        last_active_at = NOW()
       WHERE id = $8
       RETURNING ${PROFILE_COLUMNS}`,
      [
        display_name ?? null,
        phone ?? null,
        language,
        country ?? null,
        marketing_consent ?? null,
        nextEmail,
        passwordHash,
        userId,
      ]
    );

    if (vehicle) {
      await upsertVehicle(userId, vehicle);
    }

    const user = await attachEntitlement(result.rows[0], clientTrialHeader(req));
    const vehicles = await loadVehicles(userId);
    const token = jwt.sign({ id: user.id, email: user.email }, JWT_SECRET, { expiresIn: '30d' });
    const payload = withEntitlement(user);

    res.json({
      ...payload,
      vehicles,
      token,
      password_updated: passwordChanged,
    });
  } catch (err) {
    console.error('Update profile error:', err);
    res.status(500).json({ error: 'Failed to update profile' });
  }
}

/**
 * Permanently delete the signed-in account and its personal data.
 * Body: { password }. Vehicles, push tokens etc. cascade; AI chat text,
 * trip logs and hazard reports/comments (which only SET NULL) are removed explicitly.
 */
async function deleteAccountHandler(req, res) {
  const client = await pool.connect();
  try {
    const password = req.body && req.body.password;
    const found = await client.query('SELECT id, password_hash FROM users WHERE id = $1', [
      req.user.id,
    ]);
    if (found.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }
    const ok =
      typeof password === 'string' &&
      password.length > 0 &&
      (await bcrypt.compare(password, found.rows[0].password_hash));
    if (!ok) {
      return res.status(403).json({ error: 'Wrong password', code: 'wrong_password' });
    }
    await client.query('BEGIN');
    await client.query('DELETE FROM ai_conversations WHERE user_id = $1', [req.user.id]);
    await client.query('DELETE FROM trip_logs WHERE user_id = $1', [req.user.id]);
    await client.query('DELETE FROM hazard_comments WHERE user_id = $1', [req.user.id]);
    await client.query('DELETE FROM hazard_reports WHERE user_id = $1', [req.user.id]);
    await client.query('DELETE FROM users WHERE id = $1', [req.user.id]);
    await client.query('COMMIT');
    return res.json({ deleted: true });
  } catch (err) {
    try {
      await client.query('ROLLBACK');
    } catch (_) {}
    console.error('Delete account error:', err);
    return res.status(500).json({ error: 'Could not delete account' });
  } finally {
    client.release();
  }
}

router.delete('/me', authenticateToken, deleteAccountHandler);
router.get('/profile', authenticateToken, getProfileHandler);
router.put('/profile', authenticateToken, updateProfileHandler);
router.patch('/profile', authenticateToken, updateProfileHandler);
router.get('/me', authenticateToken, getProfileHandler);
router.put('/me', authenticateToken, updateProfileHandler);
router.patch('/me', authenticateToken, updateProfileHandler);

router.getProfileHandler = getProfileHandler;
router.updateProfileHandler = updateProfileHandler;

module.exports = router;
