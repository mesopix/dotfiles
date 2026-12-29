# 安装脚本开发约束

本项目只支持 Windows，不再编写 macOS / Linux 分支或文档。

## 安装器形式

- 每个工具提供完整的 PowerShell 安装器 `install.ps1` 和轻量卸载入口 `uninstall.ps1`，不再提供 `install.cmd`、`install.js`、`install.sh`。
- `uninstall.ps1` 不重复实现卸载逻辑，只从 raw GitHub URL 下载同目录的 `install.ps1` 到内存并带 `-Uninstall` 参数调用；`install.ps1` 必须继续支持 `-Uninstall` 开关。
- 远程安装/卸载命令必须把对应脚本下载到内存并执行，禁止把脚本写入磁盘（包括 `%TEMP%` 和当前目录）。
- 两个入口脚本都必须支持无参直接执行，分别对应安装和卸载。

## README 要求

- 顶层 `README.md` 保持重点靠前，分为两部分：1）简述整个仓库的用途；2）每个工具的一两句话简介、安装/卸载命令以及指向该子项目 `README.md` 的详情链接。安装/卸载必须使用以下 2 条 PowerShell 命令（install / uninstall），不提供 CMD 命令、本地 clone 执行命令或手动安装步骤。
- 子项目 `README.md` 存放该工具的详细功能描述，不重复安装/卸载命令，也不提供手动安装步骤。

PowerShell install：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/<工具目录>/install.ps1')
```

PowerShell uninstall：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/<工具目录>/uninstall.ps1')
```

## install.ps1 编写规范

- 必须兼容 Windows PowerShell 5.1，不使用 PowerShell 7 专属语法。
- `install.ps1` 和 `uninstall.ps1` 源文件必须是纯 ASCII，避免 Windows PowerShell 5.1 在没有 BOM 时按 ANSI 解析中文或符号导致乱码。
- 入口脚本顶部必须有 `param(...)`；`install.ps1` 默认行为是安装，至少支持 `-Uninstall` 开关，可按需增加 `-Source`、`-Help` 等参数；`uninstall.ps1` 只作为无参卸载入口转发到 `install.ps1 -Uninstall`。
- 禁止使用 `exit`：内存执行时 `exit` 会退出调用者的 PowerShell 会话或进程。失败用 `throw` 终止，正常结束用 `return`。
- 内存执行时 `$PSCommandPath`、`$PSScriptRoot` 可能为空，脚本逻辑不能依赖它们；如需读取本地文件，应通过显式参数传入（如 `-Source`）。
- 远程资源通过 raw GitHub URL 下载，使用 `Invoke-RestMethod` 或 `System.Net.WebClient`，需要下载二进制内容或需要保持字节一致时必须按字节处理。
- 安装/卸载逻辑必须幂等；修改用户现有配置文件前先备份，校验失败时不得破坏已有文件。
- 为原子替换而写的临时文件只能出现在目标目录内，并在成功时改名为目标文件、失败时清理；不得留下下载的安装脚本临时文件。
- 输出使用英文 ASCII 文案；需要符号时通过 `[char]` 码点构造，不要直接在源码中写非 ASCII 字符。

## 安装、卸载的干净性与安全性

- 可逆、可重复：卸载后应恢复到安装前状态，安装前不存在的文件、字段、条目不得以空文件或空对象形式残留；重复安装和重复卸载的结果必须分别与执行一次一致。
- 精确作用域：只修改或删除本工具明确管理的文件、配置键和条目，不得改动、覆盖或删除其他工具或用户已有的配置、文件和备份。
- 先校验后修改：解析或校验现有配置、新内容失败，或下载、写入失败时必须中止，原有内容保持不变，不得留下半成品。
- 修改前备份：修改用户已有配置前先备份原始内容，备份必须保留真正的安装前状态，不得被后续安装或卸载覆盖；若安装覆盖了用户原有的配置项，卸载时应恢复原值，同时保留用户安装后新增或修改的无关配置。
- 卸载要干净：删除本工具创建的文件和配置；原本不存在的文件、安装产生的空目录、自己生成的备份和临时文件都要清理，不得留下残留。
- 保留无关数据：修改结构化配置（如 JSON）时保留其他所有字段及其语义，不得因解析或重新序列化丢失、破坏数据。
- 原子写入：在目标目录内用临时文件 + 改名替换；失败时清理临时文件，成功时不得遗留临时文件。
- 安全边界：只从本仓库 raw GitHub 地址获取本工具资源；不把远程脚本写入磁盘；不执行与功能无关的命令，不修改无关的系统设置。

## 幂等与测试要求

- 安装逻辑和卸载逻辑必须分别幂等：重复执行安装的结果必须与执行一次一致；重复执行卸载的结果必须与执行一次一致，且不得误删其他已有配置。
- 不要求为每个子项目固化测试脚本；开发本仓库时，AI 应主动验证幂等性、稳定性、正确性等性质（在临时隔离环境中进行，不依赖或修改真实用户环境）。

