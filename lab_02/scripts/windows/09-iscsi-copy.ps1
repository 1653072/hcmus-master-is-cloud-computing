<#
.SYNOPSIS
  Use the group's iSCSI LUN from the Windows VM (run as administrator).
.DESCRIPTION
  Starts the Microsoft iSCSI Initiator, adds the TrueNAS portal, connects to the
  <group>_block target, initialises the new disk (GPT + NTFS) if it is RAW,
  and copies a file onto it.
  Only ONE machine may use the LUN at a time: run 09-iscsi-copy.sh --logout on the
  Linux VM first if it was connected there.
.EXAMPLE
  .\09-iscsi-copy.ps1
  .\09-iscsi-copy.ps1 -Disconnect
#>
param(
    [string]$File,
    [switch]$Disconnect
)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
Assert-Admin
$cfg = Read-LabConfig
$portal = $cfg.TRUENAS_IP
$label = $cfg.ISCSI_NAME

Write-Step 'Microsoft iSCSI Initiator service'
Set-Service -Name MSiSCSI -StartupType Automatic
Start-Service -Name MSiSCSI
Write-Ok "MSiSCSI running, initiator IQN $((Get-InitiatorPort | Where-Object ConnectionType -eq 'iSCSI').NodeAddress)"

Write-Step "Discovering targets on $portal`:3260"
if (-not (Get-IscsiTargetPortal -TargetPortalAddress $portal -ErrorAction SilentlyContinue)) {
    New-IscsiTargetPortal -TargetPortalAddress $portal -TargetPortalPortNumber 3260 | Out-Null
}
Update-IscsiTarget -ErrorAction SilentlyContinue | Out-Null
$targets = Get-IscsiTarget
$targets | Format-Table NodeAddress, IsConnected -AutoSize
$pattern = ":$($cfg.GROUP_NO)[-_]block$"
$target = $targets | Where-Object { $_.NodeAddress -match $pattern } | Select-Object -First 1
if (-not $target) { throw "no target named $($cfg.GROUP_NO)_block / $($cfg.GROUP_NO)-block on $portal" }
Write-Ok "target $($target.NodeAddress)"

if ($Disconnect) {
    Disconnect-IscsiTarget -NodeAddress $target.NodeAddress -Confirm:$false
    Write-Ok 'disconnected'
    return
}

if (-not $target.IsConnected) {
    Connect-IscsiTarget -NodeAddress $target.NodeAddress -TargetPortalAddress $portal -IsPersistent $true | Out-Null
}
Write-Ok 'connected (persistent: reconnects after reboot)'

$disk = $null
for ($i = 0; $i -lt 15 -and -not $disk; $i++) {
    Start-Sleep -Seconds 1
    Update-HostStorageCache
    $disk = Get-Disk | Where-Object BusType -eq 'iSCSI' | Select-Object -First 1
}
if (-not $disk) { throw 'the iSCSI disk did not appear in Get-Disk' }
Write-Ok "disk $($disk.Number): $($disk.FriendlyName), $([math]::Round($disk.Size / 1GB, 1)) GB, $($disk.PartitionStyle)"

if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }
if ($disk.PartitionStyle -eq 'RAW') {
    Write-Step "Initialising disk $($disk.Number): GPT, one NTFS volume '$label'"
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter |
        Format-Volume -FileSystem NTFS -NewFileSystemLabel $label -Confirm:$false | Out-Null
}
$vol = Get-Partition -DiskNumber $disk.Number | Get-Volume | Where-Object DriveLetter | Select-Object -First 1
if (-not $vol) {
    $part = Get-Partition -DiskNumber $disk.Number | Where-Object Type -eq 'Basic' | Select-Object -First 1
    if (-not $part) { throw "disk $($disk.Number) has no NTFS partition (formatted by Linux?). Clear-Disk it first." }
    $part | Add-PartitionAccessPath -AssignDriveLetter
    $vol = $part | Get-Volume
}
$root = "$($vol.DriveLetter):\"
$vol | Format-Table DriveLetter, FileSystemLabel, FileSystem, @{n='SizeGB'; e={[math]::Round($_.Size / 1GB, 1)}} -AutoSize

if (-not $File) { $File = New-EvidenceFile 'iscsi-from-windows' 'iSCSI block device' }
Write-Step "Copying $File to $root"
Copy-Item -Path $File -Destination $root -Force
Get-ChildItem $root | Format-Table Name, Length, LastWriteTime -AutoSize
Write-Ok "file written to the iSCSI LUN (zvol $label on TrueNAS)"
