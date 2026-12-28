param([string]$Model)
$ErrorActionPreference = 'Stop'
if (!$Model) { $Model = 'llama3.2' }
$config = Join-Path $PSScriptRoot 'gamepath.txt'
if (!(Test-Path -LiteralPath $config)) { throw 'Run install.bat first.' }
$game = Get-Content -LiteralPath $config -First 1
$env:OLLAMA_HOST = '127.0.0.1:11434'
Write-Host "Loading $Model in Ollama..."
ollama show $Model | Out-Null
if ($LASTEXITCODE) { throw "Install the model first: ollama pull $Model" }
python -B "$PSScriptRoot\..\bridge\server.py" --game "$game" --model "$Model"
exit $LASTEXITCODE
