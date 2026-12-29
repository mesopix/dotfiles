# dotfiles

Windows 下的个人配置与开发工具集合，两个工具都只支持 Windows。

| 目录 | 说明 |
|---|---|
| [claude-code-statusline](claude-code-statusline/README.md) | Claude Code 状态栏脚本 |
| [git-config-sync](git-config-sync/README.md) | 把仓库中的 Git 配置同步到全局配置 |

## 安装与卸载

以下命令在 Windows PowerShell 5.1+ 中执行。安装器从网络下载到内存并直接运行，不写入安装脚本文件。各工具的功能说明见对应子项目 README。

### claude-code-statusline

安装：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.ps1')))
```

卸载：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/install.ps1'))) -Uninstall
```

### git-config-sync

安装：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1')))
```

卸载：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1'))) -Uninstall
```
