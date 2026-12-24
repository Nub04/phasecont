classdef CoreGapTest < matlab.unittest.TestCase
    % Controls and options that no other test reaches: the Newton limits of
    % equilibria, the controls of the phase plane and the row buttons of the
    % model editor.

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

    methods
        function st = studio(testCase)
            m = phasecont.Model.fromEquations(["x' = x - x^3" "y' = -y"], ...
                Params = struct(p = 1, q = 2), Init = struct(x = 0.5, y = 0.5));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end
    end

    methods (Test)
        function maxIterAndTolOfEquilibriaReachNewton(testCase)
            % Newton on x^2 - 2 from 10 goes to 10 - 98/20 = 5.1 in one step.
            m = phasecont.Model.fromEquations("x' = x^2 - 2", Init = struct(x = 1));
            testCase.addTeardown(@() delete(m));
            [pts, raw] = phasecont.equilibria(m, 10, MaxIter = 1);
            testCase.verifyFalse(raw.Converged);
            testCase.verifyEmpty(pts);
            pts = phasecont.equilibria(m, 10);
            testCase.verifyEqual(pts.U, sqrt(2), AbsTol = 1e-9);
            % A tolerance of 1 takes the first step that is below it.
            loose = phasecont.equilibria(m, 1.5, Tol = 1);
            testCase.verifyGreaterThan(abs(loose.U - sqrt(2)), 1e-6);
        end
        function thePlaneControlsAreWired(testCase)
            st = testCase.studio();
            plane = st.Plane;
            drops = findobj(st.Figure, "Type", "uidropdown");
            pick = @(items) drops(arrayfun(@(d) isequal(string(d.Items), items), drops));
            d = pick(["Forward" "Backward" "Both"]);
            testCase.assertNumElements(d, 1);
            d.Value = 'Both';
            d.ValueChangedFcn(d, []);
            testCase.verifyEqual(plane.Direction, "Both");
            c = pick(["Integrate" "Equilibrium"]);
            testCase.assertNumElements(c, 1);
            c.Value = 'Equilibrium';
            c.ValueChangedFcn(c, []);
            testCase.verifyEqual(plane.ClickMode, "Equilibrium");
            c.Value = 'Integrate';
            c.ValueChangedFcn(c, []);
            axesDrops = pick(["x" "y"]);
            testCase.assertNumElements(axesDrops, 2);
            old = plane.Window;
            first = axesDrops(1);
            second = axesDrops(2);
            first.Value = 'x';
            second.Value = 'y';
            swapped = [plane.XIndex plane.YIndex];
            first.ValueChangedFcn(first, []);
            testCase.verifyEqual(sort([plane.XIndex plane.YIndex]), [1 2], mat2str(swapped));
            fields = findobj(st.Figure, "Type", "uinumericeditfield");
            fields = fields(arrayfun(@(x) ~isempty(x.ValueChangedFcn) && ...
                contains(func2str(x.ValueChangedFcn), "onWindowChanged"), fields));
            testCase.assertNumElements(fields, 4);
            % Some field holds the lower x bound; y may have the same value.
            same = fields(arrayfun(@(x) x.Value == old(1), fields));
            testCase.assertNotEmpty(same, mat2str(old));
            want = old(1) - 1;
            same(1).Value = want;
            same(1).ValueChangedFcn(same(1), []);
            now = plane.Window;
            testCase.verifyEqual(nnz(now ~= old), 1, mat2str(now));
            testCase.verifyTrue(any(now == want), mat2str(now));
        end
        function theRowButtonsOfTheEditorWork(testCase)
            st = testCase.studio();
            table = findobj(st.Figure, "Tag", "pc-editor-params");
            testCase.assertNumElements(table, 1);
            % The tables start empty for a model given as equations.
            testCase.assertSize(table.Data, [0 2]);
            add = buttonOf(st.Figure, "Add row", "Params");
            del = buttonOf(st.Figure, "Delete row", "Params");
            add.ButtonPushedFcn(add, []);
            add.ButtonPushedFcn(add, []);
            testCase.verifySize(table.Data, [2 2]);
            table.Data(:, 1) = {'a'; 'b'};
            table.CellSelectionCallback(table, struct("Indices", [1 1]));
            del.ButtonPushedFcn(del, []);
            testCase.verifyEqual(table.Data(:, 1), {'b'});
            % Check builds the model of the tab that is showing and says so.
            says = @() any(arrayfun(@(l) startsWith(strjoin(string(l.Text)), ...
                "OK: 2 variable(s) (x, y), 2 parameter(s)."), ...
                findobj(st.Figure, "Type", "uilabel")));
            testCase.verifyFalse(says());
            check = findobj(st.Figure, "Type", "uibutton", "Text", "Check");
            check = check(arrayfun(@(b) contains(func2str(b.ButtonPushedFcn), "onCheck"), check));
            testCase.assertNumElements(check, 1);
            check.ButtonPushedFcn(check, []);
            testCase.verifyTrue(says());
        end
    end
end

function b = buttonOf(fig, text, key)
all = findobj(fig, "Type", "uibutton", "Text", text);
b = all(arrayfun(@(x) capturedKey(x.ButtonPushedFcn) == key, all));
assert(isscalar(b), "no " + text + " button for " + key);
end

function k = capturedKey(f)
w = functions(f).workspace{1};
k = string(w.key);
end
