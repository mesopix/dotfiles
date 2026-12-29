param(
  [string]$Source = '',
  [switch]$Uninstall,
  [switch]$Help
)

$ErrorActionPreference = 'Stop'

$REPO_RAW_BASE = 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline'

$OK = [string][char]0x2713
$COLOR = -not [bool]$env:NO_COLOR

function Write-Ok([string]$Msg) {
  if ($COLOR) { Write-Host "$OK $Msg" -ForegroundColor Green } else { Write-Host "$OK $Msg" }
}
function Die([string]$Msg) {
  throw [System.Exception]::new($Msg)
}

$HomeDir = $HOME
if (-not $HomeDir) { $HomeDir = $env:USERPROFILE }
if ($env:CLAUDE_CONFIG_DIR) {
  $ClaudeDir = [IO.Path]::GetFullPath($env:CLAUDE_CONFIG_DIR)
} else {
  $ClaudeDir = Join-Path $HomeDir '.claude'
}

$Target = Join-Path $ClaudeDir 'statusline.ps1'
$SettingsPath = Join-Path $ClaudeDir 'settings.json'
$LegacyPaths = @(
  (Join-Path $ClaudeDir '.claude-statusline.state.json'),
  (Join-Path $ClaudeDir '.claude-statusline.settings.bak'),
  (Join-Path $ClaudeDir '.claude-statusline.script.bak')
)

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# -- Generic helpers -------------------------------------

function Test-BytesEqual([byte[]]$Left, [byte[]]$Right) {
  if ($null -eq $Left -or $null -eq $Right) { return $false }
  if ($Left.Length -ne $Right.Length) { return $false }
  for ($i = 0; $i -lt $Left.Length; $i++) {
    if ($Left[$i] -ne $Right[$i]) { return $false }
  }
  return $true
}

function Test-HasProperty($Obj, [string]$Name) {
  if ($null -eq $Obj) { return $false }
  return ($null -ne $Obj.PSObject.Properties[$Name])
}

function Get-PropValue($Obj, [string]$Name) {
  if ($null -eq $Obj) { return $null }
  $prop = $Obj.PSObject.Properties[$Name]
  if ($null -eq $prop) { return $null }
  return $prop.Value
}

function Set-PropValue($Obj, [string]$Name, $Value) {
  $prop = $Obj.PSObject.Properties[$Name]
  if ($null -ne $prop) {
    $prop.Value = $Value
  } else {
    $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
  }
}

function Write-AtomicBytes([string]$Path, [byte[]]$Bytes) {
  $dir = Split-Path -Parent $Path
  $leaf = Split-Path -Leaf $Path
  $temp = Join-Path $dir ('.' + $leaf + '.' + $PID + '.' + [Guid]::NewGuid().ToString('N') + '.tmp')
  try {
    [IO.File]::WriteAllBytes($temp, $Bytes)
    Move-Item -LiteralPath $temp -Destination $Path -Force -ErrorAction Stop
  } catch {
    if (Test-Path -LiteralPath $temp) {
      Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
    throw
  }
}

function Add-RollbackSnapshot([hashtable]$Rollback, [string]$Path) {
  if (-not $Rollback.ContainsKey($Path)) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
      $Rollback[$Path] = [IO.File]::ReadAllBytes($Path)
    } else {
      $Rollback[$Path] = $null
    }
  }
}

function Invoke-Rollback([hashtable]$Rollback) {
  $paths = @($Rollback.Keys)
  [array]::Reverse($paths)
  foreach ($path in $paths) {
    try {
      $original = $Rollback[$path]
      if ($null -ne $original) {
        $dir = Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
          New-Item -ItemType Directory -Force -Path $dir | Out-Null
        }
        [IO.File]::WriteAllBytes($path, [byte[]]$original)
      } elseif (Test-Path -LiteralPath $path -PathType Leaf) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
      }
    } catch { }
  }
}

function Remove-LegacyFiles {
  foreach ($path in $LegacyPaths) {
    if (Test-Path -LiteralPath $path -PathType Leaf) {
      try {
        Remove-Item -LiteralPath $path -Force -ErrorAction Stop
        Write-Ok "removed legacy installer file: $path"
      } catch { }
    }
  }
}

function Remove-EmptyClaudeDir {
  try {
    if (Test-Path -LiteralPath $ClaudeDir -PathType Container) {
      if (@(Get-ChildItem -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue
      }
    }
  } catch { }
}

# -- JSON helpers ----------------------------------------

function ConvertFrom-JsonStrict([string]$Text, [string]$Label) {
  try {
    $parsed = $Text | ConvertFrom-Json
  } catch {
    Die "$Label is not valid JSON ($($_.Exception.Message)); operation cancelled, original files untouched. Fix it manually and re-run."
  }
  if ($null -eq $parsed -or $parsed -isnot [pscustomobject]) {
    Die "$Label is not valid JSON (top level is not an object); operation cancelled, original files untouched. Fix it manually and re-run."
  }
  return $parsed
}

function Read-SettingsObject {
  if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) {
    return [pscustomobject]@{}
  }
  $text = [IO.File]::ReadAllText($SettingsPath)
  if (-not $text -or -not $text.Trim()) {
    return [pscustomobject]@{}
  }
  return (ConvertFrom-JsonStrict $text $SettingsPath)
}

function Copy-JsonObject($Obj) {
  $json = ConvertTo-Json -InputObject $Obj -Depth 100
  if (-not $json) { return [pscustomobject]@{} }
  return ($json | ConvertFrom-Json)
}

function Convert-SettingsToText($ConfigObj) {
  $json = ConvertTo-Json -InputObject $ConfigObj -Depth 100
  if (-not $json) { $json = '{}' }
  return (($json -replace "`r`n", "`n") + "`n")
}

# -- Download / source -----------------------------------

$script:StatuslineBytes = $null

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
  $url = "$REPO_RAW_BASE/statusline.ps1"
  try {
    Download-Statusline $url
  } catch {
    Die "download failed: $url`nif the network is unavailable, download statusline.ps1 manually and invoke install.ps1 with -Source C:\path\to\statusline.ps1"
  }
  Write-Ok 'fetched statusline.ps1 from GitHub'
}

function Test-PowerShellSyntax([byte[]]$Bytes) {
  if ($null -eq $Bytes -or $Bytes.Length -eq 0) {
    Die 'statusline.ps1 source is empty; install cancelled.'
  }
  $text = [Text.Encoding]::UTF8.GetString($Bytes)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
    $text = $text.Substring(1)
  }
  $tokens = $null
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseInput($text, 'statusline.ps1', [ref]$tokens, [ref]$errors)
  if ($null -ne $errors -and $errors.Count -gt 0) {
    $messages = @()
    foreach ($err in $errors) { $messages += $err.Message }
    Die ("statusline.ps1 syntax check failed: " + ($messages -join '; '))
  }
}

# -- Command and settings helpers ------------------------

function Find-PowerShellExe {
  $pwshCmd = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
  if ($pwshCmd) {
    $p = $pwshCmd.Source
    if (-not $p) { $p = $pwshCmd.Path }
    if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p }
  }
  $systemDir = $env:SystemRoot
  if (-not $systemDir) { $systemDir = $env:windir }
  if ($systemDir) {
    $candidate = Join-Path $systemDir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  }
  $cmd = Get-Command 'powershell.exe' -ErrorAction SilentlyContinue
  if ($cmd) {
    $p = $cmd.Source
    if (-not $p) { $p = $cmd.Path }
    if ($p) { return $p }
  }
  return 'powershell.exe'
}

function Convert-ToWinPath([string]$Value) {
  return ($Value -replace '\\', '/')
}

function Build-Command([string]$PowerShellPath, [string]$ScriptPath) {
  return '"' + (Convert-ToWinPath $PowerShellPath) + '" -NoProfile -ExecutionPolicy Bypass -File "' + (Convert-ToWinPath $ScriptPath) + '"'
}

function Test-StatusLineMatches($Settings, [string]$Command) {
  if (-not (Test-HasProperty $Settings 'statusLine')) { return $false }
  $sl = Get-PropValue $Settings 'statusLine'
  if ($null -eq $sl -or $sl -isnot [pscustomobject]) { return $false }
  $props = @($sl.PSObject.Properties)
  if ($props.Count -ne 2) { return $false }
  if (-not (Test-HasProperty $sl 'type') -or -not (Test-HasProperty $sl 'command')) { return $false }
  if ([string](Get-PropValue $sl 'type') -cne 'command') { return $false }
  if ([string](Get-PropValue $sl 'command') -cne $Command) { return $false }
  return $true
}

function Set-SettingsStatusLine($Settings, [string]$Command) {
  $statusLine = [pscustomobject]@{
    type = 'command'
    command = $Command
  }
  Set-PropValue $Settings 'statusLine' $statusLine
}

# -- Install ---------------------------------------------

function Invoke-Install([string]$ExplicitPath) {
  $settings = Read-SettingsObject

  Resolve-Source $ExplicitPath
  $sourceBytes = [byte[]]$script:StatuslineBytes
  Test-PowerShellSyntax $sourceBytes

  $powerShellExe = Find-PowerShellExe
  $command = Build-Command $powerShellExe $Target

  $settingsChanged = -not (Test-StatusLineMatches $settings $command)
  $settingsBytes = $null
  if ($settingsChanged) {
    $nextSettings = Copy-JsonObject $settings
    Set-SettingsStatusLine $nextSettings $command
    $settingsBytes = $Utf8NoBom.GetBytes((Convert-SettingsToText $nextSettings))
  }

  $sameTarget = $false
  if (Test-Path -LiteralPath $Target -PathType Leaf) {
    $sameTarget = Test-BytesEqual ([IO.File]::ReadAllBytes($Target)) $sourceBytes
  }

  $legacyFound = $false
  foreach ($path in $LegacyPaths) {
    if (Test-Path -LiteralPath $path -PathType Leaf) { $legacyFound = $true }
  }

  if (-not $settingsChanged -and $sameTarget -and -not $legacyFound) {
    Write-Ok "script already up to date: $Target"
    Write-Ok "settings already up to date, unchanged: $SettingsPath"
    Write-Host ''
    Write-Ok 'Already up to date, nothing changed.'
    return
  }

  $rollback = @{}
  $createdClaudeDir = $false
  try {
    if (-not (Test-Path -LiteralPath $ClaudeDir -PathType Container)) {
      New-Item -ItemType Directory -Force -Path $ClaudeDir | Out-Null
      $createdClaudeDir = $true
    }

    if ($sameTarget) {
      Write-Ok "script already up to date: $Target"
    } else {
      Add-RollbackSnapshot $rollback $Target
      Write-AtomicBytes $Target $sourceBytes
      Write-Ok "installed script: $Target"
    }

    if ($settingsChanged) {
      Add-RollbackSnapshot $rollback $SettingsPath
      Write-AtomicBytes $SettingsPath $settingsBytes
      Write-Ok "wrote settings: $SettingsPath"
    } else {
      Write-Ok "settings already up to date, unchanged: $SettingsPath"
    }
  } catch {
    Invoke-Rollback $rollback
    if ($createdClaudeDir) { Remove-EmptyClaudeDir }
    throw
  }

  Remove-LegacyFiles

  if ($settingsChanged) {
    Write-Host "  statusLine command: $command"
  }
  Write-Host ''
  Write-Ok 'Install complete. Restart Claude Code (or run /statusline) to apply.'
}

# -- Uninstall -------------------------------------------

function Invoke-Uninstall {
  $settingsAction = 'none'
  $settingsOutBytes = $null
  if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
    $settings = Read-SettingsObject
    if (Test-HasProperty $settings 'statusLine') {
      $nextSettings = Copy-JsonObject $settings
      $nextSettings.PSObject.Properties.Remove('statusLine')
      if (@($nextSettings.PSObject.Properties).Count -eq 0) {
        $settingsAction = 'delete'
      } else {
        $settingsAction = 'write'
        $settingsOutBytes = $Utf8NoBom.GetBytes((Convert-SettingsToText $nextSettings))
      }
    }
  }

  $targetExists = Test-Path -LiteralPath $Target -PathType Leaf
  $legacyFound = $false
  foreach ($path in $LegacyPaths) {
    if (Test-Path -LiteralPath $path -PathType Leaf) { $legacyFound = $true }
  }

  if ($settingsAction -eq 'none' -and -not $targetExists -and -not $legacyFound) {
    Write-Host "Nothing to uninstall in $ClaudeDir."
    return
  }

  $rollback = @{}
  try {
    if ($settingsAction -eq 'write') {
      Add-RollbackSnapshot $rollback $SettingsPath
      Write-AtomicBytes $SettingsPath $settingsOutBytes
      Write-Ok "removed statusLine from $SettingsPath (kept other settings)"
    } elseif ($settingsAction -eq 'delete') {
      Add-RollbackSnapshot $rollback $SettingsPath
      Remove-Item -LiteralPath $SettingsPath -Force -ErrorAction Stop
      Write-Ok "deleted settings: $SettingsPath"
    }

    if ($targetExists) {
      Add-RollbackSnapshot $rollback $Target
      Remove-Item -LiteralPath $Target -Force -ErrorAction Stop
      Write-Ok "deleted $Target"
    }
  } catch {
    Invoke-Rollback $rollback
    throw
  }

  Remove-LegacyFiles
  Remove-EmptyClaudeDir

  Write-Ok 'Uninstall complete. Restart Claude Code to restore the default statusline.'
}

# -- Main ------------------------------------------------

if ($Help) {
  Write-Host 'Usage (PowerShell in-memory):'
  Write-Host "  iex (irm '$REPO_RAW_BASE/install.ps1')"
  Write-Host "  iex (irm '$REPO_RAW_BASE/uninstall.ps1')"
  Write-Host ''
  Write-Host 'Options:'
  Write-Host '  -Source <path>   use a local statusline.ps1 instead of downloading it'
  Write-Host '  -Uninstall       remove statusline.ps1 and the statusLine entry from settings.json'
  Write-Host '  -Help            show this help'
  return
}
if ($Uninstall) {
  Invoke-Uninstall
  return
}
Invoke-Install $Source
