@echo off
cd /d "%~dp0.."
powershell -NoProfile -ExecutionPolicy Bypass -File mcp_server\install.ps1
