@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem ===========================================================================
rem  InkWell build script.
rem    tools\build.bat [exe]             Windows exe   -> build\windows\InkWell.exe
rem    tools\build.bat apk              Android apk   -> build\android\InkWell.apk
rem    tools\build.bat all              both
rem    add "install" to also install the apk on a USB-connected phone (adb)
rem  Godot is found from %%GODOT%% (if it is an .exe), then the WinGet install, then PATH.
rem ===========================================================================

cd /d "%~dp0.."
set "ROOT=%CD%"
set "TARGET=%~1"
if "%TARGET%"=="" set "TARGET=exe"
set "INSTALL=0"
if /i "%~2"=="install" set "INSTALL=1"
if /i "%~1"=="install" ( set "TARGET=apk" & set "INSTALL=1" )

call :find_godot || exit /b 1
echo Godot: "%GODOT%"
echo.

if not exist "%ROOT%\build" mkdir "%ROOT%\build"
echo [1/3] Importing assets...
"%GODOT%" --headless --path "%ROOT%" --import > "%ROOT%\build\import.log" 2>&1
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%ROOT%\build\import.log" > nul && (
	echo   Script errors - see build\import.log
	findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%ROOT%\build\import.log"
	exit /b 1
)
echo   OK

set "FAILED=0"
if /i "%TARGET%"=="exe" call :exe
if /i "%TARGET%"=="apk" call :apk
if /i "%TARGET%"=="all" ( call :exe & call :apk )
if "%FAILED%"=="1" ( echo. & echo BUILD FAILED & exit /b 1 )

if "%INSTALL%"=="1" call :install || exit /b 1
echo.
echo BUILD OK
exit /b 0


:exe
echo [2/3] Windows exe (release)...
if not exist "%ROOT%\build\windows" mkdir "%ROOT%\build\windows"
if exist "%ROOT%\build\windows\InkWell.exe" del /q "%ROOT%\build\windows\InkWell.exe" >nul 2>nul
if exist "%ROOT%\build\windows\InkWell.exe" (
	echo   FAILED - the old file is in use. Close anything using it ^(the app, an installer^) and retry.
	set "FAILED=1"
	exit /b 0
)
"%GODOT%" --headless --path "%ROOT%" --export-release "Windows Desktop" "%ROOT%\build\windows\InkWell.exe" > "%ROOT%\build\export_windows.log" 2>&1
%SystemRoot%\System32\findstr.exe /c:"export for preset" "%ROOT%\build\export_windows.log" | %SystemRoot%\System32\findstr.exe /c:"failed" > nul && del /q "%ROOT%\build\windows\InkWell.exe" 2>nul
if exist "%ROOT%\build\windows\InkWell.exe" (
	for %%F in ("%ROOT%\build\windows\InkWell.exe") do echo   OK  build\windows\InkWell.exe  ^(%%~zF bytes^)
) else (
	echo   FAILED - see build\export_windows.log
	set "FAILED=1"
)
exit /b 0


:apk
echo [3/3] Android apk (debug-signed)...
if not exist "%ROOT%\build\android" mkdir "%ROOT%\build\android"
if exist "%ROOT%\build\android\InkWell.apk" del /q "%ROOT%\build\android\InkWell.apk" >nul 2>nul
if exist "%ROOT%\build\android\InkWell.apk" (
	echo   FAILED - the old file is in use. Close anything using it ^(the app, an installer^) and retry.
	set "FAILED=1"
	exit /b 0
)
"%GODOT%" --headless --path "%ROOT%" --export-debug "Android" "%ROOT%\build\android\InkWell.apk" > "%ROOT%\build\export_android.log" 2>&1
%SystemRoot%\System32\findstr.exe /c:"export for preset" "%ROOT%\build\export_android.log" | %SystemRoot%\System32\findstr.exe /c:"failed" > nul && del /q "%ROOT%\build\android\InkWell.apk" 2>nul
if exist "%ROOT%\build\android\InkWell.apk" (
	for %%F in ("%ROOT%\build\android\InkWell.apk") do echo   OK  build\android\InkWell.apk  ^(%%~zF bytes^)
) else (
	echo   FAILED - see build\export_android.log
	set "FAILED=1"
)
exit /b 0


:install
set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"
echo Installing on phone...
"%ADB%" devices | %SystemRoot%\System32\find.exe /c "	device" > nul || (
	echo   No phone found. Plug it in by USB with USB debugging on, then run: build_apk.bat install
	exit /b 1
)
"%ADB%" install -r "%ROOT%\build\android\InkWell.apk" || exit /b 1
"%ADB%" shell monkey -p org.pocketlog.inkwell -c android.intent.category.LAUNCHER 1 > nul 2>&1
echo   Installed and launched.
exit /b 0


:find_godot
rem Use GODOT only if it is an .exe (a .cmd wrapper would end this script when called).
if defined GODOT if /i "!GODOT:~-4!"==".exe" if exist "!GODOT!" exit /b 0
set "GODOT="
for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine*") do (
	for %%G in ("%%D\Godot_v4*_console.exe") do set "GODOT=%%~fG"
)
if defined GODOT exit /b 0
for /f "delims=" %%G in ('where godot*.exe 2^>nul') do (
	set "GODOT=%%G"
	exit /b 0
)
echo Godot 4.7 not found. Set it first, e.g.:  set GODOT=C:\path\to\Godot_v4.7.2-stable_win64_console.exe
exit /b 1
