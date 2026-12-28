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
foreach ($source in 'adava_ai_core\lua\autorun\adava_ai_loader.lua',
                     'adava_ai_core\lua\adava_ai\sv_characters.lua',
                     'adava_ai_kleiner_demo\adava_ai\characters\adava_kleiner\identity.json',
                     'adava_ai_kleiner_demo\adava_ai\characters\adava_kleiner\personality.json',
                     'adava_ai_kleiner_demo\adava_ai\characters\adava_kleiner\background.json') {
    if (!(Test-Path -LiteralPath "$root\$source" -PathType Leaf)) { throw "Missing source: $source" }
}

foreach ($addon in $addons) {
    $target = Join-Path $GamePath "addons\$addon"
    robocopy "$root\$addon" "$target" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "Copy failed: $addon ($LASTEXITCODE)" }
    Write-Host "Installed $target"
}
# Retire only the unmodified legacy Lua demo. Keep user-edited scripts intact.
$legacy = Join-Path $GamePath 'addons\adava_ai_kleiner_demo\lua\autorun\server\adava_kleiner_register.lua'
if (Test-Path -LiteralPath $legacy -PathType Leaf) {
    if ((Get-FileHash -LiteralPath $legacy).Hash -in @(
        '0DFE6C27E84DEF9B279DFDB02FACE5084A342907FB2444C2602DAE9572DD2386',
        '86C76ED849CA82A8998594F7267FA8123DA34802A4D69860AAE8CF1D5DCFFA78'
    )) {
        Remove-Item -LiteralPath $legacy
    } else {
        Write-Warning "Custom legacy registration preserved. Check for duplicate registration: $legacy"
    }
}
Set-Content -LiteralPath "$PSScriptRoot\gamepath.txt" -Value $GamePath -Encoding Unicode
Write-Host 'For local AI, run tools\start_ai.bat. Restart the map and run adava_kleiner_spawn.'
exit 0
