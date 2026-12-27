classdef EaseFixesTest < matlab.unittest.TestCase
    % Small faults of 1.1.1: the sentence for a large T of a map in the
    % Ensemble tab, the display after delete(model), the help of
    % Model.jacobian, the spelling in a fit warning and the display of a
    % Point with a NaN state. The windows are hidden.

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

        function m = logistic(testCase)
            m = testCase.model("par r=2.8" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "init x=0.5" + newline + "done" + newline);
        end

        function out = shown(~, x) %#ok<INUSD>
            out = string(evalc("display(x)"));
        end
    end

    methods (Test)
        function aLargeTOfAMapInTheEnsembleTabSaysTheLargestOne(testCase)
            m = testCase.logistic();
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            st.Ensembler.setGrid(3);
            st.Ensembler.setT(5e9);
            for s = ["" "4"]
                st.Ensembler.setSamples(s);
                err = [];
                try
                    st.Ensembler.start();
                catch e
                    err = e;
                end
                testCase.assertNotEmpty(err);
                testCase.verifyEqual(err.identifier, 'phasecont:app:badOption');
                testCase.verifySubstring(err.message, "4294967295");
                testCase.verifyFalse(contains(err.message, "TSPAN"), err.message);
            end
        end

        function aDeletedMapModelStillSaysFixedPointsAndKeepsItsNames(testCase)
            m = testCase.logistic();
            eq = phasecont.equilibrium(m, 0.6);
            br = phasecont.continuation(m, eq, Free = "r", Bounds = [2 2.9]);
            tr = phasecont.simulate(m, 0.3, [0 5]);
            special = br.Specials;
            delete(m);
            testCase.verifySubstring(testCase.shown(br), "fixed points");
            out = testCase.shown(eq);
            testCase.verifySubstring(out, "x = ");
            testCase.verifySubstring(out, "r = 2.8");
            testCase.verifySubstring(out, "Multipliers");
            out = testCase.shown(tr);
            testCase.verifySubstring(out, "r = 2.8");
            if ~isempty(special)
                out = testCase.shown(special(1));
                testCase.verifyFalse(contains(out, "u1"), out);
                testCase.verifyFalse(contains(out, "p1"), out);
            end
        end

        function theHelpOfJacobianNamesItsErrorForAWrongX(testCase)
            testCase.verifySubstring(string(help("phasecont.Model.jacobian")), ...
                "phasecont:engine:badArg");
        end

        function aFitWarningNamesTheToleranceAsItWasWritten(testCase)
            t = (0.1:0.1:3).';
            s = 1;
            e = s + 5e-5;
            m = testCase.model("par a=2" + newline + "x'=-x+a*heav(t-1)*heav(1.00005-t)" + ...
                newline + "init x=1" + newline + "done" + newline);
            Y = exp(-t) + 2 * (exp(-max(t - e, 0)) - exp(-max(t - s, 0)));
            saved = warning("off", "phasecont:fit:stoppedShort");
            testCase.addTeardown(@() warning(saved));
            saved2 = warning("off", "phasecont:fit:inaccurate");
            testCase.addTeardown(@() warning(saved2));
            args = {"Fit", "a", "Observe", "x", "T0", 0, "FdStep", 1e-7, "FdScale", 1, ...
                "Tau", 1e-3, "GradTol", 1e-10, "StepTol", 1e-10, "MaxIter", 100};
            r = phasecont.fit(m, 1, struct(a = 1.5), t, Y, args{:}, "RelTol", 1e-6, "AbsTol", 1e-9);
            said = strjoin(r.Warnings);
            testCase.verifySubstring(said, "Set RelTol = ");
            testCase.verifySubstring(said, "AbsTol = ");
            r = phasecont.fit(m, 1, struct(a = 1.5), t, Y, args{:}, "Rtol", 1e-6, "Atol", 1e-9);
            testCase.verifySubstring(strjoin(r.Warnings), "Set Rtol = ");

            % The Options box of the Fit tab.
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            assignin("base", "pcEaseFixData", [t Y]);
            testCase.addTeardown(@() evalin("base", "clear pcEaseFixData"));
            f = st.Fitter;
            f.setData("pcEaseFixData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0(1);
            f.setOptions("T0 = 0, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, GradTol = 1e-10, " ...
                + "StepTol = 1e-10, MaxIter = 100, RelTol = 1e-6, AbsTol = 1e-9");
            st.Plane.setParameter("a", 1.5);
            r = f.run();
            testCase.verifySubstring(strjoin(r.Warnings), "Set RelTol = ");
        end

        function aPointWithANaNStateHasNoTypeInItsDisplay(testCase)
            m = testCase.model("par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline + ...
                "init x=0, y=0" + newline + "done" + newline);
            p = phasecont.Point(U = [NaN; NaN], P = 1, Model = m, Eigenvalues = [-1; -1]);
            out = testCase.shown(p);
            testCase.verifySubstring(out, "phasecont.Point");
            testCase.verifyFalse(contains(out, "star"), out);
            testCase.verifyFalse(contains(out, "Stable"), out);
            q = phasecont.Point(U = [0; 0], P = 1, Model = m, Eigenvalues = [-1; -1]);
            testCase.verifySubstring(testCase.shown(q), "star");
        end
    end
end
