$ErrorActionPreference = 'Stop'

$installerPath = Join-Path $PSScriptRoot 'install.ps1'
$sourcePath = Join-Path $PSScriptRoot 'statusline.sh'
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

function Get-DirectorySnapshot([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return '<missing>' }
  return (@(Get-ChildItem -LiteralPath $Dir -Force | Sort-Object Name | ForEach-Object {
    if ($_.PSIsContainer) { $_.Name + '=<dir>' }
    else { $_.Name + '=' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
  }) -join ';')
}

function Read-JsonFile([string]$Path) {
  return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
}

function Invoke-Installer([hashtable]$Arguments) {
  $block = [scriptblock]::Create($installerCode)
  & $block @Arguments 6>$null | Out-Null
}

$testBase = Join-Path ([IO.Path]::GetTempPath()) ('claude-code-statusline-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $testBase | Out-Null

try {
  Write-Host 'claude-code-statusline tests'

  # Main scenario: existing settings, backup, install/uninstall idempotency.
  $scenarioRoot = Join-Path $testBase 'main'
  New-Item -ItemType Directory -Force -Path $scenarioRoot | Out-Null
  $settingsPath = Join-Path $scenarioRoot 'settings.json'
  $backupPath = Join-Path $scenarioRoot 'settings.json.bak'
  $targetPath = Join-Path $scenarioRoot 'statusline.sh'
  $initialSettings = @'
{
  "model": "opus",
  "permissions": {
    "allow": ["Bash(git status)"]
  },
  "env": {
    "FOO": "bar"
  },
  "statusLine": {
    "type": "command",
    "command": "old command"
  }
}
'@
  [IO.File]::WriteAllText($settingsPath, $initialSettings, $utf8NoBom)
  $initialBytes = [IO.File]::ReadAllBytes($settingsPath)

  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Source = $sourcePath }
  Assert-True (Test-Path -LiteralPath $targetPath -PathType Leaf) 'install creates statusline.sh'
  Assert-BytesEqual ([IO.File]::ReadAllBytes($targetPath)) ([IO.File]::ReadAllBytes($sourcePath)) 'installed statusline.sh matches source bytes'
  Assert-True (Test-Path -LiteralPath $backupPath -PathType Leaf) 'install creates settings.json.bak'
  Assert-BytesEqual ([IO.File]::ReadAllBytes($backupPath)) $initialBytes 'install backup preserves original settings bytes'

  $settings = Read-JsonFile $settingsPath
  Assert-True ($settings.model -eq 'opus') 'install preserves unrelated settings keys'
  Assert-True ($settings.permissions.allow[0] -eq 'Bash(git status)') 'install preserves nested settings values'
  Assert-True ($settings.env.FOO -eq 'bar') 'install preserves env settings'
  Assert-True ($settings.statusLine.type -eq 'command') 'install writes statusLine type'
  $expectedTarget = ($scenarioRoot -replace '\\', '/') + '/statusline.sh'
  Assert-True ($settings.statusLine.command -like ('*' + $expectedTarget + '*')) 'statusLine command points into isolated directory'
  Assert-True (@(Get-ChildItem -LiteralPath $scenarioRoot -Force -Filter '*.tmp').Count -eq 0) 'install leaves no temporary files'

  $snapshotAfterInstall = Get-DirectorySnapshot $scenarioRoot
  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Source = $sourcePath }
  Assert-True ((Get-DirectorySnapshot $scenarioRoot) -eq $snapshotAfterInstall) 'second install is a no-op'
  Assert-True (@(Get-ChildItem -LiteralPath $scenarioRoot -Force -Filter '*.tmp').Count -eq 0) 'second install leaves no temporary files'

  $installedSettingsBytes = [IO.File]::ReadAllBytes($settingsPath)
  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Uninstall = $true }
  Assert-True (-not (Test-Path -LiteralPath $targetPath)) 'uninstall deletes statusline.sh'
  Assert-True (Test-Path -LiteralPath $settingsPath -PathType Leaf) 'uninstall keeps settings.json'
  $uninstalled = Read-JsonFile $settingsPath
  Assert-True ($null -eq $uninstalled.PSObject.Properties['statusLine']) 'uninstall removes statusLine'
  Assert-True ($uninstalled.model -eq 'opus') 'uninstall preserves unrelated settings keys'
  Assert-True ($uninstalled.permissions.allow[0] -eq 'Bash(git status)') 'uninstall preserves nested settings values'
  Assert-True ($uninstalled.env.FOO -eq 'bar') 'uninstall preserves env settings'
  Assert-BytesEqual ([IO.File]::ReadAllBytes($backupPath)) $installedSettingsBytes 'uninstall backup preserves pre-uninstall settings bytes'

  $snapshotAfterUninstall = Get-DirectorySnapshot $scenarioRoot
  Invoke-Installer @{ Test = $true; TestRoot = $scenarioRoot; Uninstall = $true }
  Assert-True ((Get-DirectorySnapshot $scenarioRoot) -eq $snapshotAfterUninstall) 'second uninstall is a no-op'

  # Fresh scenario: no pre-existing settings.
  $freshRoot = Join-Path $testBase 'fresh'
  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Source = $sourcePath }
  $freshSettings = Join-Path $freshRoot 'settings.json'
  $freshBackup = Join-Path $freshRoot 'settings.json.bak'
  $freshTarget = Join-Path $freshRoot 'statusline.sh'
  Assert-True (Test-Path -LiteralPath $freshSettings -PathType Leaf) 'fresh install creates settings.json'
  Assert-True (Test-Path -LiteralPath $freshTarget -PathType Leaf) 'fresh install creates statusline.sh'
  Assert-True (-not (Test-Path -LiteralPath $freshBackup)) 'fresh install does not create backup without existing settings'
  $fresh = Read-JsonFile $freshSettings
  Assert-True ($null -ne $fresh.PSObject.Properties['statusLine']) 'fresh install adds statusLine'
  $freshSnapshot = Get-DirectorySnapshot $freshRoot
  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Source = $sourcePath }
  Assert-True ((Get-DirectorySnapshot $freshRoot) -eq $freshSnapshot) 'fresh second install is a no-op'

  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Uninstall = $true }
  Assert-True (-not (Test-Path -LiteralPath $freshTarget)) 'fresh uninstall deletes statusline.sh'
  Assert-True (Test-Path -LiteralPath $freshBackup -PathType Leaf) 'fresh uninstall creates backup'
  $freshAfter = Read-JsonFile $freshSettings
  Assert-True ($null -eq $freshAfter.PSObject.Properties['statusLine']) 'fresh uninstall removes statusLine'
  $freshAfterUninstall = Get-DirectorySnapshot $freshRoot
  Invoke-Installer @{ Test = $true; TestRoot = $freshRoot; Uninstall = $true }
  Assert-True ((Get-DirectorySnapshot $freshRoot) -eq $freshAfterUninstall) 'fresh second uninstall is a no-op'

  # Invalid settings.json must abort install and uninstall without changing files.
  $invalidJsonRoot = Join-Path $testBase 'invalid-json'
  New-Item -ItemType Directory -Force -Path $invalidJsonRoot | Out-Null
  $invalidSettings = Join-Path $invalidJsonRoot 'settings.json'
  $invalidTarget = Join-Path $invalidJsonRoot 'statusline.sh'
  [IO.File]::WriteAllText($invalidSettings, '{broken', $utf8NoBom)
  [IO.File]::WriteAllText($invalidTarget, 'SENTINEL-OLD', $utf8NoBom)
  $invalidSnapshot = Get-DirectorySnapshot $invalidJsonRoot
  $failed = $false
  try {
    Invoke-Installer @{ Test = $true; TestRoot = $invalidJsonRoot; Source = $sourcePath }
  } catch {
    $failed = $true
    Assert-True ($_.Exception.Message -match 'is not valid JSON') 'invalid settings fails with JSON error'
  }
  Assert-True $failed 'invalid settings install throws'
  Assert-True ((Get-DirectorySnapshot $invalidJsonRoot) -eq $invalidSnapshot) 'invalid settings install leaves files untouched'
  $failed = $false
  try {
    Invoke-Installer @{ Test = $true; TestRoot = $invalidJsonRoot; Uninstall = $true }
  } catch {
    $failed = $true
    Assert-True ($_.Exception.Message -match 'is not valid JSON') 'invalid settings uninstall fails with JSON error'
  }
  Assert-True $failed 'invalid settings uninstall throws'
  Assert-True ((Get-DirectorySnapshot $invalidJsonRoot) -eq $invalidSnapshot) 'invalid settings uninstall leaves files untouched'

  # Invalid statusline.sh must not overwrite an existing installed script.
  $invalidSourceRoot = Join-Path $testBase 'invalid-source'
  Invoke-Installer @{ Test = $true; TestRoot = $invalidSourceRoot; Source = $sourcePath }
  $invalidSourceSnapshot = Get-DirectorySnapshot $invalidSourceRoot
  $badSource = Join-Path $testBase 'bad-statusline.sh'
  [IO.File]::WriteAllText($badSource, "if then fi`n", $utf8NoBom)
  $failed = $false
  try {
    Invoke-Installer @{ Test = $true; TestRoot = $invalidSourceRoot; Source = $badSource }
  } catch {
    $failed = $true
    Assert-True ($_.Exception.Message -match 'syntax check failed') 'invalid statusline source reports syntax failure'
  }
  Assert-True $failed 'invalid statusline source throws'
  Assert-True ((Get-DirectorySnapshot $invalidSourceRoot) -eq $invalidSourceSnapshot) 'invalid statusline source leaves installed files untouched'
  Assert-True (@(Get-ChildItem -LiteralPath $invalidSourceRoot -Force -Filter '*.tmp').Count -eq 0) 'invalid statusline source leaves no temporary files'

  # -Test without -TestRoot must auto-create and clean up its temporary directory.
  $tempPath = [IO.Path]::GetTempPath()
  $beforeAuto = @(Get-ChildItem -LiteralPath $tempPath -Directory -Filter 'claude-code-statusline-test-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  Invoke-Installer @{ Test = $true; Source = $sourcePath }
  Invoke-Installer @{ Test = $true; Uninstall = $true }
  $afterAuto = @(Get-ChildItem -LiteralPath $tempPath -Directory -Filter 'claude-code-statusline-test-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  $leaked = @($afterAuto | Where-Object { $beforeAuto -notcontains $_ })
  Assert-True ($leaked.Count -eq 0) '-Test auto temporary directory is cleaned up'
} finally {
  Remove-Item -LiteralPath $testBase -Recurse -Force -ErrorAction SilentlyContinue
}
