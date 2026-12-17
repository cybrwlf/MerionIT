<#
.SYNOPSIS
    Checks this PC's clock against internet time and fixes it if it's off. Safe fleet-wide.

.DESCRIPTION
    Runs at the end of every Step2 (setup\Step2-Tweaks-Win11.bat / Win10.bat) and works over Kaseya
    as SYSTEM with nobody logged on. It always checks, whatever was or wasn't changed before it.

    Why it exists (2026-12-17, MRQ7530-LT601): the old basic10-11stuff.ps1 set RealTimeIsUniversal=1
    in the middle of setup. Windows reads that value only at boot, so the next boot came up 5 hours
    slow. w32time fixed it about 90 seconds later, but nothing in setup ever checked, and a clock
    that far off breaks Microsoft 365 sign-in and TLS while it lasts.

    What it checks, and how it reacts:
      clock offset      compared with the Date header of 3 big HTTPS sites (works where NTP/UDP 123
                        is blocked). Off by more than 2 minutes: w32tm /resync /force, then, if that
                        didn't work, set the time from the HTTPS reference. Read back afterwards.
      w32time           Disabled is fixed to Manual (Windows' default, trigger-started on network);
                        not running is started. No NTP source configured gets the same pool peers
                        as setup\updatePCtime.bat.
      boot-time jumps   clock corrections of a whole number of hours (within 2 min). One right after
                        the latest boot means the hardware clock is being read in the wrong format
                        now: ACTION NEEDED, nothing changed, see below. Older ones are just counted.
      RealTimeIsUniversal  reported, NEVER changed. Changing it in either direction makes the next
                        boot jump by the UTC offset (verified both ways on MRQ7530-LT601). If boot
                        jumps keep showing up, a human decides.
      time zone         not Eastern Standard Time is reported, not changed.

.PARAMETER ReportOnly
    Change nothing, just report.

.PARAMETER AddToReminder
    Add anything a human must act on to C:\MerionIT\setup\Manual-Steps-Reminder.txt (setup use).

.OUTPUTS
    Ends with one line:
    RESULT|<host>|offset=<s>|fixed=<none/resync/https>|w32time=<state>|rtu=<0/1>|bootjumps=<n>|issues=<n>|mode=<report/apply>|v=<version>
    Exit 2 if the clock is still off or anything needs a human, otherwise 0.
#>
param(
    [switch]$ReportOnly,
    [switch]$AddToReminder
)

$ScriptVersion = '2026-12-17.1'
$MaxOffsetSec  = 120
$ReferenceUrls = 'https://www.microsoft.com', 'https://www.google.com', 'https://www.cloudflare.com'

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$ReminderPath = "C:\MerionIT\setup\Manual-Steps-Reminder.txt"
function Add-ReminderIfMissing {
    param([string]$Line)
    if (-not (Test-Path $ReminderPath)) { return }
    if (Select-String -Path $ReminderPath -Pattern ([regex]::Escape($Line)) -Quiet) { return }
    $content = @(Get-Content -Path $ReminderPath)
    if ($content.Count -gt 0 -and $content[-1] -match '^=+$') {
        $newContent = $content[0..($content.Count - 2)] + $Line + $content[-1]
    } else {
        $newContent = $content + $Line
    }
    Set-Content -Path $ReminderPath -Value $newContent
}

# Offset in seconds (local minus reference, + means this PC is fast). Median of the sites that
# answered, so one odd server can't swing it. $null if none answered.
function Get-ClockOffset {
    $samples = foreach ($u in $ReferenceUrls) {
        try {
            $r = Invoke-WebRequest -Uri $u -Method Head -UseBasicParsing -TimeoutSec 15 -MaximumRedirection 0 -ErrorAction Stop
            $date = $r.Headers['Date']
        } catch {
            # A redirect still carries a Date header.
            $date = $null
            if ($_.Exception.Response) { $date = $_.Exception.Response.Headers['Date'] }
        }
        if ($date) {
            $ref = [DateTimeOffset]::Parse($date, [Globalization.CultureInfo]::InvariantCulture)
            ([DateTimeOffset]::UtcNow - $ref).TotalSeconds
        }
    }
    $samples = @($samples | Sort-Object)
    if (-not $samples) { return $null }
    return [math]::Round($samples[[int][math]::Floor($samples.Count / 2)], 0)
}

$issues = [System.Collections.Generic.List[string]]::new()
$acted  = [System.Collections.Generic.List[string]]::new()
$fixed  = 'none'

Write-Output "======================================="
Write-Output "Clock check ($env:COMPUTERNAME, v$ScriptVersion$(if ($ReportOnly) { ', report only' }))"
Write-Output "======================================="

# --- time zone ---------------------------------------------------------------------------
$tz = (Get-TimeZone).Id
Write-Output "  Time zone         : $tz"
if ($tz -ne 'Eastern Standard Time') { $issues.Add("time zone is $tz, not Eastern Standard Time - check it's intended") }

# --- RealTimeIsUniversal (report only, see header) ---------------------------------------
$rtu = [int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' -Name RealTimeIsUniversal -ErrorAction SilentlyContinue).RealTimeIsUniversal
Write-Output "  RealTimeIsUniversal: $rtu$(if ($rtu) { '  (legacy winutil tweak - left alone on purpose)' })"

# --- w32time -----------------------------------------------------------------------------
$svc = Get-Service w32time -ErrorAction SilentlyContinue
if (-not $svc) {
    $issues.Add('ACTION NEEDED: Windows Time service (w32time) is missing')
} else {
    if ($svc.StartType -eq 'Disabled') {
        if ($ReportOnly) { $issues.Add('w32time is Disabled') }
        else { Set-Service w32time -StartupType Manual; $acted.Add('w32time Disabled -> Manual') }
    }
    if ((Get-Service w32time).Status -ne 'Running') {
        if ($ReportOnly) { $issues.Add('w32time is not running') }
        else { Start-Service w32time -ErrorAction SilentlyContinue; $acted.Add('started w32time') }
    }
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' -ErrorAction SilentlyContinue
    if ($p.Type -eq 'NoSync' -or -not $p.NtpServer) {
        if ($ReportOnly) { $issues.Add("w32time has no time source (Type=$($p.Type))") }
        else {
            w32tm /config /syncfromflags:manual /manualpeerlist:"0.us.pool.ntp.org 1.us.pool.ntp.org 2.us.pool.ntp.org 3.us.pool.ntp.org" /update | Out-Null
            $acted.Add('configured NTP pool peers (same as setup\updatePCtime.bat)')
        }
    }
    $svc = Get-Service w32time
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' -ErrorAction SilentlyContinue
    Write-Output "  w32time           : $($svc.Status)/$($svc.StartType), Type=$($p.Type), NtpServer=$($p.NtpServer)"
}

# --- boot-time jumps (report only) --------------------------------------------------------
# Kernel-General 1 = system time changed. Properties[0] new time, [1] old time.
$jumps = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 1; StartTime = (Get-Date).AddDays(-14) } -ErrorAction SilentlyContinue |
    ForEach-Object {
        try {
            $d = ([datetime]$_.Properties[0].Value - [datetime]$_.Properties[1].Value).TotalMinutes
            $h = [math]::Round($d / 60)
            if ($h -ne 0 -and [math]::Abs($h) -le 14 -and [math]::Abs($d - $h * 60) -le 2) {
                [pscustomobject]@{ Time = $_.TimeCreated; Hours = $h }
            }
        } catch { }
    })
Write-Output "  Whole-hour jumps  : $($jumps.Count) in the last 14 days$(if ($jumps) { " (latest $($jumps[0].Time.ToString('yyyy-MM-dd HH:mm')), $($jumps[0].Hours) h)" })"
# Only the CURRENT state matters: a jump right after the latest boot means the hardware clock is
# being read in the wrong format now. Older jumps (one after any RealTimeIsUniversal change, or
# from someone fixing the time by hand) are history and only reported.
$lastBoot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
# Window starts AT boot: a fix made just before a restart is not a boot jump (seen while testing).
$bootJump = $jumps | Where-Object { $_.Time -gt $lastBoot -and $_.Time -le $lastBoot.AddMinutes(20) } | Select-Object -First 1
if ($bootJump) {
    $issues.Add("ACTION NEEDED: clock jumped $($bootJump.Hours) h right after the last boot ($($lastBoot.ToString('yyyy-MM-dd HH:mm')), RealTimeIsUniversal=$rtu) - hardware clock read in the wrong format at boot. Reboot once and rerun this: if it jumps again, ask before changing anything")
} elseif ($jumps) {
    Write-Output "    None after the last boot ($($lastBoot.ToString('yyyy-MM-dd HH:mm'))), so the clock is consistent now."
}

# --- offset: check, fix, read back --------------------------------------------------------
$offset = Get-ClockOffset
if ($null -eq $offset) {
    Write-Output "  Offset            : UNKNOWN (no HTTPS reference answered - no internet?)"
    $issues.Add('ACTION NEEDED: could not reach any time reference - check the clock by hand')
} else {
    Write-Output "  Offset            : $offset s ($(if ($offset -gt 0) { 'fast' } elseif ($offset -lt 0) { 'slow' } else { 'exact' }))"
    if ([math]::Abs($offset) -gt $MaxOffsetSec) {
        if ($ReportOnly) {
            $issues.Add("clock is off by $offset s")
        } else {
            Write-Output "  Off by more than $MaxOffsetSec s - resyncing..."
            w32tm /resync /force 2>&1 | ForEach-Object { Write-Output "    $_" }
            Start-Sleep -Seconds 5
            $offset = Get-ClockOffset
            if ($null -ne $offset -and [math]::Abs($offset) -le $MaxOffsetSec) {
                $fixed = 'resync'
            } elseif ($null -ne $offset) {
                # NTP didn't do it (blocked, or w32time not ready). Set it from the HTTPS reference.
                Write-Output "  Resync didn't fix it ($offset s) - setting the time from the HTTPS reference..."
                Set-Date -Adjust ([timespan]::FromSeconds(-$offset)) | Out-Null
                Start-Sleep -Seconds 2
                $offset = Get-ClockOffset
                if ($null -ne $offset -and [math]::Abs($offset) -le $MaxOffsetSec) { $fixed = 'https' }
            }
            $acted.Add("clock corrected by $fixed, offset now $offset s")
            Write-Output "  Offset after fix  : $offset s"
            if ($fixed -eq 'none') { $issues.Add("ACTION NEEDED: clock still off by $offset s after resync and manual set") }
        }
    }
}

# --- report -------------------------------------------------------------------------------
Write-Output "  Changes           : $(if ($acted.Count) { $acted -join '; ' } else { 'none' })"
if ($issues.Count) { $issues | ForEach-Object { Write-Output "  * $_" } } else { Write-Output "  Clock OK." }

if ($AddToReminder) {
    foreach ($i in ($issues | Where-Object { $_ -match '^ACTION NEEDED' -or $ReportOnly })) {
        Add-ReminderIfMissing "[ ] Clock check: $i"
    }
}

$w32 = if ($svc) { "$($svc.Status)/$($svc.StartType)" } else { 'missing' }
Write-Output ("RESULT|{0}|offset={1}|fixed={2}|w32time={3}|rtu={4}|bootjumps={5}|issues={6}|mode={7}|v={8}" -f `
    $env:COMPUTERNAME, $(if ($null -eq $offset) { 'unknown' } else { $offset }), $fixed, $w32, $rtu, $jumps.Count,
    $issues.Count, $(if ($ReportOnly) { 'report' } else { 'apply' }), $ScriptVersion)
Write-Output "======================================="

$stillOff = ($null -eq $offset) -or ([math]::Abs($offset) -gt $MaxOffsetSec)
if ($stillOff -or ($issues | Where-Object { $_ -match '^ACTION NEEDED' })) { exit 2 }
exit 0
