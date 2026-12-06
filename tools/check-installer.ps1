# Release check: runs install.ps1 for real against the newest release, but into a temporary
# test profile (the real mods folder of this PC is not touched). Fixed step after every release.
# Usage: .\tools\check-installer.ps1            (local install.ps1)
#        .\tools\check-installer.ps1 -Online    (install.ps1 from GitHub main, like the players)
param([switch]$Online)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($Online) {
    $code = [string](Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/VitaCuraHUB/FS25_Auftragsketten/main/install.ps1' -UseBasicParsing).Content
} else {
    $code = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\install.ps1'))
}
$profLine = "`$profil = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'"
if (-not $code.Contains($profLine)) { throw 'Profilzeile im Installer nicht gefunden - Pruefung anpassen.' }
$test = Join-Path $env:TEMP ('ak-installtest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $test | Out-Null
$code = $code.Replace($profLine, "`$profil = '$test'")
$out = & ([scriptblock]::Create($code)) *>&1 | Out-String
$zip = Join-Path $test 'mods\FS25_Auftragsketten.zip'
$rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/VitaCuraHUB/FS25_Auftragsketten/releases/latest' -UseBasicParsing
$asset = $rel.assets | Where-Object { $_.name -eq 'FS25_Auftragsketten.zip' } | Select-Object -First 1
$ok = $false
if (Test-Path $zip) {
    $ist = (Get-FileHash $zip -Algorithm SHA256).Hash
    $ok = ('sha256:' + $ist.ToLower()) -eq [string]$asset.digest
    "Installiert: $($rel.tag_name)  SHA-256 $ist"
}
Remove-Item $test -Recurse -Force
$out.Trim()
if ($ok) { 'INSTALLER OK' } else { 'INSTALLER FEHLER'; exit 1 }
