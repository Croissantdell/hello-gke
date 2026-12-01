// Tests automatisés, exécutés par la CI à chaque push et chaque pull request.
// Lancement : npm test   (runner de test intégré à Node.js)
const { test } = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');

const app = createApp({
  APP_VERSION: 'test-1234',
  APP_MESSAGE: 'Message de test',
  POD_NAME: 'pod-test',
});

test('GET /healthz répond 200', async () => {
  const res = await request(app).get('/healthz');
  assert.equal(res.status, 200);
  assert.equal(res.body.status, 'ok');
});

test('GET /readyz répond 200 tant que le pod est prêt', async () => {
  const res = await request(app).get('/readyz');
  assert.equal(res.status, 200);
});

test('GET /readyz répond 503 après le signal d\'arrêt', async () => {
  const local = createApp({});
  local.locals.markNotReady();
  const res = await request(local).get('/readyz');
  assert.equal(res.status, 503);
});

test('GET /api/info renvoie la configuration injectée', async () => {
  const res = await request(app).get('/api/info');
  assert.equal(res.status, 200);
  assert.equal(res.body.version, 'test-1234');
  assert.equal(res.body.message, 'Message de test');
  assert.equal(res.body.pod, 'pod-test');
  assert.ok(res.body.requests >= 1);
});

test('GET /api/hello salue la personne', async () => {
  const res = await request(app).get('/api/hello').query({ name: 'Ada' });
  assert.equal(res.status, 200);
  assert.equal(res.body.greeting, 'Bonjour Ada !');
});

test('GET /api/hello sans nom utilise une valeur par défaut', async () => {
  const res = await request(app).get('/api/hello');
  assert.equal(res.body.greeting, 'Bonjour inconnu !');
});

test('GET / sert la page HTML', async () => {
  const res = await request(app).get('/');
  assert.equal(res.status, 200);
  assert.match(res.headers['content-type'], /text\/html/);
});

test('une route API inconnue renvoie 404', async () => {
  const res = await request(app).get('/api/nexiste-pas');
  assert.equal(res.status, 404);
});
