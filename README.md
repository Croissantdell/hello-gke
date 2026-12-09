# hello-gke : TP CI/CD GitHub Actions vers Google Kubernetes Engine ok
---
Une petite application web (Node.js + Express), testée, conteneurisée et déployée automatiquement sur
**GKE Autopilot** à chaque push sur `main`, grâce à **GitHub Actions**. L'authentification se fait
**sans clé**, par Workload Identity Federation.

```
git push ─► GitHub Actions ─► tests ─► docker build ─► Artifact Registry ─► kubectl apply ─► GKE ─► IP publique
```

## Supports SupportsSupports

| | |
|---|---|
| 📘 **[Cours](docs/COURS.md)** | les concepts : conteneurs, Kubernetes, GKE, GitHub Actions, OIDC, avec schémas et quiz |
| 🛠️ **[TP pas à pas](docs/TP.md)** | du poste local à la production, avec points de contrôle, exercices et solutions |
| 🪟 **[Commandes Windows](docs/DEPLOIEMENT-WINDOWS.md)** | toutes les commandes en PowerShell et en CMD, sans bash |

## Démarrage rapide

```bash
# 1. En local
cd app && npm ci && npm test && npm start          # http://localhost:8080

# 2. Sur GitHub (depuis la racine du projet)
git init -b main && git add . && git commit -m "init"
gh repo create hello-gke --public --source=. --push

# 3. Sur Google Cloud : cluster, registre, identité, secrets GitHub
PROJECT_ID=mon-projet GITHUB_REPO=mon-compte/hello-gke ./scripts/setup-gcp.sh

# 4. Déployer
gh workflow run "CD - Déploiement GKE" && gh run watch

# 5. Tout supprimer à la fin
PROJECT_ID=mon-projet ./scripts/cleanup-gcp.sh
```

Sous Windows, les étapes 3 et 5 en PowerShell :

```powershell
.\scripts\setup-gcp.ps1 -ProjectId mon-projet -GithubRepo mon-compte/hello-gke
.\scripts\cleanup-gcp.ps1 -ProjectId mon-projet -GithubRepo mon-compte/hello-gke
```

En CMD : `scripts\setup-gcp.cmd ...` et `scripts\cleanup-gcp.cmd ...`, avec les mêmes paramètres.
Détails dans [docs/DEPLOIEMENT-WINDOWS.md](docs/DEPLOIEMENT-WINDOWS.md).

## Contenu

```
app/                       application Node.js
  src/app.js               routes : /, /api/info, /api/hello, /healthz, /readyz
  src/server.js            démarrage et arrêt propre (SIGTERM)
  public/index.html        interface : version, pod, répartition de charge en direct
  test/app.test.js         tests (node:test + supertest)
  Dockerfile               multi-stage, utilisateur non root
k8s/                       manifests Kubernetes (Kustomize)
  deployment.yaml          rolling update sans coupure, sondes, sécurité, ressources
  service.yaml             LoadBalancer public
  hpa.yaml                 autoscaling (2 à 5 pods) et PodDisruptionBudget
  kustomization.yaml       namespace, labels, ConfigMap généré, image
.github/workflows/
  ci.yml                   PR et branches : tests, manifests, build, déploiement de test (kind)
  deploy.yml               main : CI, puis build, push et déploiement sur GKE (si activé)
scripts/
  setup-gcp.sh             crée toute l'infrastructure GCP et configure GitHub (bash)
  cleanup-gcp.sh           supprime tout (bash)
  setup-gcp.ps1 / .cmd     mêmes rôles pour Windows (PowerShell / CMD), avec mode -DryRun
  cleanup-gcp.ps1 / .cmd
docs/
  COURS.md, TP.md
  DEPLOIEMENT-WINDOWS.md   commandes PowerShell et CMD
```

## Secrets GitHub utilisés par le déploiement

Secrets de l'environnement **production** (Settings > Environments > production) :

| Secret | Exemple |
|---|---|
| `GCP_PROJECT_ID` | `mon-projet` |
| `GCP_REGION` | `europe-west1` |
| `GKE_CLUSTER` | `hello-gke-cluster` |
| `GAR_REPOSITORY` | `hello-gke` |
| `WIF_PROVIDER` | `projects/123456789/locations/global/workloadIdentityPools/github-pool/providers/github-provider` |
| `WIF_SERVICE_ACCOUNT` | `github-deployer@mon-projet.iam.gserviceaccount.com` |

Le déploiement sur GKE ne s'exécute que si la **variable** de dépôt `GKE_DEPLOY_ENABLED` vaut `true`
(les scripts `setup-gcp` la définissent). Sans elle, tout fonctionne sur GitHub sans compte cloud :
tests, validation, build, et **déploiement de test sur un cluster Kubernetes éphémère (kind)** créé
dans le runner GitHub Actions.

## ⚠️ Coûts

Le cluster GKE et le load balancer sont facturés tant qu'ils existent. Lancez
`scripts/cleanup-gcp.sh` à la fin du TP.
