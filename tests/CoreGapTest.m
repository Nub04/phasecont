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
