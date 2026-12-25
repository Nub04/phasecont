classdef StudioPlaneLastRoundTest < matlab.unittest.TestCase
    % Faults of the phase plane that were repaired last in release 1.1.1:
    % the type of a double zero point, the settings column, the Open button
    % of a plane window, Fit pressed again, 3D files and button texts.

    properties (Constant)
        Damped = "par d=0.2" + newline + "x'=y" + newline + "y'=-x-d*y" + newline ...
            + "init x=1,y=0" + newline + "done" + newline
        Saddle = "x'=x" + newline + "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + "x'=s*(y-x)" + newline ...
            + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + "init x=-7.5,y=-3.6,z=30" ...
            + newline + "done" + newline
        Lorenz3D = "par s=10,r=28,b=2.6666666666666665" + newline + "x'=s*(y-x)" + newline ...
            + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + "init x=-7.5,y=-3.6,z=30" ...
            + newline + "@ total=40,xp=x,yp=y,zp=z,axes=3d" + newline ...
            + "@ xmin=-20,xmax=20,ymin=-30,ymax=30,zmin=0,zmax=50" + newline ...
            + "@ xlo=-1.5,xhi=1.5,ylo=-1.5,yhi=1.5" + newline + "done" + newline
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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = window(testCase, text)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(testCase.model(text));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function c = typeAt(testCase, text, start)
            pt = phasecont.equilibrium(testCase.model(text), start);
            c = pt.classify();
        end
    end

    methods (Test)
        % ---- a double zero eigenvalue with a complex pair ----

        function theBogdanovTakensAndCuspPointsHaveAZeroEigenvalue(testCase)
            nl = newline;
            models = [ ...
                "x'=y" + nl + "y'=x^2+x*y" + nl + "done" + nl, ...
                "x'=y" + nl + "y'=x^2" + nl + "done" + nl, ...
                "x'=y" + nl + "y'=-x^3" + nl + "done" + nl];
            for text = models
                for x0 = [-0.5 -0.02 -0.3]
                    c = testCase.typeAt(text, [x0 0.1]);
                    what = text + " from x = " + x0;
                    testCase.verifyEqual(c.Type, "zero eigenvalue", what);
                    testCase.verifyFalse(c.Hyperbolic, what);
                    testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [0 0 2], what);
                    testCase.verifyTrue(ismember("zeroD", c.Borderline), what);
                end
            end
        end

        function trueCentersAndSlowSpiralsKeepTheirNames(testCase)
            nl = newline;
            models = { ...
                "x'=y" + nl + "y'=-x" + nl, [0.3 0.2]; ...
                "x'=1e-9*y" + nl + "y'=-1e-9*x" + nl, [0.3 0.2]; ...
                "x'=x*(1-y)" + nl + "y'=y*(x-1)" + nl, [1.3 0.8]; ...
                "x'=1e-9*x*(1-y)" + nl + "y'=1e-9*y*(x-1)" + nl, [1.3 0.8]; ...
                "x'=y" + nl + "y'=-sin(x)" + nl, [0.3 0.2]; ...
                "x'=1e-6*(-x-y+x*y)" + nl + "y'=1e-6*(x-y-x^2)" + nl, [0.1 0.1]; ...
                "x'=y" + nl + "y'=-1e-12*x-1e-6*y+x^2" + nl, [1e-13 1e-13]};
            for k = 1:size(models, 1)
                pt = phasecont.equilibrium(testCase.model(models{k, 1} + "done" + nl), models{k, 2});
                c = pt.classify();
                d = phasecont.internal.classifyJacobian(c.Jacobian, false, []);
                testCase.verifyEqual(c, d, models{k, 1});
                testCase.verifyNotEqual(c.Type, "zero eigenvalue", models{k, 1});
            end
        end

        function aPairIsReadAsZeroOnlyWhenTheMatrixStays(testCase)
            half = @(J) [J(1, :); 0.5 * J(2, :)];
            J = [0 1; -1.55e-10 -7.8e-11];
            c = phasecont.internal.classifyJacobian(J, false, [], half(J));
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual(c.Jacobian, J);
            % The same matrix as its own look-ahead: nothing moves.
            c = phasecont.internal.classifyJacobian(J, false, [], J);
            testCase.verifyEqual(c.Type, "stable spiral");
            % A matrix that shrinks as a whole keeps the matrix rule.
            J = 1e-10 * [1 -1; 1 1];
            c = phasecont.internal.classifyJacobian(J, false, [], 0.5 * J);
            testCase.verifyEqual(c.Type, "unstable spiral");
        end

        % ---- the settings column ----

        function theSettingsColumnShowsNothingThatTheRowsShow(testCase)
            st = testCase.window(testCase.Lorenz3D);
            st.Figure.Position(3:4) = [1100 700];
            st.applyLayout();
            st.setSettingsOpen(true);
            drawnow
            p = st.Plane;
            column = p.controlGrid();
            for text = ["Direction field" "Nullclines"]
                box = findall(column, "Type", "uicheckbox", "-and", "Text", text);
                testCase.verifyFalse(inSight(box, column), text);
            end
            for text = ["Clear" "Save" "Open"]
                button = findall(column, "Type", "uibutton", "-and", "Text", text);
                testCase.verifyFalse(inSight(button, column), text);
            end
            testCase.verifyFalse(inSight(testCase.one(st, "pc-t-field"), column), "T");
            % The list Direction stays: Backward alone is no button.
            list = findall(column, "Type", "uidropdown");
            backward = arrayfun(@(h) any(strcmp(h.Items, 'Backward')), list);
            testCase.verifyTrue(inSight(list(backward), column), "Direction");
            % The note has no scroll bar.
            whole = column.Parent;
            text = whole.Children(arrayfun(@(h) h.Layout.Row == 2, whole.Children));
            testCase.verifyGreaterThanOrEqual(whole.RowHeight{2}, ...
                sum([text.RowHeight{:}]) + text.RowSpacing);
            % A script still works a hidden control.
            T = str2double(testCase.one(st, "pc-t-field").Value);
            b = testCase.one(st, "pc-t-double");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(p.T, 2 * T);
            box = findall(column, "Type", "uicheckbox", "-and", "Text", "Nullclines");
            box.Value = true;
            box.ValueChangedFcn(box, struct());
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-nullcline"));
        end

        % ---- the Open button of a plane's own window ----

        function theOwnWindowOfAPlaneShowsNoGrayOpenButton(testCase)
            p = phasecont.app.PhasePlane(testCase.model(testCase.Damped), Visible = "off");
            testCase.addTeardown(@() delete(p));
            open = findobj(p.Figure, "Tag", "pc-tool-open");
            testCase.verifyEqual(string(open.Visible), "off");
            testCase.verifyEqual(string(findobj(p.Figure, "Tag", "pc-tool-save-session").Visible), "on");
            % The Open button of the column is the one that works here.
            column = p.controlGrid();
            testCase.verifyTrue(inSight(findall(column, "Type", "uibutton", "-and", "Text", "Open"), column));
            st = testCase.window(testCase.Damped);
            testCase.verifyEqual(string(testCase.one(st, "pc-tool-open").Visible), "on");
        end

        % ---- Fit pressed again ----

        function fitPressedAgainKeepsTheWindow(testCase)
            p = phasecont.app.PhasePlane(testCase.model(testCase.Saddle), Visible = "off");
            testCase.addTeardown(@() delete(p));
            p.clickAt(0.5, 0.5);
            p.fitWindow();
            w = p.Window;
            testCase.verifyLessThanOrEqual(diff(w(1:2)), 15);
            testCase.verifyLessThanOrEqual(diff(w(3:4)), 15);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
            % The window on screen before does not count.
            p.setWindow([-100 100 -100 100]);
            p.fitWindow();
            testCase.verifyEqual(p.Window, w, AbsTol = 1e-9);
        end

        % ---- a 3D file of XPPAUT ----

        function aThreeDFileOpensWithItsBox(testCase)
            p = phasecont.app.PhasePlane(testCase.model(testCase.Lorenz3D), Visible = "off");
            testCase.addTeardown(@() delete(p));
            testCase.verifyEqual(p.Window, [-20 20 -30 30]);
            testCase.verifySubstring(join(p.Notes), "Not used: @ xlo, xhi, ylo, yhi");
            p.setZAxis("z");
            testCase.verifyEqual(p.ZWindow, [0 50]);
        end

        function theFirstViewOfAThreeDFileKeepsItsZRange(testCase)
            st = testCase.window(testCase.Lorenz3D);
            st.Plane.clickAt(1, 1);
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "3D");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
            testCase.verifyEqual(st.Plane.ZIndex, 3);
            testCase.verifyEqual(st.Plane.ZWindow, [0 50]);
        end

        function aFileWithoutAxes3dKeepsItsFlatWindow(testCase)
            text = replace(testCase.Lorenz3D, ",axes=3d", "");
            p = phasecont.app.PhasePlane(testCase.model(text), Visible = "off");
            testCase.addTeardown(@() delete(p));
            testCase.verifyEqual(p.Window, [-1.5 1.5 -1.5 1.5]);
            testCase.verifySubstring(join(p.Notes), "Not used: @ xmin, xmax, ymin, ymax, zmin, zmax");
        end

        % ---- the status lines ----

        function theOpeningStatusSaysWhenNoEquilibriumWasFound(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(testCase.model("x'=1" + newline + "y'=x" + newline ...
                + "init x=0,y=0" + newline + "done" + newline), true);
            testCase.verifySubstring(st.Plane.Status, "The search found no equilibrium inside the window.");
            testCase.verifyFalse(contains(st.Plane.Status, "Points lists"), st.Plane.Status);
            b = testCase.one(st, "pc-btn-reset");
            b.ButtonPushedFcn(b, struct());
            testCase.verifySubstring(st.Plane.Status, "The search found no equilibrium inside the window.");
            st.openEdited(testCase.model("x(t+1)=x+1" + newline + "y(t+1)=y" + newline ...
                + "init x=0,y=0" + newline + "done" + newline), true);
            testCase.verifySubstring(st.Plane.Status, "The search found no fixed point inside the window.");
            % Nothing is said of a search that was not run: with the box off
            % and for a delay model.
            st.openEdited(testCase.model("x'=1" + newline + "y'=x" + newline ...
                + "init x=0,y=0" + newline + "done" + newline), true);
            st.Plane.showEquilibria(false);
            t = testCase.one(st, "pc-auto-table");
            testCase.verifyFalse(contains(strjoin(string(t.Tooltip)), "search found no"), "search off");
            st.openEdited(testCase.model("x'=y" + newline + "y'=-delay(x,1)" + newline ...
                + "init x=1,y=0" + newline + "done" + newline), true);
            testCase.verifyFalse(contains(st.Plane.Status, "search found no"), st.Plane.Status);
            t = testCase.one(st, "pc-auto-table");
            testCase.verifyFalse(contains(strjoin(string(t.Tooltip)), "search found no"), "delay");
        end
    end
end

function tf = inSight(h, grid)
% True when H and every container of it up to GRID are visible.
assert(isscalar(h), "one control");
tf = true;
while h ~= grid
    tf = tf && h.Visible == "on";
    h = h.Parent;
end
end
