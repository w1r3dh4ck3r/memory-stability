# DDR5 Tuning Guide: ASUS X670E-A + Ryzen 9800X3D + 2x32GB DDR5-6000

## Your Hardware

| Component | Details |
|-----------|---------|
| CPU | Ryzen 7 9800X3D (Zen 5, 3D V-Cache) |
| Board | ASUS ROG Strix X670E-A Gaming WiFi |
| RAM | Corsair Dominator Titanium 2x32GB DDR5-6000 CL30 (dual-rank) |

## Why You're Having Issues

The 9800X3D's 3D V-Cache stacking puts its memory controller (IMC) at a slight disadvantage compared to the regular 9800X. Running **2x32GB dual-rank at 6000MHz** pushes the IMC close to its limits. The EXPO profile sets aggressive timings that may work on some boards but fail memory training on others, especially with less-than-ideal AGESA versions.

**Symptoms of an unstable EXPO profile:**
- Long memory training on POST (30+ seconds of black screen)
- Red DRAM LED on motherboard
- System stuck at POST requiring manual reset
- Boot loops into Safe Mode
- Random BSODs (WHEA_UNCORRECTABLE_ERROR, MEMORY_MANAGEMENT)
- Application crashes or game freezes

---

## Step 0: Update BIOS (CRITICAL)

Before touching memory settings, ensure your BIOS is current. ASUS has released many updates specifically for DDR5 compatibility.

1. Go to: https://rog.asus.com/motherboards/rog-strix/rog-strix-x670e-a-gaming-wifi/helpdesk_bios/
2. Download the latest BIOS
3. Note the AGESA version (e.g., AGESA 1.2.0.2a or newer)
4. Flash via **BIOS Flashback** (USB method) or **EZ Flash** in BIOS setup
5. After flashing, **load optimized defaults** before doing anything else

**Run `Get-SystemInfo.ps1` to check your current BIOS version.**

### Known Good AGESA Versions for 9800X3D + DDR5-6000
- AGESA 1.2.0.2a or newer is strongly recommended
- Older AGESA versions had significant DDR5 training bugs

---

## Step 1: Establish JEDEC Baseline

**Goal:** Prove the system is rock-stable at stock speeds.

1. Enter BIOS (DEL key on POST)
2. Go to **Ai Tweaker** (or Extreme Tweaker)
3. Set **Ai Overclock Tuner** → **Default**
   - This disables EXPO/XMP
   - RAM will run at JEDEC stock (likely 4800 MHz)
4. **Load Optimized Defaults** for everything else
5. Save & exit

### Validate
```powershell
# Run as Admin
.\scripts\Watch-BootHealth.ps1
.\scripts\Get-SystemInfo.ps1
.\scripts\Test-MemoryStability.ps1 -Duration 30 -Label "JEDEC-4800"
```

**Expected result:** Clean boot, no WHEA errors, fast POST.

If this fails, you have a hardware problem (bad DIMM, bad slot, or CPU IMC issue). Try:
- Reseat DIMMs
- Test with one DIMM at a time
- Try different slots (A2/B2 vs A1/B1)

---

## Step 2: Try DDR5-5200

**Goal:** Step up from JEDEC toward your target speed.

1. In BIOS → **Ai Tweaker**
2. **Ai Overclock Tuner** → **Manual**
3. **DRAM Frequency** → **DDR5-5200**
4. Leave timings on **Auto** (board will pick safe values)
5. **DRAM Voltage** → **1.25V** (conservative)
6. Save & exit

### Validate
```powershell
.\scripts\Watch-BootHealth.ps1
.\scripts\Test-MemoryStability.ps1 -Duration 30 -Label "Manual-5200-Auto"
```

---

## Step 3: Try DDR5-5600

1. In BIOS → **Ai Tweaker**
2. **DRAM Frequency** → **DDR5-5600**
3. **DRAM Voltage** → **1.30V**
4. Timings → **Auto**
5. Save & exit

### Validate
```powershell
.\scripts\Watch-BootHealth.ps1
.\scripts\Test-MemoryStability.ps1 -Duration 60 -Label "Manual-5600-1.30V"
```

**If unstable:** Stay at 5600 but loosen primary timings:
- CL (tCAS): 36
- tRCD: 36
- tRP: 36
- tRAS: 76

---

## Step 4: Try DDR5-6000

This is the target. Two approaches:

### Option A: Re-enable EXPO with voltage bump
1. **Ai Overclock Tuner** → **EXPO I** (or EXPO II)
2. **DRAM Voltage** → **1.40V** (up from EXPO default of ~1.35V)
3. Save & exit

### Option B: Manual 6000 with loose timings
1. **Ai Overclock Tuner** → **Manual**
2. **DRAM Frequency** → **DDR5-6000**
3. **DRAM Voltage** → **1.40V**
4. **Primary Timings:**
   - CL: 32 (looser than EXPO's 30)
   - tRCD: 38
   - tRP: 38
   - tRAS: 76
5. Save & exit

### Validate (run longer at this point)
```powershell
.\scripts\Watch-BootHealth.ps1
.\scripts\Test-MemoryStability.ps1 -Duration 120 -Label "6000-CL32-1.40V"
```

---

## Step 5: Tighten (Optional)

Once stable at 6000, you can try tightening back toward CL30:

1. Drop CL from 32 → 30
2. Test for 2 hours
3. If stable, try tightening tRCD/tRP one step at a time
4. Each change → test → verify

**The 9800X3D cares more about frequency (6000 MHz) than tight timings.** Getting CL30 vs CL32 at 6000 is ~1-2% difference. Getting 6000 vs 4800 is ~10-15%.

---

## Key Voltages Reference

| Voltage | Safe Range | Purpose |
|---------|-----------|---------|
| DRAM Voltage (VDD) | 1.20 - 1.45V | Main memory voltage. EXPO kits rated for 1.35V, daily max ~1.45V |
| VDDQ | Usually auto-linked to VDD | Data line voltage, keep at or slightly below VDD |
| VDD_MISC (SOC) | 1.00 - 1.30V | Memory controller voltage. Try bumping if training fails |
| VDDIO (CPU) | Auto or match VDD_MISC | I/O voltage between CPU and DIMMs |

**ASUS-specific:** On the X670E-A, these are under **Ai Tweaker → DRAM Voltage** and **Ai Tweaker → Advanced → AMD Overclocking → DRAM Timing Configuration**.

---

## Troubleshooting

### System won't POST after changes
1. Power off completely (flip PSU switch)
2. Wait 30 seconds
3. Power on — board should fall back to safe defaults after 3 failed boots
4. If not: clear CMOS (short the CLRTC pins on the board, or remove battery)

### Trains sometimes, fails other times
- Marginal stability. Drop frequency by one step (6000 → 5600)
- Or bump DRAM voltage by 0.05V
- Or bump VDD_MISC/SOC by 0.05V

### Stable in Windows but crashes in games
- Memory is marginally unstable — passes light tests but fails under real load
- Run TestMem5 with the **anta777 Extreme** config for 6+ hours
- Run OCCT Memory test for 2+ hours

### WHEA errors in Event Viewer
- Even one WHEA error means unstable
- Either drop frequency, loosen timings, or increase voltage
- WHEA errors can cause data corruption over time

---

## Recommended Testing Progression

| Phase | Duration | Confidence |
|-------|----------|------------|
| Built-in script | 30 min | Low - catches gross errors |
| TestMem5 default | 1 hour | Medium |
| TestMem5 anta777 Extreme | 3+ hours | High |
| OCCT Memory | 2+ hours | High |
| Gaming + Watch-BootHealth | Days | Real-world validation |

---

## Downloads

- **TestMem5**: https://testmem.tz.ru/testmem5.htm
  - anta777 Extreme config: included in TM5 or search "anta777 extreme1 TM5"
- **OCCT**: https://www.ocbase.com/
- **HWiNFO64**: https://www.hwinfo.com/ (for live voltage/temp monitoring)
- **ZenTimings**: https://zentimings.protonrom.com/ (reads current DDR5 timings from Windows)
