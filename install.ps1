# Control Station installer
# Copies the app to %LOCALAPPDATA%\Control Station, makes Start menu, Desktop and startup shortcuts, and starts it.
# Run Install.bat (it calls this). Later updates arrive automatically from GitHub releases.
# Optional: -Dest "C:\some\folder" installs there instead.
param([string]$Dest = '')
$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
$dest = if ($Dest) { $Dest } else { Join-Path $env:LOCALAPPDATA 'Control Station' }
$files = @('SleepTimer.ps1', 'ControlStation.ico', 'logo-cs.png')
foreach ($f in $files) {
  if (-not (Test-Path -LiteralPath (Join-Path $src $f))) { Write-Host "$f needs to be in the same folder as this installer."; exit 1 }
}
Write-Host "Installing Control Station to $dest ..."

# Close a copy that's already running
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*SleepTimer.ps1*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 800

New-Item -ItemType Directory -Force -Path $dest | Out-Null
if ((Resolve-Path $src).Path -ne (Resolve-Path $dest).Path) {
  foreach ($f in $files) { Copy-Item -LiteralPath (Join-Path $src $f) -Destination (Join-Path $dest $f) -Force }
}

$conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
$script = Join-Path $dest 'SleepTimer.ps1'
$icon = Join-Path $dest 'ControlStation.ico'
$sh = New-Object -ComObject WScript.Shell
function Make([string]$path, [string]$extra) {
  $l = $sh.CreateShortcut($path)
  $l.TargetPath = $conhost
  $l.Arguments = '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script + '"' + $extra
  $l.WorkingDirectory = $dest; $l.IconLocation = "$icon,0"; $l.WindowStyle = 7; $l.Description = 'Control Station'
  $l.Save()
}
Make (Join-Path ([Environment]::GetFolderPath('Programs')) 'Control Station.lnk') ''
Make (Join-Path ([Environment]::GetFolderPath('Startup')) 'Control Station.lnk') ' -Tray'
Make (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Control Station.lnk') ''

Start-Process -FilePath $conhost -ArgumentList ('--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script + '"')
Write-Host ''
Write-Host 'Done! Control Station is installed, starts with Windows, and is open now.'
Write-Host 'To pin it: open Start, search "Control Station", right-click it, then Pin to taskbar.'
