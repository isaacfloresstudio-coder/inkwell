@echo off
rem Builds the Windows exe: build\windows\InkWell.exe
call "%~dp0tools\build.bat" %*
set "RC=%ERRORLEVEL%"
echo %CMDCMDLINE% | %SystemRoot%\System32\find.exe /i "/c" > nul && pause
exit /b %RC%
