<#
.SYNOPSIS
  Shared helpers for the cleanup scripts. Dot-sourced by them; not run on its own.

  Remove-Tree deletes a file or folder WITHOUT following junctions or symlinks. Windows PowerShell 5.1's
  `Remove-Item -Recurse` walks into reparse points and deletes their targets - for pnpm's node_modules that means
  the store and sibling workspace packages' sources. Here a link is removed as a link (the target is untouched),
  and everything else is deleted bottom-up, one entry at a time.
#>

# Remove-Tree PATH -> $true when PATH is gone afterwards, $false when anything under it could not be removed.
function Remove-Tree([string]$Path) {
  $reparse = [IO.FileAttributes]::ReparsePoint
  $root = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if (-not $root) { return $true }

  if ($root.Attributes -band $reparse) {
    try {
      if ($root.PSIsContainer) { [IO.Directory]::Delete($root.FullName, $false) } else { [IO.File]::Delete($root.FullName) }
    } catch { }
    return -not (Test-Path -LiteralPath $Path)
  }
  if (-not $root.PSIsContainer) {
    try { $root.Attributes = 'Normal'; [IO.File]::Delete($root.FullName) } catch { }
    return -not (Test-Path -LiteralPath $Path)
  }

  # Walk real folders only; delete files and links as they are met, folders afterwards, deepest first.
  $dirs = New-Object System.Collections.Generic.List[string]
  $stack = New-Object System.Collections.Stack
  $stack.Push($root.FullName)
  while ($stack.Count -gt 0) {
    $d = $stack.Pop()
    # Re-check right before entering: a folder swapped for a junction since it was listed is removed as a link.
    # This narrows, but cannot fully close, that race; closing it needs handle-based deletion (native API).
    $now = Get-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
    if (-not $now) { continue }
    if ($now.Attributes -band $reparse) {
      try { [IO.Directory]::Delete($d, $false) } catch { }
      continue
    }
    $dirs.Add($d)
    foreach ($c in (Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue)) {
      try {
        if ($c.Attributes -band $reparse) {
          if ($c.PSIsContainer) { [IO.Directory]::Delete($c.FullName, $false) } else { [IO.File]::Delete($c.FullName) }
        } elseif ($c.PSIsContainer) {
          $stack.Push($c.FullName)
        } else {
          $c.Attributes = 'Normal'
          [IO.File]::Delete($c.FullName)
        }
      } catch { }
    }
  }
  for ($i = $dirs.Count - 1; $i -ge 0; $i--) {
    try { [IO.Directory]::Delete($dirs[$i], $false) } catch { }
  }
  return -not (Test-Path -LiteralPath $Path)
}

# Clear-Folder PATH -> empties PATH (keeps the folder), link-safe. Returns the entries that could not be removed.
function Clear-Folder([string]$Path) {
  $left = @()
  foreach ($c in (Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)) {
    if (-not (Remove-Tree $c.FullName)) { $left += $c.FullName }
  }
  return $left
}
