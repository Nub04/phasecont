classdef StudioWindowRepairTest < matlab.unittest.TestCase
    % The Studio window itself: what a window without the editor says, the
    % size of the first window, the question about unsaved branches, what an
    % edit of the model removes, the theme Auto and the busy message.

    properties (Constant)
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Two = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = open(testCase, text, varargin)
            st = phasecont.app.Studio("Visible", "off", "Model", testCase.model(text), varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function branches(testCase, st, n)
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 3]);
            for k = 1:n
                r.start();
                testCase.assertTrue(r.waitRun(60));
            end
            testCase.assertNumElements(r.Branches, n);
        end
    end

    methods (Test)
        function aWindowWithoutTheEditorSaysHowToGetOne(testCase)
            pp = phasecont.app.PhasePlane(testCase.model(testCase.Two), Visible = "off");
            testCase.addTeardown(@() delete(pp));
            fig = findall(groot, "Type", "figure", "Tag", "pc-studio");
            testCase.assertNumElements(fig, 1);
            notes = findobj(fig, "Tag", "pc-note");
            texts = string(get(notes, "Text"));
            testCase.verifyFalse(any(contains(texts, "goes here")), join(texts, " | "));
            testCase.verifyTrue(any(contains(texts, "no equations editor") ...
                & contains(texts, "phasecont.app.Studio")), join(texts, " | "));
            open = findobj(fig, "Tag", "pc-tool-open");
            testCase.verifySubstring(string(open.Tooltip), "phasecont.app.Studio");
        end
        function theFirstWindowFitsTheScreen(testCase)
            st = phasecont.app.Studio();
            testCase.addTeardown(@() delete(st));
            drawnow
            screen = get(groot, "ScreenSize");
            p = st.Figure.Position;
            % The title bar takes about 31 pixels above the window.
            testCase.verifyLessThanOrEqual(p(1) + p(3), screen(3), mat2str([p; screen]));
            testCase.verifyLessThanOrEqual(p(2) + p(4) + 31, screen(4), mat2str([p; screen]));
        end

        function aLargeScreenOpensTheDiagramBesideThePlane(testCase)
            f = @phasecont.app.Studio.openingPosition;
            testCase.verifyEqual(f([1 1 1920 1080]), [60 60 1450 850]);
            testCase.verifyEqual(f([1 1 2560 1440]), [60 60 1450 850]);
            for screen = {[1 1 1440 900], [1 1 1536 864], [1 1 1280 720]}
                s = screen{1};
                p = f(s);
                testCase.verifyGreaterThanOrEqual(p(1), 1);
                testCase.verifyGreaterThanOrEqual(p(2), 40);
                testCase.verifyLessThanOrEqual(p(1) + p(3), s(3));
                testCase.verifyLessThanOrEqual(p(2) + p(4) + 31, s(4));
                testCase.verifyGreaterThanOrEqual(p(3), 0.9 * min(1400, s(3)));
                testCase.verifyGreaterThanOrEqual(p(4), 0.8 * min(850, s(4)));
            end
        end

        function aHiddenWindowKeepsItsSize(testCase)
            st = testCase.open(testCase.One);
            testCase.verifyEqual(st.Figure.Position(3:4), [1400 850]);
        end
        function theWindowComesToTheFrontForTheQuestion(testCase)
            st = phasecont.app.Studio();
            testCase.addTeardown(@() delete(st));
            % A new window comes to the front when it has loaded, and the
            % window system reports a state late: let both settle, as they
            % have long before MATLAB is closed.
            other = uifigure;
            testCase.addTeardown(@() delete(other));
            drawnow; pause(2)
            % A window that is still loading can undo this once.
            t0 = tic;
            while toc(t0) < 15
                st.Figure.WindowState = "minimized";
                pause(2); drawnow
                if string(st.Figure.WindowState) == "minimized"
                    break
                end
            end
            testCase.assertEqual(string(st.Figure.WindowState), "minimized");
            figure(other);
            drawnow
            st.comeToFront();
            all = allchild(groot);
            testCase.verifyEqual(all(1), st.Figure);
            t0 = tic;
            while toc(t0) < 5 && string(st.Figure.WindowState) == "minimized"
                pause(0.2); drawnow
            end
            pause(1); drawnow
            testCase.verifyNotEqual(string(st.Figure.WindowState), "minimized");
        end
        function anotherModelNamesTheBranchesThatWent(testCase)
            st = testCase.open(testCase.One);
            testCase.branches(st, 2);
            st.openModel(testCase.model(testCase.Two));
            testCase.verifySubstring(st.Status, "Removed 2 diagram branches of the old model.");
        end

        function anEditOfTheEquationsNamesTheBranchThatWent(testCase)
            st = testCase.open(testCase.One);
            testCase.branches(st, 1);
            st.openEdited(testCase.model(replace(testCase.One, "a-x", "a-2*x")), false);
            testCase.verifyTrue(endsWith(st.Status, ...
                " Removed 1 diagram branch of the old model."), st.Status);
        end

        function aModelWithoutBranchesSaysNothingOfThem(testCase)
            st = testCase.open(testCase.One);
            st.openModel(testCase.model(testCase.Two));
            testCase.verifyFalse(contains(st.Status, "diagram branch"), st.Status);
        end
        function aHiddenWindowKeepsTheThemeItOpenedWith(testCase)
            st = testCase.open(testCase.One);
            opening = st.ActiveTheme;
            st.setTheme("auto");
            pause(3); drawnow
            testCase.verifyEqual(st.ActiveTheme, opening);
            if isprop(st.Figure, "ThemeMode")
                testCase.verifyEqual(string(st.Figure.ThemeMode), "manual");
            end
        end

        function theThemeAutoFollowsTheDesktop(testCase)
            st = phasecont.app.Studio("Model", testCase.model(testCase.One));
            testCase.addTeardown(@() delete(st));
            testCase.assumeTrue(isprop(st.Figure, "ThemeMode"), "no ThemeMode in this release");
            testCase.verifyEqual(string(st.Figure.ThemeMode), "auto");
            st.setTheme("dark");
            testCase.verifyEqual(st.ActiveTheme, "dark");
            testCase.verifyEqual(string(st.Figure.ThemeMode), "manual");
            st.setTheme("auto");
            testCase.verifyEqual(string(st.Figure.ThemeMode), "auto");
        end
        function theBusyMessageReadsAsEnglish(testCase)
            st = testCase.open(testCase.Two);
            st.claimBusy("ensemble");
            testCase.addTeardown(@() st.releaseBusy("ensemble"));
            m = testCase.model(testCase.One);
            said = "";
            try
                st.openModel(m);
            catch err
                said = string(err.message);
            end
            testCase.verifyEqual(said, "An ensemble is going. Cancel it or wait for it to end.");
        end
    end
end
