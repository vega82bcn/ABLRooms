@echo off
rem Launches ABLRooms with the OpenEdge GUI client (32-bit or 64-bit).
rem Set DLC to the OpenEdge install folder of this machine.
rem 64-bit installs ship prowin.exe, 32-bit installs ship prowin32.exe.

setlocal
set "DLC=C:\Progress\OE122"

cd /d "%~dp0"

set "PROWIN=%DLC%\bin\prowin.exe"
if not exist "%PROWIN%" set "PROWIN=%DLC%\bin\prowin32.exe"
if not exist "%PROWIN%" (
  echo No prowin.exe or prowin32.exe in "%DLC%\bin".
  pause
  exit /b 1
)

if not exist "bin\ABLRooms.dll" call build.bat
start "" "%PROWIN%" -p ABLRooms.p -assemblies "%~dp0bin" -nosplash -rand 2
