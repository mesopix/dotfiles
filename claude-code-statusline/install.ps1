param(
  [string]$Source = '',
  [switch]$Uninstall,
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

$HomeDir = $HOME
if (-not $HomeDir) { $HomeDir = $env:USERPROFILE }
if ($env:CLAUDE_CONFIG_DIR) {
  $ClaudeDir = [IO.Path]::GetFullPath($env:CLAUDE_CONFIG_DIR)
} else {
  $ClaudeDir = Join-Path $HomeDir '.claude'
}

$Target = Join-Path $ClaudeDir 'statusline.ps1'
$SettingsPath = Join-Path $ClaudeDir 'settings.json'
$StatePath = Join-Path $ClaudeDir '.claude-statusline.state.json'
$SettingsBackupPath = Join-Path $ClaudeDir '.claude-statusline.settings.bak'
$TargetBackupPath = Join-Path $ClaudeDir '.claude-statusline.script.bak'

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

function Write-AtomicText([string]$Path, [string]$Text) {
  Write-AtomicBytes $Path ($Utf8NoBom.GetBytes($Text))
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

function Copy-JsonObject($Obj) {
  $json = ConvertTo-Json -InputObject $Obj -Depth 100
  if (-not $json) { return [pscustomobject]@{} }
  return ($json | ConvertFrom-Json)
}

function Convert-ObjectToComparable($Obj) {
  $json = ConvertTo-Json -InputObject $Obj -Depth 100
  if (-not $json) { $json = '{}' }
  return ($json -replace "`r`n", "`n")
}

function Read-SettingsFile([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    return [pscustomobject]@{
      Exists = $false
      RawBytes = $null
      RawText = ''
      Object = $null
    }
  }
  $bytes = [IO.File]::ReadAllBytes($Path)
  $text = [IO.File]::ReadAllText($Path)
  if (-not $text -or -not $text.Trim()) {
    $obj = [pscustomobject]@{}
  } else {
    $obj = ConvertFrom-JsonStrict $text $Path
  }
  return [pscustomobject]@{
    Exists = $true
    RawBytes = $bytes
    RawText = $text
    Object = $obj
  }
}

function Convert-SettingsToText($ConfigObj) {
  $json = ConvertTo-Json -InputObject $ConfigObj -Depth 100
  if (-not $json) { $json = '{}' }
  return (($json -replace "`r`n", "`n") + "`n")
}

function Convert-StateToText($StateObj) {
  $json = ConvertTo-Json -InputObject $StateObj -Depth 10
  return (($json -replace "`r`n", "`n") + "`n")
}

function Read-StateFile {
  if (-not (Test-Path -LiteralPath $StatePath -PathType Leaf)) {
    return $null
  }
  $text = [IO.File]::ReadAllText($StatePath)
  try {
    $state = $text | ConvertFrom-Json
  } catch {
    Die "install state file is not valid JSON: $StatePath ($($_.Exception.Message)); operation cancelled, original files untouched."
  }
  if ($null -eq $state -or $state -isnot [pscustomobject]) {
    Die "install state file is invalid: $StatePath; operation cancelled, original files untouched."
  }
  if (-not (Test-HasProperty $state 'version') -or [int](Get-PropValue $state 'version') -ne 1) {
    Die "install state file has an unsupported version: $StatePath; operation cancelled, original files untouched."
  }
  foreach ($name in @('claudeDirExisted', 'settingsExisted', 'hadStatusLine', 'targetExisted')) {
    if (-not (Test-HasProperty $state $name) -or -not ((Get-PropValue $state $name) -is [bool])) {
      Die "install state file is missing a required field: $StatePath; operation cancelled, original files untouched."
    }
  }
  if (-not (Test-HasProperty $state 'installedCommand')) {
    Die "install state file is missing a required field: $StatePath; operation cancelled, original files untouched."
  }
  return $state
}

function Test-StateBackupsPresent($State) {
  if ((Get-PropValue $State 'settingsExisted') -eq $true -and -not (Test-Path -LiteralPath $SettingsBackupPath -PathType Leaf)) {
    Die "pre-install settings backup is missing: $SettingsBackupPath; operation cancelled, original files untouched."
  }
  if ((Get-PropValue $State 'targetExisted') -eq $true -and -not (Test-Path -LiteralPath $TargetBackupPath -PathType Leaf)) {
    Die "pre-install script backup is missing: $TargetBackupPath; operation cancelled, original files untouched."
  }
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
  # Validate every input before touching the filesystem.
  $settingsInfo = Read-SettingsFile $SettingsPath
  $state = Read-StateFile
  if ($null -ne $state) {
    Test-StateBackupsPresent $state
  } else {
    if (Test-Path -LiteralPath $SettingsBackupPath -PathType Leaf) {
      Die "an untracked backup file already exists: $SettingsBackupPath; install cancelled, original files untouched."
    }
    if (Test-Path -LiteralPath $TargetBackupPath -PathType Leaf) {
      Die "an untracked backup file already exists: $TargetBackupPath; install cancelled, original files untouched."
    }
  }

  Resolve-Source $ExplicitPath
  $sourceBytes = [byte[]]$script:StatuslineBytes
  Test-PowerShellSyntax $sourceBytes

  $powerShellExe = Find-PowerShellExe
  $command = Build-Command $powerShellExe $Target

  $settings = $settingsInfo.Object
  if ($null -eq $settings) { $settings = [pscustomobject]@{} }

  $targetExists = Test-Path -LiteralPath $Target -PathType Leaf
  $targetBytes = $null
  $sameTarget = $false
  if ($targetExists) {
    $targetBytes = [IO.File]::ReadAllBytes($Target)
    $sameTarget = Test-BytesEqual $targetBytes $sourceBytes
    if (-not $sameTarget) {
      Write-Warn 'existing statusline.ps1 differs from the install source and will be overwritten; local edits (e.g. API_FALLBACK_ENABLED) will be lost'
    }
  }

  $settingsMatches = Test-StatusLineMatches $settings $command
  if (-not $settingsMatches -and (Test-HasProperty $settings 'statusLine')) {
    Write-Warn 'existing statusLine config found and will be replaced (pre-install state is preserved in a backup until uninstall)'
  }

  $settingsChanged = $false
  $settingsBytes = $null
  if (-not $settingsMatches) {
    $nextSettings = Copy-JsonObject $settings
    Set-SettingsStatusLine $nextSettings $command
    $settingsChanged = $true
    $settingsBytes = $Utf8NoBom.GetBytes((Convert-SettingsToText $nextSettings))
  }

  $isFirstInstall = ($null -eq $state)
  $stateChanged = $false
  $stateText = $null
  $newState = $null
  if ($isFirstInstall) {
    $claudeDirExisted = Test-Path -LiteralPath $ClaudeDir -PathType Container
    $newState = [pscustomobject]@{
      version = 1
      claudeDirExisted = [bool]$claudeDirExisted
      settingsExisted = [bool]$settingsInfo.Exists
      hadStatusLine = [bool](Test-HasProperty $settings 'statusLine')
      targetExisted = [bool]$targetExists
      installedCommand = $command
    }
    $stateChanged = $true
    $stateText = Convert-StateToText $newState
  } elseif ([string](Get-PropValue $state 'installedCommand') -cne $command) {
    $newState = Copy-JsonObject $state
    Set-PropValue $newState 'installedCommand' $command
    $stateChanged = $true
    $stateText = Convert-StateToText $newState
  }

  $settingsBackupNeeded = $isFirstInstall -and $settingsInfo.Exists
  $targetBackupNeeded = $isFirstInstall -and $targetExists
  $scriptChanged = -not $sameTarget
  $backupsChanged = $settingsBackupNeeded -or $targetBackupNeeded

  if (-not $scriptChanged -and -not $settingsChanged -and -not $stateChanged -and -not $backupsChanged) {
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

    if ($settingsBackupNeeded) {
      Add-RollbackSnapshot $rollback $SettingsBackupPath
      Write-AtomicBytes $SettingsBackupPath $settingsInfo.RawBytes
    }
    if ($targetBackupNeeded) {
      Add-RollbackSnapshot $rollback $TargetBackupPath
      Write-AtomicBytes $TargetBackupPath $targetBytes
    }

    if ($scriptChanged) {
      Add-RollbackSnapshot $rollback $Target
      Write-AtomicBytes $Target $sourceBytes
      Write-Ok "installed script: $Target"
    } else {
      Write-Ok "script already up to date: $Target"
    }

    if ($settingsChanged) {
      Add-RollbackSnapshot $rollback $SettingsPath
      Write-AtomicBytes $SettingsPath $settingsBytes
      Write-Ok "wrote settings: $SettingsPath"
    } else {
      Write-Ok "settings already up to date, unchanged: $SettingsPath"
    }

    if ($stateChanged) {
      Add-RollbackSnapshot $rollback $StatePath
      Write-AtomicText $StatePath $stateText
    }
  } catch {
    Invoke-Rollback $rollback
    if ($createdClaudeDir) {
      try {
        if (Test-Path -LiteralPath $ClaudeDir -PathType Container) {
          if (@(Get-ChildItem -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
            Remove-Item -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue
          }
        }
      } catch { }
    }
    throw
  }

  if ($settingsChanged) {
    Write-Host "  statusLine command: $command"
  }
  Write-Host ''
  Write-Ok 'Install complete. Restart Claude Code (or run /statusline) to apply.'
}

# -- Uninstall -------------------------------------------

function Invoke-Uninstall {
  if (-not (Test-Path -LiteralPath $StatePath -PathType Leaf)) {
    Write-Host "No statusline install state found in $ClaudeDir, nothing to uninstall."
    return
  }

  $state = Read-StateFile
  Test-StateBackupsPresent $state

  $settingsExisted = [bool](Get-PropValue $state 'settingsExisted')
  $targetExisted = [bool](Get-PropValue $state 'targetExisted')
  $claudeDirExisted = [bool](Get-PropValue $state 'claudeDirExisted')

  $originalSettingsInfo = $null
  if ($settingsExisted) {
    $originalSettingsInfo = Read-SettingsFile $SettingsBackupPath
    if (-not $originalSettingsInfo.Exists) {
      Die "pre-install settings backup is missing: $SettingsBackupPath; uninstall cancelled, original files untouched."
    }
  }

  $targetBackupBytes = $null
  if ($targetExisted) {
    $targetBackupBytes = [IO.File]::ReadAllBytes($TargetBackupPath)
  }

  $currentSettingsInfo = Read-SettingsFile $SettingsPath

  $settingsAction = 'none'
  $settingsOutBytes = $null
  if ($currentSettingsInfo.Exists) {
    $currentSettings = $currentSettingsInfo.Object
    if ($settingsExisted) {
      $originalSettings = $originalSettingsInfo.Object
      $originalHasStatusLine = Test-HasProperty $originalSettings 'statusLine'
      $originalStatusLine = $null
      if ($originalHasStatusLine) {
        $originalStatusLine = Get-PropValue $originalSettings 'statusLine'
      }

      $currentNoStatusLine = Copy-JsonObject $currentSettings
      if (Test-HasProperty $currentNoStatusLine 'statusLine') {
        $currentNoStatusLine.PSObject.Properties.Remove('statusLine')
      }
      $originalNoStatusLine = Copy-JsonObject $originalSettings
      if (Test-HasProperty $originalNoStatusLine 'statusLine') {
        $originalNoStatusLine.PSObject.Properties.Remove('statusLine')
      }
      $sameUnrelated = ((Convert-ObjectToComparable $currentNoStatusLine) -ceq (Convert-ObjectToComparable $originalNoStatusLine))

      if ($sameUnrelated) {
        if (-not (Test-BytesEqual $currentSettingsInfo.RawBytes $originalSettingsInfo.RawBytes)) {
          $settingsAction = 'write'
          $settingsOutBytes = $originalSettingsInfo.RawBytes
        }
      } else {
        $nextSettings = Copy-JsonObject $currentSettings
        if ($originalHasStatusLine) {
          Set-PropValue $nextSettings 'statusLine' $originalStatusLine
        } elseif (Test-HasProperty $nextSettings 'statusLine') {
          $nextSettings.PSObject.Properties.Remove('statusLine')
        }
        if ((Convert-ObjectToComparable $nextSettings) -cne (Convert-ObjectToComparable $currentSettings)) {
          $settingsAction = 'write'
          $settingsOutBytes = $Utf8NoBom.GetBytes((Convert-SettingsToText $nextSettings))
        }
      }
    } else {
      if (Test-HasProperty $currentSettings 'statusLine') {
        $nextSettings = Copy-JsonObject $currentSettings
        $nextSettings.PSObject.Properties.Remove('statusLine')
        if (@($nextSettings.PSObject.Properties).Count -eq 0) {
          $settingsAction = 'delete'
        } else {
          $settingsAction = 'write'
          $settingsOutBytes = $Utf8NoBom.GetBytes((Convert-SettingsToText $nextSettings))
        }
      } elseif ($currentSettingsInfo.RawText.Trim() -eq '' -or @($currentSettings.PSObject.Properties).Count -eq 0) {
        $settingsAction = 'delete'
      }
    }
  } elseif ($settingsExisted) {
    $settingsAction = 'write'
    $settingsOutBytes = $originalSettingsInfo.RawBytes
  }

  $targetAction = 'none'
  $targetOutBytes = $null
  if ($targetExisted) {
    $currentTargetExists = Test-Path -LiteralPath $Target -PathType Leaf
    $sameTarget = $false
    if ($currentTargetExists) {
      $sameTarget = Test-BytesEqual ([IO.File]::ReadAllBytes($Target)) $targetBackupBytes
    }
    if (-not $sameTarget) {
      $targetAction = 'write'
      $targetOutBytes = $targetBackupBytes
    }
  } elseif (Test-Path -LiteralPath $Target -PathType Leaf) {
    $targetAction = 'delete'
  }

  $rollback = @{}
  try {
    if ($settingsAction -eq 'write') {
      Add-RollbackSnapshot $rollback $SettingsPath
      Write-AtomicBytes $SettingsPath $settingsOutBytes
      if ($settingsExisted) {
        Write-Ok "restored settings: $SettingsPath"
      } else {
        Write-Ok "removed statusLine from $SettingsPath (kept other settings)"
      }
    } elseif ($settingsAction -eq 'delete') {
      Add-RollbackSnapshot $rollback $SettingsPath
      Remove-Item -LiteralPath $SettingsPath -Force -ErrorAction Stop
      Write-Ok "deleted settings: $SettingsPath"
    } elseif ($currentSettingsInfo.Exists) {
      if ($settingsExisted) {
        Write-Ok "settings unchanged: $SettingsPath"
      } else {
        Write-Ok "statusLine already absent from $SettingsPath"
      }
    } else {
      Write-Host "No $SettingsPath found, skipped."
    }

    if ($targetAction -eq 'write') {
      Add-RollbackSnapshot $rollback $Target
      Write-AtomicBytes $Target $targetOutBytes
      Write-Ok "restored script: $Target"
    } elseif ($targetAction -eq 'delete') {
      Add-RollbackSnapshot $rollback $Target
      Remove-Item -LiteralPath $Target -Force -ErrorAction Stop
      Write-Ok "deleted $Target"
    } else {
      Write-Host "No $Target changes needed."
    }

    Add-RollbackSnapshot $rollback $StatePath
    Remove-Item -LiteralPath $StatePath -Force -ErrorAction Stop

    if ($settingsExisted -and (Test-Path -LiteralPath $SettingsBackupPath -PathType Leaf)) {
      Add-RollbackSnapshot $rollback $SettingsBackupPath
      Remove-Item -LiteralPath $SettingsBackupPath -Force -ErrorAction Stop
    }
    if ($targetExisted -and (Test-Path -LiteralPath $TargetBackupPath -PathType Leaf)) {
      Add-RollbackSnapshot $rollback $TargetBackupPath
      Remove-Item -LiteralPath $TargetBackupPath -Force -ErrorAction Stop
    }
  } catch {
    Invoke-Rollback $rollback
    throw
  }

  if (-not $claudeDirExisted) {
    try {
      if (Test-Path -LiteralPath $ClaudeDir -PathType Container) {
        if (@(Get-ChildItem -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
          Remove-Item -LiteralPath $ClaudeDir -Force -ErrorAction SilentlyContinue
        }
      }
    } catch { }
  }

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
  Write-Host '  -Uninstall       restore pre-install statusLine, remove statusline.ps1 and installer state'
  Write-Host '  -Help            show this help'
  return
}
if ($Uninstall) {
  Invoke-Uninstall
  return
}
Invoke-Install $Source
