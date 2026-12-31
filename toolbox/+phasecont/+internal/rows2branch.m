function br = rows2branch(m, free, p, n, points, specials, branchStatus, kind, grid)
%ROWS2BRANCH Build a phasecont.Branch from engine rows. Internal.
%   BR = rows2branch(M, FREE, P, N, POINTS, SPECIALS, ST)
%   BR = rows2branch(M, FREE, P, N, POINTS, SPECIALS, ST, KIND)
%   BR = rows2branch(M, FREE, P, N, POINTS, SPECIALS, ST, "LC", [NTST NCOL])
%   BR = rows2branch(..., "LPC" | "PD" | "NS" | "HOM", [NTST NCOL])
%
%   M         the phasecont.Model (empty is allowed in tests)
%   FREE      name of the free parameter, or its 1-based index; a curve
%             takes two, [a1 a2]
%   P         parameter vector the run started from
%   N         number of states
%   POINTS    stride-by-N matrix from run_copy, one column per point
%   SPECIALS  stride-by-K matrix of the special points
%   ST        the status struct of this branch (stop, warnings, specials)
%   KIND      "EP" (default), "LP", "H", "LC", "LPC", "PD", "NS", "HOM",
%             "DDE" (a delay equilibrium; "EP" with a delay model does the
%             same), "DDEH" (the Hopf curve of a delay equilibrium; "H"
%             with a delay model does the same) or "DDELC" (periodic orbits
%             of a delay model; "LC" with a delay model does the same)
%   GRID      [NTST NCOL] of a run of cycles or a HOM curve: mesh
%             intervals and collocation points
%
% An equilibrium column has the layout [alpha, u(1..n), eig_re(1..n),
% eig_im(1..n), psi_LP, psi_BP, psi_H, h, newton_iters].
% A curve column is [a2, x(1..n), a1, (kappa for H,) eig_re(1..n),
% eig_im(1..n), codim2(1..k), h, newton_iters], where k is the number of
% codim-2 labels of the kind.
% A cycle column is [alpha, orbit(1..n(NTST*NCOL+1)), T, mesh(1..NTST+1),
% mult_re(1..n), mult_im(1..n), psi_LPC, psi_PD, psi_NS, h, newton_iters],
% with the orbit at the base points, point-major.
% A column of a curve of cycles is [a2, orbit, T, a1, (kappa for NS,)
% mesh(1..NTST+1), mult_re(1..n), mult_im(1..n), codim2(1..k), h,
% newton_iters]. A HOM column is [a2, orbit, T, x0(1..n), a1,
% mesh(1..NTST+1), eig_re(1..n), eig_im(1..n), codim2(1..12), h,
% newton_iters], with the eigenvalues of the Jacobian at the saddle x0.
% An equilibrium column of a map (kind "EP" with M.IsMap) is [alpha,
% u(1..n), mu_re(1..n), mu_im(1..n), psi_LP, psi_BP, psi_PD, psi_NS, h,
% newton_iters], with the multipliers of the fixed point in place of the
% eigenvalues. The Branch has the four tests and Stable where every
% multiplier has modulus below 1.
% A delay equilibrium column (a delay model, kind "EP" with M.IsDelay, or
% the explicit kind "DDE") is [alpha, u(1..n), count] with the number of
% characteristic roots in the right half plane stored as a double. It has no
% eigenvalues, tests, step sizes or Newton counts, and the Branch gets a
% RootCount instead. A Type "EP" Branch comes back for both.
% A column of the Hopf curve of a delay equilibrium (kind "DDEH", or "H"
% with M.IsDelay) is [alpha2, x(1..n), alpha1, kappa, l1, hh]. The Branch is
% Type "H" with N-by-0 Eigenvalues and Tests, the two codim-2 values in
% Codim2 (labels "GH" and "HH", NaN where the run did not compute them) and
% Kappa.
% A column of a branch of periodic orbits of a delay model (kind "DDELC", or
% "LC" with M.IsDelay) is [alpha, profile(1..n(NTST*NCOL+1)), T, h, iters,
% mu_re(1..c), mu_im(1..c), trivial_error], where c is the number of Floquet
% multipliers the run computed (0 without Floquet). The width is
% n(NTST*NCOL+1) + 5 + 2c. GRID is [NTST NCOL c] for these branches, so the
% width is checked against it and a row of any other width is refused. The
% mesh is uniform and not in the row; the Branch is Type "LC" with Mesh
% rebuilt from NTST, Stable false, Tests and Codim2 with 0 columns and an
% empty RootCount. A run with mesh adaptation has GRID = [NTST NCOL c 1] and
% N+1 mesh values after trivial_error, which become Mesh and the mesh of each
% special point; any other fourth entry than 0 or 1 is refused.
% The engine counts the points of a branch from 0, and the rows of BR.U and
% BR.Specials(k).Index count from 1: the point numbers in the warnings are
% raised by one here, the only place. ST keeps the engine's text, which a
% session file stores.
%
% All have NaN for missing values. The function makes no
% engine calls.
%
% A column of an LP or PD curve of fixed points of a map (kind "LP" or
% "PD" with M.IsMap and an empty GRID) is [a2, x(1..n), a1, mu_re(1..n),
% mu_im(1..n), codim2(1..4), h, newton_iters], and a column of an NS curve
% of a map is [a2, x(1..n), a1, kappa, mu_re(1..n), mu_im(1..n),
% codim2(1..8), h, newton_iters]. The codim-2 labels are LPPD, LPNS, CP and
% R1 on the LP curve, LPPD, PDNS, GPD and R2 on the PD curve, and R1, R2,
% R3, R4, LPNS, PDNS, NSNS and CH on the NS curve. The Branch has the
% multipliers as Eigenvalues, N-by-0 Tests, the tests in Codim2, Stable
% false and, on the NS curve, Kappa. A map LP curve
% that v1.0.0-preview stored ran as an ODE LP curve of F and has the width 3n + 7
% of that layout, and a map PD or NS curve that v1.0.0-preview stored is a curve of
% cycles with a GRID. Both load in the layout they were stored in.
%
% Rows of an LPC, PD or NS curve that a v1.0.0-preview session stored are narrower:
% they lack the codim-2 tests added later (CPC and R1, GPD and R2, CH). The
% function pads them with NaN after the old tests and builds the branch as
% usual, so the new tests read NaN there.
%
% Rows of an EP branch of a map that a v1.0.0-preview session stored have width
% 3n + 6: that engine treated the map as an ODE, so the eigenvalues belong to
% the wrong system and the third test is an H test where the PD test goes.
% The function loads them as stored: the third test becomes NaN and a column
% of NaN is added as the fourth test. Nothing is recomputed. No other width
% is accepted.
% M may also be the facts continuation keeps of its model, since a
% phasecont.Run can end after the model was deleted.
if isstruct(m)
    facts = m;
    m = facts.Model;
else
    facts = struct("Model", m, "IsDelay", false, "IsMap", false, ...
        "Parameters", strings(1, 0));
    if ~isempty(m)
        facts.IsDelay = m.IsDelay;
        facts.IsMap = m.IsMap;
        facts.Parameters = m.Parameters;
        if isvalid(m)
            facts.Variables = m.Variables;
        end
    end
end
if nargin < 8
    kind = "EP";
end
if nargin < 9
    grid = [];
end
kind = string(kind);
if kind == "DDE" || (kind == "EP" && facts.IsDelay)
    br = delayBranch(facts, free, p, n, points, specials, branchStatus);
    return
end
if kind == "DDEH" || (kind == "H" && facts.IsDelay)
    br = delayHopfBranch(facts, free, p, n, points, specials, branchStatus);
    return
end
if kind == "DDELC" || (kind == "LC" && facts.IsDelay)
    br = delayCycleBranch(facts, free, p, n, points, specials, branchStatus, grid);
    return
end
isMap = kind == "EP" && facts.IsMap;
% An LP, PD or NS curve of fixed points of a map (SPEC 8w) has no mesh. A map
% PD or NS curve that v1.0.0-preview stored is a curve of cycles with a GRID, and a
% v1.0.0-preview map LP curve has the width 3n + 7 of an ODE LP curve, so both load
% in the layouts they were stored in.
mapCurve = any(kind == ["LP" "PD" "NS"]) && facts.IsMap && isempty(grid);
if mapCurve && kind == "LP" && size(points, 1) == 3*n + 7 ...
        && size(specials, 1) == 3*n + 7
    mapCurve = false;
end
layout = kind;
if mapCurve
    layout = "MAP";
end
nmesh = 0;
switch layout
    case "MAP"
        block = n + 1 + (kind == "NS");
        switch kind
            case "LP"
                labels = ["LPPD" "LPNS" "CP" "R1"];
            case "PD"
                labels = ["LPPD" "PDNS" "GPD" "R2"];
            otherwise
                labels = ["R1" "R2" "R3" "R4" "LPNS" "PDNS" "NSNS" "CH"];
        end
        extra = numel(labels);
    case "EP"
        block = n;
        labels = strings(1, 0);
        extra = 3 + isMap;
    case "LP"
        block = n + 1;
        labels = ["CP" "BT" "ZH"];
        extra = numel(labels);
    case "H"
        block = n + 2;
        labels = ["GH" "BT" "ZH" "HH"];
        extra = numel(labels);
    case "LC"
        [ntst, ncol] = cycleGrid(kind, grid);
        block = n*(ntst*ncol + 1) + 1;
        nmesh = ntst + 1;
        labels = strings(1, 0);
        extra = 3;
    case {"LPC" "PD" "NS"}
        [ntst, ncol] = cycleGrid(kind, grid);
        block = n*(ntst*ncol + 1) + 2 + (kind == "NS");
        nmesh = ntst + 1;
        if kind == "LPC"
            labels = ["LPPD" "LPNS" "CPC" "R1"];
        elseif kind == "PD"
            labels = ["LPPD" "PDNS" "GPD" "R2"];
        else
            labels = ["R1" "R2" "R3" "R4" "LPNS" "PDNS" "CH"];
        end
        extra = numel(labels);
    case "HOM"
        [ntst, ncol] = cycleGrid(kind, grid);
        block = n*(ntst*ncol + 1) + n + 2;
        nmesh = ntst + 1;
        labels = ["NSA" "BLS" "BLU" "NSF" "NDS" "NDU" "TLS" "TLU" ...
            "ZES" "ZEU" "OFS" "OFU" "IFS" "IFU"];
        extra = numel(labels);
    otherwise
        error("phasecont:model:badOption", ...
            "The kind must be ""EP"", ""LP"", ""H"", ""LC"", ""LPC"", ""PD"", ""NS"" or ""HOM"".");
end
% A HOM orbit is not periodic, but its row shares the orbit, T and mesh
% layout of a cycle row.
isCycle = ~mapCurve && any(kind == ["LC" "LPC" "PD" "NS" "HOM"]);
isCurve = ~(kind == "EP" || kind == "LC");
% Length of the orbit in a cycle row.
np = 0;
if isCycle
    np = n*(ntst*ncol + 1);
end

[name, idx] = freeParameters(facts, free, 1 + isCurve);
p = double(p(:));
stride = 1 + block + nmesh + 2*n + extra + 2;
oldTests = v1Codim2Count(kind);
if ~isnan(oldTests) && oldTests < extra ...
        && size(points, 1) == stride - (extra - oldTests) ...
        && size(specials, 1) == stride - (extra - oldTests)
    at = 1 + block + nmesh + 2*n + oldTests;
    points = padRows(points, at, extra - oldTests);
    specials = padRows(specials, at, extra - oldTests);
end
if isMap && size(points, 1) == stride - 1 && size(specials, 1) == stride - 1
    % A map EP branch saved by v1.0.0-preview, with the H test where PD goes.
    at = 1 + block + 2*n + 3;
    points(at, :) = NaN;
    specials(at, :) = NaN;
    points = padRows(points, at, 1);
    specials = padRows(specials, at, 1);
end
if size(points, 1) ~= stride || size(specials, 1) ~= stride
    error("phasecont:model:badRows", ...
        "Expected rows of %d values, got %d and %d.", stride, ...
        size(points, 1), size(specials, 1));
end

[alpha, s, mesh, ev, tail, h, iters] = unpack(points, n, block, nmesh, extra);
npts = size(alpha, 1);
tests = tail;
codim2 = zeros(npts, 0);
switch layout
    case "MAP"
        u = s(:, 1:n);
        alpha = [s(:, n+1) alpha];
        if kind == "NS"
            kappa = s(:, n+2);
        end
        tests = zeros(npts, 0);
        codim2 = tail;
        stable = false(npts, 1);
    case "EP"
        u = s;
        if isMap
            stable = all(abs(ev) < 1, 2);
        else
            stable = all(real(ev) < 0, 2);
        end
    case "LC"
        u = s(:, 1:np);
        period = s(:, np+1);
        stable = cycleStable(ev);
    case {"LPC" "PD" "NS"}
        u = s(:, 1:np);
        period = s(:, np+1);
        alpha = [s(:, np+2) alpha];
        if kind == "NS"
            kappa = s(:, np+3);
        end
        tests = zeros(npts, 0);
        codim2 = tail;
        stable = false(npts, 1);
    case "HOM"
        u = s(:, 1:np);
        period = s(:, np+1);
        x0 = s(:, np+2:np+1+n);
        alpha = [s(:, np+n+2) alpha];
        tests = zeros(npts, 0);
        codim2 = tail;
        stable = false(npts, 1);
    otherwise
        u = s(:, 1:n);
        alpha = [s(:, n+1) alpha];
        tests = zeros(npts, 0);
        codim2 = tail;
        stable = false(npts, 1);
end
stop = "";
if isfield(branchStatus, "stop") && ~isempty(branchStatus.stop)
    stop = string(branchStatus.stop);
end
warn = strings(0, 1);
if isfield(branchStatus, "warnings") && ~isempty(branchStatus.warnings)
    warn = string(branchStatus.warnings);
    warn = matlabNames(fromOne(warn(:)));
    if ~isCurve
        warn = plainWarnings(warn, name);
    end
end

% The iterate k of a map branch (SPEC 8y); a status without the key, as
% v1.0.0-preview and every ODE or delay run give, means 1.
iterate = 1;
if isMap || mapCurve
    iterate = numberField(branchStatus, "iterate");
    if isnan(iterate)
        iterate = 1;
    end
end
info = specialList(branchStatus);
pts = phasecont.Point.empty(0, 1);
if numel(info) ~= size(specials, 2)
    error("phasecont:model:badRows", ...
        "The status lists %d special points but %d rows were copied.", ...
        numel(info), size(specials, 2));
end
for k = 1:numel(info)
    [a2, sk, mk, ek] = unpack(specials(:, k), n, block, nmesh, extra);
    pk = p;
    if kind == "HOM"
        pk(idx) = [sk(np+n+2), a2];
    elseif isCycle && isCurve
        pk(idx) = [sk(np+2), a2];
    elseif isCurve
        pk(idx) = [sk(n+1), a2];
    else
        pk(idx) = a2;
    end
    if isCycle
        uk = sk(1:np);
    else
        uk = sk(1:n);
    end
    data = struct( ...
        "coefficient", numberField(info{k}, "coefficient"), ...
        "coefficient2", numberField(info{k}, "coefficient2"), ...
        "omega", numberField(info{k}, "omega"), ...
        "normalization", textField(info{k}, "normalization"), ...
        "refined", flagField(info{k}, "refined"), ...
        "values", structField(info{k}, "coefficients"));
    if isCycle
        data.period = sk(np+1);
        data.mesh = mk;
        data.ntst = ntst;
        data.ncol = ncol;
    end
    if kind == "NS" && mapCurve
        data.kappa = sk(n+2);
    elseif kind == "NS"
        data.kappa = sk(np+3);
    end
    if kind == "HOM"
        data.x0 = reshape(sk(np+2:np+1+n), [], 1);
    end
    pts(end+1, 1) = phasecont.Point(U = uk(:), P = pk, ...
        Eigenvalues = ek(:), Label = string(info{k}.label), ...
        Index = double(info{k}.index) + 1, Data = data, Model = m, ...
        Iterate = iterate); %#ok<AGROW>
end

values = struct( ...
    "Type", kind, "Free", name, "FreeIndex", idx, "P", p, "Alpha", alpha, ...
    "U", u, "Eigenvalues", ev, "Stable", stable, "Tests", tests, ...
    "Codim2", codim2, "Codim2Labels", labels, ...
    "StepSize", h, "NewtonIters", iters, "Specials", pts, ...
    "Stop", stop, "Warnings", warn, "Model", m, "Iterate", iterate, ...
    "VariableNames", namesOf(facts));
if isCycle
    values.Period = period;
    values.Mesh = mesh;
    values.NTST = ntst;
    values.NCOL = ncol;
end
if kind == "NS"
    values.Kappa = kappa;
end
if kind == "HOM"
    values.X0 = x0;
end
br = phasecont.Branch(values);
end

function br = delayBranch(facts, free, p, n, points, specials, branchStatus)
% A branch of equilibria of a delay model. A row is [alpha, u(1..n), count].
m = facts.Model;
[name, idx] = freeParameters(facts, free, 1);
p = double(p(:));
stride = n + 2;
checkDelayRows(stride, points, specials);
alpha = points(1, :).';
u = points(2:1+n, :).';
count = points(2+n, :).';
npts = size(alpha, 1);
if npts == 0
    u = zeros(0, n);
end
[stop, warn] = stopAndWarnings(branchStatus);
pts = delaySpecials(m, branchStatus, specials, n, p, @(col) col(1), idx);

br = phasecont.Branch(struct( ...
    "Type", "EP", "Free", name, "FreeIndex", idx, "P", p, "Alpha", alpha, ...
    "U", u, "Eigenvalues", complex(zeros(npts, 0)), "Stable", count == 0, ...
    "Tests", zeros(npts, 0), "Codim2", zeros(npts, 0), ...
    "Codim2Labels", strings(1, 0), "RootCount", count, ...
    "StepSize", NaN(npts, 1), "NewtonIters", NaN(npts, 1), ...
    "Specials", pts, "Stop", stop, "Warnings", warn, "Model", m, ...
    "VariableNames", namesOf(facts)));
end

function br = delayHopfBranch(facts, free, p, n, points, specials, branchStatus)
% The Hopf curve of a delay equilibrium. A row is [alpha2, x(1..n), alpha1,
% kappa, l1, hh]. The two codim-2 values go in Codim2, as for every curve.
m = facts.Model;
[name, idx] = freeParameters(facts, free, 2);
p = double(p(:));
stride = n + 5;
checkDelayRows(stride, points, specials);
alpha = [points(n+2, :).' points(1, :).'];
u = points(2:1+n, :).';
kappa = points(n+3, :).';
codim2 = points(n+4:n+5, :).';
npts = size(alpha, 1);
if npts == 0
    u = zeros(0, n);
    alpha = zeros(0, 2);
    codim2 = zeros(0, 2);
end
[stop, warn] = stopAndWarnings(branchStatus);
pts = delaySpecials(m, branchStatus, specials, n, p, ...
    @(col) [col(n+2), col(1)], idx);

br = phasecont.Branch(struct( ...
    "Type", "H", "Free", name, "FreeIndex", idx, "P", p, "Alpha", alpha, ...
    "U", u, "Eigenvalues", complex(zeros(npts, 0)), ...
    "Stable", false(npts, 1), "Tests", zeros(npts, 0), "Codim2", codim2, ...
    "Codim2Labels", ["GH" "HH"], "Kappa", kappa, ...
    "StepSize", NaN(npts, 1), "NewtonIters", NaN(npts, 1), ...
    "Specials", pts, "Stop", stop, "Warnings", warn, "Model", m, ...
    "VariableNames", namesOf(facts)));
end

function br = delayCycleBranch(facts, free, p, n, points, specials, branchStatus, grid)
% A branch of periodic orbits of a delay model. A row is [alpha, profile
% (n(NTST*NCOL+1)), T, h, iters, mu_re (c), mu_im (c), trivial_error], where
% c is the number of Floquet multipliers the run computed (0 without
% Floquet) and is the third value of GRID. Without adaptation the mesh is
% uniform and not stored in the row; with it (a fourth GRID value of 1) the
% N + 1 mesh values follow trivial_error.
m = facts.Model;
[name, idx] = freeParameters(facts, free, 1);
[ntst, ncol, c, adapt] = delayCycleGrid(grid);
p = double(p(:));
np = n*(ntst*ncol + 1);
width = np + 5 + 2*c + adapt*(ntst + 1);
if size(points, 1) ~= width || size(specials, 1) ~= width
    error("phasecont:model:badRows", ...
        "Expected rows of %d values, got %d and %d.", width, ...
        size(points, 1), size(specials, 1));
end
[alpha, prof, per, h, iters, ev] = unpackCycleRows(points, np, c);
npts = size(alpha, 1);
if adapt
    mesh = points(end-ntst:end, :).';
else
    mesh = repmat(linspace(0, 1, ntst + 1), npts, 1);
end
[stop, warn] = stopAndWarnings(branchStatus);

info = specialList(branchStatus);
if numel(info) ~= size(specials, 2)
    error("phasecont:model:badRows", ...
        "The status lists %d special points but %d rows were copied.", ...
        numel(info), size(specials, 2));
end
pts = phasecont.Point.empty(0, 1);
uniform = linspace(0, 1, ntst + 1);
for k = 1:numel(info)
    [ak, sk, tk, ~, ~, ek] = unpackCycleRows(specials(:, k), np, c);
    pk = p;
    pk(idx) = ak;
    data = specialData(info{k});
    data.period = tk;
    if adapt
        data.mesh = specials(end-ntst:end, k).';
    else
        data.mesh = uniform;
    end
    data.ntst = ntst;
    data.ncol = ncol;
    pts(end+1, 1) = phasecont.Point(U = sk(:), P = pk, ...
        Eigenvalues = ek(:), Label = string(info{k}.label), ...
        Index = double(info{k}.index) + 1, Data = data, Model = m); %#ok<AGROW>
end

br = phasecont.Branch(struct( ...
    "Type", "LC", "Free", name, "FreeIndex", idx, "P", p, "Alpha", alpha, ...
    "U", prof, "Eigenvalues", ev, "Stable", false(npts, 1), ...
    "Tests", zeros(npts, 0), "Codim2", zeros(npts, 0), ...
    "Codim2Labels", strings(1, 0), "RootCount", zeros(0, 1), ...
    "Period", per, "Mesh", mesh, "NTST", ntst, "NCOL", ncol, ...
    "StepSize", h, "NewtonIters", iters, ...
    "Specials", pts, "Stop", stop, "Warnings", warn, "Model", m, ...
    "VariableNames", namesOf(facts)));
end

function [alpha, prof, per, h, iters, ev] = unpackCycleRows(rows, np, c)
% Split delay cycle rows: alpha, the profile, the period, h, the Newton
% iterations and the c leading multipliers. The trailing trivial-multiplier
% error stays in the row and is not read.
alpha = rows(1, :).';
prof = rows(2:1+np, :).';
per = rows(2+np, :).';
h = rows(3+np, :).';
iters = rows(4+np, :).';
ev = complex(rows(5+np:4+np+c, :).', rows(5+np+c:4+np+2*c, :).');
if isempty(alpha)
    prof = zeros(0, np);
    ev = complex(zeros(0, c));
end
end

function data = specialData(info)
% The fields of Point.Data that every special point of a run carries.
data = struct( ...
    "coefficient", numberField(info, "coefficient"), ...
    "coefficient2", numberField(info, "coefficient2"), ...
    "omega", numberField(info, "omega"), ...
    "normalization", textField(info, "normalization"), ...
    "refined", flagField(info, "refined"), ...
    "values", structField(info, "coefficients"));
end

function checkDelayRows(stride, points, specials)
if size(points, 1) ~= stride || size(specials, 1) ~= stride
    error("phasecont:model:badRows", ...
        "Expected rows of %d values, got %d and %d.", stride, ...
        size(points, 1), size(specials, 1));
end
end

function warn = fromOne(warn)
% WARN with every point number raised by one: the number after "point " and
% both numbers of "points A and B". Counts ("3 of 40 points") and the
% number of a special point stay.
for k = 1:numel(warn)
    [at, numbers] = regexp(warn(k), "(?<!special point )(?<=\<point )\d+" ...
        + "|(?<!special points )(?<=\<points )\d+ and \d+", ...
        "start", "match");
    text = char(warn(k));
    for j = numel(at):-1:1
        parts = string(double(split(numbers(j), " and ")) + 1);
        text = [text(1:at(j)-1) char(join(parts, " and ")) text(at(j)+strlength(numbers(j)):end)];
    end
    warn(k) = string(text);
end
end

function [stop, warn] = stopAndWarnings(branchStatus)
stop = "";
if isfield(branchStatus, "stop") && ~isempty(branchStatus.stop)
    stop = string(branchStatus.stop);
end
warn = strings(0, 1);
if isfield(branchStatus, "warnings") && ~isempty(branchStatus.warnings)
    warn = string(branchStatus.warnings);
    warn = matlabNames(fromOne(warn(:)));
end
end

function warn = matlabNames(warn)
% The engine names its options in its own words.
warn = replace(warn, ["tol_f" "tol_x" "max_steps"], ["TolF" "TolX" "MaxSteps"]);
end

function pts = delaySpecials(m, branchStatus, specials, n, p, freeValues, idx)
% The special points of a delay run. FREEVALUES maps a special's column to
% the values of the free parameters, in the order of IDX.
info = specialList(branchStatus);
if numel(info) ~= size(specials, 2)
    error("phasecont:model:badRows", ...
        "The status lists %d special points but %d rows were copied.", ...
        numel(info), size(specials, 2));
end
pts = phasecont.Point.empty(0, 1);
for k = 1:numel(info)
    pk = p;
    pk(idx) = freeValues(specials(:, k));
    data = specialData(info{k});
    pts(end+1, 1) = phasecont.Point(U = specials(2:1+n, k), P = pk, ...
        Eigenvalues = complex(zeros(0, 1)), Label = string(info{k}.label), ...
        Index = double(info{k}.index) + 1, Data = data, Model = m); %#ok<AGROW>
end
end

function k = v1Codim2Count(kind)
% The number of codim-2 tests a v1.0.0-preview session stored for a curve of cycles,
% or NaN for a kind whose rows never changed width.
switch kind
    case "LPC"
        k = 2;      % LPPD LPNS
    case "PD"
        k = 2;      % LPPD PDNS
    case "NS"
        k = 6;      % R1 R2 R3 R4 LPNS PDNS
    otherwise
        k = NaN;
end
end

function rows = padRows(rows, at, count)
% ROWS with COUNT rows of NaN inserted after row AT.
rows = [rows(1:at, :); NaN(count, size(rows, 2)); rows(at+1:end, :)];
end

function [ntst, ncol] = cycleGrid(kind, grid)
% NTST and NCOL from GRID, which must hold two positive integers.
if ~isnumeric(grid) || numel(grid) ~= 2 ...
        || any(grid < 1 | grid ~= round(grid))
    error("phasecont:model:badOption", ...
        "An %s branch needs [NTST NCOL], two positive integers.", kind);
end
ntst = double(grid(1));
ncol = double(grid(2));
end

function [ntst, ncol, c, adapt] = delayCycleGrid(grid)
% NTST, NCOL, the Floquet count c and the adaptation flag from GRID = [NTST
% NCOL c] or [NTST NCOL c adapt]. NTST and NCOL are positive integers, c is a
% non-negative integer and adapt is 0 or 1 (0 when GRID has 3 entries).
if ~isnumeric(grid) || ~(numel(grid) == 3 || numel(grid) == 4) ...
        || any(~isfinite(grid)) || any(grid(1:2) < 1) ...
        || any(grid ~= round(grid)) || grid(3) < 0 ...
        || (numel(grid) == 4 && ~(grid(4) == 0 || grid(4) == 1))
    error("phasecont:model:badOption", ...
        "A delay cycle branch needs [NTST NCOL c] or [NTST NCOL c adapt]: NTST and NCOL positive, c at least 0, adapt 0 or 1, all integers.");
end
ntst = double(grid(1));
ncol = double(grid(2));
c = double(grid(3));
adapt = numel(grid) == 4 && grid(4) == 1;
end

function [name, idx] = freeParameters(facts, free, count)
% Names and 1-based indices of the free parameters, in the order given. The
% rows of a session file may name anything: only rows without a model keep a
% name that is no parameter.
params = facts.Parameters;
noModel = isempty(facts.Model);
if numel(free) ~= count
    error("phasecont:model:badOption", ...
        "Expected %d free parameter(s), got %d.", count, numel(free));
end
if isnumeric(free)
    idx = double(free(:)).';
    if noModel
        name = "p" + idx;
    elseif all(ismember(idx, 1:numel(params)))
        name = reshape(params(idx), 1, []);
    else
        error("phasecont:model:unknownParameter", ...
            "The model has %d parameter(s), so a free parameter has no such index.", ...
            numel(params));
    end
else
    name = reshape(string(free), 1, []);
    idx = zeros(1, count);
    for i = 1:count
        k = find(params == name(i), 1);
        if isempty(k)
            if noModel
                continue
            end
            phasecont.internal.displayError("phasecont:model:unknownParameter", ...
                "The model has no parameter named ""%s"".", name(i));
        end
        idx(i) = k;
    end
end
end

function [alpha, s, mesh, ev, tail, h, iters] = unpack(rows, n, block, nmesh, extra)
% Split stride-by-N rows into N-by-... arrays: the parameter in row 1, the
% state block S (u; x and a1 on a curve; the orbit and T of a cycle), the
% mesh of a cycle, the eigenvalues or multipliers, the test values, h and
% the Newton iterations.
alpha = rows(1, :).';
s = rows(2:1+block, :).';
mesh = rows(2+block:1+block+nmesh, :).';
e = 1 + block + nmesh;
ev = complex(rows(e+1:e+n, :).', rows(e+n+1:e+2*n, :).');
t = e + 2*n;
tail = rows(t+1:t+extra, :).';
h = rows(t+extra+1, :).';
iters = rows(t+extra+2, :).';
if isempty(alpha)
    s = zeros(0, block);
    mesh = zeros(0, nmesh);
    ev = complex(zeros(0, n));
    tail = zeros(0, extra);
end
end

function stable = cycleStable(mu)
% A cycle is stable when every multiplier except the one closest to 1 lies
% inside the unit circle. A row with a NaN multiplier is not stable.
stable = false(size(mu, 1), 1);
for i = 1:size(mu, 1)
    [~, k] = min(abs(mu(i, :) - 1));
    rest = mu(i, [1:k-1, k+1:end]);
    stable(i) = all(isfinite(mu(i, :))) && all(abs(rest) < 1);
end
end

function list = specialList(st)
% The specials of a status struct as a cell row of scalar structs.
list = {};
if ~isfield(st, "specials") || isempty(st.specials)
    return
end
s = st.specials;
if iscell(s)
    list = reshape(s, 1, []);
else
    list = num2cell(reshape(s, 1, []));
end
end

function warn = plainWarnings(warn, name)
% The warnings about a special point call the free parameter "alpha" and
% print it with every digit, and the one of a normal form coefficient gives
% a failed solve under two internal names. Say it in the words of the user.
none = "no normal form coefficient: ";
for k = 1:numel(warn)
    tok = regexp(warn(k), "^(.*) point at alpha = ([^:]+): (.*)$", "tokens", "once");
    if isempty(tok)
        % A branch of cycles whose parameter does not change.
        tok = regexp(warn(k), "^(the parameter does not change .* within \S+ of )([^)]+)(\).*)$", ...
            "tokens", "once");
        if ~isempty(tok)
            warn(k) = tok(1) + name + " = " + compose("%.6g", str2double(tok(2))) + tok(3);
        end
        continue
    end
    why = tok(3);
    if startsWith(why, none + "singular matrix")
        why = none + "a linear system it needs is singular";
    end
    warn(k) = sprintf("%s point at %s = %.6g: %s", tok(1), name, str2double(tok(2)), why);
end
end

function v = numberField(s, name)
v = NaN;
if isfield(s, name) && ~isempty(s.(name))
    v = double(s.(name));
end
end

function v = textField(s, name)
v = "";
if isfield(s, name) && ~isempty(s.(name))
    v = string(s.(name));
end
end

function v = flagField(s, name)
v = false;
if isfield(s, name) && ~isempty(s.(name))
    v = logical(s.(name));
end
end

function v = structField(s, name)
v = struct();
if isfield(s, name) && isstruct(s.(name)) && isscalar(s.(name))
    v = s.(name);
end
end

function names = namesOf(facts)
% The names of the variables, which the Branch keeps for after delete(model).
names = strings(1, 0);
if isfield(facts, "Variables")
    names = reshape(facts.Variables, 1, []);
end
end
