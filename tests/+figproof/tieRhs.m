function tieRhs(tc, inst, model)
% TIERHS Check that an instance's f and J match the engine model.
%   figproof.tieRhs(TC, INST, MODEL) draws 50 points (x, p) uniformly from
%   INST.box and INST.pbox with RandStream("twister", Seed = 0) and
%   computes two relative gaps at each:
%     f gap  max |f(x, p) - rhs| ./ (1 + |rhs|), where rhs = MODEL.rhs(x, p)
%     J gap  max |J(x, p) - Jcd| ./ (1 + |J|), where Jcd is the central
%            difference Jacobian of MODEL.rhs (figproof.internal.cdJacobian)
%   A wrong size, or a NaN in any entry of f, J or the model, counts as the
%   worst gap. The worst f gap must be below tol().tieF and the worst J gap
%   below tol().tieJ. For a map, MODEL.rhs returns the image F(x), so the
%   same check ties the map.
%   INST.pnames must equal MODEL.Parameters, in order.
arguments
    tc
    inst (1,1) struct
    model
end
figproof.internal.validateInstance(inst);
names = reshape(string(model.Parameters), 1, []);
if ~isequal(inst.pnames, names)
    error("figproof:badInstance", ...
        "Figure %s: pnames %s do not match the model parameters %s.", ...
        inst.figure, list(inst.pnames), list(names));
end
t = figproof.internal.tol();
rs = RandStream("twister", Seed = 0);
n = size(inst.box, 1);
np = numel(inst.pbase);
draws = 50;
gF = zeros(1, draws);
gJ = zeros(1, draws);
pts = cell(1, draws);
for k = 1:draws
    x = inst.box(:, 1) + (inst.box(:, 2) - inst.box(:, 1)).*rand(rs, n, 1);
    p = inst.pbox(:, 1) + (inst.pbox(:, 2) - inst.pbox(:, 1)).*rand(rs, np, 1);
    if np == 0
        args = {};
    else
        args = {p};
    end
    rhs = model.rhs(x, args{:});
    fx = inst.f(x, p);
    if isequal(size(fx), size(rhs))
        gF(k) = max(abs(fx - rhs)./(1 + abs(rhs)), [], "all", "includenan");
    else
        gF(k) = NaN;
    end
    Ji = inst.J(x, p);
    if isequal(size(Ji), [n n])
        Jcd = figproof.internal.cdJacobian(model, x, args{:});
        gJ(k) = max(abs(Ji - Jcd)./(1 + abs(Ji)), [], "all", "includenan");
    else
        gJ(k) = NaN;
    end
    pts{k} = [x; p];
end
[worstF, iF] = worst(gF);
[worstJ, iJ] = worst(gJ);
fprintf("figproof-tie %s f %.3g at %s J %.3g at %s\n", inst.figure, ...
    worstF, mat2str(pts{iF}', 17), worstJ, mat2str(pts{iJ}', 17));
figproof.internal.bound(tc, worstF, t.tieF, Label = inst.figure + " tie f [tol tieF]");
figproof.internal.bound(tc, worstJ, t.tieJ, Label = inst.figure + " tie J [tol tieJ]");
end

function [w, i] = worst(g)
i = find(isnan(g), 1);
if isempty(i)
    [w, i] = max(g);
else
    w = NaN;
end
end

function s = list(names)
if isempty(names)
    s = "(none)";
else
    s = join(names, ", ");
end
end
