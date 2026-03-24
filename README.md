# Memory Stability - AM5 DDR5 Tuning & Diagnostics

Scripts and guides for diagnosing and fixing DDR5 memory instability on AMD AM5 platforms.

## System

| Component | Model |
|-----------|-------|
| CPU | AMD Ryzen 7 9800X3D |
| Motherboard | ASUS ROG Strix X670E-A Gaming WiFi |
| RAM | Corsair Dominator Titanium 64GB (2x32GB) DDR5-6000 CL30 |
| GPU | AMD Radeon RX 9070 XT |

## Problem

- System boots into Safe Mode after restarts
- Excessively long memory training on POST
- Red diagnostic LED (DRAM/BOOT) stays lit, requiring manual reset
- EXPO/XMP profile suspected as too aggressive for 2x32GB dual-rank at 6000MHz

## Project Structure

```
scripts/
  Get-SystemInfo.ps1      # Collect BIOS, memory, voltage info
  Test-MemoryStability.ps1 # Orchestrate stress testing
  Watch-BootHealth.ps1     # Post-boot Event Viewer analysis
guides/
  DDR5-TUNING.md          # Step-by-step tuning for this exact hardware
logs/                      # Test results and boot health history
```

## Quick Start

1. Run `scripts/Get-SystemInfo.ps1` as Administrator to baseline your system
2. Read `guides/DDR5-TUNING.md` for the tuning procedure
3. After each BIOS change, run `scripts/Test-MemoryStability.ps1` to validate
4. Run `scripts/Watch-BootHealth.ps1` after every boot to track stability

## License

MIT
