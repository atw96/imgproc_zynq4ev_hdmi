% ISP fixed-point reference, calibration, and ModelSim vectors.
% Matches img_preprocessor: BGGR, centre lag (-1,-1), Q10 WB, firmware gamma.
here = fileparts(mfilename('fullpath'));
root = fullfile(here, '..', '..', '..');
pc = fullfile(root, 'pc_viewer');
out = fullfile(here, 'out');
if ~exist(out, 'dir'), mkdir(out); end

W = 1920; H = 1080;
g22 = load(fullfile(here, 'gamma22_fw.txt'));
assert(numel(g22) == 256);

raw8 = read_raw(fullfile(pc, 'ch_raw.bin'), H, W);
pre0 = read_rgb(fullfile(pc, 'ch_pre0.bin'), H, W);
raw13 = uint16(raw8) * 32;

wb_old = [999 995 1083];
pred = isp_ref(raw13, 0, wb_old, eye3_q10(), g22, 1);
err = abs(int32(pred(3:end-2, 3:end-2, :)) - int32(pre0(3:end-2, 3:end-2, :)));
max_err = max(err(:));
mean_err = mean(double(err(:)));
p99 = prctile(double(err(:)), 99);
fid = fopen(fullfile(out, 'model_check.txt'), 'w');
fprintf(fid, 'max_err=%d mean_err=%.3f p99=%.1f\n', max_err, mean_err, p99);
fprintf('model vs ch_pre0 max_err=%d mean=%.3f p99=%.1f\n', max_err, mean_err, p99);

% --- AWB on linear demosaic (before the old WB/gamma) ---
lin = isp_linear(raw13);
[wb, n_awb] = calib_awb(lin);
fprintf('AWB n=%d gains R=%d G=%d B=%d\n', n_awb, wb(1), wb(2), wb(3));

% Saturation 1.45, gray-preserving, each row sums to 1024.
ccm = sat_ccm(1.45);
fprintf('CCM row0 %d %d %d\n', ccm(1, :));

srgb = gen_srgb();
out8 = isp_ref(raw13, 0, wb, ccm, srgb, 1);
imwrite(out8, fullfile(out, 'calibrated.png'));
imwrite(pred, fullfile(out, 'model_old.png'));

% Neutral pixels: low saturation in the OLD image (walls).
old_sat = max(pre0, [], 3) - min(pre0, [], 3);
mask = old_sat < 12 & pre0(:,:,2) > 40 & pre0(:,:,2) < 230;
new_sat = max(out8, [], 3) - min(out8, [], 3);
rg = mean(double(out8(:,:,1)) - double(out8(:,:,2)));
bg = mean(double(out8(:,:,3)) - double(out8(:,:,2)));
if any(mask(:))
    drg = double(out8(:,:,1)) - double(out8(:,:,2));
    dbg = double(out8(:,:,3)) - double(out8(:,:,2));
    rg_n = mean(drg(mask));
    bg_n = mean(dbg(mask));
else
    rg_n = rg; bg_n = bg;
end
fprintf(fid, 'awb %d %d %d n=%d\n', wb(1), wb(2), wb(3), n_awb);
fprintf(fid, 'ccm'); fprintf(fid, ' %d', ccm(:)'); fprintf(fid, '\n');
fprintf(fid, 'old_mean=%.1f new_mean=%.1f old_sat=%.1f new_sat=%.1f\n', ...
    mean(pre0(:)), mean(out8(:)), mean(double(old_sat(:))), mean(double(new_sat(:))));
fprintf(fid, 'neutral_rg=%.2f neutral_bg=%.2f\n', rg_n, bg_n);
fclose(fid);
fprintf('new mean=%.1f sat=%.1f neutral rg=%.2f bg=%.2f\n', ...
    mean(out8(:)), mean(double(new_sat(:))), rg_n, bg_n);

% Color-bar delta-E on the already captured spat frame is post-gamma;
% score the calibrated pipeline only if spat raw is absent. Report old bars.
if exist(fullfile(pc, 'spat_pre_p0.bin'), 'file')
    bars = read_rgb(fullfile(pc, 'spat_pre_p0.bin'), H, W);
    de = bar_de(bars);
    fprintf('old colorbar mean dE=%.2f\n', de);
end

save_gamma_c(fullfile(out, 'gamma_srgb.txt'), srgb);
save_params(fullfile(out, 'params.txt'), wb, ccm, srgb);

% Vectors: 128 x 64 crop (real pixels, fast enough for ModelSim).
y0 = 400; x0 = 800; ch = 64; cw = 128;
crop = raw13(y0:y0+ch-1, x0:x0+cw-1);
write_memh(fullfile(out, 'stim_raw.mem'), crop);
gold = isp_ref(crop, 0, wb, ccm, srgb, 0); % 13-bit before the 8-bit pack
% isp_ref with pack=0 returns 13-bit after gamma
write_rgb(fullfile(out, 'gold_out.txt'), gold);
% stats on linear demosaic of the crop, thresholds 5% and 95% of 8191
lin_c = isp_linear(crop);
[sr, sg, sb, cnt, hist] = stats_of(lin_c, round(0.05*8191), round(0.95*8191));
fid = fopen(fullfile(out, 'gold_stats.txt'), 'w');
fprintf(fid, '%u %u %u %u %u %u %u %u\n', sr, sg, sb, cnt, hist);
fclose(fid);
fprintf('vectors %dx%d stats cnt=%u\n', ch, cw, cnt);
fprintf('MATLAB_DONE\n');

function raw = read_raw(path, H, W)
    fid = fopen(path, 'r');
    b = fread(fid, H * W * 4, 'uint8');
    fclose(fid);
    b = reshape(b, 4, W, H);
    raw = squeeze(b(1, :, :))';
end

function rgb = read_rgb(path, H, W)
    fid = fopen(path, 'r');
    b = fread(fid, H * W * 4, 'uint8');
    fclose(fid);
    b = reshape(b, 4, W, H);
    rgb = zeros(H, W, 3, 'uint8');
    rgb(:,:,1) = squeeze(b(1,:,:))';
    rgb(:,:,2) = squeeze(b(2,:,:))';
    rgb(:,:,3) = squeeze(b(3,:,:))';
end

function M = eye3_q10()
    M = int32([1024 0 0; 0 1024 0; 0 0 1024]);
end

function lin = isp_linear(raw13)
    % BGGR bilinear, 13-bit, centre is the pixel itself (golden, no lag).
    r = double(raw13);
    p = padarray(r, [1 1], 'replicate');
    c = p(2:end-1, 2:end-1);
    n = p(1:end-2, 2:end-1); s = p(3:end, 2:end-1);
    w = p(2:end-1, 1:end-2); e = p(2:end-1, 3:end);
    nw = p(1:end-2, 1:end-2); ne = p(1:end-2, 3:end);
    sw = p(3:end, 1:end-2); se = p(3:end, 3:end);
    avg_ns = bitshift(n + s, -1);
    avg_we = bitshift(w + e, -1);
    avg_diag = bitshift(nw + ne + sw + se, -2);
    avg_cross = bitshift(n + s + w + e, -2);
    [yy, xx] = ndgrid(int32(0:size(r,1)-1), int32(0:size(r,2)-1));
    tag = bitxor(bitor(bitshift(bitand(yy, 1), 1), bitand(xx, 1)), int32(0));
    R = c; G = c; B = c;
    m0 = tag == 0; m1 = tag == 1; m2 = tag == 2; m3 = tag == 3;
    R(m0) = avg_diag(m0); G(m0) = avg_cross(m0); B(m0) = c(m0);
    R(m1) = avg_ns(m1);   G(m1) = c(m1);         B(m1) = avg_we(m1);
    R(m2) = avg_we(m2);   G(m2) = c(m2);         B(m2) = avg_ns(m2);
    R(m3) = c(m3);        G(m3) = avg_cross(m3); B(m3) = avg_diag(m3);
    lin = cat(3, R, G, B);
end

function rgb8 = isp_ref(raw13, black, wb, ccm, lut, pack8)
    lin = isp_linear(raw13);
    lin = max(0, lin - double(black));
    wbv = double(wb(:)') / 1024;
    wb_im = lin .* reshape(wbv, 1, 1, 3);
    wb_im = min(8191, floor(wb_im));
    % CCM row-vector: out = in * M' because M is stored as applied to [R;G;B]
    Md = double(ccm) / 1024;
    R = wb_im(:,:,1); G = wb_im(:,:,2); B = wb_im(:,:,3);
    oR = Md(1,1)*R + Md(1,2)*G + Md(1,3)*B;
    oG = Md(2,1)*R + Md(2,2)*G + Md(2,3)*B;
    oB = Md(3,1)*R + Md(3,2)*G + Md(3,3)*B;
    oR = min(8191, max(0, floor(oR)));
    oG = min(8191, max(0, floor(oG)));
    oB = min(8191, max(0, floor(oB)));
    iR = floor(oR / 32) + 1; iG = floor(oG / 32) + 1; iB = floor(oB / 32) + 1;
    iR = min(256, max(1, iR)); iG = min(256, max(1, iG)); iB = min(256, max(1, iB));
    gR = lut(iR); gG = lut(iG); gB = lut(iB);
    if pack8
        rgb8 = uint8(cat(3, floor(gR/32), floor(gG/32), floor(gB/32)));
    else
        rgb8 = uint16(cat(3, gR, gG, gB));
    end
    % RTL writes the colour of (y-1,x-1) at (y,x). Shift to compare.
    if pack8
        z = zeros(size(rgb8), 'uint8');
    else
        z = zeros(size(rgb8), 'uint16');
    end
    z(2:end, 2:end, :) = rgb8(1:end-1, 1:end-1, :);
    z(1, :, :) = z(2, :, :);
    z(:, 1, :) = z(:, 2, :);
    rgb8 = z;
end

function [wb, n] = calib_awb(lin)
    mx = max(lin, [], 3); mn = min(lin, [], 3);
    sat = mx - mn;
    keep = mx > 0.05*8191 & mx < 0.90*8191 & sat < 0.08*8191;
    % walls are bright; also keep moderately saturated so we are not empty
    if nnz(keep) < 1000
        keep = mx > 0.05*8191 & mx < 0.92*8191;
    end
    n = nnz(keep);
    r = mean(lin(:,:,1), 'all', 'omitnan');
    rr = lin(:,:,1); gg = lin(:,:,2); bb = lin(:,:,3);
    r = mean(rr(keep)); g = mean(gg(keep)); b = mean(bb(keep));
    wb = int32(round([g/r, 1, g/b] * 1024));
    wb = max(512, min(4095, wb));
end

function M = sat_ccm(s)
    a = s + (1 - s) / 3;
    b = (1 - s) / 3;
    row = int32(round([a b b] * 1024));
    row(1) = 1024 - row(2) - row(3);
    M = int32([row; row([2 1 2]); row([2 2 1])]);
    % fix each row sum
    for i = 1:3
        M(i, i) = M(i, i) + (1024 - sum(M(i, :)));
    end
end

function lut = gen_srgb()
    lut = zeros(256, 1);
    for i = 0:255
        x = i / 255;
        if x <= 0.0031308
            y = 12.92 * x;
        else
            y = 1.055 * x^(1/2.4) - 0.055;
        end
        lut(i+1) = round(max(0, min(1, y)) * 8191);
    end
end

function de = bar_de(rgb)
    % Eight bars, sample the centre of each.
    ideal = [255 255 255; 255 255 0; 0 255 255; 0 255 0; ...
             255 0 255; 255 0 0; 0 0 255; 0 0 0];
    de = 0;
    [~, W, ~] = size(rgb);
    bw = floor(W / 8);
    for k = 1:8
        x = round((k - 0.5) * bw);
        patch = double(squeeze(rgb(200:800, x-10:x+10, :)));
        m = squeeze(mean(mean(patch, 1), 2));
        de = de + norm(m(:)' - ideal(k, :));
    end
    de = de / 8 / 3;
end

function [sr, sg, sb, cnt, hist] = stats_of(lin, lo, hi)
    y = (lin(:,:,1) + 2*lin(:,:,2) + lin(:,:,3)) / 4;
    mx = max(lin, [], 3);
    keep = mx >= lo & mx <= hi;
    rr = lin(:,:,1); gg = lin(:,:,2); bb = lin(:,:,3);
    sr = uint32(sum(rr(keep)));
    sg = uint32(sum(gg(keep)));
    sb = uint32(sum(bb(keep)));
    cnt = uint32(nnz(keep));
    h1 = uint32(nnz(y < 2048));
    h2 = uint32(nnz(y >= 2048 & y < 4096));
    h3 = uint32(nnz(y >= 4096 & y < 6144));
    h4 = uint32(nnz(y >= 6144));
    hist = [h1 h2 h3 h4];
end

function write_memh(path, raw13)
    v = floor(double(raw13') / 32); % store the 8 MSBs the way DDR does; TB shifts <<5
    % TB will present raw13 = byte<<5. Write the 8-bit value as hex.
    v = uint8(min(255, max(0, v)));
    fid = fopen(path, 'w');
    fprintf(fid, '%02X\n', v(:));
    fclose(fid);
end

function write_rgb(path, rgb13)
    fid = fopen(path, 'w');
    r = rgb13(:,:,1)'; g = rgb13(:,:,2)'; b = rgb13(:,:,3)';
    fprintf(fid, '%d %d %d\n', [double(r(:)) double(g(:)) double(b(:))]');
    fclose(fid);
end

function save_gamma_c(path, lut)
    fid = fopen(path, 'w');
    fprintf(fid, '%d\n', lut);
    fclose(fid);
end

function save_params(path, wb, ccm, lut)
    fid = fopen(path, 'w');
    fprintf(fid, 'wb %d %d %d\n', wb(1), wb(2), wb(3));
    fprintf(fid, 'ccm'); fprintf(fid, ' %d', ccm(:)'); fprintf(fid, '\n');
    fprintf(fid, 'gamma0 %d gamma128 %d gamma255 %d\n', lut(1), lut(129), lut(256));
    fprintf(fid, 'ae 0x30 0x28 0x30 0x28 0x51 0x18\n');
    fprintf(fid, 'black 0\n');
    fprintf(fid, 'stat_lo %d stat_hi %d\n', round(0.05*8191), round(0.90*8191));
    fclose(fid);
end
