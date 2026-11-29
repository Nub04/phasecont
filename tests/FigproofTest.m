classdef FigproofTest < matlab.unittest.TestCase
    % Unit tests of the figproof package in tests/+figproof: the check
    % helpers, the instance rules, the moved-claim probe and the tie to the
    % compiled model. The tests that compile a model skip when pckern is
    % not built.

    properties
        HasEngine (1,1) logical = false
    end

    methods (TestClassSetup)
        function setup(testCase)
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.HasEngine = isfile(fullfile(f.Bin, "pckern." + mexext));
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "books", "strogatz", "figures")));
        end
    end

    methods (Static)
        function inst = toy()
            % A valid instance of x' = r x - x^3 with two Point claims. It
            % needs no engine.
            import figproof.internal.claim
            inst = struct("figure", "0.0.1", "theorems", "T1", ...
                "f", @(x, p) p(1)*x - x.^3, "J", @(x, p) p(1) - 3*x.^2, ...
                "pbase", 1, "pnames", "r", "box", [-2 2], "pbox", [0.5 1.5], ...
                "isMap", false, "claims", [], "move", "root");
            inst.claims = [ ...
                claim("root", "Point", @(pt) pt.U, 1, AbsTol = 1e-9), ...
                claim("stable", "Point", @(pt) pt.Stable, true)];
        end

        function inst = flat(figure, f, J, pbase, pnames, box, pbox)
            % An instance with one Point claim, for the tieRhs tests.
            import figproof.internal.claim
            inst = struct("figure", figure, "theorems", "T1", "f", f, "J", J, ...
                "pbase", pbase, "pnames", pnames, "box", box, "pbox", pbox, ...
                "isMap", false, ...
                "claims", claim("x", "Point", @(pt) pt.U, 0, AbsTol = 1e-9), ...
                "move", "x");
        end
    end

    methods (Test)
        function checkAgreesWithVerifyEqual(testCase)
            cases = { ...
                {1 + 1e-10, 1, 1e-9, NaN}, {1 + 1e-8, 1, 1e-9, NaN}, ...
                {100 + 1e-6, 100, NaN, 1e-7}, {100 + 1e-4, 100, NaN, 1e-7}, ...
                {[1 2 3] + 1e-7, [1 2 3], 1e-9, 1e-6}, {[1 2 3] + 1e-5, [1 2 3], 1e-9, 1e-6}, ...
                {1, 1, NaN, NaN}, {1 + eps, 1, NaN, NaN}, {true, true, NaN, NaN}, ...
                {[1 2], [1 2 3], 1e-3, NaN}, {"a", "a", NaN, NaN}, {"a", "b", NaN, NaN}};
            for k = 1:numel(cases)
                [a, e, absTol, relTol] = cases{k}{:};
                rec = figproof.internal.RecordingCase;
                figproof.internal.check(rec, a, e, AbsTol = absTol, RelTol = relTol, ...
                    Label = "case " + k);
                testCase.verifyEqual(isempty(rec.Failures), ...
                    verifyEqualPasses(a, e, absTol, relTol), ...
                    "check and verifyEqual disagree on case " + k);
            end
        end

        function boundFailsOnEmptyNanEqualOrOver(testCase)
            vals = {[], [1 NaN], [0.1 0.2], [0.1 0.6], 0.5};
            want = [false false true false false];
            for k = 1:numel(vals)
                rec = figproof.internal.RecordingCase;
                figproof.internal.bound(rec, vals{k}, 0.5, Label = "case " + k);
                testCase.verifyEqual(isempty(rec.Failures), want(k), "case " + k);
            end
        end

        function claimsPicksByGroupAndLabel(testCase)
            inst = FigproofTest.toy();
            pt = struct("U", 1, "Stable", false);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(startsWith(rec.Failures(1), "0.0.1 stable"));
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point", Only = "root");
            testCase.verifyEmpty(rec.Failures);
        end

        function claimsRaisesOnAnEmptyPick(testCase)
            inst = FigproofTest.toy();
            testCase.verifyError(@() figproof.claims(figproof.internal.RecordingCase, ...
                inst, struct(), "Branch"), "figproof:badInstance");
            testCase.verifyError(@() figproof.claims(figproof.internal.RecordingCase, ...
                inst, struct(), "Point", Only = "absent"), "figproof:badInstance");
        end

        function claimsRecordsAThrowOnceAndGoesOn(testCase)
            inst = FigproofTest.toy();
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, struct("Stable", true), "Point");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(contains(rec.Failures(1), " threw "));
        end

        function claimsFailsOnEmptyOrNanActual(testCase)
            inst = FigproofTest.toy();
            for u = {[], NaN}
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, inst, struct("U", u{1}, "Stable", true), "Point", ...
                    Only = "root");
                testCase.verifyNumElements(rec.Failures, 1);
                testCase.verifyTrue(contains(rec.Failures(1), "empty or NaN"));
            end
        end

        function moveClaimRefusesWhatItCannotShift(testCase)
            import figproof.internal.claim
            inst = FigproofTest.toy();
            bad = { ...
                claim("root", "Point", @(pt) pt.U, 1, Kind = "bound"), ...
                claim("root", "Point", @(pt) pt.U, 1), ...
                claim("root", "Point", @(pt) pt.U, 1, AbsTol = 1e-9, RelTol = 0.8), ...
                claim("root", "Point", @(pt) pt.U, true, AbsTol = 1e-9), ...
                claim("root", "Point", @(pt) pt.U, @(pt) true, AbsTol = 1e-9)};
            pt = struct("U", 1, "Stable", true);
            for k = 1:numel(bad)
                inst.claims(1) = bad{k};
                if k < numel(bad)
                    testCase.verifyError(@() figproof.internal.moveClaim(inst, "root"), ...
                        "figproof:badInstance", "case " + k);
                else
                    moved = figproof.internal.moveClaim(inst, "root");
                    rec = figproof.internal.RecordingCase;
                    figproof.claims(rec, moved, pt, "Point", Only = "root");
                    testCase.verifyTrue(contains(rec.Failures(1), "figproof:badInstance"), ...
                        "a handle with a logical value must fail when it runs");
                end
            end
            testCase.verifyError(@() figproof.internal.moveClaim(FigproofTest.toy(), "absent"), ...
                "figproof:badInstance");
        end

        function moveClaimMakesAPassingClaimFail(testCase)
            import figproof.internal.claim
            inst = FigproofTest.toy();
            pt = struct("U", 1, "Stable", true);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point");
            testCase.verifyEmpty(rec.Failures);
            moved = figproof.internal.moveClaim(inst, "root");
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, moved, pt, "Point", Only = "root");
            testCase.verifyNumElements(rec.Failures, 1);
            inst.claims(1) = claim("root", "Point", @(pt) pt.U, @(pt) 2*pt.U - 1, ...
                AbsTol = 1e-9, RelTol = 1e-6);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point", Only = "root");
            testCase.verifyEmpty(rec.Failures);
            moved = figproof.internal.moveClaim(inst, "root");
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, moved, pt, "Point", Only = "root");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyFalse(any(contains(rec.Failures, " threw ")));
        end

        function validateInstanceRejectsEachBadField(testCase)
            good = FigproofTest.toy();
            figproof.internal.validateInstance(good);
            extra = good; extra.extra = 1;
            noKind = good; noKind.claims = rmfield(good.claims, "Kind");
            bad = { ...
                rmfield(good, "move"), extra, ...
                setField(good, "figure", 226), setField(good, "theorems", "T8"), ...
                setField(good, "theorems", strings(1, 0)), setField(good, "f", 1), ...
                setField(good, "J", "J"), setField(good, "pbase", [1; 2]), ...
                setField(good, "pnames", 'r'), setField(good, "box", [2 -2]), ...
                setField(good, "box", [-2 0 2]), setField(good, "pbox", zeros(0, 2)), ...
                setField(good, "pbox", [1.5 0.5]), setField(good, "isMap", 0), ...
                setField(good, "claims", struct([])), setClaim(good, 2, "Label", "root"), ...
                setClaim(good, 1, "Group", "Pointz"), noKind, ...
                setField(good, "move", "absent"), setField(good, "move", "stable")};
            for k = 1:numel(bad)
                testCase.verifyError(@() figproof.internal.validateInstance(bad{k}), ...
                    "figproof:badInstance", "mutation " + k);
            end
        end

        function aParameterlessInstanceIsValid(testCase)
            inst = FigproofTest.flat("0.0.2", @(x, p) x - cos(x), @(x, p) 1 + sin(x), ...
                zeros(0, 1), strings(1, 0), [-2 2], zeros(0, 2));
            figproof.internal.validateInstance(inst);
            testCase.verifySize(figproof.internal.rowParams(inst, [], []), [0 1]);
            toy = FigproofTest.toy();
            testCase.verifyEqual(figproof.internal.rowParams(toy, 1, 1.25), 1.25);
            two = toy; two.pbase = [1; 2]; two.pnames = ["r" "s"]; two.pbox = [0 1; 1 3];
            testCase.verifyEqual(figproof.internal.rowParams(two, 2, 0.3), [1; 0.3]);
            testCase.verifyEqual(figproof.internal.rowParams(two, [], []), [1; 2]);
            testCase.verifyError(@() figproof.internal.rowParams(two, [1 2], 0.3), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.rowParams(two, [1 1], [3 4]), ...
                "figproof:badInstance");
        end

        function recordingCaseKeepsOnlyFailures(testCase)
            rec = figproof.internal.RecordingCase;
            rec.verifyTrue(true, "a");
            rec.verifyTrue(false, "b");
            rec.verifyTrue(1, "c");
            rec.verifyTrue([true true], "d");
            rec.verifyTrue(false, ["e" "f"]);
            testCase.verifyEqual(rec.Failures, ["b" "c" "d" "e f"]);
        end

        function contextCasePrefixesTheDiagnostic(testCase)
            rec = figproof.internal.RecordingCase;
            ctx = figproof.internal.ContextCase(rec, "T1 cosine_flow row 1 draw 3");
            ctx.verifyTrue(true, "a");
            ctx.verifyTrue(false, "b");
            testCase.verifyEqual(rec.Failures, "T1 cosine_flow row 1 draw 3: b");
        end

        function claimRejectsAnUnknownGroupOrKind(testCase)
            testCase.verifyError(@() figproof.internal.claim("a", "Pointz", @(o) 1, 1), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("a", "Point", @(o) 1, 1, ...
                Kind = "maybe"), "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("a", "Point", 1, 1), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("", "Point", @(o) 1, 1), ...
                "figproof:badInstance");
            c = figproof.internal.claim("a", "Point", @(o) 1, 1);
            testCase.verifyEqual(string(fieldnames(c))', ...
                ["Label" "Group" "Actual" "Expected" "AbsTol" "RelTol" "Kind"]);
        end

        function countedSolveCatchesOnlyNumeric(testCase)
            [ok, value, id] = figproof.internal.countedSolve(@() 42);
            testCase.verifyEqual({ok, value, id}, {true, 42, ""});
            [ok, value, id] = figproof.internal.countedSolve( ...
                @() boom('phasecont:engine:numeric'));
            testCase.verifyEqual({ok, value, id}, {false, [], "phasecont:engine:numeric"});
            testCase.verifyError(@() figproof.internal.countedSolve( ...
                @() boom('phasecont:model:badOption')), "phasecont:model:badOption");
        end

        function hiddenLeavesNoFigure(testCase)
            before = numel(findall(groot, "Type", "figure"));
            out = figproof.internal.hidden(@(ax) class(ax));
            testCase.verifyEqual(out, 'matlab.graphics.axis.Axes');
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
            testCase.verifyError(@() figproof.internal.hidden(@(ax) boom('x:y')), 'x:y');
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
        end

        function iterateMapComposesTheJacobian(testCase)
            inst = FigproofTest.toy();
            inst.isMap = true;
            inst.f = @(x, p) p(1)*x.*(1 - x);
            inst.J = @(x, p) p(1)*(1 - 2*x);
            r = 3.2; x0 = 0.3;
            [x2, J2] = figproof.internal.iterateMap(inst, x0, r, 2);
            x1 = r*x0*(1 - x0);
            testCase.verifyEqual(x2, r*x1*(1 - x1), AbsTol = 1e-15);
            testCase.verifyEqual(J2, r^2*(1 - 2*x0)*(1 - 2*x1), AbsTol = 1e-14);
            testCase.verifyError(@() figproof.internal.iterateMap(FigproofTest.toy(), x0, r, 2), ...
                "figproof:badInstance");
        end

        function tieRhsPassesAndCatchesAWrongF(testCase)
            % A NaN in one entry of a two-dimensional f or J must fail the
            % tie. The model is a struct stand-in, so this part needs no
            % engine.
            sm = struct("rhs", @(u, p) [p(1)*u(1); -u(2)], "Parameters", "a");
            g = @(x, p) [p(1)*x(1); -x(2)];
            G = @(x, p) [p(1) 0; 0 -1];
            plane = {1, "a", [-1 1; -1 1], [0.5 1.5]};
            figproof.tieRhs(testCase, FigproofTest.flat("0.0.15", g, G, plane{:}), sm);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.15", @(x, p) [NaN; -x(2)], G, plane{:}), sm);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieJ]")));
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.15", g, @(x, p) [NaN 0; 0 -1], plane{:}), sm);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieJ]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieF]")));
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("imperfect.ode");
            f = @(x, p) p(1) + p(2)*x - x.^3;
            J = @(x, p) p(2) - 3*x.^2;
            args = {[0; 1], ["h" "r"], [-2 2], [-1 1; -0.5 1.5]};
            inst = FigproofTest.flat("0.0.3", f, J, args{:});
            figproof.tieRhs(testCase, inst, m);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.3", @(x, p) f(x, p) + 1e-6*x, J, args{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieJ]")));
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.3", f, @(x, p) J(x, p) + 1e-4, args{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieJ]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieF]")));
            swapped = inst; swapped.pnames = ["r" "h"];
            testCase.verifyError(@() figproof.tieRhs(rec, swapped, m), "figproof:badInstance");
        end

        function tieRhsHandlesAModelWithoutParameters(testCase)
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_flow.ode");
            none = {zeros(0, 1), strings(1, 0), [-2 2], zeros(0, 2)};
            inst = FigproofTest.flat("0.0.4", @(x, p) x - cos(x), @(x, p) 1 + sin(x), none{:});
            figproof.tieRhs(testCase, inst, m);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.4", @(x, p) x - cos(x) + 1e-6, ...
                @(x, p) 1 + sin(x), none{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
        end

        function everyInstanceTiesToItsModel(testCase)
            % Each done row of the manifest has an instance, built from the
            % row's values, whose f and J match the row's compiled model.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            root = fileparts(fileparts(mfilename("fullpath")));
            rows = jsondecode(fileread(fullfile(root, "books", "strogatz", "manifest.json")));
            if isstruct(rows)
                rows = num2cell(rows);
            end
            done = 0;
            for k = 1:numel(rows)
                row = rows{k};
                if string(row.state) ~= "done"
                    continue
                end
                inst = feval(char("figproof.inst." + string(row.script)), row.values);
                testCase.verifyEqual(inst.figure, string(row.figure));
                figproof.tieRhs(testCase, inst, strogatzModel(string(row.model)));
                done = done + 1;
            end
            testCase.verifyEqual(done, 12, "The manifest has twelve done rows");
        end
    end
end

function s = setField(s, name, value)
s.(name) = value;
end

function s = setClaim(s, k, name, value)
s.claims(k).(name) = value;
end

function ok = verifyEqualPasses(a, e, absTol, relTol)
% The pass or fail decision of verifyEqual(a, e) with the AbsTol and RelTol
% that are not NaN. verifyEqual applies IsEqualTo with these tolerances and
% passes when either one is met. A running test cannot make a second
% TestCase with forInteractiveUse, so the test asks the constraint directly.
import matlab.unittest.constraints.IsEqualTo
import matlab.unittest.constraints.AbsoluteTolerance
import matlab.unittest.constraints.RelativeTolerance
tols = {};
if ~isnan(absTol), tols{end + 1} = AbsoluteTolerance(absTol); end
if ~isnan(relTol), tols{end + 1} = RelativeTolerance(relTol); end
if isempty(tols)
    ok = IsEqualTo(e).satisfiedBy(a);
elseif isscalar(tols)
    ok = IsEqualTo(e, "Within", tols{1}).satisfiedBy(a);
else
    ok = IsEqualTo(e, "Within", tols{1} | tols{2}).satisfiedBy(a);
end
end

function v = boom(id) %#ok<STOUT>
% Raise ID from a function with one output. An anonymous function that
% calls error directly raises MATLAB:maxlhs instead when a caller asks for
% a value, as countedSolve and hidden do.
error(id, "boom");
end
