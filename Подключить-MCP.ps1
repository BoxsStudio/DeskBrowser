$ErrorActionPreference = 'Stop'
$cli = (Get-Command codex.exe -ErrorAction SilentlyContinue).Source
if (!$cli) {
    $package = Get-AppxPackage '*Codex*' | Sort-Object Version -Descending |
        Where-Object {Test-Path (Join-Path $_.InstallLocation 'app\resources\codex.exe')} | Select-Object -First 1
    if (!$package) {throw 'Codex CLI not found. Install Codex Desktop or add codex.exe to PATH.'}
    $cli = Join-Path $package.InstallLocation 'app\resources\codex.exe'
}
$server = Join-Path $PSScriptRoot 'desk-mcp.ps1'
& $cli mcp add desk-browser -- (Get-Command powershell.exe).Source -NoProfile -NonInteractive -File $server
if ($LASTEXITCODE) {exit $LASTEXITCODE}
& $cli mcp get desk-browser
exit $LASTEXITCODE
