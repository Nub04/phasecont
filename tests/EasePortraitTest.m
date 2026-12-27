classdef EasePortraitTest < matlab.unittest.TestCase
    % phasecont.phasePortrait: a whole phase portrait in one call.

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

    methods (TestMethodSetup)
        function hideFigures(testCase)
            old = get(groot, "DefaultFigureVisible");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", old));
            set(groot, "DefaultFigureVisible", "off");
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete( ...
                setdiff(findall(groot, "Type", "figure"), before)));
        end
    end

    methods (Test)
        function theShortCallGivesOnePlainFigure(testCase)
            m = testCase.pendulum();
            before = findall(groot, "Type", "figure");
            fig = phasecont.phasePortrait(m);
            added = setdiff(findall(groot, "Type", "figure"), before);
            testCase.verifyEqual(added, fig);
            testCase.verifyFalse(isa(fig, "matlab.ui.Figure") && ...
                ~isempty(findall(fig, "Type", "uigridlayout")));
            testCase.verifyNotEmpty(findobj(fig, "Type", "quiver"));
            testCase.verifyNumElements(testCase.nullclines(fig), 2);
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-auto-equilibrium"));
            testCase.verifyEmpty(findobj(fig, "Tag", "pc-trajectory"));
            testCase.verifyTrue(isvalid(m));
        end

        function eachRowOfStartIsARun(testCase)
            m = testCase.pendulum();
            fig = phasecont.phasePortrait(m, Window = [-4 4 -3 3], ...
                Start = [2 0; -1 1; 0 2], T = 5);
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-trajectory"), 3);
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-start"), 3);
            ax = findobj(fig, "Type", "axes");
            testCase.verifyEqual([ax.XLim ax.YLim], [-4 4 -3 3]);
            x = arrayfun(@(h) h.XData(1), findobj(fig, "Tag", "pc-start"));
            testCase.verifyEqual(sort(x(:)).', [-1 0 2]);
        end

        function aLongRunIsKeptWhole(testCase)
            m = testCase.pendulum();
            fig = phasecont.phasePortrait(m, Start = [2 0], T = 200);
            line = findobj(fig, "Tag", "pc-trajectory");
            full = getappdata(line, "PhaseContFull");
            testCase.verifyNotEmpty(getappdata(line, "PhaseContListener"));
            drawnow;
            testCase.verifyEqual(numel(line.XData), numel(line.UserData.PhaseContRows));
            testCase.verifyGreaterThan(numel(full{1}), 1000);
        end

        function theFigureOutlivesTheModel(testCase)
            m = testCase.pendulum();
            fig = phasecont.phasePortrait(m, Start = [1 0], T = 3);
            delete(m);
            drawnow;
            fig.Theme = "dark";
            drawnow;
            testCase.verifyTrue(isvalid(fig));
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-trajectory"));
        end

        function aWrongCallSaysWhatToWrite(testCase)
            m = testCase.pendulum();
            before = findall(groot, "Type", "figure");
            testCase.verifySays(@() phasecont.phasePortrait(m, Start = [1 0]), ...
                "phasecont:portrait:missingT", "T =");
            testCase.verifySays(@() phasecont.phasePortrait(m, T = 5), ...
                "phasecont:portrait:badOption", "Start");
            testCase.verifySays(@() phasecont.phasePortrait(m, Start = [1; 0], T = 5), ...
                "phasecont:portrait:badStart", "x y");
            testCase.verifySays(@() phasecont.phasePortrait(m, Start = [1 NaN], T = 5), ...
                "phasecont:portrait:badStart", "finite");
            testCase.verifySays(@() phasecont.phasePortrait(m, Start = [1 0], T = -1), ...
                "phasecont:portrait:badT", "positive");
            testCase.verifySays(@() phasecont.phasePortrait(m, Window = [1 2]), ...
                "phasecont:portrait:badWindow", "xlo xhi ylo yhi");
            testCase.verifySays(@() phasecont.phasePortrait(m, Window = [1 0 0 1]), ...
                "phasecont:portrait:badWindow", "xlo < xhi");
            testCase.verifySays(@() phasecont.phasePortrait("m.ode"), ...
                "phasecont:portrait:badModel", "phasecont.Model");
            testCase.verifyEqual(findall(groot, "Type", "figure"), before);
        end

        function anErrorInTheMiddleLeavesNoWindow(testCase)
            m = phasecont.Model.fromEquationsOpen("x' = -x + z" + newline + ...
                "y' = -y" + newline + "z' = -z");
            testCase.addTeardown(@() delete(m));
            before = findall(groot, "Type", "figure");
            testCase.verifyError(@() phasecont.phasePortrait(m), ...
                "phasecont:app:missingInitial");
            testCase.verifyEqual(findall(groot, "Type", "figure"), before);
        end

        function aMapHasNoDirectionField(testCase)
            m = testCase.model("par a=1.4,b=0.3" + newline + ...
                "x(t+1)=1-a*x^2+y" + newline + "y(t+1)=b*x" + newline + "init x=0,y=0");
            fig = phasecont.phasePortrait(m, Window = [-2 2 -0.6 0.6], ...
                Start = [0 0], T = 100);
            testCase.verifyEmpty(findobj(fig, "Type", "quiver"));
            testCase.verifyNumElements(testCase.nullclines(fig), 2);
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-trajectory"));
            testCase.verifySays(@() phasecont.phasePortrait(m, Start = [0 0], T = 1.5), ...
                "phasecont:portrait:badT", "iterates");
        end

        function aMapWithOneVariableIsACobweb(testCase)
            m = testCase.model("par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.2");
            fig = phasecont.phasePortrait(m, Start = [0.2; 0.9], T = 20);
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-cobweb-graph"));
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-cobweb"), 2);
        end

        function oneVariableGivesAPhaseLine(testCase)
            m = testCase.model("x'=x-x^3" + newline + "init x=0.1");
            fig = phasecont.phasePortrait(m, Window = [-2 2 -1 1], Start = [0.2 -0.2 1.8], T = 5);
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-line-graph"));
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-trajectory"), 3);
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-auto-equilibrium"), 3);
        end

        function threeVariablesShowTwoAndSayTheRest(testCase)
            m = testCase.model("x'=10*(y-x)" + newline + "y'=28*x-y-x*z" + newline + ...
                "z'=x*y-8/3*z" + newline + "init x=1,y=1,z=20");
            fig = phasecont.phasePortrait(m, Window = [-20 20 -25 25], Start = [1 1], T = 2);
            ax = findobj(fig, "Type", "axes");
            title_ = join(string(ax.Title.String), " ");
            testCase.verifySubstring(title_, "z = 20");
            testCase.verifyEqual(string(ax.XLabel.String), "x");
            testCase.verifyEqual(string(ax.YLabel.String), "y");
        end

        function aModelThatUsesTShowsRunsOnly(testCase)
            m = testCase.model("x'=y" + newline + "y'=-x+sin(t)" + newline + "init x=1,y=0");
            testCase.verifySays(@() phasecont.phasePortrait(m), ...
                "phasecont:portrait:missingStart", "uses t");
            fig = phasecont.phasePortrait(m, Start = [1 0], T = 5);
            testCase.verifyEmpty(findobj(fig, "Type", "quiver"));
            testCase.verifyEmpty(findobj(fig, "Tag", "pc-nullcline"));
            ax = findobj(fig, "Type", "axes");
            testCase.verifySubstring(join(string(ax.Title.String), " "), "uses t");
        end

        function aDelayModelIsRefused(testCase)
            m = testCase.model("par tau=1" + newline + "x'=-delay(x,tau)");
            testCase.verifySays(@() phasecont.phasePortrait(m), ...
                "phasecont:portrait:delayModel", "delay");
        end

        function aRunThatStopsEarlyWarns(testCase)
            m = testCase.model("x'=x^2" + newline + "y'=-y" + newline + "init x=1,y=1");
            testCase.verifyWarning(@() phasecont.phasePortrait(m, ...
                Start = [1 1], T = 2), "phasecont:portrait:stoppedEarly");
        end
        function theTitleForHeldVariablesFitsTheFigure(testCase)
            body = "par k=1";
            for k = 1:20
                body = body + newline + "state" + k + "'=-k*state" + k;
            end
            m = testCase.model(body);
            fig = phasecont.phasePortrait(m);
            ax = findobj(fig, "Type", "axes");
            lines = string(ax.Title.String);
            held = find(contains(lines, "Plane of"), 1);
            testCase.assertNotEmpty(held);
            testCase.verifyLessThanOrEqual(max(strlength(lines(held:end))), 85);
            testCase.verifySubstring(join(lines, " "), " more");
            testCase.verifySubstring(join(lines, " "), "initial values");
        end
    end

    methods
        function m = model(testCase, body)
            m = phasecont.Model.fromSource(body + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function m = pendulum(testCase)
            m = testCase.model("x'=y" + newline + "y'=-sin(x)-0.2*y" + newline + ...
                "init x=2,y=0");
        end

        function names = nullclines(~, fig)
            lines = findobj(fig, "Tag", "pc-nullcline");
            names = unique(string(arrayfun(@(h) h.UserData, lines, UniformOutput = false)));
        end

        function verifySays(testCase, f, id, word)
            try
                f();
                testCase.verifyFail("expected " + id);
            catch err
                testCase.verifyEqual(string(err.identifier), id);
                testCase.verifySubstring(string(err.message), word);
            end
        end
    end
end
