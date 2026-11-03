[CmdletBinding()]
param(
    [string]$PublicKeyPath = '',
    [string]$OutputFile = '',
    [string]$MakeNsis = ''
)
$ErrorActionPreference = 'Stop'
if (-not $PublicKeyPath) { $PublicKeyPath = Join-Path $PSScriptRoot 'keys\id_rsa.pub' }
if (-not $OutputFile) { $OutputFile = Join-Path $PSScriptRoot 'dist\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe' }
if (-not $MakeNsis) { $MakeNsis = Join-Path $PSScriptRoot 'tools\nsis-3.13\bin\makensis.exe' }
$expectedHash = 'B67FF8BECD203502190EC42AC7787C24C2CD3325ED7700485FE7A1C83D2A7957'
$archive = "$PSScriptRoot\downloads\OpenSSH-Win64.zip"
if (-not (Test-Path $MakeNsis)) { throw "NSIS compiler missing: $MakeNsis" }
if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne $expectedHash) { throw 'OpenSSH archive hash mismatch.' }
$key = [IO.File]::ReadAllText((Resolve-Path $PublicKeyPath)).Trim()
if ($key -match '[\r\n]' -or $key -notmatch '^ssh-rsa [A-Za-z0-9+/]+={0,2}( .*)?$') { throw 'Expected one RSA public key.' }
# Re-extract the verified source on every build.
if (Test-Path "$PSScriptRoot\payload\OpenSSH-Win64") { Remove-Item "$PSScriptRoot\payload\OpenSSH-Win64" -Recurse -Force }
Expand-Archive -LiteralPath $archive -DestinationPath "$PSScriptRoot\payload" -Force
& "$PSScriptRoot\payload\OpenSSH-Win64\ssh-keygen.exe" -lf $PublicKeyPath
if ($LASTEXITCODE -ne 0) { throw 'Invalid public key.' }
# Windows PowerShell 5.1 needs a BOM to read any non-ASCII script text correctly.
Get-ChildItem "$PSScriptRoot\scripts\*.ps1" | ForEach-Object {
    $text = [IO.File]::ReadAllText($_.FullName)
    [IO.File]::WriteAllText($_.FullName, $text, (New-Object Text.UTF8Encoding($true)))
}
New-Item -ItemType Directory -Path (Split-Path $OutputFile -Parent) -Force | Out-Null
# Do not leave a public-key fingerprint file next to the private test identity.
Remove-Item "$OutputFile.sha256" -Force -ErrorAction SilentlyContinue
& $MakeNsis /V3 /INPUTCHARSET UTF8 "/DROOT=$PSScriptRoot" "/DKEY_FILE=$((Resolve-Path $PublicKeyPath).Path)" "/DOUTPUT_FILE=$OutputFile" "$PSScriptRoot\installer\OpenSSH-Offline.nsi"
if ($LASTEXITCODE -ne 0) { throw 'NSIS compilation failed.' }
$hash = (Get-FileHash $OutputFile -Algorithm SHA256).Hash.ToLowerInvariant()
if ($OutputFile -eq (Join-Path $PSScriptRoot 'dist\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe')) {
    "$hash  $([IO.Path]::GetFileName($OutputFile))" | Set-Content "$OutputFile.sha256" -Encoding ascii
}
Get-Item $OutputFile | Select-Object FullName, Length
