// Construction de l'application Express.
// On sépare app.js (la logique) de server.js (le démarrage) pour pouvoir
// tester l'application sans ouvrir de port réseau.
const path = require('node:path');
const os = require('node:os');
const express = require('express');

function createApp(env = process.env) {
  const app = express();

  // Toute la configuration vient de variables d'environnement (principe "12-factor") :
  // la même image Docker tourne partout, seul l'environnement change.
  const config = {
    appName: 'hello-gke',
    version: env.APP_VERSION || 'dev',
    message: env.APP_MESSAGE || 'Bonjour depuis Kubernetes !',
    // Ces trois valeurs sont injectées par Kubernetes (Downward API, voir k8s/deployment.yaml).
    pod: env.POD_NAME || os.hostname(),
    node: env.NODE_NAME || 'local',
    namespace: env.POD_NAMESPACE || 'local',
  };

  const state = {
    startedAt: new Date(),
    requests: 0,
    ready: true,
  };

  app.disable('x-powered-by');
  app.use(express.json());

  // Compteur de requêtes propre à CE pod : utile pour observer la répartition de charge.
  app.use((req, res, next) => {
    if (req.path.startsWith('/api/')) state.requests += 1;
    next();
  });

  app.use(express.static(path.join(__dirname, '..', 'public')));

  // Sonde de vivacité (liveness) : "le processus répond-il ?"
  // Si elle échoue, Kubernetes redémarre le conteneur.
  app.get('/healthz', (req, res) => {
    res.json({ status: 'ok' });
  });

  // Sonde de disponibilité (readiness) : "puis-je recevoir du trafic ?"
  // Si elle échoue, le pod est retiré du Service, sans être redémarré.
  app.get('/readyz', (req, res) => {
    if (!state.ready) return res.status(503).json({ status: 'shutting-down' });
    res.json({ status: 'ready' });
  });

  app.get('/api/info', (req, res) => {
    res.json({
      app: config.appName,
      version: config.version,
      message: config.message,
      pod: config.pod,
      node: config.node,
      namespace: config.namespace,
      startedAt: state.startedAt.toISOString(),
      uptimeSeconds: Math.round((Date.now() - state.startedAt.getTime()) / 1000),
      requests: state.requests,
    });
  });

  app.get('/api/hello', (req, res) => {
    const raw = typeof req.query.name === 'string' ? req.query.name.trim() : '';
    const name = raw.slice(0, 50) || 'inconnu';
    res.json({ greeting: `Bonjour ${name} !`, pod: config.pod });
  });

  app.use('/api', (req, res) => {
    res.status(404).json({ error: 'Route inconnue' });
  });

  // Appelé à la réception de SIGTERM : on cesse d'accepter du nouveau trafic.
  app.locals.markNotReady = () => {
    state.ready = false;
  };
  app.locals.config = config;

  return app;
}

module.exports = { createApp };
