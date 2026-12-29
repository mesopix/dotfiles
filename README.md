# dotfiles

个人配置与开发工具集合。

| 目录 | 说明 |
|---|---|
| [claude-code-statusline](claude-code-statusline/README.md) | Claude Code 状态栏脚本与一键安装器 |
| [git-config-sync](git-config-sync/README.md) | 把仓库中的 Git 配置同步到全局配置的安装器 |

## 快速安装

以下命令会从本仓库下载对应的安装器；详细说明与手动安装方式见各子目录的 README。

### claude-code-statusline

**macOS / Linux**（Windows 的 Git Bash 里同样可用）：

```bash
curl -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js | node
```

**Windows**（PowerShell 或 CMD）：

```
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.js -o install.js && node install.js
```

### git-config-sync

**macOS / Linux**（Windows 的 Git Bash 里同样可用）：

```bash
curl -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.sh | bash
```

**Windows PowerShell**：

```powershell
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1 -o install.ps1; powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
```

**Windows CMD**：

```
curl.exe -fsSL https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.cmd -o install.cmd && install.cmd
```

## 本地安装

clone 本仓库后，在仓库根目录执行：

- claude-code-statusline：`node claude-code-statusline/install.js`
- git-config-sync：
  - macOS / Linux：`bash git-config-sync/install.sh git-config-sync/config/gitconfig`
  - PowerShell：`powershell -NoProfile -ExecutionPolicy Bypass -File git-config-sync\install.ps1 git-config-sync\config\gitconfig`
  - CMD：`git-config-sync\install.cmd git-config-sync\config\gitconfig`

修改 `git-config-sync/config/gitconfig` 后，重新执行上面的对应命令即可同步到本机，无需先 push。
