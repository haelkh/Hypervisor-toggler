@echo off
setlocal EnableDelayedExpansion
title MSI SYSTEM TOGGLE

:: ─── Admin Check ──────────────────────────────────────────────────────────────
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo  [FATAL] Run as Administrator.
    echo.
    pause & exit /b 1
)

set "STATEFILE=%~dp0MSI_mode.txt"

:: ══════════════════════════════════════════════════════════════════════════════
:menu
cls

set "CURRENT_MODE=UNKNOWN"
if exist "!STATEFILE!" (
    set /p CURRENT_MODE=<"!STATEFILE!"
)

echo.
echo  +=======================================+
echo  ^|       MSI SYSTEM TOGGLE              ^|
echo  +=======================================+
echo  ^|                                       ^|
if "!CURRENT_MODE!"=="GAMING" (
echo  ^|   Current Mode:  GAMING               ^|
) else if "!CURRENT_MODE!"=="WORK" (
echo  ^|   Current Mode:  WORK                 ^|
) else (
echo  ^|   Current Mode:  UNKNOWN              ^|
)
echo  ^|                                       ^|
echo  +=======================================+
echo  ^|                                       ^|
echo  ^|   1. Switch to GAMING MODE            ^|
echo  ^|   2. Switch to WORK MODE              ^|
echo  ^|   3. EXIT                             ^|
echo  ^|                                       ^|
echo  +=======================================+
echo.
set /p "choice= Select (1-3): "

if "!choice!"=="1" goto :gaming
if "!choice!"=="2" goto :work
if "!choice!"=="3" exit /b 0
goto :menu


:: ══════════════════════════════════════════════════════════════════════════════
:gaming
cls
echo.
echo  [ SWITCHING TO GAMING MODE... ]
echo.

echo  [1/6] BCD - Disabling hypervisor...
bcdedit /set {current} hypervisorlaunchtype off >nul 2>&1

echo  [2/6] BCD - Disabling integrity checks...
bcdedit /set {current} nointegritychecks on >nul 2>&1
bcdedit /set {current} loadoptions DDISABLE_INTEGRITY_CHECKS >nul 2>&1

echo  [3/6] BCD - Enabling test signing...
bcdedit /set {current} testsigning on >nul 2>&1

echo  [4/6] Registry - Disabling VBS + HVCI...
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v "EnableVirtualizationBasedSecurity" /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v "RequirePlatformSecurityFeatures" /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v "Enabled" /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v "WasEnabledBy" /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard" /v "Enabled" /t REG_DWORD /d 0 /f >nul 2>&1

echo  [5/6] DISM - Disabling Hyper-V features...
dism /online /disable-feature /featurename:Microsoft-Hyper-V-All /norestart >nul 2>&1
dism /online /disable-feature /featurename:VirtualMachinePlatform /norestart >nul 2>&1
dism /online /disable-feature /featurename:HypervisorPlatform /norestart >nul 2>&1

echo  [6/6] Saving mode...
echo GAMING>"!STATEFILE!"

echo.
echo  +=======================================+
echo  ^|   GAMING MODE SET. RESTART NOW.      ^|
echo  ^|                                       ^|
echo  ^|   After reboot press F8 and select:  ^|
echo  ^|   Disable Driver Signature Enforce.  ^|
echo  +=======================================+
echo.
pause
goto :menu


:: ══════════════════════════════════════════════════════════════════════════════
:work
cls
echo.
echo  [ SWITCHING TO WORK MODE... ]
echo.

echo  [1/6] BCD - Restoring hypervisor...
bcdedit /set {current} hypervisorlaunchtype auto >nul 2>&1

echo  [2/6] BCD - Restoring integrity checks...
bcdedit /set {current} nointegritychecks off >nul 2>&1
bcdedit /deletevalue {current} loadoptions >nul 2>&1

echo  [3/6] BCD - Disabling test signing...
bcdedit /set {current} testsigning off >nul 2>&1

echo  [4/6] Registry - Re-enabling VBS + HVCI...
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v "EnableVirtualizationBasedSecurity" /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v "RequirePlatformSecurityFeatures" /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v "Enabled" /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard" /v "Enabled" /t REG_DWORD /d 1 /f >nul 2>&1

echo  [5/6] DISM - Enabling Hyper-V features...
dism /online /enable-feature /featurename:Microsoft-Hyper-V-All /all /norestart >nul 2>&1
dism /online /enable-feature /featurename:VirtualMachinePlatform /norestart >nul 2>&1
dism /online /enable-feature /featurename:HypervisorPlatform /norestart >nul 2>&1

echo  [6/6] Saving mode...
echo WORK>"!STATEFILE!"

echo.
echo  +=======================================+
echo  ^|   WORK MODE SET. RESTART NOW.        ^|
echo  +=======================================+
echo.
pause
goto :menu