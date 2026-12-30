classdef StudioRenderNitsTest < matlab.unittest.TestCase
    % Checks for three render nits of the Studio window before 1.1.0: the
    % type label of an equilibrium sits clear of the selection ring and of
    % a start dot at the same point, the control column fits the plane
    % panel at 1100 x 700 in every coordinate system, and the empty diagram
    % axes of the Fit scene have the size their grid gives them. The
    % windows are hidden; the PNG renders of the same cases were looked at
    % by the developer.

    properties (Constant)
        PolarSrc = "par mu=1" + newline + "r'=mu*r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "init r=0.5,theta=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        ThreeSrc = "par mu=1" + newline + "r'=mu*r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "z'=-z" + newline + "init r=0.5,theta=0,z=1" + newline + ...
            "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        SinkSrc = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        SaddleSrc = "par a=1" + newline + "x'=y" + newline + "y'=a*x-x^3" + newline + ...
            "init x=0.3,y=0" + newline + "@ xlo=-2, xhi=2, ylo=-1.5, yhi=1.5" + newline + "done" + newline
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
        function off = offsetPx(~, ax, label)
            % The offset of LABEL from its anchor in pixels of the axes.
            ip = ax.InnerPosition;
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            off = (label.Position(1:numel(label.UserData)) - label.UserData) ./ [diff(ax.XLim) diff(ax.YLim)] .* ip(3:4);
        end

        function st = makeStudio(testCase, src)
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function resize(~, st, w, h)
            % The window can report its old size again after the new one was
            % asked for, also while the layout is set. So wait until the
            % asked size has stayed for a moment after the layout, and ask
            % again when the window has another size 2 s after the last ask.
            p = st.Figure.Position;
            st.Figure.Position = [p(1) p(2) w h];
            stayed = 0;
            clock = tic;
            asked = tic;
            while stayed < 4 && toc(clock) < 20
                pause(0.05);
                if isequal(st.Figure.Position(3:4), [w h])
                    if stayed == 0
                        st.applyLayout();
                    end
                    drawnow;
                    stayed = (stayed + 1) * isequal(st.Figure.Position(3:4), [w h]);
                else
                    stayed = 0;
                    if toc(asked) > 2
                        st.Figure.Position = [p(1) p(2) w h];
                        asked = tic;
                    end
                end
            end
            if stayed < 4
                % A screen that is too small for the asked size.
                st.applyLayout();
                drawnow;
            end
        end

        function text = layoutReport(~, st, ax, tShow)
            % For a failure: what the window looked like when show returned,
            % and how long the layout took to arrive after that (up to 15 s
            % more), so a log tells a late layout from one that never comes.
            tab = ancestor(st.Panels.Diagram, "matlab.ui.container.Tab");
            shown = ~isempty(tab) && tab.Parent.SelectedTab == tab;
            settledAtReturn = st.diagramSettled();
            t0 = tic;
            while ~st.diagramSettled() && toc(t0) < 15
                drawnow;
                pause(0.05);
            end
            text = sprintf(" [show %.2f s, %s layout, figure %s, tab shown %d, settled at return %d, " + ...
                "settled after %.2f s more: %d, axes then %s, platform %s %s]", ...
                tShow, st.LayoutMode, mat2str(st.Figure.Position), shown, settledAtReturn, ...
                toc(t0), st.diagramSettled(), mat2str(ax.Position(3:4)), computer, version);
        end
    end

    methods (Test)
        function theTypeLabelClearsTheSelectionRing(testCase)
            % The label is left and bottom aligned with two spaces before its
            % text (about 6 px), and its position is LabelOffset pixels right
            % of and above the point (the Margin of a text does nothing
            % without a box). The lower left corner of the glyph box must lie
            % outside the ring (radius = half the marker size plus half the
            % line width, in points, 4/3 pixel a point) and the start dot.
            cases = {testCase.SaddleSrc, "euclidean", 10; testCase.PolarSrc, "polar", 0};
            for k = 1:size(cases, 1)
                st = testCase.makeStudio(cases{k, 1});
                p = st.Plane;
                if cases{k, 2} ~= "euclidean"
                    p.setCoordinates(cases{k, 2});
                end
                p.setT(0.001);
                p.clickAt(0, 0);
                if ~isempty(p.AutoEquilibria)
                    [~, at] = min(vecnorm(reshape([p.AutoEquilibria.U], 2, []), 2, 1));
                    p.selectPoint(at);
                end
                labels = findobj(p.Axes, "Tag", "pc-auto-label");
                testCase.assertNotEmpty(labels, cases{k, 2} + ": no label");
                reach = 0;
                for ring = findobj(p.Axes, "-regexp", "Tag", "^pc-(selected-point|start)$").'
                    reach = max(reach, (ring.MarkerSize / 2 + ring.LineWidth / 2) * 4 / 3);
                end
                testCase.assertGreaterThan(reach, cases{k, 3}, cases{k, 2} + ": the ring or start dot is missing");
                p.placeLabels();
                for round = 1:2
                    for q = 1:numel(labels)
                        off = testCase.offsetPx(p.Axes, labels(q));
                        testCase.verifyEqual(off, [p.LabelOffset p.LabelOffset], "AbsTol", 1e-6, ...
                            cases{k, 2} + ": the label is not at its offset");
                        testCase.verifyGreaterThanOrEqual(hypot(off(1) + 6, off(2)), reach, ...
                            sprintf("%s: the label box starts inside the ring (%.1f px, ring %.1f px)", ...
                            cases{k, 2}, hypot(off(1) + 6, off(2)), reach));
                    end
                    % The offset is in pixels, so a new axes size puts the
                    % labels at new data positions; placeLabels does that.
                    p.placeLabels();
                end
            end
        end

        function theLabelOfA3DPointMovesUpTheZAxis(testCase)
            st = testCase.makeStudio(testCase.SinkSrc);
            p = st.Plane;
            p.setZAxis("z");
            labels = findobj(p.Axes, "Tag", "pc-auto-label");
            testCase.assertNotEmpty(labels);
            for q = 1:numel(labels)
                pos = labels(q).Position;
                a = labels(q).UserData;
                testCase.verifyEqual(numel(pos), 3);
                testCase.verifyEqual(pos(1:2), a(1:2));
                testCase.verifyEqual(pos(3) - a(3), p.LabelOffset3D * diff(p.Axes.ZLim), "AbsTol", 1e-9);
            end
        end

        function theDiagramAxesOfTheFitSceneHaveTheSizeOfTheirCell(testCase)
            % A new uiaxes has 400 by 300 pixels and keeps them until the
            % layout of its tab runs. show("Fit") in the narrow layout puts
            % the right column into a tab, and must wait for that layout, so
            % the size is right when show returns (read the axes first: a
            % read of a pixel position can itself force the layout).
            themes = ["light" "dark"];
            slowest = 0;
            for round = 1:3
                for sz = [1100 700; 1440 860]'
                    st = testCase.makeStudio(testCase.SaddleSrc);
                    st.setTheme(themes(1 + mod(round, 2)));
                    testCase.resize(st, sz(1), sz(2));
                    t0 = tic;
                    st.show("Fit");
                    tShow = toc(t0);
                    slowest = max(slowest, tShow);
                    ax = findobj(st.Panels.Diagram, "Type", "axes");
                    ax = ax(1);
                    have = ax.Position(3:4);
                    g = ax.Parent;
                    gp = getpixelposition(g, true);
                    want = [gp(3) - g.Padding(1) - g.Padding(3), ...
                        gp(4) - g.Padding(2) - g.Padding(4) - g.RowSpacing - g.RowHeight{1}];
                    label = sprintf("%dx%d round %d", sz(1), sz(2), round);
                    if ~(want(1) > 500 && all(abs(have - want) <= 2))
                        label = label + testCase.layoutReport(st, ax, tShow);
                    end
                    testCase.verifyGreaterThan(want(1), 500, label + ": the grid has its size");
                    testCase.verifyEqual(have, want, "AbsTol", 2, label + ": the axes keep a stale size");
                    testCase.verifyEqual(ax.Position(3:4), have, label + ": the size changed after a read");
                end
            end
            % The longest show, against the 10 s that settleLayout waits in
            % the narrow layout, so a log shows the margin on a slow runner.
            fprintf("StudioRenderNitsTest: longest show(""Fit"") %.2f s on %s\n", slowest, computer);
        end

        function theWaitForTheDiagramEndsWithoutTheKeyRow(testCase)
            % The key row under the diagram has height 0 while there is no
            % solid or dashed line, and MATLAB gives such a row no spacing.
            % The wait for the layout must see the axes as placed then, or
            % each press runs into its limit (10 s in the narrow layout, 2 s
            % in the wide one).
            for sz = [1100 700; 1440 860; 1900 1000]'
                st = testCase.makeStudio(testCase.SaddleSrc);
                testCase.resize(st, sz(1), sz(2));
                st.show("Fit");
                g = findobj(st.Panels.Diagram, "Type", "axes").Parent;
                testCase.assertEqual(g.RowHeight{3}, 0, "no branch, so no key");
                testCase.verifyTrue(st.diagramSettled(), sprintf("%dx%d (%s)", sz(1), sz(2), st.LayoutMode));
                for height = [16 0]
                    g.RowHeight{3} = height;
                    t0 = tic;
                    while ~st.diagramSettled() && toc(t0) < 15
                        drawnow;
                        pause(0.05);
                    end
                    testCase.verifyTrue(st.diagramSettled(), sprintf("key row of %d px", height));
                end
                % The axes really were read: a wrong size is not settled.
                g.RowHeight{2} = 100;
                t0 = tic;
                while st.diagramSettled() && toc(t0) < 15
                    drawnow;
                    pause(0.05);
                end
                testCase.verifyFalse(st.diagramSettled(), "axes of 100 px in a larger cell");
            end
        end

        function theControlColumnFitsInEveryCoordinateSystem(testCase)
            % The rows of the controls must fit the height that the plane
            % panel leaves (controlRoom: the window less 158 px of toolbar,
            % status line, tab header, paddings and panel title, and the
            % Points row), so the column has no scroll bar. The note and
            % status text sit under the controls and scroll by themselves.
            cases = {testCase.SaddleSrc, "euclidean"; testCase.PolarSrc, "polar"; ...
                testCase.ThreeSrc, "cylindrical"; testCase.ThreeSrc, "spherical"};
            for k = 1:size(cases, 1)
                st = testCase.makeStudio(cases{k, 1});
                p = st.Plane;
                if cases{k, 2} ~= "euclidean"
                    p.setCoordinates(cases{k, 2});
                end
                for sz = [1100 700; 1440 860]'
                    testCase.resize(st, sz(1), sz(2));
                    room = st.controlRoom();
                    testCase.verifyEqual(room, sz(2) - 158 - 0.2 * sz(2), "AbsTol", 1, ...
                        "the room is the window less the fixed rows and the Points row");
                    testCase.verifyLessThanOrEqual(p.controlsNeed(), room, ...
                        sprintf("%s at %dx%d: controls need %d px of %d", cases{k, 2}, ...
                        sz(1), sz(2), p.controlsNeed(), room));
                    % Nothing is hidden: the coordinate, grid and spherical
                    % lists and the equilibrium check box keep a visible row.
                    g = p.controlGrid();
                    for tag = ["pc-coordinates" "pc-grid-list" "pc-auto-box"]
                        testCase.verifyTrue(logical(findobj(g, "Tag", tag).Visible), tag);
                    end
                    testCase.verifyEqual(logical(findobj(g, "Tag", "pc-convention").Visible), ...
                        cases{k, 2} == "spherical");
                    testCase.verifyEqual(g.RowHeight{15}, 22 * (cases{k, 2} == "spherical"));
                end
            end
        end
    end
end
