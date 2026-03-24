#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Orchestrates DDR5 memory stress testing with monitoring and logging.
.DESCRIPTION
    Runs available stress test tools (TestMem5, OCCT, or built-in) with
    system monitoring. Logs results with timestamps for comparing across
    BIOS setting changes.
.PARAMETER Duration
    Test duration in minutes (default: 30)
.PARAMETER Tool
    Which tool to use: 'auto', 'testmem5', 'occt', 'builtin' (default: auto)
.PARAMETER Label
    Label for this test run, e.g. "JEDEC-4800" or "EXPO-6000-CL30"
#>

param(
    [int]$Duration = 30,
    [ValidateSet('auto', 'testmem5', 'occt', 'builtin')]
    [string]$Tool = 'auto',
    [string]$Label = "unnamed",
    [string]$OutputDir = "$PSScriptRoot\..\logs"
)

$ErrorActionPreference = 'Continue'
$timestamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$reportPath = Join-Path $OutputDir "memtest_${Label}_$timestamp.txt"

function Write-Log($msg, $color = 'White') {
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $msg"
    Write-Host $line -ForegroundColor $color
    $script:log += $line
}

$script:log = @()

# Pre-test snapshot
Write-Log "Memory Stability Test" Cyan
Write-Log "Label:    $Label"
Write-Log "Duration: $Duration minutes"
Write-Log "Tool:     $Tool"
Write-Log ""

# Get current memory config
$dimm = Get-WmiObject Win32_PhysicalMemory | Select-Object -First 1
$configSpeed = $dimm.ConfiguredClockSpeed
$ratedSpeed = $dimm.Speed
Write-Log "Current RAM speed: $configSpeed MHz (rated: $ratedSpeed MHz)"
if ($dimm.ConfiguredVoltage) {
    Write-Log "Current voltage:   $($dimm.ConfiguredVoltage / 1000) V"
}
Write-Log ""

# Detect available tools
$tm5Path = @(
    "C:\Program Files\TestMem5\TM5.exe",
    "C:\TestMem5\TM5.exe",
    "$env:USERPROFILE\Desktop\TestMem5\TM5.exe",
    "D:\TestMem5\TM5.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$occtPath = @(
    "C:\Program Files\OCBASE\OCCT\OCCT.exe",
    "C:\Program Files (x86)\OCBASE\OCCT\OCCT.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if ($Tool -eq 'auto') {
    if ($tm5Path) { $Tool = 'testmem5' }
    elseif ($occtPath) { $Tool = 'occt' }
    else { $Tool = 'builtin' }
    Write-Log "Auto-detected tool: $Tool"
}

# Pre-test WHEA count
$wheaBefore = (Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 1000 -ErrorAction SilentlyContinue | Measure-Object).Count

# Monitor function - runs in background
$monitorScript = {
    param($duration, $outputDir, $label, $timestamp)
    $monPath = Join-Path $outputDir "monitor_${label}_$timestamp.csv"
    "Time,CPU_Temp,CPU_Load,RAM_Used_MB,RAM_Free_MB" | Out-File $monPath -Encoding UTF8

    $end = (Get-Date).AddMinutes($duration)
    while ((Get-Date) -lt $end) {
        try {
            $os = Get-WmiObject Win32_OperatingSystem
            $usedMB = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1024)
            $freeMB = [math]::Round($os.FreePhysicalMemory / 1024)
            $cpu = (Get-WmiObject Win32_Processor).LoadPercentage

            "$((Get-Date).ToString('HH:mm:ss')),$cpu,$usedMB,$freeMB" | Out-File $monPath -Append -Encoding UTF8
        } catch {}
        Start-Sleep -Seconds 10
    }
}

Write-Log "Starting system monitor (10s interval)..." Yellow
$monitorJob = Start-Job -ScriptBlock $monitorScript -ArgumentList $Duration, $OutputDir, $Label, $timestamp

# Run the test
switch ($Tool) {
    'testmem5' {
        Write-Log "Launching TestMem5: $tm5Path" Green
        Write-Log "Close TM5 window when done, or it will run for $Duration minutes"
        Write-Log ""

        $proc = Start-Process -FilePath $tm5Path -PassThru
        $deadline = (Get-Date).AddMinutes($Duration)

        while (-not $proc.HasExited -and (Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 30
            $elapsed = [math]::Round(((Get-Date) - $proc.StartTime).TotalMinutes, 1)
            Write-Log "  TM5 running... ${elapsed}m elapsed"
        }

        if (-not $proc.HasExited) {
            Write-Log "Duration reached. Stopping TM5..." Yellow
            $proc.CloseMainWindow() | Out-Null
            Start-Sleep -Seconds 5
            if (-not $proc.HasExited) { $proc.Kill() }
        }

        Write-Log "TM5 exit code: $($proc.ExitCode)"
        Write-Log "Check TM5's own log file for detailed error report" Yellow
    }

    'occt' {
        Write-Log "Launching OCCT: $occtPath" Green
        Write-Log "Configure OCCT for Memory test manually, or close after $Duration minutes"

        $proc = Start-Process -FilePath $occtPath -PassThru
        $deadline = (Get-Date).AddMinutes($Duration)

        while (-not $proc.HasExited -and (Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 30
            $elapsed = [math]::Round(((Get-Date) - $proc.StartTime).TotalMinutes, 1)
            Write-Log "  OCCT running... ${elapsed}m elapsed"
        }

        if (-not $proc.HasExited) {
            Write-Log "Duration reached. Close OCCT manually to see results." Yellow
        }
    }

    'builtin' {
        Write-Log "No external tools found. Running built-in memory stress test." Yellow
        Write-Log "For better testing, install TestMem5 or OCCT." Yellow
        Write-Log ""
        Write-Log "Built-in test: Allocating and pattern-checking memory blocks..." Green

        $blockSizeMB = 512
        $os = Get-WmiObject Win32_OperatingSystem
        $freeMB = [math]::Round($os.FreePhysicalMemory / 1024)
        $allocMB = [math]::Min($freeMB - 2048, 32768)  # Leave 2GB free, cap at 32GB

        Write-Log "Allocating $allocMB MB for testing (free: $freeMB MB)"

        $deadline = (Get-Date).AddMinutes($Duration)
        $errors = 0
        $passes = 0

        # Allocate large byte arrays and write/verify patterns
        $blocks = @()
        $numBlocks = [math]::Floor($allocMB / $blockSizeMB)
        Write-Log "Creating $numBlocks x ${blockSizeMB}MB blocks..."

        for ($i = 0; $i -lt $numBlocks; $i++) {
            try {
                $blocks += [byte[]]::new($blockSizeMB * 1MB)
                Write-Host "." -NoNewline
            } catch {
                Write-Log "`nCould only allocate $i blocks ($($i * $blockSizeMB) MB)" Yellow
                break
            }
        }
        Write-Log "`nAllocated $($blocks.Count) blocks ($($blocks.Count * $blockSizeMB) MB)"

        while ((Get-Date) -lt $deadline) {
            $passes++
            $pattern = [byte]($passes % 256)

            # Write pattern
            foreach ($block in $blocks) {
                [Array]::Fill($block, $pattern)
            }

            # Small delay to let memory settle
            Start-Sleep -Milliseconds 100

            # Verify pattern
            $blockIdx = 0
            foreach ($block in $blocks) {
                for ($j = 0; $j -lt $block.Length; $j += 4096) {
                    if ($block[$j] -ne $pattern) {
                        $errors++
                        Write-Log "ERROR: Block $blockIdx offset $j expected $pattern got $($block[$j])" Red
                    }
                }
                $blockIdx++
            }

            if ($passes % 5 -eq 0) {
                Write-Log "  Pass $passes complete (pattern 0x$($pattern.ToString('X2')), errors: $errors)"
            }
        }

        # Free memory
        $blocks = $null
        [GC]::Collect()

        Write-Log ""
        Write-Log "Built-in test complete: $passes passes, $errors errors" $(if ($errors -gt 0) { 'Red' } else { 'Green' })

        if ($errors -gt 0) {
            Write-Log "MEMORY ERRORS DETECTED - your current settings are NOT stable!" Red
        }
    }
}

# Post-test check
Write-Log ""
Write-Log "--- Post-Test Analysis ---" Cyan

# WHEA check
$wheaAfter = (Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 1000 -ErrorAction SilentlyContinue | Measure-Object).Count
$newWhea = $wheaAfter - $wheaBefore

if ($newWhea -gt 0) {
    Write-Log "NEW WHEA ERRORS during test: $newWhea" Red
    Write-Log "This indicates hardware-level memory errors!" Red
    $newEvents = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents $newWhea -ErrorAction SilentlyContinue
    foreach ($evt in $newEvents) {
        Write-Log "  WHEA: $($evt.TimeCreated) - $($evt.Message.Substring(0, [Math]::Min(100, $evt.Message.Length)))" Red
    }
} else {
    Write-Log "No new WHEA errors during test" Green
}

# Stop monitor
Stop-Job $monitorJob -ErrorAction SilentlyContinue
Remove-Job $monitorJob -ErrorAction SilentlyContinue

# Summary
Write-Log ""
Write-Log "--- Summary ---" Cyan
Write-Log "Label:      $Label"
Write-Log "Speed:      $configSpeed MHz"
Write-Log "Duration:   $Duration minutes"
Write-Log "Tool:       $Tool"
Write-Log "WHEA delta: $newWhea"
Write-Log "Report:     $reportPath"

# Save
if (!(Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
$script:log | Out-File -FilePath $reportPath -Encoding UTF8

Write-Host "`nResults saved to:" -ForegroundColor Green
Write-Host "  $reportPath" -ForegroundColor Cyan

if ($newWhea -gt 0) {
    Write-Host "`n  *** UNSTABLE - Lower frequency or loosen timings ***" -ForegroundColor Red
} else {
    Write-Host "`n  Passed (no WHEA errors). Run longer or with TestMem5 for higher confidence." -ForegroundColor Green
}
