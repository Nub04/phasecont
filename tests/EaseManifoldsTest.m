classdef EaseManifoldsTest < matlab.unittest.TestCase
    % The button Manifolds: the stable and unstable manifolds of a saddle.

    properties (Constant)
        % Saddle at the origin, unstable along x, stable along y.
        Flat = "par a=1" + newline + "x'=a*x" + newline + "y'=-y+x^2" + newline ...
            + "init x=0.5,y=0.5" + newline + "@ total=9" + newline + "done" + newline
        % The unstable manifold of the origin is y = x^2/3.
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
        function theFourBranchesLieOnTheExactCurves(testCase)
            [st, p] = testCase.studio(testCase.Flat);
            p.setWindow([-2 2 -2 2]);
            b = testCase.button(st);
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "Pick a saddle");
            p.selectPoint(1);
            testCase.verifyTrue(logical(b.Enable));
            testCase.push(st);
            lines = findobj(p.Axes, "Tag", "pc-manifold");
            testCase.assertNumElements(lines, 4);
            runs = testCase.runs(p);
            testCase.assertNumElements(runs, 4);
            forward = cellfun(@(r) r.TSpan(2) > 0, runs);
            testCase.verifyEqual(nnz(forward), 2);
            for k = 1:4
                r = runs{k};
                % 1e-4 of the window off the saddle.
                testCase.verifyEqual(norm(r.X0 ./ [4; 4]), 1e-4, RelTol = 1e-6);
                if forward(k)
                    testCase.verifyEqual(r.X(:, 2), r.X(:, 1).^2 / 3, AbsTol = 1e-4);
                else
                    testCase.verifyEqual(r.X(:, 1), zeros(size(r.T)), AbsTol = 1e-12);
                end
            end
            colors = unique(reshape([lines.Color], 3, []).', "rows");
            testCase.verifySize(colors, [2 3]);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-start"));
            testCase.verifySubstring(p.Status, "1e-4 of the window");
            testCase.verifySubstring(p.Status, "T = 9");
            key = testCase.keyText(st);
            testCase.verifySubstring(key, " unstable</font>");
            testCase.verifySubstring(key, " stable</font> manifold");
            % A second press draws them once.
            testCase.push(st);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
        end

        function theyFollowTheSaddleWhenAParameterMoves(testCase)
            [st, p] = testCase.studio("par a=1" + newline + "x'=x^2-a" + newline ...
                + "y'=y" + newline + "init x=0,y=0" + newline + "@ total=3" + newline + "done" + newline);
            p.setWindow([-3 3 -2 2]);
            u = [p.AutoEquilibria.U];
            p.selectPoint(find(u(1, :) < 0, 1));
            testCase.push(st);
            testCase.assertNumElements(testCase.runs(p), 4);
            testCase.verifySubstring(p.Status, "stable");
            p.dragParameter("a", 2, false);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-manifold"));
            p.dragParameter("a", 2, true);
            runs = testCase.runs(p);
            testCase.assertNumElements(runs, 4);
            testCase.verifyEqual(runs{1}.X0(1), -sqrt(2), AbsTol = 1e-3);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            p.editParameter("a", -1);
            testCase.verifyEmpty(testCase.runs(p));
            testCase.verifySubstring(p.Status, "manifolds were removed");
        end

        function aNodeAndAFocusAreRefusedWithAReason(testCase)
            [st, p] = testCase.studio("x'=-x" + newline + "y'=-2*y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            p.selectPoint(1);
            b = testCase.button(st);
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "saddle");
            testCase.verifyError(@() p.drawManifolds(), "phasecont:app:noManifolds");
        end

        function aThreeVariableSaddleDrawsItsOneLine(testCase)
            [st, p] = testCase.studio("x'=x" + newline + "y'=-y" + newline + "z'=-2*z" ...
                + newline + "init x=0.5,y=0.5,z=0.5" + newline + "@ total=3" + newline + "done" + newline);
            p.selectPoint(1);
            b = testCase.button(st);
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "z axis");
            p.setZAxis("z");
            p.selectPoint(1);
            testCase.verifyTrue(logical(b.Enable));
            testCase.push(st);
            runs = testCase.runs(p);
            testCase.assertNumElements(runs, 2);
            testCase.verifyTrue(all(cellfun(@(r) r.TSpan(2) > 0, runs)));
            testCase.verifySubstring(p.Status, "surface");
            % The key names only what is drawn.
            key = testCase.keyText(st);
            testCase.verifySubstring(key, "unstable</font> manifold");
            testCase.verifyFalse(contains(key, " stable</font>"), key);
        end

        function theButtonStaysUnderMoreAndLeavesTheListWhole(testCase)
            [st, p] = testCase.studio(testCase.Flat);
            b = testCase.button(st);
            box = findobj(st.Figure, "Tag", "pc-auto-box");
            testCase.verifyEqual(b.Parent, box.Parent);
            list = findobj(st.Figure, "Tag", "pc-auto-table");
            testCase.verifyNumElements(list.Parent.Children, 1);
            % Picking a saddle in the plot says where the button is.
            p.setWindow([-2 2 -2 2]);
            testCase.assertTrue(p.pickNear([0 0]));
            testCase.verifySubstring(p.Status, "Manifolds under More");
        end

        function aSessionKeepsThemMarked(testCase)
            [st, p] = testCase.studio(testCase.Flat);
            p.setWindow([-2 2 -2 2]);
            p.selectPoint(1);
            testCase.push(st);
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            again = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(again));
            testCase.verifyNumElements(findobj(again.Axes, "Tag", "pc-manifold"), 4);
            testCase.verifyEmpty(findobj(again.Axes, "Tag", "pc-start"));
            testCase.verifyFalse(any(contains(again.Notes, "left out")));
            % Without manifolds the key is not written.
            p.clear();
            p.addTrajectory(1, 1);
            p.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), "manifolds"));
        end

        function aBadValueOfTheKeyIsSaid(testCase)
            [st, p] = testCase.studio(testCase.Flat);
            p.setWindow([-2 2 -2 2]);
            p.selectPoint(1);
            testCase.push(st);
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            v = jsondecode(fileread(file));
            testCase.assertTrue(isfield(v.app, "manifolds"));
            text = fileread(file);
            text = regexprep(text, '"manifolds":\s*\{[^}]*\}', '"manifolds": "all of them"');
            writelines(text, file);
            again = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(again));
            testCase.verifyTrue(any(contains(again.Notes, "manifolds")));
            testCase.verifyNumElements(findobj(again.Axes, "Tag", "pc-trajectory"), 4);
        end
    end

    methods
        function [st, p] = studio(testCase, text)
            file = string(tempname) + ".ode";
            writelines(text, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            p = st.Plane;
            p.clear();
            drawnow;
        end

        function b = button(testCase, st)
            b = findobj(st.Figure, "Tag", "pc-btn-manifolds");
            testCase.assertNumElements(b, 1);
        end

        function text = keyText(testCase, st)
            h = findobj(st.Figure, "Tag", "pc-color-line");
            testCase.assertNumElements(h, 1);
            text = string(h.Text);
        end

        function push(testCase, st)
            b = testCase.button(st);
            testCase.assertTrue(logical(b.Enable), string(b.Tooltip));
            b.ButtonPushedFcn(b, struct());
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end
    end
end
