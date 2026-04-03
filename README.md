# MSI System Toggle

Switches your PC between **WORK MODE** (Hyper-V on, full security) and **GAMING MODE** (Hyper-V off, DSE disabled) without the manual F8 / Startup Settings dance.

---

## Requirements

- Windows 10 / 11
- Secure Boot can stay **ON**
- Run as **Administrator** (the script handles this automatically)

---

## How to Use

1. Double-click **`Launch.bat`**
2. Click **Yes** on the UAC prompt
3. Pick your mode:

```
  +=======================================+
  |       MSI SYSTEM TOGGLE              |
  +=======================================+
  |   Current Mode:  WORK                |
  +=======================================+
  |   1. Switch to GAMING MODE           |
  |   2. Switch to WORK MODE             |
  |   3. EXIT                            |
  +=======================================+
```

4. The script runs all changes and **auto-restarts in 5 seconds** — no input needed after selection.

---

## What Each Mode Does

### GAMING MODE
Disables everything that blocks cracked games:

| Step | Action |
|------|--------|
| BCD  | `hypervisorlaunchtype off`, `nointegritychecks on`, `testsigning on` |
| Registry | Disables VBS, HVCI, CredentialGuard |
| DISM | Disables Hyper-V, VirtualMachinePlatform, HypervisorPlatform |
| WMI BCD | Sets `DisableIntegrityChecks` flag via WMI (bypasses Secure Boot restriction) |
| Restart | **Plain auto-restart** — no Startup Settings needed |

> If WMI fails on your machine, the script falls back to `shutdown /r /o` which auto-restarts into WinRE. Navigate: **Troubleshoot → Startup Settings → Restart → press 7**. This is rare.

### WORK MODE
Re-enables everything for virtualization and development:

| Step | Action |
|------|--------|
| BCD  | `hypervisorlaunchtype auto`, `nointegritychecks off`, `testsigning off` |
| Registry | Re-enables VBS, HVCI, CredentialGuard |
| DISM | Re-enables Hyper-V, VirtualMachinePlatform, HypervisorPlatform |
| Restart | **Plain auto-restart** |

---

## Files

| File | Purpose |
|------|---------|
| `Launch.bat` | Double-click launcher — runs `SystemToggle.ps1` with correct permissions |
| `SystemToggle.ps1` | Main script — all toggle logic lives here |
| `MSI_mode.txt` | Tracks current mode (`WORK` or `GAMING`) |
| `MSI_Toggle_Log.txt` | Timestamped log of every mode switch |

---

## Troubleshooting

**Game still fails after gaming mode restart?**
Check if the WMI step printed `[WMI] DSE flag set successfully.` (green). If it said `[WMI] Exception:` instead, use the WinRE fallback: restart into WinRE → Troubleshoot → Startup Settings → Restart → press 7.

**Script won't run / execution policy error?**
Always launch via `Launch.bat`, not by double-clicking the `.ps1` directly. The bat file sets `-ExecutionPolicy Bypass` automatically.

**UAC prompt doesn't appear?**
Right-click `Launch.bat` → Run as administrator.
