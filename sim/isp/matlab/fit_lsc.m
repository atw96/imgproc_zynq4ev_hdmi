function lsc = fit_lsc(board, iphone, mask)
% Radial gain g = 1024 + k * r^2 / 2^sh, per channel, from a flat mask.
% board and iphone are linear RGB, same size, in 0..1.
[h, w, ~] = size(board);
[yy, xx] = ndgrid(0:h-1, 0:w-1);
cx = round((w - 1) / 2);
cy = round((h - 1) / 2);
r2 = (xx - cx).^2 + (yy - cy).^2;
sh = 12;
lsc = struct('cx', cx, 'cy', cy, 'kR', 0, 'kG', 0, 'kB', 0, 'sh', sh, 'en', 0);
if nnz(mask) < 2000
    return
end
ks = zeros(1, 3);
for c = 1:3
    b = board(:, :, c);
    t = iphone(:, :, c);
    rb = r2(mask);
    ratio = t(mask) ./ max(b(mask), 1e-4);
    % Divide out the global exposure. LSC is only the radial part;
    % AE and WB own the centre gain.
    near = rb < prctile(rb, 15);
    c0 = median(ratio(near));
    x = rb / 2^(sh + 10);
    y = ratio / max(c0, 1e-4) - 1;
    k = (x' * y) / max(x' * x, 1e-12);
    ks(c) = max(0, min(65535, round(k)));
end
corner = cx^2 + cy^2;
for c = 1:3
    gcorner = 1 + ks(c) * corner / 2^(sh + 10);
    if gcorner > 1.7
        ks(c) = (0.7) * 2^(sh + 10) / corner;
    end
end
lsc.kR = round(ks(1)); lsc.kG = round(ks(2)); lsc.kB = round(ks(3));
kk = [lsc.kR lsc.kG lsc.kB];
base = 0; fitv = 0;
for c = 1:3
    b = board(:, :, c); t = iphone(:, :, c);
    sel = mask & b > 0.02 & b < 0.9;
    ratio = t(sel) ./ max(b(sel), 1e-4);
    c0 = median(ratio);
    g = min(1.7, 1 + kk(c) * r2 / 2^(sh + 10));
    base = base + mean((b(sel) * c0 - t(sel)).^2);
    fitv = fitv + mean((b(sel) .* g(sel) * c0 - t(sel)).^2);
end
if base > 0 && (base - fitv) / base >= 0.10
    lsc.en = 1;
end
fprintf('LSC en=%d k=%d %d %d residual %.4f -> %.4f\n', ...
    lsc.en, lsc.kR, lsc.kG, lsc.kB, base, fitv);
end
