Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Write-Utf8File([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
}

function Invoke-Checked([string]$File, [string[]]$Arguments) {
    $output = & $File @Arguments 2>&1
    $code = $LASTEXITCODE
    if ($output) { $output | ForEach-Object { Write-Host $_ } }
    if ($code -ne 0) { throw "$File failed (exit $code)." }
}

function Set-ProtectedAcl([string]$Path, [switch]$ReadExecute) {
    $isDir = (Get-Item -LiteralPath $Path -Force).PSIsContainer
    if ($isDir) { $acl = New-Object Security.AccessControl.DirectorySecurity }
    else { $acl = New-Object Security.AccessControl.FileSecurity }
    $acl.SetAccessRuleProtection($true, $false)
    $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $system = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
    $acl.SetOwner($admins)
    $inherit = [Security.AccessControl.InheritanceFlags]::None
    if ($isDir) { $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit' }
    foreach ($sid in @($admins, $system)) {
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', $inherit, 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    if ($ReadExecute) {
        $users = New-Object Security.Principal.SecurityIdentifier('S-1-5-11')
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($users, 'ReadAndExecute', $inherit, 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Assert-PlainDirectory([string]$Path) {
    $cursor = [IO.Path]::GetFullPath($Path)
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Expected a regular directory, not a file or reparse point: $cursor"
            }
        }
        $parent = Split-Path $cursor -Parent
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
}

function Get-SshService {
    Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction Stop
}

function Set-ServiceBinaryPath([string]$PathName) {
    if (-not ('OpenSSHServiceControl' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class OpenSSHServiceControl {
    [DllImport("advapi32.dll", EntryPoint="OpenSCManagerW", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr OpenSCManager(string machine, string database, uint access);
    [DllImport("advapi32.dll", EntryPoint="OpenServiceW", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr OpenService(IntPtr manager, string name, uint access);
    [DllImport("advapi32.dll", EntryPoint="ChangeServiceConfigW", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern bool ChangeServiceConfig(IntPtr service, uint serviceType, uint startType, uint errorControl,
        string binaryPath, IntPtr loadOrderGroup, IntPtr tagId, IntPtr dependencies, IntPtr startName,
        IntPtr password, IntPtr displayName);
    [DllImport("advapi32.dll", SetLastError=true)]
    private static extern bool CloseServiceHandle(IntPtr handle);

    public static void SetBinaryPath(string binaryPath) {
        IntPtr manager = OpenSCManager(null, null, 0x0001);
        if (manager == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            IntPtr service = OpenService(manager, "sshd", 0x0002);
            if (service == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                if (!ChangeServiceConfig(service, 0xffffffff, 0xffffffff, 0xffffffff, binaryPath,
                    IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
            } finally { CloseServiceHandle(service); }
        } finally { CloseServiceHandle(manager); }
    }
}
'@
    }
    [OpenSSHServiceControl]::SetBinaryPath($PathName)
}

function Stop-SshService {
    $svc = Get-Service sshd -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Stopped') {
        Stop-Service sshd -Force
        (Get-Service sshd).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    }
}

function Set-ServiceDefinition($Definition) {
    Set-ServiceBinaryPath $Definition.PathName
    $mode = switch ($Definition.StartMode) { 'Auto' { 'Automatic' } 'Disabled' { 'Disabled' } default { 'Manual' } }
    $result = Invoke-CimMethod -InputObject (Get-SshService) -MethodName ChangeStartMode -Arguments @{StartMode=$mode}
    if ($result.ReturnValue -ne 0) { throw "Restoring sshd startup mode failed (Win32 error $($result.ReturnValue))." }
}

function Assert-Administrator {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Administrator privileges are required.'
    }
}
