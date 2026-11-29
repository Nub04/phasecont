function check(tc, actual, expected, options)
% CHECK Compare ACTUAL with EXPECTED the way verifyEqual does and print the residual.
%   figproof.internal.check(TC, ACTUAL, EXPECTED, AbsTol = a, RelTol = r,
%   Label = s) passes when IsEqualTo(EXPECTED) is satisfied by ACTUAL within
%   the tolerance (abs, rel, or either one when both are given; none when
%   both are NaN or a value is not floating point). It prints one
%   figproof-check line and reports through TC.verifyTrue.
arguments
    tc
    actual
    expected
    options.AbsTol (1,1) double = NaN
    options.RelTol (1,1) double = NaN
    options.Label (1,1) string = ""
end
import matlab.unittest.constraints.IsEqualTo
import matlab.unittest.constraints.AbsoluteTolerance
import matlab.unittest.constraints.RelativeTolerance
a = options.AbsTol;
r = options.RelTol;
tol = [];
if isfloat(actual) && isfloat(expected)
    if ~isnan(a) && ~isnan(r)
        tol = AbsoluteTolerance(a) | RelativeTolerance(r);
    elseif ~isnan(a)
        tol = AbsoluteTolerance(a);
    elseif ~isnan(r)
        tol = RelativeTolerance(r);
    end
end
if isempty(tol)
    ok = IsEqualTo(expected).satisfiedBy(actual);
else
    ok = IsEqualTo(expected, Within = tol).satisfiedBy(actual);
end
res = NaN;
at = NaN;
numericPair = (isnumeric(actual) || islogical(actual)) && ...
    (isnumeric(expected) || islogical(expected));
if numericPair && isequal(size(actual), size(expected)) && ~isempty(actual)
    [res, at] = max(abs(double(actual(:)) - double(expected(:))));
end
word = "FAIL";
if ok
    word = "pass";
end
fprintf("figproof-check %s %s residual %.3g at %d tol abs %.3g rel %.3g\n", ...
    options.Label, word, res, at, a, r);
tc.verifyTrue(ok, options.Label + ": actual " + show(actual) + ", expected " + ...
    show(expected) + sprintf(", residual %.3g at %d", res, at));
end

function s = show(v)
if islogical(v) && ismatrix(v) && numel(v) <= 6
    s = string(mat2str(v));
elseif isnumeric(v) && ismatrix(v) && numel(v) <= 6
    s = string(mat2str(v, 17));
elseif isstring(v) && ~isempty(v) && numel(v) <= 6
    s = """" + join(v(:)', """ """) + """";
else
    s = "[" + join(string(size(v)), "x") + " " + class(v) + "]";
end
end
