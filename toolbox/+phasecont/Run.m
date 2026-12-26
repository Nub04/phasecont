classdef Run < handle
    % A continuation run or an ensemble that does not block MATLAB.
    %
    %   r = phasecont.Run.continuation(m, start, Name = Value, ...)
    %   while ~r.isDone()
    %       ...                      % MATLAB is free: draw, wait for a click
    %       pause(0.05)
    %   end
    %   br = r.result();
    %
    % phasecont.Run.continuation takes the arguments of phasecont.continuation
    % and checks them in the same way, then starts the run in the engine and
    % returns at once. The engine follows the branch on its own worker thread.
    % The run copies its rows only when MATLAB asks, with poll, isDone, wait
    % or result, so nothing happens between those calls except the
    % engine's own work. result returns what phasecont.continuation returns
    % for the same arguments, a phasecont.Branch (a 1-by-2 array with Switch),
    % bit for bit: the same engine run, the same rows and the same Finish code.
    %
    % phasecont.Run.ensemble(m, x0, p, tspan, Name = Value, ...) does the same for
    % phasecont.ensemble: Kind is "ensemble", the engine reports no progress
    % (Points stays 0), and result returns the phasecont.EnsembleResult that the
    % blocking call returns, bit for bit, or [] after cancel.
    %
    % Properties (read only)
    %   Kind     "continuation" or "ensemble" (phasecont.Run.ensemble)
    %   State    "running" while the engine works, then "done" (the run ended
    %            on its own, Branch.Stop says why), "cancelled" (cancel was
    %            called and the engine stopped; the points computed so far are
    %            the result) or "failed" (the engine raised an error)
    %   Points   points copied so far, summed over the branches
    %   Model    the phasecont.Model of the run
    %
    % Methods
    %   poll      copy the rows that arrived; returns a struct with State,
    %             Points and Branches. An engine error is raised here
    %   isDone    poll, then true when the run has stopped
    %   wait      wait for the end for at most the given seconds; true when
    %             the run has stopped
    %   cancel    ask the engine to stop. The state changes to "cancelled" at
    %             the next poll that sees the worker stopped; result then
    %             returns the points computed so far
    %   result    wait for the end and return the Branch (or the 1-by-2 array) of
    %             a continuation, or the phasecont.EnsembleResult of an ensemble
    %             ([] after cancel: a cancelled ensemble has no partial result)
    %   curve     the rows so far as the x and y of a diagram (a continuation;
    %             an ensemble raises phasecont:run:badKind)
    %   delete    cancel the run if it still goes and free the engine run
    %
    % Events
    %   NewData   a poll copied new rows
    %   Finished  the run stopped (done, cancelled or failed)
    %
    % Deleting the object (clear, delete, or the last reference going away)
    % cancels a running engine run, waits for its worker and frees it, so a
    % run never outlives the object. Only the MATLAB thread touches the
    % object; the engine thread never calls MATLAB.
    %
    % Errors
    %   phasecont:run:badOption   Plot, which draws while a blocking call
    %                             runs, cannot be used with a Run
    % Every other error is the identifier phasecont.continuation raises for
    % the same problem (phasecont:model:badOption, phasecont:engine:*, ...). An
    % engine error is raised by the poll that sees it and again by every later
    % call.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (SetAccess = private)
        Kind (1,1) string = "continuation"
        State (1,1) string = "running"
        Points (1,1) double = 0
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
    end

    % The engine run belongs to the session that started it: a run read
    % from a MAT-file keeps its results and none of the live parts.
    properties (Hidden, Transient, SetAccess = private)
        % The id of the engine run, 0 once it is freed.
        EngineId (1,1) uint64 = uint64(0)
    end

    properties (Hidden, SetAccess = private)
        % The branches of the finished run.
        Branches = []
        % The arguments of phasecont.continuation, kept for a caller that
        % wants to repeat the call.
        Call (1,:) cell = cell(1, 0)
    end

    properties (Hidden)
        % The most seconds one poll spends copying rows from the engine (Inf
        % copies all of them). The Studio sets a finite value so that a timer
        % tick takes a short time however fast the run goes; the run is then
        % reported as running until every row is copied, and the result is
        % the same.
        PullBudget (1,1) double = Inf
    end

    properties (Access = private, Transient)
        Job (1,1) struct = struct()
        Engine = []
        Rows = []
    end

    properties (Access = private)
        Last = []
        Failure = []
        Polls (1,1) double = 0
        Cancelled (1,1) logical = false
        % How a row of the run is drawn: [x row, y row, y row is a variable
        % maximum (cycle) or a state, state count, orbit base points].
        Layout (1,1) struct = struct()
        % The joined rows of the run once it has stopped.
        Final = cell(1, 0)
    end

    events
        NewData
        Finished
    end

    methods (Static)
        function r = continuation(m, start, varargin)
            % R = phasecont.Run.continuation(M, START, Name = Value, ...)
            % starts phasecont.continuation(M, START, ...) without waiting.
            arguments
                m (1,1) phasecont.Model
                start
            end
            arguments (Repeating)
                varargin
            end
            names = varargin(1:2:end);
            % A value given by its place is for continuation to refuse.
            names = string(names(cellfun(@(x) ischar(x) || isStringScalar(x), names)));
            % The options of continuation take any beginning of a name.
            if any(ismember(lower(names), ["pl" "plo" "plot"]))
                error("phasecont:run:badOption", ...
                    "Plot cannot be used with phasecont.Run. Plot the Branch " + ...
                    "that result returns.");
            end
            r = phasecont.Run();
            try
                r.begin(m, start, varargin);
            catch err
                delete(r);
                rethrow(err);
            end
        end

        function r = ensemble(m, x0, p, tspan, varargin)
            % R = phasecont.Run.ensemble(M, X0, P, TSPAN, Name = Value, ...)
            % starts phasecont.ensemble(M, X0, P, TSPAN, ...) without
            % waiting. result returns the phasecont.EnsembleResult that the
            % blocking call returns, bit for bit. While the run goes, poll
            % gives only the state: the engine reports no progress of an
            % ensemble, so Points stays 0. A cancelled ensemble has no
            % result (result returns []).
            arguments
                m (1,1) phasecont.Model
                x0
                p
                tspan
            end
            arguments (Repeating)
                varargin
            end
            r = phasecont.Run();
            try
                r.beginEnsemble(m, x0, p, tspan, varargin);
            catch err
                delete(r);
                rethrow(err);
            end
        end
    end

    methods
        function st = poll(r)
            % ST = poll(R) copies the rows that arrived since the last poll.
            % ST has the fields State, Points and Branches (the number of
            % branches so far). For an ensemble Points and Branches are 0.
            r.requireLive();
            if r.State ~= "running"
                r.rethrowFailure();
                st = r.summary();
                return
            end
            if r.Kind == "ensemble"
                st = r.pollEnsemble();
                return
            end
            try
                s = r.Engine.poll();
                before = r.Points;
                r.Rows.pull(r.Engine, s, r.PullBudget);
                r.Last = s;
                r.Points = 0;
                if ~isempty(s.branches)
                    r.Points = sum([s.branches.points]);
                end
                if s.state == "running" || ~r.Rows.drained(s)
                    r.Polls = r.Polls + 1;
                else
                    out = r.Rows.collect(r.Engine, s);
                    r.Final = out.Points;
                    r.release();
                    r.Branches = r.Job.Finish(out);
                    if s.state == "cancelled"
                        r.State = "cancelled";
                    else
                        r.State = "done";
                    end
                end
            catch err
                r.fail(err);
                notify(r, "Finished");
                r.rethrowFailure();
            end
            if r.Points > before
                notify(r, "NewData");
            end
            if r.State ~= "running"
                notify(r, "Finished");
            end
            st = r.summary();
        end

        function tf = isDone(r)
            % TF = isDone(R) polls once and is true when the run has stopped.
            r.poll();
            tf = r.State ~= "running";
        end

        function tf = wait(r, seconds)
            % TF = wait(R, SECONDS) polls until the run stops or SECONDS pass
            % (default Inf). TF is true when the run has stopped.
            arguments
                r (1,1) phasecont.Run
                seconds (1,1) double {mustBeNonnegative} = Inf
            end
            t0 = tic;
            while ~r.isDone()
                if toc(t0) >= seconds
                    break
                end
                pause(phasecont.internal.pollDelay(max(r.Polls, 1)));
            end
            tf = r.State ~= "running";
        end

        function cancel(r)
            % cancel(R) asks the engine to stop. Nothing changes in the
            % object until a poll sees the worker stopped. Cancelling a
            % finished run does nothing.
            r.requireLive();
            if r.State ~= "running" || r.Cancelled
                return
            end
            r.Cancelled = true;
            r.Engine.cancel();
        end

        function br = result(r)
            % BR = result(R) waits for the end of the run and returns what the
            % blocking call returns for the same arguments. A continuation gives
            % the phasecont.Branch (a 1-by-2 array with Switch); a cancelled one
            % returns the points computed before the engine stopped. An ensemble
            % gives the phasecont.EnsembleResult, or [] after cancel.
            r.requireLive();
            r.wait();
            br = r.Branches;
        end

        function c = curve(r, var)
            % C = curve(R) is the part of the run copied so far, as a struct
            % array with one element per branch and the fields X and Y, the
            % column vectors that a diagram of the run draws: the free
            % parameter against the first state of the model for a branch of
            % equilibria, against the maximum of that state over the orbit
            % for a branch of cycles, and the first free parameter against the
            % second for a curve. C = curve(R, VAR) takes the state by name
            % or index, or "norm" for the Euclidean norm of the state (of
            % each base point, then the maximum, for cycles). A curve takes no
            % VAR. The run must have been polled; curve copies nothing.
            arguments
                r (1,1) phasecont.Run
                var = []
            end
            c = r.curveOf(var, []);
        end

        function delete(r)
            if ~phasecont.internal.sessionMark(r.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Cancel the run, wait for the worker and free the engine run.
            r.release();
        end
    end

    methods (Hidden)
        function c = liveCurve(r, var, idxFcn)
            % C = liveCurve(R, VAR, IDXFCN) is curve(R, VAR) with only the
            % rows that IDXFCN(N) names, an increasing column of indices
            % into the N rows copied of a branch. The live drawing of the
            % Studio uses it so that a tick does not copy the whole run.
            c = r.curveOf(var, idxFcn);
        end

        function n = assembledRows(r)
            % N = assembledRows(R) counts the rows that curve and liveCurve
            % have put together while the run went.
            n = 0;
            if ~isempty(r.Rows)
                n = r.Rows.Assembled;
            end
        end
    end

    methods (Access = private)
        function c = curveOf(r, var, idxFcn)
            % The body of curve and liveCurve; IDXFCN [] takes every row.
            r.requireLive();
            if r.Kind == "ensemble"
                error("phasecont:run:badKind", ...
                    "curve belongs to a continuation run; an ensemble has no diagram rows.");
            end
            c = struct("X", cell(1, 0), "Y", cell(1, 0));
            pts = r.livePoints(idxFcn);
            lay = r.Layout;
            isNorm = (isstring(var) || ischar(var)) && isscalar(string(var)) ...
                && lower(string(var)) == "norm";
            if lay.Curve
                if ~isempty(var)
                    error("phasecont:model:badOption", ...
                        "A curve is drawn in its parameter plane and takes no Var.");
                end
            elseif ~isNorm
                % A run saved by version 1.1.0 has no names in its layout.
                if ~isfield(lay, "Names")
                    lay.Names = r.Model.Variables;
                end
                lay.Var = phasecont.internal.variableIndex(var, lay.N, lay.Names);
            end
            for b = 1:numel(pts)
                P = pts{b};
                c(b).X = P(lay.XRow, :).';
                if lay.Curve
                    c(b).Y = P(1, :).';
                    continue
                end
                if lay.Cycle
                    % The orbit is state-major per base point: n values each.
                    nb = lay.Base;
                    orbit = reshape(P(2:1 + lay.N*nb, :), lay.N, nb, []);
                    if isNorm
                        v = squeeze(sqrt(sum(orbit .^ 2, 1)));
                    else
                        v = squeeze(orbit(lay.Var, :, :));
                    end
                    v = reshape(v, nb, []);
                    c(b).Y = max(v, [], 1).';
                else
                    if isNorm
                        v = sqrt(sum(P(2:1 + lay.N, :) .^ 2, 1));
                    else
                        v = P(1 + lay.Var, :);
                    end
                    c(b).Y = v(:);
                end
            end
        end

        function beginEnsemble(r, m, x0, p, tspan, args)
            % Check the options through phasecont.ensemble in its
            % prepare mode, which also starts the engine run.
            r.Mark = phasecont.internal.sessionMark();
            prepared = phasecont.internal.prepareEnsemble();
            phasecont.internal.prepareEnsemble(true);
            restore = onCleanup(@() phasecont.internal.prepareEnsemble(prepared));
            job = phasecont.ensemble(m, x0, p, tspan, args{:});
            clear restore
            r.Kind = "ensemble";
            r.Job = job;
            r.Call = [{m, x0, p, tspan}, args];
            r.Model = m;
            r.Engine = job.Ens;
            r.EngineId = r.Engine.Id;
        end

        function st = pollEnsemble(r)
            % One poll of an ensemble: the state, and on the end of a done
            % run the EnsembleResult, copied before the engine run is freed.
            try
                s = r.Engine.poll();
                r.Last = struct("branches", []);
                if s.state ~= "running"
                    if s.state == "done"
                        r.Branches = r.Job.Finish(s);
                        r.State = "done";
                    else
                        r.State = "cancelled";
                    end
                    r.release();
                end
            catch err
                % With Backend = "auto" a device that cannot compile the
                % model is replaced by the next one, unless the run was
                % cancelled.
                next = [];
                if ~r.Cancelled
                    try
                        next = r.Job.Next(err);
                    catch err2
                        err = err2;
                    end
                end
                if isempty(next)
                    r.fail(err);
                    notify(r, "Finished");
                    r.rethrowFailure();
                end
                r.release();
                r.Job = next;
                r.Engine = next.Ens;
                r.EngineId = next.Ens.Id;
            end
            if r.State ~= "running"
                notify(r, "Finished");
            end
            st = r.summary();
        end

        function begin(r, m, start, args)
            % Check the options through phasecont.continuation in its
            % prepare-only mode, then start the engine run.
            r.Mark = phasecont.internal.sessionMark();
            prepared = phasecont.internal.prepareOnly();
            phasecont.internal.prepareOnly(true);
            restore = onCleanup(@() phasecont.internal.prepareOnly(prepared));
            job = phasecont.continuation(m, start, args{:});
            clear restore
            r.Job = job;
            r.Call = [{m, start}, args];
            r.Model = m;
            r.Layout = layoutOf(job);
            r.Engine = phasecont.internal.Run(job.Model, job.Problem, job.U0, job.P);
            r.EngineId = r.Engine.Id;
            r.Rows = phasecont.internal.RunRows(false);
        end

        function release(r)
            % Free the engine run (which cancels and waits when it goes).
            if ~isempty(r.Engine)
                e = r.Engine;
                r.Engine = [];
                r.EngineId = uint64(0);
                % delete of text would remove the file it names.
                if isa(e, "phasecont.internal.Run") || isa(e, "phasecont.internal.Ens")
                    delete(e);
                end
            end
        end

        function fail(r, err)
            % Record an engine or Finish error, after the run's own
            % explanation of it, and free the run.
            r.State = "failed";
            try
                r.Job.RunError(err);
            catch err2
                err = err2;
            end
            r.Failure = err;
            r.release();
        end

        function rethrowFailure(r)
            if r.State == "failed" && ~isempty(r.Failure)
                throw(r.Failure);
            end
        end

        function requireLive(r)
            if r.State == "running" && ~phasecont.internal.sessionMark(r.Mark)
                error("phasecont:engine:badHandle", ...
                    "This run was saved while it was going and cannot go on. " + ...
                    "Start it again with phasecont.Run.continuation or " + ...
                    "phasecont.Run.ensemble.");
            end
            r.rethrowFailure();
        end

        function st = summary(r)
            nb = 0;
            if ~isempty(r.Last)
                nb = numel(r.Last.branches);
            end
            st = struct("State", r.State, "Points", r.Points, "Branches", nb);
        end

        function pts = livePoints(r, idxFcn)
            % The rows of the run: those copied so far, or the rows of the
            % finished branches' record. With IDXFCN (see liveCurve) only
            % the columns it names.
            if r.State == "running" && ~isempty(r.Last)
                if isempty(idxFcn)
                    pts = r.Rows.joined();
                else
                    pts = r.Rows.sample(idxFcn);
                end
            elseif r.State == "running"
                pts = cell(1, 0);
            else
                pts = r.Final;
                if ~isempty(idxFcn)
                    for b = 1:numel(pts)
                        pts{b} = pts{b}(:, idxFcn(size(pts{b}, 2)));
                    end
                end
            end
        end
    end
end

function lay = layoutOf(job)
% Where the x and y of a diagram sit in a row of the run (the layouts of
% phasecont.internal.rows2branch), from the problem JSON of the job.
prob = jsondecode(job.Problem);
type = string(prob.type);
n = numel(job.Model.Variables);
lay = struct("XRow", 1, "Var", 1, "N", n, "Curve", false, "Cycle", false, "Base", 0);
% curve reads the names after the caller may have deleted the model.
lay.Names = job.Model.Variables;
isCurve = any(type == ["LP" "H" "LPC" "PD" "NS" "HOM"]);
if isfield(prob, "ntst") && isfield(prob, "ncol")
    grid = [prob.ntst prob.ncol];
else
    grid = [0 0];
end
if type == "HOM"
    lay.XRow = 3 + n*(grid(1)*grid(2) + 1) + n;
    lay.Curve = true;
elseif any(type == ["LPC" "PD" "NS"]) && grid(1) > 0
    lay.XRow = 3 + n*(grid(1)*grid(2) + 1);
    lay.Curve = true;
elseif isCurve
    lay.XRow = n + 2;
    lay.Curve = true;
elseif type == "LC"
    lay.Cycle = true;
    lay.Base = grid(1)*grid(2) + 1;
end
end
