@echo off
rem Compiles the .NET render engine into bin\ABLRooms.dll
rem AnyCPU: the same DLL loads in 32-bit (prowin32.exe) and 64-bit (prowin.exe) clients.
"%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /target:library /platform:anycpu /optimize+ ^
  /out:"%~dp0bin\ABLRooms.dll" ^
  /r:System.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll ^
  /resource:"%~dp0ico\isi.ico",ABLRooms.isi.ico ^
  "%~dp0src\ABLRooms.cs"
