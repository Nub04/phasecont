classdef StudioSpeedTest < matlab.unittest.TestCase
    % Tests of the work that the window leaves out: it does not write a table
    % that holds what it would get, nor draw the diagram again for a seed that
    % changes nothing on it, and a session block needs no slow base64 encode.
    % No test has a time limit; the windows are hidden.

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
        function [st, p] = open(testCase, m)
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function m = morrisLecar(~)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model(fullfile(root, "toolbox", "examples", "morris_lecar.ode"));
        end

        function [st, p, r] = diagram(testCase)
            % The equilibrium branch of Morris-Lecar in I, both ways.
            [st, p] = testCase.open(testCase.morrisLecar());
            r = st.Runner;
            p.setParameter("I", 0);
            p.selectPoint(1);
            for d = [1 -1]
                r.setBounds([0 150]);
                r.setDirection(d);
                r.setSteps(400);
                r.setMore("Hmax = 2, H0 = 0.5");
                r.start();
                testCase.assertTrue(r.waitRun(60));
            end
            testCase.assertNotEmpty(r.Branches);
            testCase.layOut(st, r);
        end

        function layOut(testCase, st, r)
            % A hidden window lays the diagram axes out late, at times after
            % the last draw, and a seed pick then draws again for the new
            % size. Draw until the size of the axes stays.
            st.applyLayout();
            % Axes in a tab that is not shown keep their made size.
            st.show("Diagram");
            ax = ancestor(findobj(st.Figure, "Tag", "pc-diagram-stable"), "axes");
            if iscell(ax), ax = ax{1}; end
            fixtures.waitForPlaced(ax);
            for k = 1:40
                was = getpixelposition(ax);
                drawnow;
                r.setYAxis(r.YAxis);
                drawnow;
                now_ = getpixelposition(ax);
                if isequal(now_, was) && all(now_(3:4) >= 100)
                    return
                end
                pause(0.1);
            end
            testCase.assertFail("the hidden window did not lay the diagram out");
        end

        function h = tagged(~, st, tag)
            h = findobj(st.Figure, "Tag", tag);
        end

        function s = picture(~, st)
            % The lines and texts of the diagram, as data, in their order.
            ax = ancestor(findobj(st.Figure, "Tag", "pc-diagram-stable"), "axes");
            if iscell(ax), ax = ax{1}; end
            all = findobj(ax, "-regexp", "Tag", "^pc-diagram-");
            s = cell(numel(all), 1);
            for k = 1:numel(all)
                o = all(k);
                if isprop(o, "XData")
                    s{k} = {string(o.Tag), o.XData, o.YData};
                elseif isprop(o, "String")
                    s{k} = {string(o.Tag), string(o.String), o.Position, ...
                        string(o.HorizontalAlignment), string(o.VerticalAlignment)};
                else
                    s{k} = {string(o.Tag), o.Value};
                end
            end
        end
    end

    methods (Test)
        function aTableIsNotWrittenWhenNothingChanged(testCase)
            % A table that holds what it would get is left as it is: a
            % stand-in of another class equals it and stays.
            m = phasecont.Model.fromSource("par a=0.5,b=2" + newline + "x'=-a*x" + newline ...
                + "y'=-b*y" + newline + "@ xlo=-5,xhi=5,ylo=-5,yhi=5" + newline + "done" + newline);
            [st, p] = testCase.open(m);
            tables = findobj(st.Figure, "Type", "uitable");
            values = tables(arrayfun(@(t) isequal(cellstr(t.ColumnName(:)), {'Parameter'; 'Value'}), tables));
            testCase.assertNumElements(values, 1);
            list = testCase.tagged(st, "pc-auto-table");
            testCase.assertEqual(list.Data(1, 1:2), {0, 0});
            values.Data.Value = single(values.Data.Value);
            list.Data(1, 1:2) = {single(0), single(0)};
            % The window is made a little wider: the same two tables.
            p.setWindow([-4 4 -4 4]);
            drawnow;
            testCase.verifyClass(values.Data.Value, "single");
            testCase.verifyClass(list.Data{1, 1}, "single");
            % A new value is still written: the point turns into a saddle.
            p.editParameter("a", -0.5);
            testCase.verifyClass(values.Data.Value, "double");
            testCase.verifyClass(list.Data{1, 1}, "double");
        end

        function aSeedPickKeepsTheDrawnBranches(testCase)
            [st, p, r] = testCase.diagram();
            was = testCase.tagged(st, "pc-diagram-stable");
            testCase.assertNotEmpty(was);
            p.selectPoint(1);
            drawnow;
            testCase.verifyNotEmpty(r.Seed);
            testCase.verifyTrue(all(isvalid(was)), "the branches were drawn again");
            testCase.verifyEmpty(testCase.tagged(st, "pc-diagram-seed"));
            kept = testCase.picture(st);
            ax = ancestor(was(1), "axes");
            order = ax.ColorOrderIndex;
            r.setYAxis(r.YAxis);
            drawnow;
            testCase.verifyEqual(kept, testCase.picture(st), "the kept picture is not a fresh one");
            testCase.verifyEqual(order, ax.ColorOrderIndex);
        end

        function theRingGoesWhenAnotherSeedIsPicked(testCase)
            [st, p, r] = testCase.diagram();
            k = find(string({r.Branches{1}.Specials.Label}) == "H", 1);
            testCase.assertNotEmpty(k, "the branch has a Hopf point");
            r.pickSpecial(1, k);
            drawnow;
            testCase.assertNumElements(testCase.tagged(st, "pc-diagram-seed"), 1);
            p.selectPoint(1);
            drawnow;
            testCase.verifyEmpty(testCase.tagged(st, "pc-diagram-seed"));
            after = testCase.picture(st);
            r.setYAxis(r.YAxis);
            drawnow;
            testCase.verifyEqual(after, testCase.picture(st));
        end

        function aSeedPickTakesAZoomBackAsBefore(testCase)
            [st, p] = testCase.diagram();
            ax = ancestor(testCase.tagged(st, "pc-diagram-stable"), "axes");
            if iscell(ax), ax = ax{1}; end
            full = [ax.XLim ax.YLim];
            ax.XLim = [20 90];
            p.selectPoint(1);
            drawnow;
            testCase.verifyEqual([ax.XLim ax.YLim], full);
        end

        function theExtremesOfACycleAreThoseOfItsOrbits(testCase)
            % The diagram draws the largest and smallest value of a variable,
            % or of the norm, over each orbit of a cycle branch.
            nl = newline;
            m = phasecont.Model.fromSource("par mu=-0.5" + nl ...
                + "x'=mu*x-y-x*(x^2+y^2)" + nl + "y'=x+mu*y-2*y*(x^2+y^2)" + nl ...
                + "init x=0,y=0" + nl + "done" + nl);
            st = testCase.open(m);
            r = st.Runner;
            h = phasecont.equilibrium(m, [0; 0]);
            eq = phasecont.continuation(m, h, Free = "mu", Bounds = [-1 1]);
            hopf = eq.points("H");
            testCase.assertNotEmpty(hopf);
            r.setSeed(hopf(1));
            r.setType("LC");
            r.setFree("mu");
            r.setBounds([-1 1]);
            r.setSteps(30);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            br = r.Branches{end};
            testCase.assertEqual(br.Type, "LC");
            n = size(br.Alpha, 1);
            testCase.assertGreaterThan(n, 5);
            for name = ["x" "y" "norm"]
                r.setYAxis(name);
                drawnow;
                lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
                drawn = [];
                for k = 1:numel(lines)
                    drawn = [drawn; lines(k).YData(:)]; %#ok<AGROW>
                end
                for k = 1:n
                    [~, orbit] = br.cycle(k);
                    if name == "norm"
                        v = sqrt(sum(orbit .^ 2, 2));
                    else
                        v = orbit(:, 1 + (name == "y"));
                    end
                    testCase.verifyTrue(all(ismember([max(v) min(v)], drawn)), ...
                        "point " + k + " of the cycle branch, " + name);
                end
            end
        end

        function theBlocksOfASessionNeedNoSlowEncode(testCase)
            % matlab.net.base64encode takes seconds on the arrays of a large
            % run, so neither writing nor reading a block calls it. The text
            % of a block is the one it would write.
            codec = @phasecont.internal.sessionCodec.encode;
            % The last one is long enough to be written in two parts.
            counts = [1:8 100000];
            s = cell(size(counts));
            profile("off");
            profile("clear");
            profile("on");
            stop = onCleanup(@() profile("off"));
            for n = 1:numel(s)
                s{n} = codec((1:counts(n)) * pi);
                testCase.verifyEqual(phasecont.internal.sessionCodec.decode(s{n}), (1:counts(n)) * pi);
            end
            profile("off");
            info = profile("info");
            names = string({info.FunctionTable.FunctionName});
            testCase.verifyEqual(nnz(endsWith(names, "base64encode")), 0);
            for n = 1:numel(s)
                want = matlab.net.base64encode(typecast((1:counts(n)) * pi, "uint8"));
                testCase.verifyEqual(s{n}.f64le, string(want));
            end
        end

        function aBlockThatIsNotWrittenThatWayIsRefused(testCase)
            % Only the text that an encode writes is read: full padding, the
            % alphabet, nothing else, and no bit set behind the last byte.
            good = phasecont.internal.sessionCodec.encode(1);
            text = char(good.f64le);
            testCase.assertEqual(text(end), '=');
            last = text(end-1);
            alphabet = ['A':'Z' 'a':'z' '0':'9' '+/'];
            other = alphabet(find(alphabet == last) + 1);
            damaged = {text(1:end-1), [text(1:4) ' ' text(5:end)], [text newline], ...
                [text(1:end-2) other '='], ['=' text(2:end)], [char(1000) text(2:end)], ...
                ['-' text(2:end)], [text 'A==='], [text text]};
            for k = 1:numel(damaged)
                s = struct("shape", [1 1], "f64le", damaged{k});
                testCase.verifyError(@() phasecont.internal.sessionCodec.decode(s), ...
                    "phasecont:session:badFile", "damaged text " + k);
            end
        end
    end
end
