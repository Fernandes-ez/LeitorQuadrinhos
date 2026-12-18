<#
.SYNOPSIS
  Incrementa o build_number no pubspec.yaml, gera o APK release,
  copia para G:\Meu Drive\Alexandria Comics e (opcionalmente) publica em app_versoes.

.EXAMPLE
  .\scripts\release_apk.ps1 -Notes "Zoom mais fluido e correções no PDF"
#>
param(
  [string]$DriveDir = "G:\Meu Drive\Alexandria Comics",
  [string]$Notes = "",
  [string]$Version = "",
  [switch]$Mandatory,
  [switch]$Universal,
  [switch]$SkipTests,
  [switch]$AutoTag,
  [string]$DownloadUrl = ""
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $repoRoot "app"
$pubspecPath = Join-Path $appDir "pubspec.yaml"
$envJsonPath = Join-Path $appDir ".env.json"
$flutterBin = "C:\Users\enzod\OneDrive\Imagens\flutter\bin\flutter.bat"

if (-not (Test-Path $pubspecPath)) { throw "pubspec.yaml não encontrado em $pubspecPath" }
if (-not (Test-Path $envJsonPath)) { throw ".env.json não encontrado em $envJsonPath" }

# 0. Gate de qualidade: rodar testes antes de incrementar versão
if (-not $SkipTests) {
  Push-Location $appDir
  try {
    & $flutterBin test --no-pub
    if ($LASTEXITCODE -ne 0) { throw "Testes falharam. Release abortado." }
  } finally {
    Pop-Location
  }
}

# 1. Ler e incrementar versão (patch) e build_number no pubspec.yaml
$pubspec = Get-Content $pubspecPath -Raw
if ($pubspec -notmatch "(?m)^version:\s*([0-9]+)\.([0-9]+)\.([0-9]+)\+([0-9]+)") {
  throw "Não foi possível localizar 'version: x.y.z+n' no pubspec.yaml"
}
$major = [int]$Matches[1]
$minor = [int]$Matches[2]
$patch = [int]$Matches[3]
$oldBuild = [int]$Matches[4]

$verName = if ($Version) { $Version } else { "$major.$minor.$($patch + 1)" }
$newBuild = $oldBuild + 1
$newVersionFull = "$verName+$newBuild"

$pubspecUpdated = [regex]::Replace(
  $pubspec,
  "(?m)^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+",
  "version: $newVersionFull"
)
Set-Content -Path $pubspecPath -Value $pubspecUpdated -NoNewline
Write-Host "Versão atualizada no pubspec.yaml: $newVersionFull" -ForegroundColor Cyan

# 2. Compilar APK release (arm64 por padrão para reduzir tamanho; use -Universal para todas as ABIs)
Push-Location $appDir
try {
  $buildArgs = @("build", "apk", "--release", "--dart-define-from-file=.env.json")
  if (-not $Universal) {
    $buildArgs += @("--target-platform", "android-arm64")
  }
  & $flutterBin @buildArgs
  if ($LASTEXITCODE -ne 0) { throw "Falha no flutter build apk." }
} finally {
  Pop-Location
}

$apkSource = Join-Path $appDir "build\app\outputs\flutter-apk\app-release.apk"
if (-not (Test-Path $apkSource)) { throw "APK não encontrado em $apkSource" }

# 3. Limpar APKs antigos e copiar o novo para G:\Meu Drive\Alexandria Comics
New-Item -ItemType Directory -Force -Path $DriveDir | Out-Null
Get-ChildItem -Path $DriveDir -Filter "*.apk" -File -ErrorAction SilentlyContinue | Remove-Item -Force
$versionedName = "AlexandriaComics-v$verName-b$newBuild.apk"
Copy-Item $apkSource (Join-Path $DriveDir $versionedName) -Force

Write-Host "`nAPK copiado para o Google Drive:" -ForegroundColor Green
Write-Host "  - $(Join-Path $DriveDir $versionedName)"

# 4. Publicar automaticamente em app_versoes se scripts/.release.json existir
$releaseJsonPath = Join-Path $PSScriptRoot ".release.json"
$envData = Get-Content $envJsonPath -Raw | ConvertFrom-Json
$relData = if (Test-Path $releaseJsonPath) { Get-Content $releaseJsonPath -Raw | ConvertFrom-Json } else { $null }
$targetUrl = if ($DownloadUrl) { $DownloadUrl } elseif ($relData -and $relData.PSObject.Properties["APK_DRIVE_URL"]) { $relData.APK_DRIVE_URL } else { "" }
$serviceKey = if ($relData -and $relData.PSObject.Properties["SUPABASE_SERVICE_ROLE_KEY"]) { $relData.SUPABASE_SERVICE_ROLE_KEY } else { "" }

if ($targetUrl -and $serviceKey) {
  $body = @{
    plataforma   = "android"
    versao       = $verName
    build_number = $newBuild
    download_url = $targetUrl
    notas        = $Notes
    obrigatoria  = [bool]$Mandatory
  } | ConvertTo-Json

  $headers = @{
    "apikey"       = $serviceKey
    "Content-Type" = "application/json"
    "Prefer"       = "return=minimal"
  }
  if ($serviceKey -like "eyJ*") {
    $headers["Authorization"] = "Bearer $serviceKey"
  }

  $utf8Body = [System.Text.Encoding]::UTF8.GetBytes($body)
  Invoke-RestMethod -Method Post -Uri "$($envData.SUPABASE_URL)/rest/v1/app_versoes" -Headers $headers -Body $utf8Body -ContentType "application/json; charset=utf-8" -UserAgent "AlexandriaRelease/1.0"
  Write-Host "Versão $verName (build $newBuild) publicada em app_versoes!" -ForegroundColor Green
} else {
  Write-Host "`nDica: para publicar o aviso no Supabase automaticamente também," -ForegroundColor Yellow
  Write-Host "crie scripts/.release.json com 'APK_DRIVE_URL' e 'SUPABASE_SERVICE_ROLE_KEY' (nunca no .env.json)."
  Write-Host "Ou publique manualmente no Painel Admin -> Versão: $verName | Build: $newBuild"
}

if ($AutoTag) {
  Push-Location $repoRoot
  try {
    git add app/pubspec.yaml
    git commit -m "chore(release): v$verName+$newBuild"
    git tag "v$verName"
    Write-Host "Commit e tag v$verName criados! Rode 'git push --follow-tags' para enviar." -ForegroundColor Cyan
  } finally {
    Pop-Location
  }
}
