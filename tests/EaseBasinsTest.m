classdef EaseBasinsTest < matlab.unittest.TestCase
    % Show "Basins" of the Ensemble tab: each start of the grid gets the
    % color of the stable equilibrium its run ends at, within 1 percent of
    % the window; all other starts are one grey class. The windows are
    % hidden.

    properties (Constant)
        % Two stable equilibria at x = -1 and x = 1, a saddle at 0: the
        % starts with x = 0 stay there.
        Bistable = "x'=x-x^3" + newline + "y'=-y" + newline + "init x=0.5, y=0.5" + newline ...
            + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Line = "x'=x-x^3" + newline + "init x=0.5" + newline + "@ xlo=-2, xhi=2" + newline ...
            + "done" + newline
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

        function e = basins(testCase, st, T)
            e = st.Ensembler;
            e.setShow("Basins");
            e.setGrid(5);
            e.setT(T);
            e.start();
            testCase.assertTrue(e.waitRun(120));
        end
    end

    methods (Test)
        function eachStartGetsTheColorOfItsEquilibrium(testCase)
            st = testCase.open(testCase.Bistable);
            e = testCase.basins(st, 10);
            rows = e.Summary;
            testCase.verifyEqual(rows(:, 1), {'eq 1'; 'eq 2'; 'other'});
            testCase.verifyEqual(cell2mat(rows(:, 2)), [10; 10; 5]);
            testCase.verifyEqual(sort(cell2mat(rows(1:2, 3))), [-1; 1], AbsTol = 1e-6);
            marks = findobj(st.Plane.Axes, "Tag", "pc-ensemble-basin");
            testCase.assertNumElements(marks, 3);
            for h = marks.'
                if h.UserData == 0
                    testCase.verifyEqual(h.XData, zeros(1, 5), AbsTol = 1e-12);
                    testCase.verifyEqual(h.Color, [0.6 0.6 0.6]);
                else
                    to = rows{h.UserData, 3};
                    testCase.verifyEqual(sign(h.XData), sign(to) * ones(1, 10));
                end
            end
            testCase.verifySubstring(st.Status, "20 of 25 starts ended within 1 percent of the window");
            progress = findobj(st.Figure, "Tag", "pc-ens-progress");
            testCase.verifySubstring(string(progress.Text), "within 1 %");
            table = findobj(st.Figure, "Tag", "pc-ens-table");
            testCase.verifyEqual(string(table.ColumnName(1:2)).', ["Basin" "Members"]);
        end

        function showSwitchesBackAndForthWithoutANewRun(testCase)
            st = testCase.open(testCase.Bistable);
            e = testCase.basins(st, 10);
            e.setShow("End states");
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-basin"));
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
            testCase.verifyEqual(e.Summary(:, 1:2), {'ok', 25});
            e.setShow("Basins");
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
            testCase.verifyNumElements(findobj(st.Plane.Axes, "Tag", "pc-ensemble-basin"), 3);
            testCase.verifySubstring(st.Status, "Basins:");
        end

        function aRunTooShortToSettleIsAllGrey(testCase)
            st = testCase.open(testCase.Bistable);
            e = testCase.basins(st, 0.1);
            % The starts (-1, 0) and (1, 0) are the equilibria themselves.
            testCase.verifyEqual(cell2mat(e.Summary(:, 2)), [1; 1; 23]);
        end

        function aPlaneWithoutEquilibriaSaysWhatToDo(testCase)
            st = testCase.open(testCase.Bistable);
            st.Plane.showEquilibria(false);
            e = testCase.basins(st, 10);
            testCase.verifyEqual(e.Summary(:, 1:2), {'other', 25});
            testCase.verifySubstring(st.Status, "Check Find equilibria above the plane");
        end

        function aOneVariableModelAndAMapWork(testCase)
            st = testCase.open(testCase.Line);
            e = testCase.basins(st, 10);
            testCase.verifyEqual(cell2mat(e.Summary(:, 2)), [2; 2; 1]);
            st = testCase.open("x(t+1)=0.5*x" + newline + "y(t+1)=0.5*y" + newline ...
                + "init x=1, y=1" + newline + "done" + newline);
            e = testCase.basins(st, 30);
            testCase.verifyEqual(e.Summary(:, 1:2), {'eq 1', 25; 'other', 0});
        end

        function aCobwebMapSaysHowToGiveAFixedPoint(testCase)
            % A map of one variable has no search for fixed points.
            st = testCase.open("x(t+1)=r*x*(1-x)" + newline + "par r=2.5" + newline ...
                + "init x=0.3" + newline + "done" + newline);
            e = testCase.basins(st, 100);
            testCase.verifyEqual(string(e.Summary(:, 1)), "other");
            testCase.verifySubstring(st.Status, "Click one in Equilibrium mode, then press Run.");
            testCase.verifyFalse(contains(st.Status, "Find equilibria"));
            st.Plane.setClickMode("Equilibrium");
            st.Plane.clickAt(0.6, 0.6);
            e = testCase.basins(st, 100);
            testCase.assertEqual(string(e.Summary{1, 1}), "eq 1");
            testCase.verifyEqual(e.Summary{1, 3}, 0.6, AbsTol = 1e-9);
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-basin"));
        end

        function aModelThatUsesTimeSaysWhyEveryStartIsGrey(testCase)
            % There is no equilibrium to search for, or to click.
            st = testCase.open("x'=-x+sin(t)" + newline + "y'=-y" + newline ...
                + "init x=1, y=1" + newline + "done" + newline);
            testCase.basins(st, 5);
            testCase.verifySubstring(st.Status, "a model that uses t has no equilibria");
            testCase.verifyFalse(contains(st.Status, "Find equilibria"));
        end

        function aSessionKeepsBasins(testCase)
            st = testCase.open(testCase.Bistable);
            st.Ensembler.setShow("Basins");
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(d.Folder, "b.json");
            st.saveSession(file);
            st2 = testCase.open(testCase.Bistable);
            st2.openSession(file);
            testCase.verifyEqual(string(findobj(st2.Figure, "Tag", "pc-ens-show").Value), "Basins");
        end
    end
end
