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
            testCase.verifyEqual(done, 27, "The manifest has twenty-seven done rows");
        end

        function eigGapPairsUpToOrder(testCase)
            g = @figproof.internal.eigGap;
            testCase.verifyEqual(g([1; 2], [2; 1]), 0);
            testCase.verifyEqual(g([1; 2], [1; 3]), 1);
            testCase.verifyEqual(g([1; 2], [1; 2; 3]), Inf);
            testCase.verifyEqual(g([], []), Inf);
            testCase.verifyTrue(isnan(g([1; NaN], [1; 2])));
            testCase.verifyEqual(g([1i; -1i], [-1i; 1i]), 0);
        end

        function fixedParamsCatchesADriftedParameter(testCase)
            inst = dampedInstance();
            rec = figproof.internal.RecordingCase;
            figproof.internal.fixedParams(rec, inst, dampedBranch(), Label = "branch");
            figproof.internal.fixedParams(rec, inst, dampedPoint(), Label = "point");
            testCase.verifyEmpty(rec.Failures);
            bad = {setField(dampedBranch(), "Specials", struct("P", {[1.2; -1]})), ...
                setField(dampedBranch(), "P", 1), ...
                setField(dampedBranch(), "P", zeros(0, 1)), ...
                setField(dampedPoint(), "P", [1; -2.9])};
            for k = 1:numel(bad)
                rec = figproof.internal.RecordingCase;
                figproof.internal.fixedParams(rec, inst, bad{k}, Label = "bad " + k);
                testCase.verifyNumElements(rec.Failures, 1, "bad case " + k);
            end
        end

        function equilibrium1dPassesAndCatchesAWrongPoint(testCase)
            inst = FigproofTest.toy();
            good = struct("U", 1, "P", 1, "Eigenvalues", -2, "Stable", true);
            rec = figproof.internal.RecordingCase;
            figproof.equilibrium1d(rec, inst, good, Group = "Point");
            testCase.verifyEmpty(rec.Failures);
            cases = {setField(good, "U", 1.1), "0.0.1 T1 f = 0"; ...
                setField(good, "Stable", false), "T1 stability"; ...
                setField(good, "Eigenvalues", 2), "T1 eigenvalue [tol eig]"; ...
                setField(good, "P", 1.5), "T1 parameters"; ...
                setField(good, "U", 2.5), "T1 in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.equilibrium1d(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A well-formed point at the other stable root x = -1 passes every
            % step and fails only the root claim, so the claims call is live.
            other = struct("U", -1, "P", 1, "Eigenvalues", -2, "Stable", true);
            rec = figproof.internal.RecordingCase;
            figproof.equilibrium1d(rec, inst, other, Group = "Point");
            testCase.verifyNumElements(rec.Failures, 1, "x = -1");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.1 root")), "x = -1");
            % x' = x^3 has f'(0) = 0: only the f' nonzero step fails.
            cubic = inst;
            cubic.f = @(x, p) x.^3;
            cubic.J = @(x, p) 3*x.^2;
            flat0 = struct("U", 0, "P", 1, "Eigenvalues", 0, "Stable", false);
            rec = figproof.internal.RecordingCase;
            figproof.equilibrium1d(rec, cubic, flat0);
            testCase.verifyNumElements(rec.Failures, 1, "f'(0) = 0");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.1 T1 f' nonzero")), "f'(0) = 0");
        end

        function linearTypePassesAndCatchesAWrongType(testCase)
            inst = dampedInstance();
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, dampedBranch(), Group = "Branch");
            figproof.linearType(rec, inst, dampedPoint());
            testCase.verifyEmpty(rec.Failures);
            br = dampedBranch();
            tbl = br.classify();
            tbl.Type(2) = "stable spiral";
            wrongType = setField(br, "classify", @() tbl);
            tbl = br.classify();
            tbl.T(1) = 0;
            wrongT = setField(br, "classify", @() tbl);
            wrongEig = br;
            wrongEig.Eigenvalues(3, :) = [0 0];
            far = br;
            far.U(2, :) = [3 0];
            cases = {wrongType, "T2 type"; wrongT, "T2 T and D"; ...
                wrongEig, "T2 eigenvalues"; setField(br, "P", [1.1; -3]), "T2 parameters"; ...
                far, "T2 in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.linearType(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A row at c = 2 has tau^2 - 4 Delta = 0, so it lies in the skip band:
            % a FAIL by default, allowed with AllowSkip = true (ruling 30).
            edge = dampedBranch();
            tbl = edge.classify();
            tbl = [tbl; table(2, -2, 1, "stable spiral", VariableNames = tbl.Properties.VariableNames)];
            edge.Alpha = tbl.Alpha; edge.U = zeros(5, 2);
            edge.Eigenvalues = [edge.Eigenvalues; eig([0 1; -1 -2]).'];
            edge.classify = @() tbl;
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, edge);
            testCase.verifyTrue(any(contains(rec.Failures, "T2 type")), "skip without AllowSkip");
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, edge, AllowSkip = true);
            testCase.verifyEmpty(rec.Failures);
            % Each case below breaks one thing and expects exactly one failure.
            % Three rows of the branch: the rows claim (4) fails, so the claims
            % call is live.
            three = dampedBranch();
            tbl = three.classify();
            tbl3 = tbl(1:3, :);
            three.Alpha = three.Alpha(1:3); three.U = zeros(3, 2);
            three.Eigenvalues = three.Eigenvalues(1:3, :);
            three.classify = @() tbl3;
            % Row 2 off the equilibrium: f = [0; -0.3] there.
            offEq = dampedBranch();
            offEq.U(2, :) = [0.3 0];
            % The point with D = 2 against det J = 1.
            wrongD = setField(dampedPoint(), "classify", ...
                @() struct("T", 3, "D", 2, "Type", "unstable node"));
            % One row at c = 2, in the skip band: AllowSkip cannot pass a branch
            % with no row left to check.
            one = dampedBranch();
            tbl1 = table(2, -2, 1, "stable spiral", VariableNames = ["Alpha" "T" "D" "Type"]);
            one.Alpha = 2; one.U = zeros(1, 2);
            one.Eigenvalues = eig([0 1; -1 -2]).';
            one.classify = @() tbl1;
            cases = {three, "Branch", false, "0.0.5 rows"; ...
                offEq, "", false, "0.0.5 T2 f = 0"; ...
                wrongD, "", false, "0.0.5 T2 T and D"; ...
                one, "", true, "0.0.5 T2 type"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.linearType(rec, inst, cases{k, 1}, Group = cases{k, 2}, ...
                    AllowSkip = cases{k, 3});
                testCase.verifyNumElements(rec.Failures, 1, cases{k, 4});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 4})), cases{k, 4});
            end
            % k = -1 makes the origin a saddle (det J = -1): the right type
            % passes and a wrong one fails.
            sad = dampedInstance();
            sad.pbase = [-1; -3]; sad.pbox(1, :) = [-2 2];
            saddle = struct("U", [0; 0], "P", [-1; -3], "Eigenvalues", eig([0 1; 1 3]), ...
                "classify", @() struct("T", 3, "D", -1, "Type", "saddle"));
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, sad, saddle);
            testCase.verifyEmpty(rec.Failures);
            notSaddle = setField(saddle, "classify", ...
                @() struct("T", 3, "D", -1, "Type", "unstable node"));
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, sad, notSaddle);
            testCase.verifyNumElements(rec.Failures, 1, "saddle typed as a node");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.5 T2 type")), "saddle typed as a node");
            % A NaN in f, in T or in D must fail its bound: max drops NaN
            % unless told not to.
            nanRow = dampedBranch();
            nanRow.U(2, :) = [NaN 0];
            nanT = setField(dampedPoint(), "classify", ...
                @() struct("T", NaN, "D", 1, "Type", "unstable node"));
            nanD = dampedBranch();
            tblD = nanD.classify();
            tblD.D(3) = NaN;
            nanD.classify = @() tblD;
            % The NaN row also fails the tie box.
            cases = {nanRow, 2, "0.0.5 T2 f = 0"; nanT, 1, "0.0.5 T2 T and D"; ...
                nanD, 1, "0.0.5 T2 T and D"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.linearType(rec, inst, cases{k, 1});
                testCase.verifyNumElements(rec.Failures, cases{k, 2}, cases{k, 3});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 3})), cases{k, 3});
            end
        end

        function equilibriaPassesAndCatchesAWrongPoint(testCase)
            inst = logisticInstance();
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, inst, twoPoints(), Group = "Points");
            testCase.verifyEmpty(rec.Failures);
            flipped = twoPoints(); flipped{1}.Stable = true;
            moved = twoPoints(); moved{2}.U = [1.1; 0];
            wrongEig = twoPoints(); wrongEig{2}.Eigenvalues = [-1; -2];
            drifted = twoPoints(); drifted{1}.P = 0;
            far = twoPoints(); far{2}.U = [3; 0];
            cases = {flipped, "T3 stability"; moved, "T3 f = 0"; ...
                wrongEig, "T3 eigenvalues"; drifted, "T3 parameters 1"; ...
                far, "T3 in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.equilibria(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A third point (a copy of the node) is well formed: only the count
            % claim fails, so the claims call is live.
            pts = twoPoints();
            three = [pts pts(2)];
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, inst, three, Group = "Points");
            testCase.verifyNumElements(rec.Failures, 1, "three points");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.6 count")), "three points");
            % x' = x^2 has a zero eigenvalue at the origin. Stable = false agrees
            % with all(real(lambda) < 0), so only the skip term can fail it.
            degenerate = inst;
            degenerate.f = @(x, p) [x(1).^2; -x(2)];
            degenerate.J = @(x, p) [2*x(1) 0; 0 -1];
            zeroEig = {struct("U", [0; 0], "P", zeros(0, 1), "Eigenvalues", [0; -1], ...
                "Stable", false)};
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, degenerate, zeroEig);
            testCase.verifyNumElements(rec.Failures, 1, "zero eigenvalue");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.6 T3 stability")), "zero eigenvalue");
            % An empty list has nothing to bound, so both bounds fail.
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, inst, {});
            testCase.verifyNumElements(rec.Failures, 2, "empty list");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.6 T3 f = 0")), "empty list f");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.6 T3 eigenvalues")), "empty list eig");
            % A NaN in the state must fail the f bound. J does not depend on
            % x(2), so the eigenvalues still match.
            nanPt = twoPoints(); nanPt{1}.U = [0; NaN];
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, inst, nanPt);
            testCase.verifyNumElements(rec.Failures, 2, "NaN state");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.6 T3 f = 0")), "NaN state");
        end

        function trajectoryPassesAndCatchesABadForm(testCase)
            inst = decayInstance();
            rec = figproof.internal.RecordingCase;
            figproof.trajectory(rec, inst, decayTrajectory(), Group = "Trajectory");
            testCase.verifyEmpty(rec.Failures);
            tied = decayTrajectory(); tied.T(3) = tied.T(2);
            gap = decayTrajectory(); gap.X(5) = NaN;
            wide = decayTrajectory(); wide.X = [wide.X wide.X];
            drifted = decayTrajectory(); drifted.P = 1.5;
            shifted = decayTrajectory(); shifted.T = shifted.T + 0.5;
            far = decayTrajectory(); far.X(1) = 3;
            cases = {tied, "T4 time increases"; gap, "T4 finite"; ...
                wide, "T4 state size"; drifted, "T4 parameters 1"; ...
                shifted, "T4 starts at time 0"; far, "T4 in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.trajectory(rec, inst, cases{k, 1}, Group = "Trajectory");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A well-formed trajectory 10% off the exact solution passes every
            % form check and fails only the ode45 claim.
            scaled = decayTrajectory(); scaled.X = 1.1*scaled.X;
            rec = figproof.internal.RecordingCase;
            figproof.trajectory(rec, inst, scaled, Group = "Trajectory");
            testCase.verifyNumElements(rec.Failures, 1, "scaled");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.7 ode45 end")), "scaled");
        end

        function trajectoryNeedsAnOde45Claim(testCase)
            rec = figproof.internal.RecordingCase;
            renamed = setClaim(decayInstance(), 1, "Label", "decay end");
            renamed.move = "decay end";
            testCase.verifyError(@() figproof.trajectory(rec, renamed, decayTrajectory(), ...
                Group = "Trajectory"), "figproof:badInstance");
            testCase.verifyError(@() figproof.trajectory(rec, decayInstance(), ...
                decayTrajectory()), "figproof:badInstance");
            testCase.verifyEmpty(rec.Failures);
        end

        function flowVerifiersRefuseAMap(testCase)
            inst = FigproofTest.toy();
            inst.isMap = true;
            rec = figproof.internal.RecordingCase;
            verifiers = {@figproof.equilibrium1d, @figproof.linearType, ...
                @figproof.equilibria, @figproof.trajectory, @figproof.closedForm, ...
                @figproof.tieField};
            for k = 1:numel(verifiers)
                v = verifiers{k};
                testCase.verifyError(@() v(rec, inst, struct()), "figproof:badInstance", ...
                    func2str(v));
            end
        end

        function closedFormPassesAndCatchesABadForm(testCase)
            inst = closedInstance();
            rec = figproof.internal.RecordingCase;
            figproof.closedForm(rec, inst, decayTrajectory(), Group = "Trajectory");
            testCase.verifyEmpty(rec.Failures);
            tied = decayTrajectory(); tied.T(3) = tied.T(2);
            gap = decayTrajectory(); gap.X(5) = NaN;
            wide = decayTrajectory(); wide.X = [wide.X wide.X];
            drifted = decayTrajectory(); drifted.P = 1.5;
            shifted = decayTrajectory(); shifted.T = shifted.T + 0.5;
            far = decayTrajectory(); far.X(1) = 3;
            cases = {tied, "T4 time increases"; gap, "T4 finite"; ...
                wide, "T4 state size"; drifted, "T4 parameters 1"; ...
                shifted, "T4 starts at time 0"; far, "T4 in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.closedForm(rec, inst, cases{k, 1}, Group = "Trajectory");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % Each of these is well formed and fails exactly one claim: a
            % faster decay fails the closed form, a trajectory scaled as a
            % whole keeps the closed form through its own first sample and
            % fails the start, and a shorter one fails the end time.
            fast = decayTrajectory(); fast.X = exp(-1.1*fast.T);
            scaled = decayTrajectory(); scaled.X = 1.1*scaled.X;
            short = decayTrajectory(); short.T = short.T(1:end-1); short.X = short.X(1:end-1);
            cases = {fast, "0.0.18 closed form"; scaled, "0.0.18 starts"; ...
                short, "0.0.18 end time"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.closedForm(rec, inst, cases{k, 1}, Group = "Trajectory");
                testCase.verifyNumElements(rec.Failures, 1, cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function closedGapMeasuresTheScaledGap(testCase)
            sol = @(t, x0, p) x0.*exp(-p(1)*t);
            tr = decayTrajectory();
            testCase.verifyEqual(figproof.internal.closedGap(tr, sol), 0);
            off = tr; off.X(end) = off.X(end) + 0.1;
            % The gap at the last sample is 0.1/(1 + exp(-1)).
            testCase.verifyEqual(figproof.internal.closedGap({tr, off}, sol), ...
                0.1/(1 + exp(-1)), AbsTol = 1e-15);
            testCase.verifyEqual(figproof.internal.closedGap([tr tr], sol), 0);
            bad = tr; bad.X(4) = NaN;
            testCase.verifyTrue(isnan(figproof.internal.closedGap({}, sol)), "no trajectory");
            testCase.verifyTrue(isnan(figproof.internal.closedGap(bad, sol)), "NaN sample");
            testCase.verifyTrue(isnan(figproof.internal.closedGap(tr, ...
                @(t, x0, p) [t t])), "wrong width");
            % sineFlow keeps a start on the equilibrium at pi or -pi there,
            % and keeps any other start in its own band.
            testCase.verifyEqual(figproof.internal.sineFlow([0; 1], pi, []), [pi; pi]);
            testCase.verifyEqual(figproof.internal.sineFlow([0; 1], -pi, []), [-pi; -pi]);
            testCase.verifyEqual(figproof.internal.sineFlow(0, 1.25*pi, []), 1.25*pi, ...
                AbsTol = 1e-14);
            testCase.verifyEqual(figproof.internal.sineFlow([0; 1], 3*pi, []), [3*pi; 3*pi], ...
                AbsTol = 1e-14);
            testCase.verifyEqual(figproof.internal.sineFlow([0; 1], -3*pi, []), [-3*pi; -3*pi], ...
                AbsTol = 1e-14);
        end

        function closedFormNeedsAClosedFormClaim(testCase)
            rec = figproof.internal.RecordingCase;
            testCase.verifyError(@() figproof.closedForm(rec, decayInstance(), ...
                decayTrajectory(), Group = "Trajectory"), "figproof:badInstance");
            testCase.verifyError(@() figproof.closedForm(rec, closedInstance(), ...
                decayTrajectory()), "figproof:badInstance");
            testCase.verifyEmpty(rec.Failures);
        end

        function tieFieldPassesAndCatchesBadArrows(testCase)
            inst = fieldInstance();
            w = [-2 2 -2 2];
            rec = figproof.internal.RecordingCase;
            figproof.tieField(rec, inst, fieldApp(testCase, inst.f, 2, w, 5), Group = "App");
            testCase.verifyEmpty(rec.Failures);
            % Each mutant breaks one property of the drawn field.
            scaled = fieldApp(testCase, inst.f, 2, w, 5);
            h = findall(scaled.Axes, "Tag", "pc-field"); h.UData = 1.1*h.UData;
            params = fieldApp(testCase, inst.f, 2, w, 5); params.Params = 3;
            swapped = fieldApp(testCase, inst.f, 2, w, 5); swapped.XIndex = 2; swapped.YIndex = 1;
            shifted = fieldApp(testCase, inst.f, 2, w, 5);
            h = findall(shifted.Axes, "Tag", "pc-field"); h.XData = h.XData + 0.1;
            twice = fieldApp(testCase, inst.f, 2, w, 5);
            copyobj(findall(twice.Axes, "Tag", "pc-field"), twice.Axes);
            origin = fieldApp(testCase, inst.f, 2, w, 5);
            h = findall(origin.Axes, "Tag", "pc-field"); h.UData(3, 3) = 0.1;
            outside = fieldApp(testCase, inst.f, 2, [-4 4 -4 4], 5);
            nanArrow = fieldApp(testCase, inst.f, 2, w, 5);
            h = findall(nanArrow.Axes, "Tag", "pc-field"); h.UData(1, 1) = NaN;
            uneven = fieldApp(testCase, inst.f, 2, w, 5);
            h = findall(uneven.Axes, "Tag", "pc-field"); h.XData(:, 2) = h.XData(:, 2) + 0.1;
            cases = {scaled, "0.0.19 field arrows [tol field]"; ...
                nanArrow, "0.0.19 field arrows [tol field]"; ...
                uneven, "0.0.19 field grid spans the window"; ...
                params, "0.0.19 field parameters"; ...
                swapped, "0.0.19 field axes are the two states"; ...
                shifted, "0.0.19 field grid spans the window"; ...
                twice, "0.0.19 field one quiver"; ...
                origin, "0.0.19 field zero arrows where the field is zero"; ...
                outside, "0.0.19 field grid in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.tieField(rec, inst, cases{k, 1}, Group = "App");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A field that is zero at every grid point draws no arrow, and
            % tieField fails exactly that claim.
            flat = inst; flat.f = @(x, p) zeros(2, 1);
            rec = figproof.internal.RecordingCase;
            figproof.tieField(rec, flat, fieldApp(testCase, flat.f, 2, w, 5), Group = "App");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.19 field some nonzero arrows")));
        end

        function tieFieldNeedsAPlanarFlow(testCase)
            rec = figproof.internal.RecordingCase;
            testCase.verifyError(@() figproof.tieField(rec, FigproofTest.toy(), struct()), ...
                "figproof:badInstance");
            testCase.verifyEmpty(rec.Failures);
        end

        function tagCountsCountsHiddenObjects(testCase)
            inst = fieldInstance();
            app = fieldApp(testCase, inst.f, 2, [-2 2 -2 2], 5);
            tags = ["pc-field" "pc-trajectory"];
            testCase.verifyEqual(figproof.internal.tagCounts(app, tags), [1 0]);
            line(app.Axes, [0 1], [0 1], Tag = "pc-trajectory", HandleVisibility = "off");
            testCase.verifyEqual(figproof.internal.tagCounts(app, tags), [1 1]);
            testCase.verifyEqual(figproof.internal.tagCounts(app, "pc-cobweb"), 0);
        end

        function linearFlowMatchesExpm(testCase)
            % Every matrix of the chapter 5 rows plus one of each other type.
            mats = [0 1 -4 0; 1 1 4 -2; -1 0 0 -1; 0 0 0 -1; 1 0 0 -1; ...
                -1 2 2 -1; -2 0 0 -1; -0.5 0 0 -1; -2 1 1 -2; 0 1 -2 0; ...
                -1 2 -2 -1; 1 2 -2 1; -1 1 0 -1; 2 0 0 1; 1 0 0 1];
            t = linspace(0, 2, 21);
            x0 = [0.7 -0.4];
            for k = 1:size(mats, 1)
                A = reshape(mats(k, :), 2, 2).';
                X = figproof.internal.linearFlow(A, t, x0);
                ref = zeros(numel(t), 2);
                for i = 1:numel(t)
                    ref(i, :) = (expm(A*t(i))*x0.').';
                end
                testCase.verifySize(X, [numel(t) 2]);
                testCase.verifyEqual(X, ref, mat2str(mats(k, :)), ...
                    AbsTol = 1e-12, RelTol = 1e-12);
            end
        end

        function linearKindNamesEachType(testCase)
            cases = {[0 1 -4 0], "center"; [1 1 4 -2], "saddle"; ...
                [-1 0 0 -1], "stable star"; [1 0 0 1], "unstable star"; ...
                [0 0 0 -1], "zero eigenvalue"; [-2 0 0 -1], "stable node"; ...
                [2 0 0 1], "unstable node"; [-1 2 -2 -1], "stable spiral"; ...
                [1 2 -2 1], "unstable spiral"; [-1 1 0 -1], "stable degenerate node"; ...
                [1 1 0 1], "unstable degenerate node"; [1 0 0 -1], "saddle"};
            for k = 1:size(cases, 1)
                A = reshape(cases{k, 1}, 2, 2).';
                testCase.verifyEqual(figproof.internal.linearKind(A), cases{k, 2}, ...
                    mat2str(cases{k, 1}));
                % The kind is the type Point.classify gives the same Jacobian.
                c = phasecont.internal.classifyJacobian(A, false, 1e-9);
                testCase.verifyEqual(string(c.Type), cases{k, 2}, mat2str(cases{k, 1}));
            end
        end

        function eigLinesAndLineGapAgree(testCase)
            A = [1 1; 4 -2];
            V = figproof.internal.eigLines(A);
            % lambda = 2 has direction [1 1], lambda = -3 has [1 -4].
            want = [1 1; 1 -4]./vecnorm([1 1; 1 -4], 2, 2);
            g = @figproof.internal.lineGap;
            testCase.verifyLessThan(g(V, want), 1e-14);
            testCase.verifyLessThan(g(-flipud(V), want), 1e-14, "sign and order");
            for M = {[1 0; 0 -1], [-1 2; 2 -1], [-2 1; 1 -2]}
                A = M{1};
                [E, ~] = eig(A);
                W = figproof.internal.eigLines(A);
                testCase.verifyLessThan(g(W, E.'), 1e-14);
                % Each row is an eigenvector: A w has no part normal to w.
                R = W*A.';
                testCase.verifyLessThan(max(vecnorm(R - sum(R.*W, 2).*W, 2, 2)), 1e-14);
            end
            testCase.verifyEqual(g([1 0; 0 1], [1 0; 0 1; 1 1]), Inf);
            testCase.verifyEqual(g(zeros(0, 2), [1 0; 0 1]), Inf);
            testCase.verifyGreaterThan(g([1 0; 0 1], [1 0; 0.6 0.8]), 0.1);
            testCase.verifyGreaterThan(g([2 0; 0 1], [1 0; 0 1]), 0.9, "length counts");
            testCase.verifyEqual(g([NaN NaN; 0 1], [1 0; 0 1]), Inf, "a NaN row");
        end

        function energyAndReturnGapsOnACenter(testCase)
            A = [0 1; -4 0];
            tr = centerOrbit(A, [1 0], pi);
            testCase.verifyLessThan(figproof.internal.energyDrift(tr, A), 1e-14);
            testCase.verifyLessThan(figproof.internal.returnGap(tr), 1e-14);
            testCase.verifyLessThan(figproof.internal.energyDrift({tr, tr}, A), 1e-14);
            off = tr; off.X(end, 1) = off.X(end, 1) + 1e-3;
            % E = 4 x^2 + y^2 = 4 on the orbit; at x = 1.001 it is 4.008004.
            testCase.verifyEqual(figproof.internal.energyDrift({tr, off}, A), ...
                0.008004/4, RelTol = 1e-9);
            testCase.verifyEqual(figproof.internal.returnGap([tr off]), 1e-3, AbsTol = 1e-14);
            testCase.verifyTrue(isnan(figproof.internal.energyDrift({}, A)));
            testCase.verifyTrue(isnan(figproof.internal.returnGap({})));
            bad = tr; bad.X(3, 2) = NaN;
            testCase.verifyTrue(isnan(figproof.internal.energyDrift(bad, A)));
            bad = tr; bad.X(end, 1) = NaN;
            testCase.verifyTrue(isnan(figproof.internal.returnGap(bad)));
        end

        function linearPointClaimsPassAndCatchMutants(testCase)
            cases = {[0 1 -4 0], 0; [-1 0 0 -1], 1; [1 0 0 1], 1};
            for k = 1:size(cases, 1)
                A = reshape(cases{k, 1}, 2, 2).';
                inst = linearPointInstance(A);
                pt = linearPoint(A);
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, inst, pt, "Point");
                testCase.verifyEmpty(rec.Failures, mat2str(cases{k, 1}));
                testCase.verifyEqual(sum([inst.claims.Label] == "stability"), cases{k, 2});
            end
            A = [0 1; -4 0];
            inst = linearPointInstance(A);
            pt = linearPoint(A);
            moved = pt; moved.U = [0.1; 0];
            wrongP = pt; wrongP.P = [0; 1; -3; 0];
            wrongEig = pt; wrongEig.Eigenvalues = [1i; -1i];
            c = pt.classify(); c.Type = "unstable spiral";
            wrongType = setField(pt, "classify", @() c);
            c = pt.classify(); c.D = 3;
            wrongD = setField(pt, "classify", @() c);
            cases = {moved, "f = 0"; wrongP, "parameters"; wrongEig, "eigenvalues"; ...
                wrongType, "type"; wrongD, "T and D"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, inst, cases{k, 1}, "Point");
                % A moved point also fails the instance tie claim.
                testCase.verifyNumElements(rec.Failures, 1 + (k == 1), cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            A = [-1 0; 0 -1];
            inst = linearPointInstance(A);
            c = linearPoint(A).classify(); c.Stable = false;
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, setField(linearPoint(A), "classify", @() c), "Point");
            testCase.verifyTrue(any(contains(rec.Failures, "stability")));
        end

        function linearAppClaimsCountMarkersAndLines(testCase)
            A = [1 1; 4 -2];
            w = [-3 3 -3 3];
            inst = linearAppInstance(A, w, 2, true);
            app = linearApp(testCase, A, w, 2, "unstable", true);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, app, "App");
            testCase.verifyEmpty(rec.Failures);
            % One line drawn turned by a small angle about its middle fails
            % only the line claim, whatever its UserData says.
            h = findall(app.Axes, "Tag", "pc-eigenvector");
            P = [h(1).XData; h(1).YData];
            m = mean(P, 2);
            P = m + [cos(1e-6) -sin(1e-6); sin(1e-6) cos(1e-6)]*(P - m);
            h(1).XData = P(1, :); h(1).YData = P(2, :);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, app, "App");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(any(contains(rec.Failures, "eigenvector lines")));
            delete(h(2));
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, app, "App");
            testCase.verifyTrue(any(contains(rec.Failures, "markers")));
            testCase.verifyTrue(any(contains(rec.Failures, "eigenvector lines")));
            % A center passes with either equilibrium tag and fails with none.
            A = [0 1; -4 0];
            inst = linearAppInstance(A, w, 3, true);
            for tag = ["stable" "unstable"]
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, inst, linearApp(testCase, A, w, 3, tag, true), "App");
                testCase.verifyEmpty(rec.Failures, tag);
            end
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, linearApp(testCase, A, w, 3, "", true), "App");
            testCase.verifyTrue(any(contains(rec.Failures, "markers")));
            % No point: only trajectories.
            A = [0 0; 0 -1];
            inst = linearAppInstance(A, w, 4, false);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, linearApp(testCase, A, w, 4, "", false), "App");
            testCase.verifyEmpty(rec.Failures);
            testCase.verifyError(@() figproof.internal.linearAppClaims(A, w, 4), ...
                "figproof:badInstance");
        end

        function locusChecksFoldPoints(testCase)
            inst = imperfectInstance();
            s = 1/sqrt(3); h = 2/(3*sqrt(3));
            good = [special("LP", s, [-h; 1], struct()); special("LP", -s, [h; 1], struct())];
            br = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], good);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "LP", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % x = 0.5, h = -0.375, r = 1 has f = 0 but f_x = 1 - 0.75 = 0.25.
            bad = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], ...
                [good(1); special("LP", 0.5, [-0.375; 1], struct())]);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, bad, "LP");
            testCase.verifyTrue(any(contains(rec.Failures, "LP points det J")), "LP points det J");
            % At x = 1/sqrt(3), h = 0, r = 1: det J = 0 but f = 2/(3 sqrt(3)).
            offF = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], ...
                special("LP", s, [0; 1], struct()));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, offF, "LP");
            testCase.verifyNumElements(rec.Failures, 1, "LP off f = 0");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.8 T5 LP points f = 0")), "LP off f = 0");
            % r = 1.5 on the branch against pbase r = 1.
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, setField(br, "P", [0; 1.5]), "LP");
            testCase.verifyNumElements(rec.Failures, 1, "drifted r");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.8 T5 parameters")), "drifted r");
        end

        function locusChecksABranchPoint(testCase)
            inst = pitchforkInstance();
            bp = special("BP", 0, 0, struct());
            alpha = linspace(-1, 1, 5).';
            br = curveMimic("EP", 1, -1, alpha, zeros(5, 1), bp);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "BP", Group = "Branch");
            figproof.locus(rec, inst, br, "EP");
            testCase.verifyEmpty(rec.Failures);
            % A BP at r = 0.5 has [f_x, f_r] = [0.5, 0]; a row at x = 0.2,
            % r = 0 has f = -0.008.
            u = zeros(5, 1); u(3) = 0.2;
            cases = {curveMimic("EP", 1, -1, alpha, zeros(5, 1), special("BP", 0, 0.5, struct())), ...
                    "BP", "BP points sigma_min"; ...
                curveMimic("EP", 1, -1, alpha, u, bp), "EP", "EP rows f = 0"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 3})), cases{k, 3});
            end
            % At a fold of x' = h + r x - x^3, f_x = 0 but f_h = 1, so
            % [f_x, f_h] has full rank: a fold, not a branch point.
            imp = imperfectInstance();
            s = 1/sqrt(3); h = 2/(3*sqrt(3));
            fold = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], ...
                special("BP", s, [-h; 1], struct()));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, imp, fold, "BP");
            testCase.verifyNumElements(rec.Failures, 1, "fold as BP");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.8 T5 BP points sigma_min")), "fold as BP");
        end

        function locusChecksACusp(testCase)
            inst = imperfectInstance();
            x = linspace(-1, 1, 9).';
            alpha = [-2*x.^3, 3*x.^2];
            cp = special("CP", 0, [0; 0], struct());
            curve = curveMimic("LP", [1 2], [0; 1], alpha, x, cp);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curve, "LP");
            figproof.locus(rec, inst, curve, "CP");
            testCase.verifyEmpty(rec.Failures);
            % x = 0.1, h = -0.002, r = 0.03 has f = 0 and f_x = 0 but
            % f_xx = -0.6. Moving r on row 4 (x = -0.25) by 0.1 gives
            % f_x = 0.1.
            wrongR = alpha; wrongR(4, 2) = wrongR(4, 2) + 0.1;
            cases = {curveMimic("LP", [1 2], [0; 1], alpha, x, ...
                    special("CP", 0.1, [-0.002; 0.03], struct())), "CP", "CP points f_xx"; ...
                curveMimic("LP", [1 2], [0; 1], wrongR, x, cp), "LP", "LP rows det J"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 3})), cases{k, 3});
            end
            % At x = 0, h = 0, r = 0.5: f = 0 and f_xx = 0 but f_x = 0.5.
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curveMimic("LP", [1 2], [0; 1], alpha, x, ...
                special("CP", 0, [0; 0.5], struct())), "CP");
            testCase.verifyNumElements(rec.Failures, 1, "CP with f_x = 0.5");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.8 T5 CP points f_x")), "CP with f_x = 0.5");
        end

        function locusChecksA2DHopf(testCase)
            inst = hopf2Instance();
            alpha = linspace(-1, 1, 5).';
            br = curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                special("H", [0; 0], 0, struct("omega", 1)));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "H", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % At mu = 0.2 the trace is 0.4.
            cases = {curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                    special("H", [0; 0], 0, struct("omega", 1.1))), "H points omega"; ...
                curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                    special("H", [0; 0], 0.2, struct("omega", 1))), "H points trace"; ...
                curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                    special("H", [3; 0], 0, struct())), "H points in the tie box"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, "H");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A point with no omega in Data skips the omega bound and passes.
            noOmega = curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                special("H", [0; 0], 0, struct()));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, noOmega, "H");
            testCase.verifyEmpty(rec.Failures);
            % x' = mu x + y, y' = x - mu y has trace 0 and det -1 at mu = 0:
            % a neutral saddle, not a Hopf point.
            sad = hopf2Instance();
            sad.f = @(x, p) [p(1)*x(1) + x(2); x(1) - p(1)*x(2)];
            sad.J = @(x, p) [p(1) 1; 1 -p(1)];
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, sad, noOmega, "H");
            testCase.verifyNumElements(rec.Failures, 1, "2D neutral saddle");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.10 T5 H points Delta positive")), "2D neutral saddle");
        end

        function locusChecksA3DHopf(testCase)
            inst = lorenzInstance();
            rH = 470/19;
            omega = sqrt(8/3*(10 + rH));
            alpha = linspace(20, 30, 5).';
            u = repmat(lorenzPoint(rH).', 5, 1);
            br = curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                special("H", lorenzPoint(rH), [10; rH; 8/3], struct("omega", omega)));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "H", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % At r = 24 the normalized p q - s is about 5e-3.
            cases = {curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                    special("H", lorenzPoint(24), [10; 24; 8/3], struct("omega", omega))), ...
                    "H points pq = s"; ...
                curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                    special("H", lorenzPoint(rH), [10; rH; 8/3], struct("omega", omega + 0.01))), ...
                    "H points omega"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, "H");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % The trivial branch x = 0 as an EP curve passes; a NaN in one
            % row of U must fail the f bound.
            sp = special("H", lorenzPoint(rH), [10; rH; 8/3], struct("omega", omega));
            triv = curveMimic("EP", 2, [10; 20; 8/3], alpha, zeros(5, 3), sp);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, triv, "EP");
            testCase.verifyEmpty(rec.Failures);
            u0 = zeros(5, 3); u0(3, 3) = NaN;
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curveMimic("EP", 2, [10; 20; 8/3], alpha, u0, sp), "EP");
            testCase.verifyNumElements(rec.Failures, 2, "NaN row");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.11 T5 EP rows f = 0")), "NaN row");
            % At the origin with r = 1 + b (sigma + 1 + b)/sigma, p q = s holds
            % but q = -b^2 < 0: a neutral saddle, not a Hopf point.
            rN = 1 + (8/3)*(10 + 1 + 8/3)/10;
            ns = curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                special("H", [0; 0; 0], [10; rN; 8/3], struct()));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, ns, "H");
            testCase.verifyNumElements(rec.Failures, 1, "neutral saddle");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.11 T5 H points q positive")), "neutral saddle");
            % An H curve in (sigma, r) checks every row: the Hopf r at sigma = 10
            % and 12 passes, and r = 24 at sigma = 12 fails p q = s.
            sig = [10; 12];
            hAlpha = [sig, sig.*(sig + 8/3 + 3)./(sig - 8/3 - 1)];
            hU = [lorenzPoint(hAlpha(1, 2)).'; lorenzPoint(hAlpha(2, 2)).'];
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curveMimic("H", [1 2], [10; 20; 8/3], hAlpha, hU, sp), "H");
            testCase.verifyEmpty(rec.Failures);
            hAlpha(2, 2) = 24; hU(2, :) = lorenzPoint(24).';
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curveMimic("H", [1 2], [10; 20; 8/3], hAlpha, hU, sp), "H");
            testCase.verifyNumElements(rec.Failures, 1, "H row off the Hopf set");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.11 T5 H rows pq = s")), "H row off the Hopf set");
            % x' = mu x - y, y' = x + mu y, z' = 0 at mu = 0: p = 0, q = 1, s = 0,
            % so p q = s and q > 0 hold, but this is not a Hopf point.
            zh = curveMimic("EP", 1, 0, linspace(-0.5, 0.5, 5).', zeros(5, 3), ...
                special("H", zeros(3, 1), 0, struct("omega", 1)));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, zeroHopfInstance(), zh, "H");
            testCase.verifyNumElements(rec.Failures, 1, "zero p");
            testCase.verifyTrue(contains(rec.Failures(1), "H points p nonzero"), "zero p");
        end

        function locusFailsWithoutPoints(testCase)
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            br = curveMimic("EP", 1, -1, linspace(-1, 1, 5).', zeros(5, 1), none);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, pitchforkInstance(), br, "BP");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(contains(rec.Failures(1), "BP points found"));
        end

        function locusRefusesBadInstances(testCase)
            rec = figproof.internal.RecordingCase;
            map = pitchforkInstance(); map.isMap = true;
            testCase.verifyError(@() figproof.locus(rec, map, struct(), "BP"), ...
                "figproof:badInstance", "map");
            testCase.verifyError(@() figproof.locus(rec, hopf2Instance(), struct(), "CP"), ...
                "figproof:badInstance", "CP in 2D");
            testCase.verifyError(@() figproof.locus(rec, pitchforkInstance(), struct(), "H"), ...
                "figproof:badInstance", "H in 1D");
            x = linspace(-1, 1, 9).';
            lp = curveMimic("LP", [1 2], [0; 1], [-2*x.^3, 3*x.^2], x, ...
                special("CP", 0, [0; 0], struct()));
            testCase.verifyError(@() figproof.locus(rec, imperfectInstance(), lp, "EP"), ...
                "figproof:badInstance", "EP on an LP curve");
            testCase.verifyEmpty(rec.Failures);
        end

        function cycleChecksPeriods(testCase)
            inst = flow843Instance();
            lc = cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1]);
            rec = figproof.internal.RecordingCase;
            figproof.cycle(rec, inst, lc, Group = "Cycles");
            testCase.verifyEmpty(rec.Failures);
            % A constant orbit at the equilibrium (1, 0) closes under any flow, so
            % only the check of f at the first mesh point catches it.
            still = cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1]);
            still.cycle = @(i) deal(linspace(0, 1, 9).', repmat([1 0], 9, 1));
            bad = { ...
                still, 1, "first point not an equilibrium"; ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; -7], [-0.9; 1]), 1, "periods positive"; ...
                cycleMimic("EP", [-0.95; -0.9], [6.3; 7], [-0.9; 1]), 1, "type LC"; ...
                cycleMimic("LC", zeros(0, 1), zeros(0, 1), [-0.9; 1]), 1, "cycles found"; ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1.1]), 1, "parameters differ"; ...
                cycleMimic("LC", [-0.95; NaN], [6.3; 7], [-0.9; 1]), 3, "Alpha finite"; ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; NaN], [-0.9; 1]), 1, "periods positive"; ...
                cycleMimic("LC", [-0.95; -0.9], 6.3, [-0.9; 1]), 2, "periods positive"; ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1], 3), 1, "in the tie box"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.cycle(rec, inst, bad{k, 1}, Group = "Cycles");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function homoclinicChecksRows(testCase)
            inst = flow843Instance();
            rec = figproof.internal.RecordingCase;
            figproof.homoclinic(rec, inst, homMimic(zeros(2, 2)), Group = "Homoclinic");
            testCase.verifyEmpty(rec.Failures);
            % (1, 0) is an equilibrium but a focus at mu = -0.9, c = 1. At (-0.5, 0)
            % f = (0, -0.75), and J there is still a saddle.
            lcType = homMimic(zeros(2, 2)); lcType.Type = "LC";
            nanAlpha = homMimic(zeros(1, 2)); nanAlpha.Alpha(1, 1) = NaN;
            % At (mu, c) = (0, 1) J at the origin is [0 1; 1 0]: a saddle with
            % eigenvalues +1 and -1 and trace 0.
            neutral = homMimic(zeros(2, 2)); neutral.Alpha = [0 1; 0 1];
            % At (mu, c) = (1, 1) the origin is a saddle with trace 1, but mu
            % lies outside pbox.
            far = homMimic(zeros(2, 2)); far.Alpha = [1 1; 1 1];
            bad = { ...
                homMimic([0 0; 1 0]), 1, "saddle eigenvalues"; ...
                homMimic([0 0; -0.5 0]), 1, "saddle f = 0"; ...
                homMimic(zeros(1, 2)), 1, "saddles per row"; ...
                lcType, 1, "type HOM"; ...
                nanAlpha, 2, "Alpha finite"; ...
                neutral, 1, "saddle trace nonzero"; ...
                far, 1, "in the tie box"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.homoclinic(rec, inst, bad{k, 1}, Group = "Homoclinic");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksAnOrbit(testCase)
            inst = logisticMapInstance();
            x = zeros(6, 1); x(1) = 0.2;
            for k = 1:5
                x(k + 1) = 0.5*x(k)*(1 - x(k));
            end
            tr = struct("T", (0:5).', "X", x, "P", 0.5);
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, inst, tr, "orbit");
            testCase.verifyEmpty(rec.Failures);
            off = tr; off.X(4) = off.X(4) + 1e-9;
            short = tr; short.X = x(1); short.T = 0;
            moved = tr; moved.P = 0.6;
            nans = tr; nans.X = NaN(6, 1);
            % An exact orbit from x = 1.5, outside box [0 1].
            y = zeros(6, 1); y(1) = 1.5;
            for k = 1:5
                y(k + 1) = 0.5*y(k)*(1 - y(k));
            end
            far = tr; far.X = y;
            bad = {off, 1, "orbit iterates"; short, 1, "orbit steps"; ...
                moved, 2, "parameters differ"; nans, 2, "orbit finite"; ...
                far, 1, "orbit in the tie box"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "orbit");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksAnImage(testCase)
            inst = henonInstance();
            ens = henonImage();
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, inst, ens, "image", Group = "Result");
            testCase.verifyEmpty(rec.Failures);
            off = ens; off.Final = off.Final + 1e-10;
            half = ens; half.Job.TSpan = [0 1.5];
            split = ens; split.P(1, 2) = 1.3;
            moved = ens; moved.P(1, :) = 1.3;
            sized = ens; sized.Final = sized.Final(:, 1:3);
            % An exact image of a start at x = 2, outside box [-1.5 1.5].
            far = ens; far.X0(1, 1) = 2;
            far.Final(:, 1) = [1 - 1.4*2^2 + 0; 0.3*2];
            bad = {off, 1, "image [tol image]"; half, 1, "image steps"; ...
                split, 2, "parameters shared"; moved, 2, "parameters differ"; ...
                sized, 1, "image size"; far, 1, "image in the tie box"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "image", Group = "Result");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksFixedPoints(testCase)
            inst = logisticMapInstance();
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            r = linspace(1.5, 2.5, 5).';
            u = 1 - 1./r;
            rc = 3.2;
            xc = cyclePoint(rc);
            % A 2-cycle branch that starts at the period doubling r = 3, x = 2/3,
            % where the 2-cycle meets x*, as a branch from a PD switch does. Its
            % first row is exempt from the minimal-period step.
            rb = [3; 3.1; 3.2];
            good = { ...
                mapMimic(1, 0.5, r, u, 2 - r, 1, none), ...
                struct("Label", "EP", "U", 0, "P", 0.5, "Eigenvalues", 0.5), ...
                mapMimic(1, 0.5, rc, xc, 4 + 2*rc - rc^2, 2, none), ...
                mapMimic(1, 0.5, rb, cyclePoint(rb), 4 + 2*rb - rb.^2, 2, none)};
            for k = 1:numel(good)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, good{k}, "fixed");
                testCase.verifyEmpty(rec.Failures);
            end
            % The shifted U carries its own multipliers r (1 - 2u), so only the
            % fixed-point step fails. A fixed point given with Iterate 2 solves
            % F^2(x) = x with the right multipliers, so only the minimal-period
            % step catches it. A branch whose only row is the period doubling has
            % every row exempt, which fails the same step.
            us = u + 1e-6;
            bad = { ...
                mapMimic(1, 0.5, r, u, (2 - r).^2, 2, none), 1, "fixed minimal period"; ...
                struct("Label", "EP", "U", 0, "P", 0.5, "Eigenvalues", 0.25, "Iterate", 2), 1, ...
                    "fixed minimal period"; ...
                mapMimic(1, 0.5, 3, 2/3, 1, 2, none), 1, "fixed minimal period"; ...
                mapMimic(1, 0.5, r, us, r.*(1 - 2*us), 1, none), 1, "fixed F^k(x) = x"; ...
                mapMimic(1, 0.5, r, u, 2 - r + 0.1, 1, none), 1, "fixed multipliers"; ...
                mapMimic(1, 0.5, rc, xc, 4 + 2*rc - rc^2, 1, none), 2, "fixed F^k(x) = x"; ...
                struct("Label", "EP", "U", 0, "P", 0.5, "Eigenvalues", 0.5, "Iterate", 2), 2, ...
                    "fixed multipliers"; ...
                mapMimic(1, 0.5, r, u, 2 - r(1:4), 1, none), 1, "fixed multiplier rows"; ...
                struct("Label", "EP", "U", -1, "P", 0.5, "Eigenvalues", 1.5), 1, ...
                    "fixed in the tie box"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "fixed");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksBifurcationPoints(testCase)
            inst = logisticMapInstance();
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            r = linspace(0.5, 3.5, 7).';
            z = zeros(7, 1);
            rd = 1 + sqrt(6);
            s = special("PD", cyclePoint(rd), rd, struct());
            s.Iterate = 2;
            bare = special("PD", cyclePoint(rd), rd, struct());
            good = { ...
                mapMimic(1, 0.5, r, z, r, 1, special("BP", 0, 1, struct())), "BP"; ...
                mapMimic(1, 0.5, r, 1 - 1./r, 2 - r, 1, special("PD", 2/3, 3, struct())), "PD"; ...
                mapMimic(1, 0.5, 3.2, cyclePoint(3.2), 4 + 2*3.2 - 3.2^2, 2, s), "PD"; ...
                mapMimic(1, 0.5, r, z, r, 1, special("LP", 0, 1, struct())), "LP"};
            for k = 1:size(good, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, good{k, 1}, good{k, 2});
                testCase.verifyEmpty(rec.Failures);
            end
            % A point without Iterate is read with k = 1, so the 2-cycle point fails
            % F(x) = x as well as the PD test.
            bad = { ...
                mapMimic(1, 0.5, r, z, r, 1, special("LP", 0, 0.5, struct())), "LP", 1, "LP points det(DF^k - I)"; ...
                mapMimic(1, 0.5, r, z, r, 1, special("BP", 0, 0.5, struct())), "BP", 1, "BP points sigma_min"; ...
                mapMimic(1, 0.5, 3.2, cyclePoint(3.2), 4 + 2*3.2 - 3.2^2, 2, bare), "PD", 2, "PD points F^k(x) = x"; ...
                mapMimic(1, 0.5, r, z, r, 1, none), "BP", 1, "BP points found"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, bad{k, 2});
                testCase.verifyNumElements(rec.Failures, bad{k, 3}, bad{k, 4});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 4}), bad{k, 4});
            end
            % Map LP and BP read only the special points, not the rows mapMimic fills.
            % On the fold x + r - x^2 at x = 0, r = 0, F(x) = x and det(DF - I) = 0
            % hold but dF/dr = 1, so the point is an LP and not a BP: the
            % smallest singular value of [DF - I, dF/dr] is 1.
            fold = foldMapInstance();
            q = linspace(0, 1, 5).';
            lp = mapMimic(1, 0, q, sqrt(q), 1 - 2*sqrt(q), 1, special("LP", 0, 0, struct()));
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, fold, lp, "LP");
            testCase.verifyEmpty(rec.Failures, "fold LP");
            bp = mapMimic(1, 0, q, sqrt(q), 1 - 2*sqrt(q), 1, special("BP", 0, 0, struct()));
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, fold, bp, "BP");
            testCase.verifyNumElements(rec.Failures, 1, "fold BP");
            testCase.verifyTrue(any(contains(rec.Failures, "0.0.16 T7 BP points sigma_min")), ...
                "fold BP sigma_min");
        end

        function mapAndCycleVerifiersRefuseBadInstances(testCase)
            flow = flow843Instance();
            logi = logisticMapInstance();
            lc = cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1]);
            rec = figproof.internal.RecordingCase;
            testCase.verifyError(@() figproof.map(rec, flow, struct(), "orbit"), ...
                "figproof:badInstance", "map on a flow");
            testCase.verifyError(@() figproof.cycle(rec, logi, lc, Group = "Cycles"), ...
                "figproof:badInstance", "cycle on a map");
            testCase.verifyError(@() figproof.homoclinic(rec, logi, homMimic(zeros(2, 2)), ...
                Group = "Homoclinic"), "figproof:badInstance", "homoclinic on a map");
            testCase.verifyError(@() figproof.cycle(rec, flow, lc), ...
                "figproof:badInstance", "cycle without a group");
            testCase.verifyError(@() figproof.cycle(rec, flow, lc, Group = "Homoclinic"), ...
                "figproof:badInstance", "cycle without a closure claim");
            testCase.verifyError(@() figproof.homoclinic(rec, flow, homMimic(zeros(2, 2)), ...
                Group = "Cycles"), "figproof:badInstance", "homoclinic without an oracle claim");
            testCase.verifyError(@() figproof.map(rec, logi, struct("Label", "H", "U", 0, "P", 0.5), ...
                "fixed"), "figproof:badInstance", "fixed on an H point");
            lp = mapMimic(1, 0.5, 1, 0, 1, 1, special("BP", 0, 1, struct()));
            lp.Type = "LP";
            testCase.verifyError(@() figproof.map(rec, logi, lp, "BP"), ...
                "figproof:badInstance", "BP on an LP branch");
            testCase.verifyEmpty(rec.Failures);
        end

        function proofProblemsNeedsAProofOnADoneRow(testCase)
            p = figproof.internal.proofProblems(manifestRow(""), proofsText(), noLean());
            testCase.verifyEqual(p, "manifest row 1 (figure 0.0.1): done row has no proof field");
        end

        function proofProblemsPassesGoodRows(testCase)
            blocked = {jsondecode('{"figure": "0.0.1", "state": "blocked: no engine"}')};
            testCase.verifyEmpty(figproof.internal.proofProblems(blocked, proofsText(), noLean()));
            good = manifestRow('{"theorems": ["T1", "T2"], "lean": [], "labels": ["H", "N"]}');
            testCase.verifyEmpty(figproof.internal.proofProblems(good, proofsText(), noLean()));
        end

        function proofProblemsCatchesAnUnknownTheorem(testCase)
            % T3 is named in the body of T1 but has no heading of its own.
            id = "manifest row 1 (figure 0.0.1): ";
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1", "T3"], "lean": [], "labels": ["H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "unknown theorem T3");
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": [], "lean": [], "labels": ["H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "theorems is empty");
        end

        function proofProblemsCatchesBadLabelsAndShapes(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            cases = { ...
                '{"theorems": ["T1"], "lean": [], "labels": ["H", "X"]}', "bad label X"; ...
                '{"theorems": ["T1"], "lean": [], "labels": []}', "labels is empty"; ...
                '{"theorems": ["T1"], "lean": [], "labels": ["H"], "note": "x"}', ...
                    "proof must have exactly the fields theorems, lean and labels"; ...
                '{"theorems": "T1", "lean": [], "labels": ["H"]}', ...
                    "theorems, lean and labels must be lists of strings"; ...
                '{"theorems": ["T1", "T1"], "lean": [], "labels": ["H"]}', "duplicate theorem T1"; ...
                '{"theorems": ["T1"], "lean": [], "labels": ["H", "H"]}', "duplicate label H"};
            for k = 1:size(cases, 1)
                p = figproof.internal.proofProblems(manifestRow(cases{k, 1}), proofsText(), noLean());
                testCase.verifyEqual(p, id + cases{k, 2}, cases{k, 2});
            end
        end

        function proofProblemsNeedsLeanForLabelL(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": [], "labels": ["L", "H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "label L needs a Lean theorem");
            lean = leanFiles(["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"], ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root : True := trivial"]);
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["H"]}'), ...
                proofsText(), lean);
            testCase.verifyEqual(p, id + "a Lean theorem needs the label L");
        end

        function proofProblemsChecksEachLeanName(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            row = manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["L"]}');
            file = "StrogatzProofs/Figures/F0_0_1.lean";
            audit = "StrogatzProofs/Audit.lean";
            p = figproof.internal.proofProblems(row, proofsText(), noLean());
            testCase.verifyEqual(p, [id + "Lean file " + file + " is missing"; ...
                id + "StrogatzProofs.F0_0_1.root is not in " + audit]);
            % root_two is a different theorem, in the file and in the audit.
            p = figproof.internal.proofProblems(row, proofsText(), leanFiles([audit; file], ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root_two : True := trivial"]));
            testCase.verifyEqual(p, id + "no theorem root in " + file);
            p = figproof.internal.proofProblems(row, proofsText(), leanFiles([audit; file], ...
                ["#print axioms StrogatzProofs.F0_0_1.root_two"; "theorem root : True := trivial"]));
            testCase.verifyEqual(p, id + "StrogatzProofs.F0_0_1.root is not in " + audit);
            % Class theorems are left to plan B; only figure names are accepted.
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.Classes.T1.root"], "labels": ["L"]}'), ...
                proofsText(), noLean());
            testCase.verifyEqual(p, id + "Lean name StrogatzProofs.Classes.T1.root is not " + ...
                "StrogatzProofs.F<a>_<b>_<c>.<theorem>");
        end

        function proofProblemsPassesAGoodLeanRow(testCase)
            row = manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["L", "H"]}');
            paths = ["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"];
            short = leanFiles(paths, ["#print axioms StrogatzProofs.F0_0_1.root"; ...
                sprintf("namespace StrogatzProofs.F0_0_1\n\ntheorem root : True := trivial\n\nend StrogatzProofs.F0_0_1\n")]);
            testCase.verifyEmpty(figproof.internal.proofProblems(row, proofsText(), short));
            full = leanFiles(paths, ["#print axioms StrogatzProofs.F0_0_1.root"; ...
                "theorem StrogatzProofs.F0_0_1.root : True := trivial"]);
            testCase.verifyEmpty(figproof.internal.proofProblems(row, proofsText(), full));
        end

        function leanSourcesListsTheLeanFiles(testCase)
            base = string(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            lean = figproof.internal.leanSources(base);
            testCase.verifyEqual(lean.paths, strings(0, 1));
            testCase.verifyEqual(lean.texts, strings(0, 1));
            mkdir(fullfile(base, "StrogatzProofs", "Figures"));
            writelines("theorem root : True := trivial", ...
                fullfile(base, "StrogatzProofs", "Figures", "F0_0_1.lean"));
            writelines("#print axioms StrogatzProofs.F0_0_1.root", ...
                fullfile(base, "StrogatzProofs", "Audit.lean"));
            writelines("not Lean", fullfile(base, "StrogatzProofs", "notes.txt"));
            lean = figproof.internal.leanSources(base);
            testCase.verifyEqual(lean.paths, ...
                ["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"]);
            testCase.verifyEqual(strip(lean.texts), ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root : True := trivial"]);
        end
    end
end

function s = setField(s, name, value)
s.(name) = value;
end

function s = setClaim(s, k, name, value)
s.claims(k).(name) = value;
end

function inst = closedInstance()
% x' = -p x at p = 1 from x(0) = 1 on [0 1], with the closed form x0 e^(-p t).
inst = struct("figure", "0.0.18", "theorems", "T4", "f", @(x, p) -p(1)*x, ...
    "J", @(x, p) -p(1), "pbase", 1, "pnames", "p", "box", [-2 2], ...
    "pbox", [0.5 2], "isMap", false, "claims", [], "move", "end time");
inst.claims = figproof.internal.flowClaims("Trajectory", ...
    @(t, x0, p) x0.*exp(-p(1)*t), 1, 1);
end

function inst = fieldInstance()
% x' = p y, y' = -x at p = 2, with one App claim on the window.
import figproof.internal.claim
inst = struct("figure", "0.0.19", "theorems", "T1", ...
    "f", @(x, p) [p(1)*x(2); -x(1)], "J", @(x, p) [0 p(1); -1 0], ...
    "pbase", 2, "pnames", "p", "box", [-3 3; -3 3], "pbox", [0.5 3], ...
    "isMap", false, "claims", [], "move", "window");
inst.claims = claim("window", "App", @(a) a.Window, [-2 2 -2 2], AbsTol = 1e-12);
end

function app = fieldApp(tc, f, p, w, n)
% A stand-in for phasecont.app.PhasePlane: a hidden figure whose axes hold
% one quiver tagged pc-field, drawn on an n-by-n grid of the window W with
% the rule of PhasePlane.drawField, and the fields tieField reads.
fig = figure(Visible = "off");
tc.addTeardown(@delete, fig);
ax = axes(fig);
[X, Y] = meshgrid(linspace(w(1), w(2), n), linspace(w(3), w(4), n));
F = zeros(2, numel(X));
for k = 1:numel(X)
    F(:, k) = f([X(k); Y(k)], p);
end
sx = F(1, :)/(w(2) - w(1));
sy = F(2, :)/(w(4) - w(3));
len = hypot(sx, sy);
good = isfinite(len) & len > 0;
u = zeros(size(sx)); v = u;
u(good) = sx(good)./len(good);
v(good) = sy(good)./len(good);
dx = 0.8*(w(2) - w(1))/(n - 1);
dy = 0.8*(w(4) - w(3))/(n - 1);
quiver(ax, X, Y, reshape(u*dx, size(X)), reshape(v*dy, size(Y)), ...
    AutoScale = "off", Tag = "pc-field");
app = struct("Axes", ax, "Window", w, "Params", p, "XIndex", 1, "YIndex", 2);
end

function tr = centerOrbit(A, x0, T)
% Samples of the exact solution of x' = A x from X0 over [0, T].
t = linspace(0, T, 201).';
tr = struct("T", t, "X", figproof.internal.linearFlow(A, t, x0), ...
    "P", reshape(A.', [], 1));
end

function pt = linearPoint(A)
% A mimic of the Point at the origin of x' = A x, classified by the
% toolbox's own rule.
c = phasecont.internal.classifyJacobian(A, false, 1e-9);
pt = struct("U", [0; 0], "P", reshape(A.', [], 1), "Eigenvalues", eig(A), ...
    "classify", @() c);
end

function inst = linearPointInstance(A)
inst = figproof.internal.linearInstance("0.0.20", "T2", reshape(A.', 1, []), ...
    [-3 3; -3 3]);
inst.claims = figproof.internal.linearPointClaims(A, "Point");
inst.claims(end + 1) = figproof.internal.claim("tie", "Point", @(o) o.U(:), [0; 0], ...
    AbsTol = 1e-12);
inst.move = "tie";
end

function inst = linearAppInstance(A, w, n, hasPoint)
inst = figproof.internal.linearInstance("0.0.21", "T2", reshape(A.', 1, []), ...
    [-4 4; -4 4]);
inst.claims = figproof.internal.linearAppClaims(A, w, n, HasPoint = hasPoint);
inst.move = "window";
end

function app = linearApp(tc, A, w, n, tag, hasPoint)
% A stand-in for phasecont.app.PhasePlane: a hidden figure whose axes hold
% N trajectory lines, an equilibrium marker tagged pc-equilibrium-TAG (none
% when TAG is ""), and for a saddle the two eigenvector lines drawn with
% the rule of PhasePlane.drawEigenvectors (UserData is the unit direction).
fig = figure(Visible = "off");
tc.addTeardown(@delete, fig);
ax = axes(fig);
for k = 1:n
    line(ax, [0 1], [k k], Tag = "pc-trajectory");
end
if hasPoint && tag ~= ""
    line(ax, 0, 0, Marker = "o", Tag = "pc-equilibrium-" + tag);
end
if hasPoint && figproof.internal.linearKind(A) == "saddle"
    [V, ~] = eig(A);
    for k = 1:2
        d = V(:, k).'/norm(V(:, k));
        line(ax, [-d(1) d(1)], [-d(2) d(2)], Tag = "pc-eigenvector", UserData = d);
    end
end
app = struct("Axes", ax, "Window", w);
end

function inst = dampedInstance()
% x' = y, y' = -k x - c y at k = 1, with c free (index 2) from c = -3.
import figproof.internal.claim
inst = struct("figure", "0.0.5", "theorems", "T2", ...
    "f", @(x, p) [x(2); -p(1)*x(1) - p(2)*x(2)], "J", @(x, p) [0 1; -p(1) -p(2)], ...
    "pbase", [1; -3], "pnames", {["k" "c"]}, "box", [-2 2; -2 2], ...
    "pbox", [0.5 2; -6 6], "isMap", false, "claims", [], "move", "rows");
inst.claims = claim("rows", "Branch", @(o) size(o.U, 1), 4, AbsTol = 0.5);
end

function br = dampedBranch()
% A mimic of an EP branch of dampedInstance at c = -3, -1, 1 and 3, one row
% per type region.
c = [-3; -1; 1; 3];
Type = ["unstable node"; "unstable spiral"; "stable spiral"; "stable node"];
tbl = table(c, -c, ones(4, 1), Type, VariableNames = ["Alpha" "T" "D" "Type"]);
ev = zeros(4, 2);
for i = 1:4
    ev(i, :) = eig([0 1; -1 -c(i)]).';
end
br = struct("Alpha", c, "FreeIndex", 2, "P", [1; -3], ...
    "Specials", struct("P", {[1; 0]}), "U", zeros(4, 2), "Eigenvalues", ev, ...
    "classify", @() tbl);
end

function pt = dampedPoint()
% A mimic of the equilibrium of dampedInstance at its pbase: an unstable node.
pt = struct("U", [0; 0], "P", [1; -3], "Eigenvalues", eig([0 1; -1 3]), ...
    "classify", @() struct("T", 3, "D", 1, "Type", "unstable node"));
end

function inst = decayInstance()
% x' = -p x at p = 1 from x(0) = 1, so x(1) = exp(-1).
import figproof.internal.claim
inst = struct("figure", "0.0.7", "theorems", "T4", "f", @(x, p) -p(1)*x, ...
    "J", @(x, p) -p(1), "pbase", 1, "pnames", "p", "box", [-2 2], ...
    "pbox", [0.5 2], "isMap", false, "claims", [], "move", "ode45 end");
inst.claims = claim("ode45 end", "Trajectory", @(o) o.X(end), exp(-1), AbsTol = 1e-12);
end

function tr = decayTrajectory()
% A mimic of the exact solution of decayInstance on [0 1].
T = linspace(0, 1, 11).';
tr = struct("T", T, "X", exp(-T), "P", 1);
end

function inst = logisticInstance()
% x' = x (1 - x), y' = -y, with no parameters: a saddle at (0, 0) and a
% stable node at (1, 0).
import figproof.internal.claim
inst = struct("figure", "0.0.6", "theorems", "T3", ...
    "f", @(x, p) [x(1).*(1 - x(1)); -x(2)], "J", @(x, p) [1 - 2*x(1) 0; 0 -1], ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-1 2; -1 1], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Points", @(o) numel(o), 2, AbsTol = 0.5);
end

function pts = twoPoints()
% Mimics of the two equilibria of logisticInstance, as a cell like 6.4.7's.
pts = {struct("U", [0; 0], "P", zeros(0, 1), "Eigenvalues", [1; -1], "Stable", false), ...
    struct("U", [1; 0], "P", zeros(0, 1), "Eigenvalues", [-1; -1], "Stable", true)};
end

function inst = imperfectInstance()
% x' = h + r x - x^3 at (h, r) = (0, 1).
import figproof.internal.claim
inst = struct("figure", "0.0.8", "theorems", "T5", ...
    "f", @(x, p) p(1) + p(2)*x - x^3, "J", @(x, p) p(2) - 3*x^2, ...
    "pbase", [0; 1], "pnames", {["h" "r"]}, "box", [-2 2], ...
    "pbox", [-2 2; -0.5 3], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 2, AbsTol = 0.5);
end

function inst = pitchforkInstance()
% x' = r x - x^3 at r = -1.
import figproof.internal.claim
inst = struct("figure", "0.0.9", "theorems", "T5", ...
    "f", @(x, p) p(1)*x - x^3, "J", @(x, p) p(1) - 3*x^2, ...
    "pbase", -1, "pnames", "r", "box", [-2 2], ...
    "pbox", [-1 1], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = hopf2Instance()
% The Hopf normal form x' = mu x - y - x r^2, y' = x + mu y - y r^2, with
% r^2 = x^2 + y^2, at mu = -1.
import figproof.internal.claim
f = @(x, p) [p(1)*x(1) - x(2) - x(1)*(x(1)^2 + x(2)^2); ...
    x(1) + p(1)*x(2) - x(2)*(x(1)^2 + x(2)^2)];
J = @(x, p) [p(1) - 3*x(1)^2 - x(2)^2, -1 - 2*x(1)*x(2); ...
    1 - 2*x(1)*x(2), p(1) - x(1)^2 - 3*x(2)^2];
inst = struct("figure", "0.0.10", "theorems", "T5", "f", f, "J", J, ...
    "pbase", -1, "pnames", "mu", "box", [-2 2; -2 2], ...
    "pbox", [-1 1], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = lorenzInstance()
% The Lorenz equations at sigma = 10, r = 20, b = 8/3.
import figproof.internal.claim
f = @(x, p) [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "0.0.11", "theorems", "T5", "f", f, "J", J, ...
    "pbase", [10; 20; 8/3], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-20 20; -25 25; 0 50], "pbox", [5 15; 1 35; 1 4], ...
    "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function u = lorenzPoint(r)
% The equilibrium C+ of the Lorenz equations at sigma = 10, b = 8/3.
s = sqrt(8/3*(r - 1));
u = [s; s; r - 1];
end

function inst = zeroHopfInstance()
% x' = mu x - y, y' = x + mu y, z' = 0 at mu = 0: trace J = 0 at the origin.
import figproof.internal.claim
inst = struct("figure", "0.0.17", "theorems", "T5", ...
    "f", @(x, p) [p(1)*x(1) - x(2); x(1) + p(1)*x(2); 0], ...
    "J", @(x, p) [p(1) -1 0; 1 p(1) 0; 0 0 0], ...
    "pbase", 0, "pnames", "mu", "box", [-1 1; -1 1; -1 1], ...
    "pbox", [-1 1], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function br = curveMimic(type, free, p, alpha, u, sp)
% A struct with the Branch properties locus reads; points(label) filters SP.
br = struct("Type", type, "FreeIndex", free, "P", p, "Alpha", alpha, "U", u, ...
    "Specials", sp, "points", @(label) sp(string({sp.Label}) == label));
end

function s = special(label, u, p, data)
% A struct with the Point properties locus reads.
s = struct("Label", string(label), "U", u, "P", p, "Data", {data});
end

function inst = logisticMapInstance()
% The logistic map x -> r x (1 - x) at r = 0.5.
import figproof.internal.claim
inst = struct("figure", "0.0.12", "theorems", "T7", ...
    "f", @(x, p) p(1)*x*(1 - x), "J", @(x, p) p(1)*(1 - 2*x), ...
    "pbase", 0.5, "pnames", "r", "box", [0 1], ...
    "pbox", [0.3 3.6], "isMap", true, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = foldMapInstance()
% The fold map x -> x + r - x^2 at r = 0.
import figproof.internal.claim
inst = struct("figure", "0.0.16", "theorems", "T7", ...
    "f", @(x, p) x + p(1) - x^2, "J", @(x, p) 1 - 2*x, ...
    "pbase", 0, "pnames", "r", "box", [-1 1], ...
    "pbox", [-0.5 1], "isMap", true, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = henonInstance()
% The Henon map (x, y) -> (1 - a x^2 + y, b x) at a = 1.4, b = 0.3.
import figproof.internal.claim
f = @(x, p) [1 - p(1)*x(1)^2 + x(2); p(2)*x(1)];
J = @(x, p) [-2*p(1)*x(1) 1; p(2) 0];
inst = struct("figure", "0.0.13", "theorems", "T7", "f", f, "J", J, ...
    "pbase", [1.4; 0.3], "pnames", {["a" "b"]}, "box", [-1.5 1.5; -0.4 0.4], ...
    "pbox", [0.5 1.5; 0.1 0.5], "isMap", true, "claims", [], "move", "count");
inst.claims = claim("count", "Result", @(o) size(o.Final, 2), 4, AbsTol = 0.5);
end

function inst = flow843Instance()
% x' = y, y' = mu y + x - x^2 + c x y at (mu, c) = (-0.9, 1).
import figproof.internal.claim
f = @(x, p) [x(2); p(1)*x(2) + x(1) - x(1)^2 + p(2)*x(1)*x(2)];
J = @(x, p) [0 1; 1 - 2*x(1) + p(2)*x(2), p(1) + p(2)*x(1)];
inst = struct("figure", "0.0.14", "theorems", "T6", "f", f, "J", J, ...
    "pbase", [-0.9; 1], "pnames", {["mu" "c"]}, "box", [-1 2; -1.5 1.5], ...
    "pbox", [-1.5 0.5; 0.5 1.5], "isMap", false, "claims", [], "move", "closure count");
inst.claims = [ ...
    claim("closure count", "Cycles", @(o) numel(o.Period), 2, AbsTol = 0.5), ...
    claim("oracle rows", "Homoclinic", @(o) size(o.Alpha, 1), 2, AbsTol = 0.5)];
end

function lc = cycleMimic(type, alpha, period, p, shift)
% A struct with the Branch properties cycle reads; cycle(i) is a small
% closed orbit around (0.5, 0), moved by SHIFT in x.
if nargin < 5
    shift = 0;
end
none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
t = linspace(0, 1, 9).'; th = 2*pi*t;
x = [0.5 + shift + 0.1*cos(th), 0.1*sin(th)]; x(end, :) = x(1, :);
lc = struct("Type", type, "FreeIndex", 1, "P", p, "Alpha", alpha, ...
    "Period", period, "Specials", none, "cycle", @(i) deal(t, x));
end

function hom = homMimic(x0)
% A struct with the Branch properties homoclinic reads, at (mu, c) = (-0.9, 1).
none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
hom = struct("Type", "HOM", "FreeIndex", [1 2], "P", [-0.9; 1], ...
    "Alpha", [-0.9 1; -0.9 1], "X0", x0, "Specials", none);
end

function ens = henonImage()
% A struct with the EnsembleResult properties map "image" reads: one step
% of the Henon map at a = 1.4, b = 0.3 from four start points.
x0 = [0 0.5 -0.5 1; 0 0.1 -0.1 0.2];
ens = struct("X0", x0, "P", repmat([1.4; 0.3], 1, 4), "Job", struct("TSpan", [0 1]), ...
    "Final", [1 - 1.4*x0(1, :).^2 + x0(2, :); 0.3*x0(1, :)]);
end

function br = mapMimic(free, p, alpha, u, ev, k, sp)
% A struct with the Branch properties map reads; points(label) filters SP.
br = struct("Type", "EP", "FreeIndex", free, "P", p, "Alpha", alpha, "U", u, ...
    "Eigenvalues", ev, "Iterate", k, "Specials", sp, ...
    "points", @(label) sp(string({sp.Label}) == label));
end

function x = cyclePoint(r)
% One point of the 2-cycle of the logistic map, from
% r^2 x^2 - r (r + 1) x + (r + 1) = 0.
x = ((r + 1) + sqrt((r - 3).*(r + 1)))./(2*r);
end

function rows = manifestRow(proof)
% One done manifest row, figure 0.0.1, as readRows returns it. PROOF is the
% JSON text of its proof field, or "" for a row without one.
text = '{"figure": "0.0.1", "state": "done"';
if strlength(string(proof)) > 0
    text = [text ', "proof": ' char(proof)];
end
rows = {jsondecode([text '}'])};
end

function text = proofsText()
% A PROOFS.md with the headings T1 and T2; T3 appears only in body text.
text = sprintf("## T1: One\n\nUses T3.\n\n## T2: Two\n\nText.\n");
end

function lean = noLean()
% The Lean sources of plan A: none.
lean = struct("paths", strings(0, 1), "texts", strings(0, 1));
end

function lean = leanFiles(paths, texts)
% Lean sources as leanSources returns them, from string columns.
lean = struct("paths", paths(:), "texts", texts(:));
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
