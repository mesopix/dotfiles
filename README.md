# dotfiles

这是个人在 Windows 下使用的配置与开发工具集合，只支持 Windows。仓库中的每个工具都提供 PowerShell 安装器 `install.ps1` 和轻量卸载入口 `uninstall.ps1`，通过远程命令下载到内存执行，不把脚本写入磁盘；安装和卸载均为幂等操作。

## 安装与卸载

以下命令在 Windows PowerShell 5.1+ 中执行。

### claude-code-statusline

为 Claude Code 提供信息丰富的单文件状态栏脚本，显示模型、上下文占用、Git 分支、会话时长及用量进度条。详见 [claude-code-statusline 详情](#claude-code-statusline-详情)。

安装：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.ps1')
```

卸载：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/uninstall.ps1')
```

### git-config-sync

把仓库中维护的 `gitconfig` 同步到当前用户的全局 Git 配置，通过 `include.path` 引入，不破坏其他全局配置。详见 [git-config-sync 详情](#git-config-sync-详情)。

安装：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1')
```

卸载：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/uninstall.ps1')
```

## 项目详情

### claude-code-statusline 详情

一个单文件 bash 脚本（在 Windows 上通过 Git Bash 运行），为 Claude Code 渲染信息丰富的状态栏：模型、上下文占用、目录与 git 分支、会话时长、effort 等级、thinking 状态，以及 5 小时 / 7 天用量进度条。

**效果**

```
Opus 5 │ ✍️ 23% 200k │ ⏱ 12m │ xhigh │ 🧠 Thinking
📁 ~/repos/dotfiles/claude-code-statusline
🌿 master*
current ●●●○○○○○○○  27% ⟳ 3:47pm
weekly  ●○○○○○○○○○  11% ⟳ aug 25, 9:00am
```

- 上下文 / 用量百分比按占用高低变色（绿 → 橙 → 红）
- `*` 表示工作区有未提交改动；`⚡` 前缀表示以 `--dangerously-skip-permissions` 运行
- 限额进度条来自 Claude Code 通过 stdin 传入的 `rate_limits`（官方订阅可用；第三方网关通常不提供，此时自动隐藏该行）

**依赖**

| 依赖 | 用途 | 获取方式 |
|---|---|---|
| bash | 运行脚本 | 安装 [Git for Windows](https://git-scm.com/download/win) 即自带 Git Bash |
| jq | 解析 stdin JSON | `winget install jqlang.jq` |
| git | 显示分支与脏标记（可选） | — |

**可选项**

- **API 兜底**：当 stdin 不含 `rate_limits` 时，可把脚本顶部 `API_FALLBACK_ENABLED` 改为 `true`，脚本会调用 Anthropic 官方 usage API 补全限额显示。凭证从环境变量 `CLAUDE_CODE_OAUTH_TOKEN` 或 `~/.claude/.credentials.json` 运行时读取，脚本内不含任何硬编码密钥。结果缓存于 `/tmp/claude/statusline-usage-cache.json`（60 秒）。
- **渠道标签**：设置环境变量 `CC_CHANNEL`（如 `CC_CHANNEL=pro`），模型名后会追加 `(pro)` 标识，用于区分多个账号 / 网关。

**说明**

- 脚本只读取 Claude Code 每次刷新时通过 stdin 传入的会话 JSON 与本地 transcript 文件，不产生遥测。
- 贡献 / 反馈欢迎提 issue。

### git-config-sync 详情

把仓库中维护的 [`gitconfig`](git-config-sync/gitconfig) 同步到当前用户的全局 Git 配置：托管文件位于 `%APPDATA%\git-config-sync\gitconfig`，并通过全局配置中的一条 `include.path` 引入。

因此，托管配置会覆盖之前定义的同名全局配置，但不影响仓库级配置和命令行 `-c` 配置；你已有的其他全局配置不会被修改或删除。

**功能**

- 同步仓库中的 `gitconfig` 到 `%APPDATA%\git-config-sync\gitconfig`，写入前先用 git 校验语法，经临时文件 + 改名原子更新，非法配置不会破坏已安装的版本。
- 在全局配置（`%USERPROFILE%\.gitconfig`）中维护一条指向托管文件的 `include.path`，不会触碰文件里的其他配置。
- 重复同步保持幂等：托管配置内容没有变化时不重写文件；`include.path` 已存在时不重复添加；重复条目会自动合并为一条。
- 移除时只删除指向托管文件的 `include.path` 条目和托管文件本身，其他全局配置与其他 `include.path` 条目均保留。

**依赖**

| 依赖 | 用途 | 获取方式 |
|---|---|---|
| git | 写入全局配置、校验语法 | [git-scm.com/downloads](https://git-scm.com/downloads) |

**修改配置**

编辑 [`gitconfig`](git-config-sync/gitconfig) 后 push 到 GitHub，再重新同步即可更新本机配置。
