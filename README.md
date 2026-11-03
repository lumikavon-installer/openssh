# OpenSSH Server Windows 离线安装包

成品：`dist/OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe`。

将这一个 EXE 复制到目标电脑，双击并允许 Windows UAC 提权即可自动安装。安装阶段不联网、不调用 Windows Update，不需要目标机预先安装 NSIS、Git、Python 或 PowerShell 7。使用系统自带的 Windows PowerShell 5.1。

## 适用范围

- Intel/AMD x64 Windows 10 version 1809 or later、Windows 11、Windows Server 2019/2022/2025（build 17763 or later）。
- 不包含 x86、ARM64 和 Windows 7/8 的安装支持。
- 内置官方 `PowerShell/Win32-OpenSSH` 的 `10.4.0.0p1-Preview`。上游将此版本标记为 Preview，而非生产就绪的稳定版。
- 内置本次打包时从 `C:\Users\virtualink\.ssh\id_rsa.pub` 复制的 RSA 公钥；本机 `id_rsa` 私钥未加入安装包。
- 自制 NSIS 外层 EXE 未进行代码签名；内置 OpenSSH 可执行文件保持微软原始签名。

## 安装后的行为

1. 将程序安装到 `%ProgramFiles%\OpenSSH-Offline`。
2. 默认授权**提权后运行安装程序的 Windows 账户**。如果标准用户在 UAC 输入了另一个管理员的凭据，默认授权该管理员；需要授权原标准用户时使用 `/USER=`。
3. 将公钥写入 `%ProgramData%\OpenSSH-Offline\authorized_keys\<目标用户SID>\authorized_keys`，并用 `Match User` 明确关联对应账户。使用独立路径，管理员和普通用户均可授权，避免共享 `administrators_authorized_keys` 导致授权扩展至其他管理员。
4. 通过 SID 设置 ACL：公钥文件仅 SYSTEM 和 Administrators 可访问，关闭权限继承；用户名或系统显示语言不影响 ACL 设置。
5. 在目标电脑生成该电脑独有的 RSA/ECDSA/Ed25519 主机密钥；重复安装保留主机密钥。
6. 配置 `sshd` 服务，设为自动启动，立即启动；新增入站防火墙规则，所有网络配置文件放行 TCP 22（或指定端口），限定本安装目录下的 `sshd.exe`。
7. 开启公钥认证，关闭密码认证；只有已通过本安装包授权的账户允许登录。支持 SSH、SFTP、SCP。
8. 运行 `sshd -t` 检查配置，并确认服务成功监听端口后报告安装成功。

连接信息写入 `%ProgramFiles%\OpenSSH-Offline\CONNECTION.txt`；配置文件为 `%ProgramData%\OpenSSH-Offline\sshd_config`；日志保存在 `%ProgramData%\OpenSSH-Offline\logs`。

## 从本机连接目标电脑

在原来持有 `~/.ssh/id_rsa` 的电脑执行，替换实际账户和目标 IP：

```powershell
ssh -i "$env:USERPROFILE\.ssh\id_rsa" -l 目标Windows用户名 192.168.1.100
```

公钥登录是“免输服务器账户密码”，仍使用私钥进行认证。第一次连接可能要求确认服务器指纹；如果本地私钥设置了口令，客户端仍可能要求输入该私钥口令，可以使用本机 ssh-agent 管理。无需将私钥复制到服务器。

目标 Windows 账户必须已存在、已启用，且未被 Windows 本地/域策略禁止登录。安装器不创建账户、不启用 Administrator、不修改 Windows 账户密码。Windows Hello PIN 不能当作 SSH 密码使用。

## 可选参数

在管理员终端运行：

```powershell
# 自动安装到现有的 localuser 账户，使用默认端口 22
.\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe /USER=localuser

# 指定端口并静默安装；/S 必须为大写
$p = Start-Process .\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe `
    -ArgumentList '/S /USER=localuser /PORT=2222' -Wait -PassThru
$p.ExitCode

# 域账户需要目标机能解析该账户的 SID
.\OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe /USER=contoso\alice
```

静默模式同样需要管理员权限；返回 `0` 表示安装成功，非 `0` 表示失败。使用不同 `/USER=` 重复安装会追加授权账户；相同公钥不会重复添加。最新一次 `/PORT=` 决定服务监听端口。账户名包含空格或 SSH 模式特殊字符时，安装器会明确拒绝，以防生成错误授权规则。

## 已有 SSH 服务、失败和卸载

目标机若已有以 LocalSystem 运行的 `sshd`，安装器会停止它，将服务指向本包的独立程序和配置，保存原服务路径、启动方式及运行状态。原配置文件和原主机密钥仍保留在原位置；本包使用新生成的独立主机身份和自身授权策略，客户端可能因此提示主机指纹变化。已有远程会话可能中断。

升级本包时会保留已授权账户、公钥和主机密钥，并重建本包管理的配置。不要依赖直接修改生成配置来保留自定义设置；应修改源码再构建。

若安装阶段失败，脚本尝试恢复安装前的程序、数据、服务及本包防火墙规则；诊断日志写入 `%ProgramData%\OpenSSH-Offline-last-failure.log`，错误也显示在安装详情中。若回滚自身失败，详情会给出备份目录。端口被其他进程占用、目标账户不存在或被禁用时，会在服务变更前报错。

可在“设置 → 应用”中卸载，或运行 `%ProgramFiles%\OpenSSH-Offline\Uninstall.exe`。卸载移除本包程序和防火墙规则；如果安装前已有 `sshd`，恢复原服务路径和启动状态，否则移除本包创建的服务。配置、公钥和主机密钥保留在 `%ProgramData%\OpenSSH-Offline`，便于重装时保留身份。卸载后如需彻底清理，可另行删除该目录。

## 离线重新打包

本地工作目录内可保留官方 ZIP、NSIS 编译器和源码；Git 仓库不包含下载缓存、工具、解压文件和生成的安装包。首次从 Git 克隆后，先联网获取并校验构建依赖：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-BuildDependencies.ps1
```

依赖准备完成后，重新打包可以完全离线执行。安装包只嵌入 `keys/id_rsa.pub`，不会扫描或包含用户的 `.ssh` 目录。

```powershell
# 默认使用 keys/id_rsa.pub，可完全离线执行
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build.ps1

# 换成另一把公钥；不会修改默认 keys/id_rsa.pub
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 `
    -PublicKeyPath C:\path\id_rsa.pub -OutputFile D:\output\OpenSSH-Setup.exe
```

每次构建先校验官方 ZIP 的 SHA-256、重新解压已验证的 ZIP、验证公钥格式，之后使用 NSIS 3.13 编译，并为正式安装包生成 `.sha256` 校验文件。

主要文件：

- `installer/OpenSSH-Offline.nsi`：NSIS 安装入口和卸载入口。
- `scripts/Install-OpenSSH.ps1`：预检查、离线部署、公钥、ACL、服务、防火墙、回滚。
- `scripts/Uninstall-OpenSSH.ps1`：卸载及原服务恢复。
- `scripts/Common.ps1`：ACL、服务和外部命令辅助函数。
- `scripts/Get-BuildDependencies.ps1`：从 `downloads/sources.json` 获取固定版本依赖并校验 SHA-256。
- `tests/Run-Sandbox.ps1`、`tests/Sandbox-Test.ps1`：断网 Windows Sandbox 验证。公钥认证测试使用临时测试私钥，与用户私钥无关。
- `tests/Run-CI.ps1`：仅在 GitHub 托管的 Windows 临时运行器中复用安装、登录、回滚和卸载测试；不执行断网断言和关机。
- `build/sandbox-results`：沙箱测试结果和日志。

## GitHub CI 与发布

推送 `main`、提交 Pull Request 或手动运行 `CI`，会在 Windows Server 2022 上校验 PowerShell 5.1 语法、下载并校验依赖、构建安装包，并测试安装、重复安装、管理员/普通用户 SSH 与 SFTP、失败回滚、卸载及原服务恢复。通过后上传 EXE 和 SHA-256 文件；测试日志作为独立 artifact 保存，不上传临时测试密钥。

推送 `v*` 标签会运行 `Publish release`，重新执行完整 CI，通过后将同次测试的 EXE 和校验文件发布到该标签的 GitHub Release。由于内置 OpenSSH 为 Preview，发布默认标记为 prerelease。例如：

```powershell
git tag -a v10.4.0.0-offline.1 -m "OpenSSH offline installer release 1"
git push origin v10.4.0.0-offline.1
```

GitHub Actions 使用仓库自带的 `GITHUB_TOKEN` 发布，无需额外配置发布令牌。仓库内的 `keys/id_rsa.pub` 是安装器默认授权公钥；它不是私钥，但下载此安装包的使用者需要持有匹配私钥才能登录。为其他使用者分发时，先换成他们的公钥重新构建。

## 上游来源

- OpenSSH 发布页：https://github.com/PowerShell/Win32-OpenSSH/releases/tag/10.4.0.0p1-Preview
- ZIP：https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/OpenSSH-Win64.zip
- ZIP SHA-256：`b67ff8becd203502190ec42ac7787c24c2cd3325ed7700485fe7a1c83d2a7957`
- NSIS：https://sourceforge.net/projects/nsis/files/NSIS%203/3.13/nsis-3.13.zip/download
- NSIS ZIP SHA-1（Scoop 上游清单）：`db14f8af2ea346b786c6ae19343f61aaf5e09b8e`
- OpenSSH 的 `LICENSE.txt` 和 `NOTICE.txt` 随程序安装，NSIS 许可保存在 `tools/nsis-3.13`。
