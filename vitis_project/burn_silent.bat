@echo off

setlocal

set "SCRIPT_DIR=%~dp0"

cd /d "%SCRIPT_DIR%"

call "%SCRIPT_DIR%_setup_xilinx_env.bat"

if errorlevel 1 exit /b 1

if not defined HW_PORT set "HW_PORT=10245"

if not defined VITIS_ROOT set "VITIS_ROOT=%XILINX_VITIS%"

set "HW_SERVER=%VITIS_ROOT%\bin\unwrapped\win64.o\hw_server.exe"



call "%SCRIPT_DIR%_kill_jtag_all.bat"

ping 127.0.0.1 -n 2 >nul



echo [burn] preflight + fix psu_init (mandatory)

py -3 "%SCRIPT_DIR%preflight_debug.py" --fix

if errorlevel 1 (

  echo ===== RESULT: FAIL ^(preflight before burn^) =====

  echo Fix psu_init / kill JTAG, cold-boot board, retry.

  exit /b 1

)



start "hw_server" /B "%HW_SERVER%" -s tcp::%HW_PORT%

ping 127.0.0.1 -n 4 >nul



set "XSCT_HW_URL=TCP:127.0.0.1:%HW_PORT%"

xsct "%SCRIPT_DIR%program_jtag_norst.tcl"

set RC=%ERRORLEVEL%



taskkill /F /IM hw_server.exe /T >nul 2>&1

if exist "%SCRIPT_DIR%.program_jtag.ok" (

  echo ===== RESULT: PASS =====

) else (

  echo ===== RESULT: FAIL ^(no .program_jtag.ok^) =====

  echo Tip: cold boot, close Vivado HW Manager, run preflight_debug.py

)

exit /b %RC%

