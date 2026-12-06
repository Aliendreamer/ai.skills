<#
.SYNOPSIS
  Compact the Docker Desktop virtual disk so Windows gets freed space back.
  Stops Docker Desktop (every running container) and runs `wsl --shutdown` (every WSL session),
  then compacts the .vhdx with Optimize-VHD (Hyper-V module) or diskpart as a fallback.

  Prune inside Docker first (`docker system prune`) or there is little to reclaim.
  Dry run by default: shows the disk and its size. -Delete needs an administrator PowerShell.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Compress-DockerDisk.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File Compress-DockerDisk.ps1 -Delete      # admin PowerShell
  powershell -NoProfile -ExecutionPolicy Bypass -File Compress-DockerDisk.ps1 -Path E:\docker\docker_data.vhdx
#>
[CmdletBinding()]
param(
  # The .vhdx to compact. Defaults to the first one found in Docker Desktop's standard locations.
  [string]$Path,
  [switch]$Delete
)
$ErrorActionPreference = 'Continue'
# Tools such as pnpm fail when started from a UNC path (e.g. \\wsl.localhost\...); work from the profile.
Set-Location -LiteralPath $env:USERPROFILE

function Format-Size([double]$b) {
  if ($b -ge 1GB) { return '{0:N1}G' -f ($b / 1GB) }
  return '{0:N0}M' -f ($b / 1MB)
}

if (-not $Path) {
  foreach ($c in @(
      "$env:LOCALAPPDATA\Docker\wsl\disk\docker_data.vhdx",
      "$env:LOCALAPPDATA\Docker\wsl\data\ext4.vhdx",
      "$env:LOCALAPPDATA\Docker\wsl\main\ext4.vhdx")) {
    if (Test-Path -LiteralPath $c) { $Path = $c; break }
  }
}
if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
  Write-Output 'Docker Desktop disk not found, skipping. Pass -Path if it lives elsewhere.'
  exit 0
}

$before = (Get-Item -LiteralPath $Path).Length
Write-Output ('{0,8}  {1}' -f (Format-Size $before), $Path)

if (-not $Delete) {
  Write-Output 'Would stop Docker Desktop and run `wsl --shutdown` (ends every container and WSL session),'
  Write-Output 'then compact the disk. Dry run. Re-run with -Delete from an administrator PowerShell to apply.'
  exit 0
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  [Console]::Error.WriteLine('This needs an administrator PowerShell (Run as administrator). Nothing was changed.')
  exit 1
}

Write-Output '==> Stopping Docker Desktop and WSL'
Get-Process -Name 'Docker Desktop', 'com.docker.backend', 'com.docker.build' -ErrorAction SilentlyContinue |
  Stop-Process -Force -ErrorAction SilentlyContinue
& wsl.exe --shutdown
Start-Sleep -Seconds 5

Write-Output '==> Compacting'
if (Get-Command Optimize-VHD -ErrorAction SilentlyContinue) {
  Optimize-VHD -Path $Path -Mode Full
} else {
  $script = Join-Path ([IO.Path]::GetTempPath()) ("compact-{0}.txt" -f [guid]::NewGuid())
  @(
    "select vdisk file=`"$Path`"",
    'attach vdisk readonly',
    'compact vdisk',
    'detach vdisk'
  ) | Set-Content -LiteralPath $script -Encoding ASCII
  & diskpart.exe /s $script
  Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
}

$after = (Get-Item -LiteralPath $Path).Length
Write-Output ('{0,8}  {1}  (was {2})' -f (Format-Size $after), $Path, (Format-Size $before))
Write-Output 'Done. Start Docker Desktop again when you need it.'
