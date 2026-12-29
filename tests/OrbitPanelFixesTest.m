classdef OrbitPanelFixesTest < matlab.unittest.TestCase
    % Defects of phasecont.app.OrbitPanel found in review: what the panel
    % does with long variable names, a deleted container, axes whose pixels
    % per unit are not those of the frame, a model or a window that is
    % missing for a moment, and wrong inputs.

    properties
        Figure
        Panel
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Test)
        function longNamesLeaveTheRegionBoxesReadable(testCase)
            names = ["prey_population_density" "predator_population_density"];
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "phasecont:engine:model"));
            state = warning("off", "all");
            testCase.addTeardown(@() warning(state));
            m = testCase.model([names(1) + "'=" + names(2); names(2) + "'=-" + names(1)]);
            testCase.open(m);
            for tag = ["pc-orbit-x0" "pc-orbit-x1" "pc-orbit-y0" "pc-orbit-y1"]
                at = getpixelposition(testCase.one(tag));
                testCase.verifyGreaterThanOrEqual(at(3), 50, tag);
            end
            labels = findall(testCase.Figure, "Type", "uilabel");
            tips = arrayfun(@(l) strjoin(string(l.Tooltip)), labels);
            texts = string({labels.Text});
            shown = strings(1, 2);
            for k = 1:2
                testCase.verifyTrue(any(contains(tips, names(k))), names(k));
                label = labels(startsWith(tips, names(k)));
                testCase.assertNumElements(label, 1);
                shown(k) = string(label.Text);
                testCase.verifyLessThanOrEqual(strlength(shown(k)), 10);
            end
            testCase.verifyNotEqual(shown(1), shown(2));
            testCase.verifyFalse(any(contains(texts, names(1))));
            for test = ["Lyapunov" "Dulac"]
                testCase.choose(test);
                hint = string(testCase.one("pc-orbit-expr").Placeholder);
                testCase.verifyLessThanOrEqual(strlength(hint), 24, hint);
                testCase.verifyTrue(startsWith(hint, "e.g. "), hint);
            end
        end

        function namesThatDifferOnlyInTheMiddleKeepTwoLabels(testCase)
            state = warning("off", "all");
            testCase.addTeardown(@() warning(state));
            pairs = ["prey_x_density" "prey_y_density"; "concentration" "concentration2"];
            for k = 1:size(pairs, 1)
                names = pairs(k, :);
                testCase.open(testCase.model([names(1) + "'=" + names(2); ...
                    names(2) + "'=-" + names(1)]));
                labels = findall(testCase.Figure, "Type", "uilabel");
                tips = arrayfun(@(l) strjoin(string(l.Tooltip)), labels);
                a = labels(startsWith(tips, names(1) + ". "));
                b = labels(startsWith(tips, names(2) + ". "));
                testCase.assertNumElements(a, 1);
                testCase.assertNumElements(b, 1);
                testCase.verifyNotEqual(string(a.Text), string(b.Text));
                testCase.verifyLessThanOrEqual(strlength(string(a.Text)), 11);
                testCase.verifyLessThanOrEqual(strlength(string(b.Text)), 11);
                for tag = ["pc-orbit-x0" "pc-orbit-x1" "pc-orbit-y0" "pc-orbit-y1"]
                    at = getpixelposition(testCase.one(tag));
                    testCase.verifyGreaterThanOrEqual(at(3), 45, tag);
                end
            end
        end

        function marksGoWithTheContainerOfThePanel(testCase)
            testCase.open(testCase.model(["x'=y"; "y'=-x"]));
            testCase.push("pc-orbit-check");
            testCase.assertNotEmpty(testCase.marks());
            delete(findall(testCase.Figure, "Tag", "host"));
            testCase.verifyEmpty(testCase.marks());
        end

        function arrowsKeepTheirLengthOnEqualScales(testCase)
            testCase.open(testCase.model(["x'=x"; "y'=-y"]), [0 10 0 1]);
            ax = testCase.axesOf();
            ax.DataAspectRatio = [1 1 1];
            drawnow
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            % With equal scales one unit is as long on both axes.
            inner = ax.InnerPosition(3:4);
            perUnit = min(inner ./ [diff(ax.XLim) diff(ax.YLim)]);
            testCase.verifyShafts(ax, [perUnit perUnit]);
        end

        function arrowsKeepTheirLengthOnNormalizedAxes(testCase)
            m = testCase.model(["x'=x"; "y'=-y"]);
            other = figure(Visible = "off", Position = [50 50 700 500]);
            testCase.addTeardown(@() delete(other));
            ax = axes(other);
            ax.XLim = [-1 1];
            ax.YLim = [-1 1];
            testCase.open(m, [-1 1 -1 1], ax);
            drawnow
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            ax.Units = "pixels";
            testCase.verifyShafts(ax, ax.InnerPosition(3:4) ./ [2 2]);
        end

        function aMomentWithoutAModelKeepsTheBoxes(testCase)
            m = testCase.model(["x'=y"; "y'=-x"]);
            testCase.open(m);
            testCase.choose("Lyapunov");
            testCase.type("pc-orbit-expr", 'x^2+3*y^2');
            testCase.type("pc-orbit-x0", 0.5);
            setappdata(testCase.Figure, "model", []);
            testCase.Panel.refresh();
            testCase.verifySubstring(testCase.text(), "no model");
            setappdata(testCase.Figure, "model", m);
            testCase.Panel.refresh();
            testCase.verifyEqual(string(testCase.one("pc-orbit-expr").Value), "x^2+3*y^2");
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, 0.5);
            testCase.verifyTrue(startsWith(testCase.text(), "Press Check"), testCase.text());
        end

        function aWindowThatComesLaterFillsTheRegion(testCase)
            testCase.open(testCase.model(["x'=y"; "y'=-x"]), []);
            testCase.verifyEmpty(testCase.one("pc-orbit-x0").Value);
            setappdata(testCase.Figure, "window", [0 4 0 3]);
            testCase.Panel.refresh();
            testCase.verifyEqual(testCase.region(), [0 4 0 3]);
        end

        function anIntegerWindowFillsTheBoxes(testCase)
            testCase.open(testCase.model(["x'=y"; "y'=-x"]), int32([0 2 -1 1]));
            testCase.verifyEqual(testCase.region(), [0 2 -1 1]);
        end

        function aMissingCallbackIsRefused(testCase)
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            all = {"Model", @() [], "Params", @() [], "Window", @() [], ...
                "Axes", @() [], "Status", @(~) []};
            for k = 1:2:numel(all)
                args = all([1:k-1, k+2:end]);
                testCase.verifyError(@() phasecont.app.OrbitPanel(uipanel(fig), args{:}), ...
                    "phasecont:app:missingCallback", all{k});
            end
        end

        function marksStayOutOfALegend(testCase)
            testCase.open(testCase.model(["x'=y"; "y'=-x"]));
            ax = testCase.axesOf();
            run = line(ax, [0 1], [1 0], DisplayName = "run");
            key = legend(ax, run);
            testCase.push("pc-orbit-check");
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            drawnow
            testCase.verifyEqual(string(key.String), "run");
        end

        function anEmptyRegionBoxIsNamed(testCase)
            testCase.open(testCase.model(["x'=y"; "y'=-x"]));
            testCase.type("pc-orbit-y1", []);
            testCase.push("pc-orbit-check");
            testCase.verifySubstring(testCase.text(), "Region box ""y to"" is empty");
            testCase.verifyEqual(getappdata(testCase.Figure, "status"), testCase.text());
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyEmpty(testCase.Panel.Result);
        end
    end

    methods
        function m = model(testCase, equations)
            m = phasecont.Model.fromSource(strjoin(equations, newline) ...
                + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function open(testCase, m, window, ax)
            if nargin < 3
                window = [-2 2 -2 2];
            end
            fig = uifigure(Visible = "off", Position = [100 100 700 450]);
            testCase.addTeardown(@() delete(fig));
            g = uigridlayout(fig, [1 2]);
            g.ColumnWidth = {"1x", 240};
            if nargin < 4
                ax = uiaxes(g);
                if ~isempty(window)
                    ax.XLim = double(window(1:2));
                    ax.YLim = double(window(3:4));
                end
            end
            setappdata(fig, "model", m);
            setappdata(fig, "window", window);
            setappdata(fig, "axes", ax);
            setappdata(fig, "status", "");
            host = uipanel(g, Tag = "host", BorderType = "none");
            host.Layout.Column = 2;
            panel = phasecont.app.OrbitPanel(host, ...
                Model = @() getappdata(fig, "model"), ...
                Params = @() [], ...
                Window = @() getappdata(fig, "window"), ...
                Axes = @() getappdata(fig, "axes"), ...
                Status = @(t) setappdata(fig, "status", string(t)));
            testCase.addTeardown(@() delete(panel));
            testCase.Figure = fig;
            testCase.Panel = panel;
            drawnow
        end

        function h = one(testCase, tag)
            h = findall(testCase.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, tag)
            b = testCase.one(tag);
            b.ButtonPushedFcn(b, struct());
        end

        function choose(testCase, test)
            d = testCase.one("pc-orbit-test");
            d.Value = char(test);
            d.ValueChangedFcn(d, struct());
        end

        function type(testCase, tag, value)
            f = testCase.one(tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function t = text(testCase)
            t = strjoin(string(testCase.one("pc-orbit-result").Value), newline);
        end

        function ax = axesOf(testCase)
            ax = getappdata(testCase.Figure, "axes");
        end

        function r = region(testCase)
            r = [testCase.one("pc-orbit-x0").Value testCase.one("pc-orbit-x1").Value ...
                testCase.one("pc-orbit-y0").Value testCase.one("pc-orbit-y1").Value];
        end

        function h = marks(testCase)
            h = findall(testCase.axesOf(), "Tag", "pc-orbit-mark");
        end

        function verifyShafts(testCase, ax, perUnit)
            % Every arrow has a shaft of one length on the screen, long
            % enough to be seen. PERUNIT is the pixels per data unit.
            lengths = zeros(1, 0);
            lines = findall(ax, "Tag", "pc-orbit-mark", "Type", "line");
            for h = lines(arrayfun(@(l) numel(l.XData) ~= 5, lines))'
                for k = 1:7:numel(h.XData)
                    lengths(end+1) = hypot((h.XData(k+1) - h.XData(k)) * perUnit(1), ...
                        (h.YData(k+1) - h.YData(k)) * perUnit(2)); %#ok<AGROW>
                end
            end
            testCase.assertNotEmpty(lengths);
            testCase.verifyGreaterThanOrEqual(min(lengths), 9);
            testCase.verifyLessThanOrEqual(max(lengths) - min(lengths), 0.1 * max(lengths));
        end
    end
end
