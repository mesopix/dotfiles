# PSReadLine is loaded by interactive pwsh before the console profile runs.
if ($Host.Name -eq 'ConsoleHost' -and (Get-Module -Name PSReadLine) -and
    -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) {
  Set-PSReadLineOption -HistorySearchCursorMovesToEnd
  Set-PSReadLineKeyHandler -Key UpArrow         -Function HistorySearchBackward
  Set-PSReadLineKeyHandler -Key DownArrow       -Function HistorySearchForward
  Set-PSReadLineKeyHandler -Key Ctrl+r          -Function ReverseSearchHistory
  Set-PSReadLineKeyHandler -Key Tab             -Function MenuComplete
  Set-PSReadLineKeyHandler -Key RightArrow      -Function ForwardChar
  Set-PSReadLineKeyHandler -Key Ctrl+RightArrow -Function ForwardWord

  # Older versions and terminals without virtual terminal support still
  # get history search and menu completion.
  & {
    $options = (Get-Command Set-PSReadLineOption).Parameters
    if ($options.ContainsKey('PredictionSource')) {
      try {
        Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
        if ($options.ContainsKey('PredictionViewStyle')) {
          Set-PSReadLineOption -PredictionViewStyle InlineView -ErrorAction Stop
        }
      } catch {
        Write-Verbose "PSReadLine prediction unavailable: $_"
      }
    }
  }
}
