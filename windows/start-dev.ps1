param([switch]$InstallPiDependencies)
$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\backend')).Path
$version = [version]((& node --version).Trim().TrimStart('v'))
if ($version -lt [version]'22.19.0') { throw 'Install Node.js 22.19.0 or newer.' }

if ($InstallPiDependencies) {
    Push-Location $repo
    try {
        & npm.cmd ci --ignore-scripts
        if ($LASTEXITCODE -ne 0) { throw 'npm ci failed.' }
    } finally { Pop-Location }
}
if (-not (Test-Path (Join-Path $repo 'node_modules'))) {
    throw 'Run this script with -InstallPiDependencies first.'
}

$env:PI_DESKTOP_PI_SOURCE = $repo
& dotnet run --project (Join-Path $PSScriptRoot 'PiDesktop.csproj')
exit $LASTEXITCODE
