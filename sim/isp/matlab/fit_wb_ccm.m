function [wb, ccm, target] = fit_wb_ccm(board, iphone, mask, wall)
% board, iphone: linear RGB 0..1. Row-sum of CCM stays 1024 (white stays white).
% wb is Q10 with G fixed at 1024. target.rg/bg are the AWB setpoints (Q10).
b = reshape(board, [], 3);
t = reshape(iphone, [], 3);
m = mask(:);
b = b(m, :); t = t(m, :);
ok = all(b > 0.02 & b < 0.92, 2) & all(t > 0.02 & t < 0.95, 2);
b = b(ok, :); t = t(ok, :);
if size(b, 1) < 50
    wb = [1024 1024 1024];
    ccm = [1024 0 0; 0 1024 0; 0 0 1024];
    target.rg = 1024; target.bg = 1024;
    fprintf('WB/CCM skipped, only %d pixels\n', size(b, 1));
    return
end
if size(b, 1) > 6000
    sel = randperm(size(b, 1), 6000);
    b = b(sel, :); t = t(sel, :);
end
% White balance from the wall, so the matrix does not have to carry the tint.
wb_d = [1 1 1];
if nnz(wall) > 500
    bw = reshape(board, [], 3); bw = bw(wall(:), :);
    tw = reshape(iphone, [], 3); tw = tw(wall(:), :);
    bw = median(bw, 1); tw = median(tw, 1);
    wb_d = (tw ./ max(bw, 1e-4)) ./ (tw(2) / max(bw(2), 1e-4));
end
wb_d = max(0.5, min(4, wb_d));
b = b .* wb_d;
% The matrix keeps each row summing to 1, so it cannot lift exposure.
% Match luma first; the tone LUT does the real brightness curve.
yb = b * [0.2126; 0.7152; 0.0722];
yt = t * [0.2126; 0.7152; 0.0722];
b = b * (mean(yt) / max(mean(yb), 1e-4));
% Diagonal of the row-sum-1 matrix stays in [1.0, 2.5]. Off-diagonals may be
% negative so the small sensor chroma is not mixed back to gray.
x0 = [-0.15; -0.15; -0.15; -0.15; -0.15; -0.15];
fun = @(x) ccm_cost(b, t, x);
A = [ 1 1 0 0 0 0; 0 0 1 1 0 0; 0 0 0 0 1 1; ...
     -1 -1 0 0 0 0; 0 0 -1 -1 0 0; 0 0 0 0 -1 -1];
ub = [0; 0; 0; 1.5; 1.5; 1.5];
opts = optimoptions('fmincon', 'Display', 'off', 'MaxIterations', 80, ...
    'MaxFunctionEvaluations', 800);
x = fmincon(fun, x0, A, ub, [], [], -1.2 * ones(6, 1), 0.4 * ones(6, 1), [], opts);
M = row_matrix(x);
% Quantise to Q10 and restore the row sum exactly.
Mq = int32(round(M * 1024));
for i = 1:3
    Mq(i, i) = 1024 - (sum(Mq(i, :)) - Mq(i, i));
end
ccm = double(Mq);
wb = int32(max(512, min(4095, round(wb_d / wb_d(2) * 1024))));
wb = double(wb);
% The caller fills these from the post-WB full-frame ratio, not from the gain.
target.rg = 0;
target.bg = 0;
yq = max(0, b * (ccm / 1024).');
cb = mean(max(yq, [], 2) - min(yq, [], 2));
ct = mean(max(t, [], 2) - min(t, [], 2));
target.sat = cb / max(ct, 1e-4);
fprintf('WB %d %d %d\n', wb);
fprintf('CCM\n'); disp(ccm);
fprintf('fit dE %.2f satRatio %.3f on %d px\n', fun(x), target.sat, size(b, 1));
end

function c = ccm_cost(b, t, x)
y = apply_row(b, x);
d = mean(de00_rgb(y, t));
cb = mean(max(y, [], 2) - min(y, [], 2));
ct = mean(max(t, [], 2) - min(t, [], 2));
ratio = cb / max(ct, 1e-4);
pen = 0;
if ratio < 0.90
    pen = 80 * (0.90 - ratio) ^ 2;
elseif ratio > 1.10
    pen = 80 * (ratio - 1.10) ^ 2;
end
c = d + 0.05 * sum(x .^ 2) + pen;
end

function M = row_matrix(x)
M = [1 - x(1) - x(2), x(1), x(2); ...
     x(3), 1 - x(3) - x(4), x(4); ...
     x(5), x(6), 1 - x(5) - x(6)];
end

function y = apply_row(b, x)
M = row_matrix(x);
y = b * M.';
y = max(0, y);
end

function d = de00_rgb(a, b)
a = min(1, max(0, a));
b = min(1, max(0, b));
La = rgb2lab(reshape(a, [], 1, 3));
Lb = rgb2lab(reshape(b, [], 1, 3));
d = ciede2000(squeeze(La), squeeze(Lb));
end
