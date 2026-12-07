function report_iphone(before8, after13, iphone8, mask, wall, cabinet, stripe, floor, out)
tmp = double(after13) ./ 32;
after8 = reshape(uint8(tmp(:)), size(tmp));
imwrite(cat(2, before8, after8, iphone8), fullfile(out, 'compare_iphone.png'));
base = score(before8, iphone8, mask, wall, cabinet, stripe, floor);
fit = score(after8, iphone8, mask, wall, cabinet, stripe, floor);
fid = fopen(fullfile(out, 'iphone_report.txt'), 'w');
fprintf(fid, 'baseline dE=%.2f satRatio=%.2f dY=%.1f wallRG=%.1f wallBG=%.1f stripeBR=%.1f\n', ...
    base.de, base.satRatio, base.dy, base.wallRG, base.wallBG, base.stripeBR);
fprintf(fid, 'fitted   dE=%.2f satRatio=%.2f dY=%.1f wallRG=%.1f wallBG=%.1f stripeBR=%.1f\n', ...
    fit.de, fit.satRatio, fit.dy, fit.wallRG, fit.wallBG, fit.stripeBR);
fprintf(fid, 'regions base wall=%.1f cab=%.1f floor=%.1f\n', base.wall, base.cab, base.floor);
fprintf(fid, 'regions fit  wall=%.1f cab=%.1f floor=%.1f\n', fit.wall, fit.cab, fit.floor);
fclose(fid);
fprintf('baseline dE=%.2f fitted dE=%.2f satRatio %.2f -> %.2f\n', ...
    base.de, fit.de, base.satRatio, fit.satRatio);
end

function s = score(a8, b8, mask, wall, cabinet, stripe, floor)
s.de = region_de(a8, b8, mask);
s.wall = region_de(a8, b8, wall);
s.cab = region_de(a8, b8, cabinet);
s.floor = region_de(a8, b8, floor);
sa = sat_of(a8); sb = sat_of(b8);
s.satRatio = mean(sa(mask)) / max(mean(sb(mask)), 1);
ya = mean(double(a8), 3); yb = mean(double(b8), 3);
s.dy = mean(ya(mask) - yb(mask));
s.wallRG = mean_mask(double(a8(:,:,1)) - double(a8(:,:,2)), wall) - mean_mask(double(b8(:,:,1)) - double(b8(:,:,2)), wall);
s.wallBG = mean_mask(double(a8(:,:,3)) - double(a8(:,:,2)), wall) - mean_mask(double(b8(:,:,3)) - double(b8(:,:,2)), wall);
s.stripeBR = mean_mask(double(a8(:,:,3)) - double(a8(:,:,1)), stripe);
end

function d = region_de(a8, b8, mask)
if nnz(mask) < 50
    d = nan; return
end
sel = find(mask);
if numel(sel) > 8000
    sel = sel(1:50:end);
end
aa = reshape(double(a8)/255, [], 3); bb = reshape(double(b8)/255, [], 3);
La = rgb2lab(reshape(aa(sel, :), [], 1, 3));
Lb = rgb2lab(reshape(bb(sel, :), [], 1, 3));
d = mean(ciede2000(squeeze(La), squeeze(Lb)));
end

function v = mean_mask(a, mask)
if nnz(mask) < 20
    v = nan;
else
    v = mean(a(mask));
end
end

function s = sat_of(rgb)
s = max(rgb, [], 3) - min(rgb, [], 3);
s = double(s);
end
