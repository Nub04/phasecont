classdef EaseEnsemblePlotTest < matlab.unittest.TestCase
    % plot(r) of an EnsembleResult and the public FitResult.Warnings.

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
        function oneLineAMemberAgainstTime(testCase)
            r = testCase.decay([1 2 3; 0 0 0], [0 0.5 1]);
            ax = axes(figure);
            h = plot(r, Parent = ax);
            line = findobj(ax, "Tag", "pc-member");
            testCase.assertNumElements(line, 1);
            testCase.verifyEqual(h, line);
            x = repmat([0; 0.5; 1; NaN], 3, 1);
            y = [r.X0(1, :); reshape(r.States(1, :, :), 2, 3); NaN(1, 3)];
            testCase.verifyEqual(line.XData(:), x);
            testCase.verifyEqual(line.YData(:), y(:));
            testCase.verifyEqual(string(ax.XLabel.String), "t");
            testCase.verifyEqual(string(ax.YLabel.String), "x");
            testCase.verifyEqual(string(ax.Title.String), "3 members");
        end

        function aNameAnIndexAndAPair(testCase)
            r = testCase.decay([1 2; 0 1], [0 0.5 1]);
            ys = @(ax) get(findobj(ax, "Tag", "pc-member"), "YData");
            a = axes(figure); plot(r, Var = "y", Parent = a);
            b = axes(figure); plot(r, Var = 2, Parent = b);
            c = axes(figure); plot(r, "y", Parent = c);
            testCase.verifyEqual(ys(b), ys(a));
            testCase.verifyEqual(ys(c), ys(a));
            testCase.verifyEqual(string(c.YLabel.String), "y");
            p = axes(figure); plot(r, Var = ["x" "y"], Parent = p);
            line = findobj(p, "Tag", "pc-member");
            x = [r.X0(1, :); reshape(r.States(1, :, :), 2, 2); NaN(1, 2)];
            y = [r.X0(2, :); reshape(r.States(2, :, :), 2, 2); NaN(1, 2)];
            testCase.verifyEqual(line.XData(:), x(:));
            testCase.verifyEqual(line.YData(:), y(:));
            testCase.verifyEqual(string(p.XLabel.String), "x");
            testCase.verifyEqual(string(p.YLabel.String), "y");
        end

        function oneOutputTimeShowsTheEndStates(testCase)
            r = testCase.decay([1 2 3; 1 0 1], [0 1]);
            ax = axes(figure);
            plot(r, Parent = ax);
            dots = findobj(ax, "Tag", "pc-member-end");
            testCase.assertNumElements(dots, 1);
            testCase.verifyEqual(dots.XData(:), r.Final(1, :).');
            testCase.verifyEqual(dots.YData(:), r.Final(2, :).');
            testCase.verifyEqual(string(dots.LineStyle), "none");
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "t = 1");
            ax = axes(figure);
            plot(r, Var = "y", Parent = ax);
            dots = findobj(ax, "Tag", "pc-member-end");
            testCase.verifyEqual(dots.XData(:), (1:3).');
            testCase.verifyEqual(dots.YData(:), r.Final(2, :).');
            testCase.verifyEqual(string(ax.XLabel.String), "member");
        end

        function aModelWithOneVariable(testCase)
            m = testCase.model("par a=1" + newline + "x'=-a*x" + newline + "init x=1");
            r = phasecont.ensemble(m, [1 2], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.1);
            ax = axes(figure);
            plot(r, Parent = ax);
            dots = findobj(ax, "Tag", "pc-member-end");
            testCase.verifyEqual(dots.XData(:), [1; 2]);
            testCase.verifyEqual(dots.YData(:), r.Final(1, :).');
        end

        function manyMembersAreThinnedAndTheTitleSaysSo(testCase)
            r = testCase.decay([linspace(1, 2, 1000); zeros(1, 1000)], [0 0.5 1]);
            ax = axes(figure);
            plot(r, Parent = ax);
            line = findobj(ax, "Tag", "pc-member");
            testCase.verifyEqual(nnz(isnan(line.XData)), 200);
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "200 of 1000 members drawn");
            % Members that are asked for are all drawn.
            plot(r, Members = 1:300, Parent = cla(ax));
            line = findobj(ax, "Tag", "pc-member");
            testCase.verifyEqual(nnz(isnan(line.XData)), 300);
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "300 of 1000 members drawn");
        end

        function aHundredThousandMembersStayQuick(testCase)
            r = testCase.decay([linspace(1, 2, 1e5); linspace(0, 1, 1e5)], [0 1]);
            ax = axes(figure);
            clock = tic;
            plot(r, Parent = ax);
            drawnow
            testCase.verifyLessThan(toc(clock), 15);
            dots = findobj(ax, "Tag", "pc-member-end");
            testCase.verifyEqual(numel(dots.XData), 10000);
            testCase.verifyEqual(dots.XData([1 end]), r.Final(1, [1 end]));
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "10000 of 100000 members drawn");
        end

        function stoppedMembersAreMarkedAndCounted(testCase)
            m = testCase.model("x'=x*x" + newline + "init x=1");
            w = warning("off", "phasecont:ensemble:memberStopped");
            testCase.addTeardown(@() warning(w));
            r = phasecont.ensemble(m, [1 -1], [], [0 0.5 0.9 2], Backend = "cpu", ...
                Precision = "double", Dt = 0.01, Bounds = 5);
            testCase.assertEqual(r.Status, ["bounds"; "ok"]);
            ax = axes(figure);
            plot(r, Parent = ax);
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "1 stopped early (x)");
            mark = findobj(ax, "Tag", "pc-member-stopped-end");
            testCase.assertNumElements(mark, 1);
            testCase.verifyEqual(string(mark.Marker), "x");
            % The last output time that member 1 reached.
            last = find(isfinite(r.States(1, :, 1)), 1, "last");
            testCase.verifyEqual(mark.XData, r.Times(last));
            testCase.verifyEqual(mark.YData, r.States(1, last, 1));
            testCase.verifyNumElements(findobj(ax, "Tag", "pc-member-stopped"), 1);
            % End states: a stopped member has none, so its start is marked.
            r = phasecont.ensemble(m, [1 -1], [], [0 2], Backend = "cpu", ...
                Precision = "double", Dt = 0.01, Bounds = 5);
            ax = axes(figure);
            plot(r, Parent = ax);
            mark = findobj(ax, "Tag", "pc-member-stopped-end");
            testCase.verifyEqual(mark.XData, 1);
            testCase.verifyEqual(mark.YData, 1);
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "x: the start of a stopped member");
        end

        function singlePrecisionIsSaid(testCase)
            m = testCase.model("par a=1" + newline + "x'=-a*x" + newline + "init x=1");
            r = phasecont.ensemble(m, [1 2], [], [0 0.5 1], Backend = "cpu", ...
                Precision = "single", Dt = 0.1);
            ax = axes(figure);
            plot(r, Parent = ax);
            testCase.verifySubstring(strjoin(string(ax.Title.String), " "), "single precision");
        end

        function aMapIsDotsAgainstN(testCase)
            m = testCase.model("par a=3.2" + newline + "x(t+1)=a*x*(1-x)" + newline + "init x=0.3");
            r = phasecont.ensemble(m, [0.3 0.4], [], [0 1 2 3], Backend = "cpu", ...
                Precision = "double");
            ax = axes(figure);
            plot(r, Parent = ax);
            line = findobj(ax, "Tag", "pc-member");
            testCase.verifyEqual(string(line.LineStyle), "none");
            testCase.verifyEqual(string(line.Marker), ".");
            testCase.verifyEqual(string(ax.XLabel.String), "n");
        end

        function theNamesStayAfterTheModelIsDeleted(testCase)
            m = testCase.model("par a=1" + newline + "u'=-a*u" + newline + "v'=-v" + newline + "init u=1,v=1");
            r = phasecont.ensemble(m, [1; 1], [], [0 1 2], Backend = "cpu", ...
                Precision = "double", Dt = 0.1);
            delete(m);
            ax = axes(figure);
            plot(r, Var = "v", Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "v");
        end

        function holdKeepsWhatIsThere(testCase)
            r = testCase.decay([1; 0], [0 0.5 1]);
            figure;
            plot([0 1], [0 1]);
            hold on
            h = plot(r);
            testCase.verifyNumElements(findobj(gca, "Type", "line"), 2);
            testCase.verifyNumElements(h, 1);
        end

        function wrongCallsSayWhatToWrite(testCase)
            r = testCase.decay([1 2; 0 0], [0 0.5 1]);
            ax = axes(figure);
            old = plot(ax, [0 1], [0 1]);
            function check(f, id, part)
                try
                    f();
                    testCase.verifyFail("no error: " + func2str(f));
                catch err
                    testCase.verifyEqual(string(err.identifier), id);
                    testCase.verifySubstring(string(err.message), part);
                end
            end
            check(@() plot(r, Var = "z"), "phasecont:model:unknownVariable", "x, y");
            check(@() plot(r, Var = ["x" "y" "x"]), "phasecont:model:badOption", "two");
            check(@() plot(r, "x", Var = "y"), "phasecont:model:badOption", "once");
            check(@() plot(r, "x", "y"), "phasecont:model:badOption", "Var = [""x"" ""y""]");
            check(@() plot(r, Members = 0), "phasecont:ensemble:badIndex", "1 to 2");
            check(@() plot(r, Members = true), "phasecont:ensemble:badIndex", "find");
            check(@() plot([r r]), "phasecont:model:badOption", "plot(r(1))");
            testCase.verifyTrue(isvalid(old));
            testCase.verifyEmpty(plot(phasecont.EnsembleResult()));
        end

        function fitWarningsArePublicAndReadOnly(testCase)
            r = phasecont.FitResult(struct("Warnings", "text"));
            testCase.verifyTrue(any(string(properties(r)) == "Warnings"));
            testCase.verifyEqual(r.Warnings, "text");
            function set()
                r.Warnings = "other";
            end
            testCase.verifyError(@set, "MATLAB:class:SetProhibited");
        end
        function anEmptyListOfMembersDrawsNone(testCase)
            % Members = find(r.Status ~= "ok") with no such member.
            r = testCase.decay([1 2; 0 0], [0 0.5 1]);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            ax = axes(fig);
            for none = {find(r.Status ~= "ok"), zeros(1, 0), []}
                h = plot(r, Members = none{1}, Parent = ax);
                testCase.verifyEmpty(h);
                testCase.verifySubstring(join(string(ax.Title.String), " "), ...
                    "0 of 2 members drawn");
            end
        end
    end

    methods
        function m = model(testCase, src)
            m = phasecont.Model.fromSource(src + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function r = decay(testCase, x0, tspan)
            m = testCase.model("par a=1" + newline + "x'=-a*x" + newline + ...
                "y'=-2*y" + newline + "init x=1,y=0");
            r = phasecont.ensemble(m, x0, [], tspan, Backend = "cpu", ...
                Precision = "double", Dt = 0.1);
        end
    end
end
