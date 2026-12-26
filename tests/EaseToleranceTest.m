classdef EaseToleranceTest < matlab.unittest.TestCase
    % RelTol and AbsTol, and Rtol and Atol, are the same two tolerances in
    % simulate, ensemble, fit and the options boxes of Studio.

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
        function simulateTakesBothSpellings(testCase)
            m = testCase.model();
            run = @(varargin) phasecont.simulate(m, [1 0], [0 5], varargin{:});
            want = run("RelTol", 1e-5, "AbsTol", 1e-7);
            for names = {["Rtol" "Atol"], ["rtol" "atol"], ["Rt" "At"], ["R" "A"], ...
                    ["Re" "Ab"], ["Rtol" "AbsTol"]}
                n = names{1};
                tr = run(n(1), 1e-5, n(2), 1e-7);
                testCase.verifyEqual(tr.T, want.T, join(n));
                testCase.verifyEqual(tr.X, want.X, join(n));
            end
            testCase.verifyNotEqual(numel(run().T), numel(want.T));
        end

        function ensembleTakesBothSpellings(testCase)
            m = testCase.model();
            run = @(varargin) phasecont.ensemble(m, [1 0; 2 0].', [], [0 1 5], ...
                "Backend", "cpu", "Precision", "double", varargin{:});
            want = run("Rtol", 1e-5, "Atol", 1e-7);
            for names = {["RelTol" "AbsTol"], ["reltol" "abstol"], ["R" "A"], ...
                    ["Rt" "Ab"]}
                n = names{1};
                r = run(n(1), 1e-5, n(2), 1e-7);
                testCase.verifyEqual(r.States, want.States, join(n));
                testCase.verifyEqual(r.Job, want.Job, join(n));
            end
            job = phasecont.Run.ensemble(m, [1; 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", RelTol = 1e-5, AbsTol = 1e-7);
            testCase.addTeardown(@() delete(job));
            r = job.result();
            testCase.verifyEqual([r.Job.Rtol r.Job.Atol], [1e-5 1e-7]);
        end

        function fitTakesBothSpellings(testCase)
            m = testCase.model();
            t = (0.5:0.5:3).';
            tr = phasecont.simulate(m, [1 0], [0 3]);
            Y = interp1(tr.T, tr.X(:, 1), t, "spline");
            run = @(varargin) phasecont.fit(m, [1; 0], struct(a = 0.3), t, Y, ...
                "Fit", "a", "Observe", "x", "T0", 0, "FdStep", 1e-6, "FdScale", 1, ...
                "Tau", 1e-3, "GradTol", 1e-10, "StepTol", 1e-10, "MaxIter", 20, varargin{:});
            want = run("Rtol", 1e-8, "Atol", 1e-10);
            r = run("RelTol", 1e-8, "AbsTol", 1e-10);
            testCase.verifyEqual(r.Estimate, want.Estimate);
            testCase.verifyEqual(r.History, want.History);
            r = run("R", 1e-8, "A", 1e-10);
            testCase.verifyEqual(r.Estimate, want.Estimate);
            testCase.refused(@() run("Rtol", 1e-8, "RelTol", 1e-8, "Atol", 1e-10), ...
                "phasecont:fit:badOption", "Rtol and RelTol");
        end

        function bothSpellingsOfOneToleranceAreRefused(testCase)
            m = testCase.model();
            testCase.refused(@() phasecont.simulate(m, [1 0], [0 1], Rtol = 1e-6, RelTol = 1e-6), ...
                "phasecont:model:badOption", "Rtol and RelTol");
            testCase.refused(@() phasecont.simulate(m, [1 0], [0 1], Atol = 1e-6, AbsTol = 1e-6), ...
                "phasecont:model:badOption", "Atol and AbsTol");
            testCase.refused(@() phasecont.ensemble(m, [1; 0], [], [0 1], Precision = "double", ...
                Rtol = 1e-6, RelTol = 1e-7, Atol = 1e-9), ...
                "phasecont:ensemble:badOption", "Rtol and RelTol");
            testCase.refused(@() phasecont.ensemble(m, [1; 0], [], [0 1], Precision = "double", ...
                Rtol = 1e-6, Atol = 1e-9, AbsTol = 1e-9), ...
                "phasecont:ensemble:badOption", "Atol and AbsTol");
        end

        function aMessageNamesWhatWasTyped(testCase)
            m = testCase.model();
            testCase.refused(@() phasecont.ensemble(m, [1; 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", RelTol = -1, AbsTol = 1e-9), ...
                "phasecont:ensemble:badOption", "RelTol");
            testCase.refused(@() phasecont.simulate(m, [1 0], [0 1], Rtol = -1), ...
                "phasecont:model:badOption", "Rtol");
            testCase.refused(@() phasecont.ensemble(m, [1; 0], [], [0 1], Precision = "double", ...
                Dt = 0.1, Hmax = 1, RelTol = 1e-6), ...
                "phasecont:ensemble:ambiguousMethod", "not both");
            map = phasecont.Model.fromSource("x(t+1)=0.5*x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(map));
            testCase.refused(@() phasecont.ensemble(map, 1, [], [0 2], Precision = "double", ...
                RelTol = 1e-6), "phasecont:ensemble:mapOption", "RelTol");
            testCase.refused(@() phasecont.simulate(map, 1, [0 2], Atol = 1e-6), ...
                "phasecont:simulate:mapOption", "Atol");
        end

        function theEnsembleTabTakesBothSpellings(testCase)
            st = testCase.studio();
            e = st.Ensembler;
            e.setGrid(2);
            e.setT(1);
            e.setPrecision("double");
            e.setBackend("cpu");
            % The filled tolerance leaves its box when More names the other
            % spelling.
            e.setMore("RelTol = 1e-5, AbsTol = 1e-7");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyEqual([e.Result.Job.Rtol e.Result.Job.Atol], [1e-5 1e-7]);
            % A typed box and More: More wins, as for Rtol.
            e.setRtol(1e-3);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyEqual(e.Result.Job.Rtol, 1e-5);
            e.setMore("Rtol = 1e-4, RelTol = 1e-5, AbsTol = 1e-7");
            testCase.refused(@() e.start(), "phasecont:app:badOption", "Rtol and RelTol");
        end

        function theFitTabTakesBothSpellings(testCase)
            st = testCase.studio();
            f = st.Fitter;
            t = (0.5:0.5:3).';
            assignin("base", "pcEaseData", [t exp(-0.5 * t)]);
            testCase.addTeardown(@() evalin("base", "clear pcEaseData"));
            f.setData("pcEaseData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0([1 0]);
            common = "T0 = 0, FdStep = 1e-6, FdScale = 1, Tau = 1e-3, GradTol = 1e-10, " + ...
                "StepTol = 1e-10, MaxIter = 20, ";
            f.setOptions(common + "RelTol = 1e-8, AbsTol = 1e-10");
            r = f.run();
            testCase.verifyEqual(r.Estimate, 0.5, AbsTol = 1e-5);
            testCase.verifyNotEmpty(f.Overlay);
            f.setOptions(common + "Atol = 1e-10, RelTol = 1e-8, Rtol = 1e-8");
            testCase.refused(@() f.run(), "phasecont:app:badOption", "Rtol and RelTol");
        end
    end

    methods
        function m = model(testCase)
            m = phasecont.Model.fromSource("par a=0.5" + newline + "x'=-a*x+y" + newline + ...
                "y'=-y" + newline + "init x=1,y=0" + newline + ...
                "@ xlo=-1, xhi=2, ylo=-1, yhi=2" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function st = studio(testCase)
            m = testCase.model();
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function refused(testCase, f, id, part)
            try
                f();
                testCase.verifyFail("no error: " + func2str(f));
            catch err
                testCase.verifyEqual(string(err.identifier), id, err.message);
                testCase.verifySubstring(string(err.message), part);
            end
        end
    end
end
