@echo off
setlocal
call D:\Xilinx\Vivado\2020.1\settings64.bat
if errorlevel 1 call C:\Xilinx\Vivado\2020.1\settings64.bat
cd /d "%~dp0"
echo [%DATE% %TIME%] START Bit B MIPI > build_bit_b_console.txt
vivado -mode batch -source scripts\build_bit_mipi.tcl -log build_bit_b.log -journal build_bit_b.jou >> build_bit_b_console.txt 2>&1
echo [%DATE% %TIME%] EXIT=%ERRORLEVEL% >> build_bit_b_console.txt
exit /b %ERRORLEVEL%
