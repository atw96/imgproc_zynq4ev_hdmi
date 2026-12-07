@echo off
setlocal EnableExtensions
set "ROOT=%~dp0"
cd /d "%ROOT%"

if /I "%~1"=="fw" goto fwonly

echo [hdmi] Vivado: BD + synth + impl + XSA
call D:\Xilinx\Vivado\2020.1\bin\vivado.bat -mode batch -source "%ROOT%vivado_proj\scripts\build_bit_hdmi.tcl" -journal "%ROOT%vivado_proj\hdmi_build.jou" -log "%ROOT%vivado_proj\hdmi_build.log"
if errorlevel 1 (
  echo ERROR: Vivado HDMI build failed. See vivado_proj\hdmi_build.log
  exit /b 1
)

:fwonly
cd /d "%ROOT%vitis_project"
call "%ROOT%vitis_project\_setup_xilinx_env.bat"
if errorlevel 1 exit /b 1
echo [hdmi] sync bit / psu_init
call deploy.bat sync
if errorlevel 1 exit /b 1
echo [hdmi] update Vitis platform from XSA
call xsct "%ROOT%vitis_project\update_platform_hw.tcl"
if errorlevel 1 (
  echo WARN: platform updatehw failed. Firmware uses fixed 0xA0050000 / 0xA0060000.
)
echo [hdmi] build ELF
call deploy.bat build
if errorlevel 1 exit /b 1
echo [hdmi] JTAG hot program
call burn_hot.bat
if errorlevel 1 exit /b 1
echo [hdmi] serial 40s
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%vitis_project\capture_serial.ps1" -Seconds 40 -OutFile "%ROOT%vitis_project\serial_hdmi.log"
echo [hdmi] log: vitis_project\serial_hdmi.log
exit /b 0
