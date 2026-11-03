[CmdletBinding()]
param(
    [string]$InputDir = 'C:\OpenSSH-Test',
    [string]$ResultDir = 'C:\OpenSSH-Results',
    [switch]$SkipNetworkCheck,
    [switch]$NoShutdown
)
$ErrorActionPreference = 'Stop'
$root = $InputDir
$output = $ResultDir
$testExitCode = 0
New-Item -ItemType Directory $output -Force | Out-Null
Start-Transcript "$output\transcript.log" -Force
$results = New-Object Collections.Generic.List[object]
function Check([string]$Name, [bool]$Condition) {
    $results.Add([pscustomobject]@{Name=$Name; Passed=$Condition})
    Write-Host "$Name : $Condition"
    if (-not $Condition) { throw "FAILED: $Name" }
}
function Run-Installer([string]$Name, [string]$Options = '/S') {
    $p = Start-Process "$root\$Name" -ArgumentList $Options -Wait -PassThru
    Write-Host "Installer exit: $($p.ExitCode)"
    return $p.ExitCode
}
function Test-Login([string]$User) {
    $savedPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $text = & 'C:\Program Files\OpenSSH-Offline\ssh.exe' -F NUL -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o LogLevel=ERROR -o ConnectTimeout=10 -i 'C:\test-client-key' -p 22222 -l $User 127.0.0.1 'echo OFFLINE_SSH_OK' 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $savedPreference
    Write-Host ($text -join "`n")
    Check "Key login: $User" ($exitCode -eq 0 -and ($text -join "`n") -match 'OFFLINE_SSH_OK')
}
function Test-Sftp([string]$User) {
    $source = Join-Path $env:TEMP 'openssh-sftp-source.txt'
    $download = Join-Path $env:TEMP 'openssh-sftp-download.txt'
    $batch = Join-Path $env:TEMP 'openssh-sftp-batch.txt'
    $expected = [guid]::NewGuid().ToString()
    Set-Content -LiteralPath $source -Value $expected -NoNewline
    Set-Content -LiteralPath $batch -Value @("put `"$source`" offline-sftp-test.txt", "get offline-sftp-test.txt `"$download`"")
    $savedPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $text = & 'C:\Program Files\OpenSSH-Offline\sftp.exe' -F NUL -b $batch -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o LogLevel=ERROR -o ConnectTimeout=10 -i 'C:\test-client-key' -P 22222 "$User@127.0.0.1" 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = $savedPreference
    Write-Host ($text -join "`n")
    Check "SFTP upload/download: $User" ($code -eq 0 -and (Test-Path $download) -and (Get-Content $download -Raw).Trim() -eq $expected)
}
try {
    # Copy only the throwaway test identity into this disposable VM.
    Copy-Item "$root\test-client-key" 'C:\test-client-key'
    & icacls.exe 'C:\test-client-key' /inheritance:r /grant:r "$($env:USERNAME):(R)" | Out-Host
    if (-not $SkipNetworkCheck) {
        Check 'Offline: no default network route' (@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue).Count -eq 0)
    }
    $production = 'OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe'
    Check 'Production package installs offline' ((Run-Installer $production '/S /PORT=22222') -eq 0)
    $data = 'C:\ProgramData\OpenSSH-Offline'
    $state = Get-Content "$data\install-state.json" -Raw | ConvertFrom-Json
    $keyFile = "$data\authorized_keys\$($state.Users[0].Sid)\authorized_keys"
    Check 'Embedded real public key matches' ((Get-Content $keyFile -Raw).Trim() -eq (Get-Content "$root\real-id_rsa.pub" -Raw).Trim())
    Check 'Service runs automatically' ((Get-Service sshd).Status -eq 'Running' -and (Get-CimInstance Win32_Service -Filter "Name='sshd'").StartMode -eq 'Auto')
    Check 'Firewall rule installed' ($null -ne (Get-NetFirewallRule -Name OpenSSH-Offline-Server))
    $acl = Get-Acl $keyFile
    Check 'Key ACL is protected' $acl.AreAccessRulesProtected
    $sids = @($acl.Access | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value })
    Check 'Key ACL allows only administrators and SYSTEM' (@($sids | Where-Object { $_ -notin @('S-1-5-32-544', 'S-1-5-18') }).Count -eq 0)
    $hostKeyHash = (Get-FileHash "$data\ssh_host_ed25519_key").Hash
    Check 'Repeat install succeeds' ((Run-Installer $production '/S /PORT=22222') -eq 0)
    Check 'Repeat install does not duplicate key' (@(Get-Content $keyFile | Where-Object { $_ -match '^ssh-rsa ' }).Count -eq 1)
    Check 'Repeat install retains host identity' ((Get-FileHash "$data\ssh_host_ed25519_key").Hash -eq $hostKeyHash)
    # Same code, different embedded key, to exercise authentication without using the user's private key.
    Check 'Test-key package installs' ((Run-Installer 'Test-Key-Setup.exe' '/S /PORT=22222') -eq 0)
    Test-Login $env:USERNAME
    Test-Sftp $env:USERNAME
    $password = ConvertTo-SecureString ('Test-' + [guid]::NewGuid().ToString('N') + '!9a') -AsPlainText -Force
    New-LocalUser -Name 'offlineuser' -Password $password | Out-Null
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'offlineuser'
    Check 'Standard user enrollment succeeds' ((Run-Installer 'Test-Key-Setup.exe' '/S /PORT=22222 /USER=offlineuser') -eq 0)
    Test-Login 'offlineuser'
    Test-Sftp 'offlineuser'
    Test-Login $env:USERNAME
    $before = (Get-FileHash "$data\sshd_config").Hash
    Check 'Invalid account fails with nonzero exit' ((Run-Installer $production '/S /USER=definitely_missing_account') -ne 0)
    Check 'Failed preflight preserves configuration' ((Get-FileHash "$data\sshd_config").Hash -eq $before)
    Test-Login $env:USERNAME
    $u = Start-Process 'C:\Program Files\OpenSSH-Offline\Uninstall.exe' -ArgumentList '/S' -Wait -PassThru
    Check 'Uninstall exit code' ($u.ExitCode -eq 0)
    Check 'Uninstall removes installer directory' (-not (Test-Path 'C:\Program Files\OpenSSH-Offline'))
    Check 'Uninstall removes owned service' ($null -eq (Get-Service sshd -ErrorAction SilentlyContinue))
    Check 'Uninstall removes firewall rule' ($null -eq (Get-NetFirewallRule -Name OpenSSH-Offline-Server -ErrorAction SilentlyContinue))
    Check 'Uninstall retains host identity' ((Get-FileHash "$data\ssh_host_ed25519_key").Hash -eq $hostKeyHash)
    Check 'Reinstall after uninstall succeeds' ((Run-Installer $production '/S /PORT=22222') -eq 0)
    Check 'Reinstall after uninstall keeps host key' ((Get-FileHash "$data\ssh_host_ed25519_key").Hash -eq $hostKeyHash)

    # Force a failure after the live service has been stopped and replaced files copied.
    # Replacing sshd.exe with ssh-keygen.exe makes the sshd configuration check fail.
    $broken = 'C:\Broken-Source'
    New-Item -ItemType Directory "$broken\OpenSSH-Win64" -Force | Out-Null
    Copy-Item 'C:\Program Files\OpenSSH-Offline\*' "$broken\OpenSSH-Win64" -Recurse -Force
    Copy-Item "$root\real-id_rsa.pub" "$broken\id_rsa.pub"
    Copy-Item "$broken\OpenSSH-Win64\ssh-keygen.exe" "$broken\OpenSSH-Win64\sshd.exe" -Force
    Copy-Item 'C:\Program Files\OpenSSH-Offline\setup' "$broken\scripts" -Recurse
    $beforeRollback = (Get-FileHash "$data\sshd_config").Hash
    $p = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$broken\scripts\Install-OpenSSH.ps1`" -SourceDir `"$broken`" -Port 22222" -Wait -PassThru
    Check 'Mid-install failure is reported' ($p.ExitCode -ne 0)
    Check 'Rollback restores running service' ((Get-Service sshd).Status -eq 'Running')
    Check 'Rollback restores configuration' ((Get-FileHash "$data\sshd_config").Hash -eq $beforeRollback)
    Test-Login $env:USERNAME

    # Exercise the case where a pre-existing SSH service was installed by another owner.
    $u = Start-Process 'C:\Program Files\OpenSSH-Offline\Uninstall.exe' -ArgumentList '/S' -Wait -PassThru
    Check 'Second uninstall succeeds' ($u.ExitCode -eq 0)
    if (Test-Path 'C:\Program Files\OpenSSH-Offline') {
        Remove-Item 'C:\Program Files\OpenSSH-Offline' -Recurse -Force
    }
    Remove-Item $data -Recurse -Force
    $originalPath = 'C:\Windows\System32\OpenSSH\sshd.exe'
    New-Service sshd -BinaryPathName $originalPath -StartupType Manual | Out-Null
    Check 'Existing service migration succeeds' ((Run-Installer $production '/S /PORT=22222') -eq 0)
    $migratedState = Get-Content "$data\install-state.json" -Raw | ConvertFrom-Json
    Check 'Original service definition saved' ($migratedState.OriginalService.PathName -eq $originalPath)
    $u = Start-Process 'C:\Program Files\OpenSSH-Offline\Uninstall.exe' -ArgumentList '/S' -Wait -PassThru
    Check 'Migration uninstall succeeds' ($u.ExitCode -eq 0)
    $restored = Get-CimInstance Win32_Service -Filter "Name='sshd'"
    Check 'Original service definition restored' ($restored.PathName -eq $originalPath -and $restored.StartMode -eq 'Manual' -and $restored.State -eq 'Stopped')
    $results | ConvertTo-Json | Set-Content "$output\results.json" -Encoding UTF8
    Set-Content "$output\status.txt" 'PASS'
} catch {
    $testExitCode = 1
    $_ | Format-List * -Force | Out-String | Write-Host
    $results | ConvertTo-Json | Set-Content "$output\results.json" -Encoding UTF8
    Set-Content "$output\status.txt" "FAIL: $($_.Exception.Message)"
    if (Test-Path 'C:\ProgramData\OpenSSH-Offline-last-failure.log') { Copy-Item 'C:\ProgramData\OpenSSH-Offline-last-failure.log' $output -Force }
} finally {
    Stop-Transcript
    if (-not $NoShutdown) { shutdown.exe /s /t 2 }
}
exit $testExitCode
