classdef EaseRepairsTest < matlab.unittest.TestCase
    % Small defects of the plane, the Time tab and the slider rows.

    properties (Constant)
        Damped = "x'=y" + newline + "y'=-x-0.2*y" + newline + "init x=1,y=0" ...
            + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function aDeletedModelIsSaidAgain(testCase)
            [st, p, m] = testCase.studio(testCase.Damped);
            p.addTrajectory(1, 0);
            delete(m);
            testCase.push(st, "pc-btn-clear");
            testCase.verifySubstring(st.Status, "was deleted");
            st.setStatus("Something else.");
            testCase.push(st, "pc-btn-clear");
            testCase.verifySubstring(st.Status, "was deleted");
        end

        function aSavedTimeCopyFollowsItsTheme(testCase)
            [st, p] = testCase.studio(testCase.Damped);
            testCase.assumeTrue(isprop(st.Figure, "Theme"), "no themes in this release");
            theme(st.Figure, "light"); drawnow
            p.addTrajectory(1, 0);
            p.addTrajectory(0, 1);
            tab = findobj(st.Figure, "Type", "uitab", "Title", "Time");
            tab.Parent.SelectedTab = tab;
            fcn = tab.Parent.SelectionChangedFcn;
            fcn(tab.Parent, struct("NewValue", tab, "OldValue", tab));
            testCase.push(st, "pc-pop-out-view");
            fig = findall(groot, "Type", "figure", "Tag", "pc-pop-out-figure");
            testCase.assertNumElements(fig, 1);
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(folder.Folder, "time.fig");
            savefig(fig, file);
            delete(fig);
            g = openfig(file, "invisible");
            testCase.addTeardown(@() delete(g(isvalid(g))));
            ax = findobj(g, "Type", "axes");
            for name = ["dark" "light"]
                theme(g, name); drawnow
                keys = findobj(ax, "Tag", "pc-time-key", "-and", "UserData", true);
                testCase.assertNotEmpty(keys);
                for h = keys.'
                    testCase.verifyEqual(h.Color, ax.XColor, name);
                end
            end
        end

        function longSliderLimitsShowWhole(testCase)
            [st, ~] = testCase.studio("x'=y" + newline + "y'=-a*x-y" + newline ...
                + "par a=1" + newline + "init x=1,y=0" + newline + "done" + newline);
            st.Figure.Position(3:4) = [1100 700];
            st.applyLayout();
            testCase.enter(st, "pc-slider-from-1", -0.000123456);
            testCase.enter(st, "pc-slider-to-1", 123456);
            for tag = ["pc-slider-from-1" "pc-slider-to-1"]
                box = findobj(st.Figure, "Tag", tag);
                shown = strtrim(sprintf(box.ValueDisplayFormat, box.Value));
                width = box.Parent.ColumnWidth{box.Layout.Column};
                testCase.verifyGreaterThanOrEqual(width, 7 * strlength(shown) + 8, ...
                    tag + " cuts " + shown);
            end
            % The slider keeps a length that can be dragged.
            row = findobj(st.Figure, "Tag", "pc-slider-1").Parent;
            fixed = sum([row.ColumnWidth{[1 2 4 5 6 7]}]) + 6 * row.ColumnSpacing;
            testCase.verifyLessThanOrEqual(fixed, st.plotWidth() - 40);
        end
        function aZAxisChosenInTheListHoldsTheRun(testCase)
            st = phasecont.app.Studio(Visible="off");
            testCase.addTeardown(@() delete(st));
            m = phasecont.Model.fromSource("x'=10*(y-x)" + newline + "y'=x*(28-z)-y" + newline ...
                + "z'=x*y-8/3*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            p = st.openEdited(m, true);
            box = findobj(st.Figure, "Tag", "pc-z-axis");
            box.Value = "z";
            fcn = box.ValueChangedFcn;
            fcn(box, struct("Value", "z", "PreviousValue", "(none)"));
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            testCase.assertNotEmpty(runs);
            testCase.verifyGreaterThanOrEqual(p.ZWindow(2), max(runs{1}.X(:, 3)));
            % A script keeps the start value +/- max(1, |value|).
            p.setZAxis("(none)");
            p.setZAxis("z");
            testCase.verifyEqual(p.ZWindow, [0 2]);
        end

        function theTimeTitleFollowsAZoom(testCase)
            [st, p] = testCase.studio("x'=1" + newline + "y'=-y" + newline ...
                + "init x=0,y=1" + newline + "done" + newline);
            tab = findobj(st.Figure, "Type", "uitab", "Title", "Time");
            tab.Parent.SelectedTab = tab;
            fcn = tab.Parent.SelectionChangedFcn;
            fcn(tab.Parent, struct("NewValue", tab, "OldValue", tab));
            p.editMaxSteps(20);
            p.setT(1000);
            tr = p.addTrajectory(0, 1);
            testCase.assertEqual(tr.Stop, "MaxSteps");
            marks = findobj(st.Figure, "Tag", "pc-time-stop");
            testCase.assertNotEmpty(marks);
            ax = marks(1).Parent;
            testCase.verifySubstring(string(ax.Title.String), "(x)");
            ax.XLim = [0 tr.T(end) / 2];
            testCase.verifyFalse(contains(string(ax.Title.String), "(x)"));
            testCase.verifySubstring(string(ax.Title.String), "stopped early");
            ax.XLim = [0 tr.T(end) * 1.1];
            testCase.verifySubstring(string(ax.Title.String), "(x)");
            ax.XLim = [0 tr.T(end) / 2];
            ax.XLimMode = "auto";
            testCase.verifySubstring(string(ax.Title.String), "(x)");
        end

        function aPointKeepsItsNameAfterAStartValueChanged(testCase)
            [~, p] = testCase.studio("x'=x-x^3" + newline + "y'=-y" + newline ...
                + "init x=-0.5,y=0" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 3);
            p.setWindow([0.5 1.5 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            p.setSlice("x", 0.3);
            p.setWindow([-0.5 1.5 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 2);
            names = sort(string(get(findobj(p.Axes, "Tag", "pc-point-name"), "String")));
            testCase.verifyEqual(names, ["P2"; "P3"]);
        end

        % ---- phasecont.phasePortrait ----

        function theWindowOfAForcedModelHoldsTheRun(testCase)
            m = phasecont.Model.fromSource("x'=y" + newline + "y'=-x-0.2*y+cos(t)" + newline ...
                + "done" + newline);
            testCase.addTeardown(@() delete(m));
            fig = phasecont.phasePortrait(m, Start = [3 0], T = 30);
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            ax = findobj(fig, "Type", "axes");
            h = findobj(ax, "Tag", "pc-trajectory");
            testCase.assertNotEmpty(h);
            testCase.verifyLessThanOrEqual(ax.XLim(1), min(h.XData));
            testCase.verifyGreaterThanOrEqual(ax.XLim(2), max(h.XData));
            testCase.verifyLessThanOrEqual(ax.YLim(1), min(h.YData));
            testCase.verifyGreaterThanOrEqual(ax.YLim(2), max(h.YData));
        end

        function aForcedModelWithOneVariableIsRefused(testCase)
            m = phasecont.Model.fromSource("x'=cos(t)-x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            try
                fig = phasecont.phasePortrait(m, Start = 1, T = 5);
                testCase.addTeardown(@() delete(fig(isvalid(fig))));
                testCase.verifyFail("no error");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:portrait:oneVariableUsesT");
                testCase.verifySubstring(string(err.message), "phasecont.simulate");
            end
        end

        function aWindowInTheWrongOrderIsRefusedAsSuch(testCase)
            m = phasecont.Model.fromEquations(["x' = y"; "y' = -x"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            testCase.verifyError(@() phasecont.phasePortrait(m, Window = [1 0 0 1]), ...
                "phasecont:portrait:badWindow");
            testCase.verifyError(@() phasecont.phasePortrait(m, Window = [0 1 1 0]), ...
                "phasecont:portrait:badWindow");
        end

        function aFailedSearchIsWarnedAbout(testCase)
            % A search that fails, put in the place of phasecont.equilibria.
            m = phasecont.Model.fromEquations(["x' = y"; "y' = -x"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            mkdir(fullfile(folder.Folder, "+phasecont"));
            writelines(["function varargout = equilibria(varargin)"; ...
                "error(""phasecont:engine:test"", ""the search broke"");"; "end"], ...
                fullfile(folder.Folder, "+phasecont", "equilibria.m"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder.Folder));
            testCase.assertSubstring(which("phasecont.equilibria"), folder.Folder);
            fig = testCase.verifyWarning(@() phasecont.phasePortrait(m, Window = [-1 1 -1 1]), ...
                "phasecont:portrait:noEquilibria");
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            testCase.verifySubstring(string(lastwarn), "the search broke");
        end
    end

    methods
        function [st, p, m] = studio(testCase, source)
            m = phasecont.Model.fromSource(source);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible="off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            p = st.Plane;
        end

        function push(testCase, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(b, 1);
            fcn = b.ButtonPushedFcn;
            fcn(b, []);
        end

        function enter(testCase, st, tag, value)
            box = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(box, 1);
            box.Value = value;
            fcn = box.ValueChangedFcn;
            fcn(box, []);
        end
    end
end
