# FS25_Auftragsketten - install or update the mod on a player PC (Windows PowerShell, built-in tools only)
# Usage (PowerShell):  irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_Auftragsketten/main/install.ps1 | iex
# What it does: downloads FS25_Auftragsketten.zip from the newest release of this project, checks the
# SHA-256 against the release notes and copies the file into your Farming Simulator 25 mods folder.
# Nothing else is changed.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $repo = 'VitaCuraHUB/FS25_Auftragsketten'
    $name = 'FS25_Auftragsketten.zip'
    try {
        $profil = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'
        if (-not (Test-Path $profil)) { throw 'Landwirtschafts-Simulator 25 wurde auf diesem PC nicht gefunden (Ordner "My Games\FarmingSimulator2025" fehlt). Bitte das Spiel einmal starten.' }
        $modDir = Join-Path $profil 'mods'
        $gs = Join-Path $profil 'gameSettings.xml'
        if (Test-Path $gs) {
            try {
                [xml]$x = Get-Content $gs -Raw -Encoding UTF8
                $o = $x.SelectSingleNode('//modsDirectoryOverride')
                if ($o -ne $null -and $o.GetAttribute('active') -eq 'true' -and $o.GetAttribute('directory')) { $modDir = $o.GetAttribute('directory') }
            } catch { }
        }
        if (-not (Test-Path $modDir)) { New-Item -ItemType Directory -Path $modDir -Force | Out-Null }

        # /releases/latest gives exactly one release (the list endpoint is not unrolled by Windows PowerShell 5.1)
        $rel = Invoke-RestMethod -Uri ('https://api.github.com/repos/' + $repo + '/releases/latest') -UseBasicParsing
        if ($rel -eq $null) { throw 'Keine Version zum Herunterladen gefunden.' }
        $asset = $rel.assets | Where-Object { $_.name -eq $name } | Select-Object -First 1
        if ($asset -eq $null) { throw 'Die Datei fehlt in der neuesten Version.' }
        # expected SHA-256: GitHub's own asset digest, else the release notes ("SHA-256: <hash>", "SHA-256 <file>: <hash>", ...)
        $soll = $null
        if ([string]$asset.digest -match '^sha256:([0-9A-Fa-f]{64})$') { $soll = $Matches[1].ToUpper() }
        $m = [regex]::Match([string]$rel.body, 'SHA-?256[^0-9A-Fa-f]{0,80}([0-9A-Fa-f]{64})', 'IgnoreCase')
        if ($m.Success) {
            $notes = $m.Groups[1].Value.ToUpper()
            if ($soll -ne $null -and $soll -ne $notes) { throw 'Die Pruefsummen der neuesten Version passen nicht zusammen. Bitte Alex Bescheid geben.' }
            $soll = $notes
        }
        if ($soll -eq $null) { throw 'Die Pruefsumme fehlt in der neuesten Version. Bitte Alex Bescheid geben.' }

        $tmp = Join-Path $env:TEMP ('FS25_Auftragsketten-' + [guid]::NewGuid().ToString('N') + '.zip')
        $ist = $null
        foreach ($versuch in 1, 2) {
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $tmp -UseBasicParsing
            $ist = (Get-FileHash $tmp -Algorithm SHA256).Hash
            if ($ist -eq $soll) { break }
        }
        if ($ist -ne $soll) { Remove-Item $tmp -Force; throw 'Die heruntergeladene Datei ist beschaedigt (Pruefsumme stimmt nicht). Bitte spaeter noch einmal versuchen.' }
        $ziel = Join-Path $modDir $name
        Copy-Item $tmp $ziel -Force
        Remove-Item $tmp -Force
        Write-Host ''
        Write-Host ('Fertig: Auftragsketten ' + $rel.tag_name + ' ist installiert.') -ForegroundColor Green
        Write-Host ('Ordner: ' + $modDir)
        if (Get-Process FarmingSimulator2025Game -ErrorAction SilentlyContinue) { Write-Host 'Das Spiel laeuft gerade - bitte einmal beenden und neu starten.' -ForegroundColor Yellow }
    } catch {
        Write-Host ''
        Write-Host ('Das hat leider nicht geklappt: ' + $_.Exception.Message) -ForegroundColor Red
    }
}
