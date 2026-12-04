function validateInstance(inst)
% VALIDATEINSTANCE Raise figproof:badInstance unless INST has the instance shape.
%   An instance is a scalar struct with exactly these 11 fields:
%     figure    string scalar such as "2.2.6"
%     theorems  non-empty string row with entries "T1" to "T7"
%     f, J      function handles @(x, p): the vector field (or map) and its Jacobian
%     pbase     finite real np-by-1 double, the book parameter values
%     pnames    1-by-np string of unique names, in the model's parameter order
%     box       finite real n-by-2 double with lower < upper, the state box
%     pbox      finite real np-by-2 double with lower < upper, the parameter box
%     isMap     logical scalar
%     claims    non-empty struct row of claims built by figproof.internal.claim
%     move      label of the one claim the moved-claim test shifts; it must
%               be a check with finite AbsTol > 0 and RelTol < 0.8
%   A bad instance is a bug in the test, not a finding about the engine.
wanted = ["figure" "theorems" "f" "J" "pbase" "pnames" "box" "pbox" "isMap" ...
    "claims" "move"];
if ~(isstruct(inst) && isscalar(inst))
    error("figproof:badInstance", "An instance must be a scalar struct.");
end
name = figureName(inst);
odd = setxor(string(fieldnames(inst))', wanted);
if ~isempty(odd)
    fail(name, "fields " + join(odd, ", ") + " are missing or extra");
end
fig = inst.figure;
if ~(isstring(fig) && isscalar(fig) && matches(fig, regexpPattern("\d+\.\d+\.\d+")))
    fail(name, "figure must be a string such as ""2.2.6""");
end
th = inst.theorems;
if ~(isstring(th) && isrow(th) && ~isempty(th) && all(matches(th, regexpPattern("T[1-7]"))))
    fail(name, "theorems must be a non-empty string row of T1 to T7");
end
if ~(isa(inst.f, "function_handle") && isa(inst.J, "function_handle"))
    fail(name, "f and J must be function handles");
end
pn = inst.pnames;
np = numel(pn);
if ~(isstring(pn) && isequal(size(pn), [1 np]) && numel(unique(pn)) == np)
    fail(name, "pnames must be a string row of unique names");
end
pb = inst.pbase;
if ~(isa(pb, "double") && isreal(pb) && isequal(size(pb), [np 1]) && all(isfinite(pb)))
    fail(name, sprintf("pbase must be a finite real %d-by-1 double", np));
end
if ~(isBox(inst.box) && size(inst.box, 1) >= 1)
    fail(name, "box must be a finite real n-by-2 double with lower < upper");
end
if ~(isBox(inst.pbox) && size(inst.pbox, 1) == np)
    fail(name, sprintf("pbox must be a finite real %d-by-2 double with lower < upper", np));
end
if ~(islogical(inst.isMap) && isscalar(inst.isMap))
    fail(name, "isMap must be a logical scalar");
end
cs = inst.claims;
fields = ["Label" "Group" "Actual" "Expected" "AbsTol" "RelTol" "Kind"];
if ~(isstruct(cs) && isrow(cs) && isequal(string(fieldnames(cs))', fields))
    fail(name, "claims must be a non-empty struct row built by figproof.internal.claim");
end
for k = 1:numel(cs)
    c = cs(k);
    try
        figproof.internal.claim(c.Label, c.Group, c.Actual, c.Expected, ...
            AbsTol = c.AbsTol, RelTol = c.RelTol, Kind = c.Kind);
    catch err
        fail(name, sprintf("claim %d: %s", k, err.message));
    end
end
labels = string({cs.Label});
if numel(unique(labels)) ~= numel(labels)
    fail(name, "claim labels must be unique");
end
mv = inst.move;
if ~(isstring(mv) && isscalar(mv) && sum(labels == mv) == 1)
    fail(name, "move must name exactly one claim");
end
c = cs(labels == mv);
r = c.RelTol;
if isnan(r)
    r = 0;
end
if ~(c.Kind == "check" && isfinite(c.AbsTol) && c.AbsTol > 0 && r < 0.8)
    fail(name, "the move claim " + mv + " must be a check with AbsTol > 0 and RelTol < 0.8");
end
end

function ok = isBox(b)
ok = isa(b, "double") && isreal(b) && ismatrix(b) && size(b, 2) == 2 && ...
    all(isfinite(b), "all") && all(b(:, 1) < b(:, 2));
end

function s = figureName(inst)
s = "?";
if isfield(inst, "figure") && isstring(inst.figure) && isscalar(inst.figure)
    s = inst.figure;
end
end

function fail(name, msg)
error("figproof:badInstance", "Instance %s: %s.", name, msg);
end
