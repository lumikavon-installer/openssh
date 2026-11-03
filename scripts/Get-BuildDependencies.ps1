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
        # SourceForge sometimes sends a download page with a signed refresh URL.
        if ($Uri -match '^https://(?:[a-z0-9-]+\.)*sourceforge\.net/' -and
            (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ne $ExpectedHash) {
            $page = Get-Content -LiteralPath $partial -Raw
            $refresh = [regex]::Match($page, '(?i)<meta\s+http-equiv="refresh"\s+content="\d+;\s*url=([^"]+)"')
            if ($refresh.Success) {
                $downloadUri = [uri][Net.WebUtility]::HtmlDecode($refresh.Groups[1].Value)
                if ($downloadUri.Scheme -ne 'https' -or
                    ($downloadUri.Host -ne 'sourceforge.net' -and -not $downloadUri.Host.EndsWith('.sourceforge.net'))) {
                    throw 'SourceForge returned an unexpected download host.'
                }
                Invoke-WebRequest -Uri $downloadUri.AbsoluteUri -OutFile $partial -UseBasicParsing
            }
        }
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
