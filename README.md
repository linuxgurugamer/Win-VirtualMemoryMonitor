# Virtual Memory Low Warning (AutoHotkey v2.0.19)

A small tray utility that monitors **system commit** (Windows “virtual memory” / commit charge headroom). When available commit falls below a configured percentage threshold, it pops an alert, beeps, flashes the taskbar, and lets you drill into per-process usage.

---

## What it monitors (important)

This script monitors **COMMIT**, not physical RAM.

It uses `GlobalMemoryStatusEx`:
- **Commit limit** = `ullTotalPageFile`
- **Available commit** = `ullAvailPageFile`

This aligns with Windows “low virtual memory” warnings.

---

## Requirements

- Windows (tested with standard Win10/Win11 APIs)
- **AutoHotkey v2.0.19** (or a compatible v2 build)
- Optional: Run as **Administrator** to see more processes in per-process breakdowns.

---

## Install / Run

1. Save the script as, for example:
   - `VirtualMemoryLowWarning.ahk`
2. Run it with AutoHotkey v2:
   - Double-click the `.ahk` (if associated), or
   - Run via terminal:
     - `AutoHotkey64.exe "VirtualMemoryLowWarning.ahk"`

When running, it appears as a **tray icon**.

---

## Basic Use

### Tray Icon (Status)

The tray icon color reflects current available commit:

- 🟢 **Green**: Available % ≥ (Threshold + Hysteresis)
- 🟡 **Yellow**: Threshold ≤ Available % < (Threshold + Hysteresis)
- 🔴 **Red**: Available % < Threshold

**Sleep overlay:** when alerts are suppressed, a small **pause (‖)** glyph appears in the top-right of the tray icon.

### Tray Tooltip

Hover the tray icon to see live info (updates automatically):
- Available percent
- Available MB / Total MB
- Threshold
- Startup On/Off
- Sleep countdown (if sleeping)

### Tray Menu

Right-click the tray icon:
- **Threshold**
  - Presets: 5%, 10%, 15%, 20%, 25%
  - **Custom…** (1–99)
- **Show breakdown** (Commit/Pagefile/WorkingSet per process)
- **Show current per-process VM usage** (Commit-only per process)
- **Help**
- **Start with Windows** (toggle)
- **Exit**

**Double-click** tray icon:
- Opens **Show current per-process VM usage** (Commit-only)

---

## Alerts

When available commit % drops below the threshold:
- An always-on-top **alert window** appears
- The script **beeps**
- The taskbar button **flashes** (to get your attention)

### Alert Window Buttons

- **Show breakdown**: opens detailed per-process view.
- **Show per-proc VM**: opens commit-only per-process view.
- **Threshold…**: opens threshold menu.
- **Sleep**: suppresses alerts for the selected time.
- **Dismiss**: hides the alert window **only**.

### What “Dismiss” does (and doesn’t do)

**Dismiss** just hides the alert window.
- ✅ It stops the alert window from being visible right now.
- ❌ It does *not* change the threshold.
- ❌ It does *not* enable Sleep suppression.
- If commit remains below the threshold, the alert can reappear later.

---

## Sleep Mode (Suppress Alerts Temporarily)

In the alert window:
1. Select the number of seconds in the combo box (default **30**).
2. Click **Sleep**.

While sleeping:
- Monitoring continues
- The tray icon shows a pause overlay (‖)
- The tooltip shows a countdown
- Alerts (popup/beep/flash) are suppressed until sleep expires

Sleep is **not** persisted across restarts (by design).

---

## Per-Process Windows

### 1) “Show current per-process VM usage” (Commit-only)

Shows per-process:
- Process name
- PID
- **Commit MB** (PrivateUsage)

Includes:
- Auto-refresh toggle (2s)
- Manual Refresh button

### 2) “Show breakdown” (Detailed)

Shows per-process:
- Process name
- PID
- **Commit MB** (PrivateUsage)
- **Pagefile MB** (PagefileUsage)
- **WorkingSet MB** (WorkingSetSize)

Both windows are sorted highest-to-lowest by Commit MB.

---

## Start with Windows (Startup Launch)

You can enable startup launch from the tray menu:
- **Start with Windows** (checked = enabled)

Implementation:
- Creates/removes a shortcut in your **current user Startup folder**:
  - `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`
- Works for:
  - Compiled builds (runs the EXE)
  - Non-compiled scripts (runs via the v2 interpreter `A_AhkPath`)

---

## Settings Persistence (INI)

Settings are stored next to the script in:

- `VirtualMemoryLowWarning.ini`

Keys:
- `[Settings] ThresholdPct=...`
- `[Settings] StartupEnabled=0/1`

Threshold changes and “Start with Windows” are saved immediately.

---

## Troubleshooting

### “Could not query process breakdown”
- Some processes block access unless running elevated.
- Try running the script as **Administrator**.

### Per-process numbers don’t match Task Manager exactly
- Different columns in Task Manager represent different metrics.
- This script uses `GetProcessMemoryInfo`:
  - **Commit MB** = `PrivateUsage` (counts against system commit limit)

### Startup toggle doesn’t work
- Check that you have access to your Startup folder.
- Verify the shortcut exists at:
  - `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Virtual Memory Low Warning.lnk`

---

## Files

- `VirtualMemoryLowWarning.ahk` — main script
- `VirtualMemoryLowWarning.ini` — auto-created settings file

---

## License

CC-BY-NC-SA-4.0

See the LICENSE.md for the complete license
