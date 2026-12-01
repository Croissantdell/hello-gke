// Point d'entrée : démarre le serveur HTTP et gère l'arrêt propre.
const { createApp } = require('./app');

const port = Number(process.env.PORT) || 8080;
const app = createApp();

const server = app.listen(port, () => {
  const { version, pod } = app.locals.config;
  console.log(`hello-gke ${version} à l'écoute sur le port ${port} (pod ${pod})`);
});

// Lors d'un déploiement, Kubernetes envoie SIGTERM aux anciens pods.
// On passe la readiness à "non prêt", on termine les requêtes en cours, puis on quitte.
// Résultat : une mise à jour sans aucune requête perdue (rolling update sans coupure).
function shutdown(signal) {
  console.log(`${signal} reçu : arrêt propre en cours...`);
  app.locals.markNotReady();
  server.close(() => {
    console.log('Serveur arrêté.');
    process.exit(0);
  });
  // Filet de sécurité : on force l'arrêt au bout de 10 s.
  setTimeout(() => process.exit(1), 10_000).unref();
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
