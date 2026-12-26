classdef EaseDisplayTest < matlab.unittest.TestCase
    % Typing m, p, br or tr shows a short summary.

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
        function aModelShowsItsNamesAndValues(testCase)
            m = testCase.model("par a=1.5,b=2" + newline + "x'=a*y" + newline + ...
                "y'=-b*x" + newline + "init x=3,y=0");
            out = testCase.shown(m);
            testCase.verifyShort(out);
            for word = ["phasecont.Model" "ODE" "x = 3" "y = 0" "a = 1.5" "b = 2" "jit"]
                testCase.verifySubstring(out, word);
            end
        end

        function theKindsOfModelAreNamed(testCase)
            map = testCase.model("x(t+1)=0.5*x");
            testCase.verifySubstring(testCase.shown(map), "map");
            late = testCase.model("par tau=1" + newline + "x'=-delay(x,tau)");
            testCase.verifySubstring(testCase.shown(late), "delay");
            forced = testCase.model("x'=sin(t)-x");
            testCase.verifySubstring(testCase.shown(forced), "uses t");
        end

        function manyNamesAreCut(testCase)
            eqs = join("x" + (1:40) + "'=-x" + (1:40), newline);
            m = testCase.model(eqs);
            out = testCase.shown(m);
            testCase.verifyShort(out);
            testCase.verifySubstring(out, "more");
        end

        function aPointShowsStateParametersAndStability(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + ...
                "y'=-2*y" + newline + "init x=0,y=0");
            p = phasecont.equilibrium(m, [0 0]);
            out = testCase.shown(p);
            testCase.verifyShort(out);
            for word = ["phasecont.Point" "EP" "x = 1" "y = 0" "a = 1" "stable" "Eigenvalues"]
                testCase.verifySubstring(out, word);
            end
            delete(m);
            testCase.verifySubstring(testCase.shown(p), "u1 = 1");
        end

        function aBranchShowsRangeSpecialsAndStop(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x^2" + newline + "init x=1");
            br = phasecont.continuation(m, phasecont.equilibrium(m, 1), Free = "a", ...
                Direction = -1, Bounds = [-0.5 1.5]);
            out = testCase.shown(br);
            testCase.verifyShort(out);
            for word = ["phasecont.Branch" "EP" "points" "a from" "LP" "Stable" "x"]
                testCase.verifySubstring(out, word);
            end
            delete(m);
            testCase.verifySubstring(testCase.shown(br), "x");
            testCase.verifyShort(testCase.shown(br));
        end

        function aCycleBranchAndItsPointsAreShort(testCase)
            m = testCase.model("par mu=0.1" + newline + ...
                "x'=mu*x-y-x*(x^2+y^2)" + newline + "y'=x+mu*y-y*(x^2+y^2)" + newline + ...
                "init x=0,y=0");
            br = phasecont.continuation(m, phasecont.equilibrium(m, [0 0], ...
                Params = struct(mu = -0.1)), Free = "mu", Direction = 1, Bounds = [-0.2 0.2]);
            h = br.points("H");
            testCase.verifyShort(testCase.shown(h(1)));
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "mu", ...
                NTST = 10, NCOL = 4, MaxSteps = 4, Direction = 1);
            testCase.verifySubstring(testCase.shown(lc), "LC");
            testCase.verifyShort(testCase.shown(lc));
            p = phasecont.Point(U = lc.U(end, :).', P = lc.P, Label = "LPC", ...
                Data = struct("period", 6.28, "ntst", 10, "ncol", 4), Model = m);
            out = testCase.shown(p);
            testCase.verifyShort(out);
            testCase.verifySubstring(out, "period");
        end

        function aTrajectoryShowsStartEndAndStop(testCase)
            m = testCase.model("init x=1,y=0" + newline + "x'=y" + newline + "y'=-x");
            tr = phasecont.simulate(m, [1 0], [0 1]);
            out = testCase.shown(tr);
            testCase.verifyShort(out);
            for word = ["phasecont.Trajectory" "t from 0 to 1" "x = 1" "End"]
                testCase.verifySubstring(out, word);
            end
            delete(m);
            testCase.verifySubstring(testCase.shown(tr), "x = 1");
        end

        function oddObjectsDoNotError(testCase)
            testCase.shown(phasecont.Point());
            testCase.shown(phasecont.Branch());
            testCase.shown(phasecont.Trajectory());
            testCase.shown(phasecont.Point(U = [NaN; Inf], Eigenvalues = NaN));
            testCase.shown(phasecont.Branch(struct("Type", "LC", "U", [1 2])));
            testCase.shown(phasecont.Branch(struct("Type", "H", "Free", ["a" "b"], ...
                "Alpha", [1 2])));
            m = phasecont.Model.fromEquationsOpen("x' = -x");
            testCase.verifySubstring(testCase.shown(m), "not given");
            delete(m);
            testCase.verifySubstring(testCase.shown(m), "deleted");
        end

        function arraysKeepTheUsualForm(testCase)
            pts = [phasecont.Point(U = 1); phasecont.Point(U = 2)];
            testCase.verifySubstring(testCase.shown(pts), "Point");
            testCase.verifyFalse(contains(testCase.shown(pts), "State"));
            testCase.shown(phasecont.Point.empty);
        end

        function markupInANameIsNotALink(testCase)
            p = phasecont.Point(U = 1, Label = "<a href=""matlab:disp(1)"">EP</a>");
            testCase.verifyFalse(contains(testCase.shown(p), "<a href=""matlab:disp"));
        end

        function savedObjectsAndPropertiesAreAsBefore(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "init x=1");
            p = phasecont.equilibrium(m, 1);
            br = phasecont.continuation(m, p, Free = "a", MaxSteps = 3);
            tr = phasecont.simulate(m, 1, [0 1]);
            testCase.verifyTrue(ismember("Variables", string(properties(m))));
            testCase.verifyTrue(ismember("Eigenvalues", string(properties(p))));
            testCase.verifyFalse(ismember("VariableNames", string(properties(br))));
            testCase.verifyFalse(ismember("VariableNames", string(properties(tr))));
            dir = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(dir.Folder, "o.mat");
            save(file, "p", "br", "tr");
            s = load(file);
            testCase.verifyEqual(s.p.U, p.U);
            testCase.verifyEqual(s.br.Alpha, br.Alpha);
            testCase.verifyEqual(s.tr.X, tr.X);
            testCase.shown(s.p);
            testCase.shown(s.br);
            testCase.shown(s.tr);
        end
        function theHintOfTheDisplayIsACommandThatRuns(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "init x=1");
            p = phasecont.equilibrium(m, 1);
            br = phasecont.continuation(m, p, Free = "a", MaxSteps = 3);
            tr = phasecont.simulate(m, 1, [0 1]);
            for object = {m, p, br, tr}
                out = testCase.shown(object{1});
                command = regexp(out, "properties[\s(]*phasecont\.\w+\)?", "match", "once");
                listed = string(evalc(command));
                testCase.verifySubstring(listed, class(object{1}));
                testCase.verifySubstring(listed, "Model");
            end
        end
    end

    methods
        function m = model(testCase, body)
            m = phasecont.Model.fromSource(body + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function out = shown(~, x) %#ok<INUSD>
            out = string(evalc("display(x)"));
        end

        function verifyShort(testCase, out)
            lines = splitlines(strtrim(out));
            lines = lines(strtrim(lines) ~= "");
            testCase.verifyLessThanOrEqual(numel(lines), 9, out);
            testCase.verifyLessThanOrEqual(max(strlength(lines)), 100, out);
        end
    end
end
