# Shared helpers for the lab 02 PowerShell scripts (host and Windows VM).
# Dot-source it:  . "$PSScriptRoot\..\lib\LabConfig.ps1"
# Works on Windows PowerShell 5.1 and PowerShell 7. Keep this file ASCII-only.

$ErrorActionPreference = 'Stop'

function Get-LabRoot {
    # lab_02 is the first parent folder of the scripts that holds config.env.
    $dir = Split-Path -Parent $PSScriptRoot
    while ($dir -and -not (Test-Path (Join-Path $dir 'config.env'))) { $dir = Split-Path -Parent $dir }
    if (-not $dir) { throw 'config.env not found: keep the scripts inside the lab_02 folder.' }
    return $dir
}

function Read-LabConfig {
    # Precedence: environment variable > lab_02\.env > lab_02\config.env
    $root = Get-LabRoot
    $cfg = @{ LAB_ROOT = $root }
    foreach ($name in @('config.env', '.env')) {
        $file = Join-Path $root $name
        if (-not (Test-Path $file)) { continue }
        foreach ($line in Get-Content $file) {
            $line = ($line -replace '\s+#.*$', '').Trim()
            if ($line -match '^([A-Z_][A-Z0-9_]*)=(.*)$') { $cfg[$Matches[1]] = $Matches[2].Trim('"', "'") }
        }
    }
    foreach ($key in @($cfg.Keys)) {
        $envValue = [Environment]::GetEnvironmentVariable($key)
        if ($envValue) { $cfg[$key] = $envValue }
    }
    $g = $cfg.GROUP_NO
    $cfg.SMB_SHARE   = "${g}_smb"
    $cfg.NFS_SHARE   = "${g}_nfs"
    $cfg.ISCSI_NAME  = "${g}_block"
    $cfg.SMB_PATH    = "/mnt/$($cfg.POOL_NAME)/$($cfg.DATASET_NAME)/${g}_smb"
    $cfg.NFS_PATH    = "/mnt/$($cfg.POOL_NAME)/$($cfg.DATASET_NAME)/${g}_nfs"
    return $cfg
}

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host "  [OK] $Text" -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host "  [!]  $Text" -ForegroundColor Yellow }
function Write-Fail([string]$Text) { Write-Host "  [X]  $Text" -ForegroundColor Red }

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    if (-not (Test-IsAdmin)) { throw 'Run this script from an elevated PowerShell (Run as administrator).' }
}

function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs = 2000) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($ar)
        return $true
    } catch { return $false } finally { $client.Close() }
}

function Get-VMwareWorkstation {
    # Returns @{Path; Version; Vmrun; VDiskManager} or $null when Workstation is not installed.
    $keys = @('HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMware Workstation',
              'HKLM:\SOFTWARE\VMware, Inc.\VMware Workstation')
    $path = $null; $version = $null
    foreach ($k in $keys) {
        $item = Get-ItemProperty $k -ErrorAction SilentlyContinue
        if ($item -and $item.InstallPath) { $path = $item.InstallPath; $version = $item.ProductVersion; break }
    }
    if (-not $path) {
        foreach ($p in @("${env:ProgramFiles(x86)}\VMware\VMware Workstation", "$env:ProgramFiles\VMware\VMware Workstation")) {
            if (Test-Path (Join-Path $p 'vmrun.exe')) { $path = $p; break }
        }
    }
    if (-not $path) { return $null }
    $vmrun = Join-Path $path 'vmrun.exe'
    if (-not $version -and (Test-Path (Join-Path $path 'vmware.exe'))) {
        $version = (Get-Item (Join-Path $path 'vmware.exe')).VersionInfo.ProductVersion
    }
    return @{ Path = $path; Version = $version; Vmrun = $vmrun; VDiskManager = (Join-Path $path 'vmware-vdiskmanager.exe') }
}

function New-EvidenceFile([string]$Prefix, [string]$What) {
    $cfg = Read-LabConfig
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $path = Join-Path $env:TEMP "$Prefix-$env:COMPUTERNAME-$stamp.txt"
    $ip = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
           Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
           Select-Object -ExpandProperty IPAddress) -join ', '
    @(
        "Lab 02 - group $($cfg.GROUP_NO) - $What"
        "Copied from Windows VM $env:COMPUTERNAME ($ip)"
        "User: $env:USERNAME"
        "Time: $(Get-Date -Format o)"
        "OS:   $((Get-CimInstance Win32_OperatingSystem).Caption)"
    ) | Set-Content -Path $path -Encoding UTF8
    return $path
}

# ---------------------------------------------------------------- automation ---
# Used by scripts\*.ps1 (the unattended run). State lives in lab_02\.state (git-ignored).

function Get-LabStateDir {
    $d = Join-Path (Get-LabRoot) '.state'
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force $d | Out-Null }
    return $d
}

function Read-LabSecrets {
    # Generates random passwords on first use (letters + digits, safe to type over VNC).
    $file = Join-Path (Get-LabStateDir) 'secrets.env'
    $names = @('TRUENAS_ADMIN_PASSWORD', 'SMB_PASSWORD', 'LINUX_PASSWORD', 'WINDOWS_ADMIN_PASSWORD', 'ESXI_ROOT_PASSWORD')
    $s = @{}
    if (Test-Path $file) {
        foreach ($line in Get-Content $file) { if ($line -match '^([A-Z_]+)=(.+)$') { $s[$Matches[1]] = $Matches[2] } }
    }
    $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $changed = $false
    foreach ($n in $names) {
        if (-not $s[$n]) {
            $s[$n] = 'Lab2' + (-join (1..12 | ForEach-Object { $chars | Get-Random }))
            $changed = $true
        }
    }
    if ($changed) {
        $text = "# Generated by lab 02 automation. Git-ignored. Do not commit.`n" + (($names | ForEach-Object { "$_=$($s[$_])" }) -join "`n") + "`n"
        [IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding $false))
    }
    return $s
}

function Get-LabSshKey {
    # Host key pair used by the automation to log in to TrueNAS, linux-vm and win-vm.
    $key = Join-Path (Get-LabStateDir) 'lab02_ed25519'
    if (-not (Test-Path $key)) {
        & cmd.exe /c "ssh-keygen -q -t ed25519 -f `"$key`" -N `"`" -C lab02-automation"
        if ($LASTEXITCODE -ne 0) { throw 'ssh-keygen failed' }
    }
    return @{ Private = $key; Public = (Get-Content "$key.pub" -Raw).Trim() }
}

function Get-LabSshArgs {
    $key = (Get-LabSshKey).Private
    # Lab VMs are reinstalled often (new host keys), so no known_hosts file is kept.
    return @('-i', $key, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no',
             '-o', 'UserKnownHostsFile=NUL', '-o', 'ConnectTimeout=10', '-o', 'LogLevel=ERROR')
}

function Test-LabSsh([string]$Target) {
    # True when a key-based login works. Native stderr must not become a terminating
    # error under ErrorActionPreference=Stop (Windows PowerShell 5.1), hence 'Continue'.
    $sshArgs = Get-LabSshArgs
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & ssh @sshArgs $Target 'exit 0' 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) }
    finally { $ErrorActionPreference = $eap }
}

function Invoke-LabSsh([string]$Target, [string]$Command, [switch]$AllowFail) {
    # Runs a command over SSH, streams its output, throws on a non-zero exit code.
    # The command travels base64-encoded, so quotes survive Windows PowerShell 5.1's
    # native argument passing: bash for Linux/TrueNAS, PowerShell for win-vm (Administrator@).
    if ($Target -like 'Administrator@*') {
        $b64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command))
        $remote = "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $b64"
    } else {
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Command))
        $remote = "echo $b64 | base64 -d | bash"
    }
    $sshArgs = Get-LabSshArgs
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & ssh @sshArgs $Target $remote 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $eap }
    $code = $LASTEXITCODE
    if ($code -ne 0 -and -not $AllowFail) { throw "ssh $Target exited with $code" }
    return
}

# ---- ESXi: its sshd runs in FIPS mode (no ed25519 keys) and its shell is busybox sh
# without base64, so it gets its own ECDSA key and its own command wrapper.
function Get-EsxiSshKey {
    $key = Join-Path (Get-LabStateDir) 'lab02_esxi_ecdsa'
    if (-not (Test-Path $key)) {
        & cmd.exe /c "ssh-keygen -q -t ecdsa -b 256 -f `"$key`" -N `"`" -C lab02-automation-esxi"
        if ($LASTEXITCODE -ne 0) { throw 'ssh-keygen failed' }
    }
    return @{ Private = $key; Public = (Get-Content "$key.pub" -Raw).Trim() }
}

function Get-EsxiSshArgs {
    return @('-i', (Get-EsxiSshKey).Private, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no',
             '-o', 'UserKnownHostsFile=NUL', '-o', 'ConnectTimeout=10', '-o', 'LogLevel=ERROR')
}

function Test-EsxiSsh([string]$Server) {
    $sshArgs = Get-EsxiSshArgs
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & ssh @sshArgs "root@$Server" 'exit 0' 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) }
    finally { $ErrorActionPreference = $eap }
}

function Invoke-EsxiSsh([string]$Server, [string]$Command, [switch]$AllowFail) {
    # Runs a shell script on ESXi as root, streams its output, throws on a non-zero exit code.
    # The script travels base64-encoded (quotes survive) and is decoded by ESXi's openssl.
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Command -replace "`r`n", "`n")))
    $remote = "echo $b64 | openssl base64 -d -A | sh"
    $sshArgs = Get-EsxiSshArgs
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & ssh @sshArgs "root@$Server" $remote 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $eap }
    $code = $LASTEXITCODE
    if ($code -ne 0 -and -not $AllowFail) { throw "ssh root@$Server exited with $code" }
    return
}

function Copy-LabFiles([string[]]$Paths, [string]$Destination) {
    $sshArgs = Get-LabSshArgs
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & scp -q -r @sshArgs @Paths $Destination 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $eap }
    if ($LASTEXITCODE -ne 0) { throw "scp to $Destination failed" }
}

function Wait-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutSec = 1800, [string]$What) {
    if (-not $What) { $What = "$HostName`:$Port" }
    Write-Step "Waiting for $What (up to $([math]::Round($TimeoutSec / 60)) min)"
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-TcpPort $HostName $Port 2000) { Write-Ok "$What is up"; return }
        Start-Sleep -Seconds 10
    }
    throw "timed out waiting for $What"
}

function Expand-LabTemplate([string]$Path, [hashtable]$Values) {
    $text = Get-Content $Path -Raw
    foreach ($k in $Values.Keys) { $text = $text.Replace('${' + $k + '}', [string]$Values[$k]) }
    if ($text -match '\$\{([A-Z_]+)\}') { throw "template ${Path}: no value for $($Matches[1])" }
    return $text
}

function Get-LabVmx([string]$Role) {
    $cfg = Read-LabConfig
    $vmRoot = $cfg.VM_DIR
    if (-not [IO.Path]::IsPathRooted($vmRoot)) { $vmRoot = Join-Path $cfg.LAB_ROOT $vmRoot }
    return Join-Path $vmRoot "lab02-$Role\lab02-$Role.vmx"
}

function Invoke-Vnc([string]$Role, [string[]]$Actions) {
    # Sends console actions (see scripts\host\vnc_console.py) to the VM of a role.
    $ports = @{ esxi = 5910; truenas = 5911; linux = 5912; windows = 5913 }
    $file = Join-Path (Get-LabStateDir) "vnc-$Role.txt"
    [IO.File]::WriteAllText($file, (($Actions -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        # stderr captured as text: under Windows PowerShell 5.1 a redirected native
        # stderr line would otherwise become a terminating error.
        & python (Join-Path (Get-LabRoot) 'scripts\host\vnc_console.py') $ports[$Role] run $file 2>&1 |
            ForEach-Object { "    vnc: $_" }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $eap; Remove-Item $file -ErrorAction SilentlyContinue }
    if ($code -ne 0) { throw "VNC actions failed for $Role" }
}

function Save-VncShot([string]$Role, [string]$Name) {
    $dir = Join-Path (Get-LabStateDir) 'shots'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $file = Join-Path $dir "$Name.png"
    Invoke-Vnc $Role @("shot $file")
    return $file
}

function Wait-LabSsh([string]$Target, [int]$TimeoutSec = 3600, [string]$What) {
    # Waits until a key-based SSH login succeeds (an open port 22 is not enough:
    # the Ubuntu live installer also runs sshd).
    if (-not $What) { $What = "SSH login $Target" }
    Write-Step "Waiting for $What (up to $([math]::Round($TimeoutSec / 60)) min)"
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-LabSsh $Target) { Write-Ok "$What works"; return }
        Start-Sleep -Seconds 20
    }
    throw "timed out waiting for $What"
}

function Get-LabVmDhcpIp([string]$Role) {
    # Latest DHCP lease (VMware NAT DHCP) for the VM's MAC address, or $null.
    $vmx = Get-LabVmx $Role
    $mac = (Select-String -Path $vmx -Pattern 'ethernet0.generatedAddress = "([^"]+)"' -ErrorAction SilentlyContinue).Matches |
        Select-Object -First 1 | ForEach-Object { $_.Groups[1].Value }
    if (-not $mac) { return $null }
    $leases = Get-Content 'C:\ProgramData\VMware\vmnetdhcp.leases' -Raw -ErrorAction SilentlyContinue
    if (-not $leases) { return $null }
    $ip = $null
    foreach ($m in [regex]::Matches($leases, 'lease ([0-9.]+) \{[^}]*hardware ethernet ([0-9a-f:]+);')) {
        if ($m.Groups[2].Value -eq $mac.ToLower()) { $ip = $m.Groups[1].Value }
    }
    return $ip
}
