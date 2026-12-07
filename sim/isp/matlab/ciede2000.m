function d = ciede2000(lab1, lab2)
% Vectorised CIEDE2000. lab rows are L*a*b*.
L1 = lab1(:,1); a1 = lab1(:,2); b1 = lab1(:,3);
L2 = lab2(:,1); a2 = lab2(:,2); b2 = lab2(:,3);
C1 = sqrt(a1.^2 + b1.^2);
C2 = sqrt(a2.^2 + b2.^2);
Cm = (C1 + C2) / 2;
G = 0.5 * (1 - sqrt(Cm.^7 ./ (Cm.^7 + 25^7)));
a1p = (1 + G) .* a1; a2p = (1 + G) .* a2;
C1p = sqrt(a1p.^2 + b1.^2); C2p = sqrt(a2p.^2 + b2.^2);
h1 = atan2d(b1, a1p); h1(h1 < 0) = h1(h1 < 0) + 360;
h2 = atan2d(b2, a2p); h2(h2 < 0) = h2(h2 < 0) + 360;
dL = L2 - L1;
dC = C2p - C1p;
dh = h2 - h1;
dh(dh > 180) = dh(dh > 180) - 360;
dh(dh < -180) = dh(dh < -180) + 360;
dh(C1p .* C2p == 0) = 0;
dH = 2 * sqrt(C1p .* C2p) .* sind(dh / 2);
Lm = (L1 + L2) / 2;
Cp = (C1p + C2p) / 2;
hp = (h1 + h2) / 2;
hp(abs(h1 - h2) > 180 & h1 + h2 < 360) = hp(abs(h1 - h2) > 180 & h1 + h2 < 360) + 180;
hp(abs(h1 - h2) > 180 & h1 + h2 >= 360) = hp(abs(h1 - h2) > 180 & h1 + h2 >= 360) - 180;
hp(C1p .* C2p == 0) = h1(C1p .* C2p == 0) + h2(C1p .* C2p == 0);
T = 1 - 0.17*cosd(hp - 30) + 0.24*cosd(2*hp) + 0.32*cosd(3*hp + 6) - 0.20*cosd(4*hp - 63);
SL = 1 + 0.015 * (Lm - 50).^2 ./ sqrt(20 + (Lm - 50).^2);
SC = 1 + 0.045 * Cp;
SH = 1 + 0.015 * Cp .* T;
dtheta = 30 * exp(-((hp - 275) / 25).^2);
RC = 2 * sqrt(Cp.^7 ./ (Cp.^7 + 25^7));
RT = -sind(2 * dtheta) .* RC;
d = sqrt((dL./SL).^2 + (dC./SC).^2 + (dH./SH).^2 + RT .* (dC./SC) .* (dH./SH));
end
