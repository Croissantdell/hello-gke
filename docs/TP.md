# TP : déployer une application web sur GKE avec GitHub Actions

> **À la fin de ce TP**, chaque `git push` sur `main` de votre dépôt teste l'application, construit une
> image Docker, la publie dans Artifact Registry et la déploie sans coupure sur un cluster GKE.
>
> **Durée** : 3 à 4 h · **Niveau** : débutant à intermédiaire · **Cours associé** : [COURS.md](COURS.md)

Chaque partie se termine par un **✅ point de contrôle**. Ne passez pas à la suite tant qu'il n'est pas
validé. Les solutions des exercices sont repliées dans des blocs « Solution ».

---

## Sommaire

0. [Préparer son poste](#partie-0--préparer-son-poste)
1. [Découvrir l'application en local](#partie-1--découvrir-lapplication-en-local)
2. [Créer le dépôt GitHub et voir la CI](#partie-2--créer-le-dépôt-github-et-voir-la-ci)
3. [Préparer Google Cloud](#partie-3--préparer-google-cloud)
4. [Premier déploiement automatique](#partie-4--premier-déploiement-automatique)
5. [Explorer le cluster avec kubectl](#partie-5--explorer-le-cluster-avec-kubectl)
6. [Exercices : la vie d'une application en production](#partie-6--exercices)
7. [Dépannage](#partie-7--dépannage)
8. [Nettoyage (obligatoire)](#partie-8--nettoyage-obligatoire)

---

## Partie 0 : préparer son poste

### Option A, recommandée : Google Cloud Shell

[Cloud Shell](https://shell.cloud.google.com) est un terminal dans le navigateur, déjà connecté à
votre compte Google, avec `gcloud`, `kubectl`, `git`, `node`, `docker` et `gh` préinstallés. Rien à
installer.

### Option B : votre poste

| Outil | Vérification | Installation |
|---|---|---|
| Git | `git --version` | https://git-scm.com |
| Node.js 22 ou plus | `node --version` | https://nodejs.org |
| Google Cloud SDK | `gcloud --version` | https://cloud.google.com/sdk/docs/install |
| kubectl | `kubectl version --client` | `gcloud components install kubectl` |
| CLI GitHub | `gh --version` | https://cli.github.com |
| Docker (facultatif) | `docker --version` | https://docs.docker.com/get-docker |

> **Windows** : les commandes du TP sont écrites pour bash (Git Bash ou Cloud Shell). Toutes les
> commandes de préparation de GCP et de déploiement existent aussi en **PowerShell** et en **CMD** dans
> [DEPLOIEMENT-WINDOWS.md](DEPLOIEMENT-WINDOWS.md), avec les scripts `scripts\setup-gcp.ps1` et
> `scripts\cleanup-gcp.ps1`.

### Comptes nécessaires

- un compte **GitHub** ;
- un compte **Google Cloud** avec un projet dont la **facturation est activée**. Les nouveaux comptes
  disposent d'un crédit d'essai gratuit.

### Connexion

```bash
gcloud auth login                 # ouvre le navigateur
gh auth login                     # GitHub.com > HTTPS > Login with a web browser
```

### Variables utilisées tout au long du TP

Adaptez puis exécutez dans **chaque** nouveau terminal :

```bash
export PROJECT_ID="mon-projet-gcp"          # gcloud projects list
export GITHUB_USER="mon-compte-github"      # gh api user --jq .login
export GITHUB_REPO="${GITHUB_USER}/hello-gke"
export REGION="europe-west1"
export CLUSTER="hello-gke-cluster"
```

✅ **Point de contrôle 0** : `gcloud config get-value account` et `gh auth status` affichent vos
comptes.

---

## Partie 1 : découvrir l'application en local

```bash
cd gke-cicd-tp/app
npm ci          # installe les dépendances exactes de package-lock.json
npm test        # 8 tests doivent passer
npm start       # démarre sur http://localhost:8080
```

Ouvrez http://localhost:8080 et explorez :

- la page affiche la version (`dev`), le nom du pod (ici le nom de votre machine) et le message ;
- http://localhost:8080/api/info renvoie les mêmes informations en JSON ;
- http://localhost:8080/healthz et http://localhost:8080/readyz sont les sondes de santé.

Arrêtez avec `Ctrl+C` : le message « SIGINT reçu : arrêt propre en cours... » illustre l'arrêt propre.

Essayez la configuration par l'environnement :

```bash
APP_MESSAGE="Configuré par variable" APP_VERSION="v-test" npm start
```

**Facultatif, avec Docker :**

```bash
docker build -t hello-gke:local --build-arg APP_VERSION=local .
docker run --rm -p 8080:8080 -e APP_MESSAGE="Depuis Docker" hello-gke:local
```

**Questions**

1. Dans quel fichier la route `/readyz` est-elle définie ? Quand renvoie-t-elle 503 ?
2. Pourquoi le Dockerfile copie-t-il `package.json` avant le dossier `src/` ?

<details><summary>Solution</summary>

1. Dans `app/src/app.js`. Elle renvoie 503 après `markNotReady()`, que `server.js` appelle à la
   réception de SIGTERM ou SIGINT.
2. Pour profiter du cache des couches Docker : tant que les dépendances ne changent pas, l'étape
   `npm ci` est réutilisée et seule la copie du code est refaite.
</details>

✅ **Point de contrôle 1** : `npm test` affiche `pass 8`, et la page s'affiche sur le port 8080.

---

## Partie 2 : créer le dépôt GitHub et voir la CI

À la racine du projet (`gke-cicd-tp/`) :

```bash
git init -b main
git add .
git commit -m "Initialisation du TP hello-gke"
gh repo create hello-gke --public --source=. --remote=origin --push
```

> `--public` donne des minutes GitHub Actions illimitées. Avec `--private`, l'offre gratuite inclut
> 2 000 minutes par mois, ce qui suffit largement pour ce TP.

Ouvrez l'onglet **Actions** du dépôt (`gh repo view --web`), ou suivez en direct depuis le terminal :

```bash
gh run list
gh run watch
```

Observez le workflow **CD - Déploiement GKE** :

- le job **ci** (le workflow réutilisable `ci.yml`) exécute trois jobs **en parallèle** : tests,
  validation des manifests, build de l'image ;
- dès que les tests et les manifests sont validés, le job **Déploiement de test (Kubernetes kind)**
  crée un vrai cluster Kubernetes **à l'intérieur du runner GitHub**, y déploie l'application avec les
  mêmes manifests que la production, puis vérifie qu'elle répond (`/healthz`, `/readyz`, version
  attendue). Le résumé du run affiche les pods déployés. Gratuit, sans compte cloud ;
- le job **Build, push et déploiement** (vers GKE) est **ignoré** (*skipped*) : il ne s'exécute que
  si la variable de dépôt `GKE_DEPLOY_ENABLED` vaut `true`. On l'activera à la partie 3.

> À ce stade, **tout fonctionne déjà sur GitHub** : CI complète et déploiement de test réel sur
> Kubernetes. Les parties 3 et suivantes ajoutent un vrai cluster sur Google Cloud.

✅ **Point de contrôle 2** : le run est vert, le déploiement de test kind a réussi, et le job GKE
est grisé (*skipped*).

---

## Partie 3 : préparer Google Cloud

Il faut créer : un dépôt d'images, un cluster, une identité pour GitHub et la relation de confiance
entre GitHub et Google. Deux options :

- **3.A** : le script, en une commande (environ 10 minutes, surtout pour le cluster) ;
- **3.B** : les mêmes commandes une par une, pour comprendre chaque étape. **Recommandé pour
  apprendre.**

### 3.A Le script

```bash
PROJECT_ID=$PROJECT_ID GITHUB_REPO=$GITHUB_REPO REGION=$REGION ./scripts/setup-gcp.sh
```

Le script est idempotent (on peut le relancer) et enregistre lui-même les secrets GitHub. Passez
ensuite directement au point de contrôle 3.

### 3.B Pas à pas

**Étape 1 : sélectionner le projet et activer les API**

```bash
gcloud config set project $PROJECT_ID
export PROJECT_NUMBER=$(gcloud projects describe $PROJECT_ID --format='value(projectNumber)')

gcloud services enable \
  container.googleapis.com \
  artifactregistry.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  sts.googleapis.com \
  cloudresourcemanager.googleapis.com
```

> `container` = GKE, `artifactregistry` = registre d'images, `iamcredentials` et `sts` = échange de
> jetons pour Workload Identity Federation.

**Étape 2 : le dépôt d'images**

```bash
gcloud artifacts repositories create hello-gke \
  --repository-format=docker \
  --location=$REGION \
  --description="Images du TP hello-gke"
```

**Étape 3 : le cluster GKE Autopilot** (5 à 10 minutes : lisez la section 9 du cours en attendant)

```bash
gcloud container clusters create-auto $CLUSTER --location $REGION
```

**Étape 4 : le compte de service du déploiement**

```bash
gcloud iam service-accounts create github-deployer --display-name="Déploiement GitHub Actions"
export SA_EMAIL="github-deployer@${PROJECT_ID}.iam.gserviceaccount.com"

# Moindre privilège : pousser des images, déployer dans le cluster.
gcloud projects add-iam-policy-binding $PROJECT_ID \
  --member="serviceAccount:${SA_EMAIL}" --role="roles/artifactregistry.writer" --condition=None
gcloud projects add-iam-policy-binding $PROJECT_ID \
  --member="serviceAccount:${SA_EMAIL}" --role="roles/container.developer" --condition=None
```

**Étape 5 : Workload Identity Federation**

```bash
# Le pool : un espace pour des identités externes à Google.
gcloud iam workload-identity-pools create github-pool \
  --location=global --display-name="GitHub Actions"

# Le fournisseur : "je fais confiance aux jetons de GitHub, mais seulement pour MON dépôt".
gcloud iam workload-identity-pools providers create-oidc github-provider \
  --location=global \
  --workload-identity-pool=github-pool \
  --display-name="GitHub OIDC" \
  --issuer-uri="https://token.actions.githubusercontent.com" \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref" \
  --attribute-condition="assertion.repository=='${GITHUB_REPO}'"

# L'autorisation : les workflows de ce dépôt peuvent emprunter l'identité du compte de service.
gcloud iam service-accounts add-iam-policy-binding $SA_EMAIL \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github-pool/attribute.repository/${GITHUB_REPO}"
```

**Étape 6 : les secrets de l'environnement GitHub « production »**

On range la configuration dans des **secrets d'environnement** :

- ils ne sont lisibles que par un job qui déclare `environment: production` : la CI des pull
  requests n'y a jamais accès ;
- GitHub les masque (`***`) dans les logs.

> Ces valeurs (ID de projet, nom du compte de service...) ne sont pas des mots de passe : la vraie
> protection reste la condition OIDC de l'étape 5. Les ranger en secrets évite simplement de les
> exposer. Contrepartie : tout ce qui les contient, comme le nom complet de l'image, apparaît masqué
> dans les logs.

```bash
# L'environnement doit exister avant d'y ranger des secrets.
gh api --method PUT repos/$GITHUB_REPO/environments/production

gh secret set GCP_PROJECT_ID      --env production --repo $GITHUB_REPO --body "$PROJECT_ID"
gh secret set GCP_REGION          --env production --repo $GITHUB_REPO --body "$REGION"
gh secret set GKE_CLUSTER         --env production --repo $GITHUB_REPO --body "$CLUSTER"
gh secret set GAR_REPOSITORY      --env production --repo $GITHUB_REPO --body "hello-gke"
gh secret set WIF_SERVICE_ACCOUNT --env production --repo $GITHUB_REPO --body "$SA_EMAIL"
gh secret set WIF_PROVIDER        --env production --repo $GITHUB_REPO \
  --body "projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github-pool/providers/github-provider"

# L'interrupteur : sans lui, le job de déploiement GKE reste ignoré.
gh variable set GKE_DEPLOY_ENABLED --repo $GITHUB_REPO --body true
```

> Pourquoi une **variable** pour l'interrupteur, et pas un secret ? Parce que le `if:` d'un job ne
> peut pas lire les secrets, seulement les variables (`vars`). Si l'interrupteur est activé mais
> qu'un secret manque, la première étape du job, *Vérifier la configuration*, affiche un
> avertissement « Déploiement ignoré » et saute la suite.

Dans l'interface : **Settings > Environments > production > Environment secrets > Add environment
secret**.

✅ **Point de contrôle 3**

```bash
gcloud container clusters list            # STATUS: RUNNING
gcloud artifacts repositories list        # hello-gke, DOCKER
gh secret list --env production --repo $GITHUB_REPO   # 6 secrets
```

---

## Partie 4 : premier déploiement automatique

Relancez le workflow : avec un commit, ou avec le bouton manuel.

```bash
gh workflow run "CD - Déploiement GKE" --repo $GITHUB_REPO
gh run watch --repo $GITHUB_REPO
```

Ouvrez le run dans le navigateur et suivez chaque étape du job **Build, push et déploiement** :

1. *Authentification Google Cloud* : l'échange OIDC ;
2. *Construire et publier l'image* : l'image arrive dans Artifact Registry ;
3. *Déployer sur Kubernetes* : `kubectl apply -k` ;
4. *Attendre la fin du rolling update* ;
5. *Récupérer l'adresse publique* : l'URL apparaît dans le **résumé** du run, et sur l'environnement
   `production` du dépôt.

> Au premier déploiement, Autopilot doit provisionner de la capacité : comptez 2 à 4 minutes avant que
> les pods soient prêts, puis jusqu'à 1 minute pour l'IP du load balancer.

Ouvrez l'URL : la page affiche votre version (les 7 premiers caractères du SHA du commit), un pod
nommé `hello-gke-xxxxxxxxx-yyyyy`, et un nœud `gk3-...`.

Vérifiez l'image publiée :

```bash
gcloud artifacts docker images list ${REGION}-docker.pkg.dev/${PROJECT_ID}/hello-gke --include-tags
```

✅ **Point de contrôle 4** : l'application répond sur une IP publique et le run est entièrement vert.

---

## Partie 5 : explorer le cluster avec kubectl

```bash
gcloud container clusters get-credentials $CLUSTER --location $REGION
kubectl config current-context
```

Le tour du propriétaire :

```bash
kubectl get all -n hello-gke
kubectl get pods -n hello-gke -o wide --show-labels
kubectl describe deployment hello-gke -n hello-gke
kubectl get configmap -n hello-gke                       # notez le suffixe de hachage
kubectl logs -n hello-gke -l app=hello-gke --prefix      # journaux de tous les pods
kubectl get hpa,pdb -n hello-gke
kubectl rollout history deployment/hello-gke -n hello-gke
```

**Questions**

1. Combien de ReplicaSets existent ? Pourquoi ?
2. Retrouvez dans `kubectl describe pod` la valeur de `APP_MESSAGE` et sa provenance.
3. Supprimez un pod (`kubectl delete pod <nom> -n hello-gke`) et observez aussitôt
   `kubectl get pods -n hello-gke -w`. Que se passe-t-il ?

<details><summary>Solution</summary>

1. Un par version déployée (jusqu'à 5, `revisionHistoryLimit`). Seul le plus récent a des pods ; les
   autres servent au retour arrière.
2. Section `Environment` : `APP_MESSAGE: <set to the key 'APP_MESSAGE' of config map 'hello-config-xxxx'>`.
3. Le ReplicaSet constate qu'il manque un pod et en recrée un immédiatement : c'est la boucle de
   réconciliation. Grâce au Service, l'application n'a pas cessé de répondre.
</details>

✅ **Point de contrôle 5** : vous savez lister les pods, lire leurs logs et décrire un objet.

---

## Partie 6 : exercices

### Exercice 1 : déployer un changement et observer le rolling update

1. Ouvrez l'application dans le navigateur et cliquez sur **Démarrer** dans la carte « Répartition de
   charge ». Les réponses alternent entre les pods.
2. Dans `k8s/kustomization.yaml`, changez le message :
   `- APP_MESSAGE=Version 2 : mon premier déploiement continu !`
3. Poussez :
   ```bash
   git commit -am "Nouveau message d'accueil"
   git push
   ```
4. Gardez la page ouverte pendant le déploiement. En parallèle :
   `kubectl get pods -n hello-gke -w`

**Observez** : de nouveaux pods apparaissent, puis les anciens disparaissent. Sur la page, la nouvelle
version (nouvelle couleur) remplace progressivement l'ancienne, **sans aucune erreur**.

<details><summary>Pourquoi aucune erreur ?</summary>

`maxUnavailable: 0` : un ancien pod n'est arrêté qu'une fois son remplaçant *ready*. À l'arrêt, le
`preStop` (5 s) puis la gestion de SIGTERM laissent le temps au load balancer de retirer le pod et aux
requêtes en cours de se terminer.
</details>

### Exercice 2 : le flux pull request, quand la CI bloque une erreur

1. Créez une branche : `git switch -c feature/salutation`
2. Dans `app/src/app.js`, remplacez `` `Bonjour ${name} !` `` par `` `Salut ${name} !` ``.
3. Poussez et ouvrez une pull request :
   ```bash
   git commit -am "Salutation plus familière"
   git push -u origin feature/salutation
   gh pr create --fill
   gh pr checks --watch
   ```
4. La CI échoue. Lisez le log du job **Tests unitaires** : quel test échoue, et pourquoi ?
5. Mettez à jour le test pour qu'il corresponde au nouveau comportement, poussez, constatez que la CI
   passe, puis fusionnez : `gh pr merge --squash --delete-branch`.
6. Observez le déploiement automatique déclenché par la fusion.

<details><summary>Solution</summary>

Le test `GET /api/hello salue la personne` attend `Bonjour Ada !`. Dans `app/test/app.test.js`,
remplacez par `Salut Ada !` (et `Salut inconnu !` dans le test suivant). C'est exactement le rôle de la
CI : un changement de comportement doit être **assumé** dans les tests.
</details>

### Exercice 3 : protéger la branche main

Empêchez toute fusion sur `main` si la CI n'est pas verte.

Interface : **Settings > Branches > Add branch ruleset** (ou *Add rule*) : cible `main`, cochez
*Require a pull request before merging* et *Require status checks to pass*, puis ajoutez les checks
`Tests unitaires`, `Validation des manifests Kubernetes` et `Construction de l'image (sans publication)`.

Vérifiez : `git push origin main` directement doit maintenant être refusé.

<details><summary>Variante en ligne de commande</summary>

```bash
gh api -X PUT repos/$GITHUB_REPO/branches/main/protection \
  --input - <<'EOF'
{
  "required_status_checks": { "strict": true, "contexts": ["Tests unitaires"] },
  "enforce_admins": false,
  "required_pull_request_reviews": { "required_approving_review_count": 0 },
  "restrictions": null
}
EOF
```
</details>

### Exercice 4 : un déploiement raté ne casse pas la production

1. Sur une branche, dans `k8s/deployment.yaml`, changez le chemin de la `readinessProbe` en
   `/nexiste-pas`. Ouvrez une PR (la CI passe : le YAML est valide), fusionnez.
2. Observez : `kubectl get pods -n hello-gke -w`. Le nouveau pod reste `0/1 READY`.
3. L'application répond-elle toujours ? Que devient le workflow ?
4. Réparez de deux manières, et comparez :
   - **en urgence** : `kubectl rollout undo deployment/hello-gke -n hello-gke`
   - **proprement** : `git revert HEAD && git push` (ou via une PR)

<details><summary>Solution</summary>

3. Oui : les anciens pods servent toujours (`maxUnavailable: 0`). L'étape `rollout status` échoue après
   5 minutes, et le workflow est rouge.
4. `rollout undo` est immédiat, mais le dépôt Git ne correspond plus à ce qui tourne : le prochain
   déploiement réappliquera l'erreur. `git revert` remet le dépôt **et** le cluster dans un état
   cohérent. Git est la source de vérité.
</details>

### Exercice 5 : l'autoscaling

Générez de la charge depuis le cluster :

```bash
kubectl run charge -n hello-gke --rm -it --image=busybox:1.36 --restart=Never -- \
  /bin/sh -c "while true; do wget -q -O- http://hello-gke/api/info >/dev/null; done"
```

Dans un autre terminal : `kubectl get hpa -n hello-gke -w`

Le pourcentage CPU monte. Au-delà de 70 %, de nouveaux pods sont créés (jusqu'à 5). Arrêtez la charge
(`Ctrl+C`) : après environ 5 minutes, le HPA redescend à 2 pods.

> Sur Autopilot, un pod busybox sans *requests* reçoit des valeurs par défaut. Si la charge ne suffit
> pas, lancez deux ou trois générateurs.

### Exercice 6 : approbation manuelle avant la production

**Settings > Environments > production > Required reviewers** : ajoutez-vous. Poussez un commit : le
job de déploiement attend votre validation (bouton **Review deployments**). C'est le passage du
*déploiement continu* à la *livraison continue*.

### Exercice 7 (bonus) : durcir la confiance OIDC

Restreignez le fournisseur pour que **seule la branche `main`** puisse obtenir des droits sur GCP :

```bash
gcloud iam workload-identity-pools providers update-oidc github-provider \
  --location=global --workload-identity-pool=github-pool \
  --attribute-condition="assertion.repository=='${GITHUB_REPO}' && assertion.ref=='refs/heads/main'"
```

Question : est-ce que la CI des pull requests en est affectée ?

<details><summary>Solution</summary>

Non : `ci.yml` n'utilise jamais Google Cloud. Seul le job de déploiement, qui ne tourne que sur `main`,
s'authentifie. Une PR malveillante qui modifierait un workflow pour s'authentifier serait refusée par
Google.
</details>

### Exercice 8 (bonus) : aller plus loin

- Ajouter une route `/api/time` et son test, puis la déployer.
- Ajouter un overlay Kustomize `k8s/overlays/staging` et un second namespace.
- Remplacer le Service `LoadBalancer` par un Ingress ou une Gateway avec certificat géré.
- Ajouter un scan de vulnérabilités de l'image (par exemple `aquasecurity/trivy-action`) dans la CI.

---

## Partie 7 : dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| Job *Build, push et déploiement* toujours *skipped* | variable de dépôt `GKE_DEPLOY_ENABLED` absente ou différente de `true` | `gh variable set GKE_DEPLOY_ENABLED --body true` |
| Job *Déploiement de test (Kubernetes kind)* en échec | l'application ne démarre pas ou ne répond pas dans le cluster de test | lire l'étape *Diagnostic en cas d'échec* du job (pods, logs, événements) |
| Avertissement « Déploiement ignoré : secrets manquants » | secrets absents, ou rangés au niveau du dépôt au lieu de l'environnement `production` | `gh secret list --env production`, refaire l'étape 6 de la partie 3 |
| `Permission 'iam.serviceAccounts.getAccessToken' denied` | liaison `workloadIdentityUser` absente ou mauvais nom de dépôt | vérifier `GITHUB_REPO` (sensible à la casse), refaire l'étape 5 |
| `The given credential is rejected by the attribute condition` | le dépôt ne correspond pas à la condition du provider | `gcloud iam workload-identity-pools providers describe github-provider --location=global --workload-identity-pool=github-pool` |
| `Unable to acquire impersonated credentials` | API `iamcredentials` non activée | `gcloud services enable iamcredentials.googleapis.com` |
| `denied: Permission "artifactregistry.repositories.uploadArtifacts"` | rôle `artifactregistry.writer` manquant, ou mauvais nom de dépôt ou de région | vérifier les secrets `GAR_REPOSITORY` et `GCP_REGION` |
| Pod en `ImagePullBackOff` | image introuvable | `kubectl describe pod` puis comparer avec `gcloud artifacts docker images list ...` |
| Pod en `CrashLoopBackOff` | l'application plante | `kubectl logs <pod> -n hello-gke --previous` |
| Pod `0/1 READY` | readinessProbe en échec | `kubectl describe pod`, section *Events* |
| Pod `Pending` longtemps | Autopilot provisionne un nœud | patienter 2 à 3 minutes, `kubectl get events -n hello-gke` |
| `EXTERNAL-IP` reste `<pending>` | load balancer en cours de création | patienter, ou `kubectl describe service hello-gke -n hello-gke` |
| `rollout status` dépasse son délai | nouvelle version jamais *ready* | voir les trois lignes ci-dessus, puis `kubectl rollout undo` |
| Sous Git Bash, `gcloud` échoue avec `can't open file ...gcloud.py` | variable `MSYS_NO_PATHCONV=1` définie : elle casse le lanceur bash de gcloud | `unset MSYS_NO_PATHCONV`, ou utiliser Cloud Shell |

Commandes de diagnostic universelles :

```bash
kubectl get events -n hello-gke --sort-by=.lastTimestamp
kubectl describe pod -n hello-gke -l app=hello-gke
gh run view --log-failed --repo $GITHUB_REPO
```

---

## Partie 8 : nettoyage (obligatoire)

Le cluster et le load balancer sont facturés tant qu'ils existent.

```bash
PROJECT_ID=$PROJECT_ID REGION=$REGION ./scripts/cleanup-gcp.sh
```

Ou à la main :

```bash
kubectl delete namespace hello-gke                       # libère l'IP du load balancer
gcloud container clusters delete $CLUSTER --location $REGION --quiet
gcloud artifacts repositories delete hello-gke --location $REGION --quiet
gcloud iam service-accounts delete github-deployer@${PROJECT_ID}.iam.gserviceaccount.com --quiet
gcloud iam workload-identity-pools delete github-pool --location=global --quiet
```

Puis, côté GitHub, **désactivez le déploiement GKE** : sinon le prochain push échouera à
l'authentification. La CI et le déploiement de test kind continuent de fonctionner.

```bash
gh variable delete GKE_DEPLOY_ENABLED --repo $GITHUB_REPO
```

Facultatif, supprimez aussi les secrets :

```bash
for v in GCP_PROJECT_ID GCP_REGION GKE_CLUSTER GAR_REPOSITORY WIF_PROVIDER WIF_SERVICE_ACCOUNT; do
  gh secret delete $v --env production --repo $GITHUB_REPO
done
```

✅ **Point de contrôle final** : `gcloud container clusters list` ne renvoie plus rien.

---

## Récapitulatif

```mermaid
flowchart LR
    A["git push<br/>feature/*"] --> B["CI<br/>tests, manifests, build"]
    B --> C["Pull request<br/>relecture"]
    C --> D["Fusion dans main"]
    D --> E["CI à nouveau"]
    E --> F["Build et push<br/>Artifact Registry<br/>tag = SHA"]
    F --> G["kubectl apply -k<br/>rolling update"]
    G --> H["rollout status<br/>résumé et URL"]
```

Vous savez maintenant :

- conteneuriser une application proprement (multi-stage, non root, sondes, arrêt propre) ;
- décrire son déploiement Kubernetes de façon déclarative avec Kustomize ;
- automatiser tests, build et déploiement avec GitHub Actions ;
- connecter GitHub à Google Cloud **sans aucune clé**, avec le moindre privilège ;
- livrer sans coupure, revenir en arrière et diagnostiquer un déploiement raté.
