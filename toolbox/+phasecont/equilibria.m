function [pts, raw] = equilibria(m, X0, options)
%EQUILIBRIA Find the equilibria of a model from many starting points.
%   PTS = phasecont.equilibria(M, X0) runs the Newton solve of
%   phasecont.equilibrium from every column of X0, an n-by-K matrix of
%   starts, in the engine, which spreads the starts over the CPU threads. On a
%   map with Iterate above 1 the starts go in blocks, so that Ctrl+C acts
%   between two of them; the results do not depend on the blocks.
%   The converged starts are merged into groups, and PTS is a 1-by-G array
%   of phasecont.Point, one per group, in the order the groups were made.
%   Each point is the one phasecont.equilibrium returns from the first
%   start of its group. When no start converges, PTS is empty and no error
%   is raised.
%   Newton's method does not converge from every start, so the search, here
%   and with Window, can miss equilibria or find none where there is one. A
%   smaller box or more starts (a finer Grid) helps.
%
%   PTS = phasecont.equilibria(M, Window = W) makes the starts itself, on a
%   grid over a box of the free variables, and keeps the points inside the
%   box. W is
%     [xlo xhi ylo yhi]   a 1-by-4 row, the first two variables of the
%                         model (or the two in Variables);
%     [lo hi]             a 1-by-2 row, one free variable;
%     K-by-2 matrix       one [lo hi] row per free variable;
%     struct              one field per free variable, named like the
%                         variable, each holding [lo hi].
%   The free variables are the first K variables of the model, or the
%   ones named in Variables (a string array in the order of the rows of W,
%   which need not be the order of the model). Every other variable is
%   fixed at its entry of At, an n-by-1 vector (the entries of the free
%   variables are not used); the default is the initial state of the model,
%   or zeros when the model has none. A model from the model editor may
%   hold NaN for a state with no initial value: without At, such a state
%   must be free, or the call raises phasecont:model:missingInit.
%
%   The grid has G(i) points on free variable i, at linspace(lo, hi, G(i)),
%   and the starts are all combinations in ndgrid order: the first free
%   variable changes fastest. Grid is a scalar (the same G for every free
%   variable) or a vector with one entry per free variable; each entry is
%   an integer of at least 2, and the product may not exceed 2^20. The
%   default G depends on the number K of free variables: 25 for K = 1 or 2,
%   9 for K = 3, 5 for K = 4, 4 for K = 5 or 6, 3 for K = 7 and 2 for K =
%   8 to 12, which is 25, 625, 729, 625, 1024, 4096, 2187 and at most 4096
%   starts. More than 12 free variables need an explicit Grid. A point
%   belongs to the box when each free coordinate lies within 1e-9 of the
%   side of the box outside [lo, hi], relative to that side; a point on the
%   edge counts, and a point that Newton's method reaches outside the
%   box is dropped. The merge, MergeTol and the other options are those of
%   the X0 form, and the merge sees the points outside the box too.
%
%   Merging takes the converged starts in start order. Start j joins the
%   first group whose point v has abs(u(i) - v(i)) <= MergeTol*max(1,
%   abs(v(i))) for every state i, where u is the point start j reached;
%   otherwise it makes a new group. So each state is compared in its own
%   size, and a large state does not merge points that differ in a small
%   one.
%
%   [PTS, RAW] = phasecont.equilibria(...) also returns a struct with one
%   column or entry per start:
%     U            n-by-K points (NaN for a start that failed)
%     Eigenvalues  n-by-K eigenvalues, or multipliers on a map
%     Residual     1-by-K max(abs(G(u))), where G is the function Newton
%                  solved; for a failed start the last Newton residual
%                  when Newton ran out of iterations, else NaN
%     Converged    1-by-K logical
%     Group        1-by-K index into PTS, 0 for a start that failed (and,
%                  with Window, for a start that reached a point outside
%                  the box; the groups inside are numbered from 1)
%
%   Name-value options
%     Window, Variables, At, Grid  the box form, as above
%     MergeTol  relative distance under which two points are the same
%               equilibrium, a positive finite number (default 1e-6).
%               The distance in each state is compared with MergeTol*max(1,
%               |state|), so below 1 it is absolute, as Tol is. Roots whose
%               states are all far below 1 keep their digits. Two roots
%               nearer than MergeTol count as one; give MergeTol = 1e-12
%               for states near 1e-9.
%     Params, MaxIter, Tol, Iterate  as in phasecont.equilibrium
%
%   equilibria is for ODE models and maps: a delay model raises
%   phasecont:engine:badArg.
%
%   See also phasecont.equilibrium.
arguments
    m (1,1) phasecont.Model
    X0 (:,:) {mustBeNumeric, mustBeReal} = []
    options.Window = []
    options.Variables = []
    options.At = []
    options.Grid = []
    options.MergeTol = 1e-6
    options.Params = []
    options.MaxIter (1,1) {mustBeNumeric, mustBeInteger, mustBePositive} = 50
    options.Tol (1,1) {mustBeNumeric, mustBeReal} = 1e-10
    options.Iterate = []
end
% Iterate on a delay model keeps its own refusal below.
if m.IsDelay && isempty(options.Iterate)
    error("phasecont:engine:badArg", "The model has delay terms, and equilibria is for " ...
        + "ODE models and maps. For a delay model use phasecont.continuation " ...
        + "with Roots = struct(N = ..., ReMin = ...).");
end
n = numel(m.Variables);
useWindow = ~isempty(options.Window) || isstruct(options.Window);
if useWindow
    if ~isequal(size(X0), [0 0])
        error("phasecont:model:badOption", "Give either X0 or Window, not both.");
    end
    [X0, free, box] = windowStarts(m, n, options);
elseif ~isempty(options.Variables) || ~isempty(options.At) || ~isempty(options.Grid)
    error("phasecont:model:badOption", "Variables, At and Grid need Window.");
end
if ~useWindow && isequal(size(X0), [0 0])
    error("phasecont:model:badOption", "Give start points X0, one row per " + ...
        "variable (%d), or a box to take them from, such as " + ...
        "Window = [xlo xhi ylo yhi].", n);
end
mt = options.MergeTol;
if ~(isnumeric(mt) && isreal(mt) && isscalar(mt) && isfinite(mt) && mt > 0)
    error("phasecont:model:badOption", "MergeTol must be a positive finite number.");
end
mt = double(mt);
if ~(isfinite(options.Tol) && options.Tol > 0)
    error("phasecont:model:badOption", "Tol must be a positive finite number.");
end
n = numel(m.Variables);
if size(X0, 1) ~= n
    error("phasecont:model:badOption", ...
        "X0 must have %d rows, one per variable, but it has %d.", n, size(X0, 1));
end
if isempty(options.Params) && ~isstruct(options.Params)
    p = m.ParameterValues;
else
    p = m.paramVector(options.Params);
end
k = phasecont.internal.iterateOption(m, options.Iterate);
opts = "{""max_newton"":" + phasecont.internal.num2json(options.MaxIter) + ...
    ",""tol_x"":" + phasecont.internal.num2json(options.Tol) + ...
    ",""tol_f"":" + phasecont.internal.num2json(options.Tol);
if isempty(k)
    k = 1;
else
    opts = opts + ",""iterate"":" + phasecont.internal.num2json(k);
end
opts = opts + "}";
X0 = double(X0);
[U, E, res, status] = solveStarts(m.Id, X0, p, char(opts), k);
K = size(X0, 2);
conv = status == 0;
group = zeros(1, K);
reps = zeros(1, 0);
% R holds the point of each group and lim its merge distance in each state, so
% one start is compared with every group in one operation. The first group within
% lim in every state wins, as in a loop over the groups in order.
R = zeros(n, 0);
lim = zeros(n, 0);
for j = find(conv)
    u = U(:, j);
    g = find(all(abs(R - u) <= lim, 1), 1);
    if isempty(g)
        reps(end + 1) = j; %#ok<AGROW>
        R(:, end + 1) = u; %#ok<AGROW>
        lim(:, end + 1) = mt * max(1, abs(u)); %#ok<AGROW>
        group(j) = numel(reps);
    else
        group(j) = g;
    end
end
if useWindow && ~isempty(reps)
    % Keep the groups whose free coordinates lie in the box, with a
    % 1e-9 slack relative to each side: Newton lands on the origin as 1e-16,
    % which an exact comparison with 0 drops.
    x = U(free, reps);
    e = 1e-9 * (box(:, 2) - box(:, 1));
    keep = all(x >= box(:, 1) - e & x <= box(:, 2) + e, 1);
    renumber = zeros(1, numel(reps));
    renumber(keep) = 1:nnz(keep);
    hit = group > 0;
    group(hit) = renumber(group(hit));
    reps = reps(keep);
end
if isempty(reps)
    pts = phasecont.Point.empty;
else
    c = cell(1, numel(reps));
    for g = 1:numel(reps)
        j = reps(g);
        u = U(:, j);
        ev = E(:, j);
        record = phasecont.internal.RunRecord(struct( ...
            "Kind", "equilibrium", "Problem", opts, "U0", X0(:, j), "P", p(:), ...
            "ModelSha", m.SourceSha256, "N", n, ...
            "Result", struct("U", u, "Eigenvalues", ev)));
        c{g} = phasecont.Point(U = u, P = p, Eigenvalues = ev, Label = "EP", ...
            Model = m, Record = record, Iterate = k);
    end
    pts = [c{:}];
end
if nargout > 1
    raw = struct("U", U, "Eigenvalues", E, "Residual", res, ...
        "Converged", conv, "Group", group);
end
end

function [U, E, res, status] = solveStarts(id, X0, p, opts, iterate)
% The engine call of all starts. A call cannot be interrupted, and on a map a
% start costs about ITERATE evaluations per Newton step, so with ITERATE above
% 1 the starts go in blocks: Ctrl+C acts between two of them. A start has the
% same bytes in any block. A block has at least 32 starts, so that the worker
% threads of the engine stay busy.
K = size(X0, 2);
block = K;
if iterate > 1
    block = max(32, floor(1e7 / iterate));
end
if K <= block
    [U, E, res, status] = phasecont.internal.gateway( ...
        "model_equilibrium_many", id, X0, p, opts);
    return
end
parts = cell(4, ceil(K / block));
for b = 1:size(parts, 2)
    [parts{:, b}] = phasecont.internal.gateway("model_equilibrium_many", ...
        id, X0(:, (b - 1) * block + 1:min(b * block, K)), p, opts);
end
U = [parts{1, :}];
E = [parts{2, :}];
res = [parts{3, :}];
status = [parts{4, :}];
end

function [X0, free, box] = windowStarts(m, n, options)
% The starts of the Window form: the ndgrid of linspace(lo, hi, G) over the
% free variables, the other variables at At.
bad = "phasecont:model:badOption";
W = options.Window;
vars = string(m.Variables(:));
if isstruct(W)
    if ~isscalar(W)
        error(bad, "Window must be a numeric box or a scalar struct.");
    end
    names = string(fieldnames(W)).';
    if ~isempty(options.Variables)
        error(bad, "A struct Window names its variables; do not give Variables as well.");
    end
    box = zeros(numel(names), 2);
    for i = 1:numel(names)
        v = W.(names(i));
        if ~(isnumeric(v) && numel(v) == 2)
            error(bad, "Window field %s must be [lo hi].", names(i));
        end
        box(i, :) = double(v(:)).';
    end
    vnames = names;
else
    if ~(isnumeric(W) && isreal(W) && ismatrix(W))
        error(bad, "Window must be a numeric box or a struct.");
    end
    if isequal(size(W), [1 4])
        box = [W(1:2); W(3:4)];
    elseif size(W, 2) == 2
        box = double(W);
    else
        error(bad, "Window must be [xlo xhi ylo yhi], a K-by-2 matrix or a struct.");
    end
    box = double(box);
    vnames = options.Variables;
    if isempty(vnames)
        k = size(box, 1);
        if k > n
            error(bad, "Window has %d rows but the model has %s.", k, ...
                counted(n, "variable", "variables"));
        end
        vnames = vars(1:k).';
    else
        vnames = string(vnames);
        vnames = vnames(:).';
    end
end
k = numel(vnames);
if k < 1 || size(box, 1) ~= k
    verb = " are named.";
    if k == 1
        verb = " is named.";
    end
    error(bad, "Window has %s but %s", counted(size(box, 1), "row", "rows"), ...
        counted(k, "variable", "variables") + verb);
end
[tf, free] = ismember(vnames, vars);
if ~all(tf)
    error(bad, "Unknown variable %s in Window or Variables.", vnames(find(~tf, 1)));
end
if numel(unique(free)) ~= k
    error(bad, "Variables names a variable twice.");
end
if ~all(isfinite(box), "all") || any(box(:, 1) >= box(:, 2))
    error(bad, "Each row of Window must be finite with lo < hi.");
end
free = free(:).';
% The values of the other variables.
at = options.At;
if isempty(at)
    at = m.Init;
    if numel(at) ~= n
        at = zeros(n, 1);
    end
    % NaN is a value that was not given. The entries of the free variables
    % are replaced by the grid; any other one is asked for by name.
    lack = isnan(at);
    fixed = true(n, 1);
    fixed(free) = false;
    if any(lack & fixed)
        error("phasecont:model:missingInit", ...
            "No initial value for %s. Give its value in At.", ...
            join(vars(lack & fixed), ", "));
    end
    at(lack) = 0;
else
    if ~(isnumeric(at) && isreal(at) && numel(at) == n && all(isfinite(at)))
        error(bad, "At must be a finite real vector with %s, one per variable.", ...
            counted(n, "entry", "entries"));
    end
end
at = double(at(:));
% The grid.
g = options.Grid;
if isempty(g)
    g = defaultGrid(k);
else
    if ~(isnumeric(g) && isreal(g) && all(isfinite(g), "all") && all(g >= 2) ...
            && all(g == fix(g)) && (isscalar(g) || (isvector(g) && numel(g) == k)))
        error(bad, "Grid must be an integer of at least 2, or %d of them, one per free variable.", k);
    end
    g = double(g(:)).';
    if isscalar(g)
        g = repmat(g, 1, k);
    end
    if prod(g) > 2^20
        error(bad, "Grid asks for %g starts; the most is %d.", prod(g), 2^20);
    end
end
axesPts = cell(1, k);
for i = 1:k
    axesPts{i} = linspace(box(i, 1), box(i, 2), g(i));
end
grids = cell(1, k);
[grids{:}] = ndgrid(axesPts{:});
K = prod(g);
X0 = repmat(at, 1, K);
for i = 1:k
    X0(free(i), :) = grids{i}(:).';
end
end

function g = defaultGrid(k)
% G per free variable: 25 for K = 1, 2; 9, 5, 4, 4, 3 for K = 3 to 7 and 2 above,
% so that the number of starts stays within 4096.
if k > 12
    error("phasecont:model:badOption", ...
        "More than 12 free variables need an explicit Grid.");
end
if k <= 2
    g = 25;
elseif k == 3
    g = 9;
elseif k == 4
    g = 5;
elseif k <= 6
    g = 4;
elseif k == 7
    g = 3;
else
    g = 2;
end
g = repmat(g, 1, k);
end

function text = counted(n, one, many)
% N with its noun, as "1 variable" or "2 variables".
if n == 1
    text = "1 " + one;
else
    text = n + " " + many;
end
end
