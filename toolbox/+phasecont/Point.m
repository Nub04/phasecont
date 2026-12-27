classdef Point < matlab.mixin.CustomDisplay
    % A point of a model: an equilibrium or a special point on a branch.
    %
    %   p = phasecont.Point(U = u, P = pars, Label = "EP")
    %
    % The properties are immutable. Label-specific values (coefficients,
    % frequency, normalization, refined) go in Data.
    %
    % Index is the row of the point on the branch it was read from, NaN
    % for any other point. Iterate = K marks a point of a cycle of period K
    % of a map: Eigenvalues are then the multipliers of the K-th iterate.
    % The default is 1.
    %
    % Stable is computed from Eigenvalues when it is read. For a Point with
    % Label "EP", a Model and at least one eigenvalue it is true when every
    % eigenvalue has negative real part (ODE) or every multiplier has
    % modulus below 1 (map, Model.IsMap). It is empty for every other Point:
    % at a special point such as LP, BP, H, PD or NS an eigenvalue or a
    % multiplier lies on the stability boundary, and a Point without a
    % Model or without eigenvalues has nothing to test.
    %
    % Jacobian and Type come from classify with the default Tol. They are
    % empty for a Point that classify refuses (see classify).

    properties (SetAccess = immutable)
        U (:,1) double = zeros(0,1)
        P (:,1) double = zeros(0,1)
        Eigenvalues (:,1) double = zeros(0,1)
        Label (1,1) string = "EP"
        Index (1,1) double = NaN
        Data (1,1) struct = struct()
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
    end

    properties (Dependent)
        % True or false for an "EP" Point of an ODE or a map, empty otherwise.
        Stable
        % The Jacobian of the model at U and P (of F^Iterate on a map),
        % n-by-n, or empty when classify refuses the Point.
        Jacobian
        % The type of the point from classify, or empty when classify
        % refuses the Point.
        Type
    end

    properties (SetAccess = immutable, Hidden)
        % The run that produced the point; empty for a point read from a branch.
        Record {mustBeA(Record, "phasecont.internal.RunRecord"), mustBeScalarOrEmpty} = phasecont.internal.RunRecord.empty
        % The iterate k of a point of a map: U is one point of a k-cycle and
        % Eigenvalues are the multipliers of the k-th iterate. 1 otherwise.
        Iterate (1,1) double = 1
    end

    properties (SetAccess = immutable, Hidden, Transient)
        % The names of the model and whether it is a map, kept so that the
        % display reads the same after delete(model).
        VariableNames (1,:) string = strings(1,0)
        ParameterNames (1,:) string = strings(1,0)
        OfMap (1,1) logical = false
    end

    methods
        function obj = Point(options)
            arguments
                options.U (:,1) double = zeros(0,1)
                options.P (:,1) double = zeros(0,1)
                options.Eigenvalues (:,1) double = zeros(0,1)
                options.Label (1,1) string = "EP"
                options.Index (1,1) double = NaN
                options.Data (1,1) struct = struct()
                options.Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
                options.Record phasecont.internal.RunRecord {mustBeScalarOrEmpty} = phasecont.internal.RunRecord.empty
                options.Iterate (1,1) double {mustBeInteger, mustBePositive} = 1
            end
            obj.U = options.U;
            obj.P = options.P;
            obj.Eigenvalues = options.Eigenvalues;
            obj.Label = options.Label;
            obj.Index = options.Index;
            obj.Data = options.Data;
            obj.Model = options.Model;
            obj.Record = options.Record;
            obj.Iterate = options.Iterate;
            m = options.Model;
            if ~isempty(m) && isvalid(m)
                obj.VariableNames = m.Variables(:).';
                obj.ParameterNames = m.Parameters(:).';
                obj.OfMap = m.IsMap;
            end
        end

        function s = get.Stable(obj)
            % The rules of Branch.Stable for an equilibrium or a fixed point.
            % A Point with no Model, or a deleted one, has no Stable value.
            ev = obj.Eigenvalues;
            m = obj.Model;
            if obj.Label ~= "EP" || isempty(m) || ~isvalid(m) || isempty(ev) ...
                    || m.IsDelay
                s = false(0, 1);
            elseif m.IsMap
                s = all(abs(ev) < 1);
            else
                s = all(real(ev) < 0);
            end
        end

        function J = get.Jacobian(obj)
            J = zeros(0, 0);
            try
                c = classify(obj);
                J = c.Jacobian;
            catch err
                if err.identifier ~= "phasecont:point:noJacobian"
                    rethrow(err);
                end
            end
        end

        function t = get.Type(obj)
            t = string.empty;
            try
                c = classify(obj);
                t = c.Type;
            catch err
                if err.identifier ~= "phasecont:point:noJacobian"
                    rethrow(err);
                end
            end
        end

        function c = classify(obj, options)
            %CLASSIFY The Jacobian and the type of an equilibrium or a fixed point.
            %   C = classify(PT) evaluates the Jacobian J of the model at PT.U
            %   and PT.P (of F^K with K = PT.Iterate on a map) and classifies
            %   the point from eig(J) (of the balanced J for an ODE with 3 or more
            %   states). C is a struct with the fields
            %     Type        the type, for example "saddle" or "stable spiral"
            %     Stable      true or false, or empty when the linearization
            %                 does not decide
            %     Hyperbolic  false when an eigenvalue is on the imaginary
            %                 axis (ODE) or a multiplier on the unit circle
            %     T, D, Disc  trace, determinant and T^2 - 4 D (NaN unless n = 2)
            %     Rotation    "counterclockwise" or "clockwise" for a spiral or
            %                 a center of a 2D ODE (u1 horizontal), else empty
            %     NStable, NUnstable, NCenter
            %                 counts of eigenvalues with negative real part,
            %                 positive real part and on the axis (on a map:
            %                 inside, outside and on the unit circle)
            %     Borderline  names of the tolerance tests that fired:
            %                 zeroD, zeroT, zeroDisc, zeroRe, unitCircle
            %     Tol         the tolerance used (c, or TOL when given)
            %     Jacobian    J
            %
            %   For an ODE with two or more states the Jacobian is balanced
            %   first (a diagonal similarity) and T, D and Disc come from the
            %   balanced matrix [a b; g d], with Disc = (a-d)^2 + 4 b g. With
            %   c = 100 n eps each test compares its quantity with c times a
            %   band of its own: zeroD is |D| <= c (m (|a| + |d|) + |b g|)
            %   with m = max(|a|, |d|), zeroT is |T| <= c max(|a| + |d|, w)
            %   with w = norm(B, "fro") for b g < 0 and w = sqrt(|D|) for
            %   b g >= 0, zeroDisc is |Disc| <= c ((a-d)^2 + 4 |b g|), and a
            %   2D star needs norm(J - T/2 I) <= c (|a| + |d|). So a test
            %   fires when the quantity cancels, a large off-diagonal entry of
            %   a triangular matrix does not turn a small eigenvalue into a
            %   zero one, a center whose trace is rounding residue stays a
            %   center, and a diagonal entry of at most c m is the residue of a
            %   zero eigenvalue (the equilibrium of x' = x^3, y' = -y is
            %   non-hyperbolic); a diagonal rate more than 1/c times smaller
            %   than the largest one reads as zero too. For an ODE, classify also
            %   takes one Newton step s = -J \ F from the point with the
            %   parameters fixed and reads a real eigenvalue as zero when the
            %   step would move it by at least a quarter of its size
            %   (|lambda| <= 4 |dlambda|, dlambda from first order perturbation
            %   theory). Newton's method converges only linearly at a singular
            %   equilibrium, so the point it stops at has a Jacobian entry of
            %   about 1e-10 (x' = x^2, y' = -y stops at x of about 7e-11, a zero
            %   eigenvalue and not a saddle). With two variables a complex
            %   pair is read as zero too when the step moves it that much and
            %   leaves the matrix in place (x' = y, y' = x^2, a Bogdanov-Takens
            %   or a cusp point, not a spiral). The step is skipped, and the
            %   matrix decides alone, for a map, when J is singular to working
            %   precision, when the step is above 1e-3 max(1, max|U|), and for
            %   a Point that is not an equilibrium of its model. A linear model
            %   is not changed by it. For n >= 3 the nonzero
            %   pattern of the balanced matrix is cut into irreducible blocks.
            %   The eigenvalue of a 1 by 1 block is its diagonal entry b and
            %   zeroRe fires for |b| <= c max_i |B_ii|; for a block of 2 or
            %   more, zeroRe is |Re lambda| <= c norm(B, "fro"). In one dimension
            %   only J = 0 is a zero eigenvalue by the matrix rule (the look-ahead
            %   above can add one). A multiplier of a map is on
            %   the unit circle (unitCircle) when ||mu| - 1| <= 1e-9.
            %
            %   C = classify(PT, Tol = TOL) replaces c (and the 1e-9 of a map)
            %   by TOL, a finite real double with 0 <= TOL < 1; the default []
            %   uses c. C.Tol is the value used. TOL sets the band of the
            %   matrix rule only. It does not reach the Newton look-ahead,
            %   and TOL = 0 does not switch the look-ahead off.
            %
            %   classify raises phasecont:point:noJacobian for a Point whose
            %   Label is not "EP", with no Model or a deleted one, of a delay or
            %   non-autonomous model, with a U whose length is not the number
            %   of variables, or whose Jacobian has NaN or Inf entries.
            arguments
                obj (1,1) phasecont.Point
                options.Tol {mustBeA(options.Tol, "double"), mustBeReal, mustBeScalarOrEmpty} = []
            end
            tol = options.Tol;
            if ~isempty(tol) && ~(isfinite(tol) && tol >= 0 && tol < 1)
                error("phasecont:point:badOption", ...
                    "Tol must be a finite real number with 0 <= Tol < 1.");
            end
            J = jacobianAt(obj);
            % The Jacobian one Newton step on, for the look-ahead (empty on a
            % map, and where the step is not small or not finite).
            J2 = phasecont.internal.lookaheadJacobian(obj.Model, obj.U, obj.P, J);
            c = phasecont.internal.classifyJacobian(J, obj.Model.IsMap, tol, J2);
        end
    end

    methods (Access = protected)
        function displayScalarObject(obj)
            % What typing pt shows.
            try
                [head, rows] = obj.summary();
                phasecont.internal.showSummary(head, rows, "phasecont.Point");
            catch
                fprintf("  phasecont.Point (no summary)\n\n");
            end
        end
    end

    methods (Access = private)
        function [head, rows] = summary(obj)
            m = obj.Model;
            known = ~isempty(m) && isvalid(m);
            vars = obj.VariableNames;
            pars = obj.ParameterNames;
            if known
                vars = m.Variables;
                pars = m.Parameters;
            end
            rows = strings(0, 2);
            u = obj.U;
            % A special point of a cycle holds the whole orbit.
            orbit = false;
            if isfield(obj.Data, "ntst") && isfield(obj.Data, "ncol")
                base = obj.Data.ntst * obj.Data.ncol + 1;
                n = numel(u) / base;
                orbit = n >= 1 && n == round(n) && (~known || n == numel(vars));
            end
            if orbit
                x = reshape(u, n, []);
                if numel(vars) ~= n
                    vars = "u" + (1:n);
                end
                if isfield(obj.Data, "period")
                    rows(end+1, :) = ["Orbit", sprintf("period %.6g", obj.Data.period)];
                end
                rows(end+1, :) = ["Max", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(vars, max(x, [], 2)))];
                rows(end+1, :) = ["Min", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(vars, min(x, [], 2)))];
            elseif ~isempty(u)
                rows(end+1, :) = ["State", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(vars, u))];
            end
            if ~isempty(obj.P)
                if numel(pars) ~= numel(obj.P)
                    pars = "p" + (1:numel(obj.P));
                end
                rows(end+1, :) = ["Parameters", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(pars, obj.P))];
            end
            ev = obj.Eigenvalues;
            if ~isempty(ev)
                what = "Eigenvalues";
                if isfield(obj.Data, "ntst") || (known && m.IsMap) || (~known && obj.OfMap)
                    what = "Multipliers";
                end
                items = strings(1, numel(ev));
                for k = 1:min(numel(ev), 9)
                    if imag(ev(k)) == 0
                        items(k) = sprintf("%.4g", real(ev(k)));
                    else
                        items(k) = sprintf("%.4g%+.4gi", real(ev(k)), imag(ev(k)));
                    end
                end
                rows(end+1, :) = [what, phasecont.internal.shortList(items)];
            end
            stable = obj.Stable;
            % A NaN or infinite state is no point of the model: say nothing of it.
            finite = all(isfinite(obj.U)) && all(isfinite(obj.P));
            if ~isempty(stable) && finite
                word = "no";
                if stable
                    word = "yes";
                end
                rows(end+1, :) = ["Stable", word];
            end
            head = "phasecont.Point: " + obj.Label;
            if ~isnan(obj.Index)
                head = head + ", row " + obj.Index + " of its branch";
            end
            % Type calls the engine once; a large model is left out so that
            % the display stays quick.
            if obj.Label == "EP" && known && finite && numel(u) <= 50 && obj.Iterate <= 20
                type = obj.Type;
                if ~isempty(type)
                    head = head + " (" + type + ")";
                end
            end
        end
    end

    methods (Access = private)
        function J = jacobianAt(obj)
            % The Jacobian at U and P, or phasecont:point:noJacobian.
            m = obj.Model;
            J = zeros(0, 0);
            if obj.Label ~= "EP"
                why = "the Point has Label """ + obj.Label + """, not ""EP""";
            elseif isempty(m) || ~isvalid(m) || m.Id == 0
                why = "the Point has no model, or its model was deleted";
            else
                [J, why] = phasecont.internal.modelJacobian(m, obj.U, obj.P, ...
                    obj.Iterate);
            end
            if why ~= ""
                phasecont.internal.displayError("phasecont:point:noJacobian", ...
                    "No Jacobian for this Point: %s.", why);
            end
        end
    end
end
