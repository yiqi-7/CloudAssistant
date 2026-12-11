@echo off
REM ============================================================
REM  Stage a runnable copy of ECloudAssistant into build\run
REM  Copies: exe, Qt DLLs/plugins, FFmpeg DLLs
REM ============================================================
setlocal
set "ROOT=%~dp0"
set "EXE=%ROOT%build\shadow\release\ECloudAssistant.exe"
set "RUN=%ROOT%build\run"
set "QT=E:\Qt\6.5.3\msvc2019_64"
set "FF=E:\Environment\ffmpeg-6.0-full_build-shared"

if not exist "%EXE%" (
    echo [FATAL] %EXE% not found. Run build.bat first.
    exit /b 1
)

echo === staging to %RUN% ===
if not exist "%RUN%" mkdir "%RUN%"
if not exist "%RUN%" (
    echo [FATAL] cannot create %RUN%
    exit /b 1
)
copy /Y "%EXE%" "%RUN%\ECloudAssistant.exe"

echo === FFmpeg DLLs ===
copy /Y "%FF%\bin\av*.dll"    "%RUN%\" >nul
copy /Y "%FF%\bin\sw*.dll"    "%RUN%\" >nul
copy /Y "%FF%\bin\postproc*.dll" "%RUN%\" >nul

echo === Qt DLLs via windeployqt ===
"%QT%\bin\windeployqt.exe" --release --no-translations --no-compiler-runtime --no-system-d3d-compiler "%RUN%\ECloudAssistant.exe" > "%ROOT%build\deploy.log" 2>&1
if errorlevel 1 (
    echo [WARN] windeployqt returned non-zero, check build\deploy.log
)

echo === done ===
echo Run: %RUN%\ECloudAssistant.exe
exit /b 0