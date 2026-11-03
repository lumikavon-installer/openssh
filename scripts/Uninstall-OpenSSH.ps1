[CmdletBinding()]
param()
. "$PSScriptRoot\Common.ps1"
try {
    Assert-Administrator
    $dataDir = Join-Path $env:ProgramData 'OpenSSH-Offline'
    $statePath = Join-Path $dataDir 'install-state.json'
    if (-not (Test-Path $statePath)) { throw 'Installer state is missing; service removal was cancelled.' }
    $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    $service = Get-SshService
    if ($service -and $service.PathName -notlike ('"' + $state.InstallDir + '\sshd.exe"*')) {
        throw 'sshd now belongs to another installation; service removal was cancelled.'
    }
    Stop-SshService
    if ($state.OriginalService) {
        Set-ServiceDefinition $state.OriginalService
        if ($state.OriginalService.WasRunning) { Start-Service sshd }
    } elseif ($service) {
        Invoke-Checked "$env:WINDIR\System32\sc.exe" @('delete', 'sshd')
    }
    Remove-NetFirewallRule -Name 'OpenSSH-Offline-Server' -ErrorAction SilentlyContinue
    # Keep unique host keys and enrolled public keys for a future reinstall.
    Write-Host "Uninstalled. Configuration and keys retained in $dataDir."
    exit 0
} catch {
    Write-Host "UNINSTALL FAILED: $($_.Exception.Message)"
    exit 1
}
