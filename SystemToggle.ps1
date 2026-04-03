#Requires -Version 5.1

# ── Admin self-elevation ──────────────────────────────────────────────────────
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process PowerShell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

# ── Config ────────────────────────────────────────────────────────────────────
$ScriptDir = Split-Path -Parent $PSCommandPath
$StateFile = Join-Path $ScriptDir "MSI_mode.txt"
$LogFile   = Join-Path $ScriptDir "MSI_Toggle_Log.txt"

# ── Helpers ───────────────────────────────────────────────────────────────────
function Get-CurrentMode {
    if (Test-Path $StateFile) { return (Get-Content $StateFile -Raw).Trim() }
    return "UNKNOWN"
}

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Add-Content -Path $LogFile -Value "[$timestamp] $Message"
}

function Invoke-Bcdedit {
    param([string[]]$BcdArgs)
    $null = & bcdedit @BcdArgs 2>&1
}

# ── BCD functions ─────────────────────────────────────────────────────────────
function Set-BcdGaming {
    Write-Host "  [1/7] BCD - Disabling hypervisor..."
    Invoke-Bcdedit '/set', '{current}', 'hypervisorlaunchtype', 'off'
    Write-Host "  [2/7] BCD - Setting integrity/signing flags..."
    Invoke-Bcdedit '/set', '{current}', 'nointegritychecks', 'on'
    Invoke-Bcdedit '/set', '{current}', 'loadoptions', 'DDISABLE_INTEGRITY_CHECKS'
    Invoke-Bcdedit '/set', '{current}', 'testsigning', 'on'
}

function Set-BcdWork {
    Write-Host "  [1/6] BCD - Restoring hypervisor..."
    Invoke-Bcdedit '/set', '{current}', 'hypervisorlaunchtype', 'auto'
    Write-Host "  [2/6] BCD - Restoring integrity checks..."
    Invoke-Bcdedit '/set', '{current}', 'nointegritychecks', 'off'
    Invoke-Bcdedit '/deletevalue', '{current}', 'loadoptions'
    Invoke-Bcdedit '/set', '{current}', 'testsigning', 'off'
}

# ── Registry functions ────────────────────────────────────────────────────────
function Set-RegistryGaming {
    Write-Host "  [3/7] Registry - Disabling VBS + HVCI..."
    $dg   = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"
    $hvci = "$dg\Scenarios\HypervisorEnforcedCodeIntegrity"
    $cg   = "$dg\Scenarios\CredentialGuard"

    Set-ItemProperty -Path $dg -Name "EnableVirtualizationBasedSecurity" -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $dg -Name "RequirePlatformSecurityFeatures"   -Value 0 -Type DWord -Force
    if (-not (Test-Path $hvci)) { New-Item -Path $hvci -Force | Out-Null }
    Set-ItemProperty -Path $hvci -Name "Enabled"      -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $hvci -Name "WasEnabledBy" -Value 0 -Type DWord -Force
    if (-not (Test-Path $cg))   { New-Item -Path $cg   -Force | Out-Null }
    Set-ItemProperty -Path $cg  -Name "Enabled"       -Value 0 -Type DWord -Force
}

function Set-RegistryWork {
    Write-Host "  [3/6] Registry - Re-enabling VBS + HVCI..."
    $dg   = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"
    $hvci = "$dg\Scenarios\HypervisorEnforcedCodeIntegrity"
    $cg   = "$dg\Scenarios\CredentialGuard"

    Set-ItemProperty -Path $dg -Name "EnableVirtualizationBasedSecurity" -Value 1 -Type DWord -Force
    Set-ItemProperty -Path $dg -Name "RequirePlatformSecurityFeatures"   -Value 1 -Type DWord -Force
    if (-not (Test-Path $hvci)) { New-Item -Path $hvci -Force | Out-Null }
    Set-ItemProperty -Path $hvci -Name "Enabled" -Value 1 -Type DWord -Force
    if (-not (Test-Path $cg))   { New-Item -Path $cg   -Force | Out-Null }
    Set-ItemProperty -Path $cg  -Name "Enabled"  -Value 1 -Type DWord -Force
}

# ── DISM functions ────────────────────────────────────────────────────────────
function Set-DismGaming {
    Write-Host "  [4/7] DISM - Disabling Hyper-V features..."
    $null = & dism /online /disable-feature /featurename:Microsoft-Hyper-V-All /norestart 2>&1
    $null = & dism /online /disable-feature /featurename:VirtualMachinePlatform  /norestart 2>&1
    $null = & dism /online /disable-feature /featurename:HypervisorPlatform      /norestart 2>&1
}

function Set-DismWork {
    Write-Host "  [4/6] DISM - Enabling Hyper-V features..."
    $null = & dism /online /enable-feature /featurename:Microsoft-Hyper-V-All /all /norestart 2>&1
    $null = & dism /online /enable-feature /featurename:VirtualMachinePlatform     /norestart 2>&1
    $null = & dism /online /enable-feature /featurename:HypervisorPlatform         /norestart 2>&1
}

# ── WMI BCD: set DisableIntegrityChecks on current boot entry ─────────────────
function Set-DseDisabled {
    param([bool]$Disabled)
    try {
        # Enumerate BCD objects via WMI (same underlying API as Windows Boot Manager)
        $bcdObjects = Get-WmiObject -Namespace root\wmi -Class BcdObject -ErrorAction Stop

        # Resolve {current} GUID from bcdedit output
        $bcdOutput   = & bcdedit /enum '{current}' 2>&1 | Out-String
        $guidMatch   = [regex]::Match($bcdOutput, 'identifier\s+\{([^}]+)\}')
        $currentGuid = if ($guidMatch.Success) { $guidMatch.Groups[1].Value } else { $null }

        # Find the matching WMI object (WMI stores GUIDs without braces)
        $target = if ($currentGuid) {
            $bcdObjects | Where-Object { $_.Id -ieq $currentGuid } | Select-Object -First 1
        }

        # Fallback: first Windows Boot Loader type object (0x10200003)
        if (-not $target) {
            $target = $bcdObjects |
                      Where-Object { $_.Type -eq 0x10200003 } |
                      Select-Object -First 1
        }

        if (-not $target) {
            Write-Host "  [WMI] Could not locate current boot entry." -ForegroundColor Yellow
            return $false
        }

        # 0x16000048 = BcdOSLoaderBoolean_DisableIntegrityChecks
        $result = $target.SetBooleanElement(0x16000048, $Disabled)

        # ReturnValue is 0 (WBEM_S_NO_ERROR) on success; some builds return $true
        $ok = ($result.ReturnValue -eq 0) -or ($result.ReturnValue -eq $true)
        if ($ok) {
            Write-Host "  [WMI] DSE flag set successfully." -ForegroundColor Green
        } else {
            Write-Host "  [WMI] SetBooleanElement returned: $($result.ReturnValue)" -ForegroundColor Yellow
        }
        return $ok
    }
    catch {
        Write-Host "  [WMI] Exception: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }
}

# ── Mode actions ──────────────────────────────────────────────────────────────
function Invoke-GamingMode {
    Clear-Host
    Write-Host ""
    Write-Host "  [ SWITCHING TO GAMING MODE... ]"
    Write-Host ""

    Set-BcdGaming
    Set-RegistryGaming
    Set-DismGaming

    Write-Host "  [5/7] WMI BCD - Setting DSE off for next boot..."
    $wmiOk = Set-DseDisabled -Disabled $true

    Write-Host "  [6/7] Saving mode..."
    Set-Content -Path $StateFile -Value "GAMING" -NoNewline
    Write-Log "Switched to GAMING MODE"

    Write-Host "  [7/7] Restarting..."
    Write-Host ""

    if ($wmiOk) {
        Write-Host "  +=======================================+"
        Write-Host "  |   GAMING MODE SET.                   |"
        Write-Host "  |   Restarting in 5 seconds...         |"
        Write-Host "  |   No F8 / Startup Settings needed.   |"
        Write-Host "  +=======================================+"
        Write-Host ""
        Start-Sleep -Seconds 5
        & shutdown /r /f /t 0
    } else {
        Write-Host "  +=======================================+"
        Write-Host "  |   GAMING MODE SET.                   |"
        Write-Host "  |   WMI unavailable - advanced restart.|"
        Write-Host "  |   After reboot select:               |"
        Write-Host "  |   Troubleshoot > Startup Settings    |"
        Write-Host "  |   > Restart > press 7                |"
        Write-Host "  +=======================================+"
        Write-Host ""
        Start-Sleep -Seconds 5
        & shutdown /r /o /f /t 0
    }
}

function Invoke-WorkMode {
    Clear-Host
    Write-Host ""
    Write-Host "  [ SWITCHING TO WORK MODE... ]"
    Write-Host ""

    Set-BcdWork
    Set-RegistryWork
    Set-DismWork

    Write-Host "  [5/6] Saving mode..."
    Set-Content -Path $StateFile -Value "WORK" -NoNewline
    Write-Log "Switched to WORK MODE"

    Write-Host "  [6/6] Restarting..."
    Write-Host ""
    Write-Host "  +=======================================+"
    Write-Host "  |   WORK MODE SET.                     |"
    Write-Host "  |   Restarting in 5 seconds...         |"
    Write-Host "  +=======================================+"
    Write-Host ""
    Start-Sleep -Seconds 5
    & shutdown /r /f /t 0
}

# ── Menu ──────────────────────────────────────────────────────────────────────
function Show-Menu {
    $mode = Get-CurrentMode
    Clear-Host
    Write-Host ""
    Write-Host "  +=======================================+"
    Write-Host "  |       MSI SYSTEM TOGGLE              |"
    Write-Host "  +=======================================+"
    Write-Host "  |                                       |"
    Write-Host ("  |   Current Mode:  {0,-21}|" -f $mode)
    Write-Host "  |                                       |"
    Write-Host "  +=======================================+"
    Write-Host "  |                                       |"
    Write-Host "  |   1. Switch to GAMING MODE            |"
    Write-Host "  |   2. Switch to WORK MODE              |"
    Write-Host "  |   3. EXIT                             |"
    Write-Host "  |                                       |"
    Write-Host "  +=======================================+"
    Write-Host ""
}

# ── Main loop ─────────────────────────────────────────────────────────────────
while ($true) {
    Show-Menu
    $choice = Read-Host "  Select (1-3)"
    switch ($choice) {
        "1" { Invoke-GamingMode }
        "2" { Invoke-WorkMode }
        "3" { exit 0 }
    }
}
