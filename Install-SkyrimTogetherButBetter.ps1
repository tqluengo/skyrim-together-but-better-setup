#Requires -Version 5.1
<#
.SYNOPSIS
  Instala Skyrim Together Reborn + Address Library + add-on But Better (v1.4.3) de forma idempotente.
.NOTES
  - Si Address Library / Reborn / But Better ya estan completos, no los vuelve a extraer.
  - Puede coexistir con el cliente oficial: Reborn se lanza con SkyrimTogether.exe;
    But Better con SkyrimTogetherButBetter.exe (protocolo incompatible entre si).
  - Los mods son de Nexus Mods; redistribuirlos puede vulnerar sus terminos.
#>

$ErrorActionPreference = 'Stop'

$ExpectedBbVersion = '1.4.3'
# 3 horas reales con uTimeScale=20 del server => 3 * 20 = 60 horas de juego
$RespawnGameHours = 60
$script:LogPath = $null

function Initialize-InstallerLog {
    param([string]$ScriptDir)
    $logsDir = Join-Path $ScriptDir 'logs'
    if (-not (Test-Path -LiteralPath $logsDir)) {
        [System.IO.Directory]::CreateDirectory($logsDir) | Out-Null
    }
    $script:LogPath = Join-Path $logsDir ('install-log-{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $header = @(
        ("[{0}] === Log instalador Skyrim Together But Better v{1} ===" -f (Get-Date -Format 'HH:mm:ss'), $ExpectedBbVersion),
        ("[{0}] Carpeta instalador: {1}" -f (Get-Date -Format 'HH:mm:ss'), $ScriptDir),
        ("[{0}] Usuario: {1}" -f (Get-Date -Format 'HH:mm:ss'), $env:USERNAME),
        ("[{0}] Equipo: {1}" -f (Get-Date -Format 'HH:mm:ss'), $env:COMPUTERNAME),
        ("[{0}] PowerShell: {1}" -f (Get-Date -Format 'HH:mm:ss'), $PSVersionTable.PSVersion.ToString())
    )
    Set-Content -LiteralPath $script:LogPath -Value $header -Encoding UTF8
}

function Write-Log {
    param([string]$Message)
    $ts = Get-Date -Format 'HH:mm:ss'
    $line = "[$ts] $Message"
    Write-Host $line
    if ($script:LogPath) {
        try {
            Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
        }
        catch {
            # no bloquear la instalacion si falla el log
        }
    }
}

function Show-LogHintForAdmins {
    if (-not $script:LogPath) { return }
    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Host ' Si hay un error, envia este log a los admins del servidor:' -ForegroundColor Yellow
    Write-Host (" {0}" -f $script:LogPath) -ForegroundColor Yellow
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Log ("Log guardado en: {0}" -f $script:LogPath)
}

function Test-IsAdministrator {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-PathLooksLikeProgramFiles {
    param([string]$Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    $pf = [Environment]::GetFolderPath('ProgramFiles')
    $pf86 = ${env:ProgramFiles(x86)}
    if ($pf -and $full.StartsWith($pf, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($pf86 -and $full.StartsWith($pf86, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $false
}

function Get-SteamLibraryRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $candidates = @()

    foreach ($regPath in @(
            'HKCU:\SOFTWARE\Valve\Steam',
            'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam',
            'HKLM:\SOFTWARE\Valve\Steam'
        )) {
        if (Test-Path -LiteralPath $regPath) {
            $props = Get-ItemProperty -LiteralPath $regPath
            foreach ($name in @('SteamPath', 'InstallPath')) {
                $val = $props.$name
                if ($val) { $candidates += $val }
            }
        }
    }

    foreach ($c in $candidates) {
        $normalized = $c -replace '/', '\'
        if ($normalized -and (Test-Path -LiteralPath $normalized)) {
            if (-not $roots.Contains($normalized)) { [void]$roots.Add($normalized) }
        }
    }

    foreach ($steamRoot in @($roots.ToArray())) {
        $vdf = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
        if (-not (Test-Path -LiteralPath $vdf)) { continue }
        $content = Get-Content -LiteralPath $vdf -Raw
        foreach ($m in [regex]::Matches($content, '"path"\s+"([^"]+)"')) {
            $lib = ($m.Groups[1].Value -replace '\\\\', '\')
            if ($lib -and (Test-Path -LiteralPath $lib) -and -not $roots.Contains($lib)) {
                [void]$roots.Add($lib)
            }
        }
    }

    return $roots
}

function Find-SkyrimSE {
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($root in Get-SteamLibraryRoots) {
        $game = Join-Path $root 'steamapps\common\Skyrim Special Edition'
        $exe = Join-Path $game 'SkyrimSE.exe'
        if (-not (Test-Path -LiteralPath $exe)) { continue }
        $full = (Get-Item -LiteralPath $game).FullName
        $exists = $false
        foreach ($f in $found) {
            if ([string]::Equals($f, $full, [StringComparison]::OrdinalIgnoreCase)) {
                $exists = $true
                break
            }
        }
        if (-not $exists) { [void]$found.Add($full) }
    }
    return $found
}

function Resolve-ModZip {
    param(
        [string]$ScriptDir,
        [string[]]$Patterns
    )

    $searchDirs = @(
        (Join-Path $ScriptDir 'mods'),
        $ScriptDir
    )

    foreach ($dir in $searchDirs) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($pattern in $Patterns) {
            $hit = Get-ChildItem -LiteralPath $dir -Filter $pattern -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    return $null
}

function Test-WriteAccess {
    param([string]$Path)
    try {
        $probe = Join-Path $Path ('.st_write_test_' + [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force
        return $true
    }
    catch {
        return $false
    }
}

function Test-AllFilesPresent {
    param([string[]]$Paths)
    foreach ($p in $Paths) {
        if (-not (Test-Path -LiteralPath $p)) { return $false }
    }
    return $true
}

function Test-AddressLibraryInstalled {
    param([string]$DataPath)
    $markers = @(
        (Join-Path $DataPath 'SKSE\Plugins\versionlib-1-7-104-0.bin'),
        (Join-Path $DataPath 'SKSE\Plugins\versionlib-1-6-1170-0.bin')
    )
    foreach ($m in $markers) {
        if (Test-Path -LiteralPath $m) { return $true }
    }
    return $false
}

function Test-RebornInstalled {
    param([string]$DataPath)
    $markers = @(
        (Join-Path $DataPath 'SkyrimTogetherReborn\SkyrimTogether.exe'),
        (Join-Path $DataPath 'SkyrimTogether.esp'),
        (Join-Path $DataPath 'SkyrimTogetherQuestPatches.esp')
    )
    return (Test-AllFilesPresent -Paths $markers)
}

function Test-ButBetterInstalled {
    param([string]$DataPath)
    $st = Join-Path $DataPath 'SkyrimTogetherReborn'
    $markers = @(
        (Join-Path $st 'SkyrimTogetherButBetter.exe'),
        (Join-Path $st 'TPProcessButBetter.exe'),
        (Join-Path $st 'EarlyLoadButBetter.dll'),
        (Join-Path $st 'STServerButBetter.dll'),
        (Join-Path $st 'UIButBetter\index.html'),
        (Join-Path $st 'UIButBetter\main.js')
    )
    return (Test-AllFilesPresent -Paths $markers)
}

function Expand-ZipToData {
    param(
        [string]$ZipPath,
        [string]$DataPath,
        [string]$Label
    )

    Write-Log "Extrayendo $Label..."
    Write-Log "  Origen: $ZipPath"
    Write-Log "  Destino: $DataPath"
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $DataPath -Force
    Write-Log "OK: $Label extraido."
}

function Install-ButBetterAddon {
    param(
        [string]$ZipPath,
        [string]$DataPath
    )

    Write-Log 'Extrayendo Skyrim Together But Better (add-on)...'
    Write-Log "  Origen: $ZipPath"

    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('stbb_install_' + [guid]::NewGuid().ToString('N'))
    [System.IO.Directory]::CreateDirectory($tempRoot) | Out-Null
    try {
        Expand-Archive -LiteralPath $ZipPath -DestinationPath $tempRoot -Force

        $srcFolder = Join-Path $tempRoot 'SkyrimTogetherReborn'
        if (-not (Test-Path -LiteralPath $srcFolder)) {
            $hit = Get-ChildItem -LiteralPath $tempRoot -Directory -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'SkyrimTogetherReborn' } |
                Select-Object -First 1
            if ($hit) { $srcFolder = $hit.FullName }
        }
        if (-not (Test-Path -LiteralPath $srcFolder)) {
            throw "El zip de But Better no contiene la carpeta SkyrimTogetherReborn."
        }

        $destFolder = Join-Path $DataPath 'SkyrimTogetherReborn'
        if (-not (Test-Path -LiteralPath $destFolder)) {
            [System.IO.Directory]::CreateDirectory($destFolder) | Out-Null
        }

        Write-Log "  Destino: $destFolder"
        $srcItems = @(Get-ChildItem -LiteralPath $srcFolder -Force)
        if ($srcItems.Count -eq 0) {
            throw 'La carpeta SkyrimTogetherReborn del add-on esta vacia tras extraer el zip.'
        }
        foreach ($item in $srcItems) {
            Write-Log ("  Copiando: {0}" -f $item.Name)
            Copy-Item -LiteralPath $item.FullName -Destination $destFolder -Recurse -Force
        }

        $required = @(
            (Join-Path $destFolder 'SkyrimTogetherButBetter.exe'),
            (Join-Path $destFolder 'TPProcessButBetter.exe'),
            (Join-Path $destFolder 'EarlyLoadButBetter.dll'),
            (Join-Path $destFolder 'UIButBetter\index.html')
        )
        foreach ($req in $required) {
            if (-not (Test-Path -LiteralPath $req)) {
                throw "Tras copiar But Better falta el fichero: $req"
            }
        }
        Write-Log 'OK: But Better add-on instalado (sin tocar ficheros oficiales de Reborn).'
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Set-IniKeyValue {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Section,
        [string]$Key,
        [string]$Value
    )

    $sectionHeader = '[' + $Section + ']'
    $sectionIdx = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i].Trim() -eq $sectionHeader) {
            $sectionIdx = $i
            break
        }
    }

    if ($sectionIdx -lt 0) {
        if ($Lines.Count -gt 0 -and $Lines[$Lines.Count - 1].Trim() -ne '') {
            [void]$Lines.Add('')
        }
        [void]$Lines.Add($sectionHeader)
        [void]$Lines.Add("$Key=$Value")
        return $true
    }

    $insertAt = $sectionIdx + 1
    for ($i = $sectionIdx + 1; $i -lt $Lines.Count; $i++) {
        $trim = $Lines[$i].Trim()
        if ($trim.StartsWith('[') -and $trim.EndsWith(']')) {
            $insertAt = $i
            break
        }
        if ($trim -match ('^' + [regex]::Escape($Key) + '\s*=')) {
            $newLine = "$Key=$Value"
            if ($Lines[$i] -eq $newLine) {
                return $false
            }
            $Lines[$i] = $newLine
            return $true
        }
        $insertAt = $i + 1
    }

    $Lines.Insert($insertAt, "$Key=$Value")
    return $true
}

function Ensure-SkyrimRespawnIni {
    param([int]$GameHours)

    $docs = [Environment]::GetFolderPath('MyDocuments')
    $iniDir = Join-Path $docs 'My Games\Skyrim Special Edition'
    $iniPath = Join-Path $iniDir 'Skyrim.ini'

    Write-Log ("Skyrim.ini (respawn): {0}" -f $iniPath)
    Write-Log ("  Objetivo: {0} h de juego (~3 h reales con uTimeScale=20)" -f $GameHours)

    if (-not (Test-Path -LiteralPath $iniDir)) {
        [System.IO.Directory]::CreateDirectory($iniDir) | Out-Null
        Write-Log "  Creada carpeta: $iniDir"
    }

    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $iniPath) {
        foreach ($line in @(Get-Content -LiteralPath $iniPath)) {
            [void]$lines.Add($line)
        }
    }
    else {
        Write-Log '  Skyrim.ini no existia; se crea uno minimo.'
        [void]$lines.Add('; Generado por Install-SkyrimTogetherButBetter.ps1')
    }

    $changedA = Set-IniKeyValue -Lines $lines -Section 'GamePlay' -Key 'iHoursToRespawnCell' -Value ([string]$GameHours)
    $changedB = Set-IniKeyValue -Lines $lines -Section 'GamePlay' -Key 'iHoursToRespawnCellCleared' -Value ([string]$GameHours)

    if ($changedA -or $changedB) {
        Set-Content -LiteralPath $iniPath -Value $lines -Encoding Unicode
        Write-Log '  Skyrim.ini actualizado (iHoursToRespawnCell / Cleared).'
        return $true
    }

    Write-Log '  Skyrim.ini ya tenia los valores de respawn deseados -> omitido.'
    return $false
}

function Ensure-PluginsEnabled {
    param([string[]]$PluginNames)

    $pluginsDir = Join-Path $env:LOCALAPPDATA 'Skyrim Special Edition'
    $pluginsFile = Join-Path $pluginsDir 'Plugins.txt'

    if (-not (Test-Path -LiteralPath $pluginsDir)) {
        New-Item -ItemType Directory -Path $pluginsDir -Force | Out-Null
    }

    $lines = @()
    if (Test-Path -LiteralPath $pluginsFile) {
        $lines = @(Get-Content -LiteralPath $pluginsFile)
    }
    else {
        $lines = @(
            '# Generated by Install-SkyrimTogetherButBetter.ps1',
            '# This file is used by Skyrim to keep track of your downloaded content.'
        )
    }

    $changed = $false
    foreach ($plugin in $PluginNames) {
        $enabled = '*' + $plugin
        $disabled = $plugin
        $hasEnabled = $lines | Where-Object { $_.Trim() -eq $enabled }
        if ($hasEnabled) { continue }

        $idx = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -eq $disabled) { $idx = $i; break }
        }
        if ($idx -ge 0) {
            $lines[$idx] = $enabled
        }
        else {
            $lines += $enabled
        }
        $changed = $true
        Write-Log "Activado plugin: $plugin"
    }

    if ($changed -or -not (Test-Path -LiteralPath $pluginsFile)) {
        Set-Content -LiteralPath $pluginsFile -Value $lines -Encoding UTF8
        Write-Log "Actualizado Plugins.txt: $pluginsFile"
    }
    else {
        Write-Log 'Plugins.txt ya tenia los esp activados.'
    }
}

function Ensure-DesktopShortcut {
    param(
        [string]$TargetPath,
        [string]$ShortcutName,
        [string]$WorkingDirectory,
        [string]$Description
    )

    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnkPath = Join-Path $desktop ($ShortcutName + '.lnk')

    $needsWrite = $true
    if (Test-Path -LiteralPath $lnkPath) {
        try {
            $wshRead = New-Object -ComObject WScript.Shell
            $existing = $wshRead.CreateShortcut($lnkPath)
            if ([string]::Equals($existing.TargetPath, $TargetPath, [StringComparison]::OrdinalIgnoreCase)) {
                $needsWrite = $false
                Write-Log "Acceso directo ya correcto: $lnkPath"
            }
        }
        catch {
            $needsWrite = $true
        }
    }

    if ($needsWrite) {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        $sc.TargetPath = $TargetPath
        $sc.WorkingDirectory = $WorkingDirectory
        $sc.Description = $Description
        $sc.Save()
        Write-Log "Acceso directo creado/actualizado: $lnkPath"
    }
}

function Test-SksePresent {
    param([string]$SkyrimRoot)
    $loader = Join-Path $SkyrimRoot 'skse64_loader.exe'
    if (-not (Test-Path -LiteralPath $loader)) { return $false }
    $dlls = Get-ChildItem -LiteralPath $SkyrimRoot -Filter 'skse64_*.dll' -File -ErrorAction SilentlyContinue
    return ($null -ne $dlls -and $dlls.Count -gt 0)
}

function Find-SevenZip {
    $candidates = @(
        (Join-Path ${env:ProgramFiles} '7-Zip\7z.exe'),
        (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    $cmd = Get-Command '7z.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Expand-WithShellNamespace {
    param(
        [string]$ArchivePath,
        [string]$Destination
    )

    # Usa el mismo motor del Explorador de Windows (en Win11 abre .7z sin 7-Zip).
    $shell = New-Object -ComObject Shell.Application
    $archiveNs = $shell.NameSpace((Resolve-Path -LiteralPath $ArchivePath).Path)
    if (-not $archiveNs) {
        throw 'El Explorador de Windows no pudo abrir el archivo comprimido.'
    }
    $destNs = $shell.NameSpace((Resolve-Path -LiteralPath $Destination).Path)
    if (-not $destNs) {
        throw 'No se pudo abrir la carpeta destino para extraccion.'
    }

    # 16 = Yes to All; 4 = sin dialogo de progreso cuando es posible
    $destNs.CopyHere($archiveNs.Items(), 20)

    # CopyHere es asincrono: esperamos a que aparezcan ficheros y se estabilice el conteo.
    $deadline = (Get-Date).AddMinutes(2)
    $stableHits = 0
    $lastCount = -1
    do {
        Start-Sleep -Milliseconds 500
        $count = @(Get-ChildItem -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue).Count
        if ($count -gt 0 -and $count -eq $lastCount) {
            $stableHits++
            if ($stableHits -ge 3) { return }
        }
        else {
            $stableHits = 0
        }
        $lastCount = $count
    } while ((Get-Date) -lt $deadline)

    if ($lastCount -le 0) {
        throw 'La extraccion por Explorador no genero ficheros (timeout).'
    }
}

function Expand-ArchiveToFolder {
    param(
        [string]$ArchivePath,
        [string]$Destination
    )

    if (-not (Test-Path -LiteralPath $Destination)) {
        [System.IO.Directory]::CreateDirectory($Destination) | Out-Null
    }

    $ext = [System.IO.Path]::GetExtension($ArchivePath).ToLowerInvariant()
    if ($ext -eq '.zip') {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $Destination -Force
        return
    }
    if ($ext -ne '.7z') {
        throw "Formato no soportado: $ext (usa .zip o .7z)."
    }

    # 1) Explorador de Windows (Win11 nativo para .7z)
    try {
        Write-Log 'Extrayendo .7z con el Explorador de Windows...'
        Expand-WithShellNamespace -ArchivePath $ArchivePath -Destination $Destination
        return
    }
    catch {
        Write-Log ("Extraccion por Explorador no disponible: {0}" -f $_.Exception.Message)
    }

    # 2) tar de Windows (libarchive; en builds recientes puede leer .7z)
    $tar = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
    if ($tar) {
        try {
            Write-Log 'Probando extraccion con tar.exe...'
            $p = Start-Process -FilePath $tar.Source -ArgumentList @('-xf', $ArchivePath, '-C', $Destination) -Wait -PassThru -NoNewWindow
            if ($p.ExitCode -eq 0) {
                $any = Get-ChildItem -LiteralPath $Destination -Force -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($any) { return }
            }
        }
        catch {
            Write-Log ("tar.exe no pudo extraer el .7z: {0}" -f $_.Exception.Message)
        }
    }

    # 3) 7-Zip si esta instalado (opcional, no obligatorio)
    $seven = Find-SevenZip
    if ($seven) {
        Write-Log 'Probando extraccion con 7-Zip...'
        $p = Start-Process -FilePath $seven -ArgumentList @('x', '-y', "-o$Destination", $ArchivePath) -Wait -PassThru -NoNewWindow
        if ($p.ExitCode -eq 0) { return }
        throw ("7-Zip fallo al extraer (codigo {0})." -f $p.ExitCode)
    }

    throw 'No se pudo extraer el .7z. En Windows 11 suele bastar el Explorador; si falla, usa el .zip de SKSE en Nexus o instala 7-Zip.'
}

function Install-SkseFromArchive {
    param(
        [string]$ArchivePath,
        [string]$SkyrimRoot
    )

    Write-Log "Instalando SKSE desde: $ArchivePath"
    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('skse_install_' + [guid]::NewGuid().ToString('N'))
    [System.IO.Directory]::CreateDirectory($tempRoot) | Out-Null
    try {
        Expand-ArchiveToFolder -ArchivePath $ArchivePath -Destination $tempRoot

        $loader = Get-ChildItem -LiteralPath $tempRoot -Filter 'skse64_loader.exe' -File -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $loader) {
            throw 'El archivo no parece SKSE64: no se encontro skse64_loader.exe.'
        }

        $payloadRoot = $loader.Directory.FullName
        Write-Log "  Contenido SKSE detectado en: $payloadRoot"

        Get-ChildItem -LiteralPath $payloadRoot -File | Where-Object {
            $_.Name -match '^(skse64_loader\.exe|skse64_.*\.dll)$'
        } | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $SkyrimRoot $_.Name) -Force
            Write-Log ("  Copiado: {0}" -f $_.Name)
        }

        $srcScripts = Join-Path $payloadRoot 'Data\Scripts'
        if (Test-Path -LiteralPath $srcScripts) {
            $dstScripts = Join-Path $SkyrimRoot 'Data\Scripts'
            if (-not (Test-Path -LiteralPath $dstScripts)) {
                [System.IO.Directory]::CreateDirectory($dstScripts) | Out-Null
            }
            Get-ChildItem -LiteralPath $srcScripts -Filter '*.pex' -File -ErrorAction SilentlyContinue | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $dstScripts $_.Name) -Force
            }
            Write-Log '  Scripts .pex copiados a Data\Scripts.'
        }

        if (-not (Test-SksePresent -SkyrimRoot $SkyrimRoot)) {
            throw 'Tras copiar, no se detecta SKSE en la carpeta del juego.'
        }
        Write-Log 'OK: SKSE64 instalado.'
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Find-SkseArchiveInDirectory {
    param([string]$Directory)

    if (-not (Test-Path -LiteralPath $Directory)) { return $null }

    $patterns = @(
        '*SKSE64*.7z',
        '*SKSE64*.zip',
        '*SKSE*.7z',
        '*SKSE*.zip',
        'skse64*.7z',
        'skse64*.zip'
    )
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($pattern in $patterns) {
        Get-ChildItem -LiteralPath $Directory -Filter $pattern -File -ErrorAction SilentlyContinue |
            ForEach-Object {
                $already = $false
                foreach ($h in $hits) {
                    if ([string]::Equals($h.FullName, $_.FullName, [StringComparison]::OrdinalIgnoreCase)) {
                        $already = $true
                        break
                    }
                }
                if (-not $already) { [void]$hits.Add($_) }
            }
    }

    if ($hits.Count -eq 0) { return $null }
    return ($hits | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

function Show-SkseOpenFileDialog {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop | Out-Null
    }
    catch {
        return $null
    }

    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Selecciona el archivo SKSE64 descargado (.zip o .7z)'
    $dialog.Filter = 'Archivos SKSE (*.zip;*.7z)|*.zip;*.7z|Todos los archivos (*.*)|*.*'
    $dialog.FilterIndex = 1
    $dialog.Multiselect = $false
    $dialog.CheckFileExists = $true

    $downloads = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path -LiteralPath $downloads) {
        $dialog.InitialDirectory = $downloads
    }

    $result = $dialog.ShowDialog()
    if ($result -eq [System.Windows.Forms.DialogResult]::OK -and $dialog.FileName) {
        return $dialog.FileName
    }
    return $null
}

function Resolve-SkseArchive {
    param([string]$ScriptDir)

    $bundled = Resolve-ModZip -ScriptDir $ScriptDir -Patterns @(
        'SKSE.zip',
        'SKSE.7z',
        'skse64*.zip',
        'skse64*.7z',
        '*SKSE*.zip',
        '*SKSE*.7z'
    )
    if ($bundled) {
        Write-Log "SKSE encontrado en mods\: $bundled"
        return $bundled
    }

    Write-Log 'Abriendo dialogo para elegir el .zip/.7z de SKSE (suele estar en Descargas)...'
    Write-Log 'Si cancelas el dialogo, podras pegar una carpeta o la ruta del archivo, o S para saltar.'

    $picked = Show-SkseOpenFileDialog
    if ($picked) {
        Write-Log "Archivo seleccionado: $picked"
        return $picked
    }

    Write-Host ''
    Write-Log 'Dialogo cancelado o no disponible.'
    Write-Log 'Opciones:'
    Write-Log '  - Pega la carpeta (ej. tu Descargas) y buscare *SKSE64*.7z / *.zip'
    Write-Log '  - O pega la ruta completa del archivo'
    Write-Log '  - O escribe S para saltar (no recomendado)'
    $raw = Read-Host 'Carpeta, ruta de archivo, o S'
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    $raw = $raw.Trim().Trim('"')
    if ($raw -eq 'S' -or $raw -eq 's') { return $null }
    if (-not (Test-Path -LiteralPath $raw)) {
        throw "No existe la ruta: $raw"
    }

    $item = Get-Item -LiteralPath $raw
    if ($item.PSIsContainer) {
        $found = Find-SkseArchiveInDirectory -Directory $item.FullName
        if (-not $found) {
            throw "En esa carpeta no hay ningun *SKSE64*.7z / *SKSE*.zip."
        }
        Write-Log "SKSE encontrado en carpeta: $found"
        return $found
    }

    return $item.FullName
}

# --- main ---
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Initialize-InstallerLog -ScriptDir $scriptDir

Write-Log ("=== Instalador Skyrim Together But Better (v{0}) ===" -f $ExpectedBbVersion)
Write-Log 'Modo idempotente: solo instala lo que falte.'

$addressZip = Resolve-ModZip -ScriptDir $scriptDir -Patterns @(
    'AddressLibrary.zip',
    'Address Library*.zip',
    '*Address*Library*.zip'
)
$rebornZip = Resolve-ModZip -ScriptDir $scriptDir -Patterns @(
    'SkyrimTogetherReborn.zip',
    'Skyrim Together Reborn*.zip',
    '*Together*Reborn*.zip'
)
$bbZip = Resolve-ModZip -ScriptDir $scriptDir -Patterns @(
    'SkyrimTogetherButBetter.zip',
    'SkyrimTogetherButBetter-*.zip',
    '*ButBetter*.zip',
    '*but-better*.zip'
)

if (-not $addressZip) {
    Write-Log 'ERROR: No se encontro Address Library zip (mods\AddressLibrary.zip).'
    Show-LogHintForAdmins
    exit 1
}
if (-not $rebornZip) {
    Write-Log 'ERROR: No se encontro Skyrim Together Reborn zip (mods\SkyrimTogetherReborn.zip).'
    Show-LogHintForAdmins
    exit 1
}
if (-not $bbZip) {
    Write-Log 'ERROR: No se encontro But Better zip (mods\SkyrimTogetherButBetter.zip).'
    Show-LogHintForAdmins
    exit 1
}

Write-Log "Address Library: $addressZip"
Write-Log "Reborn: $rebornZip"
Write-Log "But Better: $bbZip"

$games = @(Find-SkyrimSE)
if ($games.Count -eq 0) {
    Write-Log 'No se encontro Skyrim Special Edition automaticamente.'
    $manual = Read-Host 'Pega la ruta de la carpeta del juego (donde esta SkyrimSE.exe)'
    $manual = $manual.Trim('"')
    $exe = Join-Path $manual 'SkyrimSE.exe'
    if (-not (Test-Path -LiteralPath $exe)) {
        Write-Log "ERROR: No hay SkyrimSE.exe en: $manual"
        Show-LogHintForAdmins
        exit 1
    }
    $games = @($manual)
}
elseif ($games.Count -gt 1) {
    Write-Log 'Se encontraron varias instalaciones:'
    for ($i = 0; $i -lt $games.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $games[$i])
    }
    $choice = Read-Host 'Elige numero'
    $idx = [int]$choice - 1
    if ($idx -lt 0 -or $idx -ge $games.Count) {
        Write-Log 'ERROR: Seleccion invalida.'
        Show-LogHintForAdmins
        exit 1
    }
    $games = @($games[$idx])
}

$skyrimRoot = $games[0]
$dataPath = Join-Path $skyrimRoot 'Data'
Write-Log "Skyrim SE detectado: $skyrimRoot"
Write-Log ("Ejecutando como Administrador: {0}" -f (Test-IsAdministrator))

if (-not (Test-Path -LiteralPath $dataPath)) {
    Write-Log "ERROR: No existe carpeta Data: $dataPath"
    Show-LogHintForAdmins
    exit 1
}

# Program Files + proceso no elevado suele mentir por VirtualStore: forzar admin.
$needsAdmin = (Test-PathLooksLikeProgramFiles -Path $skyrimRoot) -or (-not (Test-WriteAccess -Path $dataPath))
if ($needsAdmin -and -not (Test-IsAdministrator)) {
    Write-Log 'Se necesitan permisos de Administrador para escribir en la carpeta del juego.'
    Write-Log 'Relanzando como Administrador (acepta el UAC)...'
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $psArgs | Out-Null
    exit 0
}
if (-not (Test-WriteAccess -Path $dataPath)) {
    Write-Log 'ERROR: Sin permisos de escritura en Data aunque seas Administrador.'
    Show-LogHintForAdmins
    exit 1
}

$skseMissing = -not (Test-SksePresent -SkyrimRoot $skyrimRoot)
$didWork = $false

if (-not $skseMissing) {
    Write-Log 'SKSE detectado en la carpeta del juego.'
}
else {
    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Host ' AVISO IMPORTANTE: SKSE64 NO ESTA INSTALADO (paso manual)' -ForegroundColor Yellow
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Log 'Este paquete NO incluye SKSE por motivos legales:'
    Write-Log '  el equipo de SKSE prohibe redistribuirlo en packs; hay que bajarlo de la fuente oficial.'
    Write-Log 'Necesitas SKSE64 2.3.1 (compatible con Skyrim SE 1.7.104) ya descargado (.zip o .7z).'
    Write-Log 'Pasos:'
    Write-Log '  1) Leer este aviso.'
    Write-Log '  2) Pulsar Enter: se abrira un dialogo para elegir el .zip/.7z de SKSE.'
    Write-Log '  3) Este script instalara SKSE en la carpeta del juego.'
    Write-Log 'NO uses el "SKSE" de Steam (ese es del Skyrim clasico 2011).'
    if (-not (Test-WriteAccess -Path $skyrimRoot)) {
        Write-Log 'AVISO: sin permisos de escritura en la carpeta del juego para copiar SKSE.'
        Write-Log 'Ejecuta Install.cmd como Administrador si SKSE debe ir a Program Files.'
    }
    Write-Host ''
    Read-Host 'Cuando tengas el archivo SKSE descargado, pulsa Enter para elegirlo e instalarlo'

    try {
        $skseArchive = Resolve-SkseArchive -ScriptDir $scriptDir
        if ($skseArchive) {
            Install-SkseFromArchive -ArchivePath $skseArchive -SkyrimRoot $skyrimRoot
            $didWork = $true
            $skseMissing = -not (Test-SksePresent -SkyrimRoot $skyrimRoot)
        }
        else {
            Write-Log 'SKSE omitido por el usuario. Continuamos con el resto; sin SKSE el add-on no ira bien.'
        }
    }
    catch {
        Write-Log ("ERROR instalando SKSE: {0}" -f $_.Exception.Message)
        Write-Log 'Continuamos con el resto de mods; puedes relanzar Install.cmd cuando tengas el archivo.'
        $skseMissing = -not (Test-SksePresent -SkyrimRoot $skyrimRoot)
    }
    Write-Host ''
}

if (Test-AddressLibraryInstalled -DataPath $dataPath) {
    Write-Log 'Address Library: ya presente -> omitido.'
}
else {
    Expand-ZipToData -ZipPath $addressZip -DataPath $dataPath -Label 'Address Library'
    $didWork = $true
}

if (Test-RebornInstalled -DataPath $dataPath) {
    Write-Log 'Skyrim Together Reborn: ya presente -> omitido.'
}
else {
    Expand-ZipToData -ZipPath $rebornZip -DataPath $dataPath -Label 'Skyrim Together Reborn'
    $didWork = $true
}

try {
    if (Test-ButBetterInstalled -DataPath $dataPath) {
        Write-Log ("Skyrim Together But Better v{0}: ya presente -> omitido." -f $ExpectedBbVersion)
    }
    else {
        if (-not (Test-RebornInstalled -DataPath $dataPath)) {
            throw 'Falta Reborn base; no se puede instalar el add-on But Better.'
        }
        Install-ButBetterAddon -ZipPath $bbZip -DataPath $dataPath
        $didWork = $true
    }

    $togetherExe = Join-Path $dataPath 'SkyrimTogetherReborn\SkyrimTogether.exe'
    $bbExe = Join-Path $dataPath 'SkyrimTogetherReborn\SkyrimTogetherButBetter.exe'

    if (-not (Test-Path -LiteralPath $togetherExe)) {
        throw "No se encontro SkyrimTogether.exe en: $togetherExe"
    }
    if (-not (Test-Path -LiteralPath $bbExe)) {
        throw "No se encontro SkyrimTogetherButBetter.exe en: $bbExe"
    }

    Ensure-PluginsEnabled -PluginNames @(
        'SkyrimTogether.esp',
        'SkyrimTogetherQuestPatches.esp'
    )

    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Host ' AVISO: se ajustara Skyrim.ini (respawn de celdas ~3 h reales).' -ForegroundColor Yellow
    Write-Host ' Eso afecta a TODO Skyrim SE en este PC: But Better, singleplayer' -ForegroundColor Yellow
    Write-Host ' y cualquier otra forma de lanzar el juego (no solo el multijugador).' -ForegroundColor Yellow
    Write-Host '================================================================' -ForegroundColor Yellow
    Write-Log 'Skyrim.ini: iHoursToRespawnCell / Cleared = valor de grupo (~3 h reales con timescale 20).'
    Write-Log 'Afecta tambien al singleplayer, no solo a But Better.'

    if (Ensure-SkyrimRespawnIni -GameHours $RespawnGameHours) {
        $didWork = $true
    }

    $bbDir = Split-Path -Parent $bbExe
    Ensure-DesktopShortcut -TargetPath $bbExe -ShortcutName 'Skyrim Together But Better' -WorkingDirectory $bbDir -Description 'Skyrim Together But Better'

    # Evitar confusion: este paquete ya no crea el acceso a Reborn oficial.
    $rebornLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Skyrim Together Reborn.lnk'
    if (Test-Path -LiteralPath $rebornLnk) {
        Remove-Item -LiteralPath $rebornLnk -Force
        Write-Log 'Eliminado acceso directo antiguo "Skyrim Together Reborn" del escritorio.'
    }

    if ($didWork) {
        Write-Log '=== Instalacion completada ==='
    }
    else {
        Write-Log '=== Todo ya estaba instalado; no se modificaron ficheros de mods / ini ==='
    }

    Write-Log 'Usa el acceso directo "Skyrim Together But Better" (no el Play de Steam).'
    Write-Log 'En partida: Ctrl derecho / F2 -> conectar a vps-d8130562.vps.ovh.net:10588'
    Write-Log 'Reborn base queda instalado porque But Better lo necesita; no uses SkyrimTogether.exe para este server.'

    if ($skseMissing) {
        Write-Host ''
        Write-Host '================================================================' -ForegroundColor Yellow
        Write-Host ' RECUERDO: falta instalar SKSE64 2.3.1 a mano (ver LEEME.txt)' -ForegroundColor Yellow
        Write-Host ' Sin SKSE, But Better / Address Library no funcionaran bien.' -ForegroundColor Yellow
        Write-Host ' https://www.nexusmods.com/skyrimspecialedition/mods/30379?tab=files' -ForegroundColor Yellow
        Write-Host ' (boton naranja Manual; NO el SKSE de Steam)' -ForegroundColor Yellow
        Write-Host '================================================================' -ForegroundColor Yellow
    }

    Write-Log ("Log de esta ejecucion: {0}" -f $script:LogPath)
    Write-Host ''
    Read-Host 'Pulsa Enter para cerrar'
}
catch {
    Write-Log ("ERROR: {0}" -f $_.Exception.Message)
    if ($_.ScriptStackTrace) {
        Write-Log ("Stack: {0}" -f $_.ScriptStackTrace)
    }
    Show-LogHintForAdmins
    Write-Host ''
    Read-Host 'Pulsa Enter para cerrar'
    exit 1
}
