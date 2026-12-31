classdef EaseWrapTest < matlab.unittest.TestCase
    % The lists "Angle" of the plane: a variable drawn modulo 2 pi. The
    % windows are hidden.

    properties (Constant)
        % A damped pendulum: the angle runs over several turns.
        Pendulum = "x'=y" + newline + "y'=-sin(x)-0.1*y" + newline + ...
            "init x=0,y=3" + newline + "done" + newline
        % Periodic in x only while a = 0.
        Tilted = "par a=0" + newline + "x'=y" + newline + "y'=-sin(x)-0.1*y-a*x" + ...
            newline + "init x=0,y=3" + newline + "done" + newline
        Center = "x'=y" + newline + "y'=-x" + newline + "init x=1,y=0" + newline + ...
            "done" + newline
        Circle = "x'=2+sin(x)" + newline + "init x=0" + newline + "done" + newline
        CircleMap = "x(t+1)=x+1-0.5*sin(x)" + newline + "y(t+1)=0.5*y" + newline + ...
            "init x=0,y=1" + newline + "done" + newline
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function choose(testCase, st, tag, value)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
            testCase.assertEqual(string(h.Enable), "on", tag);
            h.Value = value;
            h.ValueChangedFcn(h, struct());
        end

        function [x, y] = drawn(~, p)
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            if isappdata(h, "PhaseContFull")
                full = getappdata(h, "PhaseContFull");
                x = full{1}(:);
                y = full{2}(:);
            else
                x = h.XData(:);
                y = h.YData(:);
            end
        end

        function verifyWrapped(testCase, p, lo)
            % The drawn line stays in [lo, lo + 2 pi], breaks at the jumps
            % and passes through every row of the run.
            tr = p.Items{1};
            [x, y] = testCase.drawn(p);
            seen = x(isfinite(x));
            testCase.verifyGreaterThanOrEqual(min(seen), lo);
            testCase.verifyLessThanOrEqual(max(seen), lo + 2 * pi);
            turns = floor((tr.X(:, 1) - lo) / (2 * pi));
            testCase.assertGreaterThan(numel(unique(turns)), 1, "the run turns");
            testCase.verifyEqual(nnz(isnan(x)), nnz(diff(turns)));
            want = mod(tr.X(:, 1) - lo, 2 * pi) + lo;
            [found, at] = ismember(tr.X(:, 2), y);
            testCase.verifyTrue(all(found));
            testCase.verifyEqual(x(at), want, AbsTol = 1e-12);
            % No segment crosses the plot.
            step = abs(diff(x));
            testCase.verifyLessThan(max(step(isfinite(step))), pi);
        end
    end

    methods (Test)
        function anAngleBesideAVariableWithNoValueBelowZero(testCase)
            % sqrt(y) has no value at some of the points that are compared.
            [st, p] = testCase.open("x'=2+sin(x)" + newline + "y'=1-sqrt(y)" + newline ...
                + "init x=0,y=0.5" + newline + "done" + newline);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.verifyEqual(double(p.angleOf(1)), 1);
        end

        function theAngleIsDrawnOnOneTurn(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            before = p.Window;
            [x0, y0] = testCase.drawn(p);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.verifyWrapped(p, 0);
            testCase.verifyEqual(p.Window(1:2), [0 2 * pi]);
            testCase.verifyEqual(p.Window(3:4), before(3:4));
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x (mod 2 pi)");
            testCase.verifyEqual(string(p.Axes.YLabel.String), "y");
            testCase.verifySubstring(p.Status, "0 to 2 pi");
            testCase.choose(st, "pc-wrap-x", 2);
            testCase.verifyWrapped(p, -pi);
            testCase.verifyEqual(p.Window(1:2), [-pi pi]);
            testCase.choose(st, "pc-wrap-x", 0);
            [x, y] = testCase.drawn(p);
            testCase.verifyEqual([x y], [x0 y0]);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x");
            testCase.verifyEqual(p.Window(1:2), before(1:2));
        end

        function aModelThatIsNotPeriodicIsNotWrapped(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            before = p.Window;
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 0);
            testCase.verifyEqual(p.Window, before);
            testCase.verifySubstring(p.Status, "not wrapped");
            testCase.verifySubstring(p.Status, "2 pi");
        end

        function aParameterThatEndsThePeriodEndsTheWrap(testCase)
            [st, p] = testCase.open(testCase.Tilted);
            p.addTrajectory(0, 3);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.verifyEqual(p.Window(1:2), [0 2 * pi]);
            table = findobj(st.Figure, "Type", "uitable", "-and", "ColumnName", {'Parameter'; 'Value'});
            table.CellEditCallback(table, struct("Indices", [1 2], "NewData", 0.2, ...
                "PreviousData", 0, "EditData", '0.2', "Error", ''));
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 0);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x");
            testCase.verifySubstring(p.Status, "no longer wrapped");
        end

        function theEquilibriaAreShownOnce(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.verifyNumElements(p.AutoEquilibria, 2);
            marks = findobj(p.Axes, "Tag", "pc-auto-equilibrium");
            at = sort(arrayfun(@(h) h.XData, marks));
            testCase.verifyEqual(at(:).', [0 pi], AbsTol = 1e-8);
        end

        function thePhaseLineTakesAnAngle(testCase)
            [st, p] = testCase.open(testCase.Circle);
            p.addTrajectory(0, 0);
            testCase.choose(st, "pc-wrap-x", 1);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            seen = h.XData(isfinite(h.XData));
            testCase.verifyGreaterThanOrEqual(min(seen), 0);
            testCase.verifyLessThanOrEqual(max(seen), 2 * pi);
            testCase.verifyGreaterThan(nnz(isnan(h.XData)), 1);
            testCase.verifyEqual(p.Window(1:2), [0 2 * pi]);
        end

        function theIteratesOfACircleMapAreWrapped(testCase)
            [st, p] = testCase.open(testCase.CircleMap);
            p.setT(20);
            p.addTrajectory(0, 1);
            testCase.choose(st, "pc-wrap-x", 1);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.verifyEqual(h.XData(:), mod(p.Items{1}.X(:, 1), 2 * pi), AbsTol = 1e-12);
            testCase.verifyEqual(h.YData(:), p.Items{1}.X(:, 2));
        end

        function theListIsGreyWhereItCannotWork(testCase)
            st = testCase.open(testCase.Pendulum);
            coord = findobj(st.Figure, "Tag", "pc-coordinates");
            coord.Value = "polar";
            coord.ValueChangedFcn(coord, struct());
            h = findobj(st.Figure, "Tag", "pc-wrap-x");
            testCase.verifyEqual(string(h.Enable), "off");
            testCase.verifyNotEmpty(h.Tooltip);
        end

        function aSessionKeepsTheAngle(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            file = fullfile(testCase.Temp, "w.pcsession.json");
            p.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), "wrap"));
            testCase.choose(st, "pc-wrap-x", 2);
            p.saveSession(file);
            testCase.verifySubstring(string(fileread(file)), """wrap""");
            again = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(again));
            testCase.verifyEqual(string(again.Axes.XLabel.String), "x (mod 2 pi)");
            testCase.verifyEqual(again.Window(1:2), [-pi pi]);
            testCase.verifyWrapped(again, -pi);
            % A value edited by hand is said, not an error.
            text = replace(string(fileread(file)), "-pi to pi", "sideways");
            fid = fopen(file, "w");
            fwrite(fid, text);
            fclose(fid);
            other = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(other));
            testCase.verifyEqual(string(other.Axes.XLabel.String), "x");
            testCase.verifySubstring(join(other.Notes), "wrap");
        end

        function anotherSessionDrawsItsOwnAngles(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            file = fullfile(testCase.Temp, "plain.pcsession.json");
            p.saveSession(file);
            testCase.choose(st, "pc-wrap-x", 1);
            p.openSession(file);
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 0);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x");
        end

        function theScriptDoesNotCutTheRunsToTheTurn(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            testCase.verifySubstring(st.scriptText(), "xlim(");
            testCase.choose(st, "pc-wrap-x", 2);
            code = st.scriptText();
            testCase.verifyFalse(contains(code, "xlim("));
            testCase.verifySubstring(code, "ylim(");
            testCase.verifySubstring(code, "x is drawn as an angle in the window");
            testCase.choose(st, "pc-wrap-x", 0);
            testCase.verifySubstring(st.scriptText(), "xlim(");
        end

        function resetDrawsTheAngleAsItIs(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            testCase.choose(st, "pc-wrap-x", 1);
            b = findobj(st.Figure, "Tag", "pc-btn-reset");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 0);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x");
        end
    end

    methods (Test)
        % ---- an edit of the equations in the window ----

        function anEditOfTheEquationsKeepsTheAngle(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            testCase.choose(st, "pc-wrap-x", 2);
            testCase.assertEqual(p.Window(1:2), [-pi pi], "the angle is on");
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "-0.1*y", "-0.2*y"));
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            p = st.Plane;
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 2, ...
                "the edit drops the angle from the Angle list");
            testCase.verifyEqual(double(p.angleOf(1)), 2, "the edit drops the angle of x");
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x (mod 2 pi)", ...
                "the x label no longer says that x is an angle");
            testCase.verifyEqual(p.Window(1:2), [-pi pi], "the window is one turn");
            testCase.assertNumElements(findobj(p.Axes, "Tag", "pc-trajectory"), 1, "the run is drawn");
            testCase.assertGreaterThan(max(p.Items{1}.X(:, 1)), pi, "the run leaves the turn");
            x = testCase.drawn(p);
            testCase.verifyLessThanOrEqual(max(x(isfinite(x))), pi, ...
                "the run of the edited model is not wrapped");
        end

        function anEditOfTheEquationsKeepsTheSection(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            % x = 1, going up.
            testCase.choose(st, "pc-section-cut", 5);
            testCase.choose(st, "pc-section-value", '1');
            testCase.assertNotEmpty(findobj(p.Axes, "Tag", "pc-section"), "the section is marked");
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "-0.1*y", "-0.2*y"));
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            p = st.Plane;
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-section-cut").Value, 5, ...
                "the edit switches the section off");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-section-value").Value), "1", ...
                "the edit drops the value of the section");
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-section"), ...
                "the run of the edited model has no section marks");
        end

        function anEditThatEndsThePeriodSaysSoAndGivesTheWindowBack(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            before = p.Window;
            testCase.choose(st, "pc-wrap-x", 2);
            testCase.assertNotEqual(before(1:2), [-pi pi], "the window before is not one turn");
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "-0.1*y", "-0.1*y-0.2*x"));
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            p = st.Plane;
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-wrap-x").Value, 0, ...
                "x is not periodic after the edit");
            testCase.verifyEqual(p.Window(1:2), before(1:2), ...
                "the window of one turn stays although x is no angle any more");
            testCase.verifySubstring(p.Status, "no longer wrapped", ...
                "the edit ends the angle without a word");
        end

        function anEditThatSetsANewWindowKeepsTheAngleOnOneTurn(testCase)
            [st, ~] = testCase.open(testCase.Pendulum);
            testCase.choose(st, "pc-wrap-x", 2);
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "done", ...
                "@ xlo=-8,xhi=8,ylo=-4,yhi=4" + newline + "done"));
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            p = st.Plane;
            testCase.verifyEqual(double(p.angleOf(1)), 2, "the edit drops the angle of x");
            testCase.verifyEqual(p.Window, [-pi pi -4 4], ...
                "the new window does not show x on one turn");
        end

        function anEditInPolarCoordinatesLeavesTheirWindow(testCase)
            % The angle of x waits while polar coordinates draw no angle.
            [st, p] = testCase.open(testCase.Pendulum);
            p.setWindow([-4 4 -3 3]);
            testCase.choose(st, "pc-wrap-x", 2);
            p.setCoordinates("polar");
            before = p.Window;
            testCase.assertNotEqual(before(1:2), [-4 4], "the polar window is another one");
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "-0.1*y", "-0.1*y-0.2*x"));
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            p = st.Plane;
            testCase.assertEqual(p.Coordinates, "polar");
            testCase.verifyEqual(p.Window, before, ...
                "the range of x without the angle went into the polar window");
        end

        function anEditThatEndsThePeriodOfAPhaseLineFitsItsGraphAgain(testCase)
            [st, p] = testCase.open(testCase.Circle);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.assertEqual(p.Window(1:2), [0 2 * pi], "the angle is on");
            text = replace(testCase.Circle, ["x'=2+sin(x)" "done"], ...
                ["x'=sin(x)-x/2" "@ xlo=-8,xhi=8" + newline + "done"]);
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st.openEdited(m, false);
            fresh = testCase.open(text);
            testCase.verifyEqual(st.Plane.Window, fresh.Plane.Window, ...
                "the y range is not that of the graph over the new x range");
        end

        function aSliderThatEndsThePeriodChangesTheLabel(testCase)
            [st, p] = testCase.open(testCase.Tilted);
            p.addTrajectory(0, 3);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.assertEqual(string(p.Axes.XLabel.String), "x (mod 2 pi)");
            p.dragParameter("a", 0.1, false);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x", "while the slider moves");
            p.dragParameter("a", 0.2, true);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x", "after it is let go");
        end

        function anEditThatAddsADelayEndsTheAngleAndTheSection(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(0, 3);
            before = p.Window;
            testCase.choose(st, "pc-wrap-x", 2);
            testCase.choose(st, "pc-section-cut", 5);
            testCase.choose(st, "pc-section-value", '1');
            m = phasecont.Model.fromSource(replace(testCase.Pendulum, "-0.1*y", "-0.1*delay(y,1)"));
            testCase.addTeardown(@() delete(m));
            testCase.assertTrue(m.IsDelay);
            st.openEdited(m, false);
            p = st.Plane;
            testCase.verifyEqual(double(p.angleOf(1)), 0);
            testCase.verifyEqual(p.Window(1:2), before(1:2));
            testCase.verifySubstring(p.Status, ...
                "x is no longer wrapped: a delay model takes no angle here.");
            testCase.verifySubstring(p.Status, "The section is off.");
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
        end
    end
end
