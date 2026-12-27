classdef EaseEnsembleTest < matlab.unittest.TestCase
    % The Ensemble tab of the Studio window: the run says which value More
    % used in place of a filled box, counts the end states outside the
    % window, and a session keeps the boxes. The windows are hidden.

    properties (Constant)
        Decay = "par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline ...
            + "init x=1, y=1" + newline + "done" + newline
        Grow = "x(t+1)=2*x" + newline + "init x=0.5" + newline + "done" + newline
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
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function said = go(testCase, st)
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(120));
            said = st.Status;
        end

        function v = box(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1);
            v = string(h.Value);
        end

        function file = tempFile(testCase, name)
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(d.Folder, name);
        end
    end

    methods (Test)
        % ---- More in place of a box ----

        function aValueOfMoreThatReplacesATypedBoxIsSaid(testCase)
            st = testCase.open(testCase.Decay);
            e = st.Ensembler;
            e.setGrid(2);
            e.setT(1);
            e.setRtol("1e-5");
            e.setMore("Rtol = 1e-3");
            said = testCase.go(st);
            testCase.verifySubstring(said, "More set Rtol = 0.001 in place of the box (1e-5).");
            % The box keeps what was typed.
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "1e-5");
        end

        function aValueOfMoreThatAgreesWithTheBoxOrAFilledBoxSaysNothing(testCase)
            st = testCase.open(testCase.Decay);
            e = st.Ensembler;
            e.setGrid(2);
            e.setT(1);
            e.setMore("Rtol = 1e-3");
            testCase.verifyFalse(contains(testCase.go(st), "in place of the box"));
            e.setRtol("1e-3");
            testCase.verifyFalse(contains(testCase.go(st), "in place of the box"));
        end

        function theBackendAndThePrecisionOfMoreAreSaidToo(testCase)
            st = testCase.open(testCase.Decay);
            e = st.Ensembler;
            e.setGrid(2);
            e.setT(1);
            e.setPrecision("single");
            e.setBackend("auto");
            e.setMore("Precision = ""double"", Backend = ""cpu""");
            said = testCase.go(st);
            testCase.verifySubstring(said, "More set Precision = ""double"" in place of the box (single).");
            testCase.verifyFalse(contains(said, "Backend ="), said);
            % The box of Rtol holds 1e-6, which single precision refuses.
            e.setPrecision("double");
            e.setMore("Backend = ""auto""");
            e.setBackend("cpu");
            testCase.verifySubstring(testCase.go(st), ...
                "More set Backend = ""auto"" in place of the box (cpu).");
        end

        % ---- end states outside the window ----

        function aDivergingMapSaysHowManyEndStatesLieOutside(testCase)
            st = testCase.open(testCase.Grow);
            e = st.Ensembler;
            e.setGrid(5);
            e.setT(100);
            said = testCase.go(st);
            % One start of the grid is the fixed point 0, which stays.
            testCase.verifySubstring(said, "4 of 5 end states lie outside the window.");
            testCase.verifySubstring(said, "If it diverges, set Bounds under More.");
        end

        function aRunThatEndsInsideSaysNothingAboutTheWindow(testCase)
            st = testCase.open(testCase.Decay);
            e = st.Ensembler;
            e.setGrid(3);
            e.setT(1);
            testCase.verifyFalse(contains(testCase.go(st), "outside the window"));
        end

        function anOdeThatLeavesIsCountedWithoutTheMapAdvice(testCase)
            st = testCase.open("x'=x" + newline + "y'=y" + newline + "init x=1, y=1" + newline + "done" + newline);
            e = st.Ensembler;
            e.setGrid(3);
            e.setT(8);
            said = testCase.go(st);
            testCase.verifySubstring(said, "end states lie outside the window.");
            testCase.verifyFalse(contains(said, "Bounds"), said);
        end
    end
end
