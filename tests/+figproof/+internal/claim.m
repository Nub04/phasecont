function c = claim(label, group, actual, expected, options)
% CLAIM One checkable statement about a figure's output.
%   C = figproof.internal.claim(LABEL, GROUP, ACTUAL, EXPECTED) builds a
%   claim that ACTUAL(obj) equals EXPECTED, where EXPECTED is a value or a
%   handle of the same object. GROUP names the object the claim runs on.
%   AbsTol and RelTol set the tolerance; NaN leaves it out. Kind "bound"
%   means every entry of ACTUAL(obj) is less than EXPECTED.
arguments
    label (1,1) string
    group (1,1) string
    actual
    expected
    options.AbsTol (1,1) double = NaN
    options.RelTol (1,1) double = NaN
    options.Kind (1,1) string = "check"
end
groups = ["Point" "Points" "Trajectory" "Trajectories" "App" "Branch" ...
    "Branches" "Curve" "Curves" "Cycles" "Homoclinic" "Transcritical" ...
    "Doubling" "Result"];
if label == ""
    error("figproof:badInstance", "A claim needs a label.");
end
if ~ismember(group, groups)
    error("figproof:badInstance", "Claim %s: unknown group %s.", label, group);
end
if ~ismember(options.Kind, ["check" "bound"])
    error("figproof:badInstance", "Claim %s: unknown kind %s.", label, options.Kind);
end
if ~isa(actual, "function_handle")
    error("figproof:badInstance", "Claim %s: actual must be a function handle.", label);
end
if options.AbsTol < 0 || options.RelTol < 0
    error("figproof:badInstance", "Claim %s: a tolerance is negative.", label);
end
c = struct("Label", label, "Group", group, "Actual", {actual}, ...
    "Expected", {expected}, "AbsTol", options.AbsTol, "RelTol", options.RelTol, ...
    "Kind", options.Kind);
end
