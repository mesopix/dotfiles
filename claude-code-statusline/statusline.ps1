param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Set to $true to enable the API fallback when stdin lacks rate_limits.
$API_FALLBACK_ENABLED = $false

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
try { [Console]::OutputEncoding = $utf8NoBom } catch { }

# -- Unicode symbols built from code points (source stays ASCII) --

$esc = [string][char]0x1B
$blue = $esc + '[38;2;0;153;255m'
$orange = $esc + '[38;2;255;176;85m'
$green = $esc + '[38;2;0;175;80m'
$cyan = $esc + '[38;2;86;182;194m'
$red = $esc + '[38;2;255;85;85m'
$yellow = $esc + '[38;2;230;200;0m'
$white = $esc + '[38;2;220;220;220m'
$magenta = $esc + '[38;2;180;140;255m'
$dim = $esc + '[2m'
$slate = $esc + '[38;2;130;160;170m'
$slateDim = $esc + '[38;2;92;114;122m'
$reset = $esc + '[0m'

$symPipe = [string][char]0x2502
$symFilled = [string][char]0x25CF
$symEmpty = [string][char]0x25CB
$symBolt = [string][char]0x26A1
$symHands = [string][char]0x270D + [string][char]0xFE0F
$symStopwatch = [string][char]0x23F1
$symReset = [string][char]0x27F3
$symLeaf = [char]::ConvertFromUtf32(0x1F33F)
$symFolder = [char]::ConvertFromUtf32(0x1F4C1)
$symBrain = [char]::ConvertFromUtf32(0x1F9E0)
$symPuzzle = [char]::ConvertFromUtf32(0x1F9E9)

$sep = ' ' + $dim + $symPipe + $reset + ' '
$brainThinking = $symBrain + ' Thinking'
$brainNoThinking = $symBrain + ' No Thinking'

# -- Helpers ---------------------------------------------

function Write-Raw([string]$Text) {
  [Console]::Out.Write($Text)
}

function Get-PropValue($Obj, [string]$Name) {
  if ($null -eq $Obj) { return $null }
  if ($Obj -is [System.Collections.IDictionary]) {
    $hasKey = $false
    try { $hasKey = $Obj.ContainsKey($Name) } catch { $hasKey = $false }
    if ($hasKey) { return $Obj[$Name] }
    return $null
  }
  if ($Obj -is [string] -or $Obj -is [ValueType]) { return $null }
  $prop = $Obj.PSObject.Properties[$Name]
  if ($null -eq $prop) { return $null }
  return $prop.Value
}

function Get-StringValue($Value, [string]$Default) {
  if ($null -eq $Value) { return $Default }
  if ($Value -is [bool]) {
    if (-not $Value) { return $Default }
    return 'true'
  }
  if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
    return [Convert]::ToString($Value, [System.Globalization.CultureInfo]::InvariantCulture)
  }
  return [string]$Value
}

function ConvertTo-IntSafe($Value, [int]$Default) {
  if ($null -eq $Value) { return $Default }
  try { return [int][double]$Value } catch { return $Default }
}

function ConvertTo-RoundedInt($Value) {
  if ($null -eq $Value -or $Value -is [bool]) { return $null }
  if ($Value -is [string] -and [string]::IsNullOrWhiteSpace($Value)) { return $null }
  try { return [int][math]::Round([double]$Value) } catch { return $null }
}

function Test-TrueValue($Value) {
  if ($null -eq $Value) { return $false }
  if ($Value -is [bool]) { return [bool]$Value }
  return ([string]$Value -ceq 'true')
}

function Get-PctColor([int]$Pct) {
  if ($Pct -ge 90) { return $red }
  if ($Pct -ge 70) { return $yellow }
  if ($Pct -ge 50) { return $orange }
  return $green
}

function Build-Bar([int]$Pct, [int]$Width) {
  if ($Pct -lt 0) { $Pct = 0 }
  if ($Pct -gt 100) { $Pct = 100 }
  $filled = [int][math]::Floor(($Pct * $Width) / 100)
  $empty = $Width - $filled
  $barColor = Get-PctColor $Pct
  $filledStr = ''
  for ($i = 0; $i -lt $filled; $i++) { $filledStr += $symFilled }
  $emptyStr = ''
  for ($i = 0; $i -lt $empty; $i++) { $emptyStr += $symEmpty }
  return $barColor + $filledStr + $dim + $emptyStr + $reset
}

function Get-UnixNow {
  $epoch = [DateTimeOffset]'1970-01-01T00:00:00Z'
  return [long][math]::Floor(([DateTimeOffset]::UtcNow - $epoch).TotalSeconds)
}

function ConvertTo-IsoEpoch($Iso) {
  if ($null -eq $Iso) { return $null }
  if ($Iso -is [DateTime] -or $Iso -is [DateTimeOffset]) {
    try {
      $dto = [DateTimeOffset]$Iso
      $epoch0 = [DateTimeOffset]'1970-01-01T00:00:00Z'
      return [long][math]::Floor(($dto - $epoch0).TotalSeconds)
    } catch { return $null }
  }
  $text = [string]$Iso
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $styles = [System.Globalization.DateTimeStyles]::AssumeLocal
  $inv = [System.Globalization.CultureInfo]::InvariantCulture
  $epoch = [DateTimeOffset]'1970-01-01T00:00:00Z'
  $candidates = @($text.Trim())
  if ($text -match '^(.*\.\d{7})\d+(.*)$') {
    $candidates += ($Matches[1] + $Matches[2])
  }
  foreach ($candidate in $candidates) {
    try {
      $dto = [DateTimeOffset]::Parse($candidate, $inv, $styles)
      return [long][math]::Floor(($dto.ToUniversalTime() - $epoch).TotalSeconds)
    } catch { }
  }
  return $null
}

function ConvertTo-EpochNumber($Value) {
  if ($null -eq $Value -or $Value -is [bool]) { return $null }
  if ($Value -is [DateTime] -or $Value -is [DateTimeOffset]) { return ConvertTo-IsoEpoch $Value }
  if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
    try { return [long][math]::Floor([double]$Value) } catch { return $null }
  }
  $text = [string]$Value
  if ([string]::IsNullOrEmpty($text) -or $text -eq 'null') { return $null }
  $number = 0.0
  if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
    return [long][math]::Floor($number)
  }
  return ConvertTo-IsoEpoch $text
}

function Format-EpochTime($Epoch, [string]$Style) {
  if ($null -eq $Epoch -or [string]::IsNullOrEmpty([string]$Epoch)) { return '' }
  $seconds = 0L
  if (-not [long]::TryParse([string]$Epoch, [ref]$seconds)) { return '' }
  if ($seconds -eq 0) { return '' }
  try {
    $dto = ([DateTimeOffset]'1970-01-01T00:00:00Z').AddSeconds($seconds).ToLocalTime()
  } catch {
    return ''
  }
  $inv = [System.Globalization.CultureInfo]::InvariantCulture
  if ($Style -eq 'time') {
    return $dto.ToString('h:mmtt', $inv).Replace(' ', '').ToLowerInvariant()
  }
  if ($Style -eq 'datetime') {
    $text = $dto.ToString('MMM d, h:mmtt', $inv)
    $text = $text.Replace('.', '')
    while ($text.Contains('  ')) { $text = $text.Replace('  ', ' ') }
    return $text.Trim().ToLowerInvariant()
  }
  $text = $dto.ToString('MMM d', $inv).Replace('.', '')
  while ($text.Contains('  ')) { $text = $text.Replace('  ', ' ') }
  return $text.Trim().ToLowerInvariant()
}

function ConvertFrom-JsonSafe([string]$Text) {
  if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
  try { return ($Text | ConvertFrom-Json) } catch { return $null }
}

function Test-JsonObject($Value) {
  if ($null -eq $Value) { return $false }
  if ($Value -is [System.Collections.IDictionary]) { return $true }
  return ($Value -is [System.Management.Automation.PSCustomObject])
}

function Invoke-GitCommand([string[]]$GitArgs) {
  $oldErrorAction = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & git @GitArgs 2>$null
    $status = $LASTEXITCODE
  } catch {
    $status = -1
    $out = $null
  } finally {
    $ErrorActionPreference = $oldErrorAction
  }
  $text = (($out | ForEach-Object { [string]$_ }) -join "`n")
  return [pscustomobject]@{ Status = $status; Output = $text }
}

function Get-AncestorCommandLine {
  $rows = @()
  try {
    $searcher = New-Object System.Management.ManagementObjectSearcher('SELECT ProcessId, ParentProcessId, CommandLine FROM Win32_Process WHERE CommandLine IS NOT NULL')
    try {
      $rows = @($searcher.Get())
    } finally {
      $searcher.Dispose()
    }
  } catch {
    return ''
  }
  $byId = @{}
  foreach ($row in $rows) {
    try { $byId[[int]$row.ProcessId] = $row } catch { }
  }
  $current = $byId[[int]$PID]
  if ($null -eq $current) { return '' }
  $parentId = 0
  try { $parentId = [int]$current.ParentProcessId } catch { return '' }
  $lines = @()
  for ($depth = 0; $depth -lt 4 -and $parentId -gt 0; $depth++) {
    $parent = $byId[$parentId]
    if ($null -eq $parent) { break }
    if ($null -ne $parent.CommandLine) {
      $text = [string]$parent.CommandLine
      if (-not [string]::IsNullOrEmpty($text)) { $lines += $text }
    }
    try { $parentId = [int]$parent.ParentProcessId } catch { break }
  }
  return ($lines -join ' ')
}

function Invoke-Statusline {
  $inputText = ''
  try {
    $stdin = [Console]::OpenStandardInput()
    $reader = New-Object System.IO.StreamReader($stdin, $utf8NoBom, $true)
    $inputText = $reader.ReadToEnd()
    $reader.Dispose()
  } catch {
    $inputText = ''
  }

  if ([string]::IsNullOrEmpty($inputText)) {
    Write-Raw 'Claude'
    return
  }

  $data = ConvertFrom-JsonSafe $inputText
  if (-not (Test-JsonObject $data)) {
    Write-Raw 'Claude'
    return
  }

  $model = Get-StringValue (Get-PropValue (Get-PropValue $data 'model') 'display_name') 'Claude'
  $context = Get-PropValue $data 'context_window'
  $sizeRaw = Get-PropValue $context 'context_window_size'
  $size = 200000
  if ($null -ne $sizeRaw) { $size = ConvertTo-IntSafe $sizeRaw 200000 }
  if ($size -eq 0) { $size = 200000 }
  $usage = Get-PropValue $context 'current_usage'
  $inputTokens = ConvertTo-IntSafe (Get-PropValue $usage 'input_tokens') 0
  $cacheCreate = ConvertTo-IntSafe (Get-PropValue $usage 'cache_creation_input_tokens') 0
  $cacheRead = ConvertTo-IntSafe (Get-PropValue $usage 'cache_read_input_tokens') 0
  $current = $inputTokens + $cacheCreate + $cacheRead
  $pctUsed = 0
  if ($size -gt 0) { $pctUsed = [int][math]::Floor(($current * 100) / $size) }

  $effort = Get-StringValue (Get-PropValue (Get-PropValue $data 'effort') 'level') 'default'
  if ([string]::IsNullOrEmpty($effort) -or $effort -eq 'null') { $effort = 'default' }

  $transcript = Get-StringValue (Get-PropValue $data 'transcript_path') ''
  if ([string]::IsNullOrEmpty($transcript) -or $transcript -eq 'null') {
    $sid = Get-StringValue (Get-PropValue $data 'session_id') ''
    if (-not [string]::IsNullOrEmpty($sid)) {
      $homeDir = $HOME
      if (-not $homeDir) { $homeDir = $env:USERPROFILE }
      $projectsDir = Join-Path (Join-Path $homeDir '.claude') 'projects'
      if (Test-Path -LiteralPath $projectsDir -PathType Container) {
        try {
          $found = Get-ChildItem -LiteralPath $projectsDir -Recurse -Filter ($sid + '.jsonl') -File -ErrorAction SilentlyContinue | Select-Object -First 1
          if ($null -ne $found) { $transcript = $found.FullName }
        } catch { }
      }
    }
  }
  $transcriptExists = $false
  if (-not [string]::IsNullOrEmpty($transcript) -and $transcript -ne 'null') {
    try { $transcriptExists = Test-Path -LiteralPath $transcript -PathType Leaf } catch { $transcriptExists = $false }
  }

  $thinkingStatus = 'No Thinking'
  $invokedSkills = ''
  if ($transcriptExists) {
    try {
      $tailLimit = 2000
      $tailLines = New-Object 'System.Collections.Generic.Queue[string]'
      $userIndexes = New-Object System.Collections.ArrayList
      $skillNames = New-Object System.Collections.ArrayList
      $seenSkills = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
      $skillPrefix = 'Base directory for this skill:'
      $userMarker = '"type":"user"'
      $assistantMarker = '"type":"assistant"'
      $thinkingMarker = '"type":"thinking"'
      $lineIndex = 0
      foreach ($line in [System.IO.File]::ReadLines($transcript, $utf8NoBom)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $lineIndex++
        if ($line.Contains($userMarker)) { [void]$userIndexes.Add($lineIndex) }
        if ($line.Contains($skillPrefix) -or $line.Contains('"name":"Skill","input"')) {
          $entry = ConvertFrom-JsonSafe $line
          if ($null -ne $entry) {
            $message = Get-PropValue $entry 'message'
            $content = Get-PropValue $message 'content'
            if ($null -ne $content) {
              foreach ($item in @($content)) {
                $itemType = Get-PropValue $item 'type'
                $skillName = ''
                if ($itemType -ceq 'tool_use' -and (Get-PropValue $item 'name') -ceq 'Skill') {
                  $inputObj = Get-PropValue $item 'input'
                  $rawSkill = Get-PropValue $inputObj 'skill'
                  if ($null -ne $rawSkill -and -not ($rawSkill -is [bool] -and -not $rawSkill)) { $skillName = [string]$rawSkill }
                } elseif ($itemType -ceq 'text') {
                  $text = Get-StringValue (Get-PropValue $item 'text') ''
                  if ($text.StartsWith($skillPrefix, [System.StringComparison]::Ordinal)) {
                    $rest = $text.Substring($skillPrefix.Length)
                    if ($rest.StartsWith(' ')) { $rest = $rest.Substring(1) }
                    $nl = $rest.IndexOf("`n")
                    if ($nl -ge 0) { $rest = $rest.Substring(0, $nl) }
                    if ($rest.EndsWith("`r")) { $rest = $rest.Substring(0, $rest.Length - 1) }
                    $rest = $rest.Replace('\', '/')
                    $parts = $rest.Split('/')
                    if ($parts.Length -gt 0) { $skillName = $parts[$parts.Length - 1] }
                  }
                }
                if (-not [string]::IsNullOrEmpty($skillName)) {
                  if ($seenSkills.Add($skillName)) { [void]$skillNames.Add($skillName) }
                }
              }
            }
          }
        }
        $tailLines.Enqueue($line)
        if ($tailLines.Count -gt $tailLimit) { [void]$tailLines.Dequeue() }
      }
      if ($skillNames.Count -gt 0) {
        $invokedSkills = (($skillNames | ForEach-Object { [string]$_ }) -join ',')
      }

      if ($lineIndex -gt 0) {
        $tailStartIndex = $lineIndex - $tailLines.Count + 1
        $startIndex = $tailStartIndex
        $tailUserIndexes = New-Object System.Collections.ArrayList
        foreach ($uidx in $userIndexes) {
          if ([int]$uidx -ge $tailStartIndex) { [void]$tailUserIndexes.Add([int]$uidx) }
        }
        if ($tailUserIndexes.Count -gt 5) { $startIndex = [int]$tailUserIndexes[$tailUserIndexes.Count - 5] + 1 }
        $currentIndex = $tailStartIndex - 1
        foreach ($line in $tailLines) {
          $currentIndex++
          if ($currentIndex -lt $startIndex) { continue }
          if ($line.Contains($assistantMarker) -and $line.Contains($thinkingMarker)) {
            $thinkingStatus = 'Thinking'
            break
          }
        }
      }
    } catch { }
  }

  $hasStdinRates = $false
  $fivePct = $null
  $fiveResetEpoch = $null
  $sevenPct = $null
  $sevenResetEpoch = $null
  $rateLimits = Get-PropValue $data 'rate_limits'
  $fiveRate = Get-PropValue $rateLimits 'five_hour'
  $stdinFiveRaw = Get-PropValue $fiveRate 'used_percentage'
  if ($null -ne $stdinFiveRaw -and -not ($stdinFiveRaw -is [bool])) {
    $stdinFiveRounded = ConvertTo-RoundedInt $stdinFiveRaw
    if ($null -ne $stdinFiveRounded) {
      $hasStdinRates = $true
      $fivePct = $stdinFiveRounded
      $fiveResetEpoch = ConvertTo-EpochNumber (Get-PropValue $fiveRate 'resets_at')
      $sevenRate = Get-PropValue $rateLimits 'seven_day'
      $sevenRaw = Get-PropValue $sevenRate 'used_percentage'
      if ($null -ne $sevenRaw -and -not ($sevenRaw -is [bool])) {
        $sevenRounded = ConvertTo-RoundedInt $sevenRaw
        if ($null -ne $sevenRounded) {
          $sevenPct = $sevenRounded
          $sevenResetEpoch = ConvertTo-EpochNumber (Get-PropValue $sevenRate 'resets_at')
        }
      }
    }
  }

  $cacheDir = Join-Path ([IO.Path]::GetTempPath()) 'claude'
  $cacheFile = Join-Path $cacheDir 'statusline-usage-cache.json'
  $cacheMaxAge = 60

  $usageData = ''
  $usageObj = $null
  $extraEnabled = $false

  if (-not $hasStdinRates -and $API_FALLBACK_ENABLED -eq $true) {
    $needsRefresh = $true
    if (Test-Path -LiteralPath $cacheFile -PathType Leaf) {
      try {
        $cacheItem = Get-Item -LiteralPath $cacheFile -ErrorAction Stop
        $cacheAge = ([DateTime]::UtcNow - $cacheItem.LastWriteTimeUtc).TotalSeconds
        if ($cacheAge -lt $cacheMaxAge) {
          $needsRefresh = $false
          $usageData = [IO.File]::ReadAllText($cacheFile)
        }
      } catch { }
    }

    if ($needsRefresh) {
      $token = $env:CLAUDE_CODE_OAUTH_TOKEN
      if ($null -eq $token) { $token = '' }
      if ([string]::IsNullOrEmpty($token) -or $token -eq 'null') {
        $homeDir = $HOME
        if (-not $homeDir) { $homeDir = $env:USERPROFILE }
        $credsFile = Join-Path (Join-Path $homeDir '.claude') '.credentials.json'
        if (Test-Path -LiteralPath $credsFile -PathType Leaf) {
          try {
            $credsText = [IO.File]::ReadAllText($credsFile)
            $credsObj = ConvertFrom-JsonSafe $credsText
            $oauth = Get-PropValue $credsObj 'claudeAiOauth'
            $tokenVal = Get-PropValue $oauth 'accessToken'
            if ($null -ne $tokenVal) { $token = [string]$tokenVal }
          } catch { }
        }
      }

      if (-not [string]::IsNullOrEmpty($token) -and $token -ne 'null') {
        $responseContent = $null
        try {
          try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
          } catch { }
          $headers = @{
            'Accept' = 'application/json'
            'Content-Type' = 'application/json'
            'Authorization' = 'Bearer ' + $token
            'anthropic-beta' = 'oauth-2025-04-20'
          }
          $response = Invoke-WebRequest -Uri 'https://api.anthropic.com/api/oauth/usage' -UseBasicParsing -Method Get -TimeoutSec 5 -Headers $headers -UserAgent 'claude-code/2.1.34'
          $responseContent = [string]$response.Content
        } catch {
          $responseContent = $null
        }
        if (-not [string]::IsNullOrEmpty($responseContent)) {
          $responseObj = ConvertFrom-JsonSafe $responseContent
          $fiveCheck = Get-PropValue $responseObj 'five_hour'
          if ($null -ne $fiveCheck -and -not ($fiveCheck -is [bool])) {
            $usageData = $responseContent
            try {
              if (-not (Test-Path -LiteralPath $cacheDir -PathType Container)) {
                New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
              }
              [IO.File]::WriteAllText($cacheFile, $responseContent, $utf8NoBom)
            } catch { }
          }
        }
      }
      if ([string]::IsNullOrEmpty($usageData) -and (Test-Path -LiteralPath $cacheFile -PathType Leaf)) {
        try { $usageData = [IO.File]::ReadAllText($cacheFile) } catch { $usageData = '' }
      }
    }

    if (-not [string]::IsNullOrEmpty($usageData)) {
      $usageObj = ConvertFrom-JsonSafe $usageData
      if ($null -ne $usageObj) {
        $fiveObj = Get-PropValue $usageObj 'five_hour'
        $fivePct = ConvertTo-RoundedInt (Get-PropValue $fiveObj 'utilization')
        if ($null -eq $fivePct) { $fivePct = 0 }
        $fiveResetRaw = Get-PropValue $fiveObj 'resets_at'
        if ($null -ne $fiveResetRaw) { $fiveResetEpoch = ConvertTo-IsoEpoch $fiveResetRaw }
        $sevenObj = Get-PropValue $usageObj 'seven_day'
        $sevenPct = ConvertTo-RoundedInt (Get-PropValue $sevenObj 'utilization')
        if ($null -eq $sevenPct) { $sevenPct = 0 }
        $sevenResetRaw = Get-PropValue $sevenObj 'resets_at'
        if ($null -ne $sevenResetRaw) { $sevenResetEpoch = ConvertTo-IsoEpoch $sevenResetRaw }
        $extraObj = Get-PropValue $usageObj 'extra_usage'
        $extraEnabled = Test-TrueValue (Get-PropValue $extraObj 'is_enabled')
      }
    }
  } else {
    if (Test-Path -LiteralPath $cacheFile -PathType Leaf) {
      try { $usageData = [IO.File]::ReadAllText($cacheFile) } catch { $usageData = '' }
      if (-not [string]::IsNullOrEmpty($usageData)) {
        $usageObj = ConvertFrom-JsonSafe $usageData
        if ($null -ne $usageObj) {
          $extraObj = Get-PropValue $usageObj 'extra_usage'
          $extraEnabled = Test-TrueValue (Get-PropValue $extraObj 'is_enabled')
        }
      }
    }
  }

  $pctColor = Get-PctColor $pctUsed
  $cwd = Get-StringValue (Get-PropValue $data 'cwd') ''
  if ([string]::IsNullOrEmpty($cwd) -or $cwd -eq 'null') {
    try { $cwd = (Get-Location).Path } catch { $cwd = '' }
  }

  $gitBranch = ''
  $gitDirty = ''
  if (-not [string]::IsNullOrEmpty($cwd)) {
    $statusResult = Invoke-GitCommand @('-C', $cwd, '--no-optional-locks', 'status', '--porcelain=v2', '--branch')
    if ($statusResult.Status -eq 0 -and -not [string]::IsNullOrEmpty($statusResult.Output)) {
      $branchPrefix = '# branch.head '
      foreach ($line in ($statusResult.Output -split "`n")) {
        if ($line.StartsWith($branchPrefix, [System.StringComparison]::Ordinal)) {
          $head = $line.Substring($branchPrefix.Length).Trim()
          if ($head -cne '(detached)') { $gitBranch = $head }
        } elseif ($line.Length -gt 0 -and -not $line.StartsWith('#')) {
          $gitDirty = '*'
        }
      }
    }
  }

  $sessionDuration = ''
  $sessionObj = Get-PropValue $data 'session'
  $sessionStart = Get-PropValue $sessionObj 'start_time'
  if ($null -ne $sessionStart -and [string]$sessionStart -ne '' -and [string]$sessionStart -ne 'null') {
    $startEpoch = ConvertTo-IsoEpoch $sessionStart
    if ($null -ne $startEpoch) {
      $nowEpoch = Get-UnixNow
      $elapsed = [long]$nowEpoch - [long]$startEpoch
      if ($elapsed -ge 3600) {
        $hours = [long][math]::Floor($elapsed / 3600)
        $minutes = [long][math]::Floor(($elapsed % 3600) / 60)
        $sessionDuration = ([string]$hours) + 'h' + ([string]$minutes) + 'm'
      } elseif ($elapsed -ge 60) {
        $sessionDuration = ([string]([long][math]::Floor($elapsed / 60))) + 'm'
      } else {
        $sessionDuration = ([string]$elapsed) + 's'
      }
    }
  }

  $skipPerms = ''
  $sessionIdForCache = Get-StringValue (Get-PropValue $data 'session_id') ''
  $skipCacheDir = Join-Path ([IO.Path]::GetTempPath()) 'claude'
  $skipCacheFile = Join-Path $skipCacheDir 'statusline-skip-permissions.json'
  $skipCacheTtl = 300
  $nowEpochForCache = Get-UnixNow
  $skipFlag = $null
  if (-not [string]::IsNullOrEmpty($sessionIdForCache)) {
    if (Test-Path -LiteralPath $skipCacheFile -PathType Leaf) {
      try {
        $skipCacheObj = ConvertFrom-JsonSafe ([IO.File]::ReadAllText($skipCacheFile))
        if ($null -ne $skipCacheObj -and [string](Get-PropValue $skipCacheObj 'session') -ceq $sessionIdForCache) {
          $cachedAt = ConvertTo-EpochNumber (Get-PropValue $skipCacheObj 'time')
          $cachedSkip = Get-PropValue $skipCacheObj 'skip'
          if ($null -ne $cachedAt -and ($nowEpochForCache - $cachedAt) -lt $skipCacheTtl -and $null -ne $cachedSkip) {
            $skipFlag = [bool]$cachedSkip
          }
        }
      } catch { $skipFlag = $null }
    }
  }
  if ($null -eq $skipFlag) {
    $parentCmd = Get-AncestorCommandLine
    $skipFlag = $parentCmd.Contains('--dangerously-skip-permissions')
    if (-not [string]::IsNullOrEmpty($sessionIdForCache)) {
      try {
        if (-not (Test-Path -LiteralPath $skipCacheDir -PathType Container)) {
          New-Item -ItemType Directory -Force -Path $skipCacheDir | Out-Null
        }
        $skipCacheJson = ConvertTo-Json -InputObject ([pscustomobject]@{ session = $sessionIdForCache; skip = [bool]$skipFlag; time = $nowEpochForCache }) -Compress
        [IO.File]::WriteAllText($skipCacheFile, $skipCacheJson, $utf8NoBom)
      } catch { }
    }
  }
  if ($skipFlag) { $skipPerms = $symBolt + '  ' }

  $ccChannel = $env:CC_CHANNEL
  if ($null -eq $ccChannel) { $ccChannel = '' }

  $line1 = $blue + $model + $reset
  if (-not [string]::IsNullOrEmpty($ccChannel) -and $ccChannel -ne 'null') {
    $line1 += ' ' + $dim + '(' + $ccChannel + ')' + $reset
  }
  $line1 += $sep
  $line1 += $symHands + ' ' + $pctColor + ([string]$pctUsed) + '%' + $reset + $dim + ' ' + ([string]([int][math]::Floor($size / 1000))) + 'k' + $reset
  if (-not [string]::IsNullOrEmpty($sessionDuration)) {
    $line1 += $sep + $dim + $symStopwatch + ' ' + $reset + $white + $sessionDuration + $reset
  }
  $line1 += $sep
  switch ($effort) {
    'low' { $line1 += $cyan + $effort + $reset }
    'medium' { $line1 += $green + $effort + $reset }
    'high' { $line1 += $yellow + $effort + $reset }
    'xhigh' { $line1 += $orange + $effort + $reset }
    'max' { $line1 += $red + $effort + $reset }
    default { $line1 += $dim + $effort + $reset }
  }
  $line1 += $sep
  if ($thinkingStatus -eq 'Thinking') {
    $line1 += $magenta + $brainThinking + $reset
  } else {
    $line1 += $dim + $brainNoThinking + $reset
  }

  $cwdLines = $skipPerms + $slate + $symFolder + ' ' + $cwd + $reset
  if (-not [string]::IsNullOrEmpty($gitBranch)) {
    $cwdLines += "`n" + $slateDim + $symLeaf + ' ' + $gitBranch + $gitDirty + $reset
  }
  if (-not [string]::IsNullOrEmpty($invokedSkills)) {
    $skillArr = @($invokedSkills.Split(','))
    $skillCount = $skillArr.Length
    $skillWord = 'skills'
    if ($skillCount -eq 1) { $skillWord = 'skill' }
    $shownParts = @()
    $extra = 0
    for ($i = 0; $i -lt $skillCount; $i++) {
      if ($i -lt 5) { $shownParts += $skillArr[$i] } else { $extra++ }
    }
    $shown = $shownParts -join ', '
    $skillsLine = $magenta + $symPuzzle + ' ' + ([string]$skillCount) + ' ' + $skillWord + $reset + $dim + ':' + $reset + ' ' + $white + $shown + $reset
    if ($extra -gt 0) { $skillsLine += ' ' + $dim + '+' + ([string]$extra) + $reset }
    $cwdLines += "`n" + $skillsLine
  }

  $rateLines = @()
  $barWidth = 10
  if ($null -ne $fivePct) {
    $fiveReset = Format-EpochTime $fiveResetEpoch 'time'
    $fiveBar = Build-Bar $fivePct $barWidth
    $fiveColor = Get-PctColor $fivePct
    $fiveFmt = '{0,3}' -f [int]$fivePct
    $line = $white + 'current' + $reset + ' ' + $fiveBar + ' ' + $fiveColor + $fiveFmt + '%' + $reset
    if (-not [string]::IsNullOrEmpty($fiveReset)) {
      $line += ' ' + $dim + $symReset + $reset + ' ' + $white + $fiveReset + $reset
    }
    $rateLines += $line
  }
  if ($null -ne $sevenPct) {
    $sevenReset = Format-EpochTime $sevenResetEpoch 'datetime'
    $sevenBar = Build-Bar $sevenPct $barWidth
    $sevenColor = Get-PctColor $sevenPct
    $sevenFmt = '{0,3}' -f [int]$sevenPct
    $line = $white + 'weekly' + $reset + '  ' + $sevenBar + ' ' + $sevenColor + $sevenFmt + '%' + $reset
    if (-not [string]::IsNullOrEmpty($sevenReset)) {
      $line += ' ' + $dim + $symReset + $reset + ' ' + $white + $sevenReset + $reset
    }
    $rateLines += $line
  }
  if ($extraEnabled -and $null -ne $usageObj) {
    $extraObj = Get-PropValue $usageObj 'extra_usage'
    $extraPct = ConvertTo-RoundedInt (Get-PropValue $extraObj 'utilization')
    if ($null -eq $extraPct) { $extraPct = 0 }
    $usedCredits = 0.0
    $limitCredits = 0.0
    try { $usedCredits = [double](Get-PropValue $extraObj 'used_credits') } catch { $usedCredits = 0.0 }
    try { $limitCredits = [double](Get-PropValue $extraObj 'monthly_limit') } catch { $limitCredits = 0.0 }
    if ($null -eq $usedCredits) { $usedCredits = 0.0 }
    if ($null -eq $limitCredits) { $limitCredits = 0.0 }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $extraUsed = ($usedCredits / 100).ToString('F2', $inv)
    $extraLimit = ($limitCredits / 100).ToString('F2', $inv)
    $extraBar = Build-Bar $extraPct $barWidth
    $extraColor = Get-PctColor $extraPct
    $now = Get-Date
    $firstNext = (New-Object System.DateTime($now.Year, $now.Month, 1)).AddMonths(1)
    $extraReset = $firstNext.ToString('MMM d', $inv).ToLowerInvariant()
    $line = $white + 'extra' + $reset + '   ' + $extraBar + ' ' + $extraColor + '$' + $extraUsed + $dim + '/' + $reset + $white + '$' + $extraLimit + $reset + ' ' + $dim + $symReset + $reset + ' ' + $white + $extraReset + $reset
    $rateLines += $line
  }

  $output = $line1
  if (-not [string]::IsNullOrEmpty($cwdLines)) { $output += "`n" + $cwdLines }
  if ($rateLines.Count -gt 0) { $output += "`n`n" + ($rateLines -join "`n") }
  Write-Raw $output
}

try {
  Invoke-Statusline
} catch {
  try { Write-Raw 'Claude' } catch { }
}
try { [Console]::Out.Flush() } catch { }
