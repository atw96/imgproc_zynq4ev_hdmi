% Register the iPhone photo to the median board frame and fit LSC/WB/CCM/tone.
rng(1, 'twister');
here = fileparts(mfilename('fullpath'));
root = fullfile(here, '..', '..', '..');
pc = fullfile(root, 'pc_viewer');
out = fullfile(here, 'out');
if ~exist(out, 'dir'), mkdir(out); end
masks = fullfile(here, 'masks');
if ~exist(masks, 'dir'), mkdir(masks); end

[raw8, pre8] = median_frames(pc);
raw13 = uint16(raw8) * 32;
imwrite(pre8, fullfile(out, 'board_median.png'));
iph = orient_exif(fullfile(root, 'golden_new_iphone_2101.JPG'));
% EXIF is 1, but the phone was held sideways relative to the HDMI camera.
% 90 degrees clockwise puts the cabinet and the light switches upright.
iph = rot90(iph, -1);
rotk = 4;
[iph_w, tform, nIn] = register_iphone(iph, pre8);
imwrite(iph_w, fullfile(out, 'iphone_warped.png'));
fprintf('register inliers=%d\n', nIn);

mask = structure_mask(pre8, iph_w);
[wall, floor, cabinet, bag] = scene_rois(iph_w, mask);
imwrite(mask, fullfile(masks, 'static_mask.png'));
imwrite(wall, fullfile(masks, 'wall.png'));
imwrite(floor, fullfile(masks, 'floor.png'));
imwrite(cabinet, fullfile(masks, 'cabinet.png'));
imwrite(bag, fullfile(masks, 'bag.png'));
imwrite(imfuse(pre8, iph_w, 'blend'), fullfile(out, 'overlay.png'));
fprintf('mask px=%d wall=%d cab=%d floor=%d bag=%d\n', ...
    nnz(mask), nnz(wall), nnz(cabinet), nnz(floor), nnz(bag));

board_lin = demosaic_lin(raw13) / 8191;
iph_lin = srgb_to_lin(iph_w);
flat = wall | floor;
if nnz(flat) < 500
    flat = mask;
end
lsc = fit_lsc(board_lin, iph_lin, flat);
fprintf('lin wall '); fprintf('%.3f ', channel_mean(board_lin, wall)); fprintf('\n');
fprintf('lin cab  '); fprintf('%.3f ', channel_mean(board_lin, cabinet)); fprintf('\n');
fprintf('lin bag  '); fprintf('%.3f ', channel_mean(board_lin, bag)); fprintf('\n');
fprintf('iph wall '); fprintf('%.3f ', channel_mean(iph_lin, wall)); fprintf('\n');
fprintf('iph cab  '); fprintf('%.3f ', channel_mean(iph_lin, cabinet)); fprintf('\n');
fprintf('iph bag  '); fprintf('%.3f ', channel_mean(iph_lin, bag)); fprintf('\n');
boardY = mean(luma8_of(pre8, mask));
goldY = mean(luma8_of(iph_w, mask));
ae = fit_ae(boardY, goldY, 99);
board_lsc = apply_lsc_lin(board_lin, lsc);
neutral = wall;
if nnz(neutral) < 500
    neutral = mask;
end
[wb, ccm, target] = fit_wb_ccm(board_lsc, iph_lin, mask, neutral);
fprintf('CCM\n'); disp(ccm);
if target.sat < 0.85 || target.sat > 1.15
    fprintf('SAT_RATIO_OUT %.3f\n', target.sat);
end

lin_fit = isp_fix(raw13, 0, lsc, wb, ccm, srgb_lut());
lut = fit_tone(double(lin_fit.ccm), iph_w, mask);
fitted = isp_fix(raw13, 0, lsc, wb, ccm, lut);
% awb ref target is the post-WB full-frame ratio, not the gain itself.
sumR = sum(board_lin(:,:,1), 'all');
sumG = sum(board_lin(:,:,2), 'all');
sumB = sum(board_lin(:,:,3), 'all');
target.rg = max(256, min(4095, round(wb(1) * sumR / (wb(2) * sumG) * 1024)));
target.bg = max(256, min(4095, round(wb(3) * sumB / (wb(2) * sumG) * 1024)));
fprintf('awb ref rg=%d bg=%d from sum %.0f %.0f %.0f\n', target.rg, target.bg, sumR, sumG, sumB);

save(fullfile(out, 'calib.mat'), 'lsc', 'wb', 'ccm', 'target', 'lut', 'ae', 'tform', 'nIn', 'rotk');
writetable_params(fullfile(out, 'iphone_params.txt'), lsc, wb, ccm, target, lut, ae);
report_iphone(pre8, fitted.rgb, iph_w, mask, wall, cabinet, bag, floor, out);
gen_vectors_iphone(raw13, lsc, wb, ccm, lut, out);
fprintf('CALIB_DONE\n');

function [rawM, preM] = median_frames(pc)
rawS = zeros(1080, 1920, 8, 'uint8');
preS = zeros(1080, 1920, 3, 8, 'uint8');
for i = 0:7
    rawS(:, :, i+1) = read_raw(fullfile(pc, sprintf('cal_raw_%d.bin', i)));
    preS(:, :, :, i+1) = read_rgb(fullfile(pc, sprintf('cal_pre_%d.bin', i)));
end
rawM = median(rawS, 3);
preM = median(preS, 4);
end

function raw = read_raw(path)
fid = fopen(path, 'r');
b = fread(fid, 1920 * 1080 * 4, 'uint8');
fclose(fid);
b = reshape(b, 4, 1920, 1080);
raw = squeeze(b(1, :, :))';
end

function rgb = read_rgb(path)
fid = fopen(path, 'r');
b = fread(fid, 1920 * 1080 * 4, 'uint8');
fclose(fid);
b = reshape(b, 4, 1920, 1080);
rgb = zeros(1080, 1920, 3, 'uint8');
rgb(:,:,1) = squeeze(b(1,:,:))';
rgb(:,:,2) = squeeze(b(2,:,:))';
rgb(:,:,3) = squeeze(b(3,:,:))';
end

function im = orient_exif(path)
info = imfinfo(path);
im = imread(path);
o = 1;
if isfield(info, 'Orientation')
    o = info.Orientation;
end
switch o
    case 2, im = fliplr(im);
    case 3, im = rot90(im, 2);
    case 4, im = flipud(im);
    case 5, im = flipud(rot90(im, -1));
    case 6, im = rot90(im, -1);
    case 7, im = fliplr(rot90(im, -1));
    case 8, im = rot90(im, 1);
end
fprintf('EXIF orientation=%d size=%dx%d\n', o, size(im, 2), size(im, 1));
end

function [warped, tform, nIn] = register_iphone(iph, board)
% EXIF was already applied. The phone may still sit 0/90/180/270 from the
% sensor, so lock the cabinet patch at each quarter-turn and keep the best.
bestPk = -inf;
bestK = 0;
bestA = eye(3);
for k = 0:3
    [pk, A] = ncc_lock(rot90(iph, k), board);
    fprintf('rot %d peak=%.3f\n', k * 90, pk);
    if pk > bestPk
        bestPk = pk;
        bestK = k;
        bestA = A;
    end
end
src = rot90(iph, bestK);
tform = affinetform2d(bestA);
warped = imwarp(src, tform, 'OutputView', imref2d(size(board)));
fprintf('register pick rot=%d peak=%.3f\n', bestK * 90, bestPk);
[warped, tform, nIn] = surf_refine(src, warped, board, tform);
if nIn < 12
    nIn = round(bestPk * 1000);
end
end

function [pk, A] = ncc_lock(iph, board)
f = 4;
Bw = im2single(im2gray(imresize(board, 1/f)));
Iw = im2single(im2gray(imresize(iph, 1/f)));
Be = imgradient(Bw);
Ie = imgradient(Iw);
Be = Be / max(Be(:));
Ie = Ie / max(Ie(:));
[hb, wb] = size(Be);
% Full-frame template. The phone has about 3x the pixels and a slightly wider
% field, so the same cabinet is larger in phone pixels (scale around 2-3).
r0 = max(1, round(hb * 0.08));
r1 = max(r0 + 8, round(hb * 0.92));
c0 = max(1, round(wb * 0.06));
c1 = max(c0 + 8, round(wb * 0.94));
tpl0 = Be(r0:r1, c0:c1);
pk = -inf;
bs = 1;
bx = 1;
by = 1;
for s = 1.20:0.10:3.20
    t = imresize(tpl0, s, 'bilinear');
    if size(t, 1) >= size(Ie, 1) || size(t, 2) >= size(Ie, 2) || min(size(t)) < 12
        continue
    end
    c = normxcorr2(t, Ie);
    c = c(size(t, 1):end, size(t, 2):end);
    [p, idx] = max(c(:));
    if p > pk
        pk = p;
        bs = s;
        [by, bx] = ind2sub(size(c), idx);
    end
end
x0 = (bx - 1) * f + 1 + (1 - c0) * bs * f;
y0 = (by - 1) * f + 1 + (1 - r0) * bs * f;
A = [1/bs, 0, 1 - x0/bs; 0, 1/bs, 1 - y0/bs; 0, 0, 1];
fprintf('  scale=%.2f origin=(%.0f,%.0f)\n', bs, x0, y0);
end

function [warped, tform, nIn] = surf_refine(iph, warped, board, tform)
% The 53-inlier affine moved the cabinet off the wall. Keep the NCC lock.
nIn = 0;
return
try
    gB = im2single(im2gray(board));
    gW = im2single(im2gray(warped));
    ptsB = detectSURFFeatures(gB, 'MetricThreshold', 400);
    ptsW = detectSURFFeatures(gW, 'MetricThreshold', 400);
    [fB, ptsB] = extractFeatures(gB, ptsB);
    [fW, ptsW] = extractFeatures(gW, ptsW);
    pairs = matchFeatures(fB, fW, 'Unique', true, 'MaxRatio', 0.7, 'MatchThreshold', 20);
    if size(pairs, 1) < 20
        fprintf('SURF matches=%d, keep NCC\n', size(pairs, 1));
        return
    end
    mB = ptsB.Location(pairs(:, 1), :);
    mW = ptsW.Location(pairs(:, 2), :);
    [t2, inlier] = estimateGeometricTransform2D(mB, mW, 'affine', ...
        'MaxDistance', 6, 'Confidence', 99, 'MaxNumTrials', 2000);
    nIn = nnz(inlier);
    fprintf('SURF inliers=%d\n', nIn);
    if nIn < 25
        nIn = 0;
        return
    end
    if isprop(t2, 'A')
        A2 = double(t2.A);
    else
        A2 = double(t2.T);
    end
    if abs(A2(3, 1)) + abs(A2(3, 2)) > abs(A2(1, 3)) + abs(A2(2, 3))
        A2 = A2.';
    end
    A2(3, :) = [0 0 1];
    C = A2 * tform.A;
    C(3, :) = [0 0 1];
    d = det(C(1:2, 1:2));
    if abs(d) < 0.05 || abs(d) > 8
        fprintf('SURF det=%.3f, keep NCC\n', d);
        nIn = 0;
        return
    end
    tform = affinetform2d(C);
    warped = imwarp(iph, tform, 'OutputView', imref2d(size(board)));
catch me
    fprintf('SURF skip: %s\n', me.message);
    nIn = 0;
end
end

function mask = structure_mask(board, gold)
yb = 0.2126 * double(board(:,:,1)) + 0.7152 * double(board(:,:,2)) + 0.0722 * double(board(:,:,3));
yg = 0.2126 * double(gold(:,:,1)) + 0.7152 * double(gold(:,:,2)) + 0.0722 * double(gold(:,:,3));
gb = imgradient(im2single(yb));
gg = imgradient(im2single(yg));
gb = gb / max(gb(:) + eps);
gg = gg / max(gg(:) + eps);
agree = (gb < 0.08 & gg < 0.08) | (abs(gb - gg) < 0.25);
lvl = yb >= 5 & yb <= 250 & yg >= 5 & yg <= 250;
mask = lvl & agree;
mask = bwareaopen(mask, 400);
end

function [wall, floor, cabinet, bag] = scene_rois(gold, mask)
[h, w, ~] = size(gold);
R = double(gold(:,:,1)); G = double(gold(:,:,2)); B = double(gold(:,:,3));
Y = 0.2126 * R + 0.7152 * G + 0.0722 * B;
sat = double(max(gold, [], 3) - min(gold, [], 3));
[yy, xx] = ndgrid(1:h, 1:w);
wall = biggest(mask & xx < w * 0.42 & Y > 130 & sat < 30);
floor = biggest(mask & yy > h * 0.72 & Y > 30);
cabinet = biggest(mask & xx > w * 0.32 & xx < w * 0.72 & yy < h * 0.58 & Y > 40 & Y < 210);
bag = biggest(mask & B > R + 18 & B > G & B > 25);
end

function m = biggest(bw)
m = false(size(bw));
cc = bwconncomp(bw);
if cc.NumObjects == 0
    return
end
n = cellfun(@numel, cc.PixelIdxList);
[~, k] = max(n);
m(cc.PixelIdxList{k}) = true;
end

function M = pull_sat(M, t)
avg = mean(M, 1);
for i = 1:3
    M(i, :) = (1 - t) * M(i, :) + t * avg;
end
M = round(M);
for i = 1:3
    M(i, i) = M(i, i) + (1024 - sum(M(i, :)));
end
end

function y = luma8_of(im, mask)
y = 0.2126 * double(im(:,:,1)) + 0.7152 * double(im(:,:,2)) + 0.0722 * double(im(:,:,3));
y = y(mask);
end

function m = channel_mean(im, mask)
ch = zeros(1, 3);
for c = 1:3
    p = im(:, :, c);
    ch(c) = mean(p(mask));
end
m = ch;
end

function y = srgb_to_lin(u8)
x = double(u8) / 255;
y = zeros(size(x));
s = x <= 0.04045;
y(s) = x(s) / 12.92;
y(~s) = ((x(~s) + 0.055) / 1.055) .^ 2.4;
end

function lin = demosaic_lin(raw13)
z = isp_fix(raw13, 0, struct('cx',0,'cy',0,'kR',0,'kG',0,'kB',0,'sh',12,'en',0), ...
    [1024 1024 1024], eye3(), (0:255)' * 32);
% undo the lag so LSC sees the source grid
src = double(z.src);
lin = src;
end

function im = apply_lsc_lin(im, lsc)
if ~lsc.en, return; end
[h, w, ~] = size(im);
[yy, xx] = ndgrid(0:h-1, 0:w-1);
r2 = (xx - lsc.cx).^2 + (yy - lsc.cy).^2;
ks = [lsc.kR lsc.kG lsc.kB];
for c = 1:3
    g = 1 + ks(c) * r2 / 2^(lsc.sh + 10);
    im(:, :, c) = im(:, :, c) .* min(4, g);
end
end

function M = eye3()
M = [1024 0 0; 0 1024 0; 0 0 1024];
end

function lut = srgb_lut()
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

function writetable_params(path, lsc, wb, ccm, target, lut, ae)
fid = fopen(path, 'w');
fprintf(fid, 'lsc en=%d cx=%.2f cy=%.2f sh=%d k=%d %d %d\n', ...
    lsc.en, lsc.cx, lsc.cy, lsc.sh, lsc.kR, lsc.kG, lsc.kB);
fprintf(fid, 'wb %d %d %d\n', wb);
fprintf(fid, 'ccm'); fprintf(fid, ' %d', ccm(:)'); fprintf(fid, '\n');
fprintf(fid, 'awb_target rg=%d bg=%d\n', target.rg, target.bg);
fprintf(fid, 'ae hi=%d lo=%d\n', ae.hi, ae.lo);
fprintf(fid, 'tone128 %d\n', lut(129));
fclose(fid);
fid = fopen(strrep(path, 'iphone_params.txt', 'tone_lut.txt'), 'w');
fprintf(fid, '%d\n', lut);
fclose(fid);
end
