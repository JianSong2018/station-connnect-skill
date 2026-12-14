# station-connnect-skill 2.0

第一次连接请先接入实验室内网或 VPN，并确认能通过向日葵操作 Station。把下面这句话发给本机 Codex。

~~~text
请安装或更新这个技能，并给我一条在本机 Windows PowerShell 运行的准备命令。https://github.com/JianSong2018/station-connnect-skill/tree/main/plugins/station-connnect-skill/skills/station-connnect-skill
~~~

## 1. 在自己电脑准备

从开始菜单打开 Windows PowerShell，在里面粘贴 Codex 给出的命令。命令中的脚本应指向安装目录下的 scripts\setup-station.ps1，末尾是 -Mode Lab。

脚本检查用户环境、OpenSSH、网络、工作站指纹及文件夹写入权限。缺少 Windows OpenSSH 客户端时，安装可能需要本机管理员确认。看到「密钥可用」后，输入 Y 并回车复制一行公钥。保留窗口以便核对。若已经登记过该密钥，直接跳到第 3 步。

## 2. 在向日葵中确认授权

1. 用向日葵连接 Station，确认正在操作 DESKTOP-BORI7PQ，登录账户为 dell。仅为获准使用该管理员账户的电脑办理授权。
2. 在工作站以管理员身份运行记事本。用「文件 → 打开」，选择「所有文件」，打开已有的 C:\ProgramData\ssh\administrators_authorized_keys。若找不到文件或无法保存，请停止并确认当前工作站和权限。
3. 用 Ctrl+F 搜索公钥中间那段长字符串。已找到就关闭文件，直接验证。若没有，移到文件末尾，在新的一行粘贴完整公钥。核对开头的 ssh-ed25519、中间的完整字符串和末尾的 station-电脑名。只有这一行需要复制。
4. 保留原有条目，用 Ctrl+S 保存原文件并关闭。遇到另存为提示先取消，避免保存成 .txt。多人操作时依次编辑，打开后若有人同时修改，请重新打开最新文件核对。

该文件适用于工作站上使用这份授权列表的管理员账户。每台电脑使用独立密钥。授权只需在向日葵里完成一次。

## 3. 验证和日常连接

回到自己电脑，告诉 Codex「验证工作站连接」。VerifyLab 用同一把密钥独立登录两次，核对工作站、账户和 E 盘读取。显示「两次独立连接与工作盘读取均成功」后才会保存配置。以后说「连接工作站」即可。

## 失败后继续

- 提示受限目录或 sandbox 时，在自己的开始菜单打开 PowerShell，重新运行准备命令。
- 端口无法访问时，检查实验室内网或 VPN。主机指纹不匹配时请联系工作站负责人重新核对。
- 若本机只有部分密钥文件、密钥不可读或文件权限不符，保留现场，提供出错阶段和错误提示即可。请勿发送私钥内容。
- 已登记但验证失败时，检查向日葵中打开的文件名、公钥完整性和 E 盘权限，直接重试验证。
- 新密钥默认位于 %LOCALAPPDATA%\station-connnect-skill\keys，旧版密钥继续复用。配置保存在 %LOCALAPPDATA%\station-connnect-skill\connection.json。

## 个人账户的通用连接向导

- 本机有 `ssh.exe` 时自动复用。缺失时通过 Windows 可选功能安装 OpenSSH Client。Windows 可能显示 UAC 提示，需要本机管理员授权。Windows 更新源受管理时，请让 IT 安装该组件。目标 Windows 工作站需运行 SSH 服务。[Microsoft 安装说明](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse)
- 先连工作站所在的内网或 VPN，准备工作站当前 IP 或 DNS、自己的 SSH 用户名、端口（默认 22）和 **SHA256 主机指纹**。指纹应通过可信渠道取得。能在工作站本机操作的人可运行 `ssh-keygen -lf "$env:ProgramData\ssh\ssh_host_ed25519_key.pub"` 查看该机的 ED25519 主机公钥指纹。
- 选用本机已有的个人 SSH 密钥，或在向导中生成一对。设置了口令的密钥，请先用本机的 `ssh-add` 加载到 `ssh-agent`，以便后续密钥登录。密码和密钥口令在本机终端输入。
- 如果你已能用自己的 **普通 Windows 账号**通过 SSH 密码登录，且使用该账号的个人 `.ssh\authorized_keys`，在向导询问是否登记时选 Y。SSH 会在终端请求一次工作站密码，随后把本机公钥登记到该账号的个人授权文件。已有的公钥会保留。同一个公钥重复登记也只保留已有条目。Windows Administrators 组账户通常使用共享授权文件，此向导只支持个人授权文件。[Microsoft 公钥认证说明](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_keymanagement)
- 成功后，向导显示实际远端主机名和账号，保存地址、端口、用户名、个人密钥路径和用于校验的主机公钥。配置位于 `%LOCALAPPDATA%\station-connnect-skill\connection.json`。更换地址、端口或账户时，重新运行向导填写对应信息。

## 用 PowerShell 运行向导

安装技能后，打开交互式 PowerShell，运行以下命令。也可从解压后的目录按实际路径调用。

```powershell
& "$env:USERPROFILE\.agents\skills\station-connnect-skill\scripts\setup-station.ps1"
```

可以用 `-Mode EnrollKey` 从交互式 PowerShell 明确请求登记，也可以在普通向导中选择。用新密钥重连成功后，下次直接复用保存的配置。若登记成功但重连失败，公钥可能已在远端，修复密钥口令或工作站授权规则后即可重新验证。

如果 Windows 的执行策略阻止脚本运行，请按单位的 PowerShell 脚本运行政策由 IT 处理。
