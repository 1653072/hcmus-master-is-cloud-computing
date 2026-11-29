<#
.SYNOPSIS
  SSH from the Windows VM (SSH client) to the Linux VM (SSH server).
.DESCRIPTION
  1. Shows the Linux server's host key fingerprint (ssh-keyscan).
  2. Creates an ed25519 key pair for the current Windows user if there is none.
  3. With -CopyKey: installs the public key on the Linux VM (asks for the password once),
     so later logins are key-based.
  4. Runs a few commands over SSH as proof (hostname, user, IP, OS), or opens an
     interactive shell with -Interactive.
.EXAMPLE
  .\05-ssh-to-linux.ps1 -CopyKey
  .\05-ssh-to-linux.ps1 -Interactive
#>
param(
    [string]$User,
    [string]$Server,
    [switch]$CopyKey,
    [switch]$Interactive
)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
$cfg = Read-LabConfig
if (-not $User)   { $User = $cfg.LINUX_USER }
if (-not $Server) { $Server = $cfg.LINUX_IP }
$target = "$User@$Server"

Write-Step "SSH server $Server`:22"
if (-not (Test-TcpPort $Server 22)) { throw "Port 22 on $Server is closed: run 05-setup-linux-vm.sh on the Linux VM first." }
Write-Ok 'port 22 open'
cmd /c "ssh-keyscan -t ed25519 $Server 2>nul | ssh-keygen -lf - 2>nul"

$key = Join-Path $env:USERPROFILE '.ssh\id_ed25519'
if (-not (Test-Path $key)) {
    Write-Step 'Creating key pair for this Windows user'
    New-Item -ItemType Directory -Force (Split-Path $key) | Out-Null
    # Empty passphrase (lab convenience). cmd.exe passes "" as an empty argument on
    # both Windows PowerShell 5.1 and PowerShell 7.
    & cmd.exe /c "ssh-keygen -q -t ed25519 -f `"$key`" -N `"`" -C $env:USERNAME@$env:COMPUTERNAME"
    if ($LASTEXITCODE -ne 0) { throw 'ssh-keygen failed' }
}
Write-Ok "key $key"

if ($CopyKey) {
    Write-Step "Installing the public key on $target (enter the Linux password once)"
    $pub = (Get-Content "$key.pub" -Raw).Trim()
    $remote = "umask 077; mkdir -p ~/.ssh; grep -qxF '$pub' ~/.ssh/authorized_keys 2>/dev/null || echo '$pub' >> ~/.ssh/authorized_keys"
    & ssh -o StrictHostKeyChecking=accept-new $target $remote
    if ($LASTEXITCODE -ne 0) { throw 'could not install the key' }
    Write-Ok 'public key added to ~/.ssh/authorized_keys'
}

if ($Interactive) {
    & ssh -o StrictHostKeyChecking=accept-new $target
    return
}

Write-Step "Running commands on $target over SSH"
# No double quotes in $cmd: Windows PowerShell 5.1 does not escape them for native programs.
$cmd = 'echo --- connected over SSH ---; echo server: $(hostname); echo user: $(whoami); ' +
       'echo client: ${SSH_CLIENT%% *}; echo ip: $(hostname -I); ' +
       '. /etc/os-release; echo os: $PRETTY_NAME; uptime'
& ssh -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR $target $cmd
if ($LASTEXITCODE -ne 0) { throw "ssh exited with $LASTEXITCODE" }
Write-Ok "SSH from $env:COMPUTERNAME (Windows, client) to $Server (Linux, server) works"
