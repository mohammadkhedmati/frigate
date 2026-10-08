# Management command for Mehrsunai NVR on Windows.
param([string]$Cmd = '', [string]$Arg = '')
$ErrorActionPreference = 'Stop'
Set-Location 'C:\Mehrsunai'

switch ($Cmd) {
    'status'  { docker compose ps }
    'logs'    { docker compose logs -f --tail 200 $(if ($Arg) { $Arg } else { 'mehrsunai' }) }
    { $_ -in 'start', 'stop', 'restart' } { docker compose $Cmd }
    'password' { cmd /c "docker logs mehrsunai 2>&1" | Select-String -Pattern 'password' -SimpleMatch | Select-Object -Last 1 }
    'backup' {
        $out = if ($Arg) { $Arg } else { "$HOME\mehrsunai-backup-$(Get-Date -Format yyyyMMdd).zip" }
        Compress-Archive -Path 'C:\Mehrsunai\config', 'C:\Mehrsunai\.env' -DestinationPath $out -Force
        Write-Host "Backup (config only, not recordings): $out"
    }
    'update' {
        if (-not $Arg -or -not (Test-Path $Arg)) { Write-Host 'usage: mehrsunai update <extracted-new-bundle-folder>'; exit 1 }
        & powershell -ExecutionPolicy Bypass -File (Join-Path $Arg 'install.ps1')
    }
    'uninstall' {
        $a = Read-Host 'Remove containers? Config and recordings are kept. [y/N]'
        if ($a -eq 'y') { docker compose down }
    }
    default { Write-Host 'usage: mehrsunai status|logs|start|stop|restart|password|backup|update|uninstall'; exit 1 }
}
