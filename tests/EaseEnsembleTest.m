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

        % ---- the session ----

        function aSessionKeepsTheTypedBoxes(testCase)
            st = testCase.open(testCase.Decay);
            e = st.Ensembler;
            e.setGrid(4);
            e.setT(7);
            e.setSamples(3);
            e.setPrecision("single");
            e.setMore("Hmax = 0.5");
            e.setBackend("cpu");
            e.setShow("Trajectories");
            file = testCase.tempFile("ens.json");
            st.saveSession(file);
            st2 = testCase.open(testCase.Decay);
            st2.openSession(file);
            tags = ["pc-ens-grid" "pc-ens-t" "pc-ens-samples" "pc-ens-precision" ...
                "pc-ens-more" "pc-ens-backend" "pc-ens-show"];
            values = ["4" "7" "3" "single" "Hmax = 0.5" "cpu" "Trajectories"];
            for k = 1:numel(tags)
                testCase.verifyEqual(testCase.box(st2, tags(k)), values(k), tags(k));
            end
            % A step that the user typed goes on emptying the filled tolerances.
            st.Ensembler.setDt("0.1");
            st.saveSession(file);
            st3 = testCase.open(testCase.Decay);
            st3.openSession(file);
            testCase.verifyEqual(testCase.box(st3, "pc-ens-dt"), "0.1");
            testCase.verifyEqual(testCase.box(st3, "pc-ens-rtol"), "");
            testCase.verifyEqual(testCase.box(st3, "pc-ens-atol"), "");
        end

        function aSessionOfAWindowWithoutTypedBoxesHasNoEnsembleKey(testCase)
            st = testCase.open(testCase.Decay);
            file = testCase.tempFile("plain.json");
            st.saveSession(file);
            testCase.verifyFalse(contains(string(fileread(file)), "ensemble"));
            % A value typed back to what the panel fills in is not one.
            st.Ensembler.setRtol("1e-6");
            st.Ensembler.setGrid(10);
            st.saveSession(file);
            testCase.verifyFalse(contains(string(fileread(file)), "ensemble"));
        end

        function ABadEnsembleKeyGivesASentence(testCase)
            st = testCase.open(testCase.Decay);
            st.Ensembler.setGrid(4);
            file = testCase.tempFile("bad.json");
            st.saveSession(file);
            text = string(fileread(file));
            testCase.assertSubstring(text, """Grid""");
            grid = """Grid"":\s*""4""";
            for bad = [regexprep(text, grid, """Grid"": [1,2]"), ...
                    regexprep(text, grid, """Grid"": ""4"", ""Precision"": ""half""")]
                testCase.assertNotEqual(bad, text);
                fid = fopen(file, "w");
                fwrite(fid, unicode2native(bad, "UTF-8"));
                fclose(fid);
                st2 = testCase.open(testCase.Decay);
                st2.openSession(file);
                testCase.verifySubstring(st2.Status, ...
                    "Some Ensemble settings of the session were not read.");
            end
        end
    end
end
