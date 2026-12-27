@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

call build.bat release || exit /b 1

if not exist "SecondSteep.exe" (
    echo ERROR: SecondSteep.exe missing!
    exit /b 1
)
if not exist "SDL3.dll" (
    echo ERROR: SDL3.dll missing!
    exit /b 1
)

if exist "dist_stage" rmdir /s /q "dist_stage"
if exist "SecondSteep_Demo.zip" del /f /q "SecondSteep_Demo.zip"

mkdir "dist_stage\data"
mkdir "dist_stage\shaders\compiled"

copy /y "SecondSteep.exe" "dist_stage\" >nul || exit /b 1
copy /y "SDL3.dll" "dist_stage\" >nul || exit /b 1
copy /y "README.md" "dist_stage\" >nul || exit /b 1
copy /y "data\*.json" "dist_stage\data\" >nul || exit /b 1
copy /y "shaders\compiled\*.dxil" "dist_stage\shaders\compiled\" >nul || exit /b 1

echo Packaging SecondSteep_Demo.zip...
powershell -NoProfile -Command "Compress-Archive -Path 'dist_stage\*' -DestinationPath 'SecondSteep_Demo.zip' -Force" || exit /b 1

rmdir /s /q "dist_stage"
echo Packaged standalone demo: SecondSteep_Demo.zip
