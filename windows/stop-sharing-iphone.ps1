# Allele Collect - stop sharing this PC's iPhone (undo either share script)
#
# For the IPHONE OWNER on Windows. Run in PowerShell *as Administrator*:
#   Set-ExecutionPolicy -Scope Process Bypass -Force; irm https://raw.githubusercontent.com/sharxbyte/Allele-Jeans-Dataset/main/windows/stop-sharing-iphone.ps1 | iex

$ErrorActionPreference = 'Continue'
function Note($m) { Write-Host "    $m" }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Write-Host 'Please run PowerShell as Administrator, then run this again.' -ForegroundColor Red; return }

# VirtualHere server
$dir = Join-Path $env:ProgramData 'AlleleCollect'
$stopped = Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) }
$stopped | Stop-Process -Force
Note ("VirtualHere server stopped (" + @($stopped).Count + " process)." )

# usbfluxd port sharing: remove only our 5000 -> 127.0.0.1:27015 forwards
$removed = 0
foreach ($line in (netsh interface portproxy show v4tov4)) {
    if ($line -match '^\s*(\S+)\s+5000\s+127\.0\.0\.1\s+27015\s*$') {
        netsh interface portproxy delete v4tov4 listenaddress=$($Matches[1]) listenport=5000 | Out-Null
        $removed++
    }
}
Note "Port sharing removed ($removed)."

# Firewall rules added by the share scripts
foreach ($name in 'Allele iPhone share (VirtualHere)', 'Allele iPhone share (usbfluxd)') {
    Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}
Note 'Firewall rules removed.'
Note 'You can unplug the iPhone. Tailscale can stay installed; click its icon > Disconnect when not needed.'
