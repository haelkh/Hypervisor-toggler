#Requires -Version 5.1

# Admin self-elevation
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process PowerShell -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"') -Verb RunAs
    exit
}

# Config
$ScriptDir = Split-Path -Parent $PSCommandPath
$StateFile = Join-Path $ScriptDir 'MSI_mode.txt'
$LogFile   = Join-Path $ScriptDir 'MSI_Toggle_Log.txt'

# Helpers
function Get-CurrentMode {
    if (Test-Path $StateFile) { return (Get-Content $StateFile -Raw).Trim() }
    return 'UNKNOWN'
}

function Write-Log {
    param([string]$Message)
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -Path $LogFile -Value ('[' + $ts + '] ' + $Message)
}

function Invoke-Bcdedit {
    param([string[]]$BcdArgs)
    $null = & bcdedit @BcdArgs 2>&1
}

# BCD
function Set-BcdGaming {
    Write-Host '  [1/7] BCD - Disabling hypervisor...'
    Invoke-Bcdedit '/set', '{current}', 'hypervisorlaunchtype', 'off'
    Write-Host '  [2/7] BCD - Setting integrity/signing/advancedoptions flags...'
    Invoke-Bcdedit '/set', '{current}', 'nointegritychecks', 'on'
    Invoke-Bcdedit '/set', '{current}', 'loadoptions', 'DDISABLE_INTEGRITY_CHECKS'
    Invoke-Bcdedit '/set', '{current}', 'testsigning', 'on'
    Invoke-Bcdedit '/set', '{current}', 'advancedoptions', 'on'
}

function Set-BcdWork {
    Write-Host '  [1/6] BCD - Restoring hypervisor...'
    Invoke-Bcdedit '/set', '{current}', 'hypervisorlaunchtype', 'auto'
    Write-Host '  [2/6] BCD - Restoring integrity checks...'
    Invoke-Bcdedit '/set', '{current}', 'nointegritychecks', 'off'
    Invoke-Bcdedit '/deletevalue', '{current}', 'loadoptions'
    Invoke-Bcdedit '/set', '{current}', 'testsigning', 'off'
    Invoke-Bcdedit '/deletevalue', '{current}', 'advancedoptions'
}

# Registry
function Set-RegistryGaming {
    Write-Host '  [3/7] Registry - Disabling VBS + HVCI...'
    $dg   = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    $hvci = $dg + '\Scenarios\HypervisorEnforcedCodeIntegrity'
    $cg   = $dg + '\Scenarios\CredentialGuard'
    Set-ItemProperty -Path $dg -Name 'EnableVirtualizationBasedSecurity' -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $dg -Name 'RequirePlatformSecurityFeatures'   -Value 0 -Type DWord -Force
    if (-not (Test-Path $hvci)) { New-Item -Path $hvci -Force | Out-Null }
    Set-ItemProperty -Path $hvci -Name 'Enabled'      -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $hvci -Name 'WasEnabledBy' -Value 0 -Type DWord -Force
    if (-not (Test-Path $cg))   { New-Item -Path $cg   -Force | Out-Null }
    Set-ItemProperty -Path $cg  -Name 'Enabled'       -Value 0 -Type DWord -Force
}

function Set-RegistryWork {
    Write-Host '  [3/6] Registry - Re-enabling VBS + HVCI...'
    $dg   = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    $hvci = $dg + '\Scenarios\HypervisorEnforcedCodeIntegrity'
    $cg   = $dg + '\Scenarios\CredentialGuard'
    Set-ItemProperty -Path $dg -Name 'EnableVirtualizationBasedSecurity' -Value 1 -Type DWord -Force
    Set-ItemProperty -Path $dg -Name 'RequirePlatformSecurityFeatures'   -Value 1 -Type DWord -Force
    if (-not (Test-Path $hvci)) { New-Item -Path $hvci -Force | Out-Null }
    Set-ItemProperty -Path $hvci -Name 'Enabled' -Value 1 -Type DWord -Force
    if (-not (Test-Path $cg))   { New-Item -Path $cg   -Force | Out-Null }
    Set-ItemProperty -Path $cg  -Name 'Enabled'  -Value 1 -Type DWord -Force
}

# DISM
function Set-DismGaming {
    Write-Host '  [4/7] DISM - Disabling Hyper-V features...'
    $null = & dism /online /disable-feature /featurename:Microsoft-Hyper-V-All /norestart 2>&1
    $null = & dism /online /disable-feature /featurename:VirtualMachinePlatform  /norestart 2>&1
    $null = & dism /online /disable-feature /featurename:HypervisorPlatform      /norestart 2>&1
}

function Set-DismWork {
    Write-Host '  [4/6] DISM - Enabling Hyper-V features...'
    $null = & dism /online /enable-feature /featurename:Microsoft-Hyper-V-All /all /norestart 2>&1
    $null = & dism /online /enable-feature /featurename:VirtualMachinePlatform     /norestart 2>&1
    $null = & dism /online /enable-feature /featurename:HypervisorPlatform         /norestart 2>&1
}

# WMI BCD - attempt to set DisableIntegrityChecks (works when Secure Boot is OFF)
function Get-CurrentBcdGuid {
    $out = & bcdedit /enum '{current}' 2>&1 | Out-String
    $m = [regex]::Match($out, 'identifier\s+\{([^}]+)\}')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Set-DseDisabled {
    param([bool]$Disabled)
    $guid = Get-CurrentBcdGuid

    # Attempt 1: legacy WMI
    try {
        $objs = Get-WmiObject -Namespace root\wmi -Class BcdObject -ErrorAction Stop
        $t = if ($guid) { $objs | Where-Object { $_.Id -ieq $guid } | Select-Object -First 1 }
        if (-not $t) { $t = $objs | Where-Object { $_.Type -eq 0x10200003 } | Select-Object -First 1 }
        if ($t) {
            $r = $t.SetBooleanElement(0x16000048, $Disabled)
            $ok = ($r.ReturnValue -eq 0) -or ($r.ReturnValue -eq $true)
            if ($ok) { Write-Host '  [WMI] DSE flag set successfully.' -ForegroundColor Green; return $true }
            Write-Host ('  [WMI] Returned ' + $r.ReturnValue + ' - trying CIM...') -ForegroundColor Yellow
        }
    } catch {
        Write-Host ('  [WMI] ' + $_.Exception.Message + ' - trying CIM...') -ForegroundColor Yellow
    }

    # Attempt 2: modern CIM
    try {
        $objs = Get-CimInstance -Namespace root\wmi -ClassName BcdObject -ErrorAction Stop
        $t = if ($guid) { $objs | Where-Object { $_.Id -ieq $guid } | Select-Object -First 1 }
        if (-not $t) { $t = $objs | Where-Object { $_.Type -eq 0x10200003 } | Select-Object -First 1 }
        if (-not $t) { Write-Host '  [CIM] Boot entry not found.' -ForegroundColor Yellow; return $false }
        $r = Invoke-CimMethod -InputObject $t -MethodName 'SetBooleanElement' `
               -Arguments @{ Type = [uint32]0x16000048; Boolean = $Disabled } -ErrorAction Stop
        $ok = ($r.ReturnValue -eq 0) -or ($r.ReturnValue -eq $true)
        if ($ok) { Write-Host '  [CIM] DSE flag set successfully.' -ForegroundColor Green; return $true }
        Write-Host ('  [CIM] Returned ' + $r.ReturnValue) -ForegroundColor Yellow
        return $false
    } catch {
        Write-Host ('  [CIM] ' + $_.Exception.Message) -ForegroundColor Yellow
        return $false
    }
}

# Cancellable countdown restart
function Invoke-CountdownRestart {
    param([bool]$UseWinRE = $false)
    Write-Host '  Press any key to CANCEL...' -ForegroundColor Cyan
    Write-Host ''
    
    # Flush pending key presses
    while ([Console]::KeyAvailable) {
        $null = [Console]::ReadKey($true)
    }

    for ($i = 10; $i -ge 1; $i--) {
        Write-Host ("`r  Restarting in $i seconds...  ") -NoNewline
        Start-Sleep -Milliseconds 950
        if ([Console]::KeyAvailable) {
            $null = [Console]::ReadKey($true)
            Write-Host "`r  Restart CANCELLED.          " -ForegroundColor Yellow
            Write-Host ''
            Write-Host '  Changes are saved - they apply on your next manual restart.' -ForegroundColor Yellow
            Write-Host ''
            Read-Host '  Press Enter to return to menu'
            return
        }
    }
    Write-Host ''
    if ($UseWinRE) {
        & shutdown /r /o /f /t 1
    } else {
        & shutdown /r /f /t 0
    }
}

# Mode actions
function Invoke-GamingMode {
    Clear-Host
    Write-Host ''
    Write-Host '  [ SWITCHING TO GAMING MODE... ]'
    Write-Host ''
    Set-BcdGaming
    Set-RegistryGaming
    Set-DismGaming
    Write-Host '  [5/7] WMI BCD - Attempting DSE flag...'
    $wmiOk = Set-DseDisabled -Disabled $true
    Write-Host '  [6/7] Saving mode...'
    Set-Content -Path $StateFile -Value 'GAMING' -NoNewline
    Write-Log 'Switched to GAMING MODE'
    Write-Host '  [7/7] Restarting...'
    Write-Host ''
    if ($wmiOk) {
        Write-Host '  GAMING MODE SET - no Startup Settings needed.' -ForegroundColor Green
    } else {
        Write-Host '  GAMING MODE SET.' -ForegroundColor Green
        Write-Host '  Startup Settings will appear at boot - just press 7.' -ForegroundColor Cyan
    }
    Write-Host ''
    Invoke-CountdownRestart -UseWinRE $false
}

function Invoke-WorkMode {
    Clear-Host
    Write-Host ''
    Write-Host '  [ SWITCHING TO WORK MODE... ]'
    Write-Host ''
    Set-BcdWork
    Set-RegistryWork
    Set-DismWork
    Write-Host '  [5/6] Saving mode...'
    Set-Content -Path $StateFile -Value 'WORK' -NoNewline
    Write-Log 'Switched to WORK MODE'
    Write-Host '  [6/6] Restarting...'
    Write-Host ''
    Write-Host '  WORK MODE SET.' -ForegroundColor Green
    Write-Host ''
    Invoke-CountdownRestart -UseWinRE $false
}

# Menu
function Show-Menu {
    $mode = Get-CurrentMode
    Clear-Host
    Write-Host ''
    Write-Host '  ======================================='
    Write-Host '        MSI SYSTEM TOGGLE'
    Write-Host '  ======================================='
    Write-Host ('  Current Mode: ' + $mode)
    Write-Host '  ---------------------------------------'
    Write-Host '  1. Switch to GAMING MODE'
    Write-Host '  2. Switch to WORK MODE'
    Write-Host '  3. EXIT'
    Write-Host '  ======================================='
    Write-Host ''
}

# Main loop
while ($true) {
    Show-Menu
    $choice = Read-Host '  Select (1-3)'
    switch ($choice) {
        '1' { Invoke-GamingMode }
        '2' { Invoke-WorkMode }
        '3' { exit 0 }
    }
}
