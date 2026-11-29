<#
.SYNOPSIS
  Requirement 5: connect to the iSCSI share <group>_block, initialise the disk and copy a file.
.DESCRIPTION
  Default: from the Windows VM (scripts\windows\09-iscsi-copy.ps1: MS iSCSI Initiator,
  discovery, connect, GPT + NTFS, copy). -Client linux uses scripts/linux/09-iscsi-copy.sh
  instead. Only one client may use the LUN at a time.
#>
param([ValidateSet('windows', 'linux')][string]$Client = 'windows')
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
if ($Client -eq 'windows') {
    $win = "Administrator@$($cfg.WINDOWS_IP)"
    Write-Step "win-vm -> iSCSI $($cfg.TRUENAS_IP):3260 $($cfg.ISCSI_NAME)"
    Invoke-LabSsh $win 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\lab02\scripts\windows\09-iscsi-copy.ps1'
} else {
    $lin = "$($cfg.LINUX_USER)@$($cfg.LINUX_IP)"
    Write-Step "linux-vm -> iSCSI $($cfg.TRUENAS_IP):3260 $($cfg.ISCSI_NAME)"
    Invoke-LabSsh $lin 'sudo bash ~/lab_02/scripts/linux/09-iscsi-copy.sh'
}
