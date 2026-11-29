<#
.SYNOPSIS
  Requirement 5: copy a file from the Windows VM to the SMB share <group>_smb.
.DESCRIPTION
  Runs scripts\windows\07-smb-copy.ps1 on win-vm (maps \\TRUENAS_IP\<group>_smb as the
  SMB user, writes an evidence file, copies it, lists the share).
  An SSH session that logged in with a key has no password-backed logon session, and
  Windows refuses to map a network drive from it ("A specified logon session does not
  exist"). So the script runs as a one-off Scheduled Task under the Administrator
  account (password logon), and its output is printed afterwards.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$win = "Administrator@$($cfg.WINDOWS_IP)"
Write-Step "win-vm -> \\$($cfg.TRUENAS_IP)\$($cfg.SMB_SHARE)"
$remote = @"
`$out = 'C:\lab02\smb-copy.log'
Remove-Item `$out -ErrorAction SilentlyContinue
`$arg = '-NoProfile -ExecutionPolicy Bypass -Command "& C:\lab02\scripts\windows\07-smb-copy.ps1 -Password ''$($sec.SMB_PASSWORD)'' *> C:\lab02\smb-copy.log; exit `$LASTEXITCODE"'
`$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument `$arg
Register-ScheduledTask -TaskName 'lab02-smb-copy' -Action `$action -User 'Administrator' -Password '$($sec.WINDOWS_ADMIN_PASSWORD)' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName 'lab02-smb-copy'
do { Start-Sleep 2 } while ((Get-ScheduledTask -TaskName 'lab02-smb-copy').State -eq 'Running')
`$result = (Get-ScheduledTaskInfo -TaskName 'lab02-smb-copy').LastTaskResult
Unregister-ScheduledTask -TaskName 'lab02-smb-copy' -Confirm:`$false
Get-Content `$out
if (`$result -ne 0) { throw "07-smb-copy.ps1 failed (task result `$result)" }
"@
Invoke-LabSsh $win $remote
