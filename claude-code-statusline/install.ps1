param(
  [string]$Source = '',
  [switch]$Uninstall,
  [switch]$Test,
  [string]$TestRoot = '',
  [switch]$Help
)

$ErrorActionPreference = 'Stop'

$REPO_RAW_BASE = 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline'

$OK = [string][char]0x2713
$WARN = [string][char]0x26A0
$COLOR = -not [bool]$env:NO_COLOR

function Write-Ok([string]$Msg) {
  if ($COLOR) { Write-Host "$OK $Msg" -ForegroundColor Green } else { Write-Host "$OK $Msg" }
}
function Write-Warn([string]$Msg) {
  if ($COLOR) { Write-Host "$WARN $Msg" -ForegroundColor Yellow } else { Write-Host "$WARN $Msg" }
}
function Die([string]$Msg) {
  throw [System.Exception]::new($Msg)
}

$script:AutoTestRoot = $null
$TestMode = $Test -or [bool]$TestRoot
if ($TestMode) {
  if ($TestRoot) {
    $ClaudeDir = [IO.Path]::GetFullPath($TestRoot)
  } else {
    $ClaudeDir = Join-Path ([IO.Path]::GetTempPath()) ('claude-code-statusline-test-' + [guid]::NewGuid().ToString('N'))
    $script:AutoTestRoot = $ClaudeDir
  }
} elseif ($env:CLAUDE_CONFIG_DIR) {
  $ClaudeDir = [IO.Path]::GetFullPath($env:CLAUDE_CONFIG_DIR)
} else {
  $ClaudeDir = Join-Path $HOME '.claude'
}
$Target = Join-Path $ClaudeDir 'statusline.sh'
$SettingsPath = Join-Path $ClaudeDir 'settings.json'

# -- Helpers ---------------------------------------------

function Test-BytesEqual([byte[]]$Left, [byte[]]$Right) {
  if ($null -eq $Left -or $null -eq $Right) { return $false }
  if ($Left.Length -ne $Right.Length) { return $false }
  for ($i = 0; $i -lt $Left.Length; $i++) {
    if ($Left[$i] -ne $Right[$i]) { return $false }
  }
  return $true
}

function Download-Statusline([string]$Url) {
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  } catch { }
  $wc = New-Object System.Net.WebClient
  $wc.Headers.Add('User-Agent', 'claude-code-statusline-installer')
  try {
    $script:StatuslineBytes = $wc.DownloadData($Url)
  } finally {
    $wc.Dispose()
  }
}

# -- Locate Git Bash -------------------------------------

# Prefer Git Bash's canonical locations first. `where bash` often returns
# C:\Windows\System32\bash.exe, which is the WSL launcher, not Git Bash.
function Find-Bash {
  $localAppData = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME 'AppData\Local' }
  $candidates = @(
    'C:\Program Files\Git\bin\bash.exe',
    'C:\Program Files (x86)\Git\bin\bash.exe',
    (Join-Path $localAppData 'Programs\Git\bin\bash.exe')
  )
  foreach ($c in $candidates) {
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
  }
  $cmds = @(Get-Command 'bash.exe' -All -ErrorAction SilentlyContinue)
  foreach ($cmd in $cmds) {
    $p = $cmd.Source
    if (-not $p) { $p = $cmd.Path }
    if (-not $p) { continue }
    if ($p -match '(?i)\\system32\\') { continue }
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
  }
  return $null
}

function Convert-ToWinPath([string]$Value) {
  return ($Value -replace '\\', '/')
}

# -- statusLine command written into settings.json -------

function Build-Command([string]$BashPath) {
  if ($BashPath) {
    return '"' + (Convert-ToWinPath $BashPath) + '" "' + (Convert-ToWinPath $Target) + '"'
  }
  Write-Warn 'Git Bash (bash.exe) not found; writing a bare bash command. If the statusline does not appear, install Git for Windows and re-run:'
  Write-Warn '  https://git-scm.com/download/win'
  return 'bash "' + (Convert-ToWinPath $Target) + '"'
}

# -- settings.json merge (preserves every other key) -----

function Read-Settings {
  if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) {
    return [pscustomobject]@{}
  }
  $raw = [IO.File]::ReadAllText($SettingsPath)
  if (-not $raw -or -not $raw.Trim()) {
    return [pscustomobject]@{}
  }
  try {
    $parsed = $raw | ConvertFrom-Json
  } catch {
    Die "$SettingsPath is not valid JSON ($($_.Exception.Message)); install cancelled, original file untouched. Fix it manually and re-run."
  }
  if ($null -eq $parsed -or $parsed -isnot [pscustomobject]) {
    Die "$SettingsPath is not valid JSON (top level is not an object); install cancelled, original file untouched. Fix it manually and re-run."
  }
  return $parsed
}

function Convert-SettingsToText($ConfigObj) {
  $json = ConvertTo-Json -InputObject $ConfigObj -Depth 100
  if (-not $json) { $json = '{}' }
  return (($json -replace "`r`n", "`n") + "`n")
}

function Backup-Settings {
  if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
    Copy-Item -LiteralPath $SettingsPath -Destination ($SettingsPath + '.bak') -Force
  }
}

function Write-SettingsText([string]$Text) {
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $temp = Join-Path $ClaudeDir ('.settings.json-' + $PID + '.tmp')
  try {
    [IO.File]::WriteAllText($temp, $Text, $utf8NoBom)
    Move-Item -LiteralPath $temp -Destination $SettingsPath -Force -ErrorAction Stop
  } catch {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Die "unable to write settings: $SettingsPath ($($_.Exception.Message))"
  }
}

# Write settings.json only when the serialized content differs from what is
# on disk. Repeated installs become true no-ops, and settings.json.bak keeps
# the genuine pre-install state instead of being refreshed.
function Write-SettingsIfChanged($ConfigObj) {
  $next = Convert-SettingsToText $ConfigObj
  $current = $null
  if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
    $current = [IO.File]::ReadAllText($SettingsPath)
  }
  if ($null -ne $current -and $current -ceq $next) {
    Write-Ok "settings already up to date, unchanged: $SettingsPath"
    return $false
  }
  Backup-Settings
  Write-SettingsText $next
  Write-Ok "wrote settings: $SettingsPath"
  return $true
}

# -- Dependency checks (non-fatal except syntax errors) --

function Test-ScriptSyntax([string]$BashPath, [string]$ScriptPath) {
  if (-not $BashPath) {
    Write-Warn 'bash not detected: statusline.sh needs Git Bash (install Git for Windows: https://git-scm.com/download/win)'
    return
  }
  $oldErrorAction = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $syntaxOut = & $BashPath -n $ScriptPath 2>&1
    $syntaxStatus = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldErrorAction
  }
  if ($syntaxStatus -ne 0) {
    $syntaxLines = $syntaxOut | ForEach-Object {
      if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { [string]$_ }
    }
    Die ("statusline.sh syntax check failed:`n" + (($syntaxLines -join "`n").Trim()))
  }
}

function Test-Jq([string]$BashPath) {
  if (-not $BashPath) { return }
  $oldErrorAction = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $BashPath -c 'command -v jq' 2>&1 | Out-Null
    $jqStatus = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldErrorAction
  }
  if ($jqStatus -ne 0) {
    Write-Warn 'jq not detected: statusline needs jq to parse stdin JSON. Install with:'
    Write-Warn '  winget install jqlang.jq'
  }
}

# -- Source resolution -----------------------------------

$script:StatuslineBytes = $null

function Resolve-Source([string]$ExplicitPath) {
  if ($ExplicitPath) {
    if (-not (Test-Path -LiteralPath $ExplicitPath -PathType Leaf)) {
      Die "file not found: $ExplicitPath"
    }
    $resolved = (Resolve-Path -LiteralPath $ExplicitPath).Path
    Write-Ok "using local source: $resolved"
    $script:StatuslineBytes = [IO.File]::ReadAllBytes($resolved)
    return
  }
  $url = "$REPO_RAW_BASE/statusline.sh"
  try {
    Download-Statusline $url
  } catch {
    Die "download failed: $url`nif the network is unavailable, download statusline.sh manually and invoke install.ps1 with -Source C:\path\to\statusline.sh"
  }
  Write-Ok 'fetched statusline.sh from GitHub'
}

# -- Install ---------------------------------------------

function Invoke-Install([string]$ExplicitPath) {
  # Validate settings.json BEFORE touching anything, so a broken file
  # aborts the install with zero side effects.
  $settings = Read-Settings
  Resolve-Source $ExplicitPath
  $sourceBytes = [byte[]]$script:StatuslineBytes
  $bashPath = Find-Bash

  if (-not (Test-Path -LiteralPath $ClaudeDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $ClaudeDir | Out-Null
  }

  # Only rewrite the script when its content differs; a re-install must not
  # silently discard local edits (e.g. API_FALLBACK_ENABLED=true).
  $sameScript = $false
  if (Test-Path -LiteralPath $Target -PathType Leaf) {
    $installed = [IO.File]::ReadAllBytes($Target)
    $sameScript = Test-BytesEqual $installed $sourceBytes
    if (-not $sameScript) {
      Write-Warn 'existing statusline.sh differs from the install source and will be overwritten; local edits (e.g. API_FALLBACK_ENABLED) will be lost'
    }
  }
  $changed = $false
  if ($sameScript) {
    Test-ScriptSyntax $bashPath $Target
    Write-Ok "script already up to date: $Target"
  } else {
    $tempScript = Join-Path $ClaudeDir ('.statusline.sh-' + $PID + '.tmp')
    try {
      [IO.File]::WriteAllBytes($tempScript, $sourceBytes)
      Test-ScriptSyntax $bashPath $tempScript
      Move-Item -LiteralPath $tempScript -Destination $Target -Force -ErrorAction Stop
      Write-Ok "installed script: $Target"
      $changed = $true
    } catch {
      Remove-Item -LiteralPath $tempScript -Force -ErrorAction SilentlyContinue
      throw
    }
  }
  Test-Jq $bashPath

  $command = Build-Command $bashPath
  $existing = $null
  if ($settings.PSObject.Properties['statusLine']) {
    $existing = $settings.statusLine.command
  }
  if ($existing -and $existing -ne $command) {
    Write-Warn 'existing statusLine config found and will be overwritten (previous settings backed up as settings.json.bak)'
  }
  $statusLine = [pscustomobject]@{ type = 'command'; command = $command }
  if ($settings.PSObject.Properties['statusLine']) {
    $settings.statusLine = $statusLine
  } else {
    $settings | Add-Member -NotePropertyName statusLine -NotePropertyValue $statusLine
  }
  $configChanged = Write-SettingsIfChanged $settings
  if ($configChanged) {
    Write-Host "  statusLine command: $command"
  }
  $changed = $configChanged -or $changed

  Write-Host ''
  if ($changed) {
    Write-Ok 'Install complete. Restart Claude Code (or run /statusline) to apply.'
  } else {
    Write-Ok 'Already up to date, nothing changed.'
  }
}

# -- Uninstall -------------------------------------------

function Invoke-Uninstall {
  if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
    $settings = Read-Settings
    if ($settings.PSObject.Properties['statusLine']) {
      Backup-Settings
      $settings.PSObject.Properties.Remove('statusLine')
      Write-SettingsText (Convert-SettingsToText $settings)
      Write-Ok "removed statusLine from $SettingsPath"
    } else {
      Write-Host 'No statusLine entry in settings.json, skipped.'
    }
  } else {
    Write-Host "No $SettingsPath found, skipped."
  }
  if (Test-Path -LiteralPath $Target -PathType Leaf) {
    Remove-Item -LiteralPath $Target -Force
    Write-Ok "deleted $Target"
  } else {
    Write-Host "No $Target found, skipped."
  }
  Write-Ok 'Uninstall complete. Restart Claude Code to restore the default statusline.'
}

# -- Main ------------------------------------------------

try {
  if ($Help) {
    Write-Host 'Usage (PowerShell in-memory):'
    Write-Host "  & ([scriptblock]::Create((irm '$REPO_RAW_BASE/install.ps1')))"
    Write-Host "  & ([scriptblock]::Create((irm '$REPO_RAW_BASE/install.ps1'))) -Uninstall"
    Write-Host ''
    Write-Host 'Options:'
    Write-Host '  -Source <path>   use a local statusline.sh instead of downloading it'
    Write-Host '  -Uninstall       remove statusLine from settings.json and delete statusline.sh'
    Write-Host '  -Test            run in an isolated temporary directory'
    Write-Host '  -TestRoot <dir>  run test mode using the specified isolated directory'
    Write-Host '  -Help            show this help'
    return
  }
  if ($Uninstall) {
    Invoke-Uninstall
    return
  }
  Invoke-Install $Source
} finally {
  if ($script:AutoTestRoot) {
    Remove-Item -LiteralPath $script:AutoTestRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
