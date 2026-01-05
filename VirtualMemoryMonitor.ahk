; ======================================================================
; Virtual Memory Low Warning (AutoHotkey v2.0.19)
;
; Features:
; - Monitors available system COMMIT ("virtual memory") via GlobalMemoryStatusEx
; - Alerts when available commit < ThresholdPct:
;     - Shows alert window
;     - SoundBeep
;     - Flashes taskbar
; - Tray icon:
;     - Right-click menu (Threshold / Breakdown / Per-proc Commit / Help / Start with Windows / Exit)
;     - Double-click opens "Per-process VM usage" (Commit MB) window
;     - Color-coded icon (green/yellow/red) based on available % vs threshold
;     - Auto-refresh tooltip (1s) including sleep countdown
;     - When sleeping: draws a small PAUSE overlay glyph on the tray icon
; - Alert window includes:
;     - Sleep control (suppresses alerts for N seconds)
;     - Right-click context menu
; - Per-process windows use GetProcessMemoryInfo (psapi.dll):
;     - Commit MB = PrivateUsage
;     - Pagefile MB = PagefileUsage
;     - WorkingSet MB = WorkingSetSize
; - Persists:
;     - ThresholdPct
;     - StartupEnabled
;   into VirtualMemoryLowWarning.ini next to the script.
; - NEW: Help window (tray + alert context menu)
; ======================================================================

#Requires AutoHotkey v2.0.19
#SingleInstance Force

; -------------------- Settings --------------------
global IniFile         := A_ScriptDir "\VirtualMemoryLowWarning.ini"

global ThresholdPct    := 10          ; loaded from INI if present
global StartupEnabled  := 0           ; loaded from INI if present
global PollMs          := 2000        ; VM poll interval
global TipMs           := 1000        ; tray tooltip refresh interval
global Hysteresis      := 2           ; percent points above threshold to re-arm
global AlertActive     := false

global LastVM          := 0
global LastPct         := 100.0
global LastAvailMB     := 0.0
global LastTotalMB     := 0.0

global AlertGui := 0
global BreakdownGui := 0
global VMOnlyGui := 0
global HelpGui := 0

; "Sleep" suppression until this tickcount (ms). 0 = not sleeping.
global SleepUntil := 0

; Tray icon handles
global IconGreen := 0, IconYellow := 0, IconRed := 0
global IconGreenSleep := 0, IconYellowSleep := 0, IconRedSleep := 0
global LastIconKey := ""   ; e.g., "G0" / "G1" / "Y0" / "R1" etc.

; Shortcut name in Startup folder
global StartupLinkName := "Virtual Memory Low Warning.lnk"

OnExit(CleanupIcons)

LoadSettings()
EnsureStartupFromSettings()

InitIcons()
InitTray()
UpdateTrayStatus()

SetTimer(PollVM, PollMs)
SetTimer(UpdateTrayStatus, TipMs)
return

; ======================================================================
; Settings persistence (INI)
; ======================================================================
LoadSettings() {
    global ThresholdPct, StartupEnabled, IniFile
    try {
        v := IniRead(IniFile, "Settings", "ThresholdPct", ThresholdPct)
        v := Integer(v)
        if (v < 1)
            v := 1
        if (v > 99)
            v := 99
        ThresholdPct := v
    }

    try {
        s := IniRead(IniFile, "Settings", "StartupEnabled", StartupEnabled)
        StartupEnabled := (Integer(s) != 0) ? 1 : 0
    }
}

SaveSettings() {
    global ThresholdPct, StartupEnabled, IniFile
    try IniWrite(ThresholdPct, IniFile, "Settings", "ThresholdPct")
    try IniWrite(StartupEnabled, IniFile, "Settings", "StartupEnabled")
}

; ======================================================================
; Startup shortcut management
; ======================================================================
GetStartupLinkPath() {
    global StartupLinkName
    return A_Startup "\" StartupLinkName
}

EnsureStartupFromSettings() {
    global StartupEnabled
    if (StartupEnabled)
        EnableStartupShortcut()
    else
        DisableStartupShortcut()
}

EnableStartupShortcut() {
    p := GetStartupLinkPath()

    target := ""
    args := ""
    workdir := A_ScriptDir

    if (A_IsCompiled) {
        target := A_ScriptFullPath
        args := ""
    } else {
        target := A_AhkPath
        args := '"' A_ScriptFullPath '"'
    }

    try {
        shell := ComObject("WScript.Shell")
        sc := shell.CreateShortcut(p)
        sc.TargetPath := target
        sc.Arguments := args
        sc.WorkingDirectory := workdir
        sc.WindowStyle := 1
        sc.Description := "Virtual Memory Low Warning"
        sc.Save()
        return true
    } catch {
        MsgBox("Could not create Startup shortcut.`n`nPath: " p, "Startup", 48)
        return false
    }
}

DisableStartupShortcut() {
    p := GetStartupLinkPath()
    try {
        if FileExist(p)
            FileDelete(p)
        return true
    } catch {
        MsgBox("Could not remove Startup shortcut.`n`nPath: " p, "Startup", 48)
        return false
    }
}

ToggleStartup(*) {
    global StartupEnabled
    StartupEnabled := !StartupEnabled

    ok := StartupEnabled ? EnableStartupShortcut() : DisableStartupShortcut()
    if (!ok)
        StartupEnabled := !StartupEnabled

    SaveSettings()
    InitTray()
    UpdateTrayStatus()
}

; ======================================================================
; Tray icon: menu + double-click
; ======================================================================
InitTray() {
    global StartupEnabled

    A_TrayMenu.Delete()
    A_TrayMenu.Add("Threshold", BuildThresholdMenu())
    A_TrayMenu.Add("Show breakdown", ShowBreakdown)
    A_TrayMenu.Add("Show current per-process VM usage", ShowVMOnly)
    A_TrayMenu.Add("Help", ShowHelp)
    A_TrayMenu.Add()
    A_TrayMenu.Add("Start with Windows", ToggleStartup)

    if (StartupEnabled)
        A_TrayMenu.Check("Start with Windows")
    else
        A_TrayMenu.Uncheck("Start with Windows")

    A_TrayMenu.Add()
    A_TrayMenu.Add("Exit", (*) => ExitApp())

    A_TrayMenu.Default := "Show current per-process VM usage"
}

BuildContextMenu() {
    global StartupEnabled

    m := Menu()
    m.Add("Threshold", BuildThresholdMenu())
    m.Add("Show breakdown", ShowBreakdown)
    m.Add("Show current per-process VM usage", ShowVMOnly)
    m.Add("Help", ShowHelp)
    m.Add()
    m.Add("Start with Windows", ToggleStartup)
    if (StartupEnabled)
        m.Check("Start with Windows")
    else
        m.Uncheck("Start with Windows")
    m.Add()
    m.Add("Exit", (*) => ExitApp())
    return m
}

BuildThresholdMenu() {
    sm := Menu()
    for pct in [5, 10, 15, 20, 25]
        sm.Add(pct "%", SetThresholdFromMenu)
    sm.Add()
    sm.Add("Custom…", SetThresholdCustom)
    return sm
}

SetThresholdFromMenu(itemName, itemPos := 0, menuObj := 0) {
    global ThresholdPct
    pct := RegExReplace(itemName, "\D")
    if (pct != "") {
        ThresholdPct := Integer(pct)
        SaveSettings()
    }

    UpdateAlert({ availPct: LastPct, availMB: LastAvailMB, totalMB: LastTotalMB })
    UpdateTrayStatus()
}

SetThresholdCustom(*) {
    global ThresholdPct
    ib := InputBox("Enter threshold percent (1-99):", "Set threshold", "w280 h140")
    if (ib.Result != "OK")
        return

    out := RegExReplace(ib.Value, "[^\d\.]")
    if (out = "")
        return

    v := Round(out + 0)
    if (v < 1)
        v := 1
    if (v > 99)
        v := 99

    ThresholdPct := v
    SaveSettings()

    UpdateAlert({ availPct: LastPct, availMB: LastAvailMB, totalMB: LastTotalMB })
    UpdateTrayStatus()
}

; ======================================================================
; Poller
; ======================================================================
PollVM(*) {
    vm := GetVMStatus()
    if !IsObject(vm)
        return

    global LastVM := vm
    global LastPct := vm.availPct, LastAvailMB := vm.availMB, LastTotalMB := vm.totalMB
    global ThresholdPct, Hysteresis, AlertActive, SleepUntil

    if (SleepUntil && A_TickCount < SleepUntil) {
        if IsObject(AlertGui)
            AlertGui.Hide()
        return
    }

    if !AlertActive {
        if (vm.availPct < ThresholdPct) {
            AlertActive := true
            ShowAlert(vm)
            DoAttention()
        }
    } else {
        if (vm.availPct >= (ThresholdPct + Hysteresis)) {
            AlertActive := false
            if IsObject(AlertGui)
                AlertGui.Hide()
        } else {
            UpdateAlert(vm)
        }
    }
}

; ======================================================================
; Tray tooltip + color-coded icon (+ pause overlay when sleeping)
; ======================================================================
UpdateTrayStatus(*) {
    global LastVM, ThresholdPct, SleepUntil, Hysteresis, StartupEnabled

    vm := IsObject(LastVM) ? LastVM : GetVMStatus()
    if !IsObject(vm)
        return

    sleeping := (SleepUntil && A_TickCount < SleepUntil)

    tip :=
        "Virtual Memory Monitor`n"
      . "Available: " vm.availPct "%`n"
      . "Available: " vm.availMB " MB / " vm.totalMB " MB`n"
      . "Threshold: " ThresholdPct "%`n"
      . "Startup: " (StartupEnabled ? "On" : "Off")

    if sleeping {
        remaining := Ceil((SleepUntil - A_TickCount) / 1000)
        tip .= "`n(SLEEPING: " remaining "s)"
    }

    A_IconTip := tip

    state := ""
    if (vm.availPct < ThresholdPct)
        state := "R"
    else if (vm.availPct < (ThresholdPct + Hysteresis))
        state := "Y"
    else
        state := "G"

    SetTrayIconState(state, sleeping)
}

SetTrayIconState(state, sleeping) {
    global LastIconKey
    global IconGreen, IconYellow, IconRed
    global IconGreenSleep, IconYellowSleep, IconRedSleep

    key := state (sleeping ? "1" : "0")
    if (key = LastIconKey)
        return

    h := 0
    if (state = "G")
        h := sleeping ? IconGreenSleep : IconGreen
    else if (state = "Y")
        h := sleeping ? IconYellowSleep : IconYellow
    else
        h := sleeping ? IconRedSleep : IconRed

    try TraySetIcon("HICON:" h)
    catch {
        ; ignore
    }

    LastIconKey := key
}

; ======================================================================
; VM status
; ======================================================================
GetVMStatus() {
    MEM := Buffer(64, 0)
    NumPut("UInt", 64, MEM, 0)

    if !DllCall("Kernel32.dll\GlobalMemoryStatusEx", "Ptr", MEM.Ptr)
        return 0

    totalPF := NumGet(MEM, 24, "UInt64")  ; commit limit
    availPF := NumGet(MEM, 32, "UInt64")  ; available commit
    if (totalPF <= 0)
        return 0

    availPct := (availPF * 100.0) / totalPF
    totalMB  := Round(totalPF / 1024.0 / 1024.0, 1)
    availMB  := Round(availPF / 1024.0 / 1024.0, 1)

    return { totalMB: totalMB, availMB: availMB, availPct: Round(availPct, 2) }
}

; ======================================================================
; Attention
; ======================================================================
DoAttention() {
    SoundBeep(880, 200)
    Sleep(80)
    SoundBeep(880, 200)

    hWnd := GetAlertHwnd()
    if (hWnd)
        FlashWindow(hWnd, 8, 0)
}

FlashWindow(hWnd, uCount := 6, dwTimeout := 0) {
    size := (A_PtrSize = 8) ? 32 : 20
    FWI := Buffer(size, 0)
    NumPut("UInt", size, FWI, 0)
    NumPut("Ptr",  hWnd, FWI, 4)
    NumPut("UInt", 15, FWI, 4 + A_PtrSize) ; FLASHW_ALL|FLASHW_TIMERNOFG
    NumPut("UInt", uCount, FWI, 8 + A_PtrSize)
    NumPut("UInt", dwTimeout, FWI, 12 + A_PtrSize)
    DllCall("User32.dll\FlashWindowEx", "Ptr", FWI.Ptr)
}

; ======================================================================
; Alert GUI (includes Sleep controls)
; ======================================================================
ShowAlert(vm) {
    global AlertGui

    if IsObject(AlertGui) {
        UpdateAlert(vm)
        AlertGui.Show()
        return
    }

    g := Gui("+AlwaysOnTop +ToolWindow", "Virtual Memory Low")
    AlertGui := g
    g.MarginX := 12, g.MarginY := 10
    g.SetFont("s10", "Segoe UI")
    g.AddText("w460 vTxtTitle", "Virtual memory (commit) is LOW")

    g.SetFont("s9", "Segoe UI")
    g.AddText("w460 +Wrap vTxtBody", FmtAlertText(vm))

    g.AddButton("w140", "Show breakdown").OnEvent("Click", ShowBreakdown)
    g.AddButton("x+10 w180", "Show per-proc VM").OnEvent("Click", ShowVMOnly)

    ; Dismiss hides the alert window only. It does NOT enable Sleep.
    g.AddButton("x+10 w90", "Dismiss").OnEvent("Click", (*) => g.Hide())

    g.AddButton("w140", "Threshold…").OnEvent("Click", (*) => BuildThresholdMenu().Show())

    g.AddText("xm", "Sleep for (seconds):")
    cb := g.AddComboBox("x+10 w100 vSleepSecs", [10, 30, 60, 120, 300, 600])
    cb.Text := "30"
    g.AddButton("x+10 w90", "Sleep").OnEvent("Click", SleepAlert)

    g.OnEvent("ContextMenu", AlertContextMenu)
    g.OnEvent("Close", (*) => g.Hide())

    g.Show("AutoSize")
}

SleepAlert(*) {
    global AlertGui, SleepUntil, AlertActive

    secs := 30
    if IsObject(AlertGui) {
        try {
            t := Trim(AlertGui["SleepSecs"].Text)
            if (t != "" && RegExMatch(t, "^\d+$"))
                secs := Integer(t)
        }
    }

    if (secs < 1)
        secs := 1

    SleepUntil := A_TickCount + (secs * 1000)
    AlertActive := false

    if IsObject(AlertGui)
        AlertGui.Hide()

    UpdateTrayStatus()
}

UpdateAlert(vm) {
    global AlertGui
    if !IsObject(AlertGui)
        return
    try AlertGui["TxtBody"].Text := FmtAlertText(vm)
}

FmtAlertText(vm) {
    global ThresholdPct, SleepUntil
    extra := ""
    if (SleepUntil && A_TickCount < SleepUntil) {
        remaining := Ceil((SleepUntil - A_TickCount) / 1000.0)
        extra := "`n(Sleeping: " remaining "s remaining)"
    }

    return "Available commit: " vm.availMB " MB of " vm.totalMB " MB"
        . "`nAvailable: " vm.availPct "%   (threshold: " ThresholdPct "%)"
        . extra
        . "`n`nTip: Right-click this window for options, or use the tray icon."
}

GetAlertHwnd() {
    global AlertGui
    try return AlertGui.Hwnd
    catch
        return 0
}

AlertContextMenu(*) {
    BuildContextMenu().Show()
}

; ======================================================================
; Help window
; ======================================================================
ShowHelp(*) {
    global HelpGui
    if IsObject(HelpGui) {
        HelpGui.Show()
        return
    }

    g := Gui("+Resize +MinSize520x360", "Virtual Memory Monitor - Help")
    HelpGui := g
    g.MarginX := 10, g.MarginY := 10
    g.SetFont("s9", "Segoe UI")

    txt := GetHelpText()
    g.AddEdit("vHelpTxt ReadOnly -Wrap w760 h420", txt)

    g.AddButton("w120", "Close").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Size", HelpSize)

    g.Show()
}

HelpSize(guiObj, minMax, width, height) {
    if (minMax = 1)
        return
    try {
        guiObj["HelpTxt"].Move(,, width - 20, height - 60)
    }
}

GetHelpText() {
    global ThresholdPct, Hysteresis, PollMs, TipMs, StartupEnabled
    return
(
"Virtual Memory Low Warning (AHK v2.0.19)

What it monitors:
- SYSTEM COMMIT (Windows 'virtual memory' warning resource)
- Available commit and commit limit from GlobalMemoryStatusEx (ullAvailPageFile / ullTotalPageFile)

Tray icon colors:
- Green:  Available % >= Threshold + Hysteresis
- Yellow: Threshold <= Available % < Threshold + Hysteresis
- Red:    Available % < Threshold
- Pause overlay (||): Alerts are temporarily suppressed via Sleep (monitoring continues)

Alert window:
- Appears when Available % falls below Threshold.
- Beeps and flashes taskbar once when it first triggers.
- Dismiss: hides the alert window only (does not enable Sleep).
- Sleep: hides/suppresses alerts for the selected duration.

Menus:
- Right-click tray icon or alert window for:
  Threshold / Show breakdown / Show per-proc VM / Help / Start with Windows / Exit

Per-process windows:
- 'Show current per-process VM usage' shows Commit MB (PrivateUsage) by process.
- 'Show breakdown' shows Commit MB, Pagefile MB, and WorkingSet MB.

Settings:
- Threshold is saved to INI next to the script: VirtualMemoryLowWarning.ini
- Start with Windows is also saved there.
- Current values:
    Threshold: " ThresholdPct "%
    Hysteresis: " Hysteresis "%
    Poll interval: " PollMs " ms
    Tooltip refresh: " TipMs " ms
    Startup: " (StartupEnabled ? "On" : "Off") "
"
)
}

; ======================================================================
; Breakdown window (Commit/Pagefile/WorkingSet)
; ======================================================================
ShowBreakdown(*) {
    global BreakdownGui
    rows := GetProcessBreakdown()
    if !IsObject(rows) {
        MsgBox("Could not query process breakdown.", "Breakdown", 48)
        return
    }

    if IsObject(BreakdownGui) {
        FillBreakdown(rows)
        BreakdownGui.Show()
        return
    }

    g := Gui("+Resize +MinSize600x320", "Process memory breakdown (commit)")
    BreakdownGui := g
    g.MarginX := 10, g.MarginY := 10
    g.SetFont("s9", "Segoe UI")

    g.AddText("vHdr w820", "Sorted by Commit MB (highest first).  Snapshot: " A_Now)
    g.AddListView("vLV w820 h380 Grid -Multi", ["Process", "PID", "Commit MB", "Pagefile MB", "WorkingSet MB"])

    g.AddButton("w120", "Refresh").OnEvent("Click", RefreshBreakdown)
    g.AddButton("x+10 w120", "Close").OnEvent("Click", (*) => g.Destroy())

    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Size", BreakdownSize)

    FillBreakdown(rows)
    g.Show()
}

RefreshBreakdown(*) {
    global BreakdownGui
    if !IsObject(BreakdownGui)
        return
    rows := GetProcessBreakdown()
    if !IsObject(rows)
        return
    FillBreakdown(rows)
}

FillBreakdown(rows) {
    global BreakdownGui
    if !IsObject(BreakdownGui)
        return

    BreakdownGui["Hdr"].Text := "Sorted by Commit MB (highest first).  Snapshot: " A_Now

    lv := BreakdownGui["LV"]
    lv.Delete()
    for r in rows
        lv.Add("", r.name, r.pid, r.commitMB, r.pagefileMB, r.wsMB)

    lv.ModifyCol(1, 300)
    lv.ModifyCol(2, 70)
    lv.ModifyCol(3, 100)
    lv.ModifyCol(4, 110)
    lv.ModifyCol(5, 120)
}

BreakdownSize(guiObj, minMax, width, height) {
    if (minMax = 1)
        return
    try {
        guiObj["Hdr"].Move(,, width - 20)
        guiObj["LV"].Move(,, width - 20, height - 90)
    }
}

; ======================================================================
; VM-Only window (Current per-process COMMIT MB), refreshable + auto refresh
; ======================================================================
ShowVMOnly(*) {
    global VMOnlyGui

    rows := GetProcessVMOnly()
    if !IsObject(rows) {
        MsgBox("Could not query per-process VM usage.", "Per-process VM", 48)
        return
    }

    if IsObject(VMOnlyGui) {
        FillVMOnly(rows)
        VMOnlyGui.Show()
        return
    }

    g := Gui("+Resize +MinSize520x300", "Per-process VM usage (commit)")
    VMOnlyGui := g
    g.MarginX := 10, g.MarginY := 10
    g.SetFont("s9", "Segoe UI")

    g.AddText("vHdr w760", "Sorted by Commit MB (highest first).  Snapshot: " A_Now)
    g.AddListView("vLV w760 h360 Grid -Multi", ["Process", "PID", "Commit MB"])

    g.AddCheckbox("vAuto", "Auto refresh (2s)").Value := 1
    g.AddButton("x+10 w120", "Refresh").OnEvent("Click", RefreshVMOnly)
    g.AddButton("x+10 w120", "Close").OnEvent("Click", CloseVMOnly)

    g.OnEvent("Close", CloseVMOnly)
    g.OnEvent("Size", VMOnlySize)

    FillVMOnly(rows)
    g.Show()

    StartVMOnlyTimer()
}

CloseVMOnly(*) {
    global VMOnlyGui
    StopVMOnlyTimer()
    if IsObject(VMOnlyGui) {
        try VMOnlyGui.Destroy()
        VMOnlyGui := 0
    }
}

StartVMOnlyTimer() {
    global VMOnlyGui
    if !IsObject(VMOnlyGui)
        return
    SetTimer(VMOnlyTick, 2000)
}

StopVMOnlyTimer() {
    SetTimer(VMOnlyTick, 0)
}

VMOnlyTick(*) {
    global VMOnlyGui
    if !IsObject(VMOnlyGui)
        return
    try {
        if (VMOnlyGui["Auto"].Value != 1)
            return
    } catch {
        return
    }
    RefreshVMOnly()
}

RefreshVMOnly(*) {
    global VMOnlyGui
    if !IsObject(VMOnlyGui)
        return
    rows := GetProcessVMOnly()
    if !IsObject(rows)
        return
    FillVMOnly(rows)
}

FillVMOnly(rows) {
    global VMOnlyGui
    if !IsObject(VMOnlyGui)
        return

    VMOnlyGui["Hdr"].Text := "Sorted by Commit MB (highest first).  Snapshot: " A_Now

    lv := VMOnlyGui["LV"]
    lv.Delete()
    for r in rows
        lv.Add("", r.name, r.pid, r.commitMB)

    lv.ModifyCol(1, 320)
    lv.ModifyCol(2, 70)
    lv.ModifyCol(3, 110)
}

VMOnlySize(guiObj, minMax, width, height) {
    if (minMax = 1)
        return
    try {
        guiObj["Hdr"].Move(,, width - 20)
        guiObj["LV"].Move(,, width - 20, height - 110)
    }
}

; ======================================================================
; Per-process memory
; ======================================================================
GetProcessBreakdown() {
    rows := GetProcMemRows()
    if !IsObject(rows) || rows.Length = 0
        return 0
    return SortRowsBy(rows, "commitMB", true)
}

GetProcessVMOnly() {
    rows := GetProcMemRows()
    if !IsObject(rows) || rows.Length = 0
        return 0
    return SortRowsBy(rows, "commitMB", true)
}

GetProcMemRows() {
    rows := []

    TH32CS_SNAPPROCESS := 0x00000002
    hSnap := DllCall("Kernel32.dll\CreateToolhelp32Snapshot", "UInt", TH32CS_SNAPPROCESS, "UInt", 0, "Ptr")
    if (hSnap = 0 || hSnap = -1 || hSnap = 0xFFFFFFFFFFFFFFFF)
        return 0

    peSize  := (A_PtrSize = 8) ? 568 : 556
    pidOff  := 8
    nameOff := (A_PtrSize = 8) ? 40 : 36

    pe := Buffer(peSize, 0)
    NumPut("UInt", peSize, pe, 0)

    ok := DllCall("Kernel32.dll\Process32FirstW", "Ptr", hSnap, "Ptr", pe.Ptr, "Int")
    if !ok {
        DllCall("Kernel32.dll\CloseHandle", "Ptr", hSnap)
        return 0
    }

    while ok {
        pid  := NumGet(pe, pidOff, "UInt")
        name := StrGet(pe.Ptr + nameOff, 260, "UTF-16")

        if (pid != 0) {
            mem := GetProcessMemory(pid)
            if IsObject(mem) {
                rows.Push({
                    pid: pid,
                    name: name,
                    commitMB: mem.commitMB,
                    pagefileMB: mem.pagefileMB,
                    wsMB: mem.wsMB
                })
            }
        }

        ok := DllCall("Kernel32.dll\Process32NextW", "Ptr", hSnap, "Ptr", pe.Ptr, "Int")
    }

    DllCall("Kernel32.dll\CloseHandle", "Ptr", hSnap)
    return rows
}

GetProcessMemory(pid) {
    access1 := 0x1000
    access2 := 0x0400 | 0x0010

    hProc := DllCall("Kernel32.dll\OpenProcess", "UInt", access1, "Int", false, "UInt", pid, "Ptr")
    if !hProc
        hProc := DllCall("Kernel32.dll\OpenProcess", "UInt", access2, "Int", false, "UInt", pid, "Ptr")
    if !hProc
        return 0

    pmcSize := (A_PtrSize = 8) ? 80 : 44
    pmc := Buffer(pmcSize, 0)
    NumPut("UInt", pmcSize, pmc, 0)

    ok := DllCall("Psapi.dll\GetProcessMemoryInfo", "Ptr", hProc, "Ptr", pmc.Ptr, "UInt", pmcSize, "Int")
    DllCall("Kernel32.dll\CloseHandle", "Ptr", hProc)

    if !ok
        return 0

    off := 8
    ptr := A_PtrSize

    ws       := NumGet(pmc, off + 1*ptr, "UPtr")
    pagefile := NumGet(pmc, off + 6*ptr, "UPtr")
    priv     := NumGet(pmc, off + 8*ptr, "UPtr")

    return {
        wsMB: Round(ws/1024/1024, 1),
        pagefileMB: Round(pagefile/1024/1024, 1),
        commitMB: Round(priv/1024/1024, 1)
    }
}

SortRowsBy(rows, key, desc := true) {
    n := rows.Length
    Loop n {
        i := A_Index
        best := i
        bestVal := rows[i].HasProp(key) ? (rows[i].%key% + 0) : 0

        j := i + 1
        while (j <= n) {
            v := rows[j].HasProp(key) ? (rows[j].%key% + 0) : 0
            if (desc ? (v > bestVal) : (v < bestVal))
                best := j, bestVal := v
            j++
        }
        if (best != i) {
            tmp := rows[i]
            rows[i] := rows[best]
            rows[best] := tmp
        }
    }
    return rows
}

; ======================================================================
; Tray icon creation (solid-color 16x16 icons, optional pause overlay)
; ======================================================================
InitIcons() {
    global IconGreen, IconYellow, IconRed
    global IconGreenSleep, IconYellowSleep, IconRedSleep

    IconGreen  := CreateSolidIcon(0x2ECC71, false)
    IconYellow := CreateSolidIcon(0xF1C40F, false)
    IconRed    := CreateSolidIcon(0xE74C3C, false)

    IconGreenSleep  := CreateSolidIcon(0x2ECC71, true)
    IconYellowSleep := CreateSolidIcon(0xF1C40F, true)
    IconRedSleep    := CreateSolidIcon(0xE74C3C, true)
}

CleanupIcons(*) {
    global IconGreen, IconYellow, IconRed
    global IconGreenSleep, IconYellowSleep, IconRedSleep

    for h in [IconGreen, IconYellow, IconRed, IconGreenSleep, IconYellowSleep, IconRedSleep] {
        if (h)
            try DllCall("User32.dll\DestroyIcon", "Ptr", h)
    }
}

CreateSolidIcon(rgb, drawPause := false, w := 16, h := 16) {
    r := (rgb >> 16) & 0xFF
    g := (rgb >> 8) & 0xFF
    b := rgb & 0xFF
    pixel := (0xFF << 24) | (r << 16) | (g << 8) | b

    biSize := 124
    bi := Buffer(biSize, 0)
    NumPut("UInt", biSize, bi, 0)
    NumPut("Int",  w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    NumPut("UInt", 3, bi, 16)
    NumPut("UInt", 0x00FF0000, bi, 40)
    NumPut("UInt", 0x0000FF00, bi, 44)
    NumPut("UInt", 0x000000FF, bi, 48)
    NumPut("UInt", 0xFF000000, bi, 52)

    ppvBits := 0
    hbmColor := DllCall("Gdi32.dll\CreateDIBSection"
        , "Ptr", 0
        , "Ptr", bi.Ptr
        , "UInt", 0
        , "Ptr*", &ppvBits
        , "Ptr", 0
        , "UInt", 0
        , "Ptr")

    if !hbmColor
        return 0

    total := w * h
    Loop total
        NumPut("UInt", pixel, ppvBits + (A_Index - 1) * 4)

    if drawPause {
        white := 0xFFFFFFFF
        black := 0xFF000000
        SetPx := (x, y, argb) => (x>=0 && x<w && y>=0 && y<h) ? NumPut("UInt", argb, ppvBits + (y*w + x)*4) : 0

        x0 := w - 7
        y0 := 2
        barH := 9

        Loop (barH + 2) {
            yy := (y0 - 1) + (A_Index - 1)
            Loop 7 {
                xx := (x0 - 1) + (A_Index - 1)
                if (yy = y0 - 1 || yy = y0 + barH || xx = x0 - 1 || xx = x0 + 5)
                    SetPx(xx, yy, black)
            }
        }

        Loop barH {
            yy := y0 + (A_Index - 1)
            SetPx(x0,   yy, white)
            SetPx(x0+1, yy, white)
        }
        x1 := x0 + 3
        Loop barH {
            yy := y0 + (A_Index - 1)
            SetPx(x1,   yy, white)
            SetPx(x1+1, yy, white)
        }
    }

    hbmMask := DllCall("Gdi32.dll\CreateBitmap", "Int", w, "Int", h, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    if !hbmMask {
        DllCall("Gdi32.dll\DeleteObject", "Ptr", hbmColor)
        return 0
    }

    ii := Buffer(8 + A_PtrSize*2 + 8, 0)
    NumPut("Int", 1, ii, 0)
    NumPut("UInt", 0, ii, 4)
    NumPut("UInt", 0, ii, 8)
    NumPut("Ptr", hbmMask, ii, 12)
    NumPut("Ptr", hbmColor, ii, 12 + A_PtrSize)

    hIcon := DllCall("User32.dll\CreateIconIndirect", "Ptr", ii.Ptr, "Ptr")

    DllCall("Gdi32.dll\DeleteObject", "Ptr", hbmMask)
    DllCall("Gdi32.dll\DeleteObject", "Ptr", hbmColor)

    return hIcon
}
