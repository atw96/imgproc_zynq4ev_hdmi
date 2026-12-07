@echo off
cd /d "%~dp0"
py -3 "%~dp0fix_psu_init.py" %*
exit /b %ERRORLEVEL%
