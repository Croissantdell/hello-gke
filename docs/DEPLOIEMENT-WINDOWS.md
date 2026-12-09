# Déployer sur GCP via GitHub Actions depuis Windows (PowerShell et CMD)

Ce guide donne **toutes les commandes à taper sur un poste Windows**, sans bash, pour que chaque
`git push` sur `main` déploie l'application sur GKE. Chaque étape existe en deux versions :
**PowerShell** (recommandé) et **CMD** (invite de commandes).

> Le principe ne change pas : votre poste prépare Google Cloud et GitHub **une seule fois**. Ensuite,
> c'est GitHub Actions qui construit l'image et déploie à chaque push. Rien n'est déployé depuis le
> poste lui-même.

| Vous voulez... | Allez à |
|---|---|
| Tout faire en une commande | [Partie 3 : le script](#partie-3--option-rapide--le-script) |
| Comprendre chaque commande | [Partie 4 : pas à pas](#partie-4--pas-à-pas) |
| Déclencher et suivre un déploiement | [Partie 5](#partie-5--déclencher-et-suivre-le-déploiement) |
| Tout supprimer | [Partie 8](#partie-8--tout-supprimer) |

---

## Partie 0 : installer les outils

Dans un terminal PowerShell ou CMD (winget est inclus dans Windows 10/11) :

```powershell
winget install --id Git.Git -e
winget install --id OpenJS.NodeJS.LTS -e
winget install --id GitHub.cli -e
winget install --id Google.CloudSDK -e
```

**Fermez puis rouvrez le terminal** pour que les nouvelles commandes soient reconnues, puis :

```powershell
gcloud components install kubectl gke-gcloud-auth-plugin
```

Vérification :

```powershell
git --version
node --version
gh --version
gcloud --version
kubectl version --client
```

### Spécifique à PowerShell : la stratégie d'exécution

Sous Windows, PowerShell bloque par défaut les scripts `.ps1`, y compris `gcloud.ps1` fourni par
Google. Si vous voyez *« l'exécution de scripts est désactivée sur ce système »*, autorisez les
scripts locaux pour votre seul compte utilisateur :

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

CMD n'est pas concerné : il utilise `gcloud.cmd`. Les lanceurs `scripts\*.cmd` du projet contournent
aussi ce blocage, pour leur seule exécution.

---

## Partie 1 : se connecter

```powershell
gcloud auth login
gh auth login
```

Pour `gh auth login`, choisissez : *GitHub.com* > *HTTPS* > *Login with a web browser*.

Vérification :

```powershell
gcloud auth list
gh auth status
```

---

## Partie 2 : définir les paramètres

Adaptez les valeurs. Ces variables ne vivent que dans le terminal courant : redéfinissez-les si vous
en ouvrez un nouveau.

**PowerShell**

```powershell
$PROJECT_ID  = "hello-gke-tp-42"                 # identifiant unique : minuscules, chiffres, tirets
$GITHUB_REPO = "mon-compte/hello-gke"            # gh repo view --json nameWithOwner -q .nameWithOwner
$REGION      = "europe-west1"
$CLUSTER     = "hello-gke-cluster"
```

**CMD** (pas d'espace autour du `=`, pas de guillemets)

```bat
set PROJECT_ID=hello-gke-tp-42
set GITHUB_REPO=mon-compte/hello-gke
set REGION=europe-west1
set CLUSTER=hello-gke-cluster
```

### Créer le projet (si vous n'en avez pas encore)

Trouvez l'identifiant de votre compte de facturation (colonne `ACCOUNT_ID`) :

```powershell
gcloud billing accounts list
```

**PowerShell**

```powershell
$BILLING_ACCOUNT = "0123AB-4567CD-89EF01"
gcloud projects create $PROJECT_ID --name="hello-gke TP"
gcloud billing projects link $PROJECT_ID --billing-account=$BILLING_ACCOUNT
```

**CMD**

```bat
set BILLING_ACCOUNT=0123AB-4567CD-89EF01
gcloud projects create %PROJECT_ID% --name="hello-gke TP"
gcloud billing projects link %PROJECT_ID% --billing-account=%BILLING_ACCOUNT%
```

---

## Partie 3 : option rapide, le script

Depuis la racine du projet (`gke-cicd-tp`). Le script crée tout ce qui manque (API, registre, cluster,
compte de service, Workload Identity Federation) puis enregistre les 6 secrets GitHub. Il ne change
pas votre projet gcloud par défaut et peut être relancé sans risque.

**PowerShell**

```powershell
# 1. Simulation : affiche les commandes sans rien créer
.\scripts\setup-gcp.ps1 -ProjectId $PROJECT_ID -GithubRepo $GITHUB_REPO -DryRun

# 2. Pour de vrai (environ 10 minutes, surtout pour le cluster)
.\scripts\setup-gcp.ps1 -ProjectId $PROJECT_ID -GithubRepo $GITHUB_REPO -Region $REGION
```

Le script peut aussi créer le projet et le relier à la facturation :

```powershell
.\scripts\setup-gcp.ps1 -ProjectId $PROJECT_ID -GithubRepo $GITHUB_REPO -BillingAccount $BILLING_ACCOUNT
```

**CMD**

```bat
scripts\setup-gcp.cmd -ProjectId %PROJECT_ID% -GithubRepo %GITHUB_REPO% -DryRun
scripts\setup-gcp.cmd -ProjectId %PROJECT_ID% -GithubRepo %GITHUB_REPO% -Region %REGION%
```

Passez ensuite à la [partie 5](#partie-5--déclencher-et-suivre-le-déploiement).

---

## Partie 4 : pas à pas

Les mêmes opérations que le script, une par une. Rappels de syntaxe :

| | PowerShell | CMD |
|---|---|---|
| Lire une variable | `$PROJECT_ID` | `%PROJECT_ID%` |
| Prolonger une ligne | accent grave `` ` `` en fin de ligne | `^` en fin de ligne |
| Enchaîner si succès | `cmd1; if ($?) { cmd2 }` (`&&` n'existe pas en PowerShell 5.1) | `cmd1 && cmd2` |

> Aucun espace ne doit suivre le `` ` `` ou le `^` de fin de ligne, sinon la commande est coupée.

### Étape 1 : sélectionner le projet et activer les API

**PowerShell**

```powershell
gcloud config set project $PROJECT_ID
$PROJECT_NUMBER = gcloud projects describe $PROJECT_ID --format="value(projectNumber)"

gcloud services enable `
  container.googleapis.com `
  artifactregistry.googleapis.com `
  iam.googleapis.com `
  iamcredentials.googleapis.com `
  sts.googleapis.com `
  cloudresourcemanager.googleapis.com
```

**CMD**

```bat
gcloud config set project %PROJECT_ID%
for /f "delims=" %i in ('gcloud projects describe %PROJECT_ID% --format^="value(projectNumber)"') do set PROJECT_NUMBER=%i

gcloud services enable ^
  container.googleapis.com ^
  artifactregistry.googleapis.com ^
  iam.googleapis.com ^
  iamcredentials.googleapis.com ^
  sts.googleapis.com ^
  cloudresourcemanager.googleapis.com
```

> Dans un fichier `.cmd`, doublez le `%` de la boucle : `%%i` au lieu de `%i`.
> Vérifiez : `echo $PROJECT_NUMBER` (PowerShell) ou `echo %PROJECT_NUMBER%` (CMD) affiche un nombre.

### Étape 2 : le dépôt d'images Artifact Registry

**PowerShell**

```powershell
gcloud artifacts repositories create hello-gke `
  --repository-format=docker `
  --location=$REGION `
  --description="Images du TP hello-gke"
```

**CMD**

```bat
gcloud artifacts repositories create hello-gke ^
  --repository-format=docker ^
  --location=%REGION% ^
  --description="Images du TP hello-gke"
```

### Étape 3 : le cluster GKE Autopilot (5 à 10 minutes)

**PowerShell**

```powershell
gcloud container clusters create-auto $CLUSTER --location=$REGION
```

**CMD**

```bat
gcloud container clusters create-auto %CLUSTER% --location=%REGION%
```

### Étape 4 : le compte de service utilisé par GitHub Actions

**PowerShell**

```powershell
gcloud iam service-accounts create github-deployer --display-name="Deploiement GitHub Actions"
$SA_EMAIL = "github-deployer@$PROJECT_ID.iam.gserviceaccount.com"

gcloud projects add-iam-policy-binding $PROJECT_ID `
  --member="serviceAccount:$SA_EMAIL" --role="roles/artifactregistry.writer" --condition=None
gcloud projects add-iam-policy-binding $PROJECT_ID `
  --member="serviceAccount:$SA_EMAIL" --role="roles/container.developer" --condition=None
```

**CMD**

```bat
gcloud iam service-accounts create github-deployer --display-name="Deploiement GitHub Actions"
set SA_EMAIL=github-deployer@%PROJECT_ID%.iam.gserviceaccount.com

gcloud projects add-iam-policy-binding %PROJECT_ID% ^
  --member="serviceAccount:%SA_EMAIL%" --role="roles/artifactregistry.writer" --condition=None
gcloud projects add-iam-policy-binding %PROJECT_ID% ^
  --member="serviceAccount:%SA_EMAIL%" --role="roles/container.developer" --condition=None
```

### Étape 5 : Workload Identity Federation (GitHub → Google, sans clé)

**PowerShell**

```powershell
gcloud iam workload-identity-pools create github-pool `
  --location=global --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc github-provider `
  --location=global `
  --workload-identity-pool=github-pool `
  --display-name="GitHub OIDC" `
  --issuer-uri="https://token.actions.githubusercontent.com" `
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref" `
  --attribute-condition="assertion.repository=='$GITHUB_REPO'"

gcloud iam service-accounts add-iam-policy-binding $SA_EMAIL `
  --role="roles/iam.workloadIdentityUser" `
  --member="principalSet://iam.googleapis.com/projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/attribute.repository/$GITHUB_REPO"
```

**CMD**

```bat
gcloud iam workload-identity-pools create github-pool ^
  --location=global --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc github-provider ^
  --location=global ^
  --workload-identity-pool=github-pool ^
  --display-name="GitHub OIDC" ^
  --issuer-uri="https://token.actions.githubusercontent.com" ^
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref" ^
  --attribute-condition="assertion.repository=='%GITHUB_REPO%'"

gcloud iam service-accounts add-iam-policy-binding %SA_EMAIL% ^
  --role="roles/iam.workloadIdentityUser" ^
  --member="principalSet://iam.googleapis.com/projects/%PROJECT_NUMBER%/locations/global/workloadIdentityPools/github-pool/attribute.repository/%GITHUB_REPO%"
```

> `GITHUB_REPO` est sensible à la casse : `MonCompte/hello-gke` et `moncompte/hello-gke` sont deux
> valeurs différentes pour Google.

### Étape 6 : les secrets de l'environnement GitHub « production »

**PowerShell**

```powershell
gh api --method PUT "repos/$GITHUB_REPO/environments/production"

gh secret set GCP_PROJECT_ID      --env production --repo $GITHUB_REPO --body $PROJECT_ID
gh secret set GCP_REGION          --env production --repo $GITHUB_REPO --body $REGION
gh secret set GKE_CLUSTER         --env production --repo $GITHUB_REPO --body $CLUSTER
gh secret set GAR_REPOSITORY      --env production --repo $GITHUB_REPO --body hello-gke
gh secret set WIF_SERVICE_ACCOUNT --env production --repo $GITHUB_REPO --body $SA_EMAIL
gh secret set WIF_PROVIDER        --env production --repo $GITHUB_REPO `
  --body "projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/providers/github-provider"

gh variable set GKE_DEPLOY_ENABLED --repo $GITHUB_REPO --body true
```

**CMD**

```bat
gh api --method PUT repos/%GITHUB_REPO%/environments/production

gh secret set GCP_PROJECT_ID      --env production --repo %GITHUB_REPO% --body %PROJECT_ID%
gh secret set GCP_REGION          --env production --repo %GITHUB_REPO% --body %REGION%
gh secret set GKE_CLUSTER         --env production --repo %GITHUB_REPO% --body %CLUSTER%
gh secret set GAR_REPOSITORY      --env production --repo %GITHUB_REPO% --body hello-gke
gh secret set WIF_SERVICE_ACCOUNT --env production --repo %GITHUB_REPO% --body %SA_EMAIL%
gh secret set WIF_PROVIDER        --env production --repo %GITHUB_REPO% ^
  --body projects/%PROJECT_NUMBER%/locations/global/workloadIdentityPools/github-pool/providers/github-provider

gh variable set GKE_DEPLOY_ENABLED --repo %GITHUB_REPO% --body true
```

> `GKE_DEPLOY_ENABLED` est l'interrupteur du déploiement GKE. Sans lui, le workflow exécute la CI et
> le déploiement de test sur un cluster kind éphémère, mais ne touche pas à Google Cloud.

> **Évitez** `"valeur" | gh secret set ...` en PowerShell 5.1 : le pipeline ajoute un retour à la ligne
> à la fin de la valeur. Utilisez `--body` comme ci-dessus.

### Vérification

```powershell
gcloud container clusters list
gcloud artifacts repositories list
gh secret list --env production --repo $GITHUB_REPO
```

En CMD, remplacez `$GITHUB_REPO` par `%GITHUB_REPO%`. Attendu : cluster `RUNNING`, dépôt
`hello-gke` de format `DOCKER`, 6 secrets.

---

## Partie 5 : déclencher et suivre le déploiement

Deux façons de déclencher le workflow : pousser un commit sur `main`, ou utiliser le bouton manuel.

**Par un push (le cas normal)**

```powershell
git add .
git commit -m "Mon changement"
git push
```

**Manuellement, sans commit** (PowerShell et CMD identiques ; en CMD remplacez `$GITHUB_REPO` par `%GITHUB_REPO%`)

```powershell
gh workflow run "CD - Déploiement GKE" --repo $GITHUB_REPO
```

**Suivre l'exécution**

```powershell
gh run watch --repo $GITHUB_REPO
```

Ouvrir la page du run dans le navigateur :

```powershell
gh run view --web --repo $GITHUB_REPO
```

Le run doit être entièrement vert. L'URL de l'application est affichée dans le **résumé** du run et
sur l'environnement `production` du dépôt.

---

## Partie 6 : vérifier depuis le poste

**PowerShell**

```powershell
gcloud container clusters get-credentials $CLUSTER --location=$REGION --project=$PROJECT_ID
kubectl get deployment,pods,service -n hello-gke
$IP = kubectl get service hello-gke -n hello-gke -o jsonpath="{.status.loadBalancer.ingress[0].ip}"
Invoke-RestMethod "http://$IP/api/info"
Start-Process "http://$IP"
```

**CMD**

```bat
gcloud container clusters get-credentials %CLUSTER% --location=%REGION% --project=%PROJECT_ID%
kubectl get deployment,pods,service -n hello-gke
for /f "delims=" %i in ('kubectl get service hello-gke -n hello-gke -o jsonpath^="{.status.loadBalancer.ingress[0].ip}"') do set IP=%i
curl http://%IP%/api/info
start http://%IP%
```

Commandes utiles (identiques dans les deux terminaux) :

```powershell
kubectl logs -n hello-gke -l app=hello-gke --prefix
kubectl rollout history deployment/hello-gke -n hello-gke
kubectl rollout undo deployment/hello-gke -n hello-gke
kubectl get events -n hello-gke --sort-by=.lastTimestamp
```

---

## Partie 7 : dépannage spécifique à Windows

| Symptôme | Cause | Solution |
|---|---|---|
| *« l'exécution de scripts est désactivée sur ce système »* | stratégie d'exécution PowerShell | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, ou utiliser les lanceurs `scripts\*.cmd` |
| `gcloud` / `gh` « n'est pas reconnu » | terminal ouvert avant l'installation | fermer et rouvrir le terminal |
| Une commande sur plusieurs lignes est coupée | espace après le `` ` `` (PowerShell) ou le `^` (CMD) | supprimer l'espace en fin de ligne |
| `Le jeton '&&' n'est pas un séparateur d'instruction valide` | `&&` n'existe pas dans PowerShell 5.1 | séparer par `;`, ou utiliser PowerShell 7 (`winget install Microsoft.PowerShell`) |
| `%PROJECT_ID%` reste tel quel dans la commande | variable CMD non définie dans ce terminal | refaire les `set` de la partie 2 |
| `$PROJECT_ID` vide en CMD, `%PROJECT_ID%` littéral en PowerShell | syntaxe de l'autre terminal | voir le tableau de la partie 4 |
| `gke-gcloud-auth-plugin was not found` | plugin d'authentification kubectl absent | `gcloud components install gke-gcloud-auth-plugin` |
| Caractères accentués illisibles dans CMD | page de code de la console | `chcp 65001` avant de lancer les commandes |
| Job *Build, push et déploiement* toujours *skipped* | variable `GKE_DEPLOY_ENABLED` absente | `gh variable set GKE_DEPLOY_ENABLED --repo ... --body true` |
| Avertissement « Déploiement ignoré : secrets manquants » dans le run | secrets absents ou rangés au niveau du dépôt | `gh secret list --env production --repo ...`, refaire l'étape 6 |

Pour les erreurs côté Google Cloud ou Kubernetes (permissions, `ImagePullBackOff`...), voir la
[partie 7 du TP](TP.md#partie-7--dépannage).

---

## Partie 8 : tout supprimer

Le cluster et le load balancer sont facturés tant qu'ils existent.

**PowerShell**

```powershell
.\scripts\cleanup-gcp.ps1 -ProjectId $PROJECT_ID -GithubRepo $GITHUB_REPO
```

Pour supprimer aussi le projet entier (récupérable 30 jours avec `gcloud projects undelete`) :

```powershell
.\scripts\cleanup-gcp.ps1 -ProjectId $PROJECT_ID -GithubRepo $GITHUB_REPO -DeleteProject
```

**CMD**

```bat
scripts\cleanup-gcp.cmd -ProjectId %PROJECT_ID% -GithubRepo %GITHUB_REPO%
```

Le script demande de taper `oui` pour confirmer. Ajoutez `-Force` pour sauter la confirmation.

Avec `-GithubRepo`, le script désactive aussi le déploiement GKE (supprime la variable
`GKE_DEPLOY_ENABLED`) et efface les 6 secrets. Sans `-GithubRepo`, il ne touche qu'à Google Cloud :
pensez alors à désactiver le déploiement GKE vous-même, sinon le prochain push échouera à
l'authentification :

```powershell
gh variable delete GKE_DEPLOY_ENABLED --repo $GITHUB_REPO
```

**À la main** (PowerShell ; en CMD remplacez `$X` par `%X%` et `` ` `` par `^`)

```powershell
kubectl delete namespace hello-gke
gcloud container clusters delete $CLUSTER --location=$REGION --quiet
gcloud artifacts repositories delete hello-gke --location=$REGION --quiet
gcloud iam service-accounts delete "github-deployer@$PROJECT_ID.iam.gserviceaccount.com" --quiet
gcloud iam workload-identity-pools delete github-pool --location=global --quiet
gcloud projects delete $PROJECT_ID --quiet
```

Vérification finale :

```powershell
gcloud container clusters list --project=$PROJECT_ID
```

La commande ne doit plus rien renvoyer (ou indiquer que le projet est en cours de suppression).
