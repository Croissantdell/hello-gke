#!/usr/bin/env bash
# =============================================================================
# Prépare Google Cloud pour le déploiement depuis GitHub Actions.
#
#   1. active les API nécessaires ;
#   2. crée un dépôt Docker dans Artifact Registry ;
#   3. crée un cluster GKE Autopilot ;
#   4. crée un compte de service "github-deployer" aux droits minimaux ;
#   5. configure Workload Identity Federation (GitHub -> Google, sans clé JSON) ;
#   6. enregistre les secrets de l'environnement GitHub "production" (si la CLI gh est installée).
#
# Utilisation (Cloud Shell, Linux, macOS ou Git Bash sous Windows) :
#   PROJECT_ID=mon-projet GITHUB_REPO=mon-compte/mon-depot ./scripts/setup-gcp.sh
#
# Le script est idempotent : on peut le relancer sans risque, il saute ce qui existe déjà.
# =============================================================================
set -euo pipefail

: "${PROJECT_ID:?Définissez PROJECT_ID (ex. PROJECT_ID=mon-projet)}"
: "${GITHUB_REPO:?Définissez GITHUB_REPO (ex. GITHUB_REPO=mon-compte/hello-gke)}"
REGION="${REGION:-europe-west1}"
CLUSTER="${CLUSTER:-hello-gke-cluster}"
REPOSITORY="${REPOSITORY:-hello-gke}"
SA_NAME="${SA_NAME:-github-deployer}"
POOL="${POOL:-github-pool}"
PROVIDER="${PROVIDER:-github-provider}"

SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

step "Projet ${PROJECT_ID}"
gcloud config set project "$PROJECT_ID" >/dev/null
PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
echo "Numéro du projet : ${PROJECT_NUMBER}"

step "1/6 Activation des API"
gcloud services enable \
  container.googleapis.com \
  artifactregistry.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  sts.googleapis.com \
  cloudresourcemanager.googleapis.com

step "2/6 Dépôt Artifact Registry « ${REPOSITORY} » (${REGION})"
if gcloud artifacts repositories describe "$REPOSITORY" --location "$REGION" >/dev/null 2>&1; then
  echo "Déjà présent."
else
  gcloud artifacts repositories create "$REPOSITORY" \
    --repository-format=docker \
    --location="$REGION" \
    --description="Images du TP hello-gke"
fi

step "3/6 Cluster GKE Autopilot « ${CLUSTER} » (5 à 10 minutes la première fois)"
if gcloud container clusters describe "$CLUSTER" --location "$REGION" >/dev/null 2>&1; then
  echo "Déjà présent."
else
  gcloud container clusters create-auto "$CLUSTER" --location "$REGION"
fi

step "4/6 Compte de service « ${SA_NAME} »"
if gcloud iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1; then
  echo "Déjà présent."
else
  gcloud iam service-accounts create "$SA_NAME" --display-name="Déploiement GitHub Actions"
fi
# Moindre privilège : publier des images + déployer dans le cluster. Rien d'autre.
for ROLE in roles/artifactregistry.writer roles/container.developer; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" --role="$ROLE" --condition=None >/dev/null
  echo "Rôle accordé : ${ROLE}"
done

step "5/6 Workload Identity Federation"
if gcloud iam workload-identity-pools describe "$POOL" --location=global >/dev/null 2>&1; then
  echo "Pool déjà présent."
else
  gcloud iam workload-identity-pools create "$POOL" \
    --location=global --display-name="GitHub Actions"
fi

if gcloud iam workload-identity-pools providers describe "$PROVIDER" \
     --location=global --workload-identity-pool="$POOL" >/dev/null 2>&1; then
  echo "Fournisseur déjà présent."
else
  # La condition n'accepte que les jetons émis pour CE dépôt GitHub.
  gcloud iam workload-identity-pools providers create-oidc "$PROVIDER" \
    --location=global \
    --workload-identity-pool="$POOL" \
    --display-name="GitHub OIDC" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref" \
    --attribute-condition="assertion.repository=='${GITHUB_REPO}'"
fi

# Autorise les workflows du dépôt à "emprunter l'identité" du compte de service.
gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL}/attribute.repository/${GITHUB_REPO}" \
  >/dev/null
echo "Le dépôt ${GITHUB_REPO} peut utiliser ${SA_EMAIL}."

WIF_PROVIDER="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL}/providers/${PROVIDER}"

step "6/6 Secrets de l'environnement GitHub « production »"
SECRETS=(
  "GCP_PROJECT_ID=${PROJECT_ID}"
  "GCP_REGION=${REGION}"
  "GKE_CLUSTER=${CLUSTER}"
  "GAR_REPOSITORY=${REPOSITORY}"
  "WIF_PROVIDER=${WIF_PROVIDER}"
  "WIF_SERVICE_ACCOUNT=${SA_EMAIL}"
)
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  # L'environnement doit exister avant d'y ranger des secrets (PUT = créé s'il n'existe pas).
  gh api --method PUT "repos/${GITHUB_REPO}/environments/production" >/dev/null
  for KV in "${SECRETS[@]}"; do
    # Valeur passée sur l'entrée standard : elle n'apparaît ni dans l'historique ni dans "ps".
    printf '%s' "${KV#*=}" | gh secret set "${KV%%=*}" --env production --repo "$GITHUB_REPO"
  done
  # Interrupteur lu par deploy.yml : active le déploiement sur GKE.
  gh variable set GKE_DEPLOY_ENABLED --repo "$GITHUB_REPO" --body true
  echo "Déploiement GKE activé (variable GKE_DEPLOY_ENABLED=true)."
else
  echo "CLI gh absente ou non connectée. Ajoutez ces secrets à la main dans"
  echo "GitHub > Settings > Environments > production > Environment secrets :"
  for KV in "${SECRETS[@]}"; do
    echo "  ${KV%%=*} = ${KV#*=}"
  done
  echo "Puis la variable de dépôt (Settings > Secrets and variables > Actions > Variables) :"
  echo "  GKE_DEPLOY_ENABLED = true"
fi

step "Terminé"
echo "Prochaine étape : git push sur la branche main, puis suivez l'onglet Actions du dépôt."
echo "Pour piloter le cluster depuis votre poste :"
echo "  gcloud container clusters get-credentials ${CLUSTER} --location ${REGION}"
