<#
.SYNOPSIS
  Requirement 4: a VM with 5 virtual disks running TrueNAS.
.DESCRIPTION
  1. Creates lab02-truenas (1 x 32 GB boot disk + 5 x 20 GB data disks) and powers it on.
  2. Drives the TrueNAS installer over VNC: Install/Upgrade -> sda only -> Yes ->
     truenas_admin password -> waits for "Installation Succeeded" -> Shutdown.
  3. Detaches the ISO in the .vmx while the VM is off (no CD-lock dialog) and boots
     the installed system.
  4. Bootstrap from the console's Linux shell (typed over VNC): static IP, gateway/DNS,
     lab SSH key + passwordless sudo for truenas_admin, SSH service on.
  5. Waits until key login truenas_admin@TRUENAS_IP works.
  Skips what is already done. Password: TRUENAS_ADMIN_PASSWORD in .state\secrets.env.
#>
param([switch]$SkipInstall)
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$key = Get-LabSshKey
$ws = Get-VMwareWorkstation
$target = "truenas_admin@$($cfg.TRUENAS_IP)"
$vmx = Get-LabVmx 'truenas'

function Invoke-Vmrun([string[]]$VmrunArgs, [int]$Timeout = 120) {
    $job = Start-Job { param($exe, $a) & $exe -T ws @a 2>&1 } -ArgumentList $ws.Vmrun, $VmrunArgs
    if (-not (Wait-Job $job -Timeout $Timeout)) { Stop-Job $job; throw "vmrun $($VmrunArgs[0]) timed out (dialog open in Workstation?)" }
    $out = Receive-Job $job; Remove-Job $job -Force
    return $out
}
function Test-VmRunning { return [bool]((Invoke-Vmrun @('list')) -match [regex]::Escape($vmx)) }

Write-Step "TrueNAS VM $target"
if (Test-LabSsh $target) { Write-Ok 'key login works: TrueNAS already installed and bootstrapped'; return }

# ---- 1-3. create + install -------------------------------------------------
$installed = (Test-Path $vmx) -and ((Get-Content $vmx) -match 'sata0:1.startConnected = "FALSE"')
if (-not $installed -and -not $SkipInstall) {
    if (-not (Test-Path $vmx)) {
        $mem = if ($cfg.TRUENAS_MEMORY_MB) { [int]$cfg.TRUENAS_MEMORY_MB } else { 8192 }
        & (Join-Path $cfg.LAB_ROOT 'scripts\host\New-LabVm.ps1') -Role truenas -MemoryMB $mem
    }
    Write-Step 'Installing TrueNAS over the VNC console (about 10-15 min)'
    $pw = $sec.TRUENAS_ADMIN_PASSWORD
    # Generous waits: the installer probes the disks before each dialog appears.
    Invoke-Vnc 'truenas' @('waitscreen blue 0.5 900', 'wait 15')   # "Console Setup" menu
    # 1 Install/Upgrade. The first key VMware receives after the VM booted can be
    # dropped, so press Enter until the disk list (the biggest grey dialog) shows.
    $listed = $false
    for ($try = 1; $try -le 4 -and -not $listed; $try++) {
        Invoke-Vnc 'truenas' @('keys enter')
        try { Invoke-Vnc 'truenas' @('waitscreen gray 0.14 90'); $listed = $true }
        catch { Write-Warn "disk list not shown yet (try $try)" }
    }
    if (-not $listed) { throw 'TrueNAS installer did not show the disk list' }
    Invoke-Vnc 'truenas' @(
        'wait 5',
        'keys space', 'wait 2',               # tick the first disk: nvme0n1 = 32 GB boot disk
        ('shot ' + (Join-Path (Get-LabStateDir) 'shots\truenas-disks.png')),
        'keys enter',                         # OK
        'wait 10', 'keys enter',              # "Proceed with the installation?" Yes
        'wait 10', 'keys enter',              # Web UI auth: 1 Administrative user (truenas_admin)
        'wait 10', "type $pw", 'keys down', "type $pw", 'wait 2', 'keys enter',
        'waitscreen black 0.5 300',           # progress log ("Extracting") fills the screen
        'waitscreen blue 0.5 2400', 'wait 5', # "Installation Succeeded"
        'keys enter', 'wait 10',              # OK -> back to the menu
        'keys 4', 'wait 2', 'keys enter'      # 4 Shutdown System
    )
    Write-Step 'Waiting for the VM to power off'
    for ($i = 0; $i -lt 60 -and (Test-VmRunning); $i++) { Start-Sleep 5 }
    if (Test-VmRunning) { throw 'TrueNAS VM did not shut down' }
    (Get-Content $vmx) -replace 'sata0:1.startConnected = "TRUE"', 'sata0:1.startConnected = "FALSE"' | Set-Content $vmx -Encoding ASCII
    Write-Ok 'installer ISO detached'
}
if (-not (Test-VmRunning)) {
    # 'vmrun start ... gui' sometimes returns only long after the VM is up: check the
    # VM list instead of trusting its exit.
    try { Invoke-Vmrun @('start', $vmx, 'gui') 60 | Out-Null } catch { Write-Warn "$_" }
    for ($i = 0; $i -lt 12 -and -not (Test-VmRunning); $i++) { Start-Sleep 5 }
    if (-not (Test-VmRunning)) { throw 'TrueNAS VM did not start' }
    Write-Ok 'TrueNAS booting from its boot-pool'
}

# ---- 4. bootstrap from the console Linux shell ------------------------------
Write-Step 'Bootstrap over the console: static IP, SSH key, sudo, SSH service'
$ip = $cfg.TRUENAS_IP
$lines = @(
    "ID=`$(midclt call user.query '[[`"username`",`"=`",`"truenas_admin`"]]' '{`"get`":true}' | jq .id)",
    "midclt call user.update `$ID '{`"sshpubkey`":`"$($key.Public)`",`"sudo_commands_nopasswd`":[`"ALL`"]}' >/dev/null",
    "SID=`$(midclt call service.query '[[`"service`",`"=`",`"ssh`"]]' '{`"get`":true}' | jq .id)",
    "midclt call service.update `$SID '{`"enable`":true}' >/dev/null",
    "midclt call --job service.control START ssh >/dev/null || midclt call service.start ssh",
    "midclt call network.configuration.update '{`"hostname`":`"truenas`",`"nameserver1`":`"$($cfg.LAB_DNS)`",`"ipv4gateway`":`"$($cfg.LAB_GATEWAY)`"}' >/dev/null",
    "IF=`$(midclt call interface.query | jq -r '.[0].name')",
    "midclt call interface.update `$IF '{`"ipv4_dhcp`":false,`"aliases`":[{`"type`":`"INET`",`"address`":`"$ip`",`"netmask`":$($cfg.LAB_PREFIX)}]}' >/dev/null",
    "midclt call interface.commit '{`"rollback`":false}'",
    "midclt call system.general.update '{`"timezone`":`"Asia/Ho_Chi_Minh`"}' >/dev/null",
    'echo LAB02-BOOTSTRAP-DONE; ip -4 -br addr'
)
# First boot takes a few minutes; the text console menu ("Enter an option from 1-10")
# is up once the web UI answers on the DHCP address.
$deadline = (Get-Date).AddMinutes(20)
$dhcp = $null
while ((Get-Date) -lt $deadline) {
    $dhcp = Get-LabVmDhcpIp 'truenas'
    if ($dhcp -and (Test-TcpPort $dhcp 80)) { break }
    if (Test-TcpPort $ip 80) { $dhcp = $ip; break }   # already on the static IP
    Start-Sleep 10
}
if (-not $dhcp) { throw 'TrueNAS web UI did not come up' }
Write-Ok "TrueNAS web UI answers on $dhcp"
$shellKey = if ($env:LAB02_TRUENAS_SHELL_OPTION) { $env:LAB02_TRUENAS_SHELL_OPTION } else { '8' }  # 8) Open Linux Shell
$actions = @('wait 20', "keys $shellKey", 'keys enter', 'wait 5')
foreach ($l in $lines) { $actions += "type $l"; $actions += 'keys enter'; $actions += 'wait 3' }
$actions += 'shot ' + (Join-Path (Get-LabStateDir) 'shots\truenas-bootstrap.png')
Invoke-Vnc 'truenas' $actions

Wait-LabSsh $target 600 'key login truenas_admin@TrueNAS'
Invoke-LabSsh $target 'hostname; cat /etc/version 2>/dev/null; echo; sudo -n zpool list; lsblk -d -o NAME,SIZE,MODEL'
Write-Ok "TrueNAS ready at $ip (web UI http://$ip, user truenas_admin)"
