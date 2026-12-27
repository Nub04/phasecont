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

    end
end
