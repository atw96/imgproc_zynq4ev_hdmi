# img_preprocessor demosaic simulation (Vivado xsim 2020.1)
$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Resolve-Path (Join-Path $Here "..\..")
$VivadoBin = "D:\Xilinx\Vivado\2020.1\bin"
if (-not (Test-Path (Join-Path $VivadoBin "xvlog.bat"))) {
    throw "xvlog.bat not found under $VivadoBin"
}
Set-Location $Here
Copy-Item -Force (Join-Path $Root "files\sources_1\project\src\gamma22_13b.mem") (Join-Path $Here "gamma22_13b.mem")

py -3 (Join-Path $Here "gen_bayer.py")
if ($LASTEXITCODE -ne 0) { throw "gen_bayer.py failed" }

$rtl = @(
    (Join-Path $Root "files\sources_1\common\ram\ram_sdp_bram.v"),
    (Join-Path $Root "files\sources_1\common\ram\ram_sp_bram.v"),
    (Join-Path $Root "files\sources_1\project\src\img_preprocessor.v"),
    (Join-Path $Here "tb_img_preprocessor.v")
)
& (Join-Path $VivadoBin "xvlog.bat") --nolog -i $Here @rtl
if ($LASTEXITCODE -ne 0) { throw "xvlog failed" }
& (Join-Path $VivadoBin "xelab.bat") --nolog -debug typical tb_img_preprocessor -s tb_isp
if ($LASTEXITCODE -ne 0) { throw "xelab failed" }
& (Join-Path $VivadoBin "xsim.bat") --nolog tb_isp -R
if ($LASTEXITCODE -ne 0) { throw "xsim failed" }

py -3 (Join-Path $Here "isp_model.py")
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

py -3 (Join-Path $Here "gen_chain.py")
if ($LASTEXITCODE -ne 0) { throw "gen_chain.py failed" }
$chainRtl = @(
    (Join-Path $Root "files\sources_1\common\ram\ram_sdp_bram.v"),
    (Join-Path $Root "files\sources_1\common\ram\ram_sp_bram.v"),
    (Join-Path $Root "files\sources_1\common\ram\ram_tdp_bram.v"),
    (Join-Path $Root "files\sources_1\common\shift_reg.v"),
    (Join-Path $Root "files\sources_1\project\src\k_lut_rom.v"),
    (Join-Path $Root "files\sources_1\project\src\img_preprocessor.v"),
    (Join-Path $Root "files\sources_1\project\src\line_buffer_ctrl.v"),
    (Join-Path $Root "files\sources_1\project\src\local_detail_enhance_11x11.v"),
    (Join-Path $Root "files\sources_1\project\src\bilateral_filter.v"),
    (Join-Path $Here "tb_isp_chain.v")
)
& (Join-Path $VivadoBin "xvlog.bat") --nolog -i $Here @chainRtl
if ($LASTEXITCODE -ne 0) { throw "xvlog chain failed" }
& (Join-Path $VivadoBin "xelab.bat") --nolog -debug typical tb_isp_chain -s tb_chain
if ($LASTEXITCODE -ne 0) { throw "xelab chain failed" }
& (Join-Path $VivadoBin "xsim.bat") --nolog tb_chain -R
if ($LASTEXITCODE -ne 0) { throw "xsim chain failed" }
py -3 (Join-Path $Here "score_chain.py")
exit $LASTEXITCODE
