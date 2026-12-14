---
name: station-connnect-skill
description: Prepare and verify a Windows lab workstation connection using manual Sunlogin (向日葵) authorization. Use for station setup, reconnects and authorized Spectronaut tasks.
---

# station-connnect-skill

## 实验室工作站

本技能由 skill-installer 安装。安装或更新后检查本目录的 scripts/setup-station.ps1、scripts/invoke-station.ps1、scripts/station-common.ps1 和 presets/station-lab-connection.json。使用当前安装路径，确认脚本支持 VerifyLab。

1. 已有配置的用户先验证连接。新用户从开始菜单手动打开本机 Windows PowerShell。给出一条可复制的实际命令，将下例中的路径替换为已安装脚本的完整绝对路径。请用户在该窗口运行，禁止在 Codex 沙盒中代为生成密钥。

   ~~~powershell
   powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "完整路径\scripts\setup-station.ps1" -Mode Lab
   ~~~

2. 解释准备成功后还需授权。提示同事通过向日葵连接 Station，在远端用管理员权限的记事本打开已有的 C:\ProgramData\ssh\administrators_authorized_keys。按 [首次连接说明](README.md) 核对和追加本机的一整行公钥。已经登记过时直接验证。请用户自行完成远端确认。工作站端无需部署工具。密码、私钥和授权文件内容留在各自的电脑上。

3. 用户说「验证工作站连接」或已完成授权时，在同一 Windows 登录用户的正常环境执行 setup-station.ps1 -Mode VerifyLab。使用工具支持的权限机制访问正常用户目录和网络。若只能使用受限目录，给用户一条与准备步骤相同、将 Lab 换为 VerifyLab 的完整命令，在刚才的 PowerShell 中执行。完成两次验证、返回工作站和用户身份、工作盘及配置位置后，才报告配置完成。

4. 日常连接用 -Mode Connect 复测已保存的配置。若受限环境看不到旧配置，先切换到经授权的正常用户环境核实。若公钥已登记而验证失败，保留原密钥，按原始错误检查指纹、账户、权限和工作目录。避免反复生成密钥或重复登记。实验室使用 Lab 和 VerifyLab，通用向导用于其他工作站。

### 通用工作站

1. 调用 `scripts/setup-station.ps1 -Mode Status`。如果缺少 OpenSSH Client，调用 `scripts/setup-station.ps1 -Mode InstallClient`，让 Windows 在需要时请求本机管理员授权。安装前后以脚本检测为准。
2. 已有经验证的配置时，调用 `scripts/setup-station.ps1 -Mode Connect` 复测。首次使用时，按地址、用户名、端口的顺序引导，端口默认 22。首次连接或更换地址、端口时，从可信渠道核对工作站的 SHA256 主机指纹。
3. 如果用户已有获准登录的个人密钥，以 `-Mode Connect` 和 `-HostName`、`-UserName`、`-Port`、`-IdentityFile`、`-HostFingerprint` 验证。个人密钥的默认路径为 `%USERPROFILE%\.ssh\id_ed25519_station`。
4. 如果公钥尚未登记，且用户已能用自己的普通 Windows 账号通过 SSH 密码登录，在用户本机的交互式 PowerShell 打开向导 `scripts/setup-station.ps1`，把脚本实际路径给用户。向导可以生成个人密钥。用户在登记提示选 Y，在 SSH 自己的终端提示中输入一次密码。密码和密钥口令在本机终端输入，聊天中只使用连接参数和公开指纹。脚本在远端登录账户的个人授权文件中登记公钥，拒绝替 Windows Administrators 组的账户写入共享授权文件。
5. 脚本只有在新密钥重连并读取到真实远端主机名和账户后才保存配置。若公钥已登记而重连失败，核对本机 `ssh-agent` 和远端个人授权规则，再通过 `-Mode Connect` 复测。地址或指纹出错先核对目标，认证被拒则核对账号和 SSH 服务配置。

用户也可在本机交互式 PowerShell 直接运行 `scripts/setup-station.ps1` 使用向导。带口令的密钥用于批量连接前，请用户通过本机 `ssh-agent` 解锁。登录详情和安装说明见 [README](README.md)。

## 连接后

用 `scripts/invoke-station.ps1 -ScriptText` 或 `-ScriptPath` 在已验证的 Windows 工作站执行 PowerShell。用 `-DryRun` 预览目标。先检查远端实际路径与权限。文件传输使用同一已核对的账号、密钥和主机信任信息。

Spectronaut 任务先读 [运行与验证](references/spectronaut.md)。连接成功以密钥验证阶段返回的远端主机名和账户为准。
