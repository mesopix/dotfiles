# Claude Code Statusline

一个单文件 bash 脚本（在 Windows 上通过 Git Bash 运行），为 Claude Code 渲染信息丰富的状态栏：模型、上下文占用、目录与 git 分支、会话时长、effort 等级、thinking 状态，以及 5 小时 / 7 天用量进度条。

## 效果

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

## 依赖

| 依赖 | 用途 | 安装 |
|---|---|---|
| bash | 运行脚本 | 安装 [Git for Windows](https://git-scm.com/download/win) 即自带 Git Bash |
| jq | 解析 stdin JSON | `winget install jqlang.jq` |
| git | 显示分支与脏标记（可选） | — |
| Node.js | 一键安装器（Claude Code 自身依赖 Node） | 通常无需单独安装 |

## 安装

### 一键安装（推荐）

安装器是 `install.js`，只依赖 Node.js——Claude Code 本身就跑在 Node 上，所以无需额外安装任何东西。

**CMD**：

```cmd
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js -o install.js && node install.js
```

**PowerShell**：

```powershell
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js -o install.js; node install.js
```

（install.js 会临时下载到当前目录，安装成功后自动删除；失败则保留，修复问题后可直接 `node install.js` 重试，无需重新下载）

也可以 clone 仓库后在仓库根目录执行 `node claude-code-statusline\install.js`（此时直接使用同目录下的 `statusline.sh`，无需联网）。

安装器会自动完成：

1. 把 `statusline.sh` 复制到 `%USERPROFILE%\.claude\statusline.sh`（设置了 `CLAUDE_CONFIG_DIR` 环境变量时装入该目录；远程一键执行时自动从 GitHub 下载最新版）；
2. 把 `statusLine` 字段合并进 `settings.json`——保留所有其他配置，改动前自动备份为 `settings.json.bak`；自动探测 Git Bash 并写入绝对路径，无需手动改用户名；JSON 损坏时会中止且不改动原文件；
3. 检查 bash / jq 依赖并做语法自检，缺失时给出对应的 `winget` 安装命令。

重复执行安装是安全的：内容没有变化时不写文件、不刷新备份；已存在的 `statusline.sh` 若与安装源不同（例如你改过 `API_FALLBACK_ENABLED`），覆盖前会有明确提示。

安装完成后重启 Claude Code（或在会话中运行 `/statusline`）即可生效。

**卸载**：

CMD：

```cmd
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js -o install.js && node install.js --uninstall
```

PowerShell：

```powershell
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js -o install.js; node install.js --uninstall
```

或本地执行 `node claude-code-statusline\install.js --uninstall`。

### 手动安装

1. 把 `statusline.sh` 复制到 `%USERPROFILE%\.claude\statusline.sh`。
2. 在 `%USERPROFILE%\.claude\settings.json` 中加入 `statusLine` 字段（把 `yourname` 换成你的用户名）：

```json
{
  "statusLine": {
    "type": "command",
    "command": "\"C:/Program Files/Git/bin/bash.exe\" \"C:/Users/yourname/.claude/statusline.sh\""
  }
}
```

3. 重启 Claude Code（或运行 `/statusline` 检查）即可生效。

## 可选项

- **API 兜底**：当 stdin 不含 `rate_limits` 时，可把脚本顶部 `API_FALLBACK_ENABLED` 改为 `true`，脚本会调用 Anthropic 官方 usage API 补全限额显示。凭证从环境变量 `CLAUDE_CODE_OAUTH_TOKEN` 或 `~/.claude/.credentials.json` 运行时读取，脚本内不含任何硬编码密钥。结果缓存于 `/tmp/claude/statusline-usage-cache.json`（60 秒）。
- **渠道标签**：设置环境变量 `CC_CHANNEL`（如 `CC_CHANNEL=pro`），模型名后会追加 `(pro)` 标识，用于区分多个账号 / 网关。

## 说明

- 脚本只读取 Claude Code 每次刷新时通过 stdin 传入的会话 JSON 与本地 transcript 文件，不产生遥测。
- 贡献 / 反馈欢迎提 issue。
