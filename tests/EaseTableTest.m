classdef EaseTableTest < matlab.unittest.TestCase
    % toTable on a Trajectory and on a Branch, for CSV and spreadsheets.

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
        function aRunHasTimeAndOneColumnPerVariable(testCase)
            m = testCase.model("init x=1,y=0" + newline + "x'=y" + newline + "y'=-x");
            tr = phasecont.simulate(m, [1 0], [0 1]);
            tbl = toTable(tr);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ["t" "x" "y"]);
            testCase.verifyEqual(tbl.t, tr.T);
            testCase.verifyEqual(tbl.x, tr.X(:, 1));
            testCase.verifyEqual(tbl.y, tr.X(:, 2));
            testCase.verifyEmpty(tbl.Properties.Description);
        end

        function theNamesStayAfterDelete(testCase)
            m = testCase.model("init x=1,y=0" + newline + "x'=y" + newline + "y'=-x");
            tr = phasecont.simulate(m, [1 0], [0 1]);
            delete(m);
            testCase.verifyEqual(string(tr.toTable().Properties.VariableNames), ...
                ["t" "x" "y"]);
        end

        function storedAuxColumnsAreInTheTable(testCase)
            m = testCase.model("par a=2" + newline + "x'=-x" + newline + ...
                "aux w=a*x" + newline + "only t,x,w" + newline + "init x=1");
            tr = phasecont.simulate(m, 1, [0 1]);
            tbl = toTable(tr);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ["t" "x" "w"]);
            testCase.verifyEqual(tbl.w, 2*tr.X(:, 1), AbsTol = 1e-12);
        end

        function aMapCountsIterates(testCase)
            % A variable called n would clash with the iterate column.
            m = testCase.model("par r=0.5" + newline + "n(t+1)=r*n" + newline + "init n=8");
            tr = phasecont.simulate(m, 8, [0 3]);
            tbl = toTable(tr);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ["n" "n_1"]);
            testCase.verifyEqual(tbl.n, (0:3).');
            testCase.verifyEqual(tbl.n_1, [8; 4; 2; 1]);
            testCase.verifySubstring(string(tbl.Properties.Description), "n_1");
        end

        function aThinnedRunSaysSo(testCase)
            m = testCase.model("init x=1,y=0" + newline + "x'=y" + newline + "y'=-x");
            tr = phasecont.simulate(m, [1 0], [0 20], Thin = 1e-2);
            tbl = toTable(tr);
            testCase.verifyEqual(height(tbl), numel(tr.T));
            testCase.verifySubstring(string(tbl.Properties.Description), "Thin");
        end

        function aBranchHasParameterStatesStableAndLabel(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x^2" + newline + "init x=1");
            br = phasecont.continuation(m, phasecont.equilibrium(m, 1), Free = "a", ...
                Direction = -1, Bounds = [-0.5 1.5]);
            tbl = toTable(br);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ...
                ["a" "x" "Stable" "Label"]);
            testCase.verifyEqual(tbl.a, br.Alpha);
            testCase.verifyEqual(tbl.x, br.U);
            testCase.verifyEqual(tbl.Stable, br.Stable);
            lp = br.points("LP");
            testCase.assertNumElements(lp, 1);
            testCase.verifyEqual(tbl.Label(lp.Index), "LP");
            testCase.verifyEqual(nnz(tbl.Label ~= ""), 1);
            delete(m);
            testCase.verifyEqual(string(toTable(br).Properties.VariableNames), ...
                ["a" "x" "Stable" "Label"]);
        end

        function variablesCalledStableAndLabelKeepTheirColumns(testCase)
            m = testCase.model("par a=1" + newline + "Stable'=a-Stable" + newline + ...
                "Label'=Stable-Label" + newline + "init Stable=1,Label=1");
            br = phasecont.continuation(m, phasecont.equilibrium(m, [1 1]), ...
                Free = "a", MaxSteps = 3);
            tbl = toTable(br);
            names = string(tbl.Properties.VariableNames);
            testCase.verifyEqual(numel(names), 5);
            testCase.verifyEqual(names(4:5), ["Stable" "Label"]);
            testCase.verifyEqual(tbl{:, 2}, br.U(:, 1));
            testCase.verifyEqual(tbl{:, 3}, br.U(:, 2));
        end

        function twoRowsWithOneSpecialEachAreJoined(testCase)
            p = @(l, i) phasecont.Point(U = 1, P = 0, Label = l, Index = i);
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 1, ...
                "Alpha", [0; 1], "U", [1; 2], "Stable", [true; true], ...
                "Specials", [p("H", 2); p("LP", 2); p("BP", 9)]));
            tbl = toTable(br);
            testCase.verifyEqual(tbl.Label, [""; "H LP BP"]);
        end

        function aCycleBranchHasMaxMinAndPeriod(testCase)
            m = testCase.model("par mu=0.1" + newline + ...
                "x'=mu*x-y-x*(x^2+y^2)" + newline + "y'=x+mu*y-y*(x^2+y^2)" + newline + ...
                "init x=0,y=0");
            br = phasecont.continuation(m, phasecont.equilibrium(m, [0 0], ...
                Params = struct(mu = -0.1)), Free = "mu", Direction = 1, Bounds = [-0.2 0.2]);
            h = br.points("H");
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "mu", ...
                NTST = 10, NCOL = 4, MaxSteps = 4, Direction = 1);
            tbl = toTable(lc);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ...
                ["mu" "x_max" "x_min" "y_max" "y_min" "period" "Stable" "Label"]);
            [~, x] = lc.cycle(3);
            testCase.verifyEqual([tbl.x_max(3) tbl.x_min(3) tbl.y_max(3) tbl.y_min(3)], ...
                [max(x(:, 1)) min(x(:, 1)) max(x(:, 2)) min(x(:, 2))]);
            testCase.verifyEqual(tbl.period, lc.Period);
        end

        function aCurveHasBothParameters(testCase)
            m = testCase.model("par a=1,b=0" + newline + "x'=a-x^2+b*x" + newline + "init x=1");
            br = phasecont.continuation(m, phasecont.equilibrium(m, 1), Free = "a", ...
                Direction = -1, Bounds = [-0.5 1.5]);
            lp = br.points("LP");
            c = phasecont.continuation(m, lp, Type = "LP", Free = ["a" "b"], MaxSteps = 4);
            tbl = toTable(c);
            testCase.verifyEqual(string(tbl.Properties.VariableNames), ...
                ["a" "b" "x" "Stable" "Label"]);
            testCase.verifyEqual([tbl.a tbl.b], c.Alpha);
            testCase.verifySubstring(string(tbl.Properties.Description), "Stable");
        end

        function writetableGivesNumbers(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x^2" + newline + "init x=1");
            br = phasecont.continuation(m, phasecont.equilibrium(m, 1), Free = "a", ...
                Direction = -1, Bounds = [-0.5 1.5]);
            dir = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(dir.Folder, "br.csv");
            writetable(toTable(br), file);
            back = readtable(file, TextType = "string");
            testCase.verifyClass(back.a, "double");
            testCase.verifyClass(back.x, "double");
            testCase.verifyEqual(back.a, br.Alpha, RelTol = 1e-12);
            testCase.verifyEqual(double(back.Stable), double(br.Stable));
        end

        function anArrayIsRefusedInWords(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "init x=1");
            br = phasecont.continuation(m, 1, Free = "a", MaxSteps = 2);
            testCase.verifyError(@() toTable([br br]), "phasecont:model:badBranch");
            tr = phasecont.simulate(m, 1, [0 1]);
            testCase.verifyError(@() toTable([tr tr]), "phasecont:model:badTrajectory");
        end
    end

    methods
        function m = model(testCase, body)
            m = phasecont.Model.fromSource(body + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
