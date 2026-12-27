classdef EaseListTest < matlab.unittest.TestCase
    % The Points list, the names of polar coordinates and the window after a
    % change of coordinates.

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
        function theTypeComesFirstWithTwoHiddenCoordinates(testCase)
            p = testCase.plane("x'=-x" + newline + "y'=-y" + newline + "z'=z-3" ...
                + newline + "w'=-w" + newline + "init x=1,y=1,z=0,w=0" + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            tbl = findobj(p.Figure, "Tag", "pc-auto-table");
            type = string(tbl.Data{1, end});
            testCase.verifyTrue(startsWith(type, p.AutoEquilibria.Type + "; z = 3"), type);
            testCase.verifyTrue(endsWith(type, "w = 0"), type);
        end

        function theTypeColumnHoldsItsText(testCase)
            % The side column of a 1400 by 800 window is too narrow for the
            % type of a 3D saddle: the column takes the pixels of the text.
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position(3:4) = [1400 800];
            st.applyLayout();
            m = phasecont.Model.fromSource("x'=x" + newline + "y'=-y" + newline + "z'=-z" ...
                + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st.openModel(m);
            st.Plane.setZAxis("z");
            drawnow
            tbl = findobj(st.Figure, "Tag", "pc-auto-table");
            testCase.assertNotEmpty(tbl.Data);
            text = max(cellfun(@numel, tbl.Data(:, end)));
            last = tbl.ColumnWidth{end};
            testCase.assertTrue(isnumeric(last), "the column stretches and cuts the text");
            testCase.verifyGreaterThanOrEqual(last, 6 * text);
        end

        function polarNamesInAnotherRoleAreNamed(testCase)
            p = testCase.plane("theta'=1" + newline + "r'=r*(1-r)" + newline ...
                + "init theta=0,r=0.5" + newline + "done" + newline);
            p.setCoordinates("polar");
            testCase.verifySubstring(p.Status, "theta is read as the radius");
            testCase.verifyEqual(p.XIndex, 1, "nothing is swapped");
            p.setAxes("r", "theta");
            testCase.verifyFalse(contains(p.Status, "is read as"));
            p.setAxes("theta", "r");
            testCase.verifySubstring(p.Status, "r as the angle");
        end

        function theWindowFitsTheRunsAfterNewCoordinates(testCase)
            p = testCase.plane("r'=r*(1-r)" + newline + "theta'=1" + newline ...
                + "init r=3,theta=0" + newline + "done" + newline);
            p.addTrajectory(3, 0);
            drop = findobj(p.Figure, "Tag", "pc-coordinates");
            drop.Value = 'polar';
            drop.ValueChangedFcn(drop, struct());
            testCase.verifyEqual(p.Coordinates, "polar");
            testCase.verifySubstring(p.Status, "fitted to the runs");
            tr = p.Items{end};
            x = tr.X(:, 1) .* cos(tr.X(:, 2));
            testCase.verifyGreaterThanOrEqual(p.Window(2), max(x));
            testCase.verifyLessThan(p.Window(2), 3.5);
            % Without a run the default window comes, as before.
            p.clear();
            drop.Value = 'euclidean';
            drop.ValueChangedFcn(drop, struct());
            testCase.verifyFalse(contains(p.Status, "fitted"));
            q = testCase.plane("r'=r*(1-r)" + newline + "theta'=1" + newline ...
                + "init r=3,theta=0" + newline + "done" + newline);
            q.addTrajectory(3, 0);
            q.setCoordinates("polar");
            testCase.verifyEqual(q.Window, [-6 6 -6 6], "a script call is as before");
        end
    end

    methods
        function p = plane(testCase, text)
            file = string(tempname) + ".ode";
            writelines(text, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            p = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(p));
        end
    end
end
