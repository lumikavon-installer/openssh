$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$inputDir = Join-Path $root 'build\sandbox-input'
$resultDir = Join-Path $root 'build\sandbox-results'
New-Item -ItemType Directory -Path $inputDir, $resultDir -Force | Out-Null
Get-ChildItem -LiteralPath $resultDir -Force | Remove-Item -Recurse -Force
$testKey = Join-Path $inputDir 'test-client-key'
if (-not (Test-Path $testKey)) {
    $p = Start-Process -FilePath "$root\payload\OpenSSH-Win64\ssh-keygen.exe" -ArgumentList "-q -t rsa -b 3072 -N `"`" -f `"$testKey`"" -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw 'Test key generation failed.' }
}
& "$root\build.ps1"
& "$root\build.ps1" -PublicKeyPath "$testKey.pub" -OutputFile "$inputDir\Test-Key-Setup.exe"
Copy-Item "$root\dist\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe" $inputDir -Force
Copy-Item "$root\keys\id_rsa.pub" "$inputDir\real-id_rsa.pub" -Force
Copy-Item "$PSScriptRoot\Sandbox-Test.ps1" $inputDir -Force
$wsb = @"
<Configuration>
  <Networking>Disable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    <MappedFolder><HostFolder>$inputDir</HostFolder><SandboxFolder>C:\OpenSSH-Test</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$resultDir</HostFolder><SandboxFolder>C:\OpenSSH-Results</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder>
  </MappedFolders>
  <LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\OpenSSH-Test\Sandbox-Test.ps1</Command></LogonCommand>
</Configuration>
"@
$config = Join-Path $root 'build\OpenSSH-Offline-Test.wsb'
[IO.File]::WriteAllText($config, $wsb, (New-Object Text.UTF8Encoding($false)))
$sandbox = Start-Process "$env:WINDIR\System32\WindowsSandbox.exe" -ArgumentList "`"$config`"" -PassThru -Wait
Write-Output "Windows Sandbox exit: $($sandbox.ExitCode)"
if (-not $sandbox.HasExited) { $sandbox.WaitForExit() }
$deadline = [DateTime]::UtcNow.AddMinutes(10)
while (-not (Test-Path "$resultDir\status.txt") -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Seconds 2
}
$hasResults = Test-Path "$resultDir\status.txt"
if ($hasResults) {
    Get-Content "$resultDir\status.txt"
    if (Test-Path "$resultDir\results.json") { Get-Content "$resultDir\results.json" }
}
$status = if ($hasResults) { (Get-Content "$resultDir\status.txt" -Raw).Trim() } else { 'MISSING' }
$checks = @()
if (Test-Path "$resultDir\results.json") { $checks = @(Get-Content "$resultDir\results.json" -Raw | ConvertFrom-Json) }
$shutdownDeadline = [DateTime]::UtcNow.AddMinutes(2)
do {
    $sessions = @(Get-CimInstance Win32_Process -Filter "Name='WindowsSandboxRemoteSession.exe'" |
        Where-Object { $_.CommandLine -like "*$config*" })
    if ($sessions.Count -eq 0) { break }
    Start-Sleep -Seconds 1
} while ([DateTime]::UtcNow -lt $shutdownDeadline)
if ($sessions.Count -gt 0) { throw 'Sandbox has not shut down; test inputs were kept for diagnosis.' }
Remove-Item $inputDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $config -Force -ErrorAction SilentlyContinue
if ($status -eq 'MISSING') { throw 'Sandbox did not produce a test result.' }
if ($status -ne 'PASS') { throw 'One or more offline sandbox checks failed.' }
if (-not $checks.Count -or @($checks | Where-Object { -not $_.Passed }).Count -gt 0) {
    throw 'Sandbox test results are incomplete or contain failures.'
}
