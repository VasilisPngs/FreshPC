@echo off
setlocal EnableExtensions DisableDelayedExpansion

>nul 2>&1 fltmc
if %errorlevel% neq 0 (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'cmd.exe' -ArgumentList '/c ""%~f0""' -Verb RunAs"
    exit /b
)

del /f /s /q "%Temp%\*" >nul 2>&1
for /d %%x in ("%Temp%\*") do rd /s /q "%%x" 2>nul

del /f /s /q "%SystemRoot%\Temp\*" >nul 2>&1
for /d %%x in ("%SystemRoot%\Temp\*") do rd /s /q "%%x" 2>nul

del /f /s /q "%SystemRoot%\SystemTemp\*" >nul 2>&1
for /d %%x in ("%SystemRoot%\SystemTemp\*") do rd /s /q "%%x" 2>nul

del /f /q "%SystemRoot%\Minidump\*.dmp" >nul 2>&1
del /f /q "%SystemRoot%\Memory.dmp" >nul 2>&1
del /f /s /q "%SystemRoot%\LiveKernelReports\*.dmp" >nul 2>&1
del /f /q "%LocalAppData%\CrashDumps\*" >nul 2>&1

del /f /s /q "%SystemRoot%\Panther\*.log" >nul 2>&1
del /f /s /q "%SystemRoot%\Panther\*.xml" >nul 2>&1
del /f /q "%SystemRoot%\Logs\WindowsUpdate\*.etl" >nul 2>&1
del /f /q "%SystemRoot%\Logs\CBS\*.log" >nul 2>&1
del /f /q "%SystemRoot%\Logs\CBS\*.cab" >nul 2>&1

del /f /s /q "%SystemRoot%\Logs\Setup\*.log" >nul 2>&1
rd /s /q "%SystemDrive%\$WINDOWS.~BT" 2>nul
rd /s /q "%SystemDrive%\$WINDOWS.~WS" 2>nul

del /f /s /q "%SystemRoot%\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache\*" >nul 2>&1
for /d %%x in ("%SystemRoot%\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache\*") do rd /s /q "%%x" 2>nul

del /f /s /q "%ProgramData%\Microsoft\Windows\WER\ReportArchive\*" >nul 2>&1
for /d %%x in ("%ProgramData%\Microsoft\Windows\WER\ReportArchive\*") do rd /s /q "%%x" 2>nul
del /f /s /q "%ProgramData%\Microsoft\Windows\WER\ReportQueue\*" >nul 2>&1
for /d %%x in ("%ProgramData%\Microsoft\Windows\WER\ReportQueue\*") do rd /s /q "%%x" 2>nul
del /f /s /q "%LocalAppData%\Microsoft\Windows\WER\*" >nul 2>&1
for /d %%x in ("%LocalAppData%\Microsoft\Windows\WER\*") do rd /s /q "%%x" 2>nul

del /f /s /q "%ProgramData%\Microsoft\Diagnosis\ETLLogs\*" >nul 2>&1
del /f /s /q "%ProgramData%\Microsoft\Diagnosis\FeedbackArchive\*" >nul 2>&1

DISM /Online /Cleanup-Image /StartComponentCleanup /ResetBase

defrag /C /O
