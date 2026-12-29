$ErrorActionPreference = 'Stop'

$installerPath = Join-Path $PSScriptRoot 'install.ps1'
$sourcePath = Join-Path $PSScriptRoot 'gitconfig'
$installerCode = [IO.File]::ReadAllText($installerPath)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Assert-True([bool]$Condition, [string]$Message) {
  if (-not $Condition) { throw "FAIL: $Message" }
  Write-Host "[PASS] $Message"
}

function Assert-BytesEqual([byte[]]$Left, [byte[]]$Right, [string]$Message) {
  if ($null -eq $Left -or $null -eq $Right -or $Left.Length -ne $Right.Length) {
    Assert-True $false $Message
    return
  }
  for ($i = 0; $i -lt $Left.Length; $i++) {
    if ($Left[$i] -ne $Right[$i]) {
      Assert-True $false $Message
      return
    }
  }
  Assert-True $true $Message
}

function Get-FileHashText([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '<missing>' }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Invoke-Installer([hashtable]$Arguments) {
  $block = [scriptblock]::Create($installerCode)
  & $block @Arguments 6>$null | Out-Null
}

function Invoke-Git([string[]]$GitArgs) {
  $oldErrorAction = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & git @GitArgs 2>$null
    $status = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldErrorAction
  }
  $lines = @()
  if ($null -ne $out) { $lines = @($out) }
  return [pscustomobject]@{ Status = $status; Lines = $lines }
}

function Get-IncludeValues([string]$ConfigFile) {
  $r = Invoke-Git @('config', '--file', $ConfigFile, '--get-all', 'include.path')
  if ($r.Status -ne 0) { return @() }
  return @($r.Lines | ForEach-Object { [string]$_ } | Where-Object { $_ -ne '' })
}

function Add-IncludeEntry([string]$ConfigFile, [string]$Value) {
  $r = Invoke-Git @('config', '--file', $ConfigFile, '--add', 'include.path', $Value)
  if ($r.Status -ne 0) { throw "unable to seed include.path in test config: $Value" }
}

$testBase = Join-Path ([IO.Path]::GetTempPath()) ('git-config-sync-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $testBase | Out-Null

try {
  Write-Host 'git-config-sync tests'

  # Main scenario: duplicate merge, preservation, install/uninstall idempotency.
  $scenarioRoot = Join-Path $testBase 'main'
  $homeDir = Join-Path $scenarioRoot 'home'
  New-Item -ItemType Directory -Force -Path $homeDir | Out-Null
  $globalConfig = Join-Path $homeDir '.gitconfig'
  $managed = Join-Path (Join-Path $scenarioRoot 'appdata') 'git-config-sync\gitconfig'
  $managedInclude = $managed -replace '\\', '/'
  $otherInclude = 'C:/other/tool/gitconfig'

  Add-IncludeEntry $globalConfig $otherInclude
  Add-IncludeEntry $globalConfig $managedInclude
  Add-IncludeEntry $globalConfig $managedInclude
  Assert-True (@(Get-IncludeValues $globalConfig).Count -eq 3) 'seed config has one other and two duplicate managed include entries'

  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Source = $sourcePath }
  Assert-True (Test-Path -LiteralPath $managed -PathType Leaf) 'install creates managed gitconfig'
  Assert-BytesEqual ([IO.File]::ReadAllBytes($managed)) ([IO.File]::ReadAllBytes($sourcePath)) 'installed gitconfig matches source bytes'

  $includes = @(Get-IncludeValues $globalConfig)
  $managedEntries = @($includes | Where-Object { ($_ -replace '\\', '/') -ieq $managedInclude })
  $otherEntries = @($includes | Where-Object { $_ -ieq $otherInclude })
  Assert-True ($managedEntries.Count -eq 1) 'install collapses duplicate managed include entries'
  Assert-True ($otherEntries.Count -eq 1) 'install preserves other include entries'

  $managedHash = Get-FileHashText $managed
  $globalHash = Get-FileHashText $globalConfig
  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Source = $sourcePath }
  Assert-True ((Get-FileHashText $managed) -eq $managedHash) 'second install does not rewrite managed gitconfig'
  Assert-True ((Get-FileHashText $globalConfig) -eq $globalHash) 'second install does not rewrite global git config'
  Assert-True (@(Get-ChildItem -LiteralPath (Split-Path $managed) -Force -Filter '*.tmp').Count -eq 0) 'install leaves no temporary files'

  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Uninstall = $true }
  Assert-True (-not (Test-Path -LiteralPath $managed)) 'uninstall deletes managed gitconfig'
  $afterUninstall = @(Get-IncludeValues $globalConfig)
  Assert-True (@($afterUninstall | Where-Object { ($_ -replace '\\', '/') -ieq $managedInclude }).Count -eq 0) 'uninstall removes managed include entry'
  Assert-True (@($afterUninstall | Where-Object { $_ -ieq $otherInclude }).Count -eq 1) 'uninstall preserves other include entries'

  $globalHashAfterUninstall = Get-FileHashText $globalConfig
  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Uninstall = $true }
  Assert-True ((Get-FileHashText $globalConfig) -eq $globalHashAfterUninstall) 'second uninstall does not rewrite global git config'
  Assert-True (-not (Test-Path -LiteralPath $managed)) 'second uninstall keeps managed gitconfig absent'

  # Fresh scenario: no pre-existing global config.
  $freshRoot = Join-Path $testBase 'fresh'
  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Source = $sourcePath }
  $freshManaged = Join-Path (Join-Path $freshRoot 'appdata') 'git-config-sync\gitconfig'
  $freshGlobal = Join-Path $freshRoot 'home\.gitconfig'
  Assert-True (Test-Path -LiteralPath $freshManaged -PathType Leaf) 'fresh install creates managed gitconfig'
  Assert-True (@(Get-IncludeValues $freshGlobal).Count -eq 1) 'fresh install creates one include entry'
  $freshHash = Get-FileHashText $freshManaged
  $freshGlobalHash = Get-FileHashText $freshGlobal
  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Source = $sourcePath }
  Assert-True ((Get-FileHashText $freshManaged) -eq $freshHash) 'fresh second install leaves managed file unchanged'
  Assert-True ((Get-FileHashText $freshGlobal) -eq $freshGlobalHash) 'fresh second install leaves global config unchanged'

  # Invalid source must not destroy an existing installation.
  $invalidRoot = Join-Path $testBase 'invalid-source'
  Invoke-Installer @{ Test = $true; TestRoot = $invalidRoot; Source = $sourcePath }
  $invalidManaged = Join-Path (Join-Path $invalidRoot 'appdata') 'git-config-sync\gitconfig'
  $invalidGlobal = Join-Path $invalidRoot 'home\.gitconfig'
  $invalidSource = Join-Path $testBase 'bad-gitconfig'
  [IO.File]::WriteAllText($invalidSource, "[broken`nkey`n", $utf8NoBom)
  $beforeInvalidManaged = Get-FileHashText $invalidManaged
  $beforeInvalidGlobal = Get-FileHashText $invalidGlobal
  $failed = $false
  try {
    Invoke-Installer @{ Test = $true; TestRoot = $invalidRoot; Source = $invalidSource }
  } catch {
    $failed = $true
    Assert-True ($_.Exception.Message -match 'invalid gitconfig source') 'invalid source reports validation failure'
  }
  Assert-True $failed 'invalid source throws an error'
  Assert-True ((Get-FileHashText $invalidManaged) -eq $beforeInvalidManaged) 'invalid source preserves existing managed file'
  Assert-True ((Get-FileHashText $invalidGlobal) -eq $beforeInvalidGlobal) 'invalid source preserves global config'
  Assert-True (@(Get-ChildItem -LiteralPath (Split-Path $invalidManaged) -Force -Filter '*.tmp').Count -eq 0) 'invalid source leaves no temporary files'

  # -Test without -TestRoot must auto-create and clean up its temporary directory.
  $tempPath = [IO.Path]::GetTempPath()
  $beforeAuto = @(Get-ChildItem -LiteralPath $tempPath -Directory -Filter 'git-config-sync-test-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  Invoke-Installer @{ Test = $true; Source = $sourcePath }
  Invoke-Installer @{ Test = $true; Uninstall = $true }
  $afterAuto = @(Get-ChildItem -LiteralPath $tempPath -Directory -Filter 'git-config-sync-test-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  $leaked = @($afterAuto | Where-Object { $beforeAuto -notcontains $_ })
  Assert-True ($leaked.Count -eq 0) '-Test auto temporary directory is cleaned up'
} finally {
  Remove-Item -LiteralPath $testBase -Recurse -Force -ErrorAction SilentlyContinue
}
