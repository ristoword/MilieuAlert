require('dotenv').config();
const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const rateLimit = require('express-rate-limit');
const path = require('path');

const { runMigrations } = require('./db/migrate');
const { appConfig } = require('./services/appConfig');
const authRoutes = require('./routes/auth');
const userRoutes = require('./routes/users');
const aiRoutes = require('./routes/ai');
const tripRoutes = require('./routes/trips');
const zoneRoutes = require('./routes/zones');
const geoRoutes = require('./routes/geo');
const hazardRoutes = require('./routes/hazards');
const pushRoutes = require('./routes/push');
const billingRoutes = require('./routes/billing');
const adminRoutes = require('./routes/admin');
const seo = require('./seo');

const app = express();
// Railway/nginx: one reverse-proxy hop (required for express-rate-limit + X-Forwarded-For).
app.set('trust proxy', 1);
const PORT = process.env.PORT || 3000;

app.use(helmet({
  contentSecurityPolicy: false,
  crossOriginEmbedderPolicy: false,
}));
app.use(cors());
app.use(express.json({ limit: '10mb' }));

const limiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  // Navigation polls hazards and route conditions; 250 ran out while driving.
  max: 900,
  standardHeaders: true,
  legacyHeaders: false,
});
app.use('/api/', (req, res, next) => {
  if (req.path.startsWith('/geo/tiles/')) return next();
  return limiter(req, res, next);
});

// Crawlable locale landings, robots.txt and sitemap.xml (before static / SPA).
seo.mount(app);

// Serve Flutter web app static files
const webBuildPath = path.join(__dirname, '..', 'public');
app.use(express.static(webBuildPath, {
  setHeaders: (res, filePath) => {
    if (filePath.endsWith('manifest.json')) {
      res.setHeader('Content-Type', 'application/manifest+json');
      res.setHeader('Cache-Control', 'no-cache');
    }
    if (filePath.endsWith(`${path.sep}sw.js`) || filePath.endsWith('/sw.js')) {
      res.setHeader('Service-Worker-Allowed', '/');
      res.setHeader('Cache-Control', 'no-cache');
      res.setHeader('Content-Type', 'application/javascript');
    }
  },
}));

// Feature switches the app reads at start (see services/appConfig.js).
app.get('/api/config', (req, res) => {
  res.set('Cache-Control', 'no-store');
  res.json(appConfig());
});

app.get('/api/status', (req, res) => {
  res.json({
    name: 'MilieuAlert API',
    version: '1.0.0',
    status: 'running',
    endpoints: [
      'POST /api/auth/register',
      'POST /api/auth/login',
      'GET /api/auth/me',
      'PUT /api/auth/me',
      'PATCH /api/auth/me',
      'GET /api/users/me',
      'PATCH /api/users/me',
      'GET /api/users/profile',
      'PUT /api/users/profile',
      'PATCH /api/users/profile',
      'GET /api/billing/catalog',
      'POST /api/billing/play',
      'POST /api/billing/redeem',
      'GET /api/admin/users (x-billing-admin-key)',
      'POST /api/admin/users (x-billing-admin-key)',
      'POST /api/admin/users/:id/password (x-billing-admin-key)',
      'POST /api/ai/chat',
      'POST /api/ai/assist',
      'POST /api/ai/zone-check',
      'POST /api/trips/log',
      'GET /api/trips/history',
      'GET /api/zones/sync',
      'GET /api/zones/data',
      'GET /api/zones/coverage',
      'GET /api/config',
      'GET /api/geo/cameras',
      'POST /api/hazards/report',
      'GET /api/hazards/nearby',
      'POST /api/hazards/:id/vote',
      'GET /api/hazards/:id/comments',
      'POST /api/hazards/:id/comments',
      'GET /api/hazards/stream',
    ],
  });
});

app.get('/health', (req, res) => {
  res.json({ status: 'ok', timestamp: new Date().toISOString() });
});

// Stricter limit on credential endpoints (brute-force protection).
const authLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 30,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many attempts, try again later' },
});
app.use('/api/admin', authLimiter);
app.use('/api/billing/grant', authLimiter);
app.use('/api/auth/login', authLimiter);
app.use('/api/auth/register', authLimiter);
app.use('/api/auth', authRoutes);
app.use('/api/users', userRoutes);
app.use('/api/billing', billingRoutes);
app.use('/api/admin', adminRoutes);
app.use('/api/ai', aiRoutes);
app.use('/api/trips', tripRoutes);
app.use('/api/zones', zoneRoutes);
app.use('/api/geo', geoRoutes);
app.use('/api/hazards', hazardRoutes);
app.use('/api/push', pushRoutes);

// SPA fallback - Flutter app at / and client routes. Locale + privacy stay on Express.
app.get('*', (req, res, next) => {
  if (req.path.startsWith('/api/')) return next();
  if (req.path === '/privacy' || req.path.startsWith('/privacy/')) return next();
  if (req.path === '/terms' || req.path.startsWith('/terms/')) return next();
  if (['/en', '/nl', '/it', '/robots.txt', '/sitemap.xml'].includes(req.path)) return next();
  res.sendFile(path.join(webBuildPath, 'index.html'));
});

app.use((err, req, res, next) => {
  console.error('Unhandled error:', err);
  res.status(500).json({ error: 'Internal server error' });
});

app.listen(PORT, '0.0.0.0', async () => {
  console.log(`MilieuAlert API running on port ${PORT}`);
  await runMigrations();
});
