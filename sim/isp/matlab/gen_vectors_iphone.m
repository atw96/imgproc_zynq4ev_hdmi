function gen_vectors_iphone(raw13, lsc, wb, ccm, lut, out)
% Center crop (stripes / cabinet) and a corner crop (large LSC radius).
crops = struct('name', {'center', 'corner'}, 'y0', {200, 900}, 'x0', {1000, 40});
for k = 1:2
    y0 = crops(k).y0; x0 = crops(k).x0;
    ch = 64; cw = 128;
    crop = raw13(y0+1:y0+ch, x0+1:x0+cw);
    ls = lsc;
    ls.cx = round(lsc.cx - x0);
    ls.cy = round(lsc.cy - y0);
    z = isp_fix(crop, 0, ls, wb, ccm, lut);
    write_memh(fullfile(out, ['stim_' crops(k).name '.mem']), crop);
    write_rgb(fullfile(out, ['gold_out_' crops(k).name '.txt']), z.rgb);
    write_rgb(fullfile(out, ['gold_lsc_' crops(k).name '.txt']), z.lsc);
    write_rgb(fullfile(out, ['gold_ccm_' crops(k).name '.txt']), z.ccm);
    fid = fopen(fullfile(out, ['lsc_' crops(k).name '.txt']), 'w');
    fprintf(fid, 'cx %.4f cy %.4f sh %d k %d %d %d en %d\n', ...
        ls.cx, ls.cy, ls.sh, ls.kR, ls.kG, ls.kB, ls.en);
    fclose(fid);
    fid = fopen(fullfile(out, ['regs_' crops(k).name '.txt']), 'w');
    cm = ccm.';
    fprintf(fid, '%d\n', [ls.cx; ls.cy; ls.sh; ls.kR; ls.kG; ls.kB; ls.en; ...
        wb(:); cm(:)]);
    fclose(fid);
end
% Identity / LSC-off reference uses the center crop.
crop = raw13(201:264, 1001:1128);
off = lsc; off.en = 0;
z = isp_fix(crop, 0, off, [1024 1024 1024], [1024 0 0; 0 1024 0; 0 0 1024], lut);
write_rgb(fullfile(out, 'gold_id_center.txt'), z.rgb);
% Huge k, tiny shift: the gain must hit the 4095 clamp away from the centre.
ext = off;
ext.en = 1; ext.kR = 60000; ext.kG = 60000; ext.kB = 60000;
ext.sh = 4; ext.cx = 64; ext.cy = 32;
z = isp_fix(crop, 0, ext, [1024 1024 1024], [1024 0 0; 0 1024 0; 0 0 1024], lut);
write_rgb(fullfile(out, 'gold_lsc_ext.txt'), z.rgb);
fid = fopen(fullfile(out, 'lsc_ext.txt'), 'w');
fprintf(fid, 'cx %d cy %d sh %d k %d %d %d en %d\n', ...
    ext.cx, ext.cy, ext.sh, ext.kR, ext.kG, ext.kB, ext.en);
fclose(fid);
fprintf('vectors written\n');
end

function write_memh(path, raw13)
v = uint8(min(255, max(0, floor(double(raw13') / 32))));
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
