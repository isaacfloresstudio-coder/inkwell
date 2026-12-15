@echo off
rem Builds the Android apk for the phone: build\android\InkWell.apk
rem   build_apk.bat install   also installs it on a USB-connected phone (USB debugging on)
call "%~dp0tools\build.bat" apk %*
set "RC=%ERRORLEVEL%"
echo %CMDCMDLINE% | %SystemRoot%\System32\find.exe /i "/c" > nul && pause
exit /b %RC%
