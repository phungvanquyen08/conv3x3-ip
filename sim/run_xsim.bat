@echo off
setlocal EnableExtensions
cd /d "%~dp0"
set "kind=%~1"
set "lanes=%~2"
set "mode=%~3"
if "%kind%"=="" set "kind=core"
if "%lanes%"=="" set "lanes=1"
if "%mode%"=="" set "mode=batch"
if not "%kind%"=="core" if not "%kind%"=="ip" goto usage
if not "%lanes%"=="1" if not "%lanes%"=="4" goto usage
if not "%mode%"=="gui" if not "%mode%"=="batch" goto usage
where xvlog >nul 2>&1
if errorlevel 1 goto missing
set "out=build\xsim_%kind%_l%lanes%"
if not exist "%out%" mkdir "%out%"
pushd "%out%" || exit /b 1
set "src=..\..\..\rtl"
set "extra="
if "%kind%"=="ip" set "extra=%src%\axi_lite_slave.sv %src%\conv3x3_ip.sv"
if "%kind%"=="ip" copy /y "..\..\vectors.txt" vectors.txt >nul
if errorlevel 1 goto failed
call xvlog -sv %src%\window3x3.sv %src%\conv_mac9.sv %src%\relu_requant.sv %src%\maxpool2x2.sv %src%\filter_lane.sv %src%\conv3x3_core.sv %extra% ..\..\..\tb\tb_%kind%.sv
if errorlevel 1 goto failed
>xelab.args echo -generic_top LANES=%lanes%
call xelab work.tb_%kind% -f xelab.args -debug typical -s conv_sim
if errorlevel 1 goto failed
if "%mode%"=="gui" goto gui
call xsim conv_sim -runall -log check.log
if errorlevel 1 goto failed
if "%kind%"=="core" findstr /C:"PASS streaming LANES=%lanes% " check.log >nul
if errorlevel 1 goto failed
if "%kind%"=="ip" findstr /C:"PASS LANES=%lanes% " check.log >nul
if errorlevel 1 goto failed
if "%kind%"=="ip" findstr /C:"PASS 91 frames" check.log >nul
if errorlevel 1 goto failed
if "%kind%"=="ip" if "%lanes%"=="4" findstr /C:"PASS START=3 33 frames" check.log >nul
if errorlevel 1 goto failed
echo PASS %kind% LANES=%lanes%
popd
exit /b 0
:gui
echo Simulator Tcl Console: source ../../wave.tcl
call xsim conv_sim -gui
if errorlevel 1 goto failed
popd
exit /b 0
:usage
echo Usage: run_xsim.bat [core^|ip] [1^|4] [gui^|batch]
exit /b 2
:missing
echo Open the Vivado command prompt with xvlog, xelab and xsim on PATH.
exit /b 3
:failed
echo Check the first error in %out%.
popd
exit /b 1
