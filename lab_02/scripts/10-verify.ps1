<#
.SYNOPSIS
  Check every requirement from the storage side and the clients' side.
.DESCRIPTION
  TrueNAS: pool/RAID status, datasets, shares, files written by the clients, iSCSI sessions.
  linux-vm: NFS mount. win-vm: iSCSI disk and SMB connection.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$nas = "truenas_admin@$($cfg.TRUENAS_IP)"
$lin = "$($cfg.LINUX_USER)@$($cfg.LINUX_IP)"
$win = "Administrator@$($cfg.WINDOWS_IP)"
$base = "/mnt/$($cfg.POOL_NAME)/$($cfg.DATASET_NAME)"

Write-Step 'TrueNAS: RAID pool'
Invoke-LabSsh $nas "sudo -n zpool status $($cfg.POOL_NAME); sudo -n zpool list $($cfg.POOL_NAME)"
Write-Step 'TrueNAS: datasets and zvol'
Invoke-LabSsh $nas "sudo -n zfs list -r -o name,type,used,avail,volsize,mountpoint $($cfg.POOL_NAME)/$($cfg.DATASET_NAME)"
Write-Step 'TrueNAS: shares'
Invoke-LabSsh $nas "sudo -n midclt call sharing.smb.query | jq -c '.[] | {name, path, enabled}'; sudo -n midclt call sharing.nfs.query | jq -c '.[] | {path, networks, enabled}'; sudo -n midclt call iscsi.target.query | jq -c '.[] | {name, alias}'; sudo -n midclt call iscsi.extent.query | jq -c '.[] | {name, path, disk}'"
Write-Step 'TrueNAS: services'
Invoke-LabSsh $nas 'sudo -n midclt call service.query ''[["service","in",["cifs","nfs","iscsitarget"]]]'' | jq -c ''.[] | {service, state, enable}'''
Write-Step 'TrueNAS: files written by the clients'
Invoke-LabSsh $nas "sudo -n ls -l $base/$($cfg.SMB_SHARE) $base/$($cfg.NFS_SHARE)"
Write-Step 'TrueNAS: iSCSI sessions'
Invoke-LabSsh $nas "sudo -n midclt call iscsi.global.sessions | jq -c '.[] | {initiator, initiator_addr, target}'" -AllowFail

Write-Step 'linux-vm: NFS mount'
Invoke-LabSsh $lin "findmnt -t nfs,nfs4 -o TARGET,SOURCE,FSTYPE; ls -l $($cfg.NFS_MOUNT)"
Write-Step 'win-vm: iSCSI disk'
Invoke-LabSsh $win 'Get-IscsiSession | Format-Table TargetNodeAddress, InitiatorPortalAddress, IsConnected -AutoSize; Get-Disk | Where-Object BusType -eq iSCSI | Get-Partition | Get-Volume | Format-Table DriveLetter, FileSystemLabel, FileSystem, Size -AutoSize; Get-Volume -FileSystemLabel ''*_block'' | ForEach-Object { Get-ChildItem ($_.DriveLetter + '':\'') | Format-Table Name, Length -AutoSize }'
Write-Ok 'verification finished'
