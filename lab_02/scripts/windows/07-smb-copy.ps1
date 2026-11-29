<#
.SYNOPSIS
  Map the group's SMB share on TrueNAS and copy a file into it (run on the Windows VM).
.EXAMPLE
  .\07-smb-copy.ps1                     # copies a generated evidence file (asks the password)
  .\07-smb-copy.ps1 -File C:\path\x.pdf # copies your own file
#>
param(
    [string]$File,
    [string]$Drive = 'S:',
    [string]$User,
    [string]$Password      # non-interactive runs (scripts\steps); otherwise asked
)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
$cfg = Read-LabConfig
if (-not $User) { $User = $cfg.SMB_USER }
$unc = "\\$($cfg.TRUENAS_IP)\$($cfg.SMB_SHARE)"

Write-Step "SMB share $unc (TrueNAS path $($cfg.SMB_PATH))"
if (-not (Test-TcpPort $cfg.TRUENAS_IP 445)) { throw "SMB port 445 on $($cfg.TRUENAS_IP) is closed: is the SMB service running?" }

# A mapping left from before a reboot shows as Unavailable/Disconnected: drop it and map again.
$old = Get-SmbMapping -LocalPath $Drive -ErrorAction SilentlyContinue
if ($old -and $old.Status -ne 'OK') {
    try { Remove-SmbMapping -LocalPath $Drive -Force -UpdateProfile -ErrorAction Stop } catch { Write-Warn "remove ${Drive}: $_" }
    $old = $null
}
if (-not $old) {
    if (-not $Password) {
        $cred = Get-Credential -UserName $User -Message "Password of TrueNAS SMB user $User"
        $Password = $cred.GetNetworkCredential().Password
    }
    # Persistent only for interactive use; an SSH session has no profile to restore it to.
    New-SmbMapping -LocalPath $Drive -RemotePath $unc -UserName $User -Password $Password `
        -Persistent ([Environment]::UserInteractive -and -not $env:SSH_CLIENT) | Out-Null
}
Get-SmbMapping -LocalPath $Drive | Format-Table LocalPath, RemotePath, Status -AutoSize
Get-SmbConnection -ServerName $cfg.TRUENAS_IP -ErrorAction SilentlyContinue |
    Format-Table ServerName, ShareName, UserName, Dialect -AutoSize

if (-not $File) { $File = New-EvidenceFile 'from-windows' 'SMB share' }
Write-Step "Copying $File"
Copy-Item -Path $File -Destination "$Drive\" -Force
Get-ChildItem "$Drive\" | Format-Table Name, Length, LastWriteTime -AutoSize
Write-Ok "file is on TrueNAS at $($cfg.SMB_PATH)/$(Split-Path $File -Leaf)"
