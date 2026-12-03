<#
  Dalaran Sharp upload helper
  Watches the addon's saved data and sends the officers' export to the Guild Hub sheet.

  First run :  right-click this file > Run with PowerShell   (it asks for the upload address and key)
  Start at sign-in :  powershell -ExecutionPolicy Bypass -File DSAUpload.ps1 -Install
  One check and exit :  ... -Once
  Ask for the address and key again :  ... -Setup
#>
param([switch]$Setup, [switch]$Install, [switch]$Once)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dir   = Join-Path $env:APPDATA 'DSAUpload'
$cfgF  = Join-Path $dir 'config.json'
$stF   = Join-Path $dir 'state.json'
$logF  = Join-Path $dir 'helper.log'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

function Log([string]$m) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $m
  Add-Content -Path $logF -Value $line
  Write-Host $line
  if ((Get-Item $logF).Length -gt 200KB) { Get-Content $logF -Tail 200 | Set-Content $logF }
}

function Find-Wtf {
  foreach ($p in @('D:\World of Warcraft\_forever_\WTF', 'C:\Program Files (x86)\World of Warcraft\_forever_\WTF')) {
    if (Test-Path $p) { return $p }
  }
  return ''
}

function Read-Config {
  if ((Test-Path $cfgF) -and -not $Setup) { return Get-Content $cfgF -Raw | ConvertFrom-Json }
  Write-Host ''
  Write-Host 'Dalaran Sharp upload helper: one-time setup'
  $url = (Read-Host 'Upload address (the Web app URL from the upload deployment)').Trim()
  $key = (Read-Host 'Upload key (from Guild Hub menu > Make an upload key)').Trim()
  $wtf = Find-Wtf
  $typed = (Read-Host "WTF folder [$wtf]").Trim()
  if ($typed) { $wtf = $typed }
  if (-not (Test-Path $wtf)) { throw "That WTF folder does not exist: $wtf" }
  $cfg = [pscustomobject]@{ url = $url; key = $key; wtf = $wtf }
  $cfg | ConvertTo-Json | Set-Content $cfgF -Encoding UTF8
  Log 'Settings saved.'
  return $cfg
}

# Lua writes strings with \" and \\ escapes; undo them.
function Unescape-Lua([string]$s) {
  return [regex]::Replace($s, '\\(.)', { param($m) $c = $m.Groups[1].Value; if ($c -eq 'n') { "`n" } elseif ($c -eq 't') { "`t" } else { $c } })
}

# Pulls the exportLines list out of the saved-variables file, in order.
function Read-Export([string]$file) {
  $lines = [System.IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)
  $out = New-Object System.Collections.Generic.List[string]
  $indent = $null
  foreach ($l in $lines) {
    if ($null -eq $indent) {
      if ($l -match '^(\s*)\["exportLines"\]\s*=\s*\{') { $indent = $Matches[1] }
      continue
    }
    if ($l -match ('^' + [regex]::Escape($indent) + '\}')) { break }
    if ($l -match '^\s*"(.*)",?\s*(--.*)?$') { $out.Add((Unescape-Lua $Matches[1])) }
  }
  return $out
}

function Send-Export($cfg, $text) {
  $json = @{ key = $cfg.key; text = $text } | ConvertTo-Json -Compress
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $r = Invoke-RestMethod -Method Post -Uri $cfg.url -ContentType 'application/json; charset=utf-8' -Body $bytes -TimeoutSec 180
  if ($r -is [string]) { throw 'The address answered with a web page, not the sheet. The upload deployment must be set to Execute as: Me, Who has access: Anyone.' }
  if (-not $r.ok) { throw ('The sheet refused it: ' + $r.error) }
  return $r.message
}

function Check-Once($cfg) {
  $file = Get-ChildItem -Path (Join-Path $cfg.wtf 'Account\*\SavedVariables\DalaranSharpAssistant.lua') -ErrorAction SilentlyContinue |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $file) { Log 'No saved data from the addon yet. Log in to the game once with the addon on, then log out.'; return }
  $state = if (Test-Path $stF) { Get-Content $stF -Raw | ConvertFrom-Json } else { [pscustomobject]@{ hash = '' } }
  Start-Sleep -Seconds 15   # let the game finish writing
  $lines = Read-Export $file.FullName
  if ($lines.Count -lt 3 -or -not $lines[0].StartsWith('DSHUB1^') -or -not $lines[$lines.Count - 1].StartsWith('END^')) {
    Log 'The saved data has no officer export in it (only officers produce one, when they log out or reload).'
    return
  }
  $text = ($lines -join "`n")
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))) -replace '-', ''
  if ($hash -eq $state.hash) { return }
  Log ("Uploading {0} lines from {1}" -f $lines.Count, $file.FullName)
  $msg = Send-Export $cfg $text
  [pscustomobject]@{ hash = $hash; at = (Get-Date).ToString('s') } | ConvertTo-Json | Set-Content $stF
  Log ("Sheet says: " + $msg)
}

if ($Install) {
  $self = $MyInvocation.MyCommand.Path
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $self + '"')
  $trigger = New-ScheduledTaskTrigger -AtLogOn
  $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
  Register-ScheduledTask -TaskName 'Dalaran Sharp upload helper' -Action $action -Trigger $trigger -Settings $set -Force | Out-Null
  Write-Host 'Installed. It will start by itself each time you sign in to Windows.'
  Read-Config | Out-Null
  Start-ScheduledTask -TaskName 'Dalaran Sharp upload helper'
  Write-Host 'Started now too.'
  return
}

$cfg = Read-Config
Log ('Watching ' + $cfg.wtf)
do {
  try { Check-Once $cfg } catch { Log ('Problem: ' + $_.Exception.Message) }
  if ($Once) { break }
  Start-Sleep -Seconds 90
} while ($true)
