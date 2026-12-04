function bound(tc, value, limit, options)
% BOUND Pass when every entry of VALUE is less than LIMIT and print the maximum.
%   figproof.internal.bound(TC, VALUE, LIMIT, Label = s) fails on an empty,
%   complex, non-numeric or NaN VALUE (verifyLessThan lets an empty array
%   pass). The bound is strict: a value equal to LIMIT fails. It prints one
%   figproof-bound line and reports through TC.verifyTrue.
arguments
    tc
    value
    limit (1,1) double
    options.Label (1,1) string = ""
end
import matlab.unittest.constraints.IsLessThan
ok = isnumeric(value) && isreal(value) && ~isempty(value) && ...
    ~any(isnan(value), "all") && IsLessThan(limit).satisfiedBy(value);
m = NaN;
if isnumeric(value) && ~isempty(value)
    m = max(double(value), [], "all");
end
word = "FAIL";
if ok
    word = "pass";
end
fprintf("figproof-bound %s %s max %.3g limit %.3g\n", options.Label, word, m, limit);
tc.verifyTrue(ok, options.Label + sprintf(": max %.3g, limit %.3g", m, limit));
end
