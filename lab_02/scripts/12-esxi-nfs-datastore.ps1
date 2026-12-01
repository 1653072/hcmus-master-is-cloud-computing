<#
.SYNOPSIS
  Requirement 6: NFS datastore from TrueNAS on ESXi + a VM created on that datastore.
.DESCRIPTION
  1. TrueNAS: dataset <pool>/<dataset>/<group>_esxi and an NFS export of it for the ESXi
     host only (maproot root: ESXi mounts NFS as root). Not the <group>_nfs share, which
     belongs to the Linux VM.
  2. ESXi: mounts the export as datastore ESXI_NFS_DATASTORE (NFS 3).
  3. ESXi: creates the VM ESXI_NFS_VM on that datastore (1 vCPU, 1 GB, 4 GB thin disk, NIC on
     the port group ESXI_PORTGROUP) and registers it.
  4. Tries to power the VM on. Without hardware virtualization inside ESXi (Windows host
     with Hyper-V / VBS) ESXi refuses; the step still succeeds and says so.
  5. Shows the VM's files from both sides: ESXi datastore and TrueNAS dataset.
  Skips what is already done. Needs step 11 (ESXi) and step 06 (TrueNAS pool).
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$esxi = $cfg.ESXI_IP
$nas = "truenas_admin@$($cfg.TRUENAS_IP)"
$ds = $cfg.ESXI_NFS_DATASTORE
$vm = $cfg.ESXI_NFS_VM
$dataset = "$($cfg.POOL_NAME)/$($cfg.DATASET_NAME)/$($cfg.GROUP_NO)_esxi"
$path = "/mnt/$dataset"
if (-not (Test-EsxiSsh $esxi)) { throw "no SSH key login on root@$esxi : run 11-esxi-hypervisor.ps1 first" }

Write-Step "TrueNAS: dataset $dataset + NFS export for ESXi ($esxi)"
Invoke-LabSsh $nas @"
set -e
if sudo -n zfs list '$dataset' >/dev/null 2>&1; then echo '  dataset already exists'
else sudo -n midclt call pool.dataset.create '{"name":"$dataset","share_type":"GENERIC"}' >/dev/null; echo '  dataset created'; fi
if [ "`$(sudo -n midclt call sharing.nfs.query '[["path","=","$path"]]' | jq length)" != 0 ]; then echo '  NFS share already exists'
else sudo -n midclt call sharing.nfs.create '{"path":"$path","hosts":["$esxi"],"maproot_user":"root","maproot_group":"root","comment":"Lab 02 group $($cfg.GROUP_NO): ESXi datastore"}' >/dev/null; echo '  NFS share created'; fi
sudo -n midclt call sharing.nfs.query '[["path","=","$path"]]' | jq -c '.[] | {path, hosts, maproot_user, enabled}'
"@

Write-Step "ESXi: NFS datastore $ds = $($cfg.TRUENAS_IP):$path"
Invoke-EsxiSsh $esxi @"
esxcli storage nfs list | grep -q '^$ds ' || esxcli storage nfs add -H $($cfg.TRUENAS_IP) -s $path -v $ds
esxcli storage nfs list
esxcli storage filesystem list | grep -E 'Mount Point|VMFS-|NFS'
"@

Write-Step "ESXi: VM $vm on datastore $ds"
$script = @'
set -e
DS=/vmfs/volumes/__DS__
VM=__VM__
if vim-cmd vmsvc/getallvms | grep -q " $VM "; then
  echo "  VM already registered"
else
  mkdir -p "$DS/$VM"
  [ -f "$DS/$VM/$VM.vmdk" ] || vmkfstools -c 4G -d thin "$DS/$VM/$VM.vmdk"
  cat > "$DS/$VM/$VM.vmx" <<EOF
.encoding = "UTF-8"
config.version = "8"
virtualHW.version = "19"
displayName = "$VM"
annotation = "Lab 02: VM whose files live on the TrueNAS NFS datastore"
guestOS = "other5xlinux-64"
firmware = "efi"
memSize = "1024"
numvcpus = "1"
scsi0.present = "TRUE"
scsi0.virtualDev = "pvscsi"
scsi0:0.present = "TRUE"
scsi0:0.fileName = "$VM.vmdk"
ethernet0.present = "TRUE"
ethernet0.virtualDev = "vmxnet3"
ethernet0.networkName = "__PG__"
ethernet0.addressType = "generated"
EOF
  vim-cmd solo/registervm "$DS/$VM/$VM.vmx" >/dev/null
  echo "  VM created and registered"
fi
vim-cmd vmsvc/getallvms
'@
Invoke-EsxiSsh $esxi $script.Replace('__DS__', $ds).Replace('__VM__', $vm).Replace('__PG__', $cfg.ESXI_PORTGROUP)

Write-Step "ESXi: power on $vm"
$out = Invoke-EsxiSsh $esxi "ID=`$(vim-cmd vmsvc/getallvms | awk '`$2 == `"$vm`" {print `$1}'); vim-cmd vmsvc/power.getstate `$ID | tail -1 | grep -q 'Powered on' || vim-cmd vmsvc/power.on `$ID 2>&1; vim-cmd vmsvc/power.getstate `$ID | tail -1" -AllowFail
$out | Where-Object { $_ -match '^\s*message = |Powered|Powering' } | ForEach-Object { "    $($_.Trim())" }
if ($out -match 'Powered on') { Write-Ok "$vm is running from the NFS datastore" }
else {
    Write-Warn "ESXi did not power on ${vm}: this ESXi host has no hardware virtualization (nested VT-x is"
    Write-Warn 'blocked by Hyper-V / VBS on the Windows host). The VM exists and is stored on TrueNAS.'
}

Write-Step "The VM's files: ESXi datastore $ds"
Invoke-EsxiSsh $esxi "ls -l /vmfs/volumes/$ds/$vm"
Write-Step "The VM's files: TrueNAS $path"
Invoke-LabSsh $nas "sudo -n ls -l $path/$vm"
Write-Ok "datastore $ds and VM $vm are in the Host Client: https://$esxi/ui"
