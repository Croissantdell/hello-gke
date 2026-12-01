#!/usr/bin/env bash
# =============================================================================
# Supprime tout ce que setup-gcp.sh a créé, pour arrêter la facturation.
#   PROJECT_ID=mon-projet ./scripts/cleanup-gcp.sh
# =============================================================================
set -euo pipefail

: "${PROJECT_ID:?Définissez PROJECT_ID}"
REGION="${REGION:-europe-west1}"
CLUSTER="${CLUSTER:-hello-gke-cluster}"
REPOSITORY="${REPOSITORY:-hello-gke}"
SA_NAME="${SA_NAME:-github-deployer}"
POOL="${POOL:-github-pool}"
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

gcloud config set project "$PROJECT_ID" >/dev/null

echo "Ressources qui vont être supprimées dans ${PROJECT_ID} :"
echo "  - cluster GKE         ${CLUSTER} (${REGION}) et son load balancer"
echo "  - dépôt d'images      ${REPOSITORY} (${REGION})"
echo "  - compte de service   ${SA_EMAIL}"
echo "  - pool d'identité     ${POOL}"
read -r -p "Confirmer la suppression ? (oui/non) " ANSWER
[ "$ANSWER" = "oui" ] || { echo "Annulé."; exit 0; }

# On supprime d'abord le namespace : cela libère l'IP du load balancer proprement.
if gcloud container clusters get-credentials "$CLUSTER" --location "$REGION" >/dev/null 2>&1; then
  kubectl delete namespace hello-gke --ignore-not-found --wait=true || true
fi

gcloud container clusters delete "$CLUSTER" --location "$REGION" --quiet || true
gcloud artifacts repositories delete "$REPOSITORY" --location "$REGION" --quiet || true
gcloud iam service-accounts delete "$SA_EMAIL" --quiet || true
# Un pool supprimé reste récupérable 30 jours (gcloud iam workload-identity-pools undelete).
gcloud iam workload-identity-pools delete "$POOL" --location=global --quiet || true

echo "Nettoyage terminé. Vérifiez la facturation : https://console.cloud.google.com/billing"
