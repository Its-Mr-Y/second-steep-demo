@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "IS_RELEASE=0"
set "DO_RUN=0"
for %%A in (%*) do (
    if /i "%%~A"=="release" set "IS_RELEASE=1"
    if /i "%%~A"=="run" set "DO_RUN=1"
)

set "DXC="
for /f "delims=" %%F in ('dir /b /s "C:\Program Files (x86)\Windows Kits\10\bin\dxc.exe" 2^>nul ^| findstr /i "\\x64\\dxc.exe"') do set "DXC=%%F"

if "%DXC%"=="" (
    echo ERROR: Could not find dxc.exe in Windows Kits.
    exit /b 1
)

if not exist "shaders\compiled" mkdir "shaders\compiled"

echo Compiling HLSL shaders with "%DXC%"...
"%DXC%" -T vs_6_0 -E VSMain -Fo "shaders\compiled\shadow_vs.dxil" "shaders\shadow.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSMain -Fo "shaders\compiled\shadow_ps.dxil" "shaders\shadow.hlsl" || exit /b 1
"%DXC%" -T vs_6_0 -E VSMain -Fo "shaders\compiled\world_vs.dxil" "shaders\world.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSMain -Fo "shaders\compiled\world_ps.dxil" "shaders\world.hlsl" || exit /b 1
"%DXC%" -T vs_6_0 -E VSMain -Fo "shaders\compiled\bloom_vs.dxil" "shaders\bloom.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSPrefilter -Fo "shaders\compiled\bloom_prefilter_ps.dxil" "shaders\bloom.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSDown -Fo "shaders\compiled\bloom_down_ps.dxil" "shaders\bloom.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSUp -Fo "shaders\compiled\bloom_up_ps.dxil" "shaders\bloom.hlsl" || exit /b 1
"%DXC%" -T vs_6_0 -E VSMain -Fo "shaders\compiled\post_vs.dxil" "shaders\post.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSMain -Fo "shaders\compiled\post_ps.dxil" "shaders\post.hlsl" || exit /b 1
"%DXC%" -T vs_6_0 -E VSMain -Fo "shaders\compiled\ui_vs.dxil" "shaders\ui.hlsl" || exit /b 1
"%DXC%" -T ps_6_0 -E PSMain -Fo "shaders\compiled\ui_ps.dxil" "shaders\ui.hlsl" || exit /b 1

if "%IS_RELEASE%"=="1" (
    set "OUT_EXE=SecondSteep.exe"
    echo Building Odin project ^(RELEASE -o:speed, D3D12 debug layer off^)...
    odin build . -o:speed -define:RELEASE_BUILD=true -out:!OUT_EXE! || exit /b 1
) else (
    set "OUT_EXE=tea_merchant.exe"
    echo Building Odin project ^(DEBUG^)...
    odin build . -out:!OUT_EXE! || exit /b 1
)

if not exist "SDL3.dll" (
    for /f "delims=" %%R in ('odin root') do (
        if exist "%%R\vendor\sdl3\SDL3.dll" copy /y "%%R\vendor\sdl3\SDL3.dll" "SDL3.dll" >nul
    )
)
if not exist "SDL3.dll" (
    echo ERROR: SDL3.dll not found after build!
    exit /b 1
)

echo Build succeeded: !OUT_EXE!
if "%DO_RUN%"=="1" (
    !OUT_EXE!
)
