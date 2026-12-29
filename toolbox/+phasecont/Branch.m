classdef Branch < handle & matlab.mixin.CustomDisplay
    % A computed branch with its special points: a branch of equilibria
    % (Type "EP"), a curve of fold points ("LP") or Hopf points ("H"), a
    % branch of periodic orbits ("LC"), a curve of fold ("LPC"),
    % period-doubling ("PD") or Neimark-Sacker ("NS") points of cycles, or
    % a curve of orbits homoclinic to a saddle ("HOM"). On a map (Model.IsMap
    % true), "EP" is a branch of fixed points and "LP", "PD" and "NS" are
    % curves of fixed points with a multiplier at 1, a multiplier at -1 or a
    % pair of multipliers on the unit circle.
    %
    %   br = phasecont.continuation(m, eq, Free = "r")
    %   h  = br.points("H")     % special points with label H
    %   all = br.points()       % every special point
    %   plot(br, Var = "x")     % stable solid, unstable dashed, labeled specials
    %   plot(br, "x")           % the same
    %
    %   c = phasecont.continuation(m, lp, Type = "LP", Free = ["a" "b"])
    %   plot(c)                 % the curve in the (a, b) plane
    %
    %   lc = phasecont.continuation(m, h(1), Type = "LC", Free = "r", ...
    %       NTST = 40, NCOL = 4)
    %   [t, x] = lc.cycle(10)   % the orbit at point 10
    %   plot(lc, Var = "x")     % max and min of x over the orbit
    %
    %   pd = phasecont.continuation(m, lc.points("PD"), Type = "PD", ...
    %       Free = ["r" "b"])
    %   plot(pd)                % the curve in the (r, b) plane
    %
    %   hom = phasecont.continuation(m, lc, Type = "HOM", Index = 30, ...
    %       Free = ["r" "b"])
    %   [t, x] = hom.cycle(1)   % the homoclinic orbit at point 1
    %
    % A Branch holds copied data and no engine handle, so it stays valid
    % after the Model is deleted. Rows are points: N points give N-by-k or
    % N-by-n arrays. Call points on one Branch at a time, not on an array.
    %
    % Properties
    %   Type         "EP", "LP", "H", "LC", "LPC", "PD", "NS" or "HOM"
    %   Free         name of the free parameter; [a1 a2] for a curve
    %   FreeIndex    its index in Model.Parameters; [i1 i2] for a curve
    %   P            parameter vector the run started from
    %   Alpha        free parameter value at each point, N-by-1; [a1 a2] in
    %                the order of Free, N-by-2, for a curve
    %   U            states, N-by-n (on a curve, the state at each point of
    %                it); for "LC", "LPC", "PD", "NS" and "HOM", the orbit at
    %                the NTST*NCOL+1 base points, point-major,
    %                N-by-n(NTST*NCOL+1) (see cycle); the fixed point, N-by-n,
    %                on a curve of a map
    %   Eigenvalues  N-by-n complex; the multipliers of the fixed points for
    %                "EP", "LP", "PD" and "NS" of a map; the Floquet
    %                multipliers for "LC",
    %                "LPC", "PD" and "NS"; for "HOM", the eigenvalues of the
    %                Jacobian at the saddle X0; N-by-0 for a delay model,
    %                except the leading Floquet multipliers of a delay "LC"
    %                run that asked for them with Floquet (N-by-Count)
    %   Stable       true where all eigenvalues have negative real part; for
    %                "EP" of a map, where all multipliers have modulus below
    %                1; for "LC", where all multipliers except the one closest to 1
    %                have modulus below 1; false everywhere on a curve, whose
    %                points are never hyperbolic; for a delay model, true
    %                where RootCount is 0; false everywhere on a delay "LC"
    %                branch, which has no stability test
    %   RootCount    for a delay model, the number of characteristic roots
    %                with positive real part at each point, N-by-1; empty
    %                for an ODE model and for a delay "LC" branch
    %   Tests        [psi_LP psi_BP psi_H] at each point, N-by-3; [psi_LP
    %                psi_BP psi_PD psi_NS], N-by-4, for "EP" of a map; [psi_LPC
    %                psi_PD psi_NS] for "LC" (N-by-0 for a delay "LC"); N-by-0
    %                on a curve
    %   Codim2       codim-2 test values at each point of a curve, N-by-k
    %                (N-by-0 for Type "EP" and "LC")
    %   Codim2Labels the k labels of the columns of Codim2: ["CP" "BT" "ZH"]
    %                for "LP", ["GH" "BT" "ZH" "HH"] for "H" (columns l1 and hh,
    %                ["GH" "HH"], for "H" of a delay model), ["LPPD" "LPNS"
    %                "CPC" "R1"] for "LPC", ["LPPD" "PDNS" "GPD" "R2"] for
    %                "PD", ["R1" "R2" "R3" "R4" "LPNS" "PDNS" "CH"] for "NS",
    %                ["NSA" "BLS" "BLU" "NSF" "NDS" "NDU" "TLS" "TLU" "ZES"
    %                "ZEU" "OFS" "OFU" "IFS" "IFU"] for "HOM" (the last two
    %                columns are NaN unless InclinationFlips was true);
    %                ["LPPD" "LPNS" "CP" "R1"] for "LP" of a map, ["LPPD"
    %                "PDNS" "GPD" "R2"] for "PD" of a map and ["R1" "R2" "R3"
    %                "R4" "LPNS" "PDNS" "NSNS" "CH"] for "NS" of a map
    %                On an ODE "H" curve the "BT" column is kappa, the square
    %                of the frequency; where it is below 0 the point is a
    %                neutral saddle, not a Hopf point.
    %   Period       period of the orbit at each point, N-by-1 (cycles
    %                only); for "HOM", the fixed truncation time T
    %   X0           the saddle at each point, N-by-n ("HOM" only)
    %   Kappa        cos(theta) of the critical multipliers exp(+-i theta)
    %                at each point, N-by-1 ("NS" of cycles or of a map); the
    %                square of the Hopf frequency for "H" of a delay model
    %   Mesh         mesh points from 0 to 1 at each point, N-by-(NTST+1)
    %                (cycles and "HOM"); the mesh moves when the run adapts it
    %   NTST NCOL    mesh intervals and collocation points of a run of cycles
    %                or a HOM curve
    %   StepSize     step length used to reach each point
    %   NewtonIters  Newton iterations used at each point
    %   Specials     column of phasecont.Point
    %   Iterate      the iterate k of a branch or curve of a map: each point
    %                is one point of a k-cycle and Eigenvalues hold the
    %                multipliers of the k-th iterate; 1 for every other branch
    %   Stop         why the run stopped ("" when unknown)
    %   Warnings     warning messages from the run; a point number in one
    %                counts the rows of U from 1, as Specials(k).Index does
    %   Model        the phasecont.Model the run used
    %
    % Methods
    %   points, plot, cycle, classify, tdplot, toTable

    properties (SetAccess = private)
        Type (1,1) string = "EP"
        Free (1,:) string = ""
        FreeIndex (1,:) double = NaN
        P (:,1) double = zeros(0,1)
        Alpha (:,:) double = zeros(0,1)
        U (:,:) double = zeros(0,0)
        Eigenvalues (:,:) double = zeros(0,0)
        Stable (:,1) logical = false(0,1)
        RootCount (:,1) double = zeros(0,1)
        Tests (:,:) double = zeros(0,3)
        Codim2 (:,:) double = zeros(0,0)
        Codim2Labels (1,:) string = strings(1,0)
        Period (:,1) double = zeros(0,1)
        Kappa (:,1) double = zeros(0,1)
        X0 (:,:) double = zeros(0,0)
        Mesh (:,:) double = zeros(0,0)
        NTST (1,1) double = NaN
        NCOL (1,1) double = NaN
        StepSize (:,1) double = zeros(0,1)
        NewtonIters (:,1) double = zeros(0,1)
        Specials (:,1) {mustBeA(Specials, "phasecont.Point")} = phasecont.Point.empty(0,1)
        Iterate (1,1) double = 1
        Stop (1,1) string = ""
        Warnings (:,1) string = strings(0,1)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
    end

    properties (SetAccess = private, Hidden)
        % The run that produced the branch, and which of its branches this is.
        Record {mustBeA(Record, "phasecont.internal.RunRecord"), mustBeScalarOrEmpty} = phasecont.internal.RunRecord.empty
        RunBranch (1,1) double = NaN
        % The names of the variables of the model the run used, so that
        % they are still known after the model was deleted; empty for a
        % branch built by hand or saved by an earlier release.
        VariableNames (1,:) string = strings(1,0)
    end

    properties (SetAccess = private, Hidden, Transient)
        % True for a branch of a map, so that the display says fixed points
        % also after delete(model).
        OfMap (1,1) logical = false
    end

    methods (Hidden)
        function attachRecord(obj, record, runBranch)
            % Internal use: remember the run that produced the branch and which
            % of the run's branches this is. A session stores the run.
            obj.Record = record;
            obj.RunBranch = runBranch;
        end
    end

    methods
        function obj = Branch(values)
            % Internal use: values is a struct with the property names as fields.
            arguments
                values (1,1) struct = struct()
            end
            for name = string(fieldnames(values))'
                obj.(name) = values.(name);
            end
            obj.OfMap = obj.hasModel() && obj.Model.IsMap;
        end

        function pts = points(br, label)
            % PTS = BR.POINTS() returns every special point, BR.POINTS(LABEL)
            % those with that label. An unknown label gives an empty array.
            if ~isscalar(br)
                error("phasecont:model:badBranch", ...
                    "points works on one Branch at a time; call it per element.");
            end
            pts = br.Specials;
            if nargin < 2 || isempty(pts)
                return
            end
            label = string(label);
            if ~isscalar(label)
                error("phasecont:model:badBranch", "The label must be one string.");
            end
            labels = strings(numel(pts), 1);
            for k = 1:numel(pts)
                labels(k) = pts(k).Label;
            end
            pts = pts(labels == label);
            if isempty(pts)
                pts = phasecont.Point.empty(0, 1);
            end
        end

        function tbl = toTable(br)
            %TOTABLE The points of the branch as a table, for CSV or Excel.
            %   TBL = toTable(BR) has one row per point, in the order of the
            %   branch, and these columns:
            %     the free parameter, two of them on a curve;
            %     one column per variable, or for a branch of periodic orbits
            %     (and for a curve of orbits) NAME_max and NAME_min of each
            %     variable over the orbit, then period (T, the truncation
            %     time, for "HOM");
            %     Stable;
            %     Label, the label of a special point, else "".
            %
            %   A special point usually lies between two rows of the branch.
            %   Its Label is in the first row at or after it, the row that
            %   BR.Specials(k).Index names, so the numbers of that row are
            %   near the point and not equal to it. BR.points() gives the
            %   special points themselves. Two labels in one row are joined by
            %   a space. Stable is false on every row of a curve and of a
            %   branch of cycles of a delay model, where no stability is
            %   computed; TBL.Properties.Description says so.
            %
            %   A column keeps the name of the model where it can. A variable
            %   or parameter called Stable or Label, say, gets a suffix such
            %   as Label_1, and the Description says so. After delete(model)
            %   the names stay.
            %
            %   Example
            %     m = phasecont.Model.fromEquations("x' = a - x^2", ...
            %         Params = struct(a = 1), Init = struct(x = 1));
            %     br = phasecont.continuation(m, phasecont.equilibrium(m, 1), ...
            %         Free = "a", Direction = -1, Bounds = [-0.5 1.5]);
            %     tbl = toTable(br);
            %     writetable(tbl, "branch.csv");
            if ~isscalar(br)
                error("phasecont:model:badBranch", ...
                    "toTable works on one Branch at a time; call it per element.");
            end
            npts = size(br.Alpha, 1);
            names = strings(1, 0);
            data = cell(1, 0);
            for k = 1:size(br.Alpha, 2)
                if numel(br.Free) >= k && br.Free(k) ~= ""
                    names(end+1) = br.Free(k); %#ok<AGROW>
                elseif npts > 0
                    names(end+1) = "alpha" + k; %#ok<AGROW>
                else
                    continue
                end
                data{end+1} = br.Alpha(:, k); %#ok<AGROW>
            end
            % stateCount divides by the orbit length of a cycle row.
            n = br.stateCount();
            if ~(isfinite(n) && n == round(n))
                n = 0;
            end
            vars = br.stateNames();
            if isempty(vars)
                vars = "u" + (1:n);
            end
            if br.isCycleType()
                if size(br.U, 1) == npts && n > 0
                    orbit = reshape(br.U, npts, n, []);
                    for k = 1:n
                        one = reshape(orbit(:, k, :), npts, size(orbit, 3));
                        names(end+(1:2)) = vars(k) + ["_max" "_min"];
                        data(end+(1:2)) = {max(one, [], 2), min(one, [], 2)};
                    end
                end
                if numel(br.Period) == npts
                    if br.Type == "HOM"
                        names(end+1) = "T";
                    else
                        names(end+1) = "period";
                    end
                    data{end+1} = br.Period;
                end
            elseif size(br.U, 1) == npts
                for k = 1:n
                    names(end+1) = vars(k); %#ok<AGROW>
                    data{end+1} = br.U(:, k); %#ok<AGROW>
                end
            end
            stable = br.Stable;
            if numel(stable) ~= npts
                stable = NaN(npts, 1);
            end
            labels = strings(npts, 1);
            unplaced = strings(1, 0);
            for k = 1:numel(br.Specials)
                i = br.Specials(k).Index;
                word = br.Specials(k).Label;
                if isnan(i) || npts == 0
                    unplaced(end+1) = word; %#ok<AGROW>
                    continue
                end
                i = min(max(round(i), 1), npts);
                labels(i) = strtrim(labels(i) + " " + word);
            end
            [names, notes] = phasecont.internal.tableNames(names, ["Stable" "Label"]);
            names = [names "Stable" "Label"];
            data = [data {stable, labels}];
            if ~any(br.Type == ["EP" "LC"]) || (br.Type == "LC" && size(br.Tests, 2) == 0)
                notes(end+1) = "Stable is false on every row: no stability is computed on this kind of branch.";
            end
            if br.Iterate > 1
                notes(end+1) = sprintf("Each row is one point of a %d-cycle of the map.", br.Iterate);
            end
            if ~isempty(unplaced)
                notes(end+1) = "Special points without a row: " + strjoin(unplaced, ", ") + ".";
            end
            tbl = table(data{:}, VariableNames = cellstr(names));
            tbl.Properties.Description = char(strjoin(notes, " "));
        end

        function [t, x] = cycle(br, i)
            % [T, X] = BR.CYCLE(I) returns the periodic orbit at point I of an
            % LC branch or of an LPC, PD or NS curve. T holds the
            % NTST*NCOL+1 base-point times from 0 to the period, as a
            % column. X holds the state at those times, one row per time and
            % one column per variable. The last row closes the orbit and
            % equals the first. On a HOM curve it returns the homoclinic
            % orbit over the truncation time T. That orbit is not closed:
            % its first and last rows lie near the saddle X0(I,:) on its
            % unstable and stable sides.
            if ~isscalar(br)
                error("phasecont:model:badBranch", ...
                    "cycle works on one Branch at a time; call it per element.");
            end
            if ~br.isCycleType() && any(br.Type == ["PD" "NS"])
                error("phasecont:model:badBranch", ...
                    "cycle needs a Branch with orbits; this ""%s"" curve of fixed points of a map has none.", ...
                    br.Type);
            elseif ~br.isCycleType()
                error("phasecont:model:badBranch", ...
                    "cycle needs a Branch of Type ""LC"", ""LPC"", ""PD"", ""NS"" or ""HOM"", not ""%s"".", ...
                    br.Type);
            end
            npts = numel(br.Period);
            if ~(isnumeric(i) && isscalar(i) && isreal(i) && i == round(i) ...
                    && i >= 1 && i <= npts)
                error("phasecont:model:badBranch", ...
                    "The point index must be an integer from 1 to %d.", npts);
            end
            N = br.NTST;
            m = br.NCOL;
            tau = br.Mesh(i, :);
            % Base points: m equally spaced points in each mesh interval, then 1.
            base = tau(1:N) + ((0:m-1).' / m) .* diff(tau);
            t = [base(:); tau(end)] * br.Period(i);
            x = reshape(br.U(i, :), [], N*m + 1).';
        end

        function h = plot(br, extra, options)
            % H = PLOT(BR) draws the branch against its free parameter.
            % PLOT(BR, Var = "x") or PLOT(BR, "x") picks the variable by
            % name or index,
            % PLOT(BR, Parent = AX) draws into AX without resetting it. BR may
            % be a 1-by-K array. Stable runs are solid (Tag "pc-stable"),
            % unstable runs dashed (Tag "pc-unstable"). The cycles of a delay
            % model are dotted (Tag "pc-unstable"), since their stability is
            % not computed. Where solid turns dashed, the located special
            % point is a vertex of both lines, so the solid part ends at the
            % H, LP, BP or PD mark. Special points get a marker (Tag
            % "pc-special") and a text label (Tag "pc-label") a few pixels off
            % it, also after a zoom; a label that would lie on an earlier one
            % goes to another side of its point.
            % A curve (Type "LP", "H", "LPC", "PD", "NS" or "HOM") is one solid line
            % (Tag "pc-curve") in the plane of its two free parameters and
            % takes no Var. An LC branch draws the
            % max and the min of Var over each orbit, both styled by
            % stability, with its special points at the max. A branch of a
            % map's fixed points of F^K draws all K points of each cycle,
            % with its special points marked on the first. legend gives one
            % entry per branch.
            % On 2-D axes a line with more rows than 4 times the axes width
            % in pixels is drawn through the rows that keep it within half
            % a pixel of every row, again after each zoom, pan or resize.
            % Each line's UserData.PhaseContRows holds the indices into the
            % rows of Alpha of its drawn rows, NaN for a special point between
            % two rows.
            % Without Parent the plot uses newplot, so hold on is respected.
            % H holds the lines, markers and texts as a column vector.
            arguments
                br phasecont.Branch
            end
            arguments (Repeating)
                extra
            end
            arguments
                options.Var = []
                options.Parent = []
            end
            options.Var = phasecont.internal.varByPlace(extra, options.Var, "br", false);
            h = gobjects(0, 1);
            if isempty(br)
                return
            end
            % A wrong Var is refused before newplot clears the axes.
            for k = 1:numel(br)
                br(k).checkVar(options.Var);
            end
            if isempty(options.Parent)
                ax = newplot;
            else
                ax = options.Parent;
            end
            for k = 1:numel(br)
                one = br(k).drawOne(ax, options.Var);
                oneLegendEntry(one);
                h = [h; one]; %#ok<AGROW>
            end
            placeLabels(ax);
            if nargout == 0
                clear h
            end
        end
    end

    methods
        function [tbl, J] = classify(br, options)
            %CLASSIFY The type of every point of a branch of equilibria.
            %   TBL = classify(BR) classifies each point of a branch of Type
            %   "EP" (equilibria of an ODE, or fixed points of a map) with
            %   the rules of Point.classify. TBL has one row per point and
            %   the variables Alpha, Type, Hyperbolic, T, D, Disc, Rotation,
            %   NStable, NUnstable, NCenter and Borderline. Rotation is ""
            %   where it is not set and Borderline holds the names of the
            %   tests that fired, joined by a space. The type is undecided
            %   where Hyperbolic is false; BR.Stable gives the engine's
            %   stability.
            %
            %   [TBL, J] = classify(BR) also returns the Jacobians, n-by-n-by-N.
            %   classify(BR, Tol = TOL) replaces the automatic tolerance as
            %   Point.classify does (default [], the automatic tolerance).
            %
            %   The Jacobian at row i is the one of the model at BR.U(i,:) with
            %   BR.P whose free entry is BR.Alpha(i) (of F^K on a map, with
            %   K = BR.Iterate). classify raises phasecont:branch:noJacobian
            %   on a branch whose Type is not "EP", whose Model is empty or
            %   deleted, of a delay or non-autonomous model, or at a point
            %   whose Jacobian has NaN or Inf entries.
            arguments
                br (1,1) phasecont.Branch
                options.Tol {mustBeA(options.Tol, "double"), mustBeReal, mustBeScalarOrEmpty} = []
            end
            tol = options.Tol;
            if ~isempty(tol) && ~(isfinite(tol) && tol >= 0 && tol < 1)
                error("phasecont:branch:badOption", ...
                    "Tol must be a finite real number with 0 <= Tol < 1.");
            end
            if br.Type ~= "EP"
                error("phasecont:branch:noJacobian", ...
                    "No Jacobian along this branch: its Type is ""%s"", not ""EP"".", ...
                    br.Type);
            end
            if ~br.hasModel()
                error("phasecont:branch:noJacobian", ...
                    "No Jacobian along this branch: it has no model, or its model was deleted.");
            end
            m = br.Model;
            if m.IsDelay
                error("phasecont:branch:noJacobian", ...
                    "No Jacobian along this branch: the model has delay terms.");
            elseif ~m.Autonomous
                error("phasecont:branch:noJacobian", ...
                    "No Jacobian along this branch: the model uses t.");
            end
            [npts, n] = size(br.U);
            J = zeros(n, n, npts);
            types = strings(npts, 1);
            rot = strings(npts, 1);
            border = strings(npts, 1);
            hyp = true(npts, 1);
            [T, D, Disc, ns, nu, nc] = deal(NaN(npts, 1));
            for i = 1:npts
                p = br.P;
                p(br.FreeIndex) = br.Alpha(i);
                [Ji, why] = phasecont.internal.modelJacobian(m, br.U(i, :), ...
                    p, br.Iterate);
                if why ~= ""
                    error("phasecont:branch:noJacobian", ...
                        "No Jacobian at point %d of this branch: %s.", i, why);
                end
                c = phasecont.internal.classifyJacobian(Ji, m.IsMap, tol);
                J(:, :, i) = Ji;
                types(i) = c.Type;
                hyp(i) = c.Hyperbolic;
                T(i) = c.T;
                D(i) = c.D;
                Disc(i) = c.Disc;
                if ~isempty(c.Rotation)
                    rot(i) = c.Rotation;
                end
                if ~isempty(c.Borderline)   % border starts as ""
                    border(i) = strjoin(c.Borderline, " ");
                end
                ns(i) = c.NStable;
                nu(i) = c.NUnstable;
                nc(i) = c.NCenter;
            end
            tbl = table(br.Alpha, types, hyp, T, D, Disc, rot, ns, nu, nc, border, ...
                VariableNames = ["Alpha" "Type" "Hyperbolic" "T" "D" "Disc" ...
                "Rotation" "NStable" "NUnstable" "NCenter" "Borderline"]);
        end

        function h = tdplot(br, options)
            %TDPLOT Draw a branch of equilibria in the trace-determinant plane.
            %   H = TDPLOT(BR) draws a two-dimensional branch of Type "EP" as
            %   the path of (T, D) of its points (Tag "pc-td-path"), its special
            %   points at their own (T, D) with labels ("pc-special",
            %   "pc-label"), the parabola D = T^2/4 ("pc-td-parabola") and the
            %   axes T = 0 and D = 0 ("pc-td-axis"). On a map it also draws the
            %   triangle |D| < 1, |T| < 1 + D where both multipliers are inside
            %   the unit circle ("pc-td-triangle"). TDPLOT(BR, Tol = TOL) passes
            %   TOL to classify; TDPLOT(BR, Parent = AX) draws into AX. Without
            %   Parent it uses newplot, so hold on is respected. H holds the
            %   lines, markers and texts as a column vector.
            arguments
                br (1,1) phasecont.Branch
                options.Tol {mustBeA(options.Tol, "double"), mustBeReal, mustBeScalarOrEmpty} = []
                options.Parent = []
            end
            if br.Type == "EP" && br.stateCount() ~= 2
                error("phasecont:branch:badOption", ...
                    "tdplot needs a branch with 2 states; this one has %d.", ...
                    br.stateCount());
            end
            tbl = br.classify(Tol = options.Tol);
            if isempty(options.Parent)
                ax = newplot;
            else
                ax = options.Parent;
            end
            T = tbl.T;
            D = tbl.D;
            isMap = br.Model.IsMap;
            sp = br.Specials;
            keep = false(numel(sp), 1);
            px = NaN(numel(sp), 1);
            py = px;
            for k = 1:numel(sp)
                [Js, why] = phasecont.internal.modelJacobian(br.Model, sp(k).U, ...
                    sp(k).P, sp(k).Iterate);
                if why == ""
                    keep(k) = true;
                    px(k) = Js(1,1) + Js(2,2);
                    py(k) = Js(1,1)*Js(2,2) - Js(1,2)*Js(2,1);
                end
            end
            sp = sp(keep);
            px = px(keep);
            py = py(keep);

            curves = phasecont.internal.tdCurves([T; px], [D; py], isMap);
            h = gobjects(0, 1);
            for c = curves
                h(end+1, 1) = line(ax, c.X, c.Y, Color = c.Color, ...
                    LineStyle = c.LineStyle, Tag = c.Tag); %#ok<AGROW>
            end
            color = nextColor(ax);
            h(end+1, 1) = line(ax, T, D, Color = color, LineStyle = "-", ...
                Marker = ".", MarkerSize = 8, Tag = "pc-td-path");
            h = [h; specialMarks(ax, sp, px, py)];
            placeLabels(ax);
            xlabel(ax, "T (trace)");
            ylabel(ax, "D (determinant)");
            if nargout == 0
                clear h
            end
        end
    end

    methods (Hidden)
        function names = stateNames(br)
            % The names of the variables, or empty when they are not known.
            if br.hasModel()
                names = br.Model.Variables(:).';
                return
            end
            names = br.VariableNames;
            if numel(names) ~= br.stateCount()
                names = strings(1, 0);
            end
        end
    end

    methods (Access = protected)
        function displayScalarObject(br)
            % What typing br shows.
            try
                [head, rows] = br.summary();
                phasecont.internal.showSummary(head, rows, "phasecont.Branch");
            catch
                fprintf("  phasecont.Branch (no summary)\n\n");
            end
        end
    end

    methods (Access = private)
        function [head, rows] = summary(br)
            npts = size(br.Alpha, 1);
            isMap = br.OfMap || (br.hasModel() && br.Model.IsMap);
            head = sprintf("phasecont.Branch: %s (%s), %s", kindText(br, isMap), ...
                br.Type, plural(npts, "point", "points"));
            rows = strings(0, 2);
            two = size(br.Alpha, 2) > 1;
            for k = 1:size(br.Alpha, 2)
                a = br.Alpha(:, k);
                a = a(isfinite(a));
                if ~isempty(a) && numel(br.Free) >= k
                    what = "Parameter";
                    if two
                        what = "Parameter " + k;
                    end
                    rows(end+1, :) = [what, sprintf("%s from %.6g to %.6g", ...
                        br.Free(k), min(a), max(a))]; %#ok<AGROW>
                end
            end
            vars = br.stateNames();
            if isempty(vars)
                n = br.stateCount();
                if isfinite(n) && n == round(n)
                    vars = "u" + (1:n);
                end
            end
            if ~isempty(vars)
                rows(end+1, :) = ["Variables", phasecont.internal.shortList(vars)];
            end
            sp = br.Specials;
            marks = strings(1, numel(sp));
            for k = 1:numel(sp)
                marks(k) = sp(k).Label;
                if ~two && numel(br.FreeIndex) == 1 && br.FreeIndex <= numel(sp(k).P)
                    marks(k) = marks(k) + sprintf(" at %s = %.4g", br.Free(1), sp(k).P(br.FreeIndex));
                end
            end
            if isempty(marks)
                marks = "none";
            end
            rows(end+1, :) = ["Special", phasecont.internal.shortList(marks)];
            if any(br.Type == ["EP" "LC"]) && numel(br.Stable) == npts ...
                    && ~(br.Type == "LC" && size(br.Tests, 2) == 0)
                rows(end+1, :) = ["Stable", sprintf("%d of %d", nnz(br.Stable), npts)];
            end
            stop = br.Stop;
            if stop == ""
                stop = "unknown";
            end
            if ~isempty(br.Warnings)
                stop = stop + "; " + plural(numel(br.Warnings), "warning", "warnings") ...
                    + " in Warnings";
            end
            rows(end+1, :) = ["Stop", stop];
        end

        function text = kindText(br, isMap)
            what = "equilibria";
            if isMap
                what = "fixed points";
            end
            ofMap = any(br.Type == ["PD" "NS"]) && isnan(br.NTST);
            switch br.Type
                case "EP"
                    text = "branch of " + what;
                case "LC"
                    text = "branch of periodic orbits";
                case "LP"
                    text = "curve of fold points";
                case "H"
                    text = "curve of Hopf points";
                case "LPC"
                    text = "curve of folds of cycles";
                case "PD"
                    text = "curve of period doublings of cycles";
                    if ofMap
                        text = "curve of period doublings";
                    end
                case "NS"
                    text = "curve of Neimark-Sacker points of cycles";
                    if ofMap
                        text = "curve of Neimark-Sacker points";
                    end
                case "HOM"
                    text = "curve of homoclinic orbits";
                otherwise
                    text = "branch";
            end
        end
    end

    methods (Access = private)
        function h = drawOne(br, ax, var)
            % Draw this branch on ax: stability runs, then special points.
            if br.Type ~= "EP" && br.Type ~= "LC"
                h = br.drawCurve(ax);
                return
            end
            vi = br.variableIndex(var);
            if isempty(br.Alpha)
                h = gobjects(0, 1);
                return
            end
            alpha = br.Alpha;
            color = nextColor(ax);
            ylab = br.variableName(vi);
            % Where each special point is drawn, on an LC branch at the max
            % (py) and at the min (low).
            sp = br.Specials;
            px = zeros(numel(sp), 1);
            py = px;
            low = px;
            if br.Type == "LC"
                % The variable at every base point of each orbit.
                cols = vi + br.stateCount() * (0:br.NTST*br.NCOL);
            end
            for k = 1:numel(sp)
                px(k) = sp(k).P(br.FreeIndex);
                if br.Type == "LC"
                    py(k) = max(sp(k).U(cols));
                    low(k) = min(sp(k).U(cols));
                else
                    py(k) = sp(k).U(vi);
                end
            end
            if br.Type == "LC"
                y = max(br.U(:, cols), [], 2);
                ymin = min(br.U(:, cols), [], 2);
                h = [stabilityRuns(ax, alpha, y, br.Stable, color, sp, px, py);
                    stabilityRuns(ax, alpha, ymin, br.Stable, color, sp, px, low)];
                ylab = "max, min " + ylab;
                if size(br.Tests, 2) == 0 && numel(alpha) > 1
                    % A delay model: the stability is not computed.
                    set(h, "LineStyle", ":");
                end
            else
                y = br.U(:, vi);
                h = stabilityRuns(ax, alpha, y, br.Stable, color, sp, px, py);
                for other = phasecont.internal.mapImages(br)
                    h = [h; stabilityRuns(ax, alpha, other.U(:, vi), br.Stable, ...
                        color, sp, px, other.Special(:, vi))]; %#ok<AGROW>
                end
            end
            h = [h; specialMarks(ax, sp, px, py)];
            xlabel(ax, br.Free);
            ylabel(ax, ylab);
        end

        function h = drawCurve(br, ax)
            % Draw a curve in the (a1, a2) plane with its special points.
            h = gobjects(0, 1);
            if isempty(br.Alpha)
                return
            end
            x = br.Alpha(:, 1);
            y = br.Alpha(:, 2);
            color = nextColor(ax);
            if numel(x) == 1
                h(end+1, 1) = line(ax, x, y, Color = color, LineStyle = "none", ...
                    Marker = ".", MarkerSize = 12, Tag = "pc-curve");
            else
                h(end+1, 1) = line(ax, x, y, Color = color, LineStyle = "-", ...
                    Tag = "pc-curve");
            end
            phasecont.internal.drawThin(h(end), x, y, (1:numel(x)).');
            px = zeros(numel(br.Specials), 1);
            py = px;
            for k = 1:numel(br.Specials)
                px(k) = br.Specials(k).P(br.FreeIndex(1));
                py(k) = br.Specials(k).P(br.FreeIndex(2));
            end
            h = [h; specialMarks(ax, br.Specials, px, py)];
            xlabel(ax, br.Free(1));
            ylabel(ax, br.Free(2));
        end

        function checkVar(br, var)
            % The error of a Var that plot cannot draw for this branch.
            if br.Type == "EP" || br.Type == "LC"
                br.variableIndex(var);
            elseif ~isempty(var)
                error("phasecont:model:badOption", ...
                    "%s %s curve is plotted in its parameter plane and takes no Var.", ...
                    phasecont.internal.curveArticle(br.Type), ...
                    br.Type);
            end
        end

        function vi = variableIndex(br, var)
            % Index into the columns of U from a name or an index.
            names = br.stateNames();
            if isempty(names)
                n = br.stateCount();
                if ~(isempty(var) || (isnumeric(var) && isscalar(var) ...
                        && any(var == 1:n)))
                    if n == 0
                        error("phasecont:model:unknownVariable", ...
                            "There is no variable to choose: the result holds no model and no points.");
                    end
                    error("phasecont:model:unknownVariable", ...
                        "The model was deleted, so the names of its variables are not known. " ...
                        + "Give Var as a number from 1 to %d.", n);
                end
                names = strings(0, 1);
            else
                n = numel(names);
            end
            vi = phasecont.internal.variableIndex(var, n, names);
        end

        function tf = hasModel(br)
            % True while the Model handle is set and has not been deleted.
            tf = ~isempty(br.Model) && isvalid(br.Model);
        end

        function name = variableName(br, vi)
            names = br.stateNames();
            if isempty(names)
                name = "u" + vi;
            else
                name = names(vi);
            end
        end

        function n = stateCount(br)
            % Number of states, from the columns of U.
            n = size(br.U, 2);
            if br.isCycleType()
                n = n / (br.NTST*br.NCOL + 1);
            end
        end

        function tf = isCycleType(br)
            % True for a branch whose points hold an orbit on a mesh: cycles
            % and HOM orbits. A PD or NS curve of a map has no mesh, and NTST
            % is NaN on it, which also works for a Branch without a Model.
            tf = any(br.Type == ["LC" "LPC" "HOM"]) ...
                || (any(br.Type == ["PD" "NS"]) && ~isnan(br.NTST));
        end
    end
end

function color = nextColor(ax)
% The next color of the axes color order, which then moves on by one.
order = ax.ColorOrder;
idx = ax.ColorOrderIndex;
color = order(mod(idx - 1, size(order, 1)) + 1, :);
ax.ColorOrderIndex = mod(idx, size(order, 1)) + 1;
end

function oneLegendEntry(h)
% Only one line of a branch is listed by legend: its longest run, so that a
% short run at the start does not decide the line style. The handles stay
% visible to findobj.
isLine = arrayfun(@(o) isa(o, "matlab.graphics.primitive.Line"), h);
lines = h(isLine);
rows = zeros(numel(lines), 1);
for k = 1:numel(lines)
    if any(lines(k).Tag == ["pc-stable" "pc-unstable"])
        rows(k) = numel(lines(k).XData);
    end
end
[~, best] = max(rows);
for k = [1:best-1, best+1:numel(lines)]
    lines(k).Annotation.LegendInformation.IconDisplayStyle = "off";
end
end

function placeLabels(ax)
% The labels of the special points stand a few pixels off their markers. They
% are placed now and again when the limits or the size of the axes change, so
% that the offset holds after a zoom. A figure saved and opened again keeps
% them where they were.
if isappdata(ax, "PhaseContLabelState")
    rmappdata(ax, "PhaseContLabelState");   % new labels: place them all
end
layLabels(ax);
if isempty(findobj(ax, "Tag", "pc-label"))
    return
end
keeper = getappdata(ax, "PhaseContLabels");
if ~isempty(keeper) && ~isempty(keeper.Listener)
    return
end
try
    l = listener(ax, "MarkedClean", @(~, ~) layLabels(ax));
catch
    return   % no listener: the labels stay where they are
end
keeper = phasecont.internal.ThinKeeper;
keeper.Listener = l;
setappdata(ax, "PhaseContLabels", keeper);
end

function layLabels(ax)
% A label that would lie on an earlier one goes to another side of its
% point, and then higher up. One label stays one text, whose UserData holds
% its point. The box of a text holds blank space around its letters: boxes
% one above the other may touch by 2 pixels, boxes side by side keep 4
% pixels, so that two labels do not read as one word.
if ~isvalid(ax)
    return
end
labels = flipud(findobj(ax, "Tag", "pc-label"));
if isempty(labels)
    return
end
box = getpixelposition(ax);
state = [ax.XLim ax.YLim ax.View box(3:4) numel(labels) ...
    ax.XScale == "log", ax.YScale == "log", ax.XDir == "reverse", ax.YDir == "reverse"];
if isequal(state, getappdata(ax, "PhaseContLabelState"))
    return
end
% Before the labels move: moving them brings this function here again.
setappdata(ax, "PhaseContLabelState", state);
flat = isequal(ax.View, [0 90]);
% Pixels from the point of a mark to the anchor of its label.
dx = 5;
dy = 3;
placed = zeros(0, 4);
sides = ["left" "left" "right" "right" repmat("left", 1, 8)];
ends = ["bottom" "top" "bottom" "top" repmat("bottom", 1, 8)];
up = [0 0 0 0 1:8];
% The pixels of the corners of the axes, the same for every label. With a
% limit at Inf, or with a second y axis, ax.XLim and ax.YLim do not tell
% where the corners are: the box of the axes is taken then.
xl = ax.XLim;
yl = ax.YLim;
% Only the labels that hold their point can be placed.
labels = labels(arrayfun(@(t) numel(t.UserData) == 2 && all(isfinite(t.UserData)), labels));
if isempty(labels)
    return
end
% Pixel positions in an axes start at 1.
low = [0 0];
high = box(3:4) + 1;
corners = isscalar(ax.YAxis) && all(isfinite([xl yl]));
if corners
    t = labels(1);
    t.Units = "data";
    t.Position = [xl(1) yl(1) 0];
    t.Units = "pixels";
    low = t.Position(1:2);
    t.Units = "data";
    t.Position = [xl(2) yl(2) 0];
    t.Units = "pixels";
    high = t.Position(1:2);
end
for k = 1:numel(labels)
    t = labels(k);
    mark = t.UserData;
    t.Units = "data";
    t.Position = [mark(:).' 0];
    % The label of a mark outside the axes is clipped with it.
    if ~flat || (corners && (mark(1) < xl(1) || mark(1) > xl(2) ...
            || mark(2) < yl(1) || mark(2) > yl(2)))
        continue
    end
    t.Units = "pixels";
    at = t.Position(1:2);
    if ~corners && any(at < low | at > high)
        t.Units = "data";
        continue
    end
    % The first free place inside the axes; a free place that runs over
    % their edge only when there is none inside.
    over = 0;
    for c = 1:numel(up)
        t.HorizontalAlignment = sides(c);
        t.VerticalAlignment = ends(c);
        off = [dx * (1 - 2 * (sides(c) == "right")), dy * (1 - 2 * (ends(c) == "top"))];
        % Kept inside the axes: a label outside them is not drawn.
        p = min(max(at + off, min(low, high)), max(low, high));
        t.Position = [p(1), p(2), 0];
        if up(c) > 0
            p(2) = min(p(2) + up(c) * t.Extent(4), max(low(2), high(2)));
            t.Position = [p(1), p(2), 0];
        end
        box = t.Extent;
        if isempty(placed) || all(box(1) + box(3) + 4 <= placed(:, 1) ...
                | box(1) >= placed(:, 1) + placed(:, 3) + 4 ...
                | box(2) + box(4) <= placed(:, 2) + 2 ...
                | box(2) >= placed(:, 2) + placed(:, 4) - 2)
            if all(box(1:2) >= min(low, high) - [3 4]) ...
                    && all(box(1:2) + box(3:4) <= max(low, high) + [3 4])
                over = 0;
                break
            elseif over == 0
                over = c;
                there = {t.Position, t.HorizontalAlignment, t.VerticalAlignment, box};
            end
        end
    end
    if over > 0
        [t.Position, t.HorizontalAlignment, t.VerticalAlignment, box] = there{:};
    end
    placed(end+1, :) = box; %#ok<AGROW>
    t.Units = "data";
end
end

function h = stabilityRuns(ax, x, y, stable, color, sp, mx, my)
% Stable runs solid (Tag "pc-stable"), unstable runs dashed ("pc-unstable").
% They meet at the special point where the stability changes, drawn at
% (mx, my), and else share a row. One point is a marker.
h = gobjects(0, 1);
npts = numel(x);
if npts == 1
    tag = "pc-unstable";
    if stable(1)
        tag = "pc-stable";
    end
    h(end+1, 1) = line(ax, x, y, Color = color, ...
        LineStyle = "none", Marker = ".", MarkerSize = 12, Tag = tag);
    h(end).UserData = struct("PhaseContRows", 1);
    return
end
for piece = phasecont.internal.stabilityPieces(x, y, stable, sp, mx, my).'
    if piece.Stable
        style = "-";
        tag = "pc-stable";
    else
        style = "--";
        tag = "pc-unstable";
    end
    h(end+1, 1) = line(ax, piece.X, piece.Y, Color = color, ...
        LineStyle = style, Tag = tag); %#ok<AGROW>
    phasecont.internal.drawThin(h(end), piece.X, piece.Y, piece.Rows);
end
end

function h = specialMarks(ax, specials, px, py)
% A marker (Tag "pc-special") and a text label ("pc-label") per special point.
% The marker takes the axes foreground for its edge and the axes background
% for its face, so it shows on light and dark axes.
% The label is made at its marker, with that point in UserData; placeLabels
% moves it a few pixels off. It is clipped with the marker.
h = gobjects(0, 1);
edge = ax.XColor;
face = ax.Color;
if ~isnumeric(face)
    face = ancestor(ax, "figure").Color;
end
for k = 1:numel(specials)
    h(end+1, 1) = line(ax, px(k), py(k), LineStyle = "none", ...
        Marker = "o", MarkerSize = 7, MarkerEdgeColor = edge, ...
        MarkerFaceColor = face, Tag = "pc-special"); %#ok<AGROW>
    h(end+1, 1) = text(ax, px(k), py(k), specials(k).Label, ...
        HorizontalAlignment = "left", VerticalAlignment = "bottom", ...
        Clipping = "on", UserData = [px(k) py(k)], Tag = "pc-label"); %#ok<AGROW>
end
end

function text = plural(n, one, many)
text = sprintf("%d %s", n, many);
if n == 1
    text = "1 " + one;
end
end
