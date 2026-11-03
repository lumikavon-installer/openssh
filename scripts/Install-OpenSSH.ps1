# Requires Windows PowerShell 5.1. All runtime inputs are embedded in the EXE.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourceDir,
    [string]$TargetUser = '',
    [ValidateRange(1,65535)][int]$Port = 22
)
. "$PSScriptRoot\Common.ps1"

$installDir = Join-Path $env:ProgramFiles 'OpenSSH-Offline'
$dataDir = Join-Path $env:ProgramData 'OpenSSH-Offline'
$statePath = Join-Path $dataDir 'install-state.json'
$ruleName = 'OpenSSH-Offline-Server'
$backupDir = Join-Path $env:ProgramData ('OpenSSH-Offline-Backup-' + [guid]::NewGuid().ToString('N'))
$transactionStarted = $false
$transcribing = $false
$oldService = $null
$oldRule = $null
$hadInstall = $false
$hadData = $false
$success = $false

try {
    Assert-Administrator
    if (-not [Environment]::Is64BitProcess -or [Environment]::OSVersion.Version.Major -lt 10 -or [Environment]::OSVersion.Version.Build -lt 17763) {
        throw 'This package requires x64 Windows 10 version 1809 / Server 2019 (build 17763) or later and 64-bit PowerShell.'
    }
    foreach ($path in @($installDir, $dataDir, $backupDir)) { Assert-PlainDirectory $path }
    $hadInstall = Test-Path -LiteralPath $installDir
    $hadData = Test-Path -LiteralPath $dataDir
    foreach ($root in @($installDir, $dataDir)) {
        if (Test-Path $root) {
            $links = @(Get-ChildItem $root -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })
            if ($links.Count) { throw "Reparse points are not supported inside $root" }
        }
    }
    if (($hadInstall -or $hadData) -and -not (Test-Path $statePath)) {
        throw 'An unmanaged OpenSSH-Offline directory exists. Rename it before installing.'
    }
    $state = $null
    if (Test-Path $statePath) { $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json }

    # Resolve to a SID before changing any system state. No account is created.
    $localUser = $null
    if ([string]::IsNullOrWhiteSpace($TargetUser)) {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $canonical = $sid.Translate([Security.Principal.NTAccount]).Value
        try { $localUser = Get-LocalUser -SID $sid -ErrorAction Stop } catch {}
    } else {
        $requested = $TargetUser
        if ($requested.StartsWith('.\')) { $requested = $requested.Substring(2) }
        if ($requested.StartsWith("$env:COMPUTERNAME\", [StringComparison]::OrdinalIgnoreCase)) {
            $requested = $requested.Substring($env:COMPUTERNAME.Length + 1)
        }
        if (-not $requested.Contains('\') -and -not $requested.Contains('@')) {
            try { $localUser = Get-LocalUser -Name $requested -ErrorAction Stop }
            catch { throw "Windows cannot resolve the local account '$requested'. Check that the account exists and is enabled." }
            $sid = $localUser.SID
            $canonical = "$env:COMPUTERNAME\$($localUser.Name)"
        } else {
            $account = New-Object Security.Principal.NTAccount($requested)
            try { $sid = $account.Translate([Security.Principal.SecurityIdentifier]) }
            catch { throw "Windows cannot resolve the target account '$requested'. Check the account name and domain connectivity." }
            $canonical = $sid.Translate([Security.Principal.NTAccount]).Value
        }
    }
    if ($sid.Value -notmatch '^S-1-5-21-') { throw 'Choose a normal local or Active Directory Windows account.' }
    $parts = $canonical.Split('\', 2)
    $login = $canonical.ToLowerInvariant()
    if ($localUser) {
        if (-not $localUser.Enabled) { throw "The target account is disabled: $canonical" }
        $login = $localUser.Name.ToLowerInvariant()
    }
    if ($login -match '[\s"#*?!,]') { throw 'This account name cannot be represented safely as an SSH user pattern.' }

    $publicKeyFile = Join-Path $SourceDir 'id_rsa.pub'
    $key = ([IO.File]::ReadAllText($publicKeyFile)).Trim()
    if ($key -match '[\r\n]' -or $key -notmatch '^ssh-rsa [A-Za-z0-9+/]+={0,2}( .*)?$') {
        throw 'Expected exactly one RSA public key in id_rsa.pub.'
    }
    Invoke-Checked (Join-Path $SourceDir 'OpenSSH-Win64\ssh-keygen.exe') @('-l', '-f', $publicKeyFile)
    $oldService = Get-SshService
    if ($oldService -and $oldService.StartName -notin @('LocalSystem', 'NT AUTHORITY\LocalSystem')) {
        throw 'An existing sshd service uses a custom service account; automatic migration is not supported.'
    }
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
    foreach ($listener in $listeners) {
        if (-not $oldService -or $listener.OwningProcess -ne $oldService.ProcessId) {
            throw "TCP port $Port is already used by another process ($($listener.OwningProcess))."
        }
    }
    $oldRule = Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
    if ($oldRule -and -not $state) { throw "A firewall rule named $ruleName already exists without installer state." }

    New-Item -ItemType Directory -Path $backupDir | Out-Null
    Set-ProtectedAcl $backupDir
    if ($hadInstall) { Copy-Item -LiteralPath $installDir -Destination "$backupDir\install" -Recurse }
    if ($hadData) {
        New-Item -ItemType Directory "$backupDir\data" | Out-Null
        Get-ChildItem -LiteralPath $dataDir -Force | Where-Object { $_.Name -ne 'logs' } |
            Copy-Item -Destination "$backupDir\data" -Recurse
    }
    $transactionStarted = $true
    Stop-SshService
    if ($hadData -and (Test-Path "$dataDir\logs")) {
        Move-Item "$dataDir\logs" "$backupDir\data\logs"
    }
    New-Item -ItemType Directory -Path $installDir, $dataDir -Force | Out-Null
    Set-ProtectedAcl $installDir -ReadExecute
    Set-ProtectedAcl $dataDir -ReadExecute
    $logDir = Join-Path $dataDir 'logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    Set-ProtectedAcl $logDir
    Start-Transcript -Path (Join-Path $logDir ('install-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')) -Force | Out-Null
    $transcribing = $true
    Write-Host "Installing OpenSSH for $canonical (SSH login: $login), port $Port"

    Copy-Item -Path "$SourceDir\OpenSSH-Win64\*" -Destination $installDir -Recurse -Force
    New-Item -ItemType Directory -Path "$installDir\setup" -Force | Out-Null
    Copy-Item -Path "$PSScriptRoot\*.ps1" -Destination "$installDir\setup" -Force
    Get-ChildItem -LiteralPath $installDir -Recurse -Force | ForEach-Object { Set-ProtectedAcl $_.FullName -ReadExecute }

    $keyRoot = Join-Path $dataDir 'authorized_keys'
    $userKeyDir = Join-Path $keyRoot $sid.Value
    New-Item -ItemType Directory -Path $userKeyDir -Force | Out-Null
    Set-ProtectedAcl $keyRoot -ReadExecute
    Set-ProtectedAcl $userKeyDir
    $authorizedKeys = Join-Path $userKeyDir 'authorized_keys'
    $lines = @()
    if (Test-Path $authorizedKeys) { $lines = @(Get-Content -LiteralPath $authorizedKeys) }
    $keyBody = ($key -split '\s+')[1]
    $alreadyPresent = @($lines | Where-Object { $_ -match ('^\s*ssh-rsa\s+' + [regex]::Escape($keyBody) + '(\s|$)') }).Count -gt 0
    if (-not $alreadyPresent) { $lines += $key }
    Write-Utf8File $authorizedKeys (($lines -join "`r`n") + "`r`n")
    Set-ProtectedAcl $authorizedKeys

    $users = @()
    if ($state) { $users = @($state.Users | Where-Object { $_.Sid -ne $sid.Value }) }
    $users += [pscustomobject]@{Sid=$sid.Value; Login=$login; Account=$canonical}

    # Generate unique host keys on the destination. They are never shipped in the installer.
    foreach ($type in @('rsa', 'ecdsa', 'ed25519')) {
        $hostKey = Join-Path $dataDir "ssh_host_${type}_key"
        if (-not (Test-Path $hostKey)) {
            # Start-Process preserves the empty passphrase argument in Windows PowerShell 5.1.
            $process = Start-Process -FilePath "$installDir\ssh-keygen.exe" -ArgumentList "-q -t $type -N `"`" -f `"$hostKey`"" -Wait -PassThru -NoNewWindow
            if ($process.ExitCode -ne 0) { throw "Host key generation failed: $type" }
        }
        Set-ProtectedAcl $hostKey
        Set-ProtectedAcl "$hostKey.pub" -ReadExecute
    }

    $sshPath = $dataDir.Replace('\', '/')
    $config = @(
        '# Managed by OpenSSH Offline Setup; changes are regenerated on reinstall.',
        "Port $Port",
        'AddressFamily any',
        "HostKey `"$sshPath/ssh_host_rsa_key`"",
        "HostKey `"$sshPath/ssh_host_ecdsa_key`"",
        "HostKey `"$sshPath/ssh_host_ed25519_key`"",
        'PubkeyAuthentication yes',
        'PasswordAuthentication no',
        'PermitEmptyPasswords no',
        'AuthenticationMethods publickey',
        'AuthorizedKeysFile none',
        ('AllowUsers ' + (($users | ForEach-Object { $_.Login }) -join ' ')),
        'SyslogFacility LOCAL0',
        'LogLevel INFO',
        ('Subsystem sftp "' + $installDir.Replace('\', '/') + '/sftp-server.exe"')
    )
    foreach ($user in $users) {
        $config += "Match User $($user.Login)"
        $config += "    AuthorizedKeysFile `"$sshPath/authorized_keys/$($user.Sid)/authorized_keys`""
    }
    $configPath = Join-Path $dataDir 'sshd_config'
    Write-Utf8File $configPath (($config -join "`r`n") + "`r`n")
    Set-ProtectedAcl $configPath -ReadExecute
    Invoke-Checked "$installDir\sshd.exe" @('-t', '-f', $configPath)

    $binaryPath = "`"$installDir\sshd.exe`" -f `"$configPath`" -E `"$logDir\sshd.log`""
    if ($oldService) {
        Set-ServiceBinaryPath $binaryPath
    } else {
        New-Service -Name sshd -DisplayName 'OpenSSH SSH Server (Offline)' -BinaryPathName $binaryPath -StartupType Automatic | Out-Null
        Invoke-Checked "$env:WINDIR\System32\sc.exe" @('privs', 'sshd', 'SeAssignPrimaryTokenPrivilege/SeTcbPrivilege/SeBackupPrivilege/SeRestorePrivilege/SeImpersonatePrivilege')
    }
    Set-Service sshd -StartupType Automatic
    if ($oldRule) { Remove-NetFirewallRule -Name $ruleName }
    New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Offline Server' -Enabled True -Direction Inbound -Protocol TCP -LocalPort $Port -Program "$installDir\sshd.exe" -Action Allow -Profile Any | Out-Null
    Start-Service sshd
    (Get-Service sshd).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $pidSsh = (Get-SshService).ProcessId
        $listening = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -eq $pidSsh })
        if ($listening.Count -gt 0) { break }
        Start-Sleep -Milliseconds 300
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($listening.Count -eq 0) { throw "sshd did not listen on port $Port. Check $logDir\sshd.log" }

    $originalService = $null
    if ($state) { $originalService = $state.OriginalService }
    elseif ($oldService) {
        $originalService = [pscustomobject]@{PathName=$oldService.PathName; StartMode=$oldService.StartMode; WasRunning=($oldService.State -eq 'Running')}
    }
    $newState = [ordered]@{Version='10.4.0.0p1-Preview'; InstallDir=$installDir; Port=$Port; Users=$users; OriginalService=$originalService}
    Write-Utf8File $statePath ($newState | ConvertTo-Json -Depth 6)
    Set-ProtectedAcl $statePath
    $connectionText = "OpenSSH Server installed successfully.`r`nSSH username: $login`r`nPort: $Port`r`nFrom the source PC:`r`nssh -i ~/.ssh/id_rsa -p $Port -l $login <SERVER_IP>`r`nConfig: $configPath`r`nPublic key: $authorizedKeys`r`nLogs: $logDir`r`n"
    Write-Utf8File "$installDir\CONNECTION.txt" $connectionText
    Set-ProtectedAcl "$installDir\CONNECTION.txt" -ReadExecute
    Write-Host $connectionText
    Stop-Transcript | Out-Null
    $transcribing = $false
    $success = $true
    Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
} catch {
    $failure = $_.Exception.Message
    Write-Host "INSTALL FAILED: $failure"
    if ($transcribing) { Stop-Transcript | Out-Null; $transcribing = $false }
    try {
        $failureLog = Join-Path $env:ProgramData 'OpenSSH-Offline-last-failure.log'
        Write-Utf8File $failureLog ((Get-Date -Format o) + "`r`n" + ($_ | Out-String))
        Set-ProtectedAcl $failureLog
    } catch { Write-Host 'Could not write the failure log.' }
    if ($transactionStarted -and -not $success) {
        try {
            Stop-SshService
            if (Test-Path "$dataDir\logs") {
                Get-ChildItem "$dataDir\logs" -File | ForEach-Object { Get-Content $_.FullName -ErrorAction SilentlyContinue } | Out-File $failureLog -Encoding utf8 -Append
            }
            Add-Content $failureLog $failure
            Set-ProtectedAcl $failureLog
            if ($oldService) { Set-ServiceDefinition $oldService }
            elseif (Get-Service sshd -ErrorAction SilentlyContinue) { Invoke-Checked "$env:WINDIR\System32\sc.exe" @('delete', 'sshd') }
            Remove-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
            if (Test-Path $installDir) { Remove-Item $installDir -Recurse -Force }
            if (Test-Path $dataDir) { Remove-Item $dataDir -Recurse -Force }
            if ($hadInstall) {
                Move-Item "$backupDir\install" $installDir
                Set-ProtectedAcl $installDir -ReadExecute
                Get-ChildItem $installDir -Recurse -Force | ForEach-Object { Set-ProtectedAcl $_.FullName -ReadExecute }
            }
            if ($hadData) {
                Move-Item "$backupDir\data" $dataDir
                if (-not (Test-Path "$dataDir\logs")) { New-Item -ItemType Directory "$dataDir\logs" -Force | Out-Null }
                Set-ProtectedAcl $dataDir -ReadExecute
                Get-ChildItem $dataDir -Recurse -Force | ForEach-Object {
                    $readable = $_.Name -eq 'sshd_config' -or $_.Name -like '*.pub' -or $_.FullName -eq "$dataDir\authorized_keys"
                    Set-ProtectedAcl $_.FullName -ReadExecute:$readable
                }
            }
            if ($oldRule -and $state) {
                New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Offline Server' -Enabled True -Direction Inbound -Protocol TCP -LocalPort $state.Port -Program "$installDir\sshd.exe" -Action Allow -Profile Any | Out-Null
            } elseif ($oldRule -and $oldRule.RuleData) {
                $oldRule | New-NetFirewallRule | Out-Null
            }
            if ($oldService -and $oldService.State -eq 'Running') { Start-Service sshd }
            Remove-Item $backupDir -Recurse -Force
            Write-Host 'Previous service and files restored.'
        } catch { Write-Host "Rollback error: $($_.Exception.Message). Backup: $backupDir" }
    } elseif (-not $transactionStarted -and (Test-Path $backupDir)) {
        Remove-Item $backupDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    exit 1
}
