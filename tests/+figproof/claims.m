function claims(tc, inst, obj, group, options)
% CLAIMS Run the claims of one group of an instance on an output object.
%   figproof.claims(TC, INST, OBJ, GROUP) runs every claim of INST whose
%   Group is GROUP on OBJ and reports through TC.verifyTrue. Only = labels
%   restricts the run to those labels. A pick that finds no claim, or names
%   a label the instance does not have, is an error in the test. A claim
%   whose actual throws, or is empty or NaN, fails once and the other
%   claims still run.
arguments
    tc
    inst (1,1) struct
    obj
    group (1,1) string
    options.Only (1,:) string = strings(1, 0)
end
figproof.internal.validateInstance(inst);
cs = inst.claims;
pick = [cs.Group] == group;
if ~isempty(options.Only)
    missing = setdiff(options.Only, [cs(pick).Label]);
    if ~isempty(missing)
        error("figproof:badInstance", "Figure %s has no %s claim %s.", ...
            inst.figure, group, join(missing, ", "));
    end
    pick = pick & ismember([cs.Label], options.Only);
end
if ~any(pick)
    error("figproof:badInstance", "Figure %s has no %s claim.", inst.figure, group);
end
for c = cs(pick)
    label = inst.figure + " " + c.Label;
    try
        a = c.Actual(obj);
        e = c.Expected;
        if isa(e, "function_handle")
            e = e(obj);
        end
        if isempty(a) || (isnumeric(a) && any(isnan(a), "all"))
            tc.verifyTrue(false, label + ": actual is empty or NaN");
            continue
        end
        if c.Kind == "bound"
            figproof.internal.bound(tc, a, e, Label = label);
        else
            figproof.internal.check(tc, a, e, AbsTol = c.AbsTol, RelTol = c.RelTol, ...
                Label = label);
        end
    catch err
        tc.verifyTrue(false, label + " threw " + err.identifier + ": " + err.message);
    end
end
end
