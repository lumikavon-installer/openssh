[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path $PSScriptRoot -Parent
$manifest = Get-Content -LiteralPath "$root\downloads\sources.json" -Raw | ConvertFrom-Json

function Get-VerifiedArchive([string]$Uri, [string]$Path, [string]$ExpectedHash) {
    if (Test-Path -LiteralPath $Path) {
        if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $ExpectedHash) {
            Write-Host "Using verified archive: $Path"
            return
        }
        throw "Existing archive has an unexpected SHA-256: $Path"
    }
    $partial = "$Path.partial"
    try {
        Invoke-WebRequest -Uri $Uri -OutFile $partial -UseBasicParsing
        if ((Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ne $ExpectedHash) {
            throw "Downloaded archive has an unexpected SHA-256: $Uri"
        }
        Move-Item -LiteralPath $partial -Destination $Path
    } finally {
        Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    }
}

New-Item -ItemType Directory -Path "$root\downloads", "$root\tools" -Force | Out-Null
Get-VerifiedArchive $manifest.OpenSSH.Source "$root\downloads\OpenSSH-Win64.zip" $manifest.OpenSSH.SHA256
$nsisArchive = "$root\downloads\nsis-$($manifest.NSIS.Version).zip"
Get-VerifiedArchive $manifest.NSIS.Source $nsisArchive $manifest.NSIS.SHA256
Expand-Archive -LiteralPath $nsisArchive -DestinationPath "$root\tools" -Force
if (-not (Test-Path -LiteralPath "$root\tools\nsis-$($manifest.NSIS.Version)\Bin\makensis.exe")) {
    throw 'The verified NSIS archive did not contain the expected compiler.'
}
