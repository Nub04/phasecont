classdef StudioRunRepairTest < matlab.unittest.TestCase
    % What the Studio window says and keeps around continuation runs: the
    % boxes of the Run tab, clicks on the diagram, delay runs, sessions,
    % compiling and closing. The windows are hidden.

    properties (Constant)
        % A Hopf point at mu = 0.
        Hopf = "par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % Two delay states with a Hopf point at a = pi/2.
        Wright = "par a=1, tau=1" + newline + "x'=-a*delay(x,tau)" + newline + ...
            "y'=-y" + newline + "done" + newline
        OneDelay = "par a=1" + newline + "x'=-a*delay(x,1)" + newline + "init x=1" ...
            + newline + "done" + newline
        TimeMap = "x(t+1)=0.5*x+sin(t)" + newline + "init x=1" + newline + "done" + newline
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

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function startButton(testCase, st)
            testCase.press(st, "pc-run-start");
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function k = special(testCase, r, branch, label)
            k = find(string({r.Branches{branch}.Specials.Label}) == label, 1);
            testCase.assertNotEmpty(k, "no " + label + " point");
        end

        function st = hopfBranch(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.startButton(st);
            testCase.assertNumElements(r.Branches, 1);
        end

        function st = delayBranch(testCase)
            st = testCase.open(testCase.Wright);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(20, -1);
            testCase.startButton(st);
            testCase.assertNumElements(r.Branches, 1);
        end
    end

    methods (Test)
        % ---- the boxes of the Run tab ----

        function aStartOutsideFromAndToIsSaid(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x^2" + newline + "init x=1" ...
                + newline + "done" + newline);
            r = st.Runner;
            r.setState(1);
            r.setBounds([2 3]);
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "lies outside From and To (2 to 3)");
        end

        function aTextThatIsHalfANumberIsRefused(testCase)
            f = @phasecont.app.RunPanel.parseState;
            for text = ["1/2" "2*3" "1.5e1x" "0 1/2" "2^3" "Inf" "1i"]
                testCase.verifyError(@() f(text), "phasecont:app:badOption", text);
            end
            testCase.verifyEqual(f("[-1.5, 2e-3; .5 +3]"), [-1.5 2e-3 0.5 3]);
            g = @phasecont.app.RunPanel.parseMore;
            testCase.verifyError(@() g("Vec = [0 1/2]"), "phasecont:app:badOption");
            testCase.verifyEqual(g("Vec = [0.5, 2]"), {'Vec', [0.5 2]});
            testCase.verifyEqual(g("Detect = [LP BP]"), {'Detect', ["LP" "BP"]});
            testCase.verifyEqual(g("Vec = [-Inf Inf]"), {'Vec', [-Inf Inf]});
        end

        function theMessagesOfTheRunTabUseItsNames(testCase)
            st = testCase.open("par a=1, b=2" + newline + "x'=a-x" + newline + "y'=b-y" ...
                + newline + "done" + newline);
            r = st.Runner;
            r.setState([1 2]);
            r.setType("H");
            testCase.verifySubstring(message(@() r.options()), "An H curve needs two");
            r.setType("LPC");
            testCase.verifySubstring(message(@() r.options()), "An LPC curve needs two");
            r.setType("PD");
            testCase.verifySubstring(message(@() r.options()), "A PD curve needs two");
            r.setType("EP");
            r.setBounds([3 0]);
            testCase.verifyError(@() r.options(), "phasecont:model:badOption");
            testCase.verifySubstring(message(@() r.options()), ...
                "From must be smaller than To, but From is 3 and To is 0.");
            r.setBounds([]);
            r.setMore("Foo = 1");
            testCase.press(st, "pc-run-start");
            testCase.verifySubstring(st.Status, "More has no option named Foo.");
            testCase.verifyFalse(contains(st.Status, newline), st.Status);
            testCase.verifyLessThan(strlength(st.Status), 200);
        end

        % ---- why a run stopped or failed ----

        function aNewtonFailureDoesNotAskForACloserStart(testCase)
            cases = {"par a=1" + newline + "x'=a+x^2", 0.5
                "par a=1, b=2" + newline + "x'=-a*x+b*y" + newline + "y'=a*x-b*y", [2/3 1/3]
                "par a=0" + newline + "x'=a*x-x^2", 0};
            for k = 1:size(cases, 1)
                st = testCase.open(cases{k, 1} + newline + "done" + newline);
                st.Runner.setState(cases{k, 2});
                testCase.startButton(st);
                testCase.verifySubstring(st.Status, "Newton", st.Status);
                testCase.verifyFalse(contains(st.Status, "closer to an equilibrium"), st.Status);
                if k == 1
                    testCase.verifySubstring(st.Status, "(Engine:", st.Status);
                    testCase.verifySubstring(st.Status, "MaxNewton under More");
                else
                    % The engine names the causes, so the panel shows its text.
                    testCase.verifySubstring(st.Status, "remove one variable", st.Status);
                end
            end
        end

        function aStopReasonSaysWhatToDo(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-abs(x)" + newline + "done" + newline);
            r = st.Runner;
            r.setState(1);
            r.setDirection(-1);
            testCase.startButton(st);
            br = r.Branches{1};
            testCase.assertEqual(br.Stop, "Singular");
            testCase.verifySubstring(st.Status, sprintf("The run stopped near a = %.6g", br.Alpha(end, 1)));
            testCase.verifySubstring(st.Status, "not be defined");
            st = testCase.open("par a=1" + newline + "x'=a-sqrt(x)" + newline + "done" + newline);
            r = st.Runner;
            r.setState(1);
            r.setDirection(-1);
            testCase.startButton(st);
            testCase.assertEqual(r.Branches{1}.Stop, "StepTooSmall");
            testCase.verifySubstring(st.Status, "lower Hmin or raise TolF under More");
        end

        function aRunThatUsedItsStepsNamesStepsWithoutBounds(testCase)
            st = testCase.hopfStepCap();
            testCase.verifySubstring(st.Status, ...
                "set From and To to limit the range, or raise Steps to go further.");
        end

        % ---- clicks on the diagram ----

        function aDiagramClickSaysWhatItComputedAgain(testCase)
            st = testCase.hopfBranch();
            r = st.Runner;
            st.Plane.addTrajectory(0.1, 0.1);
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            testCase.verifySubstring(st.Status, ...
                "Computed 1 trajectory again.");
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            testCase.verifyFalse(contains(st.Status, "again."), st.Status);
        end

        function aDiagramClickKeepsTheZoom(testCase)
            st = testCase.hopfBranch();
            r = st.Runner;
            ax = testCase.one(st, "pc-diagram-special").Parent;
            full = [ax.XLim ax.YLim];
            ax.XLim = [-0.2 0.3];
            ax.YLim = [-0.1 0.1];
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            testCase.verifyEqual([ax.XLim ax.YLim], [-0.2 0.3 -0.1 0.1]);
            r.pickPoint(1, 2);
            testCase.verifyEqual([ax.XLim ax.YLim], [-0.2 0.3 -0.1 0.1]);
            % A new branch shows the whole diagram again.
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.startButton(st);
            testCase.verifyEqual(ax.XLim, full(1:2), AbsTol = 1e-12);
        end

        function aPdClickWithOneParameterPicksARunThatCanGo(testCase)
            st = testCase.open("par r=2.8" + newline + "x(t+1)=r*x*(1-x)" + newline ...
                + "init x=0.6" + newline + "done" + newline);
            r = st.Runner;
            r.setState(1 - 1/2.8);
            r.setBounds([2.5 3.5]);
            testCase.startButton(st);
            r.pickSpecial(1, testCase.special(r, 1, "PD"));
            testCase.verifyEqual(r.Type, "EP");
            % A PD curve needs two parameters and this map has one.
            testCase.verifyEqual(r.Offered, "EP");
        end

        % ---- delay runs ----

        function aDelayRunMessageNamesTheBoxes(testCase)
            st = testCase.open(testCase.Wright);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("a");
            testCase.verifyError(@() r.start(), "phasecont:model:badOption");
            testCase.press(st, "pc-run-start");
            testCase.verifySubstring(st.Status, "fill the boxes Roots N and ReMin, for example 30 and -0.5");
            testCase.verifyFalse(contains(st.Status, "struct("), st.Status);
            r.setType("LC");
            r.setMore("Omega = 1.5");
            testCase.verifyError(@() r.start(), "phasecont:model:badOption");
            testCase.press(st, "pc-run-start");
            testCase.verifySubstring(st.Status, "Type Eps = 0.1 in More");
            % The Hopf point at tau = pi/2, where the frequency is 1.
            st.Plane.setParameter("tau", pi/2);
            r.setState([0 0]);
            r.setFree("tau");
            r.setBounds([0 2]);
            r.setMore("Omega = 1, Eps = 0.05");
            r.setMesh(10, 3);
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "set From to a number above 0");
        end

        function aWarningThatEndsItsSentenceGetsNoSecondStop(testCase)
            st = testCase.delayBranch();
            r = st.Runner;
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            r.setType("H");
            r.setFree("a");
            r.setFree2("tau");
            r.setBounds([0.5 1.5]);
            r.setRoots(20, -1);
            r.setSteps(3);
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "Warning: ");
            testCase.verifyFalse(contains(st.Status, ".."), st.Status);
        end

        function aDelayRunCancelledAtOnceAddsNoEmptyBranch(testCase)
            st = testCase.open(testCase.Wright);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(200, -1);
            r.start();
            r.cancel();
            testCase.assertTrue(r.waitRun(90));
            for k = 1:numel(r.Branches)
                testCase.verifyNotEmpty(r.Branches{k}.Alpha);
            end
            if isempty(r.Branches)
                testCase.verifySubstring(st.Status, ...
                    "Cancelled before the first point, so no branch was added.");
                testCase.verifyFalse(r.unsaved());
            end
        end

        function aModelThatThePlaneRefusesKeepsThePlaneAndTheDiagram(testCase)
            st = testCase.hopfBranch();
            plane = st.Plane;
            old = st.Model;
            figures = numel(findall(groot, "Type", "figure"));
            for text = [testCase.TimeMap testCase.OneDelay]
                m = phasecont.Model.fromSource(text);
                testCase.addTeardown(@() delete(m));
                err = [];
                try
                    st.openModel(m);
                catch err
                end
                if isempty(err)
                    % A plane that can show the model is free to open it.
                    % The cobweb refuses a map that uses t in any case.
                    testCase.verifyNotEqual(text, testCase.TimeMap);
                    continue
                end
                testCase.verifyTrue(isvalid(plane), "the plane was thrown away");
                testCase.assertTrue(isvalid(plane));
                testCase.verifyEqual(st.Model, old);
                testCase.verifyNumElements(st.Runner.Branches, 1);
                testCase.verifyEqual(numel(findall(groot, "Type", "figure")), figures);
            end
        end

        % ---- sessions, compiling and closing ----

        function replayNamesTheRunThatFailed(testCase)
            st = testCase.hopfBranch();
            r = st.Runner;
            r.setState([0 0]);
            r.setDirection(-1);
            testCase.startButton(st);
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(string(tmp.Folder), "two.pcsession.json");
            st.saveSession(file);
            text = string(fileread(file));
            parts = split(text, "\""stop\"":\""");
            testCase.assertNumElements(parts, 3, "two stored stop reasons");
            parts(3) = regexprep(parts(3), "^\w+", "Cancelled");
            fid = fopen(file, "w");
            fwrite(fid, char(join(parts, "\""stop\"":\""")));
            fclose(fid);
            res = st.replaySession(file);
            testCase.assertEqual([res.Pass], [true false]);
            testCase.verifySubstring(st.Status, "Replayed 2 runs: 1 passed");
            testCase.verifySubstring(st.Status, "Failed: run 2 (EP), it stops for another reason.");
        end

        function aWindowClosedDuringReplayEndsQuietly(testCase)
            st = testCase.hopfBranch();
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(string(tmp.Folder), "one.pcsession.json");
            st.saveSession(file);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile( ...
                fileparts(mfilename("fullpath")), "hook-fixtures")));
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            phasecont.internal.pollHook(@(~, ~) delete(st));
            testCase.verifyWarningFree(@() replayAndDrop(st, file));
            testCase.verifyFalse(isvalid(st));
        end

        function aWindowClosedWhileItCompilesEndsQuietly(testCase)
            testCase.assumeTrue(ispc, "the stub program is a batch file");
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            stub = string(fullfile(tmp.Folder, "pcslowlatexmk.bat"));
            fid = fopen(stub, "w");
            fprintf(fid, "%s\n", "@echo off", "if not ""%1""==""-pdf"" exit /b 0", ...
                "ping -n 10 127.0.0.1 >nul", "mkdir out", "echo x> out\main.pdf", "exit /b 0");
            fclose(fid);
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            testCase.addTeardown(@() delete(app));
            app.setSource("x");
            fig = app.Figure;
            button = findall(fig, "Type", "uibutton", "Text", "Compile");
            testCase.assertNumElements(button, 1);
            % MATLAB itself prints an error when a window goes while the news
            % of its first layout is still on the way.
            fixtures.waitForPlaced(button);
            fired = tic;
            % Long enough that a slow machine reads the button before the
            % window is closed, and short of the run of the stub.
            t = timer(StartDelay = 3, TimerFcn = @(~, ~) delete(app));
            testCase.addTeardown(@() delete(t));
            testCase.addTeardown(@() stop(t));
            said = evalc("start(t); button.ButtonPushedFcn(button, struct()); drawnow");
            testCase.verifyGreaterThan(toc(fired), 3);
            testCase.verifyFalse(isvalid(app), "the window was not closed during the run");
            % The wait above makes that error of MATLAB rare on a slow machine,
            % not impossible. Leave out only one that its window code raised.
            own = "Error in executing callback registered with ViewModel:\s*\{" ...
                + "(?:(?!Error in |phasecont)[\s\S])*" ...
                + "Error in (?:matlab\.ui|appdesservices|viewmodel)\.[\s\S]*?\n\}\x08?";
            testCase.verifyEqual(strtrim(regexprep(string(said), own, "")), "");
        end

        function theDiagramComesBackAfterItsAxesAreDeleted(testCase)
            st = testCase.hopfBranch();
            delete(testCase.one(st, "pc-diagram-special").Parent);
            m = phasecont.Model.fromSource(testCase.Wright);
            testCase.addTeardown(@() delete(m));
            testCase.verifyWarningFree(@() st.openModel(m));
            r = st.Runner;
            testCase.assertNotEmpty(r);
            r.setState([0 0]);
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(20, -1);
            testCase.startButton(st);
            h = testCase.one(st, "pc-diagram-special");
            testCase.verifyEqual(h.Parent.Layout.Row, 2);
        end

        % ---- opening ----

        function aLibraryThatDoesNotLoadIsSaidAtOnce(testCase)
            testCase.addTeardown(@() phasecont.internal.engineProblem([]));
            testCase.verifyEqual(phasecont.internal.engineProblem(), "");
            phasecont.internal.engineProblem(@() error("phasecont:engine:load", ...
                "the file of the library is damaged"));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            testCase.verifySubstring(st.Status, "the file of the library is damaged");
            testCase.verifySubstring(st.Status, "Install the toolbox again.");
        end

        function aModelGivenWithoutItsNameOpens(testCase)
            m = phasecont.Model.fromSource(testCase.Hopf);
            testCase.addTeardown(@() delete(m));
            testCase.verifyError(@() phasecont.app.Studio(m, Model = m), "phasecont:app:badSource");
            testCase.verifySubstring(message(@() phasecont.app.Studio("model.ode")), ...
                "phasecont.app.Studio(m)");
            st = phasecont.app.Studio(m, Visible = "off");
            testCase.addTeardown(@() delete(st));
            testCase.verifyEqual(st.Model, m);
            testCase.verifyFalse(logical(st.Figure.Visible));
        end

        function aClickSaysTheNameOfTheFlipAndDoubleTorusPointsOfAMap(testCase)
            st = testCase.open("par a=2, d=0" + newline + "x(t+1)=a*x*(1-y)+d*y" + newline ...
                + "y(t+1)=x" + newline + "init x=0.5, y=0.5" + newline + "done" + newline);
            % Rows [a2 x y a1 mu_re mu_im codim2(4) h iters] of a PD curve and
            % [a2 x y a1 kappa mu_re mu_im codim2(8) h iters] of an NS curve.
            pd = [0; 0.5; 0.5; 2; -1; 0.5; 0; 0; NaN(4, 1); 0.1; 2];
            ns = [0; 0.5; 0.5; 2; 0.5; 0.5; 0.5; 0.8; -0.8; NaN(8, 1); 0.1; 2];
            cases = struct("Kind", {"PD", "NS"}, "Row", {pd, ns}, ...
                "Known", {"LPPD", "LPNS"}, ...
                "KnownWords", {"LPPD is a fold-flip point.", ...
                "LPNS is a fold-Neimark-Sacker point."}, ...
                "Label", {"PDNS", "NSNS"}, ...
                "Words", {"flip-neimark-sacker", "double neimark-sacker"});
            for c = cases
                next = c.Row;
                next(1) = 0.1;
                status = struct("points", 2, "stop", "Bounds", "warnings", [], ...
                    "specials", struct("label", {c.Known, c.Label}, "index", {0, 0}));
                br = phasecont.internal.rows2branch(st.Model, ["a" "d"], [2; 0], 2, ...
                    [c.Row next], [c.Row c.Row], status, c.Kind);
                st.Runner.loadBranches({br});
                st.Runner.pickSpecial(1, 1);
                testCase.assertSubstring(st.Status, c.KnownWords);
                st.Runner.pickSpecial(1, 2);
                testCase.verifySubstring(st.Status, c.Label + " is ", ...
                    "no sentence says what " + c.Label + " is: " + st.Status);
                testCase.verifySubstring(lower(st.Status), c.Words, ...
                    "the sentence does not name " + c.Label + ": " + st.Status);
            end
        end

        function aClickSaysTheNameOfEveryHomoclinicPoint(testCase)
            st = testCase.open("par a=1, b=1" + newline + "x'=y" + newline ...
                + "y'=x-x^2+a*y+b*x*y" + newline + "init x=0, y=0" + newline + "done" + newline);
            % A row of a HOM curve with NTST = 1 and NCOL = 1: [a2 orbit(4) T
            % x0(2) a1 mesh(2) eig_re eig_im codim2(14) h iters]. Each label
            % has a point of its own, at its own value of b.
            labels = ["NSA" "BLS" "BLU" "NSF" "NDS" "NDU" "TLS" "TLU" "ZES" ...
                "ZEU" "OFS" "OFU" "IFS" "IFU"];
            words = ["neutral saddle" "saddle-focus" "saddle-focus" ...
                "neutral saddle-focus" "neutrally divergent" "neutrally divergent" ...
                "three leading" "three leading" "zero or hopf" "zero or hopf" ...
                "orbit flip" "orbit flip" "inclination flip" "inclination flip"];
            unstable = ["BLU" "NDU" "TLU" "ZEU" "OFU" "IFU"];
            row = [1; 0; 0; 0.5; 0.1; 10; 0; 0; 1; 0; 1; -1; 1; 0; 0; NaN(14, 1); 0.1; 2];
            rows = repmat(row, 1, numel(labels));
            rows(1, :) = 1 + 0.01*(0:numel(labels) - 1);
            status = struct("points", numel(labels), "stop", "Bounds", "warnings", [], ...
                "specials", struct("label", num2cell(labels), ...
                "index", num2cell(0:numel(labels) - 1)));
            br = phasecont.internal.rows2branch(st.Model, ["a" "b"], [1; 1], 2, ...
                rows, rows, status, "HOM", [1 1]);
            st.Runner.loadBranches({br});
            for k = 1:numel(labels)
                st.Runner.pickSpecial(1, k);
                testCase.assertSubstring(st.Status, sprintf("a = 1, b = %.6g.", rows(1, k)));
                said = lower(string(st.Status));
                testCase.verifySubstring(string(st.Status), labels(k) + " is ", ...
                    "no sentence says what " + labels(k) + " is");
                testCase.verifySubstring(said, words(k), ...
                    "the sentence does not name " + labels(k));
                if any(labels(k) == unstable)
                    testCase.verifySubstring(said, "unstable", ...
                        "the sentence does not name the side of " + labels(k));
                end
            end
        end
    end

    methods
        function st = hopfStepCap(testCase)
            st = testCase.open(testCase.Hopf);
            st.Runner.setState([0 0]);
            st.Runner.setSteps(5);
            st.Runner.setMore("Hmax = 0.01");
            % Steps typed: the run takes them and has no From and To.
            testCase.startButton(st);
        end
    end
end

function text = message(f)
% The message of the error that F raises, or "".
text = "";
try
    f();
catch err
    text = string(err.message);
end
end

function replayAndDrop(st, file)
res = st.replaySession(file); %#ok<NASGU>
end
