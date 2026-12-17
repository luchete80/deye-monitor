[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $SshTarget,

    [ValidateRange(1, 65535)]
    [int] $LocalPort = 5000
)

$ErrorActionPreference = 'Stop'

if ($SshTarget -notmatch '^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$') {
    throw 'SshTarget must be in user@host form (for example monitor@192.168.1.20).'
}

$ssh = Get-Command ssh -ErrorAction SilentlyContinue
if (-not $ssh) { throw 'OpenSSH client (ssh) was not found on PATH.' }

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $LocalPort)
try {
    $listener.Start()
    $listener.Stop()
} catch {
    $listener.Stop()
    throw "Local port $LocalPort is unavailable. Choose another -LocalPort, or stop the process using it."
}

Write-Host "Forwarding http://127.0.0.1:$LocalPort/ to the Raspberry Pi at $SshTarget (remote port 5000)."
Write-Host 'Keep this window open; press Ctrl+C to close the tunnel.'
& $ssh.Source -N -T -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -L "127.0.0.1:${LocalPort}:127.0.0.1:5000" -- $SshTarget
exit $LASTEXITCODE
