# 安装脚本开发约束

本项目只支持 Windows，不再编写 macOS / Linux 分支或文档。

## 安装器形式

- 每个工具只提供一个 PowerShell 安装器：`install.ps1`，不再提供 `install.cmd`、`install.js`、`install.sh`。
- 远程安装/卸载命令必须从网络下载 `install.ps1` 到内存并执行，禁止把安装脚本写入磁盘（包括 `%TEMP%` 和当前目录）。

## README 命令要求

每个工具的 README 必须同时提供以下 2 条 PowerShell 命令（install / uninstall），不提供 CMD 命令或本地 clone 执行命令：

PowerShell install：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/<工具目录>/install.ps1')))
```

PowerShell uninstall：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/<工具目录>/install.ps1'))) -Uninstall
```

## install.ps1 编写规范

- 必须兼容 Windows PowerShell 5.1，不使用 PowerShell 7 专属语法。
- 源文件必须是纯 ASCII，避免 Windows PowerShell 5.1 在没有 BOM 时按 ANSI 解析中文或符号导致乱码。
- 脚本顶部必须有 `param(...)`，默认行为是安装，至少支持 `-Uninstall` 开关；可按需增加 `-Source`、`-Help` 等参数。
- 禁止使用 `exit`：内存执行时 `exit` 会退出调用者的 PowerShell 会话或进程。失败用 `throw` 终止，正常结束用 `return`。
- 内存执行时 `$PSCommandPath`、`$PSScriptRoot` 可能为空，脚本逻辑不能依赖它们；如需读取本地文件，应通过显式参数传入（如 `-Source`）。
- 远程资源通过 raw GitHub URL 下载，使用 `Invoke-RestMethod` 或 `System.Net.WebClient`，需要下载二进制内容或需要保持字节一致时必须按字节处理。
- 安装/卸载逻辑必须幂等；修改用户现有配置文件前先备份，校验失败时不得破坏已有文件。
- 为原子替换而写的临时文件只能出现在目标目录内，并在成功时改名为目标文件、失败时清理；不得留下下载的安装脚本临时文件。
- 输出使用英文 ASCII 文案；需要符号时通过 `[char]` 码点构造，不要直接在源码中写非 ASCII 字符。
