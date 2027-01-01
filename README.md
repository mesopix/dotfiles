# dotfiles

这是个人在 Windows 下使用的配置与开发工具集合，只支持 Windows。仓库中的每个工具都提供 PowerShell 安装器 `install.ps1` 和轻量卸载入口 `uninstall.ps1`，通过远程命令下载到内存执行，不把脚本写入磁盘；安装和卸载均为幂等操作。

## 安装与卸载

以下命令在 Windows PowerShell 5.1+ 中执行。

### claude-code-statusline

为 Claude Code 提供信息丰富的单文件 PowerShell 状态栏脚本（无需 Git Bash 或 jq），显示模型、上下文占用、Git 分支、会话时长及用量进度条。详见 [claude-code-statusline 详情](claude-code-statusline/README.md)。

安装：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.ps1')
```

卸载：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/uninstall.ps1')
```

### git-config

把仓库中维护的 `gitconfig` 同步到当前用户的全局 Git 配置，通过 `include.path` 引入，不破坏其他全局配置。详见 [git-config 详情](git-config/README.md)。

安装：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config/install.ps1')
```

卸载：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config/uninstall.ps1')
```

### pwsh

为 PowerShell 7（`pwsh`）启用行内历史建议、方向键前缀搜索和 Tab 菜单补全。新开一个 `pwsh` 窗口，输入用过的命令开头，按 → 即可补全。详见 [pwsh 详情](pwsh/README.md)。

安装：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/pwsh/install.ps1')
```

卸载：

```powershell
iex (irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/pwsh/uninstall.ps1')
```

