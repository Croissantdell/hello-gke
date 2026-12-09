# Cours : du `git push` à la production sur Kubernetes

> **Objectif** : comprendre chaque maillon d'une chaîne CI/CD moderne : le code, le conteneur, le
> registre d'images, Kubernetes, GKE et GitHub Actions, ainsi que la manière dont ils s'enchaînent
> de façon sûre.
>
> **Prérequis** : savoir utiliser un terminal et Git (commit, push, branche).
> **Durée** : environ 2 h de lecture et de discussion, avant le [TP](TP.md) (3 à 4 h).

---

## Sommaire

1. [Vue d'ensemble](#1-vue-densemble)
2. [L'application : penser « cloud native »](#2-lapplication--penser--cloud-native-)
3. [Les conteneurs et Docker](#3-les-conteneurs-et-docker)
4. [Le registre d'images : Artifact Registry](#4-le-registre-dimages--artifact-registry)
5. [Kubernetes : les objets essentiels](#5-kubernetes--les-objets-essentiels)
6. [Kustomize : personnaliser sans dupliquer](#6-kustomize--personnaliser-sans-dupliquer)
7. [GKE : Kubernetes géré par Google](#7-gke--kubernetes-géré-par-google)
8. [CI/CD et GitHub Actions](#8-cicd-et-github-actions)
9. [Sécurité : Workload Identity Federation](#9-sécurité--workload-identity-federation)
10. [Lecture commentée des workflows du projet](#10-lecture-commentée-des-workflows-du-projet)
11. [Coûts et bonnes pratiques](#11-coûts-et-bonnes-pratiques)
12. [Quiz d'auto-évaluation](#12-quiz-dauto-évaluation)
13. [Glossaire](#13-glossaire)

---

## 1. Vue d'ensemble

Le but d'une chaîne **CI/CD** est que chaque modification du code passe automatiquement, et de
façon reproductible, du poste du développeur jusqu'à la production, en étant vérifiée à chaque étape.

```mermaid
flowchart LR
    dev["Développeur<br/>git push"] --> gh["GitHub<br/>dépôt"]
    gh -->|déclenche| ci["GitHub Actions<br/>CI : tests, lint,<br/>build de l'image"]
    ci -->|si main et tests OK| cd["GitHub Actions<br/>CD"]
    cd -->|docker push| ar[("Artifact Registry<br/>images Docker")]
    cd -->|kubectl apply| gke["Cluster GKE"]
    ar -->|pull de l'image| gke
    gke --> lb["Load Balancer<br/>IP publique"]
    user["Utilisateur"] --> lb
```

| Étape | Outil du TP | Question à laquelle elle répond |
|---|---|---|
| Versionner | Git, GitHub | Qui a changé quoi, quand ? |
| Intégrer (CI) | GitHub Actions | Le code compile-t-il ? Les tests passent-ils ? |
| Empaqueter | Docker | Comment livrer l'application et tout ce dont elle dépend ? |
| Stocker | Artifact Registry | Où ranger les versions livrables ? |
| Déployer (CD) | GitHub Actions + kubectl | Comment mettre la nouvelle version en ligne, sans coupure ? |
| Exécuter | GKE (Kubernetes) | Comment la garder en vie, la répartir, la faire grandir ? |

**Intégration continue (CI)** : chaque push est automatiquement construit et testé. On détecte les
erreurs quelques minutes après les avoir introduites, pas des semaines plus tard.

**Livraison continue / déploiement continu (CD)** : chaque version validée est prête à partir en
production (*livraison*) ou y part automatiquement (*déploiement*). Dans ce TP, tout push sur `main`
est déployé automatiquement.

---

## 2. L'application : penser « cloud native »

L'application `hello-gke` (Node.js + Express) est volontairement minuscule. Elle respecte pourtant
les règles qui permettent à n'importe quel programme de bien vivre dans Kubernetes.

### 2.1 Configuration par variables d'environnement

C'est le principe de la méthode **12-factor** : *une seule image, plusieurs environnements*. Rien
n'est codé en dur :

| Variable | Rôle | Fournie par |
|---|---|---|
| `PORT` | port d'écoute | Dockerfile |
| `APP_VERSION` | version affichée (SHA du commit) | la CI, au moment du build |
| `APP_MESSAGE` | message d'accueil | un ConfigMap Kubernetes |
| `POD_NAME`, `NODE_NAME`, `POD_NAMESPACE` | identité du pod | Kubernetes (Downward API) |

### 2.2 Des sondes de santé

| Route | Type de sonde | Si elle échoue... |
|---|---|---|
| `/healthz` | **liveness** : « suis-je vivant ? » | Kubernetes **redémarre** le conteneur |
| `/readyz` | **readiness** : « puis-je recevoir du trafic ? » | le pod est **retiré du Service**, sans redémarrage |

La distinction est importante : une application qui démarre, ou qui est temporairement surchargée,
n'est pas morte. Il ne faut pas la tuer, seulement ne plus lui envoyer de trafic.

### 2.3 Un arrêt propre

Lors d'un déploiement, Kubernetes envoie le signal `SIGTERM` aux anciens pods. `server.js`
l'intercepte : il passe `/readyz` en 503, termine les requêtes en cours, puis s'arrête. Combiné au
`preStop` du Deployment, cela donne des mises à jour **sans aucune requête perdue**.

### 2.4 Testable

`app.js` construit l'application, `server.js` la démarre. Les tests (`test/app.test.js`) utilisent
`supertest` pour appeler les routes en mémoire, sans ouvrir de port. Ce sont ces tests que la CI
exécute à chaque push.

---

## 3. Les conteneurs et Docker

### 3.1 Pourquoi un conteneur ?

« Ça marche sur ma machine » : un conteneur embarque l'application **et** son environnement
(Node.js, bibliothèques, fichiers). Il s'exécute de la même manière sur le poste du développeur,
dans la CI et sur le cluster.

| | Machine virtuelle | Conteneur |
|---|---|---|
| Isole | un système d'exploitation complet | un processus (le noyau est partagé) |
| Taille | quelques Go | quelques dizaines de Mo |
| Démarrage | des minutes | moins d'une seconde |

**Image** : modèle en lecture seule, construit à partir d'un `Dockerfile`, composé de **couches**.
**Conteneur** : une instance en cours d'exécution d'une image.

### 3.2 Le Dockerfile du projet, ligne à ligne

```dockerfile
FROM node:24-alpine AS deps          # image de base légère (Alpine Linux)
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev                 # dépendances de production uniquement

FROM node:24-alpine                   # 2e étape : image finale, repartie de zéro
COPY --from=deps /app/node_modules ./node_modules
COPY src ./src
COPY public ./public
ARG APP_VERSION=dev                   # valeur passée au build par la CI
ENV APP_VERSION=${APP_VERSION}
USER node                             # jamais root
CMD ["node", "src/server.js"]
```

Trois bonnes pratiques à retenir :

1. **L'ordre des instructions compte pour le cache.** On copie `package.json` avant le code : tant que
   les dépendances ne changent pas, `npm ci` n'est pas relancé et le build prend quelques secondes.
2. **Multi-stage build** : l'image finale ne contient ni les outils de build ni les tests.
3. **Utilisateur non root** : si l'application est compromise, l'attaquant n'est pas root dans le
   conteneur.

### 3.3 Le tag d'une image

`europe-west1-docker.pkg.dev/mon-projet/hello-gke/hello-gke:a1b2c3d`
= `<registre>/<projet>/<dépôt>/<image>:<tag>`

Dans la CI, on tague chaque image avec le **SHA du commit**. Une image correspond donc exactement à un
état du code, et revenir en arrière revient à redéployer un tag précédent. Le tag `latest` est
pratique pour un humain, mais ne doit jamais servir à déployer : il change de sens à chaque build.

---

## 4. Le registre d'images : Artifact Registry

Un **registre** stocke et distribue des images. Le cluster y télécharge (*pull*) les images que la CI
y a publiées (*push*).

- **Artifact Registry** est le registre de Google Cloud (il remplace l'ancien Container Registry).
- Un dépôt est **régional** : on le place dans la même région que le cluster, pour des pulls rapides
  et sans frais de transfert.
- Les droits sont gérés par IAM : la CI a besoin de `roles/artifactregistry.writer`. Les nœuds GKE du
  même projet ont déjà le droit de lecture.

---

## 5. Kubernetes : les objets essentiels

Kubernetes est un **orchestrateur** : on lui décrit l'**état voulu** (« 2 copies de cette image,
accessibles sur le port 80 ») et il travaille en permanence pour que l'état réel y corresponde. C'est
la **boucle de réconciliation**.

```mermaid
flowchart TB
    svc["Service hello-gke<br/>type LoadBalancer :80"] -->|sélecteur app=hello-gke| p1 & p2
    subgraph dep["Deployment hello-gke"]
      subgraph rs["ReplicaSet (une par version)"]
        p1["Pod<br/>conteneur app :8080"]
        p2["Pod<br/>conteneur app :8080"]
      end
    end
    cm["ConfigMap hello-config"] -.->|APP_MESSAGE| p1 & p2
    hpa["HorizontalPodAutoscaler<br/>2 à 5 pods"] -.->|ajuste le nombre| dep
```

| Objet | Rôle | Fichier |
|---|---|---|
| **Namespace** | espace isolé dans le cluster | `k8s/namespace.yaml` |
| **Pod** | la plus petite unité : un ou plusieurs conteneurs qui partagent le réseau | (créé par le Deployment) |
| **ReplicaSet** | maintient N pods identiques | (créé par le Deployment) |
| **Deployment** | gère les ReplicaSets : mises à jour progressives, retours arrière | `k8s/deployment.yaml` |
| **Service** | adresse stable et répartition de charge vers des pods choisis par label | `k8s/service.yaml` |
| **ConfigMap** | configuration non sensible, injectée en variables ou en fichiers | généré par Kustomize |
| **Secret** | comme un ConfigMap, pour les données sensibles | (non utilisé ici) |
| **HorizontalPodAutoscaler** | adapte le nombre de pods à la charge | `k8s/hpa.yaml` |
| **PodDisruptionBudget** | garantit un minimum de pods pendant les maintenances | `k8s/hpa.yaml` |

### 5.1 Labels et sélecteurs

Les objets se relient **par labels**, pas par nom. Le Service sélectionne `app: hello-gke` : tout pod
qui porte ce label reçoit du trafic dès qu'il est *ready*. C'est ce mécanisme simple qui permet le
rolling update.

### 5.2 Le rolling update

Quand l'image change, le Deployment crée un nouveau ReplicaSet et bascule progressivement :

```mermaid
sequenceDiagram
    participant D as Deployment
    participant N as Nouveau pod (v2)
    participant A as Ancien pod (v1)
    participant S as Service
    D->>N: crée 1 pod v2 (maxSurge: 1)
    N-->>D: readinessProbe OK
    S->>N: commence à envoyer du trafic
    D->>A: SIGTERM (maxUnavailable: 0, donc seulement maintenant)
    A-->>S: /readyz renvoie 503, retiré du Service
    A->>A: termine ses requêtes puis s'arrête
    Note over D: on recommence jusqu'à ce que tous les pods soient en v2
```

Les anciens ReplicaSets sont conservés (`revisionHistoryLimit: 5`), ce qui permet un retour arrière
immédiat : `kubectl rollout undo deployment/hello-gke`.

### 5.3 Requests et limits

- **requests** : ce que le pod réserve. Le scheduler s'en sert pour le placer, et GKE Autopilot pour
  facturer.
- **limits** : le plafond. Au-delà de la limite mémoire, le conteneur est tué (`OOMKilled`).

### 5.4 Le contexte de sécurité

Le Deployment impose : utilisateur non root, système de fichiers en lecture seule, aucune capacité
Linux, pas d'élévation de privilèges, profil seccomp par défaut. C'est le niveau **« restricted »**
des *Pod Security Standards*.

### 5.5 Commandes indispensables

```bash
kubectl get pods -n hello-gke -o wide          # lister
kubectl describe pod <pod> -n hello-gke        # détails et événements (le premier réflexe en cas de souci)
kubectl logs <pod> -n hello-gke -f             # journaux en continu
kubectl rollout status deployment/hello-gke -n hello-gke
kubectl rollout history deployment/hello-gke -n hello-gke
kubectl rollout undo deployment/hello-gke -n hello-gke
kubectl get events -n hello-gke --sort-by=.lastTimestamp
```

---

## 6. Kustomize : personnaliser sans dupliquer

Kustomize est intégré à `kubectl` (`kubectl apply -k`). Le fichier `k8s/kustomization.yaml` :

- liste les manifests à assembler (`resources`) ;
- applique un namespace et des labels communs ;
- **génère le ConfigMap** avec un suffixe de hachage : quand le message change, le nom du ConfigMap
  change, donc le Deployment change, donc les pods redémarrent avec la nouvelle valeur ;
- **remplace l'image** : les manifests disent `image: hello-gke`, et la CI exécute
  `kustomize edit set image hello-gke=<adresse complète>:<sha>`.

Pour voir le résultat sans rien appliquer : `kubectl kustomize k8s`.

Pour aller plus loin, on crée des *overlays* (`k8s/overlays/staging`, `k8s/overlays/prod`) qui
modifient une base commune : nombre de replicas, message, ressources...

---

## 7. GKE : Kubernetes géré par Google

Installer et maintenir Kubernetes soi-même (plan de contrôle, etcd, mises à jour, certificats) est un
métier à part entière. **Google Kubernetes Engine** s'en charge.

| | GKE Standard | GKE Autopilot (utilisé ici) |
|---|---|---|
| Nœuds | vous les choisissez et les gérez | gérés par Google, invisibles |
| Facturation | par VM (nœud), même vide | par pod, selon ses *requests* |
| Sécurité | à configurer | durcie par défaut |
| Idéal pour | besoins spécifiques (GPU, DaemonSets...) | démarrer, la plupart des applications web |

**Régional ou zonal ?** Un cluster Autopilot est régional : son plan de contrôle et ses pods sont
répartis sur plusieurs zones d'une région, ce qui le rend résistant à la panne d'une zone.

**Service `LoadBalancer`** : GKE crée automatiquement un load balancer réseau Google Cloud avec une IP
publique. En production, on préfère souvent un **Ingress** ou la **Gateway API** (load balancer HTTP(S),
certificats TLS gérés, plusieurs services derrière un seul nom de domaine).

---

## 8. CI/CD et GitHub Actions

### 8.1 Le vocabulaire

```mermaid
flowchart LR
    ev["Événement<br/>push, pull_request,<br/>workflow_dispatch..."] --> wf
    subgraph wf["Workflow (.github/workflows/*.yml)"]
      direction LR
      subgraph j1["Job « test »<br/>runner ubuntu-latest"]
        s1["step: checkout"] --> s2["step: setup-node"] --> s3["step: npm test"]
      end
      subgraph j2["Job « deploy »<br/>needs: test"]
        s4["step: auth GCP"] --> s5["step: docker push"] --> s6["step: kubectl apply"]
      end
      j1 --> j2
    end
```

| Terme | Définition |
|---|---|
| **Workflow** | un fichier YAML dans `.github/workflows/`, déclenché par des événements |
| **Événement** (`on:`) | `push`, `pull_request`, `workflow_dispatch` (bouton manuel), `schedule` (cron)... |
| **Job** | un ensemble d'étapes exécutées sur une même machine. Les jobs tournent **en parallèle**, sauf si `needs:` impose un ordre |
| **Step** | une commande shell (`run:`) ou une action (`uses:`) |
| **Action** | un composant réutilisable, ex. `actions/checkout@v7` |
| **Runner** | la machine virtuelle qui exécute un job (`ubuntu-latest`, neuve à chaque fois) |
| **Variables / Secrets** | configuration du dépôt : `${{ vars.X }}` (lisible), `${{ secrets.Y }}` (masqué dans les logs) |
| **Environment** | une cible de déploiement (`production`) avec ses propres secrets, pouvant exiger une approbation manuelle |
| **Workflow réutilisable** | un workflow appelé par un autre (`on: workflow_call`, puis `uses: ./.github/workflows/ci.yml`) |

### 8.2 Organisation retenue dans le projet

| Fichier | Déclencheurs | Ce qu'il fait |
|---|---|---|
| `ci.yml` | pull request, push sur une branche autre que `main`, appel par `deploy.yml` | tests, validation des manifests, build de l'image sans la publier, **déploiement de test** sur un cluster Kubernetes éphémère (kind) créé dans le runner |
| `deploy.yml` | push sur `main`, bouton manuel | appelle `ci.yml`, puis, si la variable `GKE_DEPLOY_ENABLED` vaut `true` : build, push, déploiement sur GKE, vérification |

Le flux de travail recommandé (*GitHub Flow*) :

1. créer une branche `feature/...` ;
2. pousser : la CI s'exécute ;
3. ouvrir une pull request : la CI s'exécute et son résultat s'affiche dans la PR ;
4. relecture puis fusion dans `main` : le CD déploie.

Avec une **règle de protection de branche** sur `main` (CI obligatoire et verte), un code qui casse
les tests ne peut plus atteindre la production.

---

## 9. Sécurité : Workload Identity Federation

### 9.1 Le problème

Le workflow doit agir sur Google Cloud : publier une image, déployer dans le cluster. L'ancienne
méthode consistait à créer une **clé JSON** de compte de service et à la coller dans un secret GitHub.
Les défauts sont nombreux : la clé n'expire jamais, elle peut fuiter (logs, fork, poste compromis),
et sa rotation est manuelle.

### 9.2 La solution : OIDC

```mermaid
sequenceDiagram
    participant W as Workflow GitHub
    participant G as GitHub OIDC
    participant S as Google STS
    participant I as IAM Credentials
    participant R as Artifact Registry / GKE
    W->>G: demande un jeton OIDC (permission id-token: write)
    G-->>W: JWT signé : repository=moi/hello-gke, ref=refs/heads/main...
    W->>S: échange le JWT
    S->>S: vérifie la signature et la condition<br/>assertion.repository == 'moi/hello-gke'
    S-->>W: jeton fédéré
    W->>I: emprunte l'identité de github-deployer@...
    I-->>W: jeton d'accès valable 1 h
    W->>R: docker push / kubectl apply
```

- **Aucun secret stocké** : rien ne peut fuiter, et le jeton expire au bout d'une heure.
- **Condition d'attribut** : seuls les workflows de *votre* dépôt sont acceptés. On peut restreindre
  davantage, par exemple à la branche `main` : `assertion.ref == 'refs/heads/main'`.
- **Moindre privilège** : le compte `github-deployer` n'a que deux rôles,
  `artifactregistry.writer` et `container.developer`.

Ressources créées par `scripts/setup-gcp.sh` :

| Ressource | Rôle |
|---|---|
| Workload Identity **Pool** `github-pool` | conteneur d'identités externes |
| **Provider** OIDC `github-provider` | fait confiance à `token.actions.githubusercontent.com`, avec une condition sur le dépôt |
| **Compte de service** `github-deployer` | l'identité Google que le workflow emprunte |
| Liaison `roles/iam.workloadIdentityUser` | autorise le dépôt à emprunter ce compte |

---

## 10. Lecture commentée des workflows du projet

### `deploy.yml` (extraits)

```yaml
on:
  push:
    branches: [main]
  workflow_dispatch:

concurrency:                     # un seul déploiement à la fois
  group: deploy-production
  cancel-in-progress: false      # on ne coupe pas un déploiement en cours

jobs:
  ci:
    uses: ./.github/workflows/ci.yml       # réutilise toute la CI

  deploy:
    needs: ci                              # seulement si la CI est verte
    environment: production                # donne accès aux secrets de l'environnement
    permissions:
      id-token: write                      # nécessaire pour l'OIDC
    env:
      PROJECT_ID: ${{ secrets.GCP_PROJECT_ID }}      # secret d'environnement, masqué dans les logs
    steps:
      - run: ...                                     # « Vérifier la configuration » : sans secrets,
                                                     # les étapes suivantes sont sautées
      - uses: google-github-actions/auth@v3          # Workload Identity Federation
      - run: gcloud auth configure-docker ...        # docker peut pousser vers Artifact Registry
      - uses: docker/build-push-action@v7            # build et push, tag = SHA
      - uses: google-github-actions/get-gke-credentials@v3   # écrit le kubeconfig
      - run: kustomize edit set image ... && kubectl apply -k .
      - run: kubectl rollout status ...              # échoue si les pods ne démarrent pas
```

Point clé : `kubectl rollout status` fait **échouer le workflow** si la nouvelle version ne devient
jamais *ready* (image introuvable, application qui plante...). Grâce à `maxUnavailable: 0`, les
anciens pods continuent de servir pendant ce temps : un mauvais déploiement ne coupe pas le service.

---

## 11. Coûts et bonnes pratiques

### Coûts indicatifs (à vérifier sur la page de tarification Google Cloud)

| Ressource | Ordre de grandeur |
|---|---|
| Frais de gestion du cluster GKE | environ 0,10 $/h, couverts par le crédit gratuit GKE pour un cluster par compte de facturation |
| Pods Autopilot (2 × 100m CPU / 128 Mi) | quelques centimes par heure |
| Load balancer réseau + IP publique | environ 0,025 $/h |
| Artifact Registry | 0,5 Go gratuits, puis environ 0,10 $/Go/mois |
| GitHub Actions | gratuit pour un dépôt public ; 2 000 min/mois pour un dépôt privé (offre gratuite) |

**À la fin du TP, lancez `scripts/cleanup-gcp.sh`.** Un cluster oublié est facturé chaque jour.

### Check-list des bonnes pratiques vues dans ce TP

- [x] Image taguée avec le SHA du commit, jamais `latest` en production
- [x] Conteneur non root, système de fichiers en lecture seule
- [x] Sondes liveness et readiness distinctes
- [x] Arrêt propre sur SIGTERM, avec `preStop`
- [x] Rolling update avec `maxUnavailable: 0`
- [x] Requests et limits définies
- [x] HPA et PDB
- [x] Tests automatiques obligatoires avant tout déploiement
- [x] Authentification sans clé (Workload Identity Federation), moindre privilège
- [x] Un seul déploiement à la fois (`concurrency`)
- [ ] *Pour aller plus loin* : environnement de staging, approbation manuelle, analyse de
      vulnérabilités de l'image (Trivy, Artifact Analysis), HTTPS via Ingress ou Gateway, GitOps
      (Argo CD, Flux)

---

## 12. Quiz d'auto-évaluation

<details><summary>1. Quelle différence entre une sonde liveness et une sonde readiness ?</summary>

Liveness en échec : le conteneur est **redémarré**. Readiness en échec : le pod est **retiré du
Service** (il ne reçoit plus de trafic) mais continue de tourner.
</details>

<details><summary>2. Pourquoi taguer l'image avec le SHA du commit plutôt qu'avec <code>latest</code> ?</summary>

Pour la traçabilité (on sait exactement quel code tourne), la reproductibilité et le retour arrière.
Avec `latest`, deux pods peuvent exécuter des versions différentes sous le même nom, et Kubernetes ne
voit aucun changement à appliquer.
</details>

<details><summary>3. Que se passe-t-il si un commit sur <code>main</code> casse un test ?</summary>

Le job `ci` échoue, le job `deploy` (`needs: ci`) ne s'exécute pas : rien n'est publié ni déployé. La
version précédente continue de tourner.
</details>

<details><summary>4. Et si l'image se construit mais que l'application plante au démarrage ?</summary>

Les nouveaux pods ne deviennent jamais *ready*. Avec `maxUnavailable: 0`, les anciens pods continuent
de servir. `kubectl rollout status` dépasse son délai et le workflow échoue. Il reste à corriger, ou à
faire `kubectl rollout undo`.
</details>

<details><summary>5. Pourquoi Workload Identity Federation plutôt qu'une clé JSON dans les secrets GitHub ?</summary>

Aucun secret de longue durée à stocker, faire tourner ou risquer de faire fuiter. Les jetons durent une
heure et ne sont délivrés qu'aux workflows du dépôt autorisé.
</details>

<details><summary>6. Pourquoi le Deployment n'a-t-il pas de champ <code>replicas</code> ?</summary>

Parce que le HPA gère le nombre de pods. Si `replicas` figurait dans le manifest, chaque
`kubectl apply` le remettrait à sa valeur et annulerait la décision du HPA.
</details>

<details><summary>7. Comment le changement de <code>APP_MESSAGE</code> dans kustomization.yaml redémarre-t-il les pods ?</summary>

Le `configMapGenerator` ajoute au nom du ConfigMap un hachage de son contenu. Le contenu change, donc le
nom change, donc le template du Deployment (qui référence ce nom) change, et Kubernetes lance un
rolling update.
</details>

---

## 13. Glossaire

| Terme | Définition |
|---|---|
| **CI** | Continuous Integration : construire et tester automatiquement chaque modification |
| **CD** | Continuous Delivery/Deployment : livrer, voire déployer, automatiquement chaque version validée |
| **Image** | paquet immuable contenant une application et son environnement |
| **Registre** | serveur qui stocke les images (Artifact Registry, Docker Hub, GHCR) |
| **Cluster** | ensemble de machines pilotées par Kubernetes |
| **Pod** | un ou plusieurs conteneurs déployés ensemble |
| **Manifest** | fichier YAML décrivant un objet Kubernetes |
| **kubectl** | la CLI de Kubernetes |
| **Kustomize** | outil d'assemblage et de personnalisation de manifests, intégré à kubectl |
| **GKE** | Google Kubernetes Engine |
| **Autopilot** | mode de GKE où Google gère les nœuds |
| **OIDC** | OpenID Connect : protocole d'identité basé sur des jetons signés (JWT) |
| **WIF** | Workload Identity Federation : accès à Google Cloud via OIDC, sans clé |
| **IAM** | Identity and Access Management : qui peut faire quoi sur quelles ressources |
| **Runner** | machine qui exécute les jobs GitHub Actions |

---

Suite : **[le TP pas à pas](TP.md)**.
