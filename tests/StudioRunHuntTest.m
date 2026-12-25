classdef StudioRunHuntTest < matlab.unittest.TestCase
    % Faults of the Run tab and the diagram that testers found before the
    % release: the next switch at a branch point of a switched branch, the
    % Switch box after a click, Dir, curves, a delay cycle point, clicks
    % while an ensemble, a fit or a replay goes, and neutral cycles. The
    % windows are hidden.

    properties (Constant)
        % Prey only until r = 1, then the two species together.
        Prey = ["x'=x*(r-x)-x*y/(1+x)"; "y'=y*(x/(1+x)-d)"; "par r=-1,d=0.5"]
        % x = +-sqrt(r) from r = 0, then y = +-sqrt(r-0.5) from r = 0.5.
        Cascade = ["x'=r*x-x^3"; "y'=(x^2-0.5)*y-y^3"; "par r=-1"]
        % One more step: z from r = 0.8.
        Cascade3 = ["x'=r*x-x^3"; "y'=(x^2-0.5)*y-y^3"; "z'=(y^2-0.3)*z-z^3"; "par r=-1"]
        Hopf = ["par mu=-0.5"; "x'=mu*x-y-x*(x^2+y^2)"; "y'=x+mu*y-y*(x^2+y^2)"; "init x=0.1,y=0"]
        Cusp = ["par a=0,b=1"; "x'=a+b*x-x^3"; "init x=-1"]
        Delay = ["par r=1, k=1"; "x'=r*x*(1-delay(x,1))"; "y'=k*x-y"; "init x=1,y=1"]
        VdP = ["par mu=-0.5"; "x'=y"; "y'=mu*(1-x^2)*y-x"; "init x=0,y=0"]
        Pendulum = ["par b=-0.1"; "x'=y"; "y'=-sin(x)-b*y"; "init x=0,y=0"]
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
        function [st, r] = open(testCase, lines)
            m = phasecont.Model.fromSource(strjoin([string(lines(:)); "done"], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            r = st.Runner;
        end

        function runIt(testCase, r)
            r.start();
            testCase.assertTrue(r.waitRun(90));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        % The first run: the branch of x = 0 (or y = 0) from the zero state.
        function [st, r] = firstBranch(testCase, lines, state, bounds)
            [st, r] = testCase.open(lines);
            r.setState(state);
            r.setFree("r");
            r.setBounds(bounds);
            testCase.runIt(r);
        end

        % Click the BP of branch B that lies at r = AT and press Start.
        function switchAt(testCase, r, b, at)
            testCase.clickBp(r, b, at);
            testCase.runIt(r);
        end

        function clickBp(testCase, r, b, at)
            sp = r.Branches{b}.Specials;
            k = find(string({sp.Label}) == "BP" & abs(arrayfun(@(s) s.P(1), sp).' - at) < 1e-6, 1);
            testCase.assertNotEmpty(k, sprintf("no BP at r = %g on branch %d", at, b));
            r.pickSpecial(b, k);
        end

        function v = option(~, args, name)
            v = [];
            for k = 3:2:numel(args)
                if strcmpi(string(args{k}), name)
                    v = args{k+1};
                end
            end
        end
    end

    methods (Static)
        % txt is the script that Studio itself wrote for this test.
        function out = evalScript(txt) %#ok<INUSD>
            eval(txt);
            out = struct("branches", {branches});
        end
    end

    methods (Test)
        % ---- clicks while another job goes ----

        function closingTheWindowDuringAFitPrintsNothing(testCase)
            root = fileparts(mfilename("fullpath"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "hook-fixtures")));
            [st, ~] = testCase.open(["x'=-a*x"; "y'=-c*y"; "par a=1,c=1"; "init x=1,y=1"]);
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
            assignin("base", "pcHuntData", D);
            testCase.addTeardown(@() evalin("base", "clear pcHuntData"));
            f = st.Fitter;
            f.setData("pcHuntData");
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([1 1]);
            b = testCase.one(st, "pc-fit-run");
            fig = st.Figure;
            closed = false;
            phasecont.internal.pollHook(@closeOnce);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            lastwarn("");
            out = evalc("b.ButtonPushedFcn(b, struct());");
            testCase.assertTrue(closed, "the hook did not run");
            testCase.verifyFalse(isvalid(fig));
            testCase.verifyFalse(contains(out, "onCleanup"), out);
            testCase.verifyFalse(contains(lastwarn(), "onCleanup"), lastwarn());

            function closeOnce(varargin)
                if ~closed
                    closed = true;
                    delete(st);
                end
            end
        end
    end

    methods
        % The LP point of the cusp as the seed of an LP curve in (a, b).
        function [st, r] = lpOfTheCusp(testCase, b)
            if nargin < 2
                b = 1;
            end
            [st, r] = testCase.open(testCase.Cusp);
            st.Plane.setParameter("b", b);
            r.setState(-sqrt(b));
            r.setFree("a");
            r.setBounds([-2 2]);
            testCase.runIt(r);
            sp = r.Branches{1}.Specials;
            r.pickSpecial(1, find(string({sp.Label}) == "LP", 1));
            r.setType("LP");
            r.setFree2("b");
        end

        % A branch of cycles from the Hopf point of the zero state.
        function [st, r] = cycleBranch(testCase, lines, free, bounds, steps)
            [st, r] = testCase.open(lines);
            r.setState(zeros(1, 1 + ~isscalar(st.Model.Variables)));
            r.setFree(free);
            r.setBounds(bounds);
            testCase.runIt(r);
            sp = r.Branches{1}.Specials;
            h = find(string({sp.Label}) == "H", 1);
            testCase.assertNotEmpty(h, st.Status);
            r.pickSpecial(1, h);
            r.setType("LC");
            r.setSteps(steps);
            r.setMesh(20, 4);
            testCase.runIt(r);
            testCase.assertGreaterThan(numel(r.Branches{end}.Alpha), 10, st.Status);
        end
    end
end
