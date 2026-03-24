#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Collects system info relevant to DDR5 memory stability diagnosis.
.DESCRIPTION
    Gathers BIOS version, AGESA (if available), CPU, memory config,
    current speeds/timings, voltages, and board info. Outputs a
    timestamped report to the logs folder.
#>

param(
    [string]$OutputDir = "$PSScriptRoot\..\logs"
)

$ErrorActionPreference = 'Continue'
$timestamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$reportPath = Join-Path $OutputDir "system-info_$timestamp.txt"

function Write-Section($title) {
    $divider = "=" * 60
    "$divider`n  $title`n$divider"
}

$report = @()

# Header
$report += "Memory Stability - System Info Report"
$report += "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
$report += ""

# BIOS
$report += Write-Section "BIOS / UEFI"
try {
    $bios = Get-WmiObject Win32_BIOS
    $report += "  Manufacturer:   $($bios.Manufacturer)"
    $report += "  BIOS Version:   $($bios.SMBIOSBIOSVersion)"
    $report += "  BIOS Date:      $($bios.ReleaseDate)"
    $report += "  Serial:         $($bios.SerialNumber)"
} catch {
    $report += "  ERROR: Could not query BIOS info - $_"
}

# Check for AGESA in BIOS string or registry
$report += ""
$report += "  AGESA Version:  (check BIOS setup screen - not reliably exposed to OS)"
$biosStr = $bios.SMBIOSBIOSVersion
if ($biosStr -match 'AGESA|agesa') {
    $report += "  (Found in BIOS string: $biosStr)"
}

$report += ""

# Motherboard
$report += Write-Section "Motherboard"
try {
    $board = Get-WmiObject Win32_BaseBoard
    $report += "  Manufacturer:   $($board.Manufacturer)"
    $report += "  Product:        $($board.Product)"
    $report += "  Version:        $($board.Version)"
    $report += "  Serial:         $($board.SerialNumber)"
} catch {
    $report += "  ERROR: Could not query board info - $_"
}
$report += ""

# CPU
$report += Write-Section "CPU"
try {
    $cpu = Get-WmiObject Win32_Processor
    $report += "  Name:           $($cpu.Name)"
    $report += "  Cores/Threads:  $($cpu.NumberOfCores) / $($cpu.NumberOfLogicalProcessors)"
    $report += "  Current MHz:    $($cpu.CurrentClockSpeed)"
    $report += "  Max MHz:        $($cpu.MaxClockSpeed)"
    $report += "  Socket:         $($cpu.SocketDesignation)"
    $report += "  L2 Cache:       $([math]::Round($cpu.L2CacheSize / 1024, 1)) MB"
    $report += "  L3 Cache:       $([math]::Round($cpu.L3CacheSize / 1024, 1)) MB"
} catch {
    $report += "  ERROR: Could not query CPU info - $_"
}
$report += ""

# Memory - Physical
$report += Write-Section "Memory - Physical DIMMs"
try {
    $dimms = Get-WmiObject Win32_PhysicalMemory
    $totalGB = 0
    $i = 0
    foreach ($dimm in $dimms) {
        $i++
        $sizeGB = [math]::Round($dimm.Capacity / 1GB, 1)
        $totalGB += $sizeGB
        $report += "  DIMM $i:"
        $report += "    Slot:         $($dimm.DeviceLocator)"
        $report += "    Bank:         $($dimm.BankLabel)"
        $report += "    Size:         $sizeGB GB"
        $report += "    Speed:        $($dimm.ConfiguredClockSpeed) MHz (rated: $($dimm.Speed) MHz)"
        $report += "    Manufacturer: $($dimm.Manufacturer)"
        $report += "    Part Number:  $($dimm.PartNumber.Trim())"
        $report += "    Serial:       $($dimm.SerialNumber.Trim())"

        # DDR type from MemoryType / SMBIOSMemoryType
        $ddrType = switch ($dimm.SMBIOSMemoryType) {
            34 { "DDR5" }
            26 { "DDR4" }
            default { "Type $($dimm.SMBIOSMemoryType)" }
        }
        $report += "    Type:         $ddrType"

        # Rank info (FormFactor + DataWidth vs TotalWidth)
        if ($dimm.TotalWidth -and $dimm.DataWidth) {
            $eccBits = $dimm.TotalWidth - $dimm.DataWidth
            $report += "    Data Width:   $($dimm.DataWidth)-bit (total: $($dimm.TotalWidth)-bit, ECC bits: $eccBits)"
        }

        # Voltage
        if ($dimm.ConfiguredVoltage) {
            $voltage = $dimm.ConfiguredVoltage / 1000
            $report += "    Voltage:      $voltage V"
        }
        $report += ""
    }
    $report += "  Total Installed: $totalGB GB ($i DIMMs)"
} catch {
    $report += "  ERROR: Could not query memory info - $_"
}
$report += ""

# Memory - Current Performance
$report += Write-Section "Memory - Current Performance"
try {
    $os = Get-WmiObject Win32_OperatingSystem
    $totalPhysMB = [math]::Round($os.TotalVisibleMemorySize / 1024, 0)
    $freePhysMB = [math]::Round($os.FreePhysicalMemory / 1024, 0)
    $report += "  Total Visible:  $totalPhysMB MB"
    $report += "  Free:           $freePhysMB MB"
    $report += "  In Use:         $($totalPhysMB - $freePhysMB) MB"
} catch {
    $report += "  ERROR: $_"
}
$report += ""

# WHEA Errors (memory-related)
$report += Write-Section "WHEA / Hardware Errors (last 50)"
try {
    $whea = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 50 -ErrorAction SilentlyContinue
    if ($whea) {
        $report += "  Found $($whea.Count) WHEA events:"
        foreach ($evt in $whea | Select-Object -First 20) {
            $report += "    [$($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))] ID:$($evt.Id) - $($evt.Message.Substring(0, [Math]::Min(120, $evt.Message.Length)))..."
        }
        if ($whea.Count -gt 20) {
            $report += "    ... and $($whea.Count - 20) more"
        }
    } else {
        $report += "  No WHEA events found (good!)"
    }
} catch {
    $report += "  No WHEA events found or WHEA logger not available"
}
$report += ""

# Boot Events
$report += Write-Section "Recent Boot Events"
try {
    # Kernel-Boot events
    $boots = Get-WinEvent -FilterHashtable @{LogName='System'; Id=12} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($boots) {
        $report += "  Last 10 boots:"
        foreach ($b in $boots) {
            $report += "    $($b.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
        }
    }

    # Unexpected shutdowns (Event 41)
    $report += ""
    $report += "  Unexpected shutdowns (Kernel-Power 41):"
    $crashes = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($crashes) {
        foreach ($c in $crashes) {
            $report += "    $($c.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) - BugcheckCode: $(($c.Properties[0]).Value)"
        }
    } else {
        $report += "    None found (good!)"
    }

    # Safe Mode boots
    $report += ""
    $report += "  Safe Mode boots (Event 12295):"
    $safeboots = Get-WinEvent -FilterHashtable @{LogName='System'; Id=12295} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($safeboots) {
        foreach ($s in $safeboots) {
            $report += "    $($s.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
        }
    } else {
        $report += "    None found"
    }
} catch {
    $report += "  ERROR querying boot events: $_"
}
$report += ""

# Registry - TDR settings (from our GPU debug)
$report += Write-Section "GPU TDR Settings (from GPU Debug setup)"
try {
    $tdrPath = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
    $tdrDelay = (Get-ItemProperty -Path $tdrPath -Name TdrDelay -ErrorAction SilentlyContinue).TdrDelay
    $tdrLevel = (Get-ItemProperty -Path $tdrPath -Name TdrDebugMode -ErrorAction SilentlyContinue).TdrDebugMode
    $report += "  TDR Delay:      $(if ($tdrDelay) { "$tdrDelay seconds" } else { 'Default (2s)' })"
    $report += "  TDR Debug Mode: $(if ($tdrLevel) { $tdrLevel } else { 'Default' })"
} catch {
    $report += "  Could not read TDR settings"
}
$report += ""

# Power plan
$report += Write-Section "Power Plan"
try {
    $plan = powercfg /getactivescheme
    $report += "  $plan"
} catch {
    $report += "  Could not query power plan"
}

# Write report
if (!(Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
$report | Out-File -FilePath $reportPath -Encoding UTF8

Write-Host "`nSystem info report saved to:" -ForegroundColor Green
Write-Host "  $reportPath" -ForegroundColor Cyan
Write-Host "`nKey findings:" -ForegroundColor Yellow

# Quick summary
$configuredSpeed = ($dimms | Select-Object -First 1).ConfiguredClockSpeed
$ratedSpeed = ($dimms | Select-Object -First 1).Speed
Write-Host "  BIOS:    $($bios.SMBIOSBIOSVersion)" -ForegroundColor White
Write-Host "  RAM:     ${configuredSpeed} MHz configured (${ratedSpeed} MHz rated)" -ForegroundColor White
if ($configuredSpeed -ne $ratedSpeed) {
    Write-Host "           ^ Profile is active (running above JEDEC)" -ForegroundColor Yellow
}
if ($whea -and $whea.Count -gt 0) {
    Write-Host "  WHEA:    $($whea.Count) hardware errors found - CHECK REPORT" -ForegroundColor Red
} else {
    Write-Host "  WHEA:    Clean" -ForegroundColor Green
}
