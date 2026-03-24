#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Analyzes boot health from Event Viewer. Run after every boot.
.DESCRIPTION
    Checks for WHEA errors, unexpected shutdowns, safe mode boots,
    boot duration, and memory-related events. Appends to a running
    history log for tracking stability across BIOS changes.
#>

param(
    [string]$OutputDir = "$PSScriptRoot\..\logs"
)

$ErrorActionPreference = 'Continue'
$timestamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$historyPath = Join-Path $OutputDir "boot-history.txt"
$detailPath = Join-Path $OutputDir "boot-detail_$timestamp.txt"

if (!(Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }

function Write-Both($msg, $color = 'White') {
    Write-Host $msg -ForegroundColor $color
    $script:detail += $msg
}

$script:detail = @()
$entry = @()

$bootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
$uptime = (Get-Date) - $bootTime

Write-Both "Boot Health Check - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" Cyan
Write-Both "Last boot: $($bootTime.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Both "Uptime:    $([math]::Round($uptime.TotalHours, 1)) hours"
Write-Both ""

$issues = 0

# 1. Check current memory speed
Write-Both "--- Memory Status ---" Yellow
$dimm = Get-WmiObject Win32_PhysicalMemory | Select-Object -First 1
$speed = $dimm.ConfiguredClockSpeed
$rated = $dimm.Speed
Write-Both "  Current speed: $speed MHz (rated: $rated MHz)"
if ($speed -lt $rated) {
    Write-Both "  NOTE: Running below rated speed (EXPO/XMP may be off or failed)" Yellow
} elseif ($speed -eq $rated) {
    Write-Both "  Profile appears active (running at rated speed)" Green
} else {
    Write-Both "  Running ABOVE rated speed (manual OC)" Yellow
}
$entry += "Speed=${speed}MHz"
Write-Both ""

# 2. WHEA errors since boot
Write-Both "--- WHEA Errors (since boot) ---" Yellow
$whea = Get-WinEvent -FilterHashtable @{
    LogName = 'System'
    ProviderName = 'Microsoft-Windows-WHEA-Logger'
    StartTime = $bootTime
} -ErrorAction SilentlyContinue

if ($whea) {
    $issues += $whea.Count
    Write-Both "  FOUND $($whea.Count) WHEA errors since boot!" Red
    foreach ($evt in $whea | Select-Object -First 10) {
        Write-Both "    [$($evt.TimeCreated.ToString('HH:mm:ss'))] ID:$($evt.Id) - $($evt.Message.Substring(0, [Math]::Min(120, $evt.Message.Length)))" Red
    }
    $entry += "WHEA=$($whea.Count)"
} else {
    Write-Both "  No WHEA errors since boot" Green
    $entry += "WHEA=0"
}
Write-Both ""

# 3. Unexpected shutdowns (last 7 days)
Write-Both "--- Unexpected Shutdowns (last 7 days) ---" Yellow
$weekAgo = (Get-Date).AddDays(-7)
$crashes = Get-WinEvent -FilterHashtable @{
    LogName = 'System'
    ProviderName = 'Microsoft-Windows-Kernel-Power'
    Id = 41
    StartTime = $weekAgo
} -ErrorAction SilentlyContinue

if ($crashes) {
    Write-Both "  Found $($crashes.Count) unexpected shutdowns:" Red
    foreach ($c in $crashes) {
        $bugcheck = ($c.Properties[0]).Value
        Write-Both "    $($c.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) BugcheckCode=$bugcheck" Red
    }
    $issues += $crashes.Count
    $entry += "Crashes=$($crashes.Count)"
} else {
    Write-Both "  None" Green
    $entry += "Crashes=0"
}
Write-Both ""

# 4. Safe mode boots
Write-Both "--- Safe Mode Boots (last 7 days) ---" Yellow
# Check for boot configuration showing safeboot
$safeMode = $false
try {
    $bootConfig = bcdedit /enum "{current}" 2>$null
    if ($bootConfig -match 'safeboot') {
        $safeMode = $true
        Write-Both "  CURRENTLY IN SAFE MODE" Red
        $issues++
    }
} catch {}

$safeboots = Get-WinEvent -FilterHashtable @{
    LogName = 'System'
    Id = 12295
    StartTime = $weekAgo
} -ErrorAction SilentlyContinue

$safebootAlt = Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'Application Error'
    StartTime = $weekAgo
} -MaxEvents 100 -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'safe mode' }

if ($safeboots -or $safebootAlt) {
    $count = ($safeboots | Measure-Object).Count + ($safebootAlt | Measure-Object).Count
    Write-Both "  Found $count safe mode related events" Yellow
    $entry += "SafeMode=$count"
} else {
    Write-Both "  None detected" Green
    $entry += "SafeMode=0"
}
Write-Both ""

# 5. Memory-related BSODs / bugchecks
Write-Both "--- Memory Bugchecks (last 7 days) ---" Yellow
$bugchecks = Get-WinEvent -FilterHashtable @{
    LogName = 'System'
    ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'
    StartTime = $weekAgo
} -ErrorAction SilentlyContinue

if ($bugchecks) {
    Write-Both "  Found $($bugchecks.Count) system error reports:" Yellow
    foreach ($b in $bugchecks | Select-Object -First 5) {
        Write-Both "    $($b.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) - $($b.Message.Substring(0, [Math]::Min(120, $b.Message.Length)))" Yellow
    }
    $issues += $bugchecks.Count
} else {
    Write-Both "  None" Green
}
Write-Both ""

# 6. Boot duration estimate
Write-Both "--- Boot Timing ---" Yellow
$bootStart = Get-WinEvent -FilterHashtable @{LogName='System'; Id=12} -MaxEvents 1 -ErrorAction SilentlyContinue
$bootReady = Get-WinEvent -FilterHashtable @{
    LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'
    Id = 100
} -MaxEvents 1 -ErrorAction SilentlyContinue

if ($bootReady) {
    $bootMs = ($bootReady.Properties[1]).Value
    $bootSec = [math]::Round($bootMs / 1000, 1)
    Write-Both "  Boot duration: ${bootSec}s ($bootMs ms)"
    $entry += "BootTime=${bootSec}s"

    if ($bootSec -gt 120) {
        Write-Both "  WARNING: Very slow boot - possible memory training issues" Red
        $issues++
    } elseif ($bootSec -gt 60) {
        Write-Both "  NOTE: Somewhat slow boot" Yellow
    } else {
        Write-Both "  Normal boot time" Green
    }
} else {
    Write-Both "  Boot performance log not available"
    $entry += "BootTime=N/A"
}
Write-Both ""

# Verdict
Write-Both "========================================" Cyan
if ($issues -eq 0) {
    Write-Both "  VERDICT: HEALTHY BOOT - No issues detected" Green
    $verdict = "HEALTHY"
} elseif ($issues -le 2) {
    Write-Both "  VERDICT: WARNING - $issues issue(s) found, investigate" Yellow
    $verdict = "WARNING($issues)"
} else {
    Write-Both "  VERDICT: UNSTABLE - $issues issue(s) found, action needed" Red
    $verdict = "UNSTABLE($issues)"
}
$entry += "Verdict=$verdict"
Write-Both "========================================" Cyan

# Save detail report
$script:detail | Out-File -FilePath $detailPath -Encoding UTF8

# Append to history
$historyLine = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | Boot=$($bootTime.ToString('HH:mm:ss')) | $($entry -join ' | ')"
$historyLine | Out-File -FilePath $historyPath -Append -Encoding UTF8

Write-Host "`nDetail report: $detailPath" -ForegroundColor Cyan
Write-Host "History log:   $historyPath" -ForegroundColor Cyan
Write-Host "`nTip: Run this after every boot to track stability across BIOS changes." -ForegroundColor Gray
