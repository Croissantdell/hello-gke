<#
.SYNOPSIS
    Prépare Google Cloud pour déployer hello-gke depuis GitHub Actions (version Windows PowerShell).

.DESCRIPTION
    Équivalent PowerShell de setup-gcp.sh. Le script :
      0. crée le projet et le relie à la facturation (si -BillingAccount est fourni et que le projet n'existe pas) ;
      1. active les API nécessaires ;
      2. crée un dépôt Docker dans Artifact Registry ;
      3. crée un cluster GKE Autopilot ;
      4. crée un compte de service "github-deployer" aux droits minimaux ;
      5. configure Workload Identity Federation (GitHub -> Google, sans clé JSON) ;
      6. enregistre les secrets de l'environnement GitHub "production".

    Il est idempotent : on peut le relancer, il saute ce qui existe déjà.
    Il ne modifie pas le projet gcloud par défaut du poste (chaque commande reçoit --project).

.EXAMPLE
    .\scripts\setup-gcp.ps1 -ProjectId mon-projet -GithubRepo mon-compte/hello-gke

.EXAMPLE
    # Crée aussi le projet et le relie au compte de facturation (gcloud billing accounts list)
    .\scripts\setup-gcp.ps1 -ProjectId hello-gke-tp-42 -GithubRepo mon-compte/hello-gke -BillingAccount 0123AB-4567CD-89EF01

.EXAMPLE
    # Simulation : affiche les commandes sans rien créer
    .\scripts\setup-gcp.ps1 -ProjectId mon-projet -GithubRepo mon-compte/hello-gke -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [Parameter(Mandatory = $true)][ValidatePattern('^[^/\s]+/[^/\s]+$')][string]$GithubRepo,
    [string]$Region = 'europe-west1',
    [string]$Cluster = 'hello-gke-cluster',
    [string]$Repository = 'hello-gke',
    [string]$ServiceAccountName = 'github-deployer',
    [string]$Pool = 'github-pool',
    [string]$Provider = 'github-provider',
    [string]$BillingAccount,
    [switch]$DryRun
)

# On ne met pas $ErrorActionPreference = 'Stop' : sous Windows PowerShell 5.1, gcloud écrit sa
# progression sur stderr, ce qui déclencherait de fausses erreurs. On teste $LASTEXITCODE à la place.
$ErrorActionPreference = 'Continue'

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host "==> $Text" -ForegroundColor Cyan
}

# Exécute une commande (gcloud, gh...) et arrête le script si elle échoue.
function Invoke-Cli {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Exe,
        [Parameter(Mandatory = $true, Position = 1)][string[]]$CliArgs,
        [switch]$Silent
    )
    $line = "$Exe $($CliArgs -join ' ')"
    if ($DryRun) {
        Write-Host "[simulation] $line" -ForegroundColor DarkGray
        return
    }
    if ($Silent) { & $Exe @CliArgs | Out-Null } else { & $Exe @CliArgs }
    if ($LASTEXITCODE -ne 0) { throw "Échec (code $LASTEXITCODE) : $line" }
}

# Renvoie $true si la commande réussit (sert à tester l'existence d'une ressource).
function Test-Cli {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Exe,
        [Parameter(Mandatory = $true, Position = 1)][string[]]$CliArgs
    )
    $null = & $Exe @CliArgs 2>&1
    return ($LASTEXITCODE -eq 0)
}

foreach ($tool in 'gcloud', 'gh') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "La commande '$tool' est introuvable. Voir docs/DEPLOIEMENT-WINDOWS.md, partie 0."
    }
}

$P = "--project=$ProjectId"
$SaEmail = "$ServiceAccountName@$ProjectId.iam.gserviceaccount.com"
if ($DryRun) { Write-Host 'MODE SIMULATION : aucune ressource ne sera créée.' -ForegroundColor Yellow }

# ---------------------------------------------------------------------------
Write-Step "0/6 Projet $ProjectId"
if (Test-Cli gcloud @('projects', 'describe', $ProjectId)) {
    Write-Host 'Projet existant.'
}
elseif ($BillingAccount) {
    Invoke-Cli gcloud @('projects', 'create', $ProjectId, '--name=hello-gke TP')
    Invoke-Cli gcloud @('billing', 'projects', 'link', $ProjectId, "--billing-account=$BillingAccount")
}
elseif (-not $DryRun) {
    throw "Le projet $ProjectId n'existe pas (ou vous n'y avez pas accès). Créez-le, ou relancez avec -BillingAccount <id> (gcloud billing accounts list)."
}

$ProjectNumber = '<NUMERO_DU_PROJET>'
if (-not $DryRun -or (Test-Cli gcloud @('projects', 'describe', $ProjectId))) {
    $ProjectNumber = (& gcloud projects describe $ProjectId '--format=value(projectNumber)').Trim()
}
Write-Host "Numéro du projet : $ProjectNumber"

# ---------------------------------------------------------------------------
Write-Step '1/6 Activation des API (1 à 2 minutes)'
Invoke-Cli gcloud @('services', 'enable',
    'container.googleapis.com',
    'artifactregistry.googleapis.com',
    'iam.googleapis.com',
    'iamcredentials.googleapis.com',
    'sts.googleapis.com',
    'cloudresourcemanager.googleapis.com',
    $P)

# ---------------------------------------------------------------------------
Write-Step "2/6 Dépôt Artifact Registry « $Repository » ($Region)"
if (Test-Cli gcloud @('artifacts', 'repositories', 'describe', $Repository, "--location=$Region", $P)) {
    Write-Host 'Déjà présent.'
}
else {
    Invoke-Cli gcloud @('artifacts', 'repositories', 'create', $Repository,
        '--repository-format=docker', "--location=$Region", '--description=Images du TP hello-gke', $P)
}

# ---------------------------------------------------------------------------
Write-Step "3/6 Cluster GKE Autopilot « $Cluster » (5 à 10 minutes la première fois)"
if (Test-Cli gcloud @('container', 'clusters', 'describe', $Cluster, "--location=$Region", $P)) {
    Write-Host 'Déjà présent.'
}
else {
    Invoke-Cli gcloud @('container', 'clusters', 'create-auto', $Cluster, "--location=$Region", $P)
}

# ---------------------------------------------------------------------------
Write-Step "4/6 Compte de service « $ServiceAccountName »"
if (Test-Cli gcloud @('iam', 'service-accounts', 'describe', $SaEmail, $P)) {
    Write-Host 'Déjà présent.'
}
else {
    Invoke-Cli gcloud @('iam', 'service-accounts', 'create', $ServiceAccountName,
        '--display-name=Deploiement GitHub Actions', $P)
}
# Moindre privilège : publier des images + déployer dans le cluster. Rien d'autre.
foreach ($role in 'roles/artifactregistry.writer', 'roles/container.developer') {
    Invoke-Cli -Silent gcloud @('projects', 'add-iam-policy-binding', $ProjectId,
        "--member=serviceAccount:$SaEmail", "--role=$role", '--condition=None')
    Write-Host "Rôle accordé : $role"
}

# ---------------------------------------------------------------------------
Write-Step '5/6 Workload Identity Federation'
if (Test-Cli gcloud @('iam', 'workload-identity-pools', 'describe', $Pool, '--location=global', $P)) {
    Write-Host 'Pool déjà présent.'
}
else {
    Invoke-Cli gcloud @('iam', 'workload-identity-pools', 'create', $Pool,
        '--location=global', '--display-name=GitHub Actions', $P)
}

if (Test-Cli gcloud @('iam', 'workload-identity-pools', 'providers', 'describe', $Provider,
        '--location=global', "--workload-identity-pool=$Pool", $P)) {
    Write-Host 'Fournisseur déjà présent.'
}
else {
    # La condition n'accepte que les jetons émis pour CE dépôt GitHub.
    Invoke-Cli gcloud @('iam', 'workload-identity-pools', 'providers', 'create-oidc', $Provider,
        '--location=global',
        "--workload-identity-pool=$Pool",
        '--display-name=GitHub OIDC',
        '--issuer-uri=https://token.actions.githubusercontent.com',
        '--attribute-mapping=google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref',
        "--attribute-condition=assertion.repository=='$GithubRepo'",
        $P)
}

# Autorise les workflows du dépôt à "emprunter l'identité" du compte de service.
Invoke-Cli -Silent gcloud @('iam', 'service-accounts', 'add-iam-policy-binding', $SaEmail,
    '--role=roles/iam.workloadIdentityUser',
    "--member=principalSet://iam.googleapis.com/projects/$ProjectNumber/locations/global/workloadIdentityPools/$Pool/attribute.repository/$GithubRepo",
    $P)
Write-Host "Le dépôt $GithubRepo peut utiliser $SaEmail."

$WifProvider = "projects/$ProjectNumber/locations/global/workloadIdentityPools/$Pool/providers/$Provider"

# ---------------------------------------------------------------------------
Write-Step '6/6 Secrets de l''environnement GitHub « production »'
$secrets = [ordered]@{
    GCP_PROJECT_ID      = $ProjectId
    GCP_REGION          = $Region
    GKE_CLUSTER         = $Cluster
    GAR_REPOSITORY      = $Repository
    WIF_PROVIDER        = $WifProvider
    WIF_SERVICE_ACCOUNT = $SaEmail
}
# L'environnement doit exister avant d'y ranger des secrets (PUT = créé s'il n'existe pas).
Invoke-Cli -Silent gh @('api', '--method', 'PUT', "repos/$GithubRepo/environments/production")
foreach ($name in $secrets.Keys) {
    Invoke-Cli gh @('secret', 'set', $name, '--env', 'production', '--repo', $GithubRepo, '--body', $secrets[$name])
}
# Interrupteur lu par deploy.yml : active le déploiement sur GKE.
Invoke-Cli gh @('variable', 'set', 'GKE_DEPLOY_ENABLED', '--repo', $GithubRepo, '--body', 'true')
Write-Host 'Déploiement GKE activé (variable GKE_DEPLOY_ENABLED=true).'

# ---------------------------------------------------------------------------
Write-Step 'Terminé'
Write-Host 'Prochaine étape : déclencher le déploiement'
Write-Host "  gh workflow run `"CD - Déploiement GKE`" --repo $GithubRepo"
Write-Host "  gh run watch --repo $GithubRepo"
Write-Host 'Pour piloter le cluster depuis ce poste :'
Write-Host "  gcloud container clusters get-credentials $Cluster --location=$Region --project=$ProjectId"
