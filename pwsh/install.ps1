param(
  [switch]$Uninstall,
  [string]$Source,
  [string]$ProfileDirectory
)

# Keep helpers and preferences local even when invoked with Invoke-Expression.
& {
  $ErrorActionPreference = 'Stop'
  $url = 'https://raw.githubusercontent.com/mesopix/dotfiles/main/pwsh/profile.ps1'
  $utf8 = [Text.UTF8Encoding]::new($false, $true)
  $begin = '# >>> mesopix/dotfiles/pwsh'
  $end = '# <<< mesopix/dotfiles/pwsh'

  # Windows PowerShell 5.1 has a different $PROFILE. Use the Windows
  # Documents known folder, which also handles redirected Documents.
  if ($ProfileDirectory) {
    $dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ProfileDirectory)
  } else {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (-not $documents) { throw 'Cannot locate the Documents folder.' }
    $dir = Join-Path $documents 'PowerShell'
  }
  $path = Join-Path $dir 'Microsoft.PowerShell_profile.ps1'
  $backup = Join-Path $dir '.mesopix-pwsh.profile.bak'

  function Read-ProfileFile([string]$File) {
    if ([IO.File]::GetAttributes($File) -band [IO.FileAttributes]::ReparsePoint) {
      throw "Refusing to replace a linked file: $File"
    }
    $bytes = [IO.File]::ReadAllBytes($File)
    $reader = [IO.StreamReader]::new([IO.MemoryStream]::new($bytes), $utf8, $true)
    try {
      $text = $reader.ReadToEnd()
      $encoding = $reader.CurrentEncoding
    } finally {
      $reader.Dispose()
    }
    # Reject lossy decoding, including invalid input following a BOM.
    $roundTrip = [byte[]]($encoding.GetPreamble() + $encoding.GetBytes($text))
    if (-not [Linq.Enumerable]::SequenceEqual($bytes, $roundTrip) -or $text.Contains([char]0)) {
      throw "Unsupported or invalid profile encoding: $File"
    }
    return [pscustomobject]@{ Bytes = $bytes; Text = $text; Encoding = $encoding }
  }

  function Write-AtomicFile([string]$File, [byte[]]$Bytes, [switch]$Replace) {
    $temp = Join-Path $dir ([IO.Path]::GetRandomFileName())
    $stream = [IO.File]::Open($temp, 'CreateNew', 'Write', 'None')
    try {
      try {
        $stream.Write($Bytes, 0, $Bytes.Length)
      } finally {
        $stream.Dispose()
      }
      if ($Replace) {
        [IO.File]::Replace($temp, $File, [NullString]::Value)
      } else {
        [IO.File]::Move($temp, $File)
      }
    } finally {
      if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
  }

  # Only standalone PowerShell comments can delimit the managed block.
  function Get-ProfileMarkers([string]$Text) {
    $tokens = $errors = $null
    [void][Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    $comments = $tokens.Where({ $_.Kind -eq 'Comment' })

    # A valid pwsh profile may use syntax unknown to Windows PowerShell.
    # Pass the text as data on stdin, avoiding 5.1's lossy console encoding.
    if ($errors.Count -and $PSVersionTable.PSVersion.Major -lt 7) {
      $pwsh = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($pwsh) {
        $encoded = [Convert]::ToBase64String($utf8.GetBytes($Text))
        $parsed = $encoded | & $pwsh.Source -NoProfile -NonInteractive -NoLogo -Command {
          $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(@($input)[0]))
          $tokens = $errors = $null
          [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
          [pscustomobject]@{ Valid = ($errors.Count -eq 0); Comments = $tokens.Where({ $_.Kind -eq 'Comment' }) }
        }
        if ($parsed.Valid) {
          $errors = @()
          $comments = $parsed.Comments
        }
      }
    }
    if ($errors.Count) { throw "Invalid PowerShell profile: $($errors[0].Message)" }
    foreach ($token in $comments) {
      if ($token.Text -eq '# SIG # Begin signature block') { throw 'Cannot update a signed profile.' }
      if ($token.Text.StartsWith($begin) -or $token.Text.StartsWith($end)) {
        if ($token.Extent.StartColumnNumber -ne 1) { throw 'Misplaced pwsh profile marker.' }
        $token
      }
    }
  }

  # Bind the block to its original backup. Never overwrite or remove an
  # edited block or an unrelated file at the backup path.
  function Get-BlockHash([string]$Body) {
    $original = if ($mode -eq 'existing') { [Convert]::ToBase64String($prior.Bytes) } else { '' }
    $data = $utf8.GetBytes("$mode`n$original`n" + $Body.Replace("`r`n", "`n"))
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
      return [Convert]::ToBase64String($sha.ComputeHash($data))
    } finally {
      $sha.Dispose()
    }
  }

  $exists = [IO.File]::Exists($path)
  $current = if ($exists) { Read-ProfileFile $path } else {
    [pscustomobject]@{ Text = ''; Encoding = $utf8 }
  }
  $text = $current.Text
  $eol = if ($text.Contains("`n") -and -not $text.Contains("`r`n")) { "`n" } else { "`r`n" }
  $markers = @(Get-ProfileMarkers $text)
  $installed = $markers.Count -gt 0
  if ($installed) {
    if ($markers.Count -ne 2 -or $markers[1].Text -cne $end -or
        $markers[0].Text -cnotmatch '^# >>> mesopix/dotfiles/pwsh (existing|new-file|new-dir) (\S+)$') {
      throw 'Invalid or duplicate pwsh profile markers.'
    }
    $mode = $Matches[1]
    $hash = $Matches[2]
    if ($mode -eq 'existing') { $prior = Read-ProfileFile $backup }

    $first = $markers[0].Extent
    $last = $markers[1].Extent
    $before = $text.Substring(0, $first.StartOffset)
    $body = $text.Substring($first.EndOffset, $last.StartOffset - $first.EndOffset)
    $after = $text.Substring($last.EndOffset) -replace '^\r?\n', ''
    if ((Get-BlockHash $body) -cne $hash) {
      throw 'The managed pwsh block or its original backup has been edited. No changes made.'
    }
  } elseif ($Uninstall) {
    Write-Host 'No pwsh configuration to uninstall.'
    return
  } else {
    $before = $text
    $after = ''
    if ($exists) {
      $mode = 'existing'
      $prior = $current
      if (Test-Path -LiteralPath $backup) { throw "Backup already exists: $backup" }
      if ($before -and -not $before.EndsWith("`n")) { $before += $eol }
    } elseif ([IO.Directory]::Exists($dir)) {
      $mode = 'new-file'
    } else {
      $mode = 'new-dir'
    }
  }

  if ($Uninstall) {
    # Keep the separator if the user appended more commands after our block.
    if ($mode -eq 'existing' -and -not $after -and $prior.Text -and
        -not $prior.Text.EndsWith("`n") -and $before.Equals($prior.Text + $eol)) {
      $before = $prior.Text
    }
    $next = $before + $after
  } else {
    $sourceText = if ($Source) {
      [IO.File]::ReadAllText((Resolve-Path -LiteralPath $Source).ProviderPath, $utf8)
    } else {
      Invoke-RestMethod -Uri $url -ErrorAction Stop
    }
    if ($sourceText -isnot [string] -or $sourceText -notmatch 'Set-PSReadLineOption -PredictionSource' -or
        @(Get-ProfileMarkers $sourceText).Count) {
      throw 'Invalid pwsh profile source.'
    }
    $body = $eol + ($sourceText.TrimEnd() -replace '\r?\n', $eol) + $eol
    $next = $before + "$begin $mode $(Get-BlockHash $body)" + $body + $end + $eol + $after
  }

  $expected = if ($Uninstall) { 0 } else { 2 }
  if (@(Get-ProfileMarkers $next).Count -ne $expected) { throw 'Cannot safely update this profile.' }
  if ($next.Equals($text)) {
    Write-Host 'The pwsh profile is already up to date.'
    return
  }
  $bytes = [byte[]]($current.Encoding.GetPreamble() + $current.Encoding.GetBytes($next))
  $createDir = -not $installed -and $mode -eq 'new-dir'
  $createdBackup = $false
  try {
    if ($createDir) { [void][IO.Directory]::CreateDirectory($dir) }
    if ($exists -and -not [Linq.Enumerable]::SequenceEqual($current.Bytes, [IO.File]::ReadAllBytes($path))) {
      throw 'The profile changed during installation. Retry the operation.'
    }
    if (-not $installed -and $exists) {
      Write-AtomicFile $backup $current.Bytes
      $createdBackup = $true
    }
    if ($Uninstall -and $mode -ne 'existing' -and -not $next) {
      [IO.File]::Delete($path)
    } else {
      Write-AtomicFile $path $bytes -Replace:$exists
    }
    if ($Uninstall -and $mode -eq 'existing') {
      try {
        [IO.File]::Delete($backup)
      } catch {
        Write-AtomicFile $path $current.Bytes -Replace
        throw
      }
    }
  } catch {
    if ($createdBackup) { [IO.File]::Delete($backup) }
    throw
  } finally {
    if (($createDir -or ($Uninstall -and $mode -eq 'new-dir')) -and
        [IO.Directory]::Exists($dir) -and -not [IO.Directory]::GetFileSystemEntries($dir).Length) {
      [IO.Directory]::Delete($dir)
    }
  }

  if ($Uninstall) {
    Write-Host 'Removed the pwsh configuration. Restart pwsh to apply.'
  } else {
    Write-Host "Updated $path. Open a new pwsh console to use history suggestions."
  }
}
