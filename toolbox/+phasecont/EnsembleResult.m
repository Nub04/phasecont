classdef EnsembleResult < handle
    % The result of an ensemble run: many trajectories of one model.
    %
    %   r = phasecont.ensemble(m, X0, P, [0 50], Precision = "single", ...
    %       Rtol = 1e-4, Atol = 1e-6)
    %   r.Final           % n-by-M states at t1
    %   r.Label           % which backend, device and precision made them
    %   f64 = r.refine(3) % member 3 again, in double precision on the CPU
    %
    % An EnsembleResult holds copied data and no engine handle. It is not
    % saved in a session; the model source is.
    %
    % A result computed in single precision has Label.SinglePrecision =
    % true. It is for screening: look at it, pick members, and call refine
    % before the states feed continuation, a normal form or Floquet
    % multipliers. Those need double precision.
    %
    % A FastMath run (Label.Math = "fma") is for screening too, in the same
    % way: its states are not bit-reproducible. refine runs without FastMath.
    %
    % Properties
    %   Model       the phasecont.Model the run used
    %   X0          start states, n-by-M
    %   P           parameters: np-by-1 when every member has the same set
    %               (given as np-by-1, a struct, [] or for one member), np-by-M
    %               when each member has its own
    %   Times       output times, S-by-1 (just t1 when no sample times were given)
    %   States      n-by-S-by-M; States(:, s, k) is member k at Times(s)
    %   Status      M-by-1 string: "ok", "bounds", "stepTooSmall",
    %               "maxSteps", "notFinite" or "recursionDepth" (a
    %               recursive call needed more than 1,000,000 active
    %               frames on the CPU or 4,096 on a GPU). For a member
    %               that did not end
    %               "ok", TReached is the time it got to and States is NaN at
    %               the output times after TReached
    %   StatusCode  the same as numbers 0 to 4, and 6 for "recursionDepth"
    %   TReached    time each member reached, M-by-1
    %   Accepted    accepted steps of each member (fixed steps for RK4,
    %               iterates for a map)
    %   Rejected    rejected steps of each member (0 for RK4 and for a map)
    %   Label       struct with Backend, Device, Driver, Precision,
    %               SinglePrecision, Math ("exact", or "fma" for a
    %               FastMath run), Stack (the StackLayout asked for) and
    %               StackRan ("member", "warp" or "mixed": the layout that
    %               ran)
    %   Job         struct with the settings of the run: TSpan, Method,
    %               Dt, Rtol, Atol, Hmax, MaxSteps, Bounds, FastMath,
    %               StackLayout
    %   Final       n-by-M states at the last output time
    %   Members     number of trajectories
    %
    % Methods
    %   plot      one line per member, or the end states as points (help
    %             phasecont.EnsembleResult.plot)
    %   refine    run members again in double precision

    properties (SetAccess = private)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        X0 (:,:) double = zeros(0,0)
        P (:,:) double = zeros(0,0)
        Times (:,1) double = zeros(0,1)
        States (:,:,:) double = zeros(0,0,0)
        Status (:,1) string = strings(0,1)
        StatusCode (:,1) uint8 = zeros(0,1,"uint8")
        TReached (:,1) double = zeros(0,1)
        Accepted (:,1) double = zeros(0,1)
        Rejected (:,1) double = zeros(0,1)
        Label (1,1) struct = struct()
        Job (1,1) struct = struct()
    end

    properties (SetAccess = private, Hidden)
        % The names of the variables, so that plot has them when the model
        % was deleted.
        VariableNames (1,:) string = strings(1,0)
    end

    properties (Dependent)
        Final
        Members
    end

    methods
        function obj = EnsembleResult(values)
            % Internal use: values is a struct with the property names as fields.
            arguments
                values (1,1) struct = struct()
            end
            for name = string(fieldnames(values))'
                obj.(name) = values.(name);
            end
            if isscalar(obj.Model) && isvalid(obj.Model)
                obj.VariableNames = obj.Model.Variables;
            end
        end

        function f = get.Final(obj)
            f = reshape(obj.States(:, end, :), size(obj.States, 1), []);
        end

        function k = get.Members(obj)
            k = size(obj.States, 3);
        end

        function r = refine(obj, idx)
            %REFINE Run members again in double precision on the CPU.
            %   R = REFINE(OBJ, IDX) integrates the members listed in IDX
            %   from their original start states and parameters with the
            %   same method, tolerances, limits and output times, in double
            %   precision on the CPU. A map is iterated again over the same
            %   TSPAN with the same Bounds. It returns a phasecont.EnsembleResult
            %   whose Label says "cpu" and "double". Use R.Final(:, k) as a
            %   start point for continuation. IDX holds member numbers: for a
            %   logical mask, pass find(MASK).
            arguments
                obj (1,1) phasecont.EnsembleResult
                idx (1,:)
            end
            % A mask would turn into ones and zeros and repeat member 1.
            if islogical(idx)
                error("phasecont:ensemble:badIndex", ...
                    "IDX must hold member numbers, not a logical mask: use refine(find(MASK)).");
            end
            if ~isnumeric(idx) || isempty(idx) || ~all(isfinite(idx)) || any(idx ~= fix(idx)) ...
                    || any(idx < 1) || any(idx > obj.Members)
                error("phasecont:ensemble:badIndex", ...
                    "IDX must list members from 1 to %d.", obj.Members);
            end
            idx = double(idx);
            j = obj.Job;
            args = {"Backend", "cpu", "Precision", "double", "Bounds", j.Bounds};
            if j.Method == "rk4"
                args = [args, {"MaxSteps", j.MaxSteps, "Dt", j.Dt}];
            elseif j.Method == "dp5"
                args = [args, {"MaxSteps", j.MaxSteps, "Rtol", j.Rtol, ...
                    "Atol", j.Atol, "Hmax", j.Hmax}];
            end
            % A map (Method "iter") takes no method option and no MaxSteps.
            p = obj.P;
            if size(p, 2) > 1
                p = p(:, idx);
            end
            r = phasecont.ensemble(obj.Model, obj.X0(:, idx), ...
                p, j.TSpan, args{:});
        end

        function h = plot(obj, extra, options)
            % H = PLOT(R) draws one line per member for the first variable
            % against the output times. PLOT(R, Var = "y") or PLOT(R, "y")
            % picks the variable by name or index, and Var = ["x" "y"] draws
            % the paths of y against x. Each line starts at the start state.
            % With one output time (TSPAN = [t0 t1]) there are no paths: the
            % end states are drawn as points in the first two variables, or
            % Var = ["x" "y"] picks them, and with one variable (or one
            % name in Var) each value is drawn against its member number.
            %
            % PLOT(R, Members = K) draws the members K, all of them; an empty K,
            % as find gives when nothing matches, draws none. Without
            % Members a large ensemble is thinned: at most 200 lines, or
            % 10000 points, of the members that ended ok, and as many of the
            % stopped ones, evenly spaced. The title says how many are drawn.
            % A member that stopped early is drawn in orange with an x at its
            % last output time. A stopped member with no end state is marked
            % at its start. The title says when a result is in single
            % precision or from FastMath. A map is drawn as dots against n.
            %
            % PLOT(R, Parent = AX) draws into AX without resetting it.
            % Without Parent the plot uses newplot, so hold on is respected.
            % H holds the lines and points as a column vector. The tags are
            % "pc-member", "pc-member-stopped", "pc-member-stopped-end" and
            % "pc-member-end".
            %
            % Example:
            %   m = phasecont.Model.fromEquations(["x' = y" "y' = -x - 0.2*y"], ...
            %       Init = struct(x = 1, y = 0));
            %   x0 = [linspace(-2, 2, 9); zeros(1, 9)];
            %   r = phasecont.ensemble(m, x0, [], linspace(0, 20, 401), ...
            %       Precision = "double", Rtol = 1e-8, Atol = 1e-10);
            %   plot(r)                      % x against t
            %   plot(r, Var = ["x" "y"])     % the paths in the plane
            arguments
                obj phasecont.EnsembleResult
            end
            arguments (Repeating)
                extra
            end
            arguments
                options.Var = []
                options.Members   % no default: an empty list is not "all"
                options.Parent = []
            end
            if ~isscalar(obj)
                error("phasecont:model:badOption", ...
                    "plot draws one EnsembleResult at a time: plot(r(1)), then hold on and plot(r(2)).");
            end
            var = phasecont.internal.varByPlace(extra, options.Var, "r", true);
            h = gobjects(0, 1);
            members = obj.Members;
            n = size(obj.States, 1);
            if members == 0 || n == 0
                if nargout == 0
                    clear h
                end
                return
            end
            names = stateNames(obj);
            % Every argument is checked before newplot clears the axes.
            vars = zeros(1, 0);
            if ~isempty(var)
                if ischar(var) || iscellstr(var)
                    var = string(var);
                end
                if numel(var) > 2
                    error("phasecont:model:badOption", ...
                        "Var takes one variable, or two for a plane: Var = [""x"" ""y""].");
                end
                for k = 1:numel(var)
                    vars(k) = phasecont.internal.variableIndex(var(k), n, names);
                end
            end
            all_ = ~isfield(options, "Members");
            if all_
                listed = 1:members;
            else
                listed = options.Members;
            end
            if islogical(listed)
                error("phasecont:ensemble:badIndex", ...
                    "Members takes member numbers, not a logical mask: use Members = find(MASK).");
            elseif ~isnumeric(listed) || ~isreal(listed) || any(listed(:) ~= fix(listed(:))) ...
                    || ~all(listed(:) >= 1 & listed(:) <= members)
                error("phasecont:ensemble:badIndex", ...
                    "Members must list members from 1 to %d.", members);
            end
            listed = reshape(double(listed), 1, []);
            stopped = reshape(obj.Status(listed) ~= "ok", 1, []);
            good = listed(~stopped);
            bad = listed(stopped);
            S = numel(obj.Times);
            paths = S > 1;
            if all_
                most = 200;
                if ~paths
                    most = 10000;
                end
                good = picked(good, most);
                bad = picked(bad, most);
            end

            if isempty(options.Parent)
                ax = newplot;
            else
                ax = options.Parent;
            end
            isMap = isfield(obj.Job, "Method") && obj.Job.Method == "iter";
            time = "t";
            if isMap
                time = "n";
            end
            orange = [0.85 0.33 0.10];
            color = phasecont.internal.nextColor(ax);
            fade = 1;
            if numel(good) + numel(bad) > 20
                fade = 0.35;
            end
            count = numel(listed);
            drawn = numel(good) + numel(bad);
            if drawn < members
                parts = sprintf("%d of %d members drawn", drawn, members);
            elseif count == 1
                parts = "1 member";
            else
                parts = sprintf("%d members", members);
            end
            if any(stopped)
                parts(end+1) = sprintf("%d stopped early (x)", nnz(stopped));
            end
            % What was drawn stands on the first line of the title, how to
            % read it on a second one, so that a narrow axes holds both.
            notes = strings(1, 0);

            if paths
                t = [obj.Job.TSpan(1); obj.Times];
                if numel(vars) == 2
                    xAt = @(K) rows(obj, vars(1), K);
                    yAt = @(K) rows(obj, vars(2), K);
                    xName = names(vars(1));
                    yName = names(vars(2));
                else
                    i = 1;
                    if ~isempty(vars)
                        i = vars;
                    end
                    xAt = @(K) repmat(t, 1, numel(K));
                    yAt = @(K) rows(obj, i, K);
                    xName = time;
                    yName = names(i);
                end
                look = {"LineStyle", "-", "Marker", "none"};
                if isMap
                    look = {"LineStyle", "none", "Marker", "."};
                end
                if ~isempty(good)
                    h(end+1, 1) = joined(ax, xAt(good), yAt(good), "pc-member", ...
                        [color fade], look);
                end
                if ~isempty(bad)
                    X = xAt(bad);
                    Y = yAt(bad);
                    h(end+1, 1) = joined(ax, X, Y, "pc-member-stopped", [orange fade], look);
                    % The last output time at which each still has a state.
                    there = isfinite(X) & isfinite(Y);
                    [~, back] = max(flipud(there), [], 1);
                    at = sub2ind(size(X), size(X, 1) + 1 - back, 1:numel(bad));
                    h(end+1, 1) = dots(ax, X(at), Y(at), "pc-member-stopped-end", "x", orange);
                end
            else
                F = obj.Final;
                if numel(vars) == 2 || (isempty(vars) && n >= 2)
                    if isempty(vars)
                        vars = [1 2];
                    end
                    xAt = @(Z, K) Z(vars(1), K);
                    yAt = @(Z, K) Z(vars(2), K);
                    xName = names(vars(1));
                    yName = names(vars(2));
                else
                    if isempty(vars)
                        vars = 1;
                    end
                    xAt = @(~, K) K;
                    yAt = @(Z, K) Z(vars, K);
                    xName = "member";
                    yName = names(vars);
                end
                notes(end+1) = sprintf("end states at %s = %g", time, obj.Times(end));
                if ~isempty(good)
                    h(end+1, 1) = dots(ax, xAt(F, good), yAt(F, good), "pc-member-end", ...
                        "o", color);
                end
                if ~isempty(bad)
                    none = ~all(isfinite(F(:, bad)), 1);
                    F(:, bad(none)) = obj.X0(:, bad(none));
                    h(end+1, 1) = dots(ax, xAt(F, bad), yAt(F, bad), ...
                        "pc-member-stopped-end", "x", orange);
                    if all(none)
                        notes(end+1) = "x: the start of a stopped member";
                    elseif any(none)
                        notes(end+1) = "x without an end state: at its start";
                    end
                end
            end
            if isfield(obj.Label, "SinglePrecision") && obj.Label.SinglePrecision
                notes(end+1) = "single precision";
            end
            if isfield(obj.Label, "Math") && obj.Label.Math == "fma"
                notes(end+1) = "FastMath";
            end
            heading = strjoin(parts, ", ");
            if ~isempty(notes)
                heading = heading + newline + strjoin(notes, ", ");
            end
            title(ax, heading, Interpreter = "none");
            xlabel(ax, xName, Interpreter = "none");
            ylabel(ax, yName, Interpreter = "none");
            if nargout == 0
                clear h
            end
        end
    end

end

function out = picked(k, most)
% At most MOST of the entries of K, evenly spaced, the first and the last
% among them.
out = k;
if numel(k) > most
    out = k(round(linspace(1, numel(k), most)));
end
end

function name = stateNames(obj)
% The names of the variables, also after the model was deleted.
n = size(obj.States, 1);
name = obj.VariableNames;
if numel(name) ~= n
    name = "x" + (1:n);
end
end

function Y = rows(obj, i, K)
% The start state and the states at the output times of variable I, one
% column per member of K.
Y = [obj.X0(i, K); reshape(obj.States(i, :, K), numel(obj.Times), numel(K))];
end

function h = joined(ax, X, Y, tag, color, look)
% One line object for the columns of X and Y, with a break after each.
X(end+1, :) = NaN;
Y(end+1, :) = NaN;
h = line(ax, X(:), Y(:), "Color", color, "Tag", tag, look{:});
end

function h = dots(ax, x, y, tag, marker, color)
h = line(ax, x(:), y(:), "LineStyle", "none", "Marker", marker, ...
    "MarkerSize", 4, "Color", color, "Tag", tag);
end
