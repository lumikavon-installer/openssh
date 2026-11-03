Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"

!ifndef ROOT
!define ROOT ".."
!endif
!ifndef KEY_FILE
!define KEY_FILE "${ROOT}\keys\id_rsa.pub"
!endif
!ifndef OUTPUT_FILE
!define OUTPUT_FILE "${ROOT}\dist\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe"
!endif

Name "OpenSSH Server 离线安装"
OutFile "${OUTPUT_FILE}"
InstallDir "$PROGRAMFILES64\OpenSSH-Offline"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
SetCompressorDictSize 32
ShowInstDetails show
ShowUninstDetails show
AutoCloseWindow false
VIProductVersion "10.4.0.0"
VIAddVersionKey /LANG=2052 "ProductName" "OpenSSH Server Offline Setup"
VIAddVersionKey /LANG=2052 "FileDescription" "OpenSSH Server 离线安装与公钥配置"
VIAddVersionKey /LANG=2052 "FileVersion" "10.4.0.0"
VIAddVersionKey /LANG=2052 "LegalCopyright" "OpenSSH contributors; see bundled LICENSE.txt and NOTICE.txt"

!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

Var TargetUser
Var Port
Var Parameters
Var Result
Var Output

Function .onInit
    ${IfNot} ${RunningX64}
        MessageBox MB_ICONSTOP "本安装包仅支持 x64 Windows。" /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
    ${IfNot} ${AtLeastWin10}
        MessageBox MB_ICONSTOP "需要 Windows 10/11 或 Windows Server 2019 及以上系统。" /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
    ReadEnvStr $0 PROCESSOR_ARCHITECTURE
    ReadEnvStr $1 PROCESSOR_ARCHITEW6432
    ${If} $0 == "ARM64"
    ${OrIf} $1 == "ARM64"
        MessageBox MB_ICONSTOP "本安装包为 Intel/AMD x64 版本，不适用于 ARM64。" /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
    SetRegView 64
    SetShellVarContext all
    StrCpy $INSTDIR "$PROGRAMFILES64\OpenSSH-Offline"
    StrCpy $TargetUser ""
    StrCpy $Port "22"
    ${GetParameters} $Parameters
    ${GetOptions} $Parameters "/USER=" $TargetUser
    ClearErrors
    ${GetOptions} $Parameters "/PORT=" $0
    ${IfNot} ${Errors}
        StrCpy $Port $0
    ${EndIf}
    ClearErrors
FunctionEnd

Section "Install"
    InitPluginsDir
    SetOutPath "$PLUGINSDIR\package\OpenSSH-Win64"
    File /r "${ROOT}\payload\OpenSSH-Win64\*"
    SetOutPath "$PLUGINSDIR\package"
    File /oname=id_rsa.pub "${KEY_FILE}"
    SetOutPath "$PLUGINSDIR\package\scripts"
    File "${ROOT}\scripts\Common.ps1"
    File "${ROOT}\scripts\Install-OpenSSH.ps1"
    File "${ROOT}\scripts\Uninstall-OpenSSH.ps1"
    DetailPrint "正在离线安装 OpenSSH、写入公钥并配置服务与防火墙…"
    ${DisableX64FSRedirection}
    nsExec::ExecToStack '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\package\scripts\Install-OpenSSH.ps1" -SourceDir "$PLUGINSDIR\package" -TargetUser "$TargetUser" -Port "$Port"'
    Pop $Result
    Pop $Output
    ${EnableX64FSRedirection}
    DetailPrint "$Output"
    ${If} $Result != "0"
        SetErrorLevel 1
        ReadEnvStr $2 PROGRAMDATA
        MessageBox MB_ICONSTOP "安装失败，错误码：$Result。$\r$\n请查看安装详情；若已进入安装阶段，日志位于：$\r$\n$2\OpenSSH-Offline-last-failure.log" /SD IDOK
        Abort
    ${EndIf}
    SetOutPath "$INSTDIR"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "DisplayName" "OpenSSH Server Offline (10.4.0.0 Preview)"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "DisplayVersion" "10.4.0.0"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "InstallLocation" "$INSTDIR"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "UninstallString" '$\"$INSTDIR\Uninstall.exe$\"'
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "QuietUninstallString" '$\"$INSTDIR\Uninstall.exe$\" /S'
    WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "NoModify" 1
    WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline" "NoRepair" 1
    SetErrorLevel 0
    DetailPrint "安装成功。连接信息：$INSTDIR\CONNECTION.txt"
    IfSilent +2
    MessageBox MB_ICONINFORMATION "OpenSSH Server 已安装并启动，公钥登录已配置。$\r$\n连接用户名与命令见：$\r$\n$INSTDIR\CONNECTION.txt"
SectionEnd

Section "Uninstall"
    SetRegView 64
    SetShellVarContext all
    ${DisableX64FSRedirection}
    nsExec::ExecToStack '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$INSTDIR\setup\Uninstall-OpenSSH.ps1"'
    Pop $Result
    Pop $Output
    ${EnableX64FSRedirection}
    DetailPrint "$Output"
    ${If} $Result != "0"
        SetErrorLevel 1
        Abort "卸载失败，请查看详情。"
    ${EndIf}
    DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenSSH-Offline"
    RMDir /r "$INSTDIR"
    ReadEnvStr $2 PROGRAMDATA
    DetailPrint "卸载完成，配置和密钥保留在 $2\OpenSSH-Offline。"
    SetErrorLevel 0
SectionEnd
