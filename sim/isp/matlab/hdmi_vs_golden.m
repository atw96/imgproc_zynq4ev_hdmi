% Current HDMI scanout (VDMA framebuffer) versus the iPhone golden.
here = fileparts(mfilename('fullpath'));
root = fullfile(here, '..', '..', '..');
pc = fullfile(root, 'pc_viewer');
out = fullfile(here, 'out');
S = load(fullfile(out, 'calib.mat'), 'tform', 'rotk');
hdmi = median_u8(pc, 'hdmi');
iph = orient_exif(fullfile(root, 'golden_new_iphone_2101.JPG'));
% rotk is the rot90 count used when the tform was built. The n30 lock was 1.
if ~isfield(S, 'rotk')
    S.rotk = 1;
end
iph = rot90(iph, S.rotk);
iph_w = imwarp(iph, S.tform, 'OutputView', imref2d([1080 1920]));
imwrite(hdmi, fullfile(out, 'hdmi_median.png'));
imwrite(cat(2, hdmi, iph_w), fullfile(out, 'hdmi_vs_golden.png'));
mask = imread(fullfile(here, 'masks', 'static_mask.png')) > 0;
wall = imread(fullfile(here, 'masks', 'wall.png')) > 0;
cabinet = imread(fullfile(here, 'masks', 'cabinet.png')) > 0;
floor = imread(fullfile(here, 'masks', 'floor.png')) > 0;
stripe = imread(fullfile(here, 'masks', 'bag.png')) > 0;
fid = fopen(fullfile(out, 'hdmi_vs_golden.txt'), 'w');
report_region(fid, 'mask', hdmi, iph_w, mask);
report_region(fid, 'wall', hdmi, iph_w, wall);
report_region(fid, 'cabinet', hdmi, iph_w, cabinet);
report_region(fid, 'floor', hdmi, iph_w, floor);
report_region(fid, 'bag', hdmi, iph_w, stripe);
fclose(fid);
type(fullfile(out, 'hdmi_vs_golden.txt'));

function report_region(fid, name, a, b, m)
ra = chan(a, m); rb = chan(b, m);
sa = double(max(a, [], 3) - min(a, [], 3));
sb = double(max(b, [], 3) - min(b, [], 3));
d = region_de(a, b, m);
fprintf(fid, '%s n=%d dE=%.2f HDMI %.0f %.0f %.0f golden %.0f %.0f %.0f sat %.1f / %.1f\n', ...
    name, nnz(m), d, ra(1), ra(2), ra(3), rb(1), rb(2), rb(3), avg(sa, m), avg(sb, m));
fprintf('%s dE=%.2f HDMI %.0f %.0f %.0f golden %.0f %.0f %.0f\n', ...
    name, d, ra(1), ra(2), ra(3), rb(1), rb(2), rb(3));
end

function v = chan(im, m)
v = [avg(im(:,:,1), m) avg(im(:,:,2), m) avg(im(:,:,3), m)];
end

function d = region_de(a8, b8, mask)
sel = find(mask);
if numel(sel) > 8000
    sel = sel(1:50:end);
end
aa = reshape(double(a8) / 255, [], 3);
bb = reshape(double(b8) / 255, [], 3);
La = rgb2lab(reshape(aa(sel, :), [], 1, 3));
Lb = rgb2lab(reshape(bb(sel, :), [], 1, 3));
de = ciede2000(squeeze(La), squeeze(Lb));
d = sum(de(:)) / numel(de);
end

function rgb = median_u8(pc, prefix)
acc = zeros(1080, 1920, 3, 8, 'uint8');
for i = 0:7
    acc(:, :, :, i + 1) = read_rgb(fullfile(pc, sprintf('%s_%d.bin', prefix, i)));
end
rgb = median(acc, 4);
end

function rgb = read_rgb(path)
fid = fopen(path, 'r');
b = fread(fid, 1920 * 1080 * 4, 'uint8');
fclose(fid);
b = reshape(b, 4, 1920, 1080);
rgb = zeros(1080, 1920, 3, 'uint8');
rgb(:,:,1) = squeeze(b(1, :, :))';
rgb(:,:,2) = squeeze(b(2, :, :))';
rgb(:,:,3) = squeeze(b(3, :, :))';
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

function v = avg(im, m)
x = double(im(m));
v = sum(x(:)) / numel(x);
end
