param(
  [string]$Source = '',
  [switch]$Uninstall,
  [switch]$Test,
  [string]$TestRoot = '',
  [switch]$Help
)

$ErrorActionPreference = 'Stop'

$REPO_RAW_BASE = 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync'
$TOOL_NAME = 'git-config-sync'

$OK = [string][char]0x2713
$WARN = [string][char]0x26A0
$DASH = [string][char]0x2014
$COLOR = -not [bool]$env:NO_COLOR

# The install flow buffers its lines so a no-op run prints a single summary
# line rather than a multi-line report that reads like a failure.
$script:NOTICES = @()
function Notice-Ok([string]$Msg) { $script:NOTICES += "$OK $Msg" }
function Notice-Warn([string]$Msg) { $script:NOTICES += "$WARN $Msg" }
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
$HomeDir = $null
$GlobalConfigPath = $null
if ($TestMode) {
  if ($TestRoot) {
    $TestBase = [IO.Path]::GetFullPath($TestRoot)
  } else {
    $TestBase = Join-Path ([IO.Path]::GetTempPath()) ('git-config-sync-test-' + [guid]::NewGuid().ToString('N'))
    $script:AutoTestRoot = $TestBase
  }
  $MANAGED_DIR = Join-Path (Join-Path $TestBase 'appdata') $TOOL_NAME
  $HomeDir = Join-Path $TestBase 'home'
  $GlobalConfigPath = Join-Path $HomeDir '.gitconfig'
} else {
  if (-not $env:APPDATA) {
    Die 'Environment variable APPDATA is not set; cannot determine the user config directory'
  }
  $MANAGED_DIR = Join-Path $env:APPDATA $TOOL_NAME
}
$MANAGED = Join-Path $MANAGED_DIR 'gitconfig'
# git stores include.path verbatim; forward slashes work on every platform.
$MANAGED_INCLUDE = $MANAGED -replace '\\', '/'

# -- git helpers -----------------------------------------

function Require-Git {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Die 'git not found: sync and syntax validation both require it. Install from https://git-scm.com/downloads'
  }
}

function Invoke-Git([string[]]$GitArgs) {
  $oldErrorAction = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $lines = & git @GitArgs 2>&1 | ForEach-Object {
      if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { [string]$_ }
    }
    $out = ($lines -join "`n").Trim()
    $status = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldErrorAction
  }
  return [pscustomobject]@{ Status = $status; Output = $out }
}

function Get-GlobalConfigArgs {
  if ($TestMode) {
    return @('config', '--file', $GlobalConfigPath)
  }
  return @('config', '--global')
}

function Invoke-GitConfig([string[]]$ConfigArgs) {
  $prefix = Get-GlobalConfigArgs
  $fullArgs = $prefix + $ConfigArgs
  return Invoke-Git $fullArgs
}

function Initialize-TestDirs {
  if ($TestMode) {
    New-Item -ItemType Directory -Force -Path $HomeDir | Out-Null
  }
}

# Existing include.path values (empty when the key is absent, exit code 1).
function Get-IncludePaths {
  $r = Invoke-GitConfig @('--get-all', 'include.path')
  if ($r.Status -ne 0) { return @() }
  if (-not $r.Output) { return @() }
  return @($r.Output -split "`r?`n")
}

function Same-Path([string]$Left, [string]$Right) {
  return (($Left -replace '\\', '/') -ieq ($Right -replace '\\', '/'))
}

# Remove only the entries pointing at the managed file; include.path values
# belonging to other tools are preserved.
function Unset-IncludeEntries([string[]]$Spellings) {
  foreach ($stored in $Spellings) {
    $pattern = '^' + [regex]::Escape($stored) + '$'
    $r = Invoke-GitConfig @('--unset-all', 'include.path', $pattern)
    if ($r.Status -ne 0 -and $r.Status -ne 5) {
      Die "unable to update global include.path: $($r.Output)"
    }
  }
}

# -- include.path management -----------------------------

# Idempotent: nothing is written when exactly one matching entry already
# exists. Duplicate or differently-spelled matches collapse into one.
function Ensure-Include {
  $found = @(Get-IncludePaths | Where-Object { Same-Path $_ $MANAGED_INCLUDE })
  if ($found.Count -eq 1 -and $found[0] -ceq $MANAGED_INCLUDE) {
    Notice-Ok "global include.path already set: $MANAGED_INCLUDE"
    return $false
  }
  if ($found.Count -gt 1) {
    Notice-Warn "found $($found.Count) duplicate include.path entries; merging into one"
  }
  if ($found.Count -gt 0) {
    Unset-IncludeEntries ($found | Select-Object -Unique)
  }
  $r = Invoke-GitConfig @('--add', 'include.path', $MANAGED_INCLUDE)
  if ($r.Status -ne 0) { Die "unable to write global include.path: $($r.Output)" }
  Notice-Ok "added include.path to global config: $MANAGED_INCLUDE"
  return $true
}

# -- Managed file install (temp + rename, atomic) --------

function Test-BytesEqual([byte[]]$Left, [byte[]]$Right) {
  if ($null -eq $Left -or $null -eq $Right) { return $false }
  if ($Left.Length -ne $Right.Length) { return $false }
  for ($i = 0; $i -lt $Left.Length; $i++) {
    if ($Left[$i] -ne $Right[$i]) { return $false }
  }
  return $true
}

# Validate the source via git BEFORE replacing anything, so a broken file
# aborts with the previous install untouched.
function Install-Managed([byte[]]$SourceBytes) {
  if (Test-Path -LiteralPath $MANAGED) {
    $existing = [IO.File]::ReadAllBytes($MANAGED)
    if (Test-BytesEqual $existing $SourceBytes) {
      Notice-Ok "managed config is already up to date: $MANAGED"
      return $false
    }
    Notice-Warn "existing managed config differs from the source and will be overwritten $DASH local changes will be lost"
  }
  New-Item -ItemType Directory -Force -Path $MANAGED_DIR | Out-Null
  $temp = Join-Path $MANAGED_DIR (".gitconfig-$PID.tmp")
  try {
    [IO.File]::WriteAllBytes($temp, $SourceBytes)
  } catch {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Die "unable to write: $temp ($($_.Exception.Message))"
  }
  $r = Invoke-Git @('config', '--file', $temp, '--list')
  if ($r.Status -ne 0) {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Die "invalid gitconfig source:`n$($r.Output)"
  }
  try {
    Move-Item -LiteralPath $temp -Destination $MANAGED -Force -ErrorAction Stop
  } catch {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Die "unable to move $temp into place ($($_.Exception.Message))"
  }
  Notice-Ok "installed managed config: $MANAGED"
  return $true
}

# -- Source resolution -----------------------------------

$script:SourceBytes = $null

function Resolve-Source([string]$ExplicitPath) {
  if ($ExplicitPath) {
    if (-not (Test-Path -LiteralPath $ExplicitPath -PathType Leaf)) {
      Die "file not found: $ExplicitPath"
    }
    $resolved = (Resolve-Path -LiteralPath $ExplicitPath).Path
    Notice-Ok "using local source: $resolved"
    $script:SourceBytes = [IO.File]::ReadAllBytes($resolved)
    return
  }
  $url = "$REPO_RAW_BASE/gitconfig"
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  } catch { }
  try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'git-config-sync-installer')
    try {
      $script:SourceBytes = $wc.DownloadData($url)
    } finally {
      $wc.Dispose()
    }
  } catch {
    $hint = 'if the network is unavailable, download gitconfig manually and invoke install.ps1 with -Source C:\path\to\gitconfig'
    Die "download failed: $url`n$hint"
  }
  Notice-Ok 'fetched gitconfig from GitHub'
}

# -- Install ---------------------------------------------

function Do-Install([string]$ExplicitPath) {
  Require-Git
  Initialize-TestDirs
  Resolve-Source $ExplicitPath
  $sourceBytes = [byte[]]$script:SourceBytes
  $fileChanged = Install-Managed $sourceBytes
  $incChanged = Ensure-Include

  # Tailor the closing output: a no-op run prints one affirmative line,
  # so it can't be mistaken for a failure.
  if (-not $fileChanged -and -not $incChanged) {
    if ($COLOR) { Write-Host "Already up to date $DASH nothing to do." -ForegroundColor Green }
    else { Write-Host "Already up to date $DASH nothing to do." }
  } else {
    $script:NOTICES | ForEach-Object { Write-Host $_ }
    if ($COLOR) { Write-Host 'Sync complete. Managed config overrides same-name global settings and takes effect immediately.' -ForegroundColor Green }
    else { Write-Host 'Sync complete. Managed config overrides same-name global settings and takes effect immediately.' }
  }
}

# -- Uninstall -------------------------------------------

function Do-Uninstall {
  Require-Git
  Initialize-TestDirs
  $changed = $false
  $found = @(Get-IncludePaths | Where-Object { Same-Path $_ $MANAGED_INCLUDE })
  if ($found.Count -gt 0) {
    Unset-IncludeEntries ($found | Select-Object -Unique)
    Write-Ok "removed include.path entry pointing to the managed file: $MANAGED_INCLUDE"
    $changed = $true
  }
  if (Test-Path -LiteralPath $MANAGED) {
    Remove-Item -LiteralPath $MANAGED -Force
    Write-Ok "deleted $MANAGED"
    try { Remove-Item -LiteralPath $MANAGED_DIR -Force -ErrorAction Stop } catch { }
    $changed = $true
  }
  if ($changed) {
    if ($COLOR) { Write-Host 'Uninstall complete. Other global config and include.path entries were not touched.' -ForegroundColor Green }
    else { Write-Host 'Uninstall complete. Other global config and include.path entries were not touched.' }
  } else {
    if ($COLOR) { Write-Host 'Nothing to uninstall.' -ForegroundColor Green }
    else { Write-Host 'Nothing to uninstall.' }
  }
}

# -- Main ------------------------------------------------

try {
  if ($Help) {
    Write-Host 'Usage (PowerShell in-memory):'
    Write-Host "  & ([scriptblock]::Create((irm '$REPO_RAW_BASE/install.ps1')))"
    Write-Host "  & ([scriptblock]::Create((irm '$REPO_RAW_BASE/install.ps1'))) -Uninstall"
    Write-Host ''
    Write-Host 'Options:'
    Write-Host '  -Source <path>   use a local gitconfig instead of downloading it'
    Write-Host '  -Uninstall       remove the managed include.path entry and delete the managed file'
    Write-Host '  -Test            run in an isolated temporary directory'
    Write-Host '  -TestRoot <dir>  run test mode using the specified isolated directory'
    Write-Host '  -Help            show this help'
    return
  }
  if ($Uninstall) {
    Do-Uninstall
    return
  }
  Do-Install $Source
} finally {
  if ($script:AutoTestRoot) {
    Remove-Item -LiteralPath $script:AutoTestRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
