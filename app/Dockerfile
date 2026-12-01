# syntax=docker/dockerfile:1
# Construction en deux étapes (multi-stage build) :
#   1. "deps" installe les dépendances de production ;
#   2. l'image finale ne copie que le nécessaire -> image plus petite et plus sûre.

# ---- Étape 1 : dépendances ----
FROM node:24-alpine AS deps
WORKDIR /app
# On copie d'abord les seuls fichiers de dépendances : tant qu'ils ne changent pas,
# Docker réutilise cette couche en cache et "npm ci" n'est pas relancé.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

# ---- Étape 2 : image d'exécution ----
FROM node:24-alpine
ENV NODE_ENV=production \
    PORT=8080
WORKDIR /app

COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
COPY public ./public

# Version injectée par la CI (docker build --build-arg APP_VERSION=...).
ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION}

# Ne jamais exécuter en root : l'image officielle fournit l'utilisateur "node" (uid 1000).
USER node
EXPOSE 8080
CMD ["node", "src/server.js"]
