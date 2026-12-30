classdef AppTest < matlab.unittest.TestCase
    % Tests phasecont.app.PhasePlane through its methods, with the figure
    % hidden: the options read from the model, trajectories and
    % equilibria, the graphics tags, the field and the nullclines, a
    % parameter change, and a save and open round trip. Every test loads
    % pckern, so the suite needs the MEX binary.

    properties (Constant)
        MorrisLecar = "par I=100,phi=0.04" + newline + ...
            "par C=20,gL=2,gK=8,gCa=4.4" + newline + ...
            "par vL=-60,vK=-84,vCa=120" + newline + ...
            "par v1=-1.2,v2=18,v3=2,v4=30" + newline + ...
            "minf=0.5*(1+tanh((v-v1)/v2))" + newline + ...
            "winf=0.5*(1+tanh((v-v3)/v4))" + newline + ...
            "tauw=1/cosh((v-v3)/(2*v4))" + newline + ...
            "v'=(I-gL*(v-vL)-gK*w*(v-vK)-gCa*minf*(v-vCa))/C" + newline + ...
            "w'=phi*(winf-w)/tauw" + newline + ...
            "init v=-20,w=0.1" + newline + "done" + newline
        Rotation = "x'=y" + newline + "y'=-x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Spiral = "x'=-x+y" + newline + "y'=-x-y" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Saddle = "x'=x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        SkewSaddle = "x'=x+y" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Decay = "x'=-x" + newline + "y'=-2*y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Param = "par a=-1" + newline + "x'=a*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
        Forced = "x'=-x+sin(t)" + newline + "y'=-y" + newline + ...
            "init x=0,y=1" + newline + "done" + newline
        OneState = "x'=-x" + newline + "init x=1" + newline + "done" + newline
        Bistable = "x'=x-x^3" + newline + "y'=-y" + newline + ...
            "init x=0.5,y=0.5" + newline + "done" + newline
        Cubic = "par c=0.5" + newline + "x'=x-c*x^3" + newline + "y'=-y" + newline + ...
            "init x=0.5,y=0.5" + newline + "done" + newline
        Chain = "x'=-x" + newline + "y'=-2*y" + newline + "z'=z-z^3" + newline + ...
            "init x=0.2,y=0.2,z=0.5" + newline + "done" + newline
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + ...
            "x'=s*(y-x)" + newline + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
    end

    properties
        Dir
    end

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function [app, m] = makeApp(testCase, text, ev)
            if nargin < 3
                ev = "jit";
            end
            m = phasecont.Model.fromSource(text, Evaluator = ev);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
        end

        function s = scaledLength(~, app, dx, dy)
            % The length of (dx, dy) with each axis scaled by its range.
            w = app.Window;
            s = hypot(dx / (w(2) - w(1)), dy / (w(4) - w(3)));
        end

        function box = checkboxNamed(testCase, app, prefix)
            hs = findall(app.Figure, "Type", "uicheckbox");
            box = hs(arrayfun(@(h) startsWith(string(h.Text), prefix), hs));
            testCase.assertNumElements(box, 1, "one check box " + prefix);
        end

        function n = count(~, app, tag)
            n = numel(findobj(app.Axes, "Tag", tag));
        end
    end

    methods (Test)
        function optionsSetAxesRangeAndT(testCase)
            text = "@ total=200, xp=w, yp=v, xlo=0, xhi=0.8, ylo=-80, yhi=60" ...
                + newline + testCase.MorrisLecar;
            [app, m] = testCase.makeApp(text);
            [~, iv] = ismember("v", m.Variables);
            [~, iw] = ismember("w", m.Variables);
            testCase.verifyEqual(app.XIndex, iw);
            testCase.verifyEqual(app.YIndex, iv);
            testCase.verifyEqual(app.Window, [0 0.8 -80 60]);
            testCase.verifyEqual(app.T, 200);
            testCase.verifyEmpty(app.Notes);
            testCase.verifyEqual(app.Axes.XLim, [0 0.8]);
            testCase.verifyEqual(app.Axes.YLim, [-80 60]);
            testCase.verifyEqual(app.Axes.XLabel.String, 'w');
            testCase.verifyEqual(app.Axes.YLabel.String, 'v');
        end

        function windowDefaultsToInitWithoutOptions(testCase)
            app = testCase.makeApp(testCase.MorrisLecar);
            testCase.verifyEqual(app.XIndex, 1);
            testCase.verifyEqual(app.YIndex, 2);
            testCase.verifyEqual(app.Window, [-40 0 -0.9 1.1], AbsTol = 1e-12);
            testCase.verifyEmpty(app.T);
        end

        function badRangeFallsBackWithANote(testCase)
            text = "@ xlo=2, xhi=1" + newline + testCase.Rotation;
            app = testCase.makeApp(text);
            testCase.verifyEqual(app.Window, [0 2 -1 1]);
            testCase.verifyNotEmpty(app.Notes);
            testCase.verifyTrue(any(contains(app.Notes, "xlo")));
        end

        function unusedMethodOptionsAreNamed(testCase)
            text = "@ meth=rungekutta, dt=0.1, total=5, bound=100" + newline + testCase.Rotation;
            app = testCase.makeApp(text);
            testCase.verifyTrue(any(contains(app.Notes, "Dormand-Prince")));
            testCase.verifyTrue(any(contains(app.Notes, "meth")));
            testCase.verifyTrue(any(contains(app.Notes, "bound")));
            testCase.verifyEqual(app.T, 5);
        end

        function nonAutonomousModelGetsANote(testCase)
            app = testCase.makeApp(testCase.Forced);
            testCase.verifyTrue(any(contains(app.Notes, "uses t")));
        end

        function clickIntegratesFromThePointInTheChosenAxes(testCase)
            text = "@ total=200, xp=w, yp=v" + newline + testCase.MorrisLecar;
            app = testCase.makeApp(text);
            [~, iv] = ismember("v", app.Model.Variables);
            [~, iw] = ismember("w", app.Model.Variables);
            tr = app.clickAt(0.3, -10);
            testCase.verifyClass(tr, "phasecont.Trajectory");
            x0 = zeros(2, 1);
            x0(iw) = 0.3;
            x0(iv) = -10;
            testCase.verifyEqual(tr.X(1, :).', x0);
            testCase.verifyEqual(tr.T(end), 200, AbsTol = 1e-9);
            testCase.verifyEqual(testCase.count(app, "pc-trajectory"), 1);
            testCase.verifyEqual(testCase.count(app, "pc-start"), 1);
            testCase.verifyEqual(numel(app.Items), 1);
        end

        function closingTheWindowDuringAClickIsQuiet(testCase)
            % The window is closed while the click integrates. The run goes
            % on to its end and then finds the app deleted; the click
            % callback must return without an error.
            app = testCase.makeApp("@ total=2" + newline + testCase.Rotation);
            click = app.Axes.ButtonDownFcn;
            ax = app.Axes;
            closed = false;
            phasecont.internal.pollHook(@closeOnce);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            click(ax, []);
            testCase.verifyTrue(closed);
            testCase.verifyFalse(isvalid(app));

            function closeOnce(~, ~)
                if ~closed
                    closed = true;
                    delete(app);
                end
            end
        end

        function rotationClosesAfterOnePeriod(testCase)
            T = 2 * pi;
            text = sprintf("@ total=%.17g", T) + newline + testCase.Rotation;
            app = testCase.makeApp(text);
            tr = app.addTrajectory(1, 0);
            testCase.verifyEqual(tr.X(end, :), [1 0], AbsTol = 1e-6);
            h = findobj(app.Axes, "Tag", "pc-trajectory");
            testCase.verifyEqual(numel(h.XData), numel(tr.T));
        end

        function bothDirectionsGiveTwoTrajectories(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Decay);
            app.setDirection("Both");
            tr = app.addTrajectory(1, 1);
            testCase.verifyEqual(numel(tr), 2);
            testCase.verifyEqual(tr(1).X(end, 1), exp(-1), AbsTol = 1e-6);
            testCase.verifyEqual(tr(2).X(end, 1), exp(1), AbsTol = 1e-6);
            testCase.verifyEqual(tr(2).T(end), -1, AbsTol = 1e-9);
            testCase.verifyEqual(testCase.count(app, "pc-trajectory"), 2);
            testCase.verifyEqual(testCase.count(app, "pc-start"), 2);
        end

        function backwardDirectionRunsToMinusT(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Decay);
            app.setDirection("Backward");
            tr = app.addTrajectory(1, 1);
            testCase.verifyEqual(tr.T(end), -1, AbsTol = 1e-9);
            testCase.verifyEqual(tr.X(end, 2), exp(2), AbsTol = 1e-5);
        end

        function aModelWithoutTotalRunsWithTheDefaultT(testCase)
            % No @ total: a click runs with the default T = 20 of the app,
            % and T stays empty until it is given.
            app = testCase.makeApp(testCase.Rotation);
            tr = app.addTrajectory(1, 0);
            testCase.verifyEqual(tr.T(end), 20, AbsTol = 1e-9);
            testCase.verifyEmpty(app.T);
            app.setT(3);
            tr = app.addTrajectory(1, 0);
            testCase.verifyEqual(tr.T(end), 3, AbsTol = 1e-9);
        end

        function badTIsRejected(testCase)
            app = testCase.makeApp(testCase.Rotation);
            testCase.verifyError(@() app.setT(-1), "phasecont:app:badValue");
            testCase.verifyError(@() app.setT(NaN), "phasecont:app:badValue");
            testCase.verifyError(@() app.setT([1 2]), "phasecont:app:badValue");
            app.setT(4);
            app.setT([]);
            testCase.verifyEmpty(app.T);
        end

        function charIsNotANumberInTheNumericMethods(testCase)
            % setT refuses text with badValue; the other methods used to
            % turn a char into its character codes (app DEF-2).
            app = testCase.makeApp(testCase.Param);
            win = app.Window;
            par = app.Params;
            slice = app.Slice;
            testCase.verifyError(@() app.setWindow('abcd'), "phasecont:app:badValue");
            testCase.verifyError(@() app.setParameter("a", 'x'), "phasecont:app:badValue");
            testCase.verifyError(@() app.setSlice("x", 'x'), "phasecont:app:badValue");
            testCase.verifyError(@() app.addTrajectory('a', 'b'), "phasecont:app:badValue");
            testCase.verifyError(@() app.findEquilibrium('a', 'b'), "phasecont:app:badValue");
            testCase.verifyError(@() app.clickAt('a', 'b'), "phasecont:app:badValue");
            app.setClickMode("Equilibrium");
            testCase.verifyError(@() app.clickAt('a', 'b'), "phasecont:app:badValue");
            testCase.verifyEqual(app.Window, win);
            testCase.verifyEqual(app.Params, par);
            testCase.verifyEqual(app.Slice, slice);
            testCase.verifyEmpty(app.Items);
        end

        function numbersStillWorkInTheNumericMethods(testCase)
            app = testCase.makeApp(testCase.Param);
            app.setWindow([-3 3 -2 2]);
            testCase.verifyEqual(app.Window, [-3 3 -2 2]);
            app.setParameter("a", -2);
            testCase.verifyEqual(app.Params, -2);
            app.setSlice("y", 0.5);
            testCase.verifyEqual(app.Slice(2), 0.5);
            app.setT(1);
            tr = app.addTrajectory(1, 1);
            % x' = -2x, y' = -y: closed forms at t = 1.
            testCase.verifyEqual(tr(1).X(end, :), [exp(-2) exp(-1)], RelTol = 1e-6);
        end

        function stableEquilibriumGetsAFilledMarker(testCase)
            app = testCase.makeApp(testCase.Spiral);
            pt = app.findEquilibrium(0.5, 0.5);
            testCase.verifyClass(pt, "phasecont.Point");
            testCase.verifyEqual(pt.U, [0; 0], AbsTol = 1e-9);
            testCase.verifyLessThan(max(real(pt.Eigenvalues)), 0);
            h = findobj(app.Axes, "Tag", "pc-equilibrium-stable");
            testCase.verifyEqual(numel(h), 1);
            testCase.verifyEqual(h.MarkerFaceColor, [0 0 0]);
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-unstable"), 0);
        end

        function unstableEquilibriumGetsAnOpenMarker(testCase)
            app = testCase.makeApp(testCase.Saddle);
            pt = app.findEquilibrium(0.5, 0.5);
            testCase.verifyGreaterThan(max(real(pt.Eigenvalues)), 0);
            h = findobj(app.Axes, "Tag", "pc-equilibrium-unstable");
            testCase.verifyEqual(numel(h), 1);
            testCase.verifyEqual(h.MarkerFaceColor, 'none');
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-stable"), 0);
        end

        function aPointWithoutEigenvaluesIsNotDrawnAsStable(testCase)
            % A session file can hold an equilibrium whose eigenvalue
            % lists are empty. The app must not read "no eigenvalues" as
            % "all eigenvalues have negative real part".
            app = testCase.makeApp(testCase.Spiral);
            pt = app.findEquilibrium(0.5, 0.5);
            r = pt.Record;
            f = struct("Kind", r.Kind, "Problem", r.Problem, "Type", r.Type, ...
                "Free", r.Free, "Grid", r.Grid, "N", r.N, ...
                "ModelSha", r.ModelSha, "U0", r.U0, "P", r.P, ...
                "Result", struct("U", pt.U, "Eigenvalues", complex(zeros(0, 1))));
            bare = phasecont.Point(U = pt.U, P = pt.P, Label = "EP", ...
                Model = app.Model, Record = phasecont.internal.RunRecord(f));
            file = fullfile(testCase.Dir, "bare.pcsession.json");
            save(phasecont.Session(app.Model, {bare}), file);
            app2 = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(app2));
            testCase.verifyEqual(testCase.count(app2, "pc-equilibrium-stable"), 0);
            testCase.verifyEqual(testCase.count(app2, "pc-equilibrium-unstable"), 0);
            testCase.verifyEqual(testCase.count(app2, "pc-equilibrium-unknown"), 1);
        end

        function clickModeChoosesWhatAClickDoes(testCase)
            app = testCase.makeApp("@ total=2" + newline + testCase.Spiral);
            testCase.verifyClass(app.clickAt(0.5, 0.5), "phasecont.Trajectory");
            app.setClickMode("Equilibrium");
            testCase.verifyClass(app.clickAt(0.5, 0.5), "phasecont.Point");
            testCase.verifyEqual(numel(app.Items), 2);
            testCase.verifyError(@() app.setClickMode("Both"), ...
                "MATLAB:validators:mustBeMember");
        end

        function morrisLecarEquilibriumMatchesItsEigenvalues(testCase)
            app = testCase.makeApp(testCase.MorrisLecar);
            pt = app.findEquilibrium(-20, 0.1);
            if all(real(pt.Eigenvalues) < 0)
                tag = "pc-equilibrium-stable";
            else
                tag = "pc-equilibrium-unstable";
            end
            testCase.verifyEqual(testCase.count(app, tag), 1);
            f = app.Model.rhs(pt.U, app.Params);
            testCase.verifyLessThan(norm(f), 1e-8);
        end

        function fieldPointsAlongTheVectorField(testCase, Evaluator)
            app = testCase.makeApp(testCase.Rotation, Evaluator);
            app.showField(true);
            h = findobj(app.Axes, "Tag", "pc-field");
            testCase.assertEqual(numel(h), 1);
            X = h.XData;
            Y = h.YData;
            U = h.UData;
            V = h.VData;
            testCase.verifyEqual(size(X), [20 20]);
            % f = (y, -x): the arrow is parallel to it and not opposed.
            along = U .* Y + V .* (-X);
            across = U .* (-X) - V .* Y;
            testCase.verifyLessThan(max(abs(across(:))), 1e-9);
            testCase.verifyGreaterThanOrEqual(min(along(:)), 0);
            % Every arrow has the same length: the field is normalized.
            len = hypot(U, V);
            testCase.verifyEqual(len, len(1) * ones(size(len)), AbsTol = 1e-12);
            app.showField(false);
            testCase.verifyEqual(testCase.count(app, "pc-field"), 0);
        end

        function fieldHeadsStayShortOnUnequalAxisRanges(testCase)
            % Morris-Lecar spans 140 in v and 0.65 in w. The arrow heads are
            % built in the metric where each axis is scaled by its range, so
            % each barb is a fixed fraction of its shaft there and points
            % back along it. quiver builds heads in data units, where they
            % turn into lines across the whole plot (fixed in 1.0.2).
            text = "@ xp=v, yp=w, xlo=-80, xhi=60, ylo=-0.05, yhi=0.6" ...
                + newline + testCase.MorrisLecar;
            app = testCase.makeApp(text);
            app.showField(true);
            q = findobj(app.Axes, "Tag", "pc-field");
            testCase.assertEqual(numel(q), 1);
            testCase.verifyEqual(string(q.ShowArrowHead), "off");
            h = findobj(app.Axes, "Tag", "pc-field-head");
            testCase.assertEqual(numel(h), 1);
            w = app.Window;
            sx = w(2) - w(1);
            sy = w(4) - w(3);
            X = q.XData(:); Y = q.YData(:); U = q.UData(:); V = q.VData(:);
            good = hypot(U, V) > 0;
            testCase.assertGreaterThan(nnz(good), 300);
            hx = reshape(h.XData, 4, []);
            hy = reshape(h.YData, 4, []);
            testCase.assertEqual(size(hx, 2), nnz(good));
            testCase.verifyTrue(all(isnan(hx(4, :))) && all(isnan(hy(4, :))));
            % The middle vertex of each head is the tip of its shaft.
            testCase.verifyEqual(hx(2, :).', X(good) + U(good), AbsTol = 1e-9 * sx);
            testCase.verifyEqual(hy(2, :).', Y(good) + V(good), AbsTol = 1e-9 * sy);
            shaft = hypot(U(good) / sx, V(good) / sy).';
            for k = [1 3]
                bx = (hx(k, :) - hx(2, :)) / sx;
                by = (hy(k, :) - hy(2, :)) / sy;
                len = hypot(bx, by);
                testCase.verifyEqual(len, 0.3 * shaft, RelTol = 1e-9);
                % The barb points back along the shaft, 25 degrees off it.
                c = -(bx .* U(good).' / sx + by .* V(good).' / sy) ./ (len .* shaft);
                testCase.verifyEqual(c, cosd(25) * ones(size(c)), AbsTol = 1e-9);
            end
            app.showField(false);
            testCase.verifyEqual(testCase.count(app, "pc-field-head"), 0);
        end

        function nullclinesLieOnTheZeroSetsOfTheField(testCase, Evaluator)
            app = testCase.makeApp(testCase.Rotation, Evaluator);
            app.showNullclines(true);
            h = findobj(app.Axes, "Tag", "pc-nullcline");
            testCase.assertEqual(numel(h), 2);
            names = string(arrayfun(@(g) string(g.UserData), h));
            hx = h(names == "x");
            hy = h(names == "y");
            % x' = y vanishes on y = 0 and y' = -x on x = 0.
            testCase.verifyEqual(max(abs(hx.YData), [], "omitnan"), 0, AbsTol = 1e-9);
            testCase.verifyEqual(max(abs(hy.XData), [], "omitnan"), 0, AbsTol = 1e-9);
            testCase.verifyTrue(any(~isnan(hx.XData)));
            testCase.verifyTrue(any(~isnan(hy.YData)));
            app.showNullclines(false);
            testCase.verifyEqual(testCase.count(app, "pc-nullcline"), 0);
        end

        function morrisLecarNullclinesCrossAtTheEquilibrium(testCase)
            text = "@ xlo=-80, xhi=60, ylo=-0.1, yhi=0.9" + newline + testCase.MorrisLecar;
            app = testCase.makeApp(text);
            app.showNullclines(true);
            h = findobj(app.Axes, "Tag", "pc-nullcline");
            testCase.verifyEqual(numel(h), 2);
            for k = 1:numel(h)
                testCase.verifyTrue(any(~isnan(h(k).XData)), ...
                    "nullcline " + string(h(k).UserData) + " is empty");
            end
            % The nullclines cross at the equilibrium (nullcline refinement
            % in the P7b list of docs/SPEC.md). Each finite vertex of the
            % nullcline of variable k has f_k = 0 to the bisection error
            % G h 2^-34, with G h <= 1.04 for v' and 2.0e-3 for w' (the
            % derivation is in NullclineTest.morrisLecarNullclines...):
            % the bounds are 1.5 times that, 9.1e-11 and 1.8e-13.
            % The nearest vertex to the Newton equilibrium is within two
            % cells (window fractions: 2/100).
            pt = app.findEquilibrium(-20, 0.1);
            E = pt.U(:);
            GH = [1.04 2.0e-3];
            for k = 1:numel(h)
                v = find(app.Model.Variables == string(h(k).UserData));
                V = [h(k).XData(:) h(k).YData(:)];
                V = V(all(isfinite(V), 2), :);
                F = app.Model.rhs(V.', app.Params);
                testCase.verifyLessThan(max(abs(F(v, :))), 1.5 * GH(v) * 2^-34);
                d = hypot((V(:, 1) - E(1)) / 140, (V(:, 2) - E(2)) / 1);
                testCase.verifyLessThan(min(d), 2 / 100);
            end
        end

        function parameterChangeRemovesRunsAndRedrawsTheField(testCase)
            app = testCase.makeApp("@ total=2" + newline + testCase.Param);
            app.showField(true);
            app.addTrajectory(1, 1);
            app.findEquilibrium(0.5, 0.5);
            testCase.verifyEqual(numel(app.Items), 2);
            before = findobj(app.Axes, "Tag", "pc-field");
            u0 = before.UData;
            app.setParameter("a", 1);
            testCase.verifyEqual(app.Params, 1);
            testCase.verifyEmpty(app.Items);
            testCase.verifyEqual(testCase.count(app, "pc-trajectory"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-start"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-stable") ...
                + testCase.count(app, "pc-equilibrium-unstable"), 0);
            after = findobj(app.Axes, "Tag", "pc-field");
            testCase.verifyEqual(numel(after), 1);
            testCase.verifyNotEqual(after.UData, u0);
            % The next run uses the new value: x' = x grows.
            tr = app.addTrajectory(1, 1);
            testCase.verifyEqual(tr.X(end, 1), exp(2), AbsTol = 1e-5);
            testCase.verifyEqual(tr.P, 1);
        end

        function unknownParameterIsAnError(testCase)
            app = testCase.makeApp(testCase.Param);
            testCase.verifyError(@() app.setParameter("b", 1), ...
                "phasecont:app:unknownParameter");
            testCase.verifyError(@() app.setParameter("a", Inf), ...
                "MATLAB:validators:mustBeFinite");
        end

        function otherAxesUseTheSliceValues(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Three);
            app.setAxes("x", "z");
            testCase.verifyEqual([app.XIndex app.YIndex], [1 3]);
            testCase.verifyEqual(app.Axes.XLabel.String, 'x');
            testCase.verifyEqual(app.Axes.YLabel.String, 'z');
            tr = app.addTrajectory(0.5, 0.25);
            testCase.verifyEqual(tr.X(1, :), [0.5 1 0.25]);
            app.setSlice("y", 2);
            tr = app.addTrajectory(0.5, 0.25);
            testCase.verifyEqual(tr.X(1, :), [0.5 2 0.25]);
            testCase.verifyEqual(tr.X(end, 2), 2 * exp(-2), AbsTol = 1e-6);
            h = findobj(app.Axes, "Tag", "pc-trajectory");
            testCase.verifyEqual(numel(h), 2);
        end

        function axisAndSliceErrors(testCase)
            app = testCase.makeApp(testCase.Three);
            testCase.verifyError(@() app.setAxes("x", "x"), ...
                "phasecont:app:sameAxes");
            testCase.verifyError(@() app.setAxes("x", "q"), ...
                "phasecont:app:unknownVariable");
            testCase.verifyError(@() app.setSlice("q", 1), ...
                "phasecont:app:unknownVariable");
        end

        function windowChangesTheViewOnly(testCase)
            app = testCase.makeApp(testCase.Rotation);
            app.setWindow([-3 3 -2 2]);
            testCase.verifyEqual(app.Axes.XLim, [-3 3]);
            testCase.verifyEqual(app.Axes.YLim, [-2 2]);
            testCase.verifyError(@() app.setWindow([1 1 0 1]), ...
                "phasecont:app:badWindow");
            testCase.verifyEqual(app.Window, [-3 3 -2 2]);
        end

        function nonAutonomousModelRunsButHasNoFieldOrEquilibria(testCase)
            app = testCase.makeApp("@ total=5" + newline + testCase.Forced);
            tr = app.addTrajectory(0, 1);
            testCase.verifyEqual(tr.T(end), 5, AbsTol = 1e-9);
            % x' = -x + sin t with x(0) = 0 has the exact solution below.
            t = 5;
            exact = (sin(t) - cos(t) + exp(-t)) / 2;
            testCase.verifyEqual(tr.X(end, 1), exact, AbsTol = 1e-6);
            testCase.verifyError(@() app.showField(true), ...
                "phasecont:app:nonAutonomous");
            testCase.verifyError(@() app.showNullclines(true), ...
                "phasecont:app:nonAutonomous");
            testCase.verifyError(@() app.findEquilibrium(0, 0), ...
                "phasecont:app:nonAutonomous");
            testCase.verifyEqual(testCase.count(app, "pc-field"), 0);
        end

        function saddleClickShowsTypeAndEigenvectors(testCase)
            % SPEC 8ac test 4: the type in the status and the two
            % eigenvector lines of a 2D saddle.
            app = testCase.makeApp(testCase.Saddle);
            app.findEquilibrium(0.2, -0.1);
            testCase.verifyTrue(contains(app.Status, "Type: saddle."), app.Status);
            testCase.verifyTrue(contains(app.Status, "J = [1 0;0 -1]."), app.Status);
            h = findobj(app.Axes, "Tag", "pc-eigenvector");
            testCase.verifyNumElements(h, 2);
            % The eigenvectors of diag(1, -1) are the axes, up to sign.
            d = sortrows(abs(vertcat(h.UserData)));
            testCase.verifyEqual(d, [0 1; 1 0], AbsTol = 1e-12);
            for k = 1:2
                dx = diff(h(k).XData);
                dy = diff(h(k).YData);
                testCase.verifyEqual(testCase.scaledLength(app, dx, dy), 0.2, RelTol = 1e-12);
                testCase.verifyEqual(abs([dx dy] / hypot(dx, dy)), ...
                    abs(h(k).UserData), AbsTol = 1e-12);
            end
            % Swapping the axes redraws the items, and the lines with them.
            app.setAxes("y", "x");
            testCase.verifyEqual(testCase.count(app, "pc-eigenvector"), 2);
            app.clear();
            testCase.verifyEqual(testCase.count(app, "pc-eigenvector"), 0);
        end

        function saddleEigenvectorsFollowTheAxes(testCase)
            % J = [1 1; 0 -1] has the eigenvectors (1, 0) and (1, -2)/sqrt(5),
            % which are not symmetric under a swap of the axes.
            app = testCase.makeApp(testCase.SkewSaddle);
            app.findEquilibrium(0.1, -0.1);
            testCase.verifyTrue(contains(app.Status, "Type: saddle."), app.Status);
            [V, ~] = eig([1 1; 0 -1]);
            for swap = [false true]
                if swap
                    app.setAxes("y", "x");
                    want = V([2 1], :);
                else
                    want = V;
                end
                want = want ./ vecnorm(want);
                h = findobj(app.Axes, "Tag", "pc-eigenvector");
                testCase.verifyNumElements(h, 2);
                for k = 1:2
                    d = h(k).UserData;
                    dx = diff(h(k).XData);
                    dy = diff(h(k).YData);
                    testCase.verifyEqual([dx dy] / hypot(dx, dy), d, AbsTol = 1e-12);
                    % Each line is one of the eigenvectors, up to sign.
                    err = min([vecnorm(want - d.'), vecnorm(want + d.')]);
                    testCase.verifyLessThan(err, 1e-12);
                end
            end
        end

        function eigenvectorsScaleWithEachAxis(testCase)
            % On a window 8 wide and 1 high, each side still spans one
            % tenth of the window in scaled units, and setWindow resizes
            % lines that are already drawn.
            app = testCase.makeApp(testCase.SkewSaddle);
            app.findEquilibrium(0.1, -0.1);
            app.setWindow([-4 4 -0.5 0.5]);
            h = findobj(app.Axes, "Tag", "pc-eigenvector");
            testCase.verifyNumElements(h, 2);
            for k = 1:2
                dx = diff(h(k).XData);
                dy = diff(h(k).YData);
                testCase.verifyEqual(testCase.scaledLength(app, dx, dy), 0.2, RelTol = 1e-12);
                % One tenth of 8 and of 1 on each side of the origin.
                testCase.verifyLessThanOrEqual(max(abs(h(k).XData)), 0.8 + 1e-12);
                testCase.verifyLessThanOrEqual(max(abs(h(k).YData)), 0.1 + 1e-12);
            end
        end

        function spiralClickShowsTypeAndRotation(testCase)
            % x' = -x + y, y' = -x - y: J21 = -1, so clockwise in (x, y).
            app = testCase.makeApp(testCase.Spiral);
            app.findEquilibrium(0.1, 0.1);
            testCase.verifyTrue(contains(app.Status, ...
                "Type: stable spiral, clockwise."), app.Status);
            testCase.verifyEqual(testCase.count(app, "pc-eigenvector"), 0);
            app.setAxes("y", "x");
            app.findEquilibrium(0.1, 0.1);
            testCase.verifyTrue(contains(app.Status, ...
                "Type: stable spiral, counterclockwise."), app.Status);
        end

        function clickStatusWordComesFromTheClassification(testCase)
            % The word after the colon is the one of classify: "stable" or
            % "unstable" when the point is hyperbolic and "marginal
            % (non-hyperbolic)" when it is not. A center has largest real
            % part 0, which the old rule read as "unstable".
            % x' = y, y' = -x: eigenvalues +-i, a center, so the word is
            % "marginal (non-hyperbolic)" and no bare "unstable" is in the text.
            app = testCase.makeApp(testCase.Rotation);
            app.findEquilibrium(0.3, 0.2);
            testCase.verifyTrue(contains(app.Status, ...
                ": marginal (non-hyperbolic), largest real part"), app.Status);
            testCase.verifyTrue(contains(app.Status, "Type: center"), app.Status);
            testCase.verifyFalse(contains(app.Status, "unstable"), app.Status);
            % x' = x, y' = -y: eigenvalues 1 and -1, a saddle.
            app = testCase.makeApp(testCase.Saddle);
            app.findEquilibrium(0.2, -0.1);
            testCase.verifyTrue(contains(app.Status, ": unstable, largest real part"), ...
                app.Status);
            % x' = -x + y, y' = -x - y: eigenvalues -1 +- i, a stable spiral.
            app = testCase.makeApp(testCase.Spiral);
            app.findEquilibrium(0.1, 0.1);
            testCase.verifyTrue(contains(app.Status, ": stable, largest real part"), ...
                app.Status);
            testCase.verifyFalse(contains(app.Status, "unstable"), app.Status);
            % x' = -x, y' = -2y, z' = -3z: a stable node in three dimensions.
            app = testCase.makeApp(testCase.Three);
            app.findEquilibrium(0.1, 0.1);
            testCase.verifyTrue(contains(app.Status, ": stable, largest real part"), ...
                app.Status);
        end

        function aMarginalPointHasAnOpenMarker(testCase)
            % The marker agrees with the status word. x' = -1e-15 x - y,
            % y' = x has the eigenvalues -5e-16 +- i (real part below 0, so the
            % engine's eigenvalues alone would give a filled marker), but the
            % trace -1e-15 is inside the band c s = 6e-14 of the classification:
            % a center, status "marginal (non-hyperbolic)", open marker. The
            % exact center x' = y, y' = -x is open too.
            near = "x'=-1e-15*x-y" + newline + "y'=x" + newline + ...
                "init x=1,y=0" + newline + "done" + newline;
            for text = [near, testCase.Rotation]
                app = testCase.makeApp(text);
                app.findEquilibrium(0.3, 0.2);
                testCase.verifyTrue(contains(app.Status, ": marginal (non-hyperbolic),"), ...
                    app.Status);
                testCase.verifyEqual(testCase.count(app, "pc-equilibrium-stable"), 0);
                testCase.verifyEqual(testCase.count(app, "pc-equilibrium-unstable"), 1);
                h = findobj(app.Axes, "Tag", "pc-equilibrium-unstable");
                testCase.verifyEqual(h.MarkerFaceColor, 'none');
            end
        end

        function threeStateClickShowsTypeAndJacobian(testCase)
            app = testCase.makeApp(testCase.Three);
            app.findEquilibrium(0.1, 0.1);
            testCase.verifyTrue(contains(app.Status, ...
                "Type: stable node (3 stable, 0 unstable)."), app.Status);
            testCase.verifyTrue(contains(app.Status, "J = [-1 0 0;0 -2 0;0 0 -3]."), app.Status);
        end

        function clearRemovesEveryItem(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Spiral);
            app.addTrajectory(1, 0);
            app.findEquilibrium(0.5, 0.5);
            app.clear();
            testCase.verifyEmpty(app.Items);
            testCase.verifyEqual(testCase.count(app, "pc-trajectory"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-start"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-stable"), 0);
        end

        function aOneStateModelOpensAsThePhaseLine(testCase)
            m = phasecont.Model.fromSource(testCase.OneState);
            testCase.addTeardown(@() delete(m));
            % One variable opens as the phase line, x' against x.
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x");
            testCase.verifyEqual(string(app.Axes.YLabel.String), "x'");
            testCase.verifyEqual(testCase.count(app, "pc-line-graph"), 1);
        end

        function aBadSourceIsRejected(testCase)
            testCase.verifyError(@() phasecont.app.PhasePlane(42), ...
                "phasecont:app:badSource");
        end

        function sessionRoundTripKeepsTheItems(testCase)
            text = "@ total=100, xp=w, yp=v" + newline + testCase.MorrisLecar;
            app = testCase.makeApp(text);
            tr = app.addTrajectory(0.3, -10);
            pt = app.findEquilibrium(-20, 0.1);
            file = fullfile(testCase.Dir, "app.pcsession.json");
            app.saveSession(file);
            testCase.assertTrue(isfile(file));

            app2 = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(app2));
            testCase.assertEqual(numel(app2.Items), 2);
            testCase.verifyEqual(app2.Items{1}.X, tr.X);
            testCase.verifyEqual(app2.Items{1}.T, tr.T);
            testCase.verifyEqual(app2.Items{2}.U, pt.U);
            testCase.verifyEqual(app2.XIndex, app.XIndex);
            testCase.verifyEqual(app2.YIndex, app.YIndex);
            testCase.verifyEqual(app2.T, 100);
            testCase.verifyEqual(testCase.count(app2, "pc-trajectory"), 1);
            testCase.verifyEqual(testCase.count(app2, "pc-start"), 1);
            testCase.verifyEqual(testCase.count(app2, "pc-equilibrium-stable") ...
                + testCase.count(app2, "pc-equilibrium-unstable"), 1);
        end

        function openSessionReplacesTheModelAndTheItems(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Spiral);
            app.addTrajectory(1, 0);
            app.findEquilibrium(0.5, 0.5);
            file = fullfile(testCase.Dir, "spiral.pcsession.json");
            app.saveSession(file);

            other = testCase.makeApp("@ total=1" + newline + testCase.Three);
            other.addTrajectory(1, 1);
            testCase.verifyEqual(numel(other.Model.Variables), 3);
            other.openSession(file);
            testCase.verifyEqual(other.Model.Variables, ["x" "y"]);
            testCase.verifyEqual(numel(other.Items), 2);
            testCase.verifyEqual(other.T, 1);
            testCase.verifyEqual(testCase.count(other, "pc-trajectory"), 1);
            testCase.verifyEqual(testCase.count(other, "pc-equilibrium-stable"), 1);
            % A run in the opened model works.
            tr = other.addTrajectory(1, 0);
            testCase.verifyEqual(size(tr.X, 2), 2);
            testCase.verifyEqual(numel(other.Items), 3);
        end

        function openedSessionKeepsItsParameterValues(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Param);
            app.setParameter("a", -3);
            app.addTrajectory(1, 1);
            file = fullfile(testCase.Dir, "param.pcsession.json");
            app.saveSession(file);
            app2 = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(app2));
            testCase.verifyEqual(app2.Params, -3);
        end

        function closingTheFigureFreesAnOwnedModel(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Spiral);
            app.addTrajectory(1, 0);
            file = fullfile(testCase.Dir, "close.pcsession.json");
            app.saveSession(file);
            app2 = phasecont.app.PhasePlane(file, Visible = "off");
            m2 = app2.Model;
            fig = app2.Figure;
            delete(app2);
            testCase.verifyFalse(isvalid(fig));
            testCase.verifyFalse(isvalid(m2));
        end

        % ---- automatic equilibria ----

        function autoEquilibriaOfABistableModel(testCase)
            % x' = x - x^3, y' = -y: a saddle at 0 (J = diag(1, -1)) and
            % stable nodes at (+-1, 0) (J = diag(-2, -1)).
            app = testCase.makeApp(testCase.Bistable);
            app.setWindow([-2 2 -2 2]);
            testCase.verifyTrue(app.EquilibriaOn);
            pts = app.AutoEquilibria;
            testCase.assertNumElements(pts, 3);
            [~, order] = sort(arrayfun(@(p) p.U(1), pts));
            pts = pts(order);
            testCase.verifyEqual([pts.U].', [-1 0; 0 0; 1 0], AbsTol = 1e-8);
            testCase.verifyEqual([pts.Type], ["stable node" "saddle" "stable node"]);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 3);
            testCase.verifyEqual(testCase.count(app, "pc-auto-label"), 3);
            % Filled when stable, open otherwise.
            marks = findobj(app.Axes, "Tag", "pc-auto-equilibrium");
            [~, o] = sort(arrayfun(@(h) h.XData, marks));
            marks = marks(o);
            testCase.verifyNotEqual(string(marks(1).MarkerFaceColor), "none");
            testCase.verifyEqual(string(marks(2).MarkerFaceColor), "none");
            testCase.verifyNotEqual(string(marks(3).MarkerFaceColor), "none");
            labels = findobj(app.Axes, "Tag", "pc-auto-label");
            [~, o] = sort(arrayfun(@(h) h.Position(1), labels));
            labels = labels(o);
            testCase.verifyTrue(contains(string(labels(2).String), "saddle"));
            testCase.verifyTrue(contains(string(labels(1).String), "stable node"));
            % The list in the left panel.
            tbl = findobj(app.Figure, "Tag", "pc-auto-table");
            testCase.assertNumElements(tbl, 1);
            d = tbl.Data;
            testCase.verifyEqual(size(d), [3 3]);
            testCase.verifyEqual(sort(string(d(:, 3))).', sort([pts.Type]));
        end

        function autoEquilibriaOfAMorrisLecarRestState(testCase)
            [app, m] = testCase.makeApp(testCase.MorrisLecar);
            app.setWindow([-80 60 -0.05 0.6]);
            pts = app.AutoEquilibria;
            testCase.assertNumElements(pts, 1);
            u = pts.U;
            p = m.ParameterValues;
            % An equilibrium: the right-hand side vanishes.
            testCase.verifyLessThan(norm(m.rhs(u, p)), 1e-8);
            % Its type from a Jacobian of central differences.
            J = zeros(2);
            for k = 1:2
                h = 1e-5 * max(1, abs(u(k)));
                e = zeros(2, 1);
                e(k) = h;
                J(:, k) = (m.rhs(u + e, p) - m.rhs(u - e, p)) / (2 * h);
            end
            ev = eig(J);
            if all(real(ev) < 0)
                testCase.verifyTrue(startsWith(pts.Type, "stable"));
            elseif all(real(ev) > 0)
                testCase.verifyTrue(startsWith(pts.Type, "unstable"));
            else
                testCase.verifyEqual(pts.Type, "saddle");
            end
            testCase.verifyTrue(all(u(1) >= -80 & u(1) <= 60 & u(2) >= -0.05 & u(2) <= 0.6));
        end

        function autoEquilibriaOfALinearCenterAndSpiral(testCase)
            app = testCase.makeApp(testCase.Rotation);
            app.setWindow([-2 2 -2 2]);
            testCase.assertNumElements(app.AutoEquilibria, 1);
            testCase.verifyEqual(app.AutoEquilibria.Type, "center");
            testCase.verifyEqual(app.AutoEquilibria.U, [0; 0], AbsTol = 1e-9);
            % A center is not drawn filled.
            h = findobj(app.Axes, "Tag", "pc-auto-equilibrium");
            testCase.verifyEqual(string(h.MarkerFaceColor), "none");
            app2 = testCase.makeApp(testCase.Spiral);
            app2.setWindow([-2 2 -2 2]);
            testCase.assertNumElements(app2.AutoEquilibria, 1);
            testCase.verifyEqual(app2.AutoEquilibria.Type, "stable spiral");
            h = findobj(app2.Axes, "Tag", "pc-auto-equilibrium");
            testCase.verifyNotEqual(string(h.MarkerFaceColor), "none");
        end

        function showEquilibriaTogglesTheSearch(testCase)
            app = testCase.makeApp(testCase.Bistable);
            app.setWindow([-2 2 -2 2]);
            app.showEquilibria(false);
            testCase.verifyFalse(app.EquilibriaOn);
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-auto-label"), 0);
            tbl = findobj(app.Figure, "Tag", "pc-auto-table");
            testCase.verifyEmpty(tbl.Data);
            % Off stays off through a window change.
            app.setWindow([-3 3 -3 3]);
            testCase.verifyEmpty(app.AutoEquilibria);
            app.showEquilibria(true);
            testCase.verifyTrue(app.EquilibriaOn);
            testCase.verifyNumElements(app.AutoEquilibria, 3);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 3);
        end

        function autoEquilibriaRerunAfterChanges(testCase)
            % x' = x - c x^3 has the equilibria 0 and +-1/sqrt(c).
            app = testCase.makeApp(testCase.Cubic);
            app.setWindow([-3 3 -2 2]);
            n0 = app.SearchCount;
            xs = @() sort(arrayfun(@(p) p.U(1), app.AutoEquilibria));
            testCase.verifyEqual(xs(), [-sqrt(2) 0 sqrt(2)], AbsTol = 1e-8);
            % A parameter change.
            app.setParameter("c", 4);
            testCase.verifyGreaterThan(app.SearchCount, n0);
            testCase.verifyEqual(xs(), [-0.5 0 0.5], AbsTol = 1e-8);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 3);
            % A window change keeps only the points inside.
            n1 = app.SearchCount;
            app.setWindow([0.25 3 -2 2]);
            testCase.verifyGreaterThan(app.SearchCount, n1);
            testCase.verifyEqual(xs(), 0.5, AbsTol = 1e-8);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 1);
        end

        function autoEquilibriaRerunAfterSliceAndAxes(testCase)
            % x'=-x, y'=-2y, z'=z-z^3: the equilibria are (0, 0, z) for
            % z = -1, 0, 1, whichever pair of variables is plotted.
            app = testCase.makeApp(testCase.Chain);
            app.setAxes("y", "z");
            app.setWindow([-2 2 -2 2]);
            testCase.verifyNumElements(app.AutoEquilibria, 3);
            n0 = app.SearchCount;
            app.setSlice("x", 0.1);
            testCase.verifyGreaterThan(app.SearchCount, n0);
            % x is still driven to 0, so the three equilibria remain.
            testCase.verifyNumElements(app.AutoEquilibria, 3);
            n1 = app.SearchCount;
            app.setAxes("x", "y");
            testCase.verifyGreaterThan(app.SearchCount, n1);
            % Plotted in (x, y), z starts at its slice value 0.5 in every
            % start, so Newton reaches one of z = +-1 and only that one.
            testCase.assertNumElements(app.AutoEquilibria, 1);
            u = app.AutoEquilibria.U;
            testCase.verifyEqual(u(1:2), [0; 0], AbsTol = 1e-8);
            testCase.verifyEqual(abs(u(3)), 1, AbsTol = 1e-8);
        end

        function aPlainClickDoesNotRerunTheSearch(testCase)
            app = testCase.makeApp("@ total=2" + newline + testCase.Bistable);
            app.setWindow([-2 2 -2 2]);
            n0 = app.SearchCount;
            before = app.AutoEquilibria;
            app.clickAt(0.3, 0.3);
            app.setClickMode("Equilibrium");
            pt = app.clickAt(0.9, 0.2);
            testCase.verifyEqual(app.SearchCount, n0);
            testCase.verifyEqual(app.AutoEquilibria, before);
            % The click mode still marks the point with its own tags.
            testCase.verifyEqual(pt.U, [1; 0], AbsTol = 1e-8);
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-stable"), 1);
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 3);
            app.clear();
            testCase.verifyEqual(app.SearchCount, n0);
        end

        function aNonAutonomousModelHasNoAutoEquilibria(testCase)
            app = testCase.makeApp(testCase.Forced);
            testCase.verifyFalse(app.EquilibriaOn);
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.verifyEqual(app.SearchCount, 0);
            testCase.verifyError(@() app.showEquilibria(true), ...
                "phasecont:app:nonAutonomous");
            box = findobj(app.Figure, "Tag", "pc-auto-box");
            testCase.assertNumElements(box, 1);
            testCase.verifyEqual(string(box.Enable), "off");
            testCase.verifyTrue(contains(string(box.Text), "uses t"));
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 0);
            % Turning it off is not an error.
            app.showEquilibria(false);
        end

        function aFailedSearchGoesToTheStatusLine(testCase)
            [app, m] = testCase.makeApp(testCase.Bistable);
            % Free the engine handle but keep the object, so the next
            % engine call fails.
            phasecont.internal.gateway("free", m.Id);
            app.setWindow([-3 3 -3 3]);
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.verifyTrue(contains(app.Status, "Equilibrium search failed"));
            testCase.verifyEqual(testCase.count(app, "pc-auto-equilibrium"), 0);
        end

        function autoEquilibriaSearchIsFast(testCase)
            [app, ~] = testCase.makeApp(testCase.MorrisLecar);
            app.setWindow([-80 60 -0.05 0.6]);
            app.showEquilibria(false);
            app.showEquilibria(true);
            t = zeros(1, 5);
            for k = 1:5
                app.showEquilibria(false);
                tic;
                app.showEquilibria(true);
                t(k) = toc;
            end
            fprintf("auto equilibria, Morris-Lecar, 25x25 starts: median %.0f ms\n", 1e3 * median(t));
            testCase.verifyLessThan(median(t), 1);
        end

        function drawingsAreVisibleOnTheTheme(testCase)
            % The click markers and the saddle eigenvectors are black on the
            % light theme and white on the dark one, so they stay visible.
            for thm = ["light" "dark"]
                app = testCase.makeApp(testCase.SkewSaddle);
                testCase.assumeTrue(isprop(app.Figure, "Theme"), ...
                    "needs a uifigure with a Theme property");
                theme(app.Figure, thm);
                drawnow;
                app.setClickMode("Equilibrium");
                app.clickAt(0.2, 0.1);
                fg = double(thm == "dark") * [1 1 1];
                for tag = ["pc-equilibrium-unstable" "pc-eigenvector"]
                    h = findobj(app.Axes, "Tag", tag);
                    testCase.assertNotEmpty(h, tag);
                    for k = 1:numel(h)
                        testCase.verifyEqual(h(k).Color, fg, thm + " " + tag);
                    end
                end
                app3 = testCase.makeApp(testCase.Decay);
                theme(app3.Figure, thm);
                drawnow;
                app3.setClickMode("Equilibrium");
                app3.clickAt(0.2, 0.1);
                h = findobj(app3.Axes, "Tag", "pc-equilibrium-stable");
                testCase.assertNumElements(h, 1);
                testCase.verifyEqual(h.Color, double(thm == "dark") * [1 1 1], thm + " stable edge");
                testCase.verifyEqual(h.MarkerFaceColor, double(thm == "dark") * [1 1 1], thm + " stable face");
            end
        end

        % ---- 3D mode (1.0.2) ----

        function threeDControlsNeedThreeVariables(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            dd = findobj(app.Figure, "Tag", "pc-z-axis");
            testCase.assertNumElements(dd, 1);
            testCase.verifyEqual(string(dd.Items), ["(none)" "z"]);
            testCase.verifyEqual(string(dd.Value), "(none)");
            testCase.verifyEqual(string(dd.Enable), "on");
            testCase.verifyEqual(app.ZIndex, 0);
            for tag = ["pc-z-from" "pc-z-to"]
                f = findobj(app.Figure, "Tag", tag);
                testCase.assertNumElements(f, 1);
                testCase.verifyEqual(string(f.Enable), "off", tag);
            end
            two = testCase.makeApp(testCase.Saddle);
            dd = findobj(two.Figure, "Tag", "pc-z-axis");
            testCase.verifyEqual(string(dd.Enable), "off");
            testCase.verifyError(@() two.setZAxis("x"), "phasecont:app:threeD");
            testCase.verifyError(@() app.setZAxis("x"), "phasecont:app:sameAxes");
            testCase.verifyError(@() app.setZAxis("q"), "phasecont:app:unknownVariable");
        end

        function aMapHasNoThreeDMode(testCase)
            src = "x(t+1)=0.5*x" + newline + "y(t+1)=0.5*y" + newline ...
                + "z(t+1)=0.5*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline;
            app = testCase.makeApp(src);
            dd = findobj(app.Figure, "Tag", "pc-z-axis");
            testCase.verifyEqual(string(dd.Enable), "off");
            testCase.verifyError(@() app.setZAxis("z"), "phasecont:app:threeD");
        end

        function zAxisShowsAThreeDViewAndNoneRestoresTheTwoDView(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.showNullclines(true);
            ax = app.Axes;
            before = struct("view", ax.View, "xl", ax.XLim, "yl", ax.YLim, ...
                "color", ax.Color, "inter", numel(ax.Interactions));
            app.setZAxis("z");
            app.setZWindow([0 50]);
            testCase.verifyEqual(app.ZIndex, 3);
            testCase.verifyEqual(app.ZWindow, [0 50]);
            testCase.verifyEqual(ax.View, [-37.5 30]);
            testCase.verifyEqual(ax.ZLim, [0 50]);
            testCase.verifyEqual(ax.XLim, [-20 20]);
            testCase.verifyEqual(ax.YLim, [-25 25]);
            testCase.verifyEqual(string([ax.XLabel.String ax.YLabel.String ax.ZLabel.String]), "xyz");
            % The nullclines are off, and the box says why.
            testCase.verifyEqual(testCase.count(app, "pc-nullcline"), 0);
            box = testCase.checkboxNamed(app, "Nullclines");
            testCase.verifyEqual(string(box.Enable), "off");
            testCase.verifyTrue(any(contains(app.Notes, "3D")));
            testCase.verifyError(@() app.showNullclines(true), "phasecont:app:threeD");
            % Rotation is available.
            testCase.verifyNotEmpty(ax.Interactions);
            app.setZAxis("(none)");
            testCase.verifyEqual(app.ZIndex, 0);
            testCase.verifyEqual(ax.View, before.view);
            testCase.verifyEqual(ax.XLim, before.xl);
            testCase.verifyEqual(ax.YLim, before.yl);
            testCase.verifyEqual(ax.Color, before.color);
            testCase.verifyEqual(numel(ax.Interactions), before.inter);
            testCase.verifyEmpty(char(ax.ZLabel.String));
            testCase.verifyFalse(any(contains(app.Notes, "3D")));
            testCase.verifyEqual(string(box.Enable), "on");
            testCase.verifyEqual(string(findobj(app.Figure, "Tag", "pc-z-axis").Value), "(none)");
        end

        function aClickRayMeetsTheSlicePlane(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Lorenz);
            app.setZAxis("z");
            app.setSlice("z", 10);
            % The box holds the point where the ray meets the plane.
            app.setWindow([-20 20 -25 25]);
            app.setZWindow([-10 20]);
            % The ray runs from (3, 4, 100) to (5, 8, -100). It meets z = 10
            % at the fraction 90 / 200 of the way.
            cp = [3 4 100; 5 8 -100];
            tr = app.clickRay(cp);
            testCase.assertNumElements(tr, 1);
            f = 90 / 200;
            testCase.verifyEqual(tr.X0(:).', [3 + f * 2, 4 + f * 4, 10], AbsTol = 1e-12);
            % A ray parallel to the plane meets it nowhere.
            testCase.verifyError(@() app.clickRay([0 0 10; 5 5 10]), "phasecont:app:parallelRay");
            % The two-argument click keeps working: it starts on the plane.
            tr = app.clickAt(1, 2);
            testCase.verifyEqual(tr.X0(:).', [1 2 10]);
            % A full 3D point starts where it says.
            tr = app.clickAt3(1, 2, 3);
            testCase.verifyEqual(tr.X0(:).', [1 2 3]);
            % The Equilibrium mode takes the same starts.
            app.setClickMode("Equilibrium");
            pt = app.clickAt3(8, 8, 25);
            testCase.verifyEqual(pt.U(3), 27, AbsTol = 1e-8);
            testCase.verifyEqual(testCase.count(app, "pc-equilibrium-unstable"), 1);
            m = findobj(app.Axes, "Tag", "pc-equilibrium-unstable");
            testCase.verifyEqual([m.XData m.YData m.ZData], pt.U(:).', AbsTol = 1e-12);
        end

        function aThreeDRunIsAThreeDLine(testCase)
            app = testCase.makeApp("@ total=5" + newline + testCase.Lorenz);
            app.setZAxis("z");
            tr = app.clickAt3(1, 2, 3);
            h = findobj(app.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.XData(:), tr.X(:, 1));
            testCase.verifyEqual(h.YData(:), tr.X(:, 2));
            testCase.verifyEqual(h.ZData(:), tr.X(:, 3));
            s = findobj(app.Axes, "Tag", "pc-start");
            testCase.assertNumElements(s, 1);
            testCase.verifyEqual([s.XData s.YData s.ZData], [1 2 3]);
            % The run stays when the 2D view comes back, drawn in 2D.
            app.setZAxis("(none)");
            h = findobj(app.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEmpty(h.ZData);
            testCase.verifyEqual(h.YData(:), tr.X(:, 2));
        end

        function theThreeDFieldHasShortHeadsInTheScaledMetric(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.setZAxis("z");
            app.setZWindow([0 50]);
            app.showField(true);
            q = findobj(app.Axes, "Tag", "pc-field");
            testCase.assertNumElements(q, 1);
            testCase.verifyEqual(string(q.ShowArrowHead), "off");
            h = findobj(app.Axes, "Tag", "pc-field-head");
            testCase.assertNumElements(h, 1);
            r = [40 50 50];
            X = q.XData(:); Y = q.YData(:); Z = q.ZData(:);
            U = q.UData(:); V = q.VData(:); W = q.WData(:);
            testCase.verifyEqual(numel(X), 343);
            len = sqrt((U / r(1)).^2 + (V / r(2)).^2 + (W / r(3)).^2);
            good = len > 0;
            % The origin is a grid point and a zero of the field.
            testCase.verifyEqual(nnz(good), 342);
            L = 0.8 / 6;
            testCase.verifyEqual(len(good), L * ones(342, 1), AbsTol = 1e-12);
            % Along the Lorenz field: (s (y - x), r x - y - x z, x y - b z).
            F = [10 * (Y - X), 28 * X - Y - X .* Z, X .* Y - (8 / 3) * Z];
            % The field is normalized in the scaled metric, so the shaft is
            % parallel to F / r, not to F.
            Fs = F ./ r;
            Us = [U V W] ./ r;
            c = sum(Us .* Fs, 2) ./ (vecnorm(Us, 2, 2) .* vecnorm(Fs, 2, 2));
            testCase.verifyGreaterThan(min(c(good)), 1 - 1e-9);
            % Each arrow has 8 rows: barb, tip, barb, NaN, barb, tip, barb, NaN.
            hx = reshape(h.XData, 8, []);
            hy = reshape(h.YData, 8, []);
            hz = reshape(h.ZData, 8, []);
            testCase.assertEqual(size(hx, 2), 342);
            testCase.verifyTrue(all(isnan(hx([4 8], :)), "all"));
            tip = [hx(2, :); hy(2, :); hz(2, :)] ./ r.';
            for k = [1 3 5 7]
                b = [hx(k, :); hy(k, :); hz(k, :)] ./ r.';
                barb = vecnorm(tip - b, 2, 1);
                testCase.verifyEqual(barb, 0.3 * L * ones(size(barb)), AbsTol = 1e-12);
            end
            % The tip is the end of the shaft.
            base = [X(good) Y(good) Z(good)];
            shaft = [U(good) V(good) W(good)];
            testCase.verifyEqual(tip.' , (base + shaft) ./ r, AbsTol = 1e-12);
            % Barbs point back along the shaft.
            b1 = ([hx(1, :); hy(1, :); hz(1, :)] ./ r.').';
            back = sum((b1 - tip.') .* (-shaft ./ r), 2);
            testCase.verifyGreaterThan(min(back), 0);
            app.showField(false);
            testCase.verifyEqual(testCase.count(app, "pc-field"), 0);
            testCase.verifyEqual(testCase.count(app, "pc-field-head"), 0);
        end

        function theThreeDSearchFindsTheThreeLorenzEquilibria(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.setZAxis("z");
            app.setZWindow([0 50]);
            pts = app.AutoEquilibria;
            testCase.assertNumElements(pts, 3);
            c = sqrt(8 / 3 * 27);
            U = sortrows([pts.U].', 1);
            testCase.verifyEqual(U, [-c -c 27; 0 0 0; c c 27], AbsTol = 1e-8);
            types = strings(1, 3);
            for k = 1:3
                p = pts(k);
                cl = p.classify();
                types(k) = cl.Type;
                if norm(p.U) < 1e-6
                    testCase.verifyTrue(startsWith(cl.Type, "saddle ("), cl.Type);
                    testCase.verifyEqual(cl.Type, "saddle (2 stable, 1 unstable)");
                else
                    testCase.verifyTrue(startsWith(cl.Type, "saddle-focus"), cl.Type);
                end
            end
            marks = findobj(app.Axes, "Tag", "pc-auto-equilibrium");
            testCase.assertNumElements(marks, 3);
            for k = 1:3
                testCase.verifyNotEmpty(marks(k).ZData);
            end
            labels = findobj(app.Axes, "Tag", "pc-auto-label");
            testCase.assertNumElements(labels, 3);
            words = sort(string(arrayfun(@(t) strtrim(t.String), labels, UniformOutput = false)));
            testCase.verifyEqual(words(:).', ["saddle" "saddle-focus" "saddle-focus"]);
            for k = 1:3
                testCase.verifyEqual(size(labels(k).Position), [1 3]);
            end
            tbl = findobj(app.Figure, "Tag", "pc-auto-table");
            testCase.verifyEqual(size(tbl.Data), [3 4]);
            testCase.verifyEqual(string(tbl.ColumnName(:)).', ["x" "y" "z" "Type"]);
            % A window that leaves out the two foci keeps the origin only.
            app.setWindow([-5 5 -5 5]);
            testCase.verifyNumElements(app.AutoEquilibria, 1);
            app.setZAxis("(none)");
            testCase.verifyEqual(size(tbl.Data, 2), 3);
        end

        function aSessionKeepsTheRunsButNotTheZChoice(testCase)
            app = testCase.makeApp("@ total=2" + newline + testCase.Lorenz);
            app.setZAxis("z");
            app.clickAt3(1, 2, 3);
            file = fullfile(testCase.Dir, "lorenz.pcsession.json");
            app.saveSession(file);
            app.openSession(file);
            testCase.verifyEqual(app.ZIndex, 0);
            testCase.verifyEqual(app.Axes.View, [0 90]);
            testCase.verifyEqual(testCase.count(app, "pc-trajectory"), 1);
        end

        function changingTheAxesDropsAZThatCollides(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            app.setZAxis("z");
            app.setAxes("x", "z");
            testCase.verifyEqual(app.ZIndex, 0);
            testCase.verifyEqual(app.Axes.View, [0 90]);
            app.setAxes("x", "y");
            app.setZAxis("z");
            app.setAxes("y", "x");
            testCase.verifyEqual(app.ZIndex, 3);
        end

        function zpNamesTheThirdVariableInANote(testCase)
            app = testCase.makeApp("@ zp=z" + newline + testCase.Lorenz);
            testCase.verifyEqual(app.ZIndex, 0);
            testCase.verifyTrue(any(contains(app.Notes, "zp")));
            testCase.verifyTrue(any(contains(app.Notes, "z axis")));
        end

        function threeDDrawsInTheThemeColors(testCase)
            for thm = ["light" "dark"]
                app = testCase.makeApp("@ total=1" + newline + testCase.Lorenz);
                testCase.assumeTrue(isprop(app.Figure, "Theme"), "needs a Theme property");
                theme(app.Figure, thm);
                drawnow;
                app.setZAxis("z");
                app.setClickMode("Equilibrium");
                app.clickAt3(8, 8, 25);
                fg = double(thm == "dark") * [1 1 1];
                h = findobj(app.Axes, "Tag", "pc-equilibrium-unstable");
                testCase.assertNumElements(h, 1);
                testCase.verifyEqual(h.Color, fg, thm);
            end
        end

        function autoLabelsHaveNoBackgroundAndStayAboveTheRuns(testCase)
            app = testCase.makeApp("@ total=5" + newline + testCase.Bistable);
            app.setWindow([-2 2 -2 2]);
            app.clickAt(0.5, 0.5);
            app.clickAt(-0.5, 1);
            labels = findobj(app.Axes, "Tag", "pc-auto-label");
            testCase.assertNumElements(labels, 3);
            for k = 1:numel(labels)
                testCase.verifyEqual(string(labels(k).BackgroundColor), "none");
                testCase.verifyEqual(string(labels(k).EdgeColor), "none");
                testCase.verifyEqual(labels(k).Color, app.Axes.XColor);
            end
            testCase.verifyEqual(sort(unique(arrayfun(@(h) h.MarkerSize, ...
                findobj(app.Axes, "Tag", "pc-auto-equilibrium")))), 9);
            testCase.verifyTrue(testCase.autoOnTop(app));
            % A run added later and a redraw of the items keep them on top.
            app.clickAt(1.5, -1);
            testCase.verifyTrue(testCase.autoOnTop(app));
            app.setClickMode("Equilibrium");
            app.clickAt(0.9, 0.1);
            testCase.verifyTrue(testCase.autoOnTop(app));
            app.setWindow([-3 3 -3 3]);
            testCase.verifyTrue(testCase.autoOnTop(app));
        end

        function autoLabelsStayAboveTheRunsInThreeD(testCase)
            app = testCase.makeApp("@ total=2" + newline + testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.setZAxis("z");
            app.setZWindow([0 50]);
            app.clickAt3(1, 1, 1);
            app.clickAt3(-5, 4, 30);
            testCase.verifyTrue(testCase.autoOnTop(app));
            labels = findobj(app.Axes, "Tag", "pc-auto-label");
            testCase.assertNumElements(labels, 3);
            for k = 1:3
                testCase.verifyEqual(string(labels(k).BackgroundColor), "none");
            end
        end

        function aClickRayOutsideTheBoxStartsAtTheNearestPointInTheBox(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.setZAxis("z");
            app.setZWindow([0 50]);
            app.setSlice("z", 1);
            % The line from (0, 0, 50) towards (60, 0, 0) meets z = 1 at
            % x = 58.8, outside the box. Inside the box it runs from
            % t = 0 (z = 50, the top) to t = 1/3 (x = 20, the side); the
            % end nearest the plane is (20, 0, 100/3).
            tr = app.clickRay([0 0 50; 60 0 0]);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr.X0(:).', [20 0 100 / 3], AbsTol = 1e-12);
            testCase.verifyTrue(contains(app.Status, "outside the box"));
            % The same line from the other side of the box gives the same point.
            tr = app.clickRay([60 0 0; 0 0 50]);
            testCase.verifyEqual(tr.X0(:).', [20 0 100 / 3], AbsTol = 1e-12);
            % A line that meets the plane inside the box starts there.
            tr = app.clickRay([5 5 50; 5 5 -50]);
            testCase.verifyEqual(tr.X0(:).', [5 5 1], AbsTol = 1e-12);
            % A line that misses the box starts nothing and says so.
            n = numel(app.Items);
            tr = app.clickRay([100 0 50; 160 0 0]);
            testCase.verifyEmpty(tr);
            testCase.verifyEqual(numel(app.Items), n);
            testCase.verifyTrue(contains(app.Status, "misses the box"));
            testCase.verifyTrue(contains(app.Status, "Nothing was started"));
            % A line through the box that is parallel to the plane still errors.
            testCase.verifyError(@() app.clickRay([0 0 10; 5 5 10]), "phasecont:app:parallelRay");
        end

        function theListShowsTheHiddenCoordinatesOfATwoDViewOfThreeVariables(testCase)
            text = "x'=-x" + newline + "y'=-y" + newline + "z'=z-3" + newline + ...
                "init x=0.5,y=0.5,z=0" + newline + "done" + newline;
            app = testCase.makeApp(text);
            app.setWindow([-1 1 -1 1]);
            testCase.assertNumElements(app.AutoEquilibria, 1);
            tbl = findobj(app.Figure, "Tag", "pc-auto-table");
            testCase.verifyEqual(size(tbl.Data), [1 3]);
            type = string(tbl.Data{1, 3});
            testCase.verifyTrue(contains(type, "z = 3"), type);
            testCase.verifyTrue(startsWith(type, "z = 3; "), type);
            testCase.verifyTrue(endsWith(type, app.AutoEquilibria.Type), type);
            % Two variables: nothing to add.
            app2 = testCase.makeApp(testCase.Bistable);
            app2.setWindow([-2 2 -2 2]);
            tbl2 = findobj(app2.Figure, "Tag", "pc-auto-table");
            testCase.verifyFalse(any(contains(string(tbl2.Data(:, 3)), "=")));
            % The 3D view has its own column, so the type stays plain.
            app.setZAxis("z");
            app.setZWindow([0 5]);
            testCase.verifyEqual(size(tbl.Data), [1 4]);
            testCase.verifyFalse(contains(string(tbl.Data{1, 4}), "="));
        end

        function aMouseZoomOfTheThreeDAxesTakesOverTheWindowOnce(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Lorenz);
            app.setWindow([-20 20 -25 25]);
            app.setZAxis("z");
            app.setZWindow([0 50]);
            app.showField(true);
            ax = app.Axes;
            % A zoom changes the limits frame after frame. The zoom and the
            % read of the count must come before the limits rest (0.4 s). A
            % slower try is made again, at most twice.
            for k = 1:3
                n0 = app.SearchCount;
                clock = tic;
                for s = 1:5
                    f = 1 - 0.1 * s;
                    ax.XLim = 20 * f * [-1 1];
                    ax.YLim = 25 * f * [-1 1];
                    ax.ZLim = [25 - 25 * f, 25 + 25 * f];
                end
                during = app.SearchCount;
                if toc(clock) < 0.4 || k == 3
                    break
                end
                pause(1);
                drawnow;
                app.setWindow([-20 20 -25 25]);
                app.setZWindow([0 50]);
                pause(1);
                drawnow;
            end
            testCase.verifyEqual(during, n0, "no search while the limits move");
            clock = tic;
            while app.SearchCount <= n0 && toc(clock) < 60
                pause(0.1);
                drawnow;
            end
            % Longer than the delay of the limits, so a second search shows.
            pause(1);
            drawnow;
            testCase.verifyEqual(app.Window, [-10 10 -12.5 12.5], AbsTol = 1e-12);
            testCase.verifyEqual(app.ZWindow, [12.5 37.5], AbsTol = 1e-12);
            testCase.verifyEqual(app.SearchCount, n0 + 1, "one search after the zoom");
            testCase.verifyEqual(ax.XLim, [-10 10], AbsTol = 1e-12);
            % The field was drawn again on the new box.
            q = findobj(ax, "Tag", "pc-field");
            testCase.assertNumElements(q, 1);
            testCase.verifyEqual([min(q.XData(:)) max(q.XData(:))], [-10 10], AbsTol = 1e-12);
            testCase.verifyEqual([min(q.ZData(:)) max(q.ZData(:))], [12.5 37.5], AbsTol = 1e-12);
            % The fields show the box, and a code change does not trigger a rerun.
            testCase.verifyEqual(findobj(app.Figure, "Tag", "pc-z-from").Value, 12.5);
            app.setWindow([-5 5 -5 5]);
            pause(1);
            testCase.verifyEqual(app.SearchCount, n0 + 2);
            % In the 2D view the listeners are gone.
            app.setZAxis("(none)");
            ax.XLim = [-1 1];
            pause(1);
            testCase.verifyEqual(app.Window, [-5 5 -5 5]);
        end

        function theStatusAreaHoldsTheLongestClickStatus(testCase)
            ml = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox", "examples", "morris_lecar.ode");
            m = phasecont.Model(ml);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.setWindow([-80 60 -0.05 0.6]);
            app.setClickMode("Equilibrium");
            app.clickAt(-23.9, 0.1554);
            lbl = findobj(app.Figure, "Type", "uilabel", "-and", "FontWeight", "bold");
            testCase.assertNumElements(lbl, 1);
            testCase.verifyEqual(string(lbl.Text), app.Status);
            testCase.verifyEqual(string(lbl.Tooltip), app.Status);
            % The row holds the wrapped text: about 44 bold characters a
            % line at 330 px, 17 px a line.
            row = lbl.Layout.Row;
            left = lbl.Parent;
            lines = ceil(strlength(app.Status) / 40);
            testCase.verifyGreaterThanOrEqual(left.RowHeight{row}, 17 * lines);
        end
    end

    methods
        function ok = autoOnTop(~, app)
            % True when every automatic marker and label comes before every
            % other child of the axes (the first child is drawn last).
            kids = app.Axes.Children;
            isAuto = false(size(kids));
            for k = 1:numel(kids)
                isAuto(k) = isprop(kids(k), "Tag") && startsWith(string(kids(k).Tag), "pc-auto-");
            end
            ok = any(isAuto) && all(isAuto(1:nnz(isAuto)));
        end
    end
end
