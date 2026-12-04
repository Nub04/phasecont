function inst = moveClaim(inst, label)
% MOVECLAIM Shift one claim's expected value so that a passing claim fails.
%   INST = figproof.internal.moveClaim(INST, LABEL) replaces the expected
%   value e of claim LABEL by e' = e + 10 (a + r |e|), entry by entry, where
%   a is the claim's AbsTol and r its RelTol (NaN taken as 0). Only a check
%   with finite a > 0 and r < 0.8 can be moved.
%
%   Why the moved claim fails: a passing entry x has |x - e| <= a + r |e|,
%   so |x - e'| >= 9 (a + r |e|). That exceeds a. It also exceeds r |e'|,
%   since |e'| <= (1 + 10 r) |e| + 10 a gives
%   9 (a + r |e|) - r |e'| >= a (9 - 10 r) + r |e| (8 - 10 r) > 0
%   when a > 0 and r < 0.8. So no entry is within either tolerance.
arguments
    inst (1,1) struct
    label (1,1) string
end
k = find([inst.claims.Label] == label);
if numel(k) ~= 1
    error("figproof:badInstance", "Figure %s: no single claim %s to move.", ...
        inst.figure, label);
end
c = inst.claims(k);
a = c.AbsTol;
r = c.RelTol;
if isnan(a)
    a = 0;
end
if isnan(r)
    r = 0;
end
if c.Kind ~= "check" || ~isfinite(a) || a <= 0 || r >= 0.8
    error("figproof:badInstance", "Figure %s: claim %s cannot be moved.", ...
        inst.figure, label);
end
e = c.Expected;
if isa(e, "function_handle")
    inst.claims(k).Expected = @(o) shifted(e(o), a, r);
else
    inst.claims(k).Expected = shifted(e, a, r);
end
end

function v = shifted(v, a, r)
if ~isfloat(v)
    error("figproof:badInstance", "Only a floating-point expected value can be moved.");
end
v = v + 10*(a + r*abs(v));
end
