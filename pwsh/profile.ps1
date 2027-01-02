# 使用 on my posh
# oh-my-posh init pwsh --config "$env:POSH_THEMES_PATH\jandedobbeleer.omp.json" | Invoke-Expression

# 1. 开启类似 Zsh 的自动补全和历史预测（上下键或右键补全）
if ($Host.Name -eq 'ConsoleHost' -and [Environment]::UserInteractive)
{
    try
    {
        Set-PSReadLineOption -PredictionSource History
        Set-PSReadLineOption -PredictionViewStyle ListView
    }
    catch
    {
        # Ignore PSReadLine options when the host does not support them.
    }
}

# 2. 增强 Tab 键补全体验（菜单式选择）
Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete

# 3. 让 ls/dir 命令显示精美的图标
Import-Module Terminal-Icons