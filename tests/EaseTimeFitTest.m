classdef EaseTimeFitTest < matlab.unittest.TestCase
    % The Time tab of the Studio window draws the data and the fitted curve
    % of the Fit tab against t, for every observed variable that is chosen
    % in its list. The windows are hidden.

    properties (Constant)
        Model = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline ...
            + "init x=1,y=1" + newline + "@ xlo=-0.5, xhi=1.5, ylo=-0.5, yhi=1.5" + newline ...
            + "done" + newline
        Options = "T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " ...
            + "GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100"
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function [st, f] = open(testCase)
            m = phasecont.Model.fromSource(testCase.Model);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            f = st.Fitter;
        end

        function D = fit(testCase, f, observe, fitted)
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
            if observe == "y"
                D = D(:, [1 3]);
            end
            assignin("base", "pcEaseFitData", D);
            testCase.addTeardown(@() evalin("base", "clear pcEaseFitData"));
            f.setData("pcEaseFitData");
            f.setFit(fitted);
            f.setObserve(observe);
            f.setX0([1 1]);
            f.setOptions(testCase.Options);
            f.run();
        end

        function showTime(~, st)
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", new));
        end

        function h = in(testCase, st, tag)
            ax = findobj(st.Figure, "Tag", "pc-time-axes");
            testCase.assertNumElements(ax, 1);
            h = findobj(ax, "Tag", tag);
        end
    end

    methods (Test)
        function theTimeTabShowsDataAndFittedCurveOfEachObservedVariable(testCase)
            [st, f] = testCase.open();
            D = testCase.fit(f, ["x" "y"], ["a" "c"]);
            testCase.showTime(st);
            path = testCase.in(st, "pc-fit-time-path");
            data = testCase.in(st, "pc-fit-time-data");
            testCase.assertNumElements(path, 2);
            testCase.assertNumElements(data, 2);
            for k = 1:2
                name = ["x" "y"];
                d = findobj(data, "UserData", name(k));
                testCase.verifyEqual([d.XData(:) d.YData(:)], D(:, [1 1 + k]));
                p = findobj(path, "UserData", name(k));
                testCase.verifyEqual(p.XData([1 end]), [0 3]);
                testCase.verifyEqual(p.YData(1), 1);
                testCase.verifyEqual(p.YData(end), exp(-(0.5 + 1.5 * (k - 1)) * 3), AbsTol = 1e-5);
            end
            keys = testCase.in(st, "pc-time-key");
            testCase.verifyEqual(sort(string({keys.DisplayName})), ["data" "fit" "x" "y"]);
            % The message of an empty tab does not lie over the fit.
            testCase.verifyEmpty(testCase.in(st, "pc-time-empty"));
            % Both observed and both plane axes: the plane shows the data.
            testCase.verifyFalse(contains(st.Status, "Time tab"), st.Status);
        end

        function theStatusPointsToTheTimeTabWhenThePlaneCannotShowTheData(testCase)
            [st, f] = testCase.open();
            testCase.fit(f, "y", "c");
            testCase.verifySubstring(st.Status, "See the Time tab for the data against t.");
            testCase.showTime(st);
            d = testCase.in(st, "pc-fit-time-data");
            testCase.assertNumElements(d, 1);
            testCase.verifyEqual(string(d.UserData), "y");
        end

        function theListChoosesWhichFitIsDrawn(testCase)
            [st, f] = testCase.open();
            testCase.fit(f, ["x" "y"], ["a" "c"]);
            testCase.showTime(st);
            list = findobj(st.Figure, "Tag", "pc-time-vars");
            list.Value = "y";
            list.ValueChangedFcn(list, []);
            d = testCase.in(st, "pc-fit-time-data");
            testCase.assertNumElements(d, 1);
            testCase.verifyEqual(string(d.UserData), "y");
        end

        function clearingTheFitRemovesItFromTheTimeTab(testCase)
            [st, f] = testCase.open();
            testCase.fit(f, ["x" "y"], ["a" "c"]);
            testCase.showTime(st);
            testCase.assertNotEmpty(testCase.in(st, "pc-fit-time-path"));
            f.clearOverlay();
            testCase.verifyEmpty(testCase.in(st, "pc-fit-time-path"));
            testCase.verifyEmpty(testCase.in(st, "pc-fit-time-data"));
            keys = testCase.in(st, "pc-time-key");
            testCase.verifyEqual(sort(string({keys.DisplayName})), ["x" "y"]);
        end

        function theSlopeFieldLeavesTheWholeFitInView(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=-a*x" + newline ...
                + "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            f = st.Fitter;
            t = (0.5:0.5:3).';
            assignin("base", "pcEaseFitData", [t 5 * exp(-0.5 * t)]);
            testCase.addTeardown(@() evalin("base", "clear pcEaseFitData"));
            f.setData("pcEaseFitData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0(5);
            f.setOptions(testCase.Options);
            f.run();
            for withRun = [false true]
                if withRun
                    % A run that ends before the data and lies below them.
                    st.Plane.setT(1);
                    st.Plane.clickAt(0.1, 0);
                end
                testCase.showTime(st);
                testCase.assertNotEmpty(testCase.in(st, "pc-time-field"));
                d = testCase.in(st, "pc-fit-time-data");
                p = testCase.in(st, "pc-fit-time-path");
                testCase.assertNumElements(d, 1);
                ax = findobj(st.Figure, "Tag", "pc-time-axes");
                testCase.verifyLessThanOrEqual(ax.XLim(1), min([d.XData p.XData]));
                testCase.verifyGreaterThanOrEqual(ax.XLim(2), max([d.XData p.XData]));
                testCase.verifyLessThan(ax.YLim(1), min([d.YData p.YData]));
                testCase.verifyGreaterThan(ax.YLim(2), max([d.YData p.YData]));
            end
        end

        function aChangedParameterRemovesItAndThePopOutCopiesIt(testCase)
            [st, f] = testCase.open();
            testCase.fit(f, ["x" "y"], ["a" "c"]);
            testCase.showTime(st);
            b = findobj(st.Figure, "Tag", "pc-pop-out-view");
            b.ButtonPushedFcn(b, struct());
            fig = findobj(groot, "Tag", "pc-pop-out-figure");
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-fit-time-data"));
            st.Plane.setParameter("a", 2);
            testCase.verifyEmpty(testCase.in(st, "pc-fit-time-path"));
        end
    end
end
