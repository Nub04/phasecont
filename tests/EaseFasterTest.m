classdef EaseFasterTest < matlab.unittest.TestCase
    % Tests what the changes for speed must leave as it was: the order of
    % the drawn lines, the wheel callback, the pictures after an edit, a set
    % button, the text of the LaTeX document and of a session file, and the
    % places of the labels. The windows are hidden.

    properties (Constant)
        Cubic = "par r=0.5,h=0.1" + newline + "x'=h+r*x-x^3" + newline + ...
            "init x=0.2" + newline + "done" + newline
        Pendulum = "par c=0.25" + newline + "x'=y" + newline + ...
            "y'=-sin(x)-c*y" + newline + "init x=1,y=0" + newline + "done" + newline
    end

    properties
        % The window whose new lines countLines notes.
        Counted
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
        function [st, p] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = tagged(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
        end

        function press(testCase, st, tag)
            b = testCase.tagged(st, tag);
            if isa(b, "matlab.ui.control.StateButton")
                b.Value = ~b.Value;
                b.ValueChangedFcn(b, struct());
            else
                b.ButtonPushedFcn(b, struct());
            end
        end

        function tab(~, tabs, title)
            old = tabs.SelectedTab;
            tabs.SelectedTab = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.SelectedTab, "OldValue", old));
        end

        function countLines(testCase, st)
            % Note the tag of every line made from now on in the figure.
            testCase.Counted = st.Figure;
            setappdata(st.Figure, "made", strings(0, 1));
            fig = st.Figure;
            set(groot, "defaultLineCreateFcn", @(h, ~) setappdata(fig, "made", ...
                [getappdata(fig, "made"); string(h.Tag)]));
            testCase.addTeardown(@() set(groot, "defaultLineCreateFcn", "remove"));
        end

        function n = made(testCase, tag)
            n = nnz(getappdata(testCase.Counted, "made") == tag);
        end

        function [st, p] = twoRunsInTime(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.addTrajectory(0.2, 0);
            p.addTrajectory(-0.5, 0);
            testCase.tab(testCase.tagged(st, "pc-plane-tabs"), "Time");
        end

        function v = timeEquilibria(~, st)
            % The heights of the lines of the equilibria in the Time tab.
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            v = sort(reshape(arrayfun(@(l) l.Value, h), [], 1));
        end

        function verifyTimeEquilibria(testCase, st, h)
            % The lines stand at the real roots of h + 0.5 x - x^3.
            x = roots([-1 0 0.5 h]);
            want = sort(real(x(abs(imag(x)) < 1e-9)));
            testCase.verifyEqual(testCase.timeEquilibria(st), want, "h = " + h, AbsTol = 1e-8);
        end

        function c = entries(~, st)
            % The values of the fields, sliders and tables of the window.
            h = findall(st.Figure);
            c = {};
            for k = 1:numel(h)
                o = h(k);
                if isa(o, "matlab.ui.control.Table")
                    c{end+1, 1} = o.Data; %#ok<AGROW>
                elseif isa(o, "matlab.ui.control.Slider") ...
                        || isa(o, "matlab.ui.control.NumericEditField") ...
                        || isa(o, "matlab.ui.control.EditField")
                    c{end+1, 1} = o.Value; %#ok<AGROW>
                end
            end
        end
    end

    methods (Test)
        function theLinesOfTheBackgroundKeepTheirOrder(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            testCase.press(st, "pc-btn-arrows");
            testCase.press(st, "pc-btn-nullclines");
            p.setGrid("polar");
            tags = string(arrayfun(@(h) h.Tag, p.Axes.Children, "UniformOutput", false));
            % The first line of the background is nearest the end.
            n = nnz(tags == "pc-grid");
            testCase.assertGreaterThan(n, 12);
            want = [repmat("pc-grid", n, 1); "pc-nullcline"; "pc-nullcline"; ...
                "pc-field"; "pc-field-head"];
            testCase.verifyEqual(tags(end-numel(want)+1:end), want);
        end

        function theWheelCallbackIsKeptAndFollowsTheTabs(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            first = st.Figure.WindowScrollWheelFcn;
            testCase.assertNotEmpty(first);
            p.editParameter("c", 0.5);
            testCase.verifyTrue(isequal(st.Figure.WindowScrollWheelFcn, first), ...
                "a redraw wrote a new callback into the figure");
            tabs = testCase.tagged(st, "pc-plane-tabs");
            testCase.tab(tabs, "Time");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
            testCase.tab(tabs, "2D");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
            st.show("LaTeX");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
            st.show("Plane");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
        end

        function anEditDrawsTheRunsOnce(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(1, 0.5);
            p.addTrajectory(-2, 0.5);
            lines = numel(findobj(p.Axes, "Tag", "pc-trajectory"));
            testCase.countLines(st);
            p.editParameter("c", 0.5);
            testCase.verifyEqual(testCase.made("pc-trajectory"), lines);
        end

        function theNextRunAfterAnEditTakesTheSameColor(testCase)
            % Clicked equilibria take places of the color order when they
            % are drawn, so with one of them the items are drawn as before. The
            % expected rows of the color order are those of the toolbox before
            % this change.
            for runs = [false true]
                [~, p] = testCase.open(testCase.Pendulum);
                p.setClickMode("Equilibrium");
                p.clickAt(0.1, 0.1);
                p.clickAt(3, 0.05);
                p.setClickMode("Integrate");
                if runs
                    p.addTrajectory(1, 0.5);
                end
                p.editParameter("c", 0.5);
                p.addTrajectory(-2, 0.5);
                h = findobj(p.Axes, "Tag", "pc-trajectory");
                place = find(ismember(p.Axes.ColorOrder, h(1).Color, "rows"));
                testCase.verifyEqual(place, 1 + 6 * runs, "runs: " + runs);
            end
        end

        function anEditDrawsTheTimeTabOnce(testCase)
            [st, p] = testCase.twoRunsInTime();
            testCase.countLines(st);
            p.editParameter("h", 0.3);
            testCase.verifyEqual(testCase.made("pc-time-series"), 2);
            testCase.verifyTimeEquilibria(st, 0.3);
        end

        function anEditThatFailsStillDrawsTheTimeTab(testCase)
            [st, p] = testCase.twoRunsInTime();
            old = testCase.timeEquilibria(st);
            testCase.assertNumElements(old, 3);
            p.RerunHook = @() error("test:stop", "stop");
            testCase.verifyError(@() p.editParameter("h", 0.3), "test:stop");
            testCase.verifyTimeEquilibria(st, 0.3);
            % The next edit waits for nothing and draws the tab once.
            p.RerunHook = [];
            testCase.countLines(st);
            p.editParameter("h", 0.1);
            testCase.verifyEqual(testCase.made("pc-time-series"), 2);
            testCase.verifyTimeEquilibria(st, 0.1);
        end

        function anEditThatFailsDrawsAWrappedRunAsItIs(testCase)
            % With k = 0 the right-hand side turns back after 2 pi, so x can
            % be drawn as an angle; with k = 0.1 it cannot. An error in the
            % rerun must not leave the run wrapped on axes that are not.
            text = "par c=0.25,k=0" + newline + "x'=y" + newline ...
                + "y'=-sin(x)-c*y+k*x" + newline + "init x=1,y=3" + newline + "done" + newline;
            [st, p] = testCase.open(text);
            p.addTrajectory(1, 3);
            turn = testCase.tagged(st, "pc-wrap-x");
            turn.Value = 1;
            turn.ValueChangedFcn(turn, struct());
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.assertTrue(any(isnan(h.XData)), "the run is not wrapped");
            p.RerunHook = @() error("test:stop", "stop");
            testCase.verifyError(@() p.editParameter("k", 0.1), "test:stop");
            testCase.assertEqual(turn.Value, 0);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyFalse(any(isnan(h.XData)), "the run is still broken at the turns");
            testCase.verifyGreaterThan(max(h.XData), 2 * pi);
        end

        function anEditThatFailsLeavesTheRunsOverTheArrowsOfTheLine(testCase)
            % On the phase line the arrows of the flow are drawn with the
            % background, over what is there: the runs belong on top of them.
            [~, p] = testCase.open(testCase.Cubic);
            p.addTrajectory(0.2, 0);
            p.RerunHook = @() error("test:stop", "stop");
            testCase.verifyError(@() p.editParameter("h", 0.3), "test:stop");
            tags = string(arrayfun(@(h) h.Tag, p.Axes.Children, "UniformOutput", false));
            % The first child is drawn last.
            testCase.assertTrue(any(tags == "pc-line-arrow") && any(tags == "pc-trajectory"));
            testCase.verifyLessThan(max(find(tags == "pc-trajectory")), ...
                min(find(tags == "pc-line-arrow")), strjoin(tags, " "));
        end

        function aSetButtonWithTheAxesLastLeavesWhatSetStartLeaves(testCase)
            % The sets that end with a variable of the plane: two variables,
            % with and without a parameter, and four of which only x is named.
            nl = newline;
            two = "par a=1" + nl + "x'=a*y-x" + nl + "y'=x-y" + nl + "init x=0,y=0" + nl;
            four = "par a=1" + nl + "x'=a*y-x" + nl + "y'=z-y" + nl + "z'=w-z" + nl ...
                + "w'=-w+x" + nl + "init x=0,y=0,z=0,w=0" + nl;
            cases = {two, ["x" "y"], [2 0.5], []
                two, ["y" "x"], [-1 3], 2
                four, "x", 1.5, []
                four, ["w" "x"], [1 2], 3};
            for k = 1:size(cases, 1)
                [text, names, values, a] = deal(cases{k, :});
                line = strjoin(compose("%s=%g", names(:), values(:)), ", ");
                if ~isempty(a)
                    line = "a=" + a + ", " + line;
                end
                [st1, p1] = testCase.open(text + "set s {" + line + "}" + nl + "done");
                [st2, p2] = testCase.open(text + "set s {" + line + "}" + nl + "done");
                b = testCase.tagged(st1, "pc-set");
                b.ButtonPushedFcn(b, struct());
                for name = sort(names)
                    p2.setStart(name, values(names == name));
                end
                if ~isempty(a)
                    p2.editParameters("a", a);
                end
                what = "case " + k;
                testCase.verifyEqual(p1.Slice, p2.Slice, what);
                testCase.verifyEqual(p1.Params, p2.Params, what);
                testCase.verifyEqual(testCase.entries(st1), testCase.entries(st2), what);
                testCase.verifySubstring(st1.Status, "start values", what);
            end
        end

        function theWheelCallbackIsThereInTheThreeDViewAndOnTheDiagramAlone(testCase)
            text = "x'=y" + newline + "y'=z" + newline + "z'=-x-y-z" + newline ...
                + "init x=1,y=0,z=0" + newline + "done" + newline;
            [st, p] = testCase.open(text);
            tabs = testCase.tagged(st, "pc-plane-tabs");
            p.setZAxis("z");
            testCase.tab(tabs, "3D");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn, "3D");
            testCase.tab(tabs, "Time");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn, "Time");
            testCase.tab(tabs, "3D");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn, "3D again");
            st.Figure.Position = [40 40 700 600];
            drawnow;
            st.applyLayout();
            testCase.assertEqual(st.LayoutMode, "narrow");
            st.show("Diagram");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn, "the diagram alone");
            st.show("LaTeX");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn, "LaTeX");
            st.show("Diagram");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn, "the diagram again");
        end

        function aSetButtonLeavesWhatSetStartLeaves(testCase)
            % Four variables, so that two are off the axes, and three, with
            % one. A set of start values alone, and one with a parameter.
            nl = newline;
            four = "par a=1" + nl + "x'=a*y-x" + nl + "y'=z-y" + nl + "z'=w-z" + nl ...
                + "w'=-w+x" + nl + "init x=0,y=0,z=0,w=0" + nl;
            three = "par a=1" + nl + "x'=a*y-x" + nl + "y'=z-y" + nl + "z'=x*y-z" + nl ...
                + "init x=0,y=0,z=0" + nl;
            cases = {four, ["x" "y" "z" "w"], [2 0.5 -1 3], []
                four, ["w" "z" "y" "x"], [1 2 3 4], 2
                three, ["x" "y" "z"], [2 0.5 -1], []
                three, ["z" "x" "y"], [1 2 3], 3};
            for k = 1:size(cases, 1)
                [text, names, values, a] = deal(cases{k, :});
                line = strjoin(compose("%s=%g", names(:), values(:)), ", ");
                if ~isempty(a)
                    line = "a=" + a + ", " + line;
                end
                [st1, p1] = testCase.open(text + "set s {" + line + "}" + nl + "done");
                [st2, p2] = testCase.open(text + "set s {" + line + "}" + nl + "done");
                b = testCase.tagged(st1, "pc-set");
                b.ButtonPushedFcn(b, struct());
                for name = sort(names)
                    p2.setStart(name, values(names == name));
                end
                if ~isempty(a)
                    p2.editParameters("a", a);
                end
                what = "case " + k;
                testCase.verifyEqual(p1.Slice, p2.Slice, what);
                testCase.verifyEqual(p1.Params, p2.Params, what);
                testCase.verifyEqual(testCase.entries(st1), testCase.entries(st2), what);
                testCase.verifySubstring(st1.Status, "start values", what);
            end
        end

        function theNumbersOfTheLatexDocumentAreWrittenAsBefore(testCase)
            % Numbers that are not finite, a minus zero, the smallest
            % number, a matrix, an empty and a sparse empty list.
            opts = struct("Digits", 4, "Standalone", false);
            row = @(v) struct("Label", "p", "Type", "H", "Values", v);
            cases = {[1.5 NaN Inf -Inf -0 0.1 2^-1074], ...
                "[1.5,null,null,null,-0,0.10000000000000001,4.9406564584124654e-324]"
                [1 2; 3 4], "[1,3,2,4]"
                single([1 2.5]), "[1,2.5]"
                7, "[7]"
                [], "[]"
                sparse(zeros(0, 1)), "[]"};
            for k = 1:size(cases, 1)
                json = phasecont.internal.latexJson("table", ...
                    struct("Columns", "a", "Rows", row(cases{k, 1})), opts);
                testCase.verifyEqual(json, "{""columns"":[""a""],""rows"":[{""label"":""p""," ...
                    + """type"":""H"",""values"":" + cases{k, 2} + "}],""digits"":4}", "case " + k);
            end
            testCase.verifyError(@() phasecont.internal.latexJson("table", ...
                struct("Columns", "a", "Rows", row(sparse([1; 2]))), opts), ...
                "MATLAB:printf:invalidInputAttribute");
        end

        function aSessionWithTheNamesOfTheBlocksInItsSourceComesBack(testCase)
            % The source holds the very text that stands for an array in the
            % file; a save must leave it alone.
            text = "# ""f64le"": """" and ""xor1"": """"" + newline + testCase.Pendulum;
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, [1 0], [0 5]);
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            for compress = [false true]
                file = fullfile(folder, "s" + compress + ".pcsession.json");
                save(phasecont.Session(m, {tr}), file, Compress = compress);
                written = jsondecode(fileread(file));
                testCase.verifyEqual(string(written.model.source), m.Source);
                back = phasecont.Session.load(file);
                testCase.verifyEqual(back.Model.Source, m.Source);
                testCase.verifyEqual(back.Items{1}.T, tr.T);
                testCase.verifyEqual(back.Items{1}.X, tr.X);
            end
        end

        function theArraysOfASessionDecodeToTheSameBytes(testCase)
            % Blocks of k numbers, so 8*k bytes: every ending of a base64
            % text, and sizes about the part in which the text is decoded
            % (49152 bytes, 6144 numbers).
            stream = RandStream("mt19937ar", Seed = 1);
            for k = [1:6 6143:6145 12288 20000]
                bytes = uint8(randi(stream, [0 255], 1, 8 * k));
                s = struct("shape", [1 k], "f64le", string(matlab.net.base64encode(bytes)));
                got = phasecont.internal.sessionCodec.decode(s, 2);
                testCase.verifyEqual(typecast(got, "uint8"), bytes, "numbers " + k);
            end
            testCase.verifyError(@() phasecont.internal.sessionCodec.decode( ...
                struct("shape", [1 1], "f64le", "AAAAAAAAAAB="), 2), "phasecont:session:badFile");
        end

        function aSecondClassificationKeepsNothingOfTheFirst(testCase)
            first = phasecont.internal.classifyJacobian([0 1; -1 0], false, 1e-3);
            second = phasecont.internal.classifyJacobian([-1 0; 0 -2], false, []);
            testCase.verifyEqual(first.Jacobian, [0 1; -1 0]);
            testCase.verifyEqual(first.Tol, 1e-3);
            testCase.verifyEqual(second.Jacobian, [-1 0; 0 -2]);
            testCase.verifyEqual(second.Tol, 200*eps);
            testCase.verifyNotEmpty(first.Borderline);
            testCase.verifyEqual(second.Borderline, strings(1, 0));
            testCase.verifyEqual(fieldnames(second), {'Type'; 'Stable'; 'Hyperbolic'; ...
                'T'; 'D'; 'Disc'; 'Rotation'; 'NStable'; 'NUnstable'; 'NCenter'; ...
                'Borderline'; 'Tol'; 'Jacobian'});
        end

        function theNameOfAPointKeepsOffTheLabelOfAnother(testCase)
            % The two fixed points of the logistic map near r = 1 are close:
            % the name of the second was drawn over "unstable" of the first.
            nl = newline;
            m = phasecont.Model.fromSource("par r=1.1" + nl + "x(t+1)=r*x*(1-x)" + nl ...
                + "init x=0.2" + nl + "@ xlo=0,xhi=1,ylo=0,yhi=1" + nl + "done" + nl);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(m, true);
            st.Figure.Position = [40 40 1100 700];
            drawnow;
            st.applyLayout();
            drawnow;
            pause(1.5);
            drawnow;
            ax = st.Plane.Axes;
            % The window of a slow machine lays out late: wait, and place the
            % labels for the size that the axes then have.
            fixtures.waitForPlaced(ax);
            st.applyLayout();
            drawnow;
            size_ = ax.InnerPosition(3:4);
            testCase.assertGreaterThan(size_(1), 500, mat2str(size_));
            name = findobj(ax, "Tag", "pc-point-name", "-and", "String", "P2");
            label = findobj(ax, "Tag", "pc-auto-label");
            label = label(contains(string({label.String}), "unstable"));
            testCase.assertNumElements(name, 1);
            testCase.assertNumElements(label, 1);
            testCase.verifyEqual(string([name.Visible label.Visible]), ["on" "on"]);
            a = name.Extent;
            b = label.Extent;
            apart = a(1) + a(3) <= b(1) || b(1) + b(3) <= a(1) ...
                || a(2) + a(4) <= b(2) || b(2) + b(4) <= a(2);
            testCase.verifyTrue(apart, "P2 " + mat2str(a, 3) + " unstable " + mat2str(b, 3));
            % The other texts keep their places beside their points.
            first = findobj(ax, "Tag", "pc-point-name", "-and", "String", "P1");
            testCase.verifyEqual(string({first.HorizontalAlignment first.VerticalAlignment}), ...
                ["left" "bottom"]);
            testCase.verifyEqual(string({label.HorizontalAlignment label.VerticalAlignment}), ...
                ["left" "bottom"]);
        end
    end
end
