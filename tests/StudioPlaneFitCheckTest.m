classdef StudioPlaneFitCheckTest < matlab.unittest.TestCase
    % Faults that a second look at the last repairs of the phase plane found
    % (release 1.1.1). The windows are hidden.

    properties (Constant)
        Sir = "par b=0.5,g=0.2" + newline + "s'=-b*s*i" + newline + "i'=b*s*i-g*i" ...
            + newline + "init s=0.99,i=0.01" + newline + "@ total=60" + newline + "done" + newline
        Forced = "par a=1" + newline + "x'=y" + newline + "y'=a-x-y" + newline ...
            + "init x=1,y=1" + newline + "done" + newline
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
        function p = open(testCase, text)
            % The plane with the opening picture of TEXT.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            p = st.openEdited(m, true);
        end
    end

    methods (Test)
        function fitKeepsTheWindowOverALineOfEquilibria(testCase)
            % Every point of i = 0 is an equilibrium: each window holds other
            % ones, so they must not widen the fit.
            p = testCase.open(testCase.Sir);
            p.fitWindow();
            w = p.Window;
            testCase.verifyLessThanOrEqual(diff(w(1:2)), 1.5);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
        end

        function aPointBesideALineOfEquilibriaIsStillFramed(testCase)
            % x = 0 is a line of equilibria, (1, 0) a node of its own.
            text = "x'=x*(x-1)" + newline + "y'=x*y" + newline + "init x=-0.5,y=1" ...
                + newline + "done" + newline;
            p = testCase.open(text);
            p.setWindow([-2 2 -2 2]);
            p.fitWindow();
            w = p.Window;
            testCase.verifyGreaterThanOrEqual(w(2), 1);
            testCase.verifyLessThanOrEqual(diff(w(3:4)), 2);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
        end

        function aSmallHiddenVariableIsMeasuredByItsOwnStartValue(testCase)
            % 2e-13 is not rounding residue for a variable that starts there.
            text = "x'=1-x" + newline + "y'=1-y" + newline + "z'=2e-13-z" + newline ...
                + "init x=1,y=1,z=2e-13" + newline + "done" + newline;
            p = testCase.open(text);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            tbl = findobj(p.Figure, "Tag", "pc-auto-table");
            testCase.verifySubstring(tbl.Data{1, 3}, 'z = 2e-13;');
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "z = 2e-13");
        end

        function fitFramesTheDenseCurveOfTheFitTab(testCase)
            % The Fit tab says to press Fit when its line lies outside.
            p = testCase.open(testCase.Forced);
            line(p.Axes, [1 40], [1 -30], Tag = "pc-fit-path");
            p.fitWindow();
            w = p.Window;
            testCase.verifyGreaterThanOrEqual(w(2), 40);
            testCase.verifyLessThanOrEqual(w(3), -30);
        end
    end
end
