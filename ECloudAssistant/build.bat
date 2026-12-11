@echo off
REM ============================================================
REM  ECloudAssistant  MSVC build wrapper
REM  Usage:  build.bat            (Release, default)
REM          build.bat clean      (remove build dir and rebuild)
REM  Logs go to build\build.log
REM ============================================================
setlocal enabledelayedexpansion

set "ROOT=%~dp0"
set "SHADOW=%ROOT%build\shadow"
set "OUT=%ROOT%build\release"
set "QMAKE=E:\Qt\6.5.3\msvc2019_64\bin\qmake.exe"
set "VCVARS=E:\Coding Tools\Visual Studio\2019\Community\VC\Auxiliary\Build\vcvarsall.bat"

if /I "%~1"=="clean" (
    if exist "%ROOT%build\shadow" rd /s /q "%ROOT%build\shadow"
    if exist "%ROOT%build\release" rd /s /q "%ROOT%build\release"
)
if not exist "%SHADOW%" mkdir "%SHADOW%"
if not exist "%OUT%"    mkdir "%OUT%"

call "%VCVARS%" x64 >nul 2>&1
if errorlevel 1 (
    echo [FATAL] vcvarsall failed. Check: %VCVARS%
    exit /b 1
)

pushd "%SHADOW%"
echo === qmake ===
"%QMAKE%" "%ROOT%ECloudAssistant.pro" -spec win32-msvc "CONFIG+=release" > "%ROOT%build\qmake.log" 2>&1
if errorlevel 1 (
    echo [FATAL] qmake failed, see build\qmake.log
    popd & exit /b 1
)

echo === nmake ===
nmake /NOLOGO > "%ROOT%build\build.log" 2>&1
set "RC=!errorlevel!"
popd

echo === build exit code: !RC! ===
if not "!RC!"=="0" (
    echo --- first errors ---
    findstr /N /C:"error" /C:"Error" "%ROOT%build\build.log" | findstr /V /C:"errorlevel" | more +0
)
exit /b !RC!