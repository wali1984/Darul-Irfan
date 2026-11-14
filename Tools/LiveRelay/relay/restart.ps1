# Restarts the relay (and its YouTube encoder).
# Never kills Paltalk (a Paltalk restart may need a manual sign-in), and
# only the relay's own processes: the pythonw running relay_agent.py and
# the ffmpeg it started - never every pythonw or ffmpeg on the machine,
# which would take a picker replay or the owner's own encoder with them.
#   -DryRun   only say what would be stopped
#   -NoStart  stop the relay without starting the scheduled task again
#   -Force    restart even while a Zikr is live
#
# Refuses while a Zikr is live: the newest [health] line in relay.log says
# platform=live. A restart mid-Zikr rejoins the room, toggles its speaker,
# takes YouTube off air for about 20 s and splits the recording (9 November:
# three restarts in one Tahajjud; the 1st-3rd Latifa were lost). Deploy
# between sessions, or pass -Force when the relay itself is the problem.
param([switch]$DryRun, [switch]$NoStart, [switch]$Force)

$relays = @(Get-CimInstance Win32_Process -Filter "Name = 'pythonw.exe' OR Name = 'python.exe'" |
    Where-Object { $_.CommandLine -like '*relay_agent.py*' })

$log = Join-Path $PSScriptRoot 'relay.log'
if (-not (Test-Path $log)) { $log = 'C:\DarulIrfanRelay\relay.log' }
if ($relays.Count -gt 0 -and -not $Force -and (Test-Path $log)) {
    # A health line is written every minute while the relay is in the room or
    # a Zikr is live, and none after the room closes - so the last one of a
    # session says platform=live for ever after. Only a health line of the
    # last 3 minutes, by its own time stamp, says anything about now (the
    # log's file time does not: join tries are logged all day).
    $health = Get-Content $log -Tail 2000 -Encoding UTF8 | Where-Object { $_ -match '\[health\]' } | Select-Object -Last 1
    $fresh = $false
    if ($health -and $health -match '^(\d{2}):(\d{2}):(\d{2}) ') {
        $now = Get-Date
        $stamp = $now.Date.AddHours([int]$Matches[1]).AddMinutes([int]$Matches[2]).AddSeconds([int]$Matches[3])
        if ($stamp -gt $now.AddMinutes(1)) { $stamp = $stamp.AddDays(-1) }  # written before midnight
        $fresh = ($now - $stamp).TotalMinutes -le 3
    }
    if ($fresh -and $health -match 'platform=live') {
        Write-Output "refused: a Zikr is live (newest health line: $health)"
        Write-Output "restart between sessions, or run again with -Force"
        exit 1
    }
}

foreach ($relay in $relays) {
    # Its ffmpeg first, while the parent is still there to match it by.
    $encoders = @(Get-CimInstance Win32_Process -Filter "Name = 'ffmpeg.exe' AND ParentProcessId = $($relay.ProcessId)")
    foreach ($encoder in $encoders) {
        Write-Output "stopping ffmpeg $($encoder.ProcessId) (started by relay $($relay.ProcessId))"
        if (-not $DryRun) { Stop-Process -Id $encoder.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    Write-Output "stopping relay $($relay.ProcessId): $($relay.CommandLine)"
    if (-not $DryRun) { Stop-Process -Id $relay.ProcessId -Force -ErrorAction SilentlyContinue }
}
if ($relays.Count -eq 0) { Write-Output "no relay process is running" }
if ($DryRun -or $NoStart) { return }
Start-Sleep 3
Start-ScheduledTask -TaskName "Darul Irfan Relay"
Start-Sleep 30
Get-Content $log -Tail 10
