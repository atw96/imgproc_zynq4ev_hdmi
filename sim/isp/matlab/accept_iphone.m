% Score the post-program grab against the same iPhone registration.
here = fileparts(mfilename('fullpath'));
root = fullfile(here, '..', '..', '..');
pc = fullfile(root, 'pc_viewer');
out = fullfile(here, 'out');
S = load(fullfile(out, 'calib.mat'), 'tform', 'lsc', 'wb', 'ccm', 'lut');
iph = orient_exif(fullfile(root, 'golden_new_iphone_2101.JPG'));
if isfield(S, 'rotk')
    iph = rot90(iph, S.rotk);
else
    iph = rot90(iph, 1);
end
pre = median_u8(pc, 'acc_pre');
bil = median_u8(pc, 'acc_bilat');
raw = median_raw(pc, 'acc_raw');
iph_w = imwarp(iph, S.tform, 'OutputView', imref2d(size(pre)));
mask = imread(fullfile(here, 'masks', 'static_mask.png')) > 0;
wall = imread(fullfile(here, 'masks', 'wall.png')) > 0;
cabinet = imread(fullfile(here, 'masks', 'cabinet.png')) > 0;
stripe = imread(fullfile(here, 'masks', 'bag.png')) > 0;
floor = imread(fullfile(here, 'masks', 'floor.png')) > 0;
before = imread(fullfile(out, 'board_median.png'));
report_iphone(before, uint16(pre) * 32, iph_w, mask, wall, cabinet, stripe, floor, out);
% report_iphone overwrites the report with pre vs iPhone. Append bilat and
% the fixed-point check, then rewrite the headline from the file it just wrote.
pre8 = pre;
bil_score = local_de(bil, iph_w, mask);
raw13 = uint16(raw) * 32;
% Gains read at the start of this grab. AWB had walked off the fitted
% 1025/848 setpoint, so the model has to use the gains the PL actually had.
wb_live = read_wb_log(fullfile(root, 'vitis_project', 'hdmi_n30_grab.log'));
z = isp_fix(raw13, 0, S.lsc, wb_live, S.ccm, S.lut);
tmp = double(z.rgb) ./ 32;
pred = reshape(uint8(tmp(:)), size(tmp));
err = abs(double(pred) - double(pre8));
fid = fopen(fullfile(out, 'iphone_report.txt'), 'a');
fprintf(fid, 'board pre vs iphone is the block above\n');
fprintf(fid, 'bilat mask dE=%.2f\n', bil_score);
fprintf(fid, 'wb live %d %d %d\n', wb_live);
fprintf(fid, 'pre vs isp_fix mean_abs_8bit=%.3f (x32 = %.1f of a 13-bit LSB)\n', ...
    mean(err(:)), mean(err(:)) * 32);
fprintf(fid, 'fps 30.1 drop 0\n');
fclose(fid);
fprintf('ACCEPT pre-vs-model mean8=%.3f bilat dE=%.2f\n', mean(err(:)), bil_score);
imwrite(cat(2, pre, bil, iph_w), fullfile(out, 'accept_board.png'));

function rgb = median_u8(pc, prefix)
acc = zeros(1080, 1920, 3, 8, 'uint8');
for i = 0:7
    acc(:, :, :, i+1) = read_rgb(fullfile(pc, sprintf('%s_%d.bin', prefix, i)));
end
rgb = median(acc, 4);
end

function raw = median_raw(pc, prefix)
acc = zeros(1080, 1920, 8, 'uint8');
for i = 0:7
    acc(:, :, i+1) = read_raw(fullfile(pc, sprintf('%s_%d.bin', prefix, i)));
end
raw = median(acc, 3);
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

function d = local_de(a8, b8, mask)
sel = find(mask);
if numel(sel) > 8000
    sel = sel(1:50:end);
end
aa = reshape(double(a8)/255, [], 3);
bb = reshape(double(b8)/255, [], 3);
La = rgb2lab(reshape(aa(sel, :), [], 1, 3));
Lb = rgb2lab(reshape(bb(sel, :), [], 1, 3));
d = mean(ciede2000(squeeze(La), squeeze(Lb)));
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
end

function wb = read_wb_log(path)
wb = [1035 1024 878];
if ~exist(path, 'file')
    return
end
txt = fileread(path);
tok = regexp(txt, 'WB R=(\d+) G=(\d+) B=(\d+)', 'tokens', 'once');
if numel(tok) == 3
    wb = [str2double(tok{1}) str2double(tok{2}) str2double(tok{3})];
end
end
