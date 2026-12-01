<#
.SYNOPSIS
  Requirement 3 + 6: ESXi hypervisor nested on Workstation, with its network (vSwitch0 + port group).
.DESCRIPTION
  1. Creates lab02-esxi (4 vCPU, ESXI_MEMORY_MB, 160 GB disk) and powers it on. "Virtualize
     Intel VT-x/EPT" is switched on only when Windows runs no hypervisor of its own
     (Hyper-V / VBS): with one, Workstation refuses to power on a VM that asks for it.
  2. Drives the ESXi installer over VNC: Enter -> F11 (EULA) -> disk -> keyboard -> root
     password -> F11 (install) -> Enter (reboot).
  3. DCUI over VNC: F2 -> Troubleshooting Options -> Enable SSH; then installs the lab's
     SSH key for root (one password login through SSH_ASKPASS).
  4. esxcli over SSH: host name, static management IP (ESXI_IP), gateway, DNS, security
     policy of vSwitch0, port group ESXI_PORTGROUP for the VMs.
  5. Prints the hypervisor, its network and its datastores.
  The free ESXi licence of the 8.0U3e ISO makes the vSphere API read-only, which is why
  the configuration goes through esxcli; the Host Client (https://ESXI_IP/ui) is not limited.
  Skips what is already done. Password: ESXI_ROOT_PASSWORD in .state\secrets.env.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$ws = Get-VMwareWorkstation
$ip = $cfg.ESXI_IP
$vmx = Get-LabVmx 'esxi'
$shots = Join-Path (Get-LabStateDir) 'shots'
New-Item -ItemType Directory -Force $shots | Out-Null

function Test-VmRunning { return [bool]((& $ws.Vmrun -T ws list) -match [regex]::Escape($vmx)) }
function Get-ResetCount {
    # Every (re)boot of the guest leaves 'CPU reset' lines in vmware.log.
    $log = Join-Path (Split-Path $vmx) 'vmware.log'
    return @(Select-String -Path $log -Pattern 'CPU reset: (hard|soft)' -ErrorAction SilentlyContinue).Count
}

Write-Step "ESXi VM root@$ip"
$ready = Test-EsxiSsh $ip
if ($ready) { Write-Ok 'key login works: ESXi already installed' }

if (-not $ready) {
    # ---- 1. create ---------------------------------------------------------
    $fresh = -not (Test-Path $vmx)
    if ($fresh) {
        $hv = (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
        $extra = @{}
        if ($hv) {
            Write-Warn 'Windows runs a hypervisor (Hyper-V / VBS): creating the ESXi VM without nested VT-x.'
            Write-Warn 'ESXi itself works (Host Client, vSwitch, datastores); its own VMs cannot be powered on.'
            $extra.NoNestedHv = $true
        }
        $mem = if ($cfg.ESXI_MEMORY_MB) { [int]$cfg.ESXI_MEMORY_MB } else { 16384 }
        & (Join-Path $cfg.LAB_ROOT 'scripts\host\New-LabVm.ps1') -Role esxi -MemoryMB $mem -NoStart @extra
    }
    if (-not (Test-VmRunning)) {
        $p = Start-Process $ws.Vmrun -ArgumentList '-T', 'ws', 'start', "`"$vmx`"", 'nogui' -Wait -PassThru -WindowStyle Hidden
        if ($p.ExitCode -ne 0) { throw 'vmrun start failed for the ESXi VM (see vmware.log in the VM folder)' }
    }

    # ---- 2. install --------------------------------------------------------
    if ($fresh) {
        Write-Step 'Installing ESXi over the VNC console (about 10 min)'
        $pw = $sec.ESXI_ROOT_PASSWORD
        Invoke-Vnc 'esxi' @(
            'waitscreen gray 0.07 1200', 'wait 5',   # "Welcome to the VMware ESXi Installation"
            "shot $shots\esxi-install-welcome.png",
            'keys enter', 'wait 3', 'keys f11',      # Continue, accept the EULA
            'waitscreen gray 0.18 300', 'wait 3',    # "Select a Disk to Install or Upgrade"
            "shot $shots\esxi-install-disk.png",
            'keys enter', 'wait 5', 'keys enter',    # the 160 GB disk, US keyboard
            'wait 4', "type $pw", 'keys down', "type $pw", 'wait 2', 'keys enter',
            'wait 25',                               # system scan
            "shot $shots\esxi-install-scan.png",
            'keys enter', 'wait 4',                  # warning (no VT-x / CPU not on the HCL), if any
            'keys f11'                               # "Confirm Install"
        )
        # "Installation Complete" -> Enter reboots. Enter is ignored while the progress bar
        # runs, so press it until the guest resets.
        $resets = Get-ResetCount
        $deadline = (Get-Date).AddMinutes(30)
        Start-Sleep 120
        while ((Get-ResetCount) -le $resets) {
            if ((Get-Date) -gt $deadline) { throw 'ESXi installation did not finish in 30 min (look at the VM console)' }
            Invoke-Vnc 'esxi' @("shot $shots\esxi-install-complete.png", 'keys enter')
            Start-Sleep 30
        }
        Write-Ok 'ESXi installed, rebooting from its disk'
    }

    # ---- 3. SSH on, key in --------------------------------------------------
    $deadline = (Get-Date).AddMinutes(20)
    $dhcp = $null
    while ((Get-Date) -lt $deadline) {
        if (Test-TcpPort $ip 443) { $dhcp = $ip; break }
        $dhcp = Get-LabVmDhcpIp 'esxi'
        if ($dhcp -and (Test-TcpPort $dhcp 443)) { break }
        $dhcp = $null
        Start-Sleep 10
    }
    if (-not $dhcp) { throw 'ESXi did not come up (no answer on port 443)' }
    Write-Ok "ESXi answers on https://$dhcp"

    if (-not (Test-TcpPort $dhcp 22)) {
        Write-Step 'DCUI: F2 -> Troubleshooting Options -> Enable SSH'
        Invoke-Vnc 'esxi' @(
            'wait 30', "shot $shots\esxi-dcui.png",
            'keys f2', 'wait 3', 'keys tab', "type $($sec.ESXI_ROOT_PASSWORD)", 'keys enter', 'wait 4',
            'keys down down down down down down', 'wait 1', 'keys enter', 'wait 2',   # Troubleshooting Options
            'keys down', 'wait 1', 'keys enter', 'wait 3',                            # Enable SSH
            "shot $shots\esxi-dcui-ssh.png",
            'keys esc', 'wait 1', 'keys esc'
        )
        if (-not (Test-TcpPort $dhcp 22)) { throw 'SSH is still closed on ESXi: enable it by hand in the DCUI (F2 -> Troubleshooting Options)' }
    }
    if (-not (Test-EsxiSsh $dhcp)) {
        Write-Step 'Installing the lab SSH key for root'
        # ssh asks SSH_ASKPASS for the password; the helper only echoes an environment variable.
        $ask = Join-Path (Get-LabStateDir) 'esxi-askpass.cmd'
        Set-Content $ask '@echo %ESXI_ROOT_PASSWORD%' -Encoding ASCII
        $env:ESXI_ROOT_PASSWORD = $sec.ESXI_ROOT_PASSWORD
        $env:SSH_ASKPASS = $ask; $env:SSH_ASKPASS_REQUIRE = 'force'
        $pub = (Get-EsxiSshKey).Public
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try {
            & ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o LogLevel=ERROR -o PubkeyAuthentication=no `
                "root@$dhcp" "echo '$pub' > /etc/ssh/keys-root/authorized_keys" 2>&1 | ForEach-Object { "$_" }
        } finally {
            $ErrorActionPreference = $eap
            $env:SSH_ASKPASS = $null; $env:SSH_ASKPASS_REQUIRE = $null; $env:ESXI_ROOT_PASSWORD = $null
            Remove-Item $ask -ErrorAction SilentlyContinue
        }
        if (-not (Test-EsxiSsh $dhcp)) { throw 'key login root@ESXi does not work' }
    }
    Write-Ok "key login root@$dhcp works"

    # ---- 4a. static management address --------------------------------------
    if ($dhcp -ne $ip) {
        Write-Step "Management network: vmk0 = $ip (static)"
        $mask = '255.255.255.0'
        # Detached from the SSH session, which dies when the address changes.
        Invoke-EsxiSsh $dhcp "nohup sh -c 'sleep 2; esxcli network ip interface ipv4 set -i vmk0 -t static -I $ip -N $mask -g $($cfg.LAB_GATEWAY); esxcli network ip route ipv4 add -n default -g $($cfg.LAB_GATEWAY)' >/dev/null 2>&1 &"
        $deadline = (Get-Date).AddMinutes(3)
        while (-not (Test-EsxiSsh $ip)) {
            if ((Get-Date) -gt $deadline) { throw "ESXi did not come back on $ip" }
            Start-Sleep 5
        }
        Write-Ok "ESXi answers on $ip"
    }
}

# ---- 4b. host name, DNS, vSwitch0, port group (repeatable) -------------------
Write-Step 'Host name, DNS, vSwitch0 security policy, port group'
$pg = $cfg.ESXI_PORTGROUP
Invoke-EsxiSsh $ip @"
esxcli system hostname set --host esxi01
esxcli network ip dns server list | grep -q '$($cfg.LAB_DNS)' || esxcli network ip dns server add --server $($cfg.LAB_DNS)
# The ESXi host is itself a VM with one virtual NIC: frames of its guests carry other
# MAC addresses, so vSwitch0 has to accept them.
esxcli network vswitch standard policy security set -v vSwitch0 --allow-promiscuous true --allow-mac-change true --allow-forged-transmits true
esxcli network vswitch standard portgroup list | grep -q '^$pg ' || esxcli network vswitch standard portgroup add -p '$pg' -v vSwitch0
echo configured
"@

# ---- 5. evidence --------------------------------------------------------------
Write-Step 'Hypervisor'
Invoke-EsxiSsh $ip 'esxcli system version get; esxcli system hostname get; esxcli hardware cpu global get; esxcli hardware memory get | head -1'
Write-Step 'Network: VMkernel interface, uplink, virtual switch, port groups'
Invoke-EsxiSsh $ip 'esxcli network ip interface ipv4 get; esxcli network nic list; esxcli network vswitch standard list | grep -E "^vSwitch|Uplinks|Portgroups|Num Ports|MTU"; esxcli network vswitch standard policy security get -v vSwitch0; esxcli network vswitch standard portgroup list'
Write-Step 'Datastores'
Invoke-EsxiSsh $ip 'esxcli storage filesystem list | grep -E "Mount Point|VMFS-|NFS"'
$hvOn = (Invoke-EsxiSsh $ip 'esxcli hardware cpu global get') -match 'HV Support: 3'
if ($hvOn) { Write-Ok 'hardware virtualization is available inside ESXi: its VMs can be powered on' }
else { Write-Warn 'no hardware virtualization inside ESXi (HV Support: 0): VMs can be created but not powered on' }
Write-Ok "ESXi ready: Host Client https://$ip/ui (user root)"
