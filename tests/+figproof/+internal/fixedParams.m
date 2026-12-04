function fixedParams(tc, inst, obj, options)
% FIXEDPARAMS Check that the parameters OBJ ran at equal pbase off the free indices.
%   figproof.internal.fixedParams(TC, INST, OBJ, Label = L) compares OBJ.P
%   with INST.pbase by isequal. For an object with FreeIndex (a branch) it
%   compares the entries off FreeIndex, on OBJ.P and on the P of each of
%   its Specials; otherwise it compares every entry. A P of the wrong
%   length fails. tieRhs has already forced INST.pnames to equal the model's
%   parameter names in order, so the comparison is by position (ruling 27).
arguments
    tc
    inst (1,1) struct
    obj
    options.Label (1,1) string = ""
end
np = numel(inst.pbase);
pb = inst.pbase(:);
if isprop(obj, "FreeIndex") || (isstruct(obj) && isfield(obj, "FreeIndex"))
    other = setdiff(1:np, obj.FreeIndex);
    ps = [{obj.P}, arrayfun(@(s) s.P, reshape(obj.Specials, 1, []), UniformOutput = false)];
else
    other = 1:np;
    ps = {obj.P};
end
ok = true;
for k = 1:numel(ps)
    p = ps{k}(:);
    ok = ok && numel(p) == np && isequal(p(other), pb(other));
end
word = "FAIL"; if ok, word = "pass"; end
fprintf("figproof-params %s %s\n", options.Label, word);
tc.verifyTrue(ok, options.Label + ": the fixed parameters differ from pbase");
end
