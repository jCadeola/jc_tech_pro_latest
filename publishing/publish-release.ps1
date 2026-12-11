<#
.SYNOPSIS
  Publication universelle JC TECH PRO sur le dépôt central de distributions.
  Aucune référence à un dépôt source : l'application est décrite uniquement
  par le registre (apps.registry.json) et les paramètres d'appel.
.DESCRIPTION
  Crée une GitHub Release <préfixe-appli>vX.Y.Z sur le dépôt central,
  téléverse les assets de distribution autorisés, applique la rétention
  (3 dernières releases par application) et exécute la validation finale.
  Le README.md du dépôt central n'est jamais créé ni modifié : son SHA est
  relevé avant/après et toute différence bloque la publication.
  -DryRun : aucun appel mutatif, affiche le plan (création + rétention).
#>
param(
  [Parameter(Mandatory = $true)][string]$AppId,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string[]]$AssetPaths,
  [string]$Notes = "",
  [string]$RegistryPath = "",
  [string]$CentralRepo = "",
  [int]$KeepLast = 3,
  [switch]$DryRun
)

$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($RegistryPath)) { $RegistryPath = Join-Path $PSScriptRoot "apps.registry.json" }

function Assert-Ok([string]$Step) {
  if ($LASTEXITCODE -ne 0) { throw "Échec à l'étape : $Step (code $LASTEXITCODE)" }
}
function Get-GitHubToken {
  $credLines = "protocol=https`nhost=github.com`n`n" | & git credential fill
  $token = (($credLines | Where-Object { $_ -like 'password=*' }) -split '=', 2)[1]
  if ([string]::IsNullOrWhiteSpace($token)) {
    throw "Token GitHub introuvable via 'git credential fill'."
  }
  return $token
}
function Get-ReleaseBodyScanFailures([string]$Text, [string]$CentralRepo) {
  # Aucune référence à un dépôt source : toute URL github.com/<owner>/<repo>
  # autre que le dépôt central lui-même est refusée, ainsi que les mentions
  # de commit source.
  $failures = @()
  foreach ($m in [regex]::Matches($Text, 'github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)')) {
    $ref = "$($m.Groups[1].Value)/$($m.Groups[2].Value)"
    if ($ref -ne $CentralRepo) { $failures += "Référence dépôt source détectée : $ref" }
  }
  if ($Text -match '(?i)commit source|dépôt source|depot source') {
    $failures += "Mention de dépôt/commit source détectée dans les notes."
  }
  return $failures
}

# ---- Registre (découverte des applications) ----
$registry = Get-Content $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($CentralRepo)) { $CentralRepo = $registry.centralRepo }
if ($registry.keepLastPerApp) { $KeepLast = [int]$registry.keepLastPerApp }
$app = $registry.apps.$AppId
if (-not $app) { throw "Application '$AppId' absente du registre ($RegistryPath)." }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version invalide : $Version (format MAJEUR.MINEUR.CORRECTIF attendu)." }
$tag = "$($app.tagPrefix)$Version"

# ---- Contrôle des assets autorisés (aucun secret) ----
$forbiddenExtensions = @('.env', '.jks', '.keystore', '.pem', '.key', '.p12')
$expectedAssetNames = @()
foreach ($assetPath in $AssetPaths) {
  if (-not (Test-Path $assetPath)) { throw "Asset introuvable : $assetPath" }
  $name = Split-Path $assetPath -Leaf
  $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
  if ($forbiddenExtensions -contains $ext -or $name -like '.env*') {
    throw "Asset interdit (secret/clé) : $name"
  }
  $expectedAssetNames += $name
  if ($app.assetName -and $name -ne $app.assetName) {
    throw "Asset '$name' inattendu pour $AppId (attendu : $($app.assetName))."
  }
  if ($app.assetNamePatterns) {
    $patterns = $app.assetNamePatterns | ForEach-Object { $_ -replace '\{version\}', $Version }
    $matched = $false
    foreach ($p in $patterns) { if ($name -like $p) { $matched = $true } }
    if (-not $matched) { throw "Asset '$name' hors nomenclature de $AppId : $($app.assetNamePatterns -join ', ')" }
  }
}

$ghToken = Get-GitHubToken
$ghHeaders = @{
  Authorization          = "Bearer $ghToken"
  Accept                 = "application/vnd.github+json"
  "X-GitHub-Api-Version" = "2022-11-28"
}
$apiBase = "https://api.github.com/repos/$CentralRepo"

# ---- README : présence + empreinte (jamais créé/modifié par l'automatisation) ----
$readmeBefore = $null
try {
  $readmeObj = Invoke-RestMethod -Uri "$apiBase/contents/README.md" -Headers $ghHeaders
  $readmeBefore = $readmeObj.sha
} catch {
  throw "README.md du dépôt central absent ou illisible : création manuelle unique requise (l'automatisation ne le crée jamais)."
}
Write-Host "README central relevé (sha=$readmeBefore) — lecture seule."

# ---- Plan de rétention (par préfixe d'application uniquement) ----
$allReleases = Invoke-RestMethod -Uri "$apiBase/releases?per_page=100" -Headers $ghHeaders
$appReleases = @($allReleases | Where-Object { $_.tag_name -like "$($app.tagPrefix)*" } | Sort-Object created_at -Descending)
$plannedDeletions = @()
if (-not $DryRun) {
  # La nouvelle release comptera dans la rétention : on simule son ajout.
  $plannedDeletions = @($appReleases | Select-Object -Skip ($KeepLast - 1))
} else {
  $plannedDeletions = @($appReleases | Select-Object -Skip $KeepLast)
}
Write-Host "Application $AppId : releases existantes=$($appReleases.Count), tag=$tag, assets=$($expectedAssetNames -join ', ')"
foreach ($old in $plannedDeletions) {
  Write-Host "  Rétention : suppression prévue de $($old.tag_name) (au-delà des $KeepLast dernières)"
}

if ($DryRun) {
  Write-Host "[DRY-RUN] Aucune mutation. Validation des notes..."
  $scan = Get-ReleaseBodyScanFailures $Notes $CentralRepo
  if ($scan) { throw "Notes refusées : $($scan -join '; ')" }
  Write-Host "[DRY-RUN] OK : création de $tag + téléversement de $($AssetPaths.Count) asset(s) + rétention simulée."
  exit 0
}

# ---- Création de la release (curl : parsing JSON fiable) ----
$scan = Get-ReleaseBodyScanFailures $Notes $CentralRepo
if ($scan) { throw "Notes refusées : $($scan -join '; ')" }
$tmpJson = Join-Path $env:TEMP "jc-central-release.json"
$tmpResp = Join-Path $env:TEMP "jc-central-release.resp.json"
$bodyObj = @{ tag_name = $tag; name = "$AppId v$Version"; body = $Notes; draft = $false; prerelease = $false }
[System.IO.File]::WriteAllText($tmpJson, ($bodyObj | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
& curl.exe -s -f -X POST -H "Authorization: Bearer $ghToken" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" -H "Content-Type: application/json" --data-binary "@$tmpJson" -o $tmpResp "$apiBase/releases"
if ($LASTEXITCODE -ne 0) {
  $ghRelease = Invoke-RestMethod -Uri "$apiBase/releases/tags/$tag" -Headers $ghHeaders
  foreach ($existing in @($ghRelease.assets)) {
    Invoke-RestMethod -Method Delete -Uri "$apiBase/releases/assets/$($existing.id)" -Headers $ghHeaders | Out-Null
  }
} else {
  $ghRelease = Get-Content $tmpResp -Raw | ConvertFrom-Json
}
Remove-Item $tmpJson, $tmpResp -Force -ErrorAction SilentlyContinue

# ---- Téléversement des assets ----
$uploadBase = ($ghRelease.upload_url -split '\{')[0]
foreach ($assetPath in $AssetPaths) {
  $assetName = Split-Path $assetPath -Leaf
  & curl.exe -s -f -X POST -H "Authorization: Bearer $ghToken" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" -H "Content-Type: application/octet-stream" --data-binary "@$assetPath" "${uploadBase}?name=$assetName"
  Assert-Ok "Téléversement de $assetName"
}

# ---- Rétention : 3 dernières releases de CETTE application uniquement ----
foreach ($old in $plannedDeletions) {
  Write-Host "Rétention : suppression de $($old.tag_name)..." -ForegroundColor Yellow
  Invoke-RestMethod -Method Delete -Uri "$apiBase/releases/$($old.id)" -Headers $ghHeaders | Out-Null
  try {
    Invoke-RestMethod -Method Delete -Uri "$apiBase/git/refs/tags/$($old.tag_name)" -Headers $ghHeaders | Out-Null
  } catch {
    Write-Host "Tag $($old.tag_name) déjà absent (ignoré)." -ForegroundColor Yellow
  }
}

# ---- Validation finale (bloquante) ----
$failures = @()
$final = Invoke-RestMethod -Uri "$apiBase/releases/tags/$tag" -Headers $ghHeaders
if ($final.draft -or $final.prerelease) { $failures += "Release encore brouillon/pré-release." }
foreach ($assetPath in $AssetPaths) {
  $assetName = Split-Path $assetPath -Leaf
  $remote = $final.assets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
  if (-not $remote) { $failures += "Asset manquant : $assetName"; continue }
  $localSize = (Get-Item $assetPath).Length
  $localSha = (Get-FileHash $assetPath -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($remote.size -ne $localSize) { $failures += "Taille divergente pour $assetName." }
  if ($remote.digest -ne "sha256:$localSha") { $failures += "SHA-256 divergent pour $assetName." }
}
$readmeAfter = (Invoke-RestMethod -Uri "$apiBase/contents/README.md" -Headers $ghHeaders).sha
if ($readmeAfter -ne $readmeBefore) { $failures += "README.md modifié pendant la publication (interdit)." }
$afterAll = @((Invoke-RestMethod -Uri "$apiBase/releases?per_page=100" -Headers $ghHeaders) | Where-Object { $_.tag_name -like "$($app.tagPrefix)*" })
if ($afterAll.Count -gt $KeepLast) { $failures += "Rétention dépassée pour $AppId : $($afterAll.Count) releases." }

$ghToken = $null
if ($failures.Count -gt 0) {
  throw "VALIDATION FINALE ÉCHOUÉE : $($failures -join ' | ')"
}
Write-Host "VALIDATION FINALE OK — $AppId v$Version publié (tag $tag, $($AssetPaths.Count) asset(s), rétention $KeepLast/appli, README inchangé)." -ForegroundColor Green
