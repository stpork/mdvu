# Invoke over SSH. The named account must already have an interactive desktop session.
param([string]$User = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name, [string]$Exe = "dist/windows/mdvu.exe")
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Runner = Join-Path $PSScriptRoot 'test-windows-system.ps1'
$Name = 'MDVu-Test-' + [Guid]::NewGuid().ToString('N')
$Action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -File `"$Runner`" -Exe `"$Exe`"" -WorkingDirectory $Root
$Principal = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Limited
$Settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
try {
    Register-ScheduledTask -TaskName $Name -Action $Action -Principal $Principal -Settings $Settings | Out-Null
    # Task Scheduler and the SSH session can report different wall-clock times.
    # This task is unique, so any change in its last run belongs to this invocation.
    $PreviousRun = (Get-ScheduledTaskInfo $Name).LastRunTime
    $Watch = [Diagnostics.Stopwatch]::StartNew()
    Start-ScheduledTask $Name
    do {
        Start-Sleep -Seconds 2
        $State = (Get-ScheduledTask $Name).State
        $Info = Get-ScheduledTaskInfo $Name
        $Finished = $State -eq 'Ready' -and $Info.LastRunTime -ne $PreviousRun
    } while (-not $Finished -and $Watch.Elapsed.TotalMinutes -lt 15)
    if (-not $Finished) { Stop-ScheduledTask $Name; throw 'Interactive test timed out' }
    if ($Info.LastTaskResult -ne 0) { throw "Interactive test failed: $($Info.LastTaskResult). Inspect test-results/windows/run.log" }
} finally { Unregister-ScheduledTask $Name -Confirm:$false -ErrorAction SilentlyContinue }
