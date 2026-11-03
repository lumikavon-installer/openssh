# This suite changes services, firewall rules, and local users on a disposable runner.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Run-CI.ps1 requires a disposable GitHub-hosted Windows runner. Use Run-Sandbox.ps1 locally.'
}
$root = Split-Path $PSScriptRoot -Parent
$inputDir = Join-Path $root 'build\ci-input'
$resultDir = Join-Path $root 'build\ci-results'
New-Item -ItemType Directory -Path $inputDir, $resultDir -Force | Out-Null
$production = Join-Path $root 'dist\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe'
if (-not (Test-Path -LiteralPath $production)) { throw 'Build the production installer before running CI tests.' }

# Start with no SSH server, as in the offline Windows Sandbox tests.
if (Get-Service sshd -ErrorAction SilentlyContinue) {
    Stop-Service sshd -Force
    & "$env:WINDIR\System32\sc.exe" delete sshd
    if ($LASTEXITCODE -ne 0) { throw 'Could not remove the runner image SSH service.' }
}
$testKey = Join-Path $inputDir 'test-client-key'
try {
    $process = Start-Process -FilePath "$root\payload\OpenSSH-Win64\ssh-keygen.exe" -ArgumentList "-q -t rsa -b 3072 -N `"`" -f `"$testKey`"" -Wait -PassThru -NoNewWindow
    if ($process.ExitCode -ne 0) { throw 'Test key generation failed.' }
    & "$root\build.ps1" -PublicKeyPath "$testKey.pub" -OutputFile "$inputDir\Test-Key-Setup.exe"
    Copy-Item -LiteralPath $production -Destination $inputDir -Force
    Copy-Item -LiteralPath "$root\keys\id_rsa.pub" -Destination "$inputDir\real-id_rsa.pub" -Force
    & powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PSScriptRoot\Sandbox-Test.ps1" -InputDir $inputDir -ResultDir $resultDir -SkipNetworkCheck -NoShutdown
    if ($LASTEXITCODE -ne 0) { throw 'Windows installer integration tests failed.' }
    if ((Get-Content -LiteralPath "$resultDir\status.txt" -Raw).Trim() -ne 'PASS') {
        throw 'Windows installer integration tests did not report PASS.'
    }
    $checks = @(Get-Content -LiteralPath "$resultDir\results.json" -Raw | ConvertFrom-Json)
    if (-not $checks.Count -or @($checks | Where-Object { -not $_.Passed }).Count -gt 0) {
        throw 'Windows installer integration results are incomplete or contain failures.'
    }
    Write-Host "Passed $($checks.Count) Windows installer integration checks."
} finally {
    Remove-Item -LiteralPath $testKey, "$testKey.pub", 'C:\test-client-key' -Force -ErrorAction SilentlyContinue
}
