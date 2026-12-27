classdef EaseSectionTest < matlab.unittest.TestCase
    % The row "Section" of the plane: the points at which the runs cut a
    % Poincare section. The windows are hidden.

    properties (Constant)
        % x = cos t, y = -sin t from (1, 0).
        Center = "x'=y" + newline + "y'=-x" + newline + "init x=1,y=0" + newline + ...
            "done" + newline
        Spring = "par w=1" + newline + "x'=y" + newline + "y'=-w*x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        % x = (cos t + sin t)/2 from 1/2.
        Forced = "x'=-x+cos(t)" + newline + "init x=0.5" + newline + "done" + newline
        Decay = "x'=-x" + newline + "init x=1" + newline + "done" + newline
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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function [st, p] = open(testCase, text)
            st = phasecont.app.Studio("Visible", "off", "Model", testCase.model(text));
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
        end

        function choose(testCase, st, tag, value)
            h = testCase.one(st, tag);
            testCase.assertEqual(string(h.Enable), "on", tag);
            h.Value = value;
            h.ValueChangedFcn(h, struct());
        end

        function section(testCase, st, variable, value, ways)
            % The crossings of VARIABLE: WAYS 1 up, 2 down, 3 both.
            testCase.choose(st, "pc-section-cut", 4 * variable + ways);
            testCase.choose(st, "pc-section-value", value);
        end

        function [t, X] = marks(~, p)
            % The times and states of the marks, in the order of time.
            t = zeros(0, 1);
            X = [];
            for h = reshape(findobj(p.Axes, "Tag", "pc-section"), 1, [])
                t = [t; h.UserData.T]; %#ok<AGROW>
                X = [X; h.UserData.X]; %#ok<AGROW>
            end
            [t, i] = sort(t);
            if ~isempty(t)
                X = X(i, :);
            end
        end
    end

    methods (Test)
        % The interpolation, on rows that are exact.

        function theCrossingsAreOfFourthOrder(testCase)
            m = testCase.model(testCase.Center);
            s = struct("Variable", 1, "Value", 0.5, "Direction", uint8(2));
            err = zeros(1, 2);
            h = [0.2 0.1];
            for k = 1:2
                T = (0:h(k):20).';
                [t, x] = phasecont.internal.sectionPoints(m, [], T, [cos(T), -sin(T)], s);
                testCase.verifySize(t, [4 1]);
                want = pi/3 + 2*pi*(0:3).';
                err(k) = max([abs(t - want); abs(x(:, 1) - 0.5); abs(x(:, 2) + sin(pi/3))]);
            end
            testCase.verifyLessThan(err(2), 1e-6);
            testCase.verifyGreaterThan(err(1) / err(2), 12);
        end

        function theDirectionIsKept(testCase)
            m = testCase.model(testCase.Center);
            T = (0:0.05:8).';
            X = [cos(T), -sin(T)];
            s = struct("Variable", 1, "Value", 0.5, "Direction", uint8(1));
            t = phasecont.internal.sectionPoints(m, [], T, X, s);
            testCase.verifyEqual(t, 5*pi/3, AbsTol = 1e-6);
            s.Direction = uint8(3);
            t = phasecont.internal.sectionPoints(m, [], T, X, s);
            testCase.verifyEqual(t, [pi/3; 5*pi/3; 7*pi/3], AbsTol = 1e-6);
            % A run that goes backward in time crosses the same way in t.
            s.Direction = uint8(2);
            t = phasecont.internal.sectionPoints(m, [], -T, [cos(T), sin(T)], s);
            testCase.verifyEqual(t, -5*pi/3, AbsTol = 1e-6);
        end

        function thePeriodOfAForcedModel(testCase)
            m = testCase.model(testCase.Forced);
            exact = @(t) (cos(t) + sin(t)) / 2;
            T = (0:0.1:10).';
            [t, x] = phasecont.internal.sectionPoints(m, [], T, exact(T), struct("Period", 1));
            testCase.verifyEqual(t, (0:10).');
            testCase.verifyEqual(x, exact(t), AbsTol = 1e-6);
            T = -T;
            [t, x] = phasecont.internal.sectionPoints(m, [], T, exact(T), struct("Period", 2*pi));
            testCase.verifyEqual(t, [-2*pi; 0]);
            testCase.verifyEqual(x, [0.5; 0.5], AbsTol = 1e-6);
        end

        % The row of the plane.

        function nothingIsFilledIn(testCase)
            [st, p] = testCase.open(testCase.Center);
            h = testCase.one(st, "pc-section-cut");
            testCase.verifyEqual(h.Value, 0);
            testCase.verifyEqual(string(h.Items), ...
                ["off" "x up" "x down" "x both" "y up" "y down" "y both"]);
            testCase.verifyEqual(string(testCase.one(st, "pc-section-value").Value), "");
            testCase.verifyEqual(string(testCase.one(st, "pc-section-value").Enable), "off");
            p.addTrajectory(1, 0);
            testCase.choose(st, "pc-section-cut", 6);
            testCase.verifySubstring(p.Status, "value");
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
            testCase.choose(st, "pc-section-value", '0.5');
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-section"));
            % The other direction keeps the value, another variable does not.
            testCase.choose(st, "pc-section-cut", 5);
            testCase.verifyEqual(string(testCase.one(st, "pc-section-value").Value), "0.5");
            testCase.choose(st, "pc-section-cut", 9);
            testCase.verifyEqual(string(testCase.one(st, "pc-section-value").Value), "");
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
        end

        function aStepToAPlaceWithoutAValueIsAStraightLine(testCase)
            m = testCase.model("x'=sqrt(y)" + newline + "y'=-1" + newline ...
                + "init x=0,y=1" + newline + "done" + newline);
            [t, x] = phasecont.internal.sectionPoints(m, zeros(0, 1), [0; 1; 3], ...
                [0 1; 0.5 0; 1 -2], struct("Variable", 2, "Value", -0.5, "Direction", 3));
            testCase.verifyEqual(t, 1.5, AbsTol = 1e-12);
            testCase.verifyEqual(x, [0.625 -0.5], AbsTol = 1e-12);
        end

        function theCrossingsOfARunAreMarked(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.setT(20);
            p.addTrajectory(1, 0);
            testCase.section(st, 1, '0.5', 2);
            [t, X] = testCase.marks(p);
            testCase.verifyEqual(t, pi/3 + 2*pi*(0:3).', AbsTol = 1e-3);
            testCase.verifyEqual(X(:, 2), repmat(-sin(pi/3), 4, 1), AbsTol = 1e-3);
            h = findobj(p.Axes, "Tag", "pc-section");
            testCase.verifyEqual(sort(h.YData(:)), sort(X(:, 2)));
            testCase.verifySubstring(p.Status, "x = 0.5, going down: 4 points on 1 run");
            % The marks follow the runs and leave with them.
            p.addTrajectory(0.8, 0);
            testCase.verifyNumElements(testCase.marks(p), 8);
            testCase.choose(st, "pc-section-cut", 0);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
            testCase.section(st, 2, '0', 1);
            testCase.verifyNotEmpty(testCase.marks(p));
            testCase.verifySubstring(p.Status, "y = 0, going up");
            p.clear();
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
        end

        function anAngleIsCutOnceEveryTurn(testCase)
            % A pendulum that goes over the top: y = 3 whenever x = 2 pi k.
            [st, p] = testCase.open("x'=y" + newline + "y'=-sin(x)" + newline ...
                + "init x=0,y=3" + newline + "@ total=20" + newline + "done" + newline);
            p.addTrajectory(0, 3);
            testCase.choose(st, "pc-wrap-x", 2);
            testCase.section(st, 1, '0', 1);
            [t, X] = testCase.marks(p);
            turns = floor(p.Items{1}.X(end, 1) / (2 * pi));
            testCase.assertGreaterThan(turns, 3);
            testCase.verifyNumElements(t, turns);
            testCase.verifyEqual(X(:, 1), 2 * pi * (1:turns).', AbsTol = 1e-9);
            testCase.verifyEqual(X(:, 2), repmat(3, turns, 1), AbsTol = 1e-3);
            h = findobj(p.Axes, "Tag", "pc-section");
            testCase.verifyLessThan(max(abs(h.XData)), 1e-8);
            testCase.verifySubstring(p.Status, "2 pi");
            % Drawn as it is, x = 0 is passed only at the start.
            testCase.choose(st, "pc-wrap-x", 0);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
        end

        function aForcedModelTakesAPeriod(testCase)
            [st, p] = testCase.open(testCase.Forced);
            p.setT(30);
            p.addTrajectory(0, 0);
            testCase.choose(st, "pc-section-cut", -1);
            testCase.choose(st, "pc-section-value", '2*pi');
            [t, X] = testCase.marks(p);
            testCase.verifyEqual(t, 2*pi*(0:4).', AbsTol = 1e-12);
            % x = (cos t + sin t)/2 - exp(-t)/2 from 0.
            testCase.verifyEqual(X, 0.5 - exp(-t)/2, AbsTol = 1e-3);
            testCase.verifySubstring(p.Status, "5 points on 1 run");
            for bad = {'1,5', '-2', 'two', '0'}
                testCase.choose(st, "pc-section-value", bad{1});
                testCase.verifySubstring(p.Status, "2*pi");
                testCase.verifyEqual(string(testCase.one(st, "pc-section-value").Value), "2*pi");
                testCase.verifyNumElements(testCase.marks(p), 5);
            end
        end

        function itIsGreyWhereItCannotWork(testCase)
            st = testCase.open(testCase.CircleMap);
            h = testCase.one(st, "pc-section-cut");
            testCase.verifyEqual(string(h.Enable), "off");
            testCase.verifySubstring(h.Tooltip, "map");
            st = testCase.open(testCase.Decay);
            h = testCase.one(st, "pc-section-cut");
            testCase.verifyEqual(string(h.Enable), "off");
            testCase.verifyNotEmpty(h.Tooltip);
            % An autonomous model has no period to cut at.
            st = testCase.open(testCase.Center);
            testCase.verifyFalse(any(testCase.one(st, "pc-section-cut").ItemsData == -1));
        end

        function theMarksWaitWhileASliderMoves(testCase)
            [st, p] = testCase.open(testCase.Spring);
            p.setT(20);
            p.addTrajectory(1, 0);
            testCase.section(st, 1, '0.5', 2);
            testCase.assertNumElements(testCase.marks(p), 4);
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", 2));
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
            s.ValueChangedFcn(s, struct("Value", 2));
            % x = cos(sqrt(2) t) at w = 2, the end of the range of the slider.
            t = testCase.marks(p);
            testCase.verifyEqual(t, (pi/3 + 2*pi*(0:4).') / sqrt(2), AbsTol = 1e-2);
        end

        function aThinnedRunIsSaidAndLeftOut(testCase)
            m = testCase.model(testCase.Center);
            thin = phasecont.simulate(m, [1 0], [0 20], Thin = 1e-2);
            file = fullfile(testCase.Temp, "thin.pcsession.json");
            phasecont.Session(m, {thin}).save(file);
            p = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(p));
            testCase.section(p, 1, '0.5', 2);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
            testCase.verifySubstring(p.Status, "thinned");
        end

        function theScriptSaysThatTheMarksAreNotInIt(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.verifyFalse(contains(st.scriptText(), "section"));
            testCase.section(st, 1, '0.5', 3);
            testCase.verifySubstring(st.scriptText(), "The section marks of the window are not in this script.");
        end

        function resetTurnsItOff(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.section(st, 1, '0.5', 3);
            b = testCase.one(st, "pc-btn-reset");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(testCase.one(st, "pc-section-cut").Value, 0);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-section"));
        end

        function aSessionKeepsTheSection(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.setT(20);
            p.addTrajectory(1, 0);
            file = fullfile(testCase.Temp, "s.pcsession.json");
            testCase.choose(st, "pc-section-cut", 6);
            p.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), "section"), "half a section");
            testCase.section(st, 1, '0.5', 2);
            p.saveSession(file);
            testCase.verifySubstring(string(fileread(file)), """section""");
            again = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(again));
            testCase.verifyNumElements(testCase.marks(again), 4);
            testCase.verifyEqual(testCase.one(again, "pc-section-cut").Value, 6);
            testCase.verifyEqual(string(testCase.one(again, "pc-section-value").Value), "0.5");
            % A value edited by hand is said, not an error.
            text = replace(string(fileread(file)), """down""", """sideways""");
            fid = fopen(file, "w");
            fwrite(fid, text);
            fclose(fid);
            other = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(other));
            testCase.verifyEqual(testCase.one(other, "pc-section-cut").Value, 0);
            testCase.verifySubstring(join(other.Notes), "section");
        end
    end
end
