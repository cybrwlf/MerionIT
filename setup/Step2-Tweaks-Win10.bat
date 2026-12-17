@echo off
cd /d "C:\MerionIT"

echo Detected
powershell.exe -Command "(Get-ComputerInfo).OsName" | findstr /i "Windows"

echo -----
ping 127.0.0.1 -n 5 > nul

powershell.exe -ExecutionPolicy UnRestricted -File tweaks\TurnOFFgetevenmoreoutofwindows.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\basic10-11stuff.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\WIN10-ClearStartMenu.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\WIN10-removebloat-appx.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\remove-mcafee.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win10-screensaver.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\win10-Disable-Taskbar-Widgets.ps1

ping 127.0.0.1 -n 5 > nul

echo Universal Windows Changes
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\numlockon.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\Clean_win_updates_cache.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tweaks\vendor-drivers.ps1
Start cmd.exe /c call setup\powerconfig.cmd

ping 127.0.0.1 -n 5 > nul

rem Provisioning checks its own work - anything still wrong lands in Manual-Steps-Reminder.txt,
rem which opens on the next line. See the note in Step2-Tweaks-Win11.bat.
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
rem Chrome as default browser (next sign-in). Undo for one PC: tools\Remove-ChromeDefaultBrowser.ps1.
powershell.exe -ExecutionPolicy UnRestricted -File tools\Set-ChromeDefaultBrowser.ps1
powershell.exe -ExecutionPolicy UnRestricted -File tools\Repair-MerionWindowsUpdate.ps1 -AddToReminder
powershell.exe -ExecutionPolicy UnRestricted -File tools\Test-MerionClock.ps1 -AddToReminder

notepad.exe "C:\MerionIT\setup\Manual-Steps-Reminder.txt"
