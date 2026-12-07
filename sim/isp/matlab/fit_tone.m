function lut = fit_tone(board13, iphone8, mask)
% Monotonic 256-entry 13-bit LUT. Slope is capped so a dark capture cannot
% pin the middle of the curve at full scale; sRGB fills the gaps.
srgb = srgb_u8();
binL = min(255, max(0, round(luma13(board13) / 32)));
yI = luma8(iphone8);
med = nan(256, 1);
for i = 0:255
    sel = mask & (binL == i);
    if nnz(sel) >= 40
        med(i + 1) = median(yI(sel));
    end
end
x = find(~isnan(med));
if numel(x) < 8
    lut = round(srgb / 255 * 8191);
    lut(1) = 0; lut(end) = 8191;
    return
end
v = interp1(x, med(x), (1:256).', 'pchip', 'extrap');
v = min(255, max(0, v));
v(1) = 0;
for i = 2:256
    v(i) = min(max(v(i), v(i - 1)), v(i - 1) + 1.5);
end
if v(end) < 250
    k0 = find(v > 1, 1, 'last');
    if isempty(k0), k0 = 200; end
    v(k0:end) = linspace(v(k0), 255, 256 - k0 + 1);
end
v = 0.85 * v + 0.15 * srgb;
v(1) = 0;
for i = 2:256
    if v(i) < v(i - 1)
        v(i) = v(i - 1);
    end
end
lut = round(v / 255 * 8191);
lut(1) = 0;
lut(end) = 8191;
fprintf('tone lut(32)=%d lut(128)=%d lut(220)=%d\n', lut(33), lut(129), lut(221));
end

function y = luma13(im)
y = double(im(:,:,1)) * 0.2126 + double(im(:,:,2)) * 0.7152 + double(im(:,:,3)) * 0.0722;
end

function y = luma8(im)
y = double(im(:,:,1)) * 0.2126 + double(im(:,:,2)) * 0.7152 + double(im(:,:,3)) * 0.0722;
end

function y = srgb_u8()
y = zeros(256, 1);
for i = 0:255
    x = i / 255;
    if x <= 0.0031308
        t = 12.92 * x;
    else
        t = 1.055 * x^(1/2.4) - 0.055;
    end
    y(i + 1) = max(0, min(1, t)) * 255;
end
end
