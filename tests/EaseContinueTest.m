classdef EaseContinueTest < matlab.unittest.TestCase
    % The button Continue: the last run goes on for another T.

    properties (Constant)
        Damped = "x'=y" + newline + "y'=-x-0.2*y" + newline + "init x=1,y=0" ...
            + newline + "done" + newline
    end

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
        function theRunGoesOnFromItsEnd(testCase)
            [st, p] = testCase.studio(testCase.Damped);
            tr = p.addTrajectory(1, 0);
            testCase.push(st, "pc-btn-continue");
            runs = testCase.runs(p);
            testCase.assertNumElements(runs, 1);
            r = runs{1};
            testCase.verifyEqual(r.T(end), 40);
            testCase.verifyEqual(r.X0, tr.X0);
            % The part that was there is the same, but for its last step.
            n = numel(tr.T) - 1;
            testCase.verifyEqual(r.T(1:n), tr.T(1:n));
            testCase.verifyEqual(r.X(1:n, :), tr.X(1:n, :));
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-trajectory"), 1);
            testCase.verifySubstring(p.Status, "Continued 1 run to t = 40");
            testCase.push(st, "pc-btn-continue");
            runs = testCase.runs(p);
            testCase.verifyEqual(runs{1}.T(end), 60);
        end

        function bothDirectionsAndAMapGoOn(testCase)
            [st, p] = testCase.studio("x'=-0.1*y" + newline + "y'=0.1*x" + newline ...
                + "init x=1,y=0" + newline + "done" + newline);
            p.setDirection("Both");
            p.addTrajectory(1, 0);
            p.setT(5);
            testCase.push(st, "pc-btn-continue");
            runs = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.T(end), runs), [25 -25]);
            testCase.verifySubstring(p.Status, "Continued 2 runs");
            [st, p] = testCase.studio("x(t+1)=y" + newline + "y(t+1)=-0.5*x" ...
                + newline + "init x=1,y=0" + newline + "done" + newline);
            p.setT(10);
            tr = p.addTrajectory(1, 1);
            testCase.push(st, "pc-btn-continue");
            runs = testCase.runs(p);
            testCase.verifyEqual(runs{1}.T(end), 20);
            testCase.verifyEqual(runs{1}.X(1:11, :), tr.X);
            testCase.verifySubstring(p.Status, "to n = 20");
        end

        function aParameterChangeComputesTheWholeRunAgain(testCase)
            [st, p] = testCase.studio("par c=0.2" + newline + "x'=y" + newline ...
                + "y'=-x-c*y" + newline + "init x=1,y=0" + newline + "done" + newline);
            p.addTrajectory(1, 0);
            testCase.push(st, "pc-btn-continue");
            p.editParameter("c", 0.5);
            runs = testCase.runs(p);
            testCase.assertNumElements(runs, 1);
            testCase.verifyEqual(runs{1}.T(end), 40);
            testCase.verifyEqual(runs{1}.P, 0.5);
        end

        function itIsGreyWithAReasonWhereItCannotWork(testCase)
            [st, p] = testCase.studio(testCase.Damped);
            b = findobj(st.Figure, "Tag", "pc-btn-continue");
            testCase.assertNumElements(b, 1);
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "start a run");
            testCase.verifyError(@() p.continueRuns(), "phasecont:app:noContinue");
            p.addTrajectory(1, 0);
            testCase.verifyTrue(logical(b.Enable));
            p.clear();
            testCase.verifyFalse(logical(b.Enable));
            % A run that blew up has no end to go on from.
            [st, p] = testCase.studio("x'=x^2" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            p.addTrajectory(1, 1);
            b = findobj(st.Figure, "Tag", "pc-btn-continue");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "stopped early");
            testCase.verifyError(@() p.continueRuns(), "phasecont:app:noContinue");
        end

        function theSessionAndTheScriptKeepTheContinuedRun(testCase)
            [st, p] = testCase.studio(testCase.Damped);
            p.addTrajectory(1, 0);
            testCase.push(st, "pc-btn-continue");
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            again = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(again));
            runs = testCase.runs(again);
            testCase.assertNumElements(runs, 1);
            testCase.verifyEqual(runs{1}.T(end), 40);
            text = st.scriptText();
            testCase.verifyMatches(join(string(text), newline), "phasecont\.simulate\(m, [^\n]*\[0[ ,;]+40\]");
        end

        function theButtonIsBesideRunWhereThereIsRoom(testCase)
            [st, p] = testCase.studio(testCase.Damped);
            for size = [1400 850; 1100 700].'
                st.Figure.Position = [20 40 size.'];
                st.applyLayout();
                % A hidden window can report the old places for a while.
                b = findobj(st.Figure, "Tag", "pc-btn-continue");
                go = findobj(st.Figure, "Tag", "pc-run-initial");
                for wait = 1:100
                    drawnow;
                    run = getpixelposition(go, true);
                    at = getpixelposition(b, true);
                    if at(1) > run(1) && abs(at(2) - run(2)) < 4
                        break
                    end
                    pause(0.05);
                end
                box = getpixelposition(findobj(st.Figure, "Tag", "pc-t-start"), true);
                testCase.verifyLessThan(abs(at(2) - run(2)), 4);
                testCase.verifyGreaterThan(at(1), run(1));
                testCase.verifyLessThan(abs(box(2) - run(2)), 4);
            end
            testCase.verifyNotEmpty(p);
        end
    end

    methods
        function [st, p] = studio(testCase, text)
            file = string(tempname) + ".ode";
            writelines(text, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            p = st.Plane;
            drawnow;
        end

        function push(testCase, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(b, 1);
            testCase.assertTrue(logical(b.Enable), tag);
            b.ButtonPushedFcn(b, struct());
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end
    end
end
