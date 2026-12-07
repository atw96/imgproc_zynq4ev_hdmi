@echo off
REM =============================================================================
REM burn_hot.bat — 热加载（默认可连续多次，无需冷启动）
REM Canonical sequence in program_jtag.tcl:
REM   psu_init → fpga → halt A53 (bootloop + clear-registers) → dow → con
REM NEVER halt/rst-processor BEFORE fpga (DONE low / DAP stuck).
REM Cold-boot ONLY if: PSU not found / sctlr_el3 timeout / DAP dead.
REM =============================================================================
setlocal EnableExtensions
set "SCRIPT_DIR=%~dp0"
cd /d "%SCRIPT_DIR%"

call "%SCRIPT_DIR%_setup_xilinx_env.bat"
if errorlevel 1 exit /b 1
if not defined HW_PORT set "HW_PORT=12000"

echo [burn_hot] kill JTAG leftovers...
call "%SCRIPT_DIR%_kill_jtag_all.bat"
ping 127.0.0.1 -n 2 >nul

echo [burn_hot] preflight --fix (mandatory)
py -3 "%SCRIPT_DIR%preflight_debug.py" --fix
if errorlevel 1 (
  echo ===== RESULT: FAIL ^(preflight^) =====
  echo Fix psu_init / close Vivado HW Manager, then retry. Cold-boot ONLY if DAP stuck.
  exit /b 1
)

echo [burn_hot] start hw_server :%HW_PORT%
call "%SCRIPT_DIR%_start_hw_server.bat"
if errorlevel 1 exit /b 1
set "XSCT_HW_URL=TCP:127.0.0.1:%HW_PORT%"

del "%SCRIPT_DIR%.program_jtag.ok" 2>nul
echo [burn_hot] xsct program_jtag.tcl ^(psu_init-^>fpga-^>halt A53-^>dow^)
call xsct "%SCRIPT_DIR%program_jtag.tcl"
set "RC=%ERRORLEVEL%"

taskkill /F /IM hw_server.exe /T >nul 2>&1

if exist "%SCRIPT_DIR%.program_jtag.ok" (
  echo ===== RESULT: PASS ^(hot^) =====
  echo Success: psu_init done -^> fpga OK -^> halt A53 -^> dow OK
  exit /b 0
)

echo ===== RESULT: FAIL ^(hot^) =====
echo If log shows PSU not found / sctlr_el3 timeout / DAP stuck:
echo   1^) power-cycle board ^>=10s
echo   2^) within 30s: burn_hot.bat again
echo Else: close Vivado HW Manager, kill_jtag, preflight --fix, retry ^(no cold boot^).
exit /b 1
