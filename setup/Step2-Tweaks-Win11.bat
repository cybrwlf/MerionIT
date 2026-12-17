@echo off
cd /d "C:\MerionIT"

echo Detected
powershell.exe -Command "(Get-ComputerInfo).OsName" | findstr /i "Windows"
echo -----
ping 127.0.0.1 -n 5 > nul

echo [Step 1 of 18] Turning off "get even more out of Windows" suggestions...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\TurnOFFgetevenmoreoutofwindows.ps1
echo [Step 2 of 18] Applying general Win10/11 tweaks (this one takes a while - privacy policies, services, telemetry)...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\basic10-11stuff.ps1
echo [Step 3 of 18] Clearing Start Menu recommendations/pinned items...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\WIN11-ClearStartMenu.ps1
echo [Step 4 of 18] Removing bloatware (AppX + OEM programs)...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\WIN11-removebloat-appx.ps1
echo [Step 5 of 18] Verifying Xbox/WhatsApp are actually gone...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-verify-uninstalls.ps1
echo [Step 6 of 18] Checking for McAfee (OEM trial)...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\remove-mcafee.ps1
echo [Step 7 of 18] Removing Teams chat icon...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-remove-teamschaticon.ps1
echo [Step 8 of 18] Setting screensaver...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-screensaver.ps1
echo [Step 9 of 18] Applying taskbar/Explorer tweaks...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-startmenu-left.ps1
echo [Step 10 of 18] Disabling taskbar widgets...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-Disable-Taskbar-Widgets.ps1
echo [Step 11 of 18] Disabling search highlights...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-search-highlights-off.ps1
echo [Step 12 of 18] Unpinning Microsoft Store and Solitaire from Start Menu...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win11-unpin-startmenu-items.ps1

ping 127.0.0.1 -n 5 > nul

echo Universal Windows Changes
rem powershell.exe -ExecutionPolicy UnRestricted -File tweaks\numlockon.ps1
echo [Step 13 of 18] Cleaning Windows Update cache...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\Clean_win_updates_cache.ps1
echo [Step 14 of 18] Vendor drivers and Dell extras (Dell Command Update, or Windows Update elsewhere)...
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\vendor-drivers.ps1
echo [Step 15 of 18] Applying power configuration...
Start cmd.exe /c call setup\powerconfig.cmd
ping 127.0.0.1 -n 5 > nul

echo [Step 16 of 18] Setting up the Default profile for new accounts (Start menu, taskbar, settings)...
rem Seed the Default profile so every account created after setup (the MRQ named user from Step 1,
rem MRM's TempUser, anyone added later) starts with the Merion Start menu, taskbar pins, settings and
rem the first-sign-in checklist. Add-User.bat and Reset-ForNewUser already did this; a plain Setup.bat
rem build did not, so MRQ7530-LT601's PNoon got plain Windows (2026-12-17). Safe to repeat.
set "SEED="
for /f "delims=" %%F in ('dir /b /o:n "tweaks\Set-DefaultUserProfile-*.ps1" 2^>nul') do set "SEED=tweaks\%%F"
if defined SEED (
    powershell.exe -ExecutionPolicy UnRestricted -File "%SEED%"
) else (
    echo WARNING: tweaks\Set-DefaultUserProfile-*.ps1 not found - new accounts will get plain Windows. Run Update-Scripts.bat.
)
echo [Step 17 of 18] Making Chrome the default browser (takes effect at each user's next sign-in)...
rem Undo for one PC: tools\Remove-ChromeDefaultBrowser.ps1. Skips itself if Chrome isn't installed.
powershell.exe -ExecutionPolicy UnRestricted -File tools\Set-ChromeDefaultBrowser.ps1
rem Provisioning checks its own work. The recurring failure across this toolkit has been scripts
rem reporting success without verifying it. Anything still wrong lands in Manual-Steps-Reminder.txt,
rem which opens in Notepad on the next line - so a machine cannot leave IT with a broken update
rem policy that nobody saw.
echo [Step 18 of 18] Verifying Windows Update policy and the clock...
powershell.exe -ExecutionPolicy UnRestricted -File tools\Repair-MerionWindowsUpdate.ps1 -AddToReminder
powershell.exe -ExecutionPolicy UnRestricted -File tools\Test-MerionClock.ps1 -AddToReminder

echo All steps complete.
notepad.exe "C:\MerionIT\setup\Manual-Steps-Reminder.txt"
