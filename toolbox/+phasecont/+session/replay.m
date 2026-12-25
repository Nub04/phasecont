function r = replay(file, options)
%REPLAY Run every run of a session file again and compare with the file.
%   R = phasecont.session.replay(FILE) builds the model from the stored
%   source, checks its hash, runs each stored run again and compares the
%   result with the stored one. R is a 1-by-K struct array, one entry per
%   run, with the fields
%     Kind         "continuation", "simulate" or "equilibrium"
%     Type         "EP", "LC", "IVP", "ITER" and so on; "" for an equilibrium
%     Rows         struct with Stored and New, the number of points of each
%                  branch in the file and in the rerun
%     Identical    true when every number matches bit for bit and the
%                  status agrees, also the coefficients of the special
%                  points and the warnings. A value the file does not
%                  store is not compared
%     MaxRelDiff   largest |a-b|/max(1,|b|) over the finite numbers, with a
%                  the new value and b the stored one
%     LabelsMatch  the special points have the same labels and indices
%     StopMatch    every branch stopped for the same reason
%     Comparison   "values" when every number is compared, "orbits" when
%                  that failed and a run of cycles or HOM orbits was
%                  compared without its phase
%     Pass         the shapes, the NaN and Inf positions, the point counts,
%                  the labels and the stop reasons agree and MaxRelDiff is
%                  at most Tol, or the comparison without phase passes
%
%   Another platform or engine can give the orbits of a cycle or HOM run
%   with another phase and mesh. When such a run fails on values only, each
%   of its points is compared by its parameters and period within
%   max(Tol, 1e-3), by its multipliers within max(Tol, 1e-2) and by the
%   distance between the two orbits, their means and root mean squares within
%   max(Tol, 1e-3). A value below 1 is compared at the size of the stored
%   values, not as if it were of size 1. Step lengths,
%   iteration counts and test values do not count then.
%
%   R = phasecont.session.replay(FILE, Tol = 1e-8, Evaluator = "jit")
%   sets the tolerance (default 1e-8) and builds the model with another
%   evaluator than the recorded one. Without Evaluator the model gets the
%   "jit" or "fallback" the file records; a recorded "aot" is not honoured,
%   so the file alone never selects the C compiler route, and
%   phasecont.config("Codegen") decides instead. A different platform or evaluator can
%   change the last digits, and a different step sequence in an adaptive
%   run; Identical reports exact equality separately.
%
% When every number of a run matches but a coefficient of a special point
% or a warning differs, a phasecont:session:differs warning names it.
% Pass does not change.
%
% A run that was cancelled holds only the points it had then. The rerun is
% cut to them (Rows.New counts the points of the cut rerun): the stored
% points are compared with its first points, and
% the special points up to the last stored one. The last stored point of a
% branch may differ, as a cancel can cut its step short. Its state, stop
% reason and warnings do not count. A phasecont:session:cancelledRun
% warning says how many points were compared; with none it does not pass.
%
% A run that cannot be rerun gets Pass = false and a phasecont:session:runFailed
% warning, and the other runs still replay.
%
% A session with no run gives an empty R and the warning
% phasecont:session:noRuns: nothing was run again, so nothing was compared.
%
% The error phasecont:session:hashMismatch means the stored source does not
% match its stored SHA-256, and phasecont:session:badFile means the file is
% not a session file of version 1 or 2.
arguments
    file (1,1) string
    options.Tol (1,1) double {mustBePositive, mustBeFinite} = 1e-8
    options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
end
S = phasecont.internal.sessionCodec.readFile(file);
if isempty(S.Records)
    phasecont.internal.displayWarning("phasecont:session:noRuns", ...
        "The session holds no run, so nothing was replayed.");
end
m = phasecont.internal.sessionCodec.buildModel(S, options.Evaluator);
empty = struct("Kind", "", "Type", "", "Rows", struct("Stored", [], "New", []), ...
    "Identical", false, "MaxRelDiff", Inf, "LabelsMatch", false, ...
    "StopMatch", false, "Comparison", "", "Pass", false);
r = repmat(empty, 1, numel(S.Records));
for k = 1:numel(S.Records)
    rec = S.Records{k};
    try
        [r(k), differs, cancelled] = replayRun(m, rec, options.Tol);
        if cancelled ~= ""
            phasecont.internal.displayWarning("phasecont:session:cancelledRun", ...
                "Run %d (%s): %s.", k, rec.Kind, cancelled);
        end
        if ~isempty(differs)
            phasecont.internal.displayWarning("phasecont:session:differs", ...
                "Run %d (%s) gives the same numbers, but %s.", k, rec.Kind, ...
                strjoin(differs, "; "));
        end
    catch err
        % One run that cannot be rerun does not stop the others, as in
        % pc-cli. It stays at Pass = false and the reason is a warning.
        r(k).Kind = rec.Kind;
        r(k).Type = rec.Type;
        phasecont.internal.displayWarning("phasecont:session:runFailed", ...
            "Run %d (%s) could not be rerun: %s", k, rec.Kind, err.message);
    end
end
end

function [one, differs, cancelled] = replayRun(m, rec, tol)
% DIFFERS names the coefficients and warnings that differ although every
% number matches; it is empty otherwise. CANCELLED says for a cancelled run
% what was compared, else it is "".
differs = strings(0, 1);
cancelled = "";
if rec.Kind == "equilibrium"
    one = replayEquilibrium(m, rec);
    one.Pass = one.Pass && one.MaxRelDiff <= tol;
    return
end
% A thinned run that 1.0.0 saved has no thin_rule entry and was thinned
% by rule 1, which replayProblem says (SPEC 8af-2). The record is as it was.
out = phasecont.internal.runLoop(m, ...
    phasecont.internal.replayProblem(rec.Problem), rec.U0, rec.P);
c = phasecont.internal.sessionCodec.compareRun(rec, out.Points, ...
    out.Specials, out.Json, tol);
if c.Numbers && ~c.Details
    differs = c.Notes;
end
one = struct("Kind", rec.Kind, "Type", rec.Type, ...
    "Rows", struct("Stored", c.Stored, "New", cellfun(@(a) size(a, 2), c.Points)), ...
    "Identical", c.Same && c.Identical, "MaxRelDiff", c.MaxRelDiff, ...
    "LabelsMatch", c.Labels, "StopMatch", c.Stops, "Comparison", "values", ...
    "Pass", c.Same && c.Structure && c.Labels && c.Stops ...
        && c.MaxRelDiff <= tol);
if c.Cancelled
    one.Pass = one.Pass && c.Compared > 0;
    cancelled = sprintf("cancelled run: %d stored points compared", c.Compared);
    late = c.Notes(contains(c.Notes, "last stored point"));
    cancelled = strjoin([cancelled; late], "; ");
end
if ~one.Pass && c.Same && c.Structure && c.Labels && c.Stops
    % Only values differ: a run of cycles is compared without its phase.
    [applies, ok] = phasecont.internal.replayOrbits(rec, c.Points, ...
        c.Specials, tol);
    if applies
        one.Comparison = "orbits";
        one.Pass = ok && (~c.Cancelled || c.Compared > 0);
    end
end
end

function one = replayEquilibrium(m, rec)
% Run model_equilibrium again with the stored guess and options.
[u, ev] = phasecont.internal.gateway("model_equilibrium", m.Id, rec.U0, rec.P, char(rec.Problem));
stored = [rec.Result.U(:); real(rec.Result.Eigenvalues(:)); imag(rec.Result.Eigenvalues(:))];
fresh = [u(:); real(ev(:)); imag(ev(:))];
cmp = phasecont.internal.sessionCodec.compareArrays(fresh, stored);
one = struct("Kind", "equilibrium", "Type", "", ...
    "Rows", struct("Stored", 1, "New", 1), ...
    "Identical", cmp.Same && cmp.Identical, "MaxRelDiff", cmp.MaxRelDiff, ...
    "LabelsMatch", true, "StopMatch", true, "Comparison", "values", "Pass", cmp.Same);
end
