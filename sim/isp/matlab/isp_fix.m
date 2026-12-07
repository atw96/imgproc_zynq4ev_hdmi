function out = isp_fix(raw13, black, lsc, wb, ccm, lut, byp)
% Fixed-point ISP matching img_preprocessor: BGGR demosaic, LSC, Q10 WB,
% signed Q10 CCM, 256-entry gamma, then the one-pixel lag of the RTL.
% out.rgb is uint16 13-bit at the output coordinate. Optional fields hold
% the pre-lag linear stages on the source grid.
% byp bits match 0x2C idx 23: 1 BLC, 2 demosaic, 4 LSC, 8 WB, 16 CCM, 32 LUT.
if nargin < 7
    byp = 0;
end
if bitand(byp, 1)
    black = 0;
end
if bitand(byp, 2)
    lin = repmat(double(raw13), [1 1 3]);
else
    lin = demosaic_bggr(raw13);
end
lin = max(0, double(lin) - double(black));
if bitand(byp, 4)
    lsc.en = 0;
end
if bitand(byp, 8)
    wb = [1024 1024 1024];
end
if bitand(byp, 16)
    ccm = [1024 0 0; 0 1024 0; 0 0 1024];
end
[h, w, ~] = size(lin);
[yy, xx] = ndgrid(0:h-1, 0:w-1);
g = lsc_gain(xx, yy, lsc);
acc = zeros(h, w, 3);
for c = 1:3
    acc(:, :, c) = q10_sat(lin(:, :, c), g(:, :, c));
end
wb_im = zeros(h, w, 3);
for c = 1:3
    wb_im(:, :, c) = q10_sat(acc(:, :, c), wb(c));
end
ccm_im = apply_ccm(wb_im, ccm);
if bitand(byp, 32)
    gam = ccm_im;
else
    idx = min(255, max(0, floor(ccm_im / 32)));
    gam = zeros(h, w, 3);
    for c = 1:3
        gam(:, :, c) = lut(idx(:, :, c) + 1);
    end
end
out.lsc = uint16(acc);
out.wb = uint16(wb_im);
out.ccm = uint16(ccm_im);
out.src = uint16(gam);
z = zeros(h, w, 3, 'uint16');
z(2:end, 2:end, :) = uint16(gam(1:end-1, 1:end-1, :));
z(1, :, :) = z(2, :, :);
z(:, 1, :) = z(:, 2, :);
out.rgb = z;
end

function lin = demosaic_bggr(raw13)
r = double(raw13);
p = padarray(r, [1 1], 'replicate');
c = p(2:end-1, 2:end-1);
n = p(1:end-2, 2:end-1); s = p(3:end, 2:end-1);
w = p(2:end-1, 1:end-2); e = p(2:end-1, 3:end);
nw = p(1:end-2, 1:end-2); ne = p(1:end-2, 3:end);
sw = p(3:end, 1:end-2); se = p(3:end, 3:end);
avg_ns = bitshift(uint32(n + s), -1);
avg_we = bitshift(uint32(w + e), -1);
avg_diag = bitshift(uint32(nw + ne + sw + se), -2);
avg_cross = bitshift(uint32(n + s + w + e), -2);
[yy, xx] = ndgrid(int32(0:size(r,1)-1), int32(0:size(r,2)-1));
tag = bitxor(bitor(bitshift(bitand(yy, 1), 1), bitand(xx, 1)), int32(0));
R = c; G = c; B = c;
m0 = tag == 0; m1 = tag == 1; m2 = tag == 2; m3 = tag == 3;
R(m0) = avg_diag(m0); G(m0) = avg_cross(m0); B(m0) = c(m0);
R(m1) = avg_ns(m1);   G(m1) = c(m1);         B(m1) = avg_we(m1);
R(m2) = avg_we(m2);   G(m2) = c(m2);         B(m2) = avg_ns(m2);
R(m3) = c(m3);        G(m3) = avg_cross(m3); B(m3) = avg_diag(m3);
lin = cat(3, double(R), double(G), double(B));
end

function g = lsc_gain(xx, yy, lsc)
dx = double(xx) - double(lsc.cx);
dy = double(yy) - double(lsc.cy);
r2 = dx .* dx + dy .* dy;
if ~lsc.en
    g = 1024 * ones([size(xx) 3]);
    return
end
ks = [lsc.kR lsc.kG lsc.kB];
g = zeros([size(xx) 3]);
for c = 1:3
    extra = floor(ks(c) .* r2 / 2^double(lsc.sh));
    gc = 1024 + extra;
    gc = min(4095, max(0, gc));
    g(:, :, c) = gc;
end
end

function y = q10_sat(pix, gain)
q = floor(double(pix) .* double(gain) / 1024);
y = min(8191, max(0, q));
end

function o = apply_ccm(im, ccm)
R = im(:, :, 1); G = im(:, :, 2); B = im(:, :, 3);
M = double(ccm);
acc = cat(3, ...
    M(1,1)*R + M(1,2)*G + M(1,3)*B, ...
    M(2,1)*R + M(2,2)*G + M(2,3)*B, ...
    M(3,1)*R + M(3,2)*G + M(3,3)*B);
q = floor(acc / 1024);
o = min(8191, max(0, q));
end
