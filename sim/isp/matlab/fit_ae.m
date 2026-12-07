function ae = fit_ae(boardY, goldY, hi0)
% Window follows board mean luma / golden mean luma. The RAW itself is not scaled.
ratio = goldY / max(boardY, 1);
hi = min(112, max(16, round(double(hi0) * ratio)));
lo = max(8, hi - 12);
ae = struct('boardY', boardY, 'goldY', goldY, 'ratio', ratio, ...
    'scale', 1, 'hi', hi, 'lo', lo);
fprintf('AE boardY=%.1f goldY=%.1f ratio=%.3f aewin %d %d\n', ...
    boardY, goldY, ratio, hi, lo);
end
