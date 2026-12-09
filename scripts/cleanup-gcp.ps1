<#
.SYNOPSIS
    Supprime tout ce que setup-gcp.ps1 a créé, pour arrêter la facturation (version Windows PowerShell).

.EXAMPLE
    .\scripts\cleanup-gcp.ps1 -ProjectId mon-projet -GithubRepo mon-compte/hello-gke

.EXAMPLE
    # Supprime en plus le projet entier (récupérable 30 jours avec : gcloud projects undelete <id>)
    .\scripts\cleanup-gcp.ps1 -ProjectId hello-gke-tp-42 -GithubRepo mon-compte/hello-gke -DeleteProject

.EXAMPLE
    # Sans demande de confirmation
    .\scripts\cleanup-gcp.ps1 -ProjectId mon-projet -Force
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [string]$GithubRepo,
    [string]$Region = 'europe-west1',
    [string]$Cluster = 'hello-gke-cluster',
    [string]$Repository = 'hello-gke',
    [string]$ServiceAccountName = 'github-deployer',
    [string]$Pool = 'github-pool',
    [switch]$DeleteProject,
    [switch]$Force
)

$ErrorActionPreference = 'Continue'
$P = "--project=$ProjectId"
$SaEmail = "$ServiceAccountName@$ProjectId.iam.gserviceaccount.com"

Write-Host "Ressources qui vont être supprimées dans $ProjectId :" -ForegroundColor Yellow
Write-Host "  - cluster GKE         $Cluster ($Region) et son load balancer"
Write-Host "  - dépôt d'images      $Repository ($Region)"
Write-Host "  - compte de service   $SaEmail"
Write-Host "  - pool d'identité     $Pool"
if ($GithubRepo) { Write-Host "  - secrets GitHub      environnement production de $GithubRepo" }
if ($DeleteProject) { Write-Host "  - LE PROJET ENTIER    $ProjectId" }

if (-not $Force) {
    $answer = Read-Host 'Confirmer la suppression ? (oui/non)'
    if ($answer -ne 'oui') { Write-Host 'Annulé.'; return }
}

function Invoke-Quiet([string]$Label, [string]$Exe, [string[]]$CliArgs) {
    Write-Host "--> $Label" -ForegroundColor Cyan
    & $Exe @CliArgs
    if ($LASTEXITCODE -ne 0) { Write-Host "    (ignoré : déjà supprimé ou introuvable)" -ForegroundColor DarkGray }
}

# On supprime d'abord le namespace : cela libère proprement l'IP du load balancer.
& gcloud container clusters get-credentials $Cluster "--location=$Region" $P 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) {
    Invoke-Quiet 'Namespace hello-gke' kubectl @('delete', 'namespace', 'hello-gke', '--ignore-not-found', '--wait=true', '--timeout=180s')
}

Invoke-Quiet 'Cluster GKE (plusieurs minutes)' gcloud @('container', 'clusters', 'delete', $Cluster, "--location=$Region", $P, '--quiet')
Invoke-Quiet 'Dépôt Artifact Registry' gcloud @('artifacts', 'repositories', 'delete', $Repository, "--location=$Region", $P, '--quiet')
Invoke-Quiet 'Compte de service' gcloud @('iam', 'service-accounts', 'delete', $SaEmail, $P, '--quiet')
# Un pool supprimé reste récupérable 30 jours (gcloud iam workload-identity-pools undelete).
Invoke-Quiet 'Pool Workload Identity' gcloud @('iam', 'workload-identity-pools', 'delete', $Pool, '--location=global', $P, '--quiet')

if ($GithubRepo) {
    # Désactive d'abord le déploiement GKE : les prochains push resteront verts (CI + test kind).
    Invoke-Quiet 'Variable GKE_DEPLOY_ENABLED' gh @('variable', 'delete', 'GKE_DEPLOY_ENABLED', '--repo', $GithubRepo)
    foreach ($name in 'GCP_PROJECT_ID', 'GCP_REGION', 'GKE_CLUSTER', 'GAR_REPOSITORY', 'WIF_PROVIDER', 'WIF_SERVICE_ACCOUNT') {
        Invoke-Quiet "Secret $name" gh @('secret', 'delete', $name, '--env', 'production', '--repo', $GithubRepo)
    }
}

if ($DeleteProject) {
    Invoke-Quiet "Projet $ProjectId" gcloud @('projects', 'delete', $ProjectId, '--quiet')
}

Write-Host ''
Write-Host 'Nettoyage terminé. Vérifiez la facturation : https://console.cloud.google.com/billing' -ForegroundColor Green
