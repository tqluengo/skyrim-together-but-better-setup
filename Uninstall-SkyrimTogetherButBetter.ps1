#Requires -Version 5.1
<#
.SYNOPSIS
  Desinstala Skyrim Together Reborn + add-on But Better del cliente.
  Restaura iHoursToRespawnCell / Cleared en Skyrim.ini a valores vanilla.
  NO elimina SKSE ni Address Library.
#>

$ErrorActionPreference = 'Stop'

# Valores por defecto de Skyrim SE (horas de juego)
$DefaultHoursToRespawnCell = 240
$DefaultHoursToRespawnCellCleared = 720

function Write-Log {
    param([string]$Message)
    $ts = Get-Date -Format 'HH:mm:ss'
    Write-Host "[$ts] $Message"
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
        if ($normalized -and (Test-Path -LiteralPath $normalized) -and -not $roots.Contains($normalized)) {
            [void]$roots.Add($normalized)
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
            if ([string]::Equals($f, $full, [StringComparison]::OrdinalIgnoreCase)) { $exists = $true; break }
        }
        if (-not $exists) { [void]$found.Add($full) }
    }
    return $found
}

function Test-WriteAccess {
    param([string]$Path)
    try {
        $probe = Join-Path $Path ('.st_write_test_' + [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force
        return $true
    }
    catch { return $false }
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

function Remove-DesktopShortcut {
    param([string]$ShortcutName)
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnk = Join-Path $desktop ($ShortcutName + '.lnk')
    if (Test-Path -LiteralPath $lnk) {
        Remove-Item -LiteralPath $lnk -Force
        Write-Log "Eliminado acceso directo: $lnk"
    }
    else {
        Write-Log "No habia acceso directo: $ShortcutName"
    }
}

function Remove-PathSafe {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Log "No existe (omitido): $Label"
        return
    }
    Remove-Item -LiteralPath $Path -Recurse -Force
    Write-Log "Eliminado: $Label"
}

function Disable-Plugins {
    param([string[]]$PluginNames)
    $pluginsFile = Join-Path $env:LOCALAPPDATA 'Skyrim Special Edition\Plugins.txt'
    if (-not (Test-Path -LiteralPath $pluginsFile)) {
        Write-Log 'Plugins.txt no encontrado; nada que desactivar.'
        return
    }
    $lines = @(Get-Content -LiteralPath $pluginsFile)
    $changed = $false
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $trim = $line.Trim()
        $drop = $false
        foreach ($plugin in $PluginNames) {
            if ($trim -eq $plugin -or $trim -eq ('*' + $plugin)) {
                $drop = $true
                break
            }
        }
        if ($drop) {
            $changed = $true
            Write-Log "Quitado de Plugins.txt: $trim"
            continue
        }
        [void]$out.Add($line)
    }
    if ($changed) {
        Set-Content -LiteralPath $pluginsFile -Value $out -Encoding UTF8
        Write-Log "Actualizado Plugins.txt: $pluginsFile"
    }
    else {
        Write-Log 'Plugins.txt no tenia entradas de Skyrim Together.'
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
            if ($Lines[$i] -eq $newLine) { return $false }
            $Lines[$i] = $newLine
            return $true
        }
        $insertAt = $i + 1
    }

    $Lines.Insert($insertAt, "$Key=$Value")
    return $true
}

function Restore-SkyrimRespawnIniDefaults {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $iniPath = Join-Path $docs 'My Games\Skyrim Special Edition\Skyrim.ini'
    Write-Log ("Restaurando Skyrim.ini: {0}" -f $iniPath)
    Write-Log ("  iHoursToRespawnCell={0} (vanilla)" -f $DefaultHoursToRespawnCell)
    Write-Log ("  iHoursToRespawnCellCleared={0} (vanilla)" -f $DefaultHoursToRespawnCellCleared)

    if (-not (Test-Path -LiteralPath $iniPath)) {
        Write-Log 'Skyrim.ini no existe; no hay nada que restaurar.'
        return
    }

    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($line in @(Get-Content -LiteralPath $iniPath)) {
        [void]$lines.Add($line)
    }

    $a = Set-IniKeyValue -Lines $lines -Section 'GamePlay' -Key 'iHoursToRespawnCell' -Value ([string]$DefaultHoursToRespawnCell)
    $b = Set-IniKeyValue -Lines $lines -Section 'GamePlay' -Key 'iHoursToRespawnCellCleared' -Value ([string]$DefaultHoursToRespawnCellCleared)
    if ($a -or $b) {
        Set-Content -LiteralPath $iniPath -Value $lines -Encoding Unicode
        Write-Log 'Skyrim.ini restaurado (respawn vanilla).'
    }
    else {
        Write-Log 'Skyrim.ini ya tenia los valores vanilla de respawn.'
    }
}

# --- main ---
Write-Log '=== Desinstalador Skyrim Together But Better (completo) ==='
Write-Log 'Eliminara Reborn + But Better, accesos directos y plugins Together.'
Write-Log 'Restaurara respawn de Skyrim.ini a valores por defecto (240 / 720).'
Write-Log 'NO elimina SKSE ni Address Library.'

$games = @(Find-SkyrimSE)
if ($games.Count -eq 0) {
    $manual = Read-Host 'No se encontro Skyrim SE. Pega la carpeta del juego (SkyrimSE.exe)'
    $manual = $manual.Trim('"')
    if (-not (Test-Path -LiteralPath (Join-Path $manual 'SkyrimSE.exe'))) {
        Write-Log 'ERROR: ruta invalida.'
        exit 1
    }
    $games = @($manual)
}
elseif ($games.Count -gt 1) {
    Write-Log 'Varias instalaciones:'
    for ($i = 0; $i -lt $games.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $games[$i])
    }
    $idx = [int](Read-Host 'Elige numero') - 1
    if ($idx -lt 0 -or $idx -ge $games.Count) { Write-Log 'ERROR: seleccion invalida.'; exit 1 }
    $games = @($games[$idx])
}

$skyrimRoot = $games[0]
$dataPath = Join-Path $skyrimRoot 'Data'
$stFolder = Join-Path $dataPath 'SkyrimTogetherReborn'
Write-Log "Skyrim SE: $skyrimRoot"

$hasReborn = Test-Path -LiteralPath (Join-Path $stFolder 'SkyrimTogether.exe')
$hasBb = Test-Path -LiteralPath (Join-Path $stFolder 'SkyrimTogetherButBetter.exe')
$hasEsp = (Test-Path -LiteralPath (Join-Path $dataPath 'SkyrimTogether.esp'))

if (-not $hasReborn -and -not $hasBb -and -not $hasEsp) {
    Write-Log 'No se detecta Skyrim Together / But Better instalado.'
    Write-Host ''
    $anyway = Read-Host 'Escribe SI para restaurar igual el Skyrim.ini (respawn vanilla) o Enter para salir'
    if ($anyway -eq 'SI' -or $anyway -eq 'si' -or $anyway -eq 'Si') {
        Restore-SkyrimRespawnIniDefaults
    }
    Write-Host ''
    Read-Host 'Pulsa Enter para cerrar'
    exit 0
}

Write-Host ''
Write-Host '================================================================' -ForegroundColor Yellow
Write-Host ' Se eliminaran Reborn base + But Better del juego.' -ForegroundColor Yellow
Write-Host ' Se restaurara Skyrim.ini (respawn) a valores vanilla.' -ForegroundColor Yellow
Write-Host ' SKSE y Address Library NO se tocan.' -ForegroundColor Yellow
Write-Host '================================================================' -ForegroundColor Yellow
Write-Host ''
$confirm = Read-Host 'Escribe SI para desinstalar ambos mods y restaurar Skyrim.ini'
if ($confirm -ne 'SI' -and $confirm -ne 'si' -and $confirm -ne 'Si') {
    Write-Log 'Cancelado.'
    exit 0
}

$needsAdmin = (Test-PathLooksLikeProgramFiles -Path $skyrimRoot) -or (-not (Test-WriteAccess -Path $dataPath))
if ($needsAdmin -and -not (Test-IsAdministrator)) {
    Write-Log 'Relanzando como Administrador...'
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" | Out-Null
    exit 0
}

Remove-PathSafe -Path $stFolder -Label 'Data\SkyrimTogetherReborn'
Remove-PathSafe -Path (Join-Path $dataPath 'SkyrimTogetherRebornBehaviors') -Label 'Data\SkyrimTogetherRebornBehaviors'
Remove-PathSafe -Path (Join-Path $dataPath 'SkyrimTogether.esp') -Label 'Data\SkyrimTogether.esp'
Remove-PathSafe -Path (Join-Path $dataPath 'SkyrimTogetherQuestPatches.esp') -Label 'Data\SkyrimTogetherQuestPatches.esp'

$scriptNames = @(
    'C00TrainerScript.pex',
    'HallofStoriesDiskScript.pex',
    'HallofStoriesKeyholeScript.pex',
    'PetFramework_ParentQuestScript.pex',
    'petframework_petquest.pex',
    'ResourceFurnitureScript.pex',
    'SkyrimTogetherPlayerAliasScript.pex',
    'SkyrimTogetherUtils.pex',
    'SkyrimTogetherVerifyLaunchScript.pex',
    'TempleBlessingScript.pex'
)
$scriptsDir = Join-Path $dataPath 'scripts'
foreach ($name in $scriptNames) {
    Remove-PathSafe -Path (Join-Path $scriptsDir $name) -Label ("scripts\{0}" -f $name)
}

Disable-Plugins -PluginNames @('SkyrimTogether.esp', 'SkyrimTogetherQuestPatches.esp')
Remove-DesktopShortcut -ShortcutName 'Skyrim Together But Better'
Remove-DesktopShortcut -ShortcutName 'Skyrim Together Reborn'
Restore-SkyrimRespawnIniDefaults

Write-Log '=== Desinstalacion completada ==='
Write-Log 'Reborn + But Better eliminados. Skyrim.ini respawn en valores vanilla.'
Write-Log 'SKSE y Address Library se han dejado instalados a proposito.'
Write-Host ''
Read-Host 'Pulsa Enter para cerrar'
