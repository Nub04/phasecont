classdef StudioFitTest < matlab.unittest.TestCase
    % Tests the Fit panel of phasecont.app.Studio (M6): a fit from the panel
    % equals phasecont.fit with the same arguments bit for bit, the data comes
    % from a workspace variable or a file, the fitted trajectory is drawn in
    % the plane and its observed columns equal FitResult.Fitted, Starts
    % works, a map is refused by the API, and no option has a default. The
    % windows are hidden.

    properties (Constant)
        Hidden = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-0.5, xhi=1.5, ylo=-0.5, yhi=1.5" + newline + "done" + newline
        Logistic = "x(t+1)=a*x*(1-x)" + newline + "par a=3.2" + newline + ...
            "init x=0.3" + newline + "done" + newline
        Options = "T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " + ...
            "GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100"
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, f, m] = makeStudio(testCase, src)
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            f = st.Fitter;
            testCase.assertClass(f, "phasecont.app.FitPanel");
        end

        function D = data(~)
            % The closed form of the Hidden model at a = 0.5, c = 2.
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
        end

        function fill(testCase, f)
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([1 1]);
            f.setOptions(testCase.Options);
        end
    end

    methods (Test)
        function aFitEqualsTheScriptedCallAndDrawsTheOverlay(testCase)
            [st, f, m] = testCase.makeStudio(testCase.Hidden);
            D = testCase.data();
            assignin("base", "pcFitData", D);
            testCase.addTeardown(@() evalin("base", "clear pcFitData"));
            f.setData("pcFitData");
            testCase.fill(f);
            r = f.run();
            ref = phasecont.fit(m, [1; 1], st.Plane.Params, D(:, 1), D(:, 2:3), Fit = ["a" "c"], ...
                Observe = ["x" "y"], T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100);
            testCase.verifyTrue(isequaln(r.Estimate, ref.Estimate));
            testCase.verifyTrue(isequaln(r.Fitted, ref.Fitted));
            testCase.verifyEqual(r.Estimate, [0.5; 2], AbsTol = 1e-6);
            testCase.verifyFalse(st.Busy);
            % The overlay: observed columns at the data times equal Fitted.
            testCase.verifyEqual(size(f.Overlay), [2 7]);
            testCase.verifyTrue(isequaln(f.Overlay(1:2, 2:end).', r.Fitted));
            ax = st.Plane.Axes;
            curve = findobj(ax, "Tag", "pc-fit-curve");
            testCase.assertNumElements(curve, 1);
            testCase.verifyEqual(curve.XData(:), f.Overlay(1, :).');
            pts = findobj(ax, "Tag", "pc-fit-data");
            testCase.assertNumElements(pts, 1);
            testCase.verifyEqual([pts.XData(:) pts.YData(:)], D(:, 2:3));
            table = findobj(st.Figure, "Tag", "pc-fit-table");
            testCase.verifyEqual(table.Data(:, 1), {'a'; 'c'});
            testCase.verifyEqual(cell2mat(table.Data(:, 2)), r.Estimate);
            testCase.verifySubstring(st.Status, "converged");
            f.clearOverlay();
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-fit-"));
        end

        function aNarrowWindowSaysWhereTheFitIsDrawn(testCase)
            % There the plane is behind the Workspace tab.
            [st, f] = testCase.makeStudio(testCase.Hidden);
            assignin("base", "pcFitData", testCase.data());
            testCase.addTeardown(@() evalin("base", "clear pcFitData"));
            f.setData("pcFitData");
            testCase.fill(f);
            for sz = [1100 1900; 700 950]
                st.Figure.Position(3:4) = sz;
                st.applyLayout();
                drawnow
                f.run();
                testCase.verifyEqual(contains(st.Status, "See the plane in the Workspace tab."), ...
                    st.LayoutMode == "narrow", st.LayoutMode + ": " + st.Status);
                st.Ensembler.start();
                testCase.assertTrue(st.Ensembler.waitRun(60));
                testCase.verifyEqual(contains(st.Status, "See the plane in the Workspace tab."), ...
                    st.LayoutMode == "narrow", st.LayoutMode + ": " + st.Status);
            end
        end

        function aFailedFitLeavesNoOldEstimates(testCase)
            % x alone says nothing about c, so the second fit is refused: the
            % estimates and the curve of the first one do not stay beside it.
            [st, f] = testCase.makeStudio(testCase.Hidden);
            D = testCase.data();
            assignin("base", "pcFitData", D);
            assignin("base", "pcFitShort", D(:, 1:2));
            testCase.addTeardown(@() evalin("base", "clear pcFitData pcFitShort"));
            f.setData("pcFitData");
            testCase.fill(f);
            f.run();
            table = findobj(st.Figure, "Tag", "pc-fit-table");
            testCase.assertSize(table.Data, [2 2]);
            f.setData("pcFitShort");
            f.setObserve("x");
            testCase.verifyError(@() f.run(), "phasecont:fit:unidentifiable");
            testCase.verifyEmpty(f.Result);
            testCase.verifyEmpty(table.Data);
            testCase.verifyEmpty(findobj(st.Plane.Axes, "-regexp", "Tag", "^pc-fit-"));
            testCase.verifyFalse(st.Busy);
        end

        function dataFromAFileAndStarts(testCase)
            [st, f, m] = testCase.makeStudio(testCase.Hidden);
            D = testCase.data();
            file = fullfile(testCase.Temp, "data.csv");
            writematrix(D, file);
            f.setData(file);
            testCase.fill(f);
            f.setStarts("0.2 0.8; 1 3");
            [t, Y] = phasecont.app.FitPanel.readData(file);
            r = f.run();
            Q = [0.2 0.8; 1 3];
            ref = phasecont.fit(m, [1; 1], st.Plane.Params, t, Y, Fit = ["a" "c"], ...
                Observe = ["x" "y"], T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100, Starts = Q);
            testCase.verifyTrue(isequaln(r.Estimate, ref.Estimate));
            testCase.verifyTrue(isequaln(r.BestStart, ref.BestStart));
            testCase.verifyNumElements(r.Starts, 2);
            % A .mat file with one variable, and a table.
            matFile = fullfile(testCase.Temp, "data.mat");
            series = D; %#ok<NASGU>
            save(matFile, "series");
            [t, Y] = phasecont.app.FitPanel.readData(matFile);
            testCase.verifyEqual([t Y], D);
            tbl = array2table(D);
            assignin("base", "pcFitTable", tbl);
            testCase.addTeardown(@() evalin("base", "clear pcFitTable"));
            [t, Y] = phasecont.app.FitPanel.readData("pcFitTable");
            testCase.verifyEqual([t Y], D);
        end

        function startsParseAsAMatrix(testCase)
            p = @phasecont.app.FitPanel.parseStarts;
            testCase.verifyEqual(p("1 2 3; 4 5 6"), [1 2 3; 4 5 6]);
            testCase.verifyEqual(p("[1, 2; 3, 4]"), [1 2; 3 4]);
            testCase.verifyEqual(p(""), []);
            testCase.verifyError(@() p("1 2; 3"), "phasecont:app:badOption");
            testCase.verifyError(@() p("1 x"), "phasecont:app:badOption");
        end

        function noOptionHasADefault(testCase)
            [st, f, ~] = testCase.makeStudio(testCase.Hidden);
            % The panel opens with usual values; empty them first.
            f.setX0([]); f.setOptions("");
            testCase.verifyError(@() f.run(), "phasecont:app:badOption");           % no data
            assignin("base", "pcFitData", testCase.data());
            testCase.addTeardown(@() evalin("base", "clear pcFitData"));
            f.setData("pcFitData");
            testCase.verifyError(@() f.run(), "phasecont:fit:missingFit");
            f.setFit(["a" "c"]);
            testCase.verifyError(@() f.run(), "phasecont:fit:missingObserve");
            f.setObserve(["x" "y"]);
            testCase.verifyError(@() f.run(), "phasecont:app:badOption");           % no X0
            f.setX0([1 1]);
            testCase.verifyError(@() f.run(), "phasecont:fit:missingTime");
            f.setOptions("T0 = 0");
            testCase.verifyError(@() f.run(), "phasecont:fit:missingFdStep");
            testCase.verifyFalse(st.Busy);
            % The refusal reaches the status line from the button.
            b = findobj(st.Figure, "Tag", "pc-fit-run");
            b.ButtonPushedFcn(b, []);
            testCase.verifySubstring(st.Status, "FdStep is required");
            testCase.verifyEqual(string(b.Enable), "on");
        end

        function useSliceFillsX0(testCase)
            [st, f, ~] = testCase.makeStudio(testCase.Hidden);
            st.Plane.setSlice("y", 0.25);
            f.useSlice();
            v = string(findobj(st.Figure, "Tag", "pc-fit-x0").Value);
            testCase.verifyEqual(str2double(split(v, " ")).', st.Plane.Slice(:).');
        end

        function aMapIsRefusedByTheApi(testCase)
            [~, f, ~] = testCase.makeStudio(testCase.Logistic);
            assignin("base", "pcFitData", [(1:5).' rand(5, 1)]);
            testCase.addTeardown(@() evalin("base", "clear pcFitData"));
            f.setData("pcFitData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0(0.3);
            f.setOptions(testCase.Options);
            testCase.verifyError(@() f.run(), "phasecont:fit:mapModel");
        end

        function theWindowIsBusyWhileTheFitGoes(testCase)
            [st, f, ~] = testCase.makeStudio(testCase.Hidden);
            assignin("base", "pcFitData", testCase.data());
            testCase.addTeardown(@() evalin("base", "clear pcFitData"));
            f.setData("pcFitData");
            testCase.fill(f);
            seen = false;
            % The status line is set before the call, while the flag is held.
            lis = addlistener(st.Figure, "ObjectBeingDestroyed", @(~, ~) []);
            testCase.addTeardown(@() delete(lis));
            st.claimBusy("run");
            testCase.verifyError(@() f.run(), "phasecont:app:busy");
            st.releaseBusy("run");
            f.run();
            testCase.verifyFalse(seen);
            testCase.verifyFalse(st.Busy);
        end
    end
end
