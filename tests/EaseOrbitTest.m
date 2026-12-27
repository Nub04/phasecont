classdef EaseOrbitTest < matlab.unittest.TestCase
    % The button Orbit diagram of the Ensemble tab, for maps: the logistic
    % map x(t+1) = r x (1-x) has one stable fixed point below r = 3, a
    % stable 2-cycle up to r = 1 + sqrt(6) and a 4-cycle above it. The
    % windows are hidden.

    properties (Constant)
        Logistic = "x(t+1)=r*x*(1-x)" + newline + "par r=3" + newline + "init x=0.3" ...
            + newline + "done" + newline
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
            testCase.addTeardown(@() delete(findobj(groot, "Tag", "pc-orbit-figure")));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1);
        end

        function set(testCase, st, tag, value)
            h = testCase.one(st, "pc-ens-orbit" + tag);
            h.Value = char(value);
        end

        function dots = sweep(testCase, st, from, to, values)
            testCase.set(st, "-from", from);
            testCase.set(st, "-to", to);
            testCase.set(st, "-values", values);
            b = testCase.one(st, "pc-ens-orbit");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Ensembler.waitRun(120), st.Status);
            dots = findobj(groot, "Tag", "pc-orbit-dots");
        end

        function n = distinct(~, dots, at)
            x = sort(dots.YData(abs(dots.XData - at) < 1e-9));
            n = 1 + nnz(diff(x) > 1e-4);
        end
    end

    methods (Test)
        function theBoxesAreFilledAndOnlyMapsHaveThem(testCase)
            st = testCase.open(testCase.Logistic);
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-orbit-values").Value), "400");
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-orbit-skip").Value), "500");
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-orbit-keep").Value), "100");
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-orbit-par").Value), "r");
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-orbit-from").Value), "");
            st = testCase.open("x'=-x" + newline + "init x=1" + newline + "done" + newline);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-ens-orbit"));
        end

        function thePeriodDoublingsOfTheLogisticMapShow(testCase)
            st = testCase.open(testCase.Logistic);
            dots = testCase.sweep(st, "2.95", "3.05", "2");
            testCase.assertNumElements(dots, 1);
            testCase.verifyEqual(numel(dots.XData), 200);
            testCase.verifyEqual(testCase.distinct(dots, 2.95), 1);
            testCase.verifyEqual(testCase.distinct(dots, 3.05), 2);
            % r = 1 + sqrt(6) = 3.449489... lies between 3.44 and 3.48.
            dots = testCase.sweep(st, "3.44", "3.48", "2");
            testCase.verifyEqual(testCase.distinct(dots, 3.44), 2);
            testCase.verifyEqual(testCase.distinct(dots, 3.48), 4);
            testCase.verifySubstring(st.Status, "2 values of r from 3.44 to 3.48, 500 iterates skipped, 100 kept");
        end

        function theTwoCycleIsTheExactOne(testCase)
            st = testCase.open(testCase.Logistic);
            dots = testCase.sweep(st, "3.2", "3.3", "2");
            x = dots.YData(abs(dots.XData - 3.2) < 1e-9);
            exact = (4.2 + [-1; 1] * sqrt(4.2 * 0.2)) / 6.4;
            testCase.verifyEqual(sort(uniquetol(x(:), 1e-9)), exact, AbsTol = 1e-12);
        end

        function aValueThatEscapesIsLeftOutAndCounted(testCase)
            st = testCase.open(testCase.Logistic);
            dots = testCase.sweep(st, "3.5", "4.5", "3");
            testCase.verifySubstring(st.Status, "1 values are left out: their runs stopped early.");
            testCase.verifyEqual(numel(dots.XData), 200);
        end

        function aMissingOrWrongBoxSaysWhatToType(testCase)
            st = testCase.open(testCase.Logistic);
            b = testCase.one(st, "pc-ens-orbit");
            b.ButtonPushedFcn(b, struct());
            testCase.verifySubstring(st.Status, "Type a number in From");
            testCase.set(st, "-from", "2");
            testCase.set(st, "-to", "3");
            testCase.set(st, "-values", "1.5");
            b.ButtonPushedFcn(b, struct());
            testCase.verifySubstring(st.Status, "Values must be a whole number from 2");
            testCase.set(st, "-values", "1000000");
            testCase.set(st, "-keep", "100");
            b.ButtonPushedFcn(b, struct());
            testCase.verifySubstring(st.Status, "type a smaller Values or Keep");
            testCase.verifyEmpty(findobj(groot, "Tag", "pc-orbit-figure"));
        end

        function aSessionKeepsTheBoxesOfTheOrbitDiagram(testCase)
            st = testCase.open(testCase.Logistic);
            testCase.set(st, "-from", "2.8");
            testCase.set(st, "-to", "4");
            testCase.set(st, "-keep", "50");
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(d.Folder, "o.json");
            st.saveSession(file);
            st2 = testCase.open(testCase.Logistic);
            st2.openSession(file);
            testCase.verifyEqual(string(testCase.one(st2, "pc-ens-orbit-from").Value), "2.8");
            testCase.verifyEqual(string(testCase.one(st2, "pc-ens-orbit-to").Value), "4");
            testCase.verifyEqual(string(testCase.one(st2, "pc-ens-orbit-keep").Value), "50");
        end

        function theEnsembleMarksOfAGridRunStay(testCase)
            st = testCase.open(testCase.Logistic);
            st.Ensembler.setGrid(3);
            st.Ensembler.setT(50);
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(60));
            before = st.Ensembler.Summary;
            testCase.sweep(st, "2.5", "3.5", "5");
            testCase.verifyEqual(st.Ensembler.Summary, before);
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
        end
    end
end
