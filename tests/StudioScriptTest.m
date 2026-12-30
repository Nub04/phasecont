classdef StudioScriptTest < matlab.unittest.TestCase
    % Tests "Copy as script" of phasecont.app.Studio: scriptText returns
    % MATLAB code that rebuilds the model, the plane runs and every branch of
    % the diagram, and running that code gives Branch objects with the same
    % data bit for bit (isequaln on every property). The tests never touch
    % the clipboard.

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
        function [st, m] = makeStudio(testCase, m)
            if nargin < 2
                root = fileparts(fileparts(mfilename("fullpath")));
                m = phasecont.Model.fromSource(string(fileread( ...
                    fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            end
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function runMorrisLecar(testCase, st)
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(60));
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            r.setBounds([80 120]);
            r.setSteps(300);
            r.setMore("Hmax = 0.5, MaxNewton = 15");
            r.start();
            testCase.assertTrue(r.waitRun(120));
        end

        function out = runScript(testCase, txt)
            % Runs the text in a workspace of its own and returns the
            % variables it made.
            testCase.applyFixture(fixtures.HiddenFigures);
            out = StudioScriptTest.evalText(txt);
            m = out.m;
            testCase.addTeardown(@() delete(m));
        end

        function sameBranch(testCase, a, b)
            for name = string(properties(a))'
                if any(name == ["Model" "Specials"])
                    continue
                end
                testCase.verifyTrue(isequaln(a.(name), b.(name)), "property " + name);
            end
            testCase.verifyEqual(numel(a.Specials), numel(b.Specials));
            for k = 1:min(numel(a.Specials), numel(b.Specials))
                sa = a.Specials(k);
                sb = b.Specials(k);
                testCase.verifyTrue(sa.Label == sb.Label && isequaln(sa.U, sb.U) ...
                    && isequaln(sa.P, sb.P) && isequaln(sa.Eigenvalues, sb.Eigenvalues) ...
                    && isequaln(sa.Index, sb.Index) && isequaln(sa.Data, sb.Data), ...
                    "special point " + k);
            end
        end
    end

    methods (Static)
        function out = evalText(txt) %#ok<INUSD>
            eval(txt);
            out = struct();
            for name = string(who)'
                if name ~= "txt" && name ~= "out"
                    out.(name) = eval(name);
                end
            end
        end
    end

    methods (Test)
        function runningTheScriptGivesTheSameBranches(testCase)
            [st, ~] = testCase.makeStudio();
            testCase.runMorrisLecar(st);
            st.Plane.clickAt(-20, 0.2);
            r = st.Runner;
            txt = st.scriptText();
            testCase.verifyClass(txt, "string");
            % The LC run starts at the H point of the first branch.
            testCase.verifySubstring(txt, "Specials(");
            out = testCase.runScript(txt);
            testCase.assertTrue(isfield(out, "branches"));
            testCase.assertNumElements(out.branches, 2);
            for k = 1:2
                testCase.sameBranch(out.branches{k}, r.Branches{k});
            end
            % The plane run is a trajectory with the same states.
            testCase.assertTrue(isfield(out, "trajectories"));
            testCase.assertNumElements(out.trajectories, 1);
            testCase.verifyTrue(isequaln(out.trajectories{1}.X, st.Plane.Items{1}.X));
            testCase.verifyTrue(isequaln(out.trajectories{1}.T, st.Plane.Items{1}.T));
            % The plane state is in the text.
            testCase.verifySubstring(txt, """I"", " + string(mat2str(st.Plane.Params(1), 17)));
        end

        function aSwitchedPairIsOneCall(testCase)
            m = phasecont.Model.fromSource(ContinuationTest.Lorenz);
            [st, ~] = testCase.makeStudio(m);
            r = st.Runner;
            eq = phasecont.equilibrium(m, [0 0 0], Params = struct(s = 10, r = 0.5, b = 8/3));
            r.setSeed(eq);
            r.setFree("r");
            r.setBounds([0 30]);
            r.setSteps(1000);
            r.setMore("Hmax = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(120));
            k = find(string({r.Branches{1}.Specials.Label}) == "BP", 1);
            r.pickSpecial(1, k);
            r.start();
            testCase.assertTrue(r.waitRun(120));
            testCase.assertNumElements(r.Branches, 3);
            txt = st.scriptText();
            testCase.verifyEqual(numel(strfind(txt, "phasecont.continuation(")), 2);
            out = testCase.runScript(txt);
            testCase.assertNumElements(out.branches, 3);
            for j = 1:3
                testCase.sameBranch(out.branches{j}, r.Branches{j});
            end
        end

        function aCancelledBranchAndALoadedBranchAreSaidInTheScript(testCase)
            [st, ~] = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(50000000);
            % No step of the timer between the start and the cancel.
            r.FirstTick = 1000;
            r.start();
            % Cancel at once, so that a fast machine does not reach MaxSteps first
            % (CI run 50751292802, macOS arm).
            r.cancel();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertEqual(r.Branches{1}.Stop, "Cancelled", ...
                "the run ended before the cancel reached it");
            txt = st.scriptText();
            testCase.verifySubstring(lower(txt), "cancelled");
            % A branch from a session file has no call.
            file = fullfile(tempname + ".pcsession.json");
            testCase.addTeardown(@() delete(file));
            st.saveSession(file);
            st2 = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st2));
            st2.openSession(file);
            txt2 = st2.scriptText();
            testCase.verifySubstring(lower(txt2), "loaded from a session file");
            testCase.verifyEqual(numel(strfind(txt2, "phasecont.continuation(")), 0);
        end

        function theSliceLineSaysWhatNaNMeans(testCase)
            m = phasecont.Model.fromEquationsOpen( ...
                ["x' = -y"; "y' = x"; "z' = -z"], Init = struct(x = 1, y = 0));
            [st, ~] = testCase.makeStudio(m);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "slice = [1 0 NaN];");
            testCase.verifySubstring(txt, "NaN: no initial value was given");
            out = testCase.runScript(txt);
            testCase.verifyEqual(out.slice, [1 0 NaN]);
            full = phasecont.Model.fromEquations(["x' = -y"; "y' = x"], ...
                Init = struct(x = 1, y = 0));
            [st2, ~] = testCase.makeStudio(full);
            testCase.verifyFalse(contains(st2.scriptText(), "NaN"));
        end

        function everyValueIsPrintedExactlyAndUnknownTypesFail(testCase)
            f = @phasecont.app.StudioScript.value;
            for x = {pi, -1/3, [1 2.5; 3 4], 1e-300, true, "a'b", 'char', int8(3), ...
                    struct(a = 0.1, b = [1 2 3]), {}, 1:0}
                v = x{1};
                if iscell(v)
                    continue
                end
                back = eval(f(v));
                testCase.verifyTrue(isequaln(back, v), f(v));
            end
            testCase.verifyEqual(eval(f(NaN)), NaN);
            testCase.verifyEqual(eval(f(-Inf)), -Inf);
            testCase.verifyError(@() f(@sin), "phasecont:app:scriptValue");
            testCase.verifyError(@() f({1, 2}), "phasecont:app:scriptValue");
            testCase.verifyError(@() f(datetime("now")), "phasecont:app:scriptValue");
        end

        function theModelSourceIsEmbeddedExactly(testCase)
            src = "par a=1" + newline + "# it's here" + newline + "x'=-a*x" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline;
            m = phasecont.Model.fromSource(src);
            [st, ~] = testCase.makeStudio(m);
            out = testCase.runScript(st.scriptText());
            testCase.verifyEqual(out.m.Source, m.Source);
        end

        function aLineSeparatorInTheSourceKeepsItsPlace(testCase)
            % Editors and browsers break a line at U+0085, U+2028 and U+2029,
            % MATLAB and the reader of .ode files do not.
            odd = char([133 8232 8233]);
            src = "par a=1  # one" + odd(1) + "two" + odd(2) + "x=3" + odd(3) + newline ...
                + "x'=-a*x" + newline + "init x=1" + newline + "done" + newline;
            m = phasecont.Model.fromSource(src);
            [st, ~] = testCase.makeStudio(m);
            txt = st.scriptText();
            testCase.verifyFalse(any(ismember(char(txt), odd)), "a line separator in the script");
            out = testCase.runScript(txt);
            testCase.verifyEqual(out.m.Source, m.Source);
            testCase.verifyError(@() phasecont.app.StudioScript.value("a" + odd(2)), ...
                "phasecont:app:scriptValue");
            testCase.verifyError(@() phasecont.app.StudioScript.value(odd), ...
                "phasecont:app:scriptValue");
        end

        function aNameInACommentCannotStartALine(testCase)
            % The rows of a branch without a model may carry any name.
            m = phasecont.Model.fromSource("x'=-x" + newline + "init x=1" + newline);
            [st, ~] = testCase.makeStudio(m);
            pts = [0, 1, -1, 0, nan nan nan, 0.1, 2; 1, 1, -1, 0, nan nan nan, 0.1, 2].';
            rows = struct("points", 2, "stop", "MaxSteps", "warnings", [], "specials", []);
            for sep = [string(newline) string(char(13)) string(char(8232))]
                br = phasecont.internal.rows2branch(phasecont.Model.empty, ...
                    "a" + sep + "stolen = 1; %", zeros(0, 1), 1, pts, zeros(9, 0), rows);
                st.Runner.loadBranches({br});
                st.Runner.noteSource("some.pcsession.json");
                txt = st.scriptText();
                if sep ~= newline
                    testCase.verifyFalse(contains(txt, sep), "the separator is in the script");
                end
                lines = split(txt, newline);
                at = contains(lines, "stolen");
                testCase.verifyEqual(nnz(at), 1);
                testCase.verifyTrue(all(startsWith(lines(at), "%")), join(lines(at), " | "));
            end
        end

        function copyScriptReturnsTheTextAndNeedsAPlane(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            testCase.verifyError(@() st.scriptText(), "phasecont:app:noPlane");
            b = findobj(st.Figure, "Tag", "pc-tool-copy-as-script");
            testCase.verifyNotEmpty(b.ButtonPushedFcn);
            testCase.verifyEqual(string(b.Enable), "off");
        end
    end
end
