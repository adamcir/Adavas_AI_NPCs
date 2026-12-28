param([string]$GamePath)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$addons = 'adava_ai_core', 'adava_ai_kleiner_demo'

if (!$GamePath) {
    $steam = Get-ItemPropertyValue 'HKCU:\Software\Valve\Steam' SteamPath -ErrorAction SilentlyContinue
    $libraries = @($steam, "${env:ProgramFiles(x86)}\Steam")
    if ($steam -and (Test-Path -LiteralPath "$steam\steamapps\libraryfolders.vdf")) {
        foreach ($line in Get-Content -LiteralPath "$steam\steamapps\libraryfolders.vdf") {
            if ($line -match '"path"\s+"([^"]+)"') {
                $libraries += $Matches[1].Replace('\\', '\')
            }
        }
    }
    foreach ($library in $libraries) {
        $candidate = "$library\steamapps\common\GarrysMod\garrysmod"
        if (Test-Path -LiteralPath "$candidate\gameinfo.txt" -PathType Leaf) {
            $GamePath = $candidate
            break
        }
    }
    if (!$GamePath) { $GamePath = (Read-Host 'Path to GarrysMod').Trim('"') }
}
if (!$GamePath) { throw 'Missing game path' }
if (Test-Path -LiteralPath "$GamePath\garrysmod\gameinfo.txt") {
    $GamePath = Join-Path $GamePath 'garrysmod'
}
if (!(Test-Path -LiteralPath "$GamePath\gameinfo.txt" -PathType Leaf)) {
    throw "Cannot find gameinfo.txt in $GamePath"
}
foreach ($addon in $addons) {
    if (!(Test-Path -LiteralPath "$root\$addon\lua\autorun" -PathType Container)) {
        throw "Missing source: $addon"
    }
}

foreach ($addon in $addons) {
    $target = Join-Path $GamePath "addons\$addon"
    robocopy "$root\$addon" "$target" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "Copy failed: $addon ($LASTEXITCODE)" }
    Write-Host "Installed $target"
}
Set-Content -LiteralPath "$PSScriptRoot\gamepath.txt" -Value $GamePath -Encoding Unicode
Write-Host 'For local AI, run tools\start_ai.bat. Restart the map and run adava_kleiner_spawn.'
exit 0
