$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
py -3 -m pip install -r mcp_server/requirements.txt
Write-Host "OK: MCP deps installed. Reload Cursor to enable imgproc-zynq-debug."
py -3 vitis_project/preflight_debug.py
