@echo off
setlocal
call D:\Xilinx\Vivado\2020.1\settings64.bat
if errorlevel 1 call C:\Xilinx\Vivado\2020.1\settings64.bat
cd /d "%~dp0"
echo [%DATE% %TIME%] START Bit A eol-delay rebuild > build_bit_a_eol_console.txt
vivado -mode batch -source scripts\build_bit_a_bilat.tcl -log build_bit_a_eol.log -journal build_bit_a_eol.jou >> build_bit_a_eol_console.txt 2>&1
echo [%DATE% %TIME%] EXIT=%ERRORLEVEL% >> build_bit_a_eol_console.txt
exit /b %ERRORLEVEL%
