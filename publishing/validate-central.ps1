<#
.SYNOPSIS
  Validation lecture seule du dépôt central JC TECH PRO (aucune mutation).
  Applique la règle de validation finale : métadonnées, arbre autorisé,
  empreinte README, releases par application (découverte par préfixe),
  assets et digests, absence de références aux dépôts sources,
  URL stables des applications du registre.
#>
param(
  [string]$RegistryPath = (Join-Path $PSScriptRoot "apps.registry.json"),
  [string]$CentralRepo = ""
)
$ErrorActionPreference = "Stop"
$failures = @()
$warnings = @()

$registry = Get-Content $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($CentralRepo)) { $CentralRepo = $registry.centralRepo }
$keepLast = if ($registry.keepLastPerApp) { [int]$registry.keepLastPerApp } else { 3 }

$credLines = "protocol=https`nhost=github.com`n`n" | & git credential fill
$token = (($credLines | Where-Object { $_ -like 'password=*' }) -split '=', 2)[1]
if ([string]::IsNullOrWhiteSpace($token)) { throw "Token GitHub introuvable via 'git credential fill'." }
$h = @{ Authorization = "Bearer $token"; Accept = "application/vnd.github+json"; "X-GitHub-Api-Version" = "2022-11-28" }
$apiBase = "https://api.github.com/repos/$CentralRepo"

# 1) Métadonnées du dépôt
$repo = Invoke-RestMethod -Uri "https://api.github.com/repos/$CentralRepo" -Headers $h
if ([string]::IsNullOrWhiteSpace($repo.description)) { $warnings += "Dépôt sans description." }
if ([string]::IsNullOrWhiteSpace($repo.homepage)) { $warnings += "Dépôt sans page d'accueil (homepage)." }
Write-Host "Dépôt $CentralRepo : privé=$($repo.private) branche=$($repo.default_branch) description='$($repo.description)' homepage='$($repo.homepage)' topics=$($repo.topics -join ',')"

# 2) Arbre autorisé + README présent (jamais exigé d'être créé par l'outillage)
$tree = Invoke-RestMethod -Uri "$apiBase/git/trees/$($repo.default_branch)?recursive=1" -Headers $h
$allowedPaths = @("README.md", "publishing/apps.registry.json", "publishing/publish-release.ps1", "publishing/validate-central.ps1", "publishing/README-RULES.md")
$readmeFound = $false
foreach ($entry in $tree.tree) {
  if ($entry.type -ne 'blob') { continue }
  if ($entry.path -eq "README.md") { $readmeFound = $true }
  if ($allowedPaths -notcontains $entry.path) {
    $failures += "Fichier non autorisé dans l'arbre central : $($entry.path)"
  }
}
if (-not $readmeFound) { $failures += "README.md absent du dépôt central." }
try {
  $readme = Invoke-RestMethod -Uri "$apiBase/contents/README.md" -Headers $h
  Write-Host "README présent (sha=$($readme.sha), taille=$($readme.size)) — contenu préservé, jamais modifié par l'automatisation."
} catch {
  $failures += "README.md illisible via l'API."
}

# 3) Découverte des applications par préfixe de tag + contrôle des releases
$releases = Invoke-RestMethod -Uri "$apiBase/releases?per_page=100" -Headers $h
$byPrefix = @{}
foreach ($rel in $releases) {
  $tagMatch = [regex]::Match($rel.tag_name, '^(?<prefix>.+)-v\d+\.\d+\.\d+$')
  if (-not $tagMatch.Success) {
    $failures += "Tag hors convention : $($rel.tag_name)"
    continue
  }
  $prefix = $tagMatch.Groups['prefix'].Value
  if (-not $byPrefix.ContainsKey($prefix)) { $byPrefix[$prefix] = @() }
  $byPrefix[$prefix] += $rel
  if ($rel.draft -or $rel.prerelease) { $failures += "Release non publique : $($rel.tag_name)" }
  $bodyText = "$($rel.name)`n$($rel.body)"
  foreach ($m in [regex]::Matches($bodyText, 'github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)')) {
    $ref = "$($m.Groups[1].Value)/$($m.Groups[2].Value)"
    if ($ref -ne $CentralRepo) { $failures += "Référence dépôt source dans $($rel.tag_name) : $ref" }
  }
  if ($bodyText -match '(?i)commit source|dépôt source|depot source') {
    $failures += "Mention de dépôt/commit source dans $($rel.tag_name)"
  }
  foreach ($asset in $rel.assets) {
    if ($asset.state -ne 'uploaded') { $failures += "Asset non terminé : $($rel.tag_name)/$($asset.name)" }
    if (-not $asset.digest) { $failures += "Asset sans digest SHA-256 : $($rel.tag_name)/$($asset.name)" }
    $forbidden = @('.env', '.jks', '.keystore', '.pem', '.key', '.p12')
    $ext = [System.IO.Path]::GetExtension($asset.name).ToLowerInvariant()
    if ($forbidden -contains $ext -or $asset.name -like '.env*') {
      $failures += "Asset interdit (secret/clé) : $($rel.tag_name)/$($asset.name)"
    }
  }
}
foreach ($prefix in $byPrefix.Keys) {
  $count = $byPrefix[$prefix].Count
  $status = if ($count -le $keepLast) { "OK" } else { "TROP DE RELEASES" }
  if ($count -gt $keepLast) { $failures += "Rétention dépassée pour $prefix : $count > $keepLast" }
  Write-Host "Application préfixe '$prefix' : $count release(s) (limite $keepLast) [$status]"
  $byPrefix[$prefix] | Sort-Object created_at -Descending | ForEach-Object {
    Write-Host "  $($_.tag_name) assets=$($_.assets.Count)"
  }
}

# 4) Registre vs découvertes + URLs stables
foreach ($appId in $registry.apps.PSObject.Properties.Name) {
  $app = $registry.apps.$AppId
  $appPrefixKey = ($app.tagPrefix -replace '-v$', '')
  if (-not $byPrefix.ContainsKey($appPrefixKey)) {
    $warnings += "Application du registre sans release découverte : $appId"
  }
  if ($app.stableUrl) {
    $head = & curl.exe -s -o NUL -w "%{http_code}" -I -L --max-time 30 $app.stableUrl
    if ($head -ne '200') { $failures += "URL stable $appId non fonctionnelle (HTTP $head) : $($app.stableUrl)" }
    else { Write-Host "URL stable $appId : HTTP 200 ($($app.stableUrl))" }
  }
}

Write-Host ""
foreach ($w in $warnings) { Write-Host "AVERTISSEMENT : $w" -ForegroundColor Yellow }
if ($failures.Count -gt 0) {
  foreach ($f in $failures) { Write-Host "ÉCHEC : $f" -ForegroundColor Red }
  Write-Host "VALIDATION CENTRALE : ÉCHEC ($($failures.Count) problème(s))" -ForegroundColor Red
  exit 1
}
Write-Host "VALIDATION CENTRALE : OK" -ForegroundColor Green
exit 0
