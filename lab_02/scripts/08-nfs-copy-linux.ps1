<#
.SYNOPSIS
  Requirement 5: copy a file from the Linux VM to the NFS share <group>_nfs.
.DESCRIPTION
  Runs scripts/linux/08-nfs-copy.sh on linux-vm (showmount, mount on /mnt/nfs, copy, list).
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$lin = "$($cfg.LINUX_USER)@$($cfg.LINUX_IP)"
Write-Step "linux-vm -> $($cfg.TRUENAS_IP):$($cfg.NFS_PATH)"
Invoke-LabSsh $lin 'sudo bash ~/lab_02/scripts/linux/08-nfs-copy.sh'
