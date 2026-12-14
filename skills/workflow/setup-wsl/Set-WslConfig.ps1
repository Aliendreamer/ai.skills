<#
.SYNOPSIS
  WSL machine setup, Windows side: merges RAM, swap and disk settings into %UserProfile%\.wslconfig.
    [wsl2]          memory=<half of host RAM>GB   swap=8GB
    [experimental]  autoMemoryReclaim=dropcache   sparseVhd=true

  Preview by default: shows current -> proposed per key and writes nothing. -Apply writes the file.
  Merges: other sections and keys are kept, and so is any managed value already set unless its parameter is
  passed. The file is backed up (.wslconfig.bak-YYYYMMDD-HHMMSS) before it changes. Written as UTF-8 without BOM.
  No administrator rights needed. Changes take effect after `wsl --shutdown`.
  -Check exits 0 when every managed key is set, 1 otherwise.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Set-WslConfig.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File Set-WslConfig.ps1 -Apply
  powershell -NoProfile -ExecutionPolicy Bypass -File Set-WslConfig.ps1 -Memory 12GB -Apply
  powershell -NoProfile -ExecutionPolicy Bypass -File Set-WslConfig.ps1 -Check
#>
[CmdletBinding()]
param(
  [ValidatePattern('^\d+(MB|GB)$')][string]$Memory,
  [ValidatePattern('^\d+(MB|GB)$')][string]$Swap = '8GB',
  [ValidateSet('gradual', 'dropcache', 'disabled')][string]$AutoMemoryReclaim = 'dropcache',
  [ValidateSet('true', 'false')][string]$SparseVhd = 'true',
  # Used only in the follow-up hint (wsl --manage <Distro> --set-sparse true).
  [string]$Distro,
  [string]$ConfigPath = (Join-Path $env:USERPROFILE '.wslconfig'),
  [switch]$Check,
  [switch]$Apply
)
$ErrorActionPreference = 'Stop'

if (-not $Memory) {
  $ram = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
  $Memory = '{0}GB' -f [math]::Max(2, [math]::Floor($ram / 1GB / 2))
}

# section, key, value, parameter name (an explicitly passed parameter overrides a value already set)
$managed = @(
  @('wsl2', 'memory', $Memory, 'Memory'),
  @('wsl2', 'swap', $Swap, 'Swap'),
  @('experimental', 'autoMemoryReclaim', $AutoMemoryReclaim, 'AutoMemoryReclaim'),
  @('experimental', 'sparseVhd', $SparseVhd, 'SparseVhd')
)

$text = ''
if (Test-Path -LiteralPath $ConfigPath) { $text = [System.IO.File]::ReadAllText($ConfigPath) }
$nl = "`r`n"
if ($text -and -not $text.Contains("`r`n")) { $nl = "`n" }
$lines = New-Object System.Collections.Generic.List[string]
if ($text) { foreach ($l in ($text -split "\r?\n")) { $lines.Add($l) } }
while ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }

$changed = $false
$missing = @()
Write-Output "==> $ConfigPath"

foreach ($m in $managed) {
  $section, $key, $value, $param = $m
  $label = "[$section] $key"

  # Locate the section: header line index and end (exclusive).
  $start = -1; $end = -1; $cur = $null
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*\[([^\]]+)\]\s*$') {
      if ($start -ge 0 -and $end -lt 0) { $end = $i }
      if ($Matches[1].Trim() -eq $section -and $start -lt 0) { $start = $i }
    }
  }
  if ($start -ge 0 -and $end -lt 0) { $end = $lines.Count }

  if ($start -lt 0) {
    Write-Output "  ${label}: (unset) -> $value"
    $missing += $label; $changed = $true
    if ($lines.Count -gt 0) { $lines.Add('') }
    $lines.Add("[$section]"); $lines.Add("$key=$value")
    continue
  }

  $hit = -1
  for ($i = $start + 1; $i -lt $end; $i++) {
    if ($lines[$i] -match '^\s*([^#;=\s][^=]*?)\s*=\s*(.*?)\s*$' -and $Matches[1] -ieq $key) {
      $hit = $i; $cur = $Matches[2]
    }
  }
  if ($hit -ge 0) {
    if ($cur -ieq $value) {
      Write-Output "  ${label}: $cur (already set)"
    } elseif (-not $PSBoundParameters.ContainsKey($param)) {
      Write-Output "  ${label}: $cur (set, kept)"
    } else {
      Write-Output "  ${label}: $cur -> $value"
      $lines[$hit] = "$key=$value"; $changed = $true; $missing += $label
    }
  } else {
    Write-Output "  ${label}: (unset) -> $value"
    $ins = $end
    while ($ins -gt $start + 1 -and -not $lines[$ins - 1].Trim()) { $ins-- }
    $lines.Insert($ins, "$key=$value"); $changed = $true; $missing += $label
  }
}

Write-Output ''
if ($Check) {
  if ($missing.Count -eq 0) { Write-Output 'Configured.'; exit 0 }
  Write-Output 'Not configured:'
  $missing | ForEach-Object { Write-Output "  - $_" }
  exit 1
}

if (-not $changed) { Write-Output 'Nothing to change in .wslconfig.'; exit 0 }

$result = ($lines -join $nl) + $nl
if (-not $Apply) {
  Write-Output 'Proposed file:'
  $lines | ForEach-Object { Write-Output "    $_" }
  Write-Output ''
  Write-Output 'Preview only, nothing written. Re-run with -Apply to write it.'
  exit 0
}

if (Test-Path -LiteralPath $ConfigPath) {
  $bak = '{0}.bak-{1}' -f $ConfigPath, (Get-Date -Format 'yyyyMMdd-HHmmss')
  Copy-Item -LiteralPath $ConfigPath -Destination $bak
  Write-Output "  backup: $bak"
}
[System.IO.File]::WriteAllText($ConfigPath, $result, (New-Object System.Text.UTF8Encoding $false))
Write-Output "  wrote:  $ConfigPath"
Write-Output ''
$d = if ($Distro) { $Distro } else { '<distro>' }
Write-Output 'Next, from Windows PowerShell (this ends every WSL session):'
Write-Output "  wsl --manage $d --set-sparse true    # sparseVhd only covers new disks; this converts the existing one"
Write-Output '  wsl --shutdown'
if (-not $Distro) { Write-Output '  (list distro names with: wsl -l -v)' }
