param()

& ([scriptblock]::Create((Invoke-RestMethod 'https://raw.githubusercontent.com/mesopix/dotfiles/main/pwsh/install.ps1' -ErrorAction Stop))) -Uninstall
