classdef CaseBarTest < matlab.unittest.TestCase
    % Tests phasecont.app.CaseBar, the buttons for named sets of parameter
    % values. The tests drive the callbacks of the buttons and menus in a
    % window that is not shown; they need no engine.

    properties
        % What the callbacks of the bar read and wrote.
        Present = struct("a", 0.2, "b", 1)
        Chosen = {}
        Said = strings(1, 0)
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods
        function choose(testCase, values)
            testCase.Chosen{end+1} = values;
            for n = string(fieldnames(values)).'
                testCase.Present.(n) = values.(n);
            end
        end

        function say(testCase, text)
            testCase.Said(end+1) = string(text);
        end
    end

    methods (Access = private)
        function [bar, fig] = makeBar(testCase, width, height)
            if nargin < 2
                width = 830;
                height = 60;
            end
            fig = uifigure(Visible = "off", Position = [100 100 width height]);
            fig.Theme = "light";
            testCase.addTeardown(@() delete(fig));
            host = uigridlayout(fig, [1 1], Padding = [0 0 0 0]);
            bar = phasecont.app.CaseBar(host, @() testCase.Present, ...
                @(v) testCase.choose(v), @(t) testCase.say(t));
        end

        function add(testCase, fig, values)
            testCase.Present = values;
            b = findall(fig, "Tag", "pc-case-add");
            b.ButtonPushedFcn(b, []);
        end
    end

    methods (Test)
        function theNewWidgetsShowNoPublicMembers(testCase)
            % New members of app classes are Hidden.
            for name = "phasecont.app." + ["CaseBar" "OrbitPanel" "TraceDetView" "SliderStrip" "TimeView"]
                mc = meta.class.fromName(name);
                own = mc.MethodList([mc.MethodList.DefiningClass] == mc);
                open = own(strcmp({own.Access}, 'public') & ~[own.Hidden]);
                testCase.verifyEmpty({open.Name}, name + " methods");
                own = mc.PropertyList([mc.PropertyList.DefiningClass] == mc);
                open = own(strcmp({own.GetAccess}, 'public') & ~[own.Hidden]);
                testCase.verifyEmpty({open.Name}, name + " properties");
            end
        end

        function aNewBarHasOnlyTheAddButton(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.verifyNumElements(findall(fig, "Tag", "pc-case-add"), 1);
            testCase.verifyEmpty(caseButtons(fig));
            testCase.verifyEmpty(bar.cases());
            testCase.verifyEqual(bar.Height, 26);
        end

        function aCaseIsNamedByWhatChanged(testCase)
            [bar, fig] = testCase.makeBar();
            bar.setBase(struct("a", 0.2, "b", 1, "c", 0));
            testCase.add(fig, struct("a", 0.4, "b", 1, "c", 0));
            testCase.add(fig, struct("a", 0.4, "b", 2, "c", 0));
            testCase.add(fig, struct("a", 1, "b", 3, "c", 5));
            testCase.verifyEqual(names(bar), ["a = 0.4" "b = 2" "a = 1, b = 3, ..."]);
            b = caseButtons(fig);
            testCase.verifyEqual(string({b.Text}), names(bar));
        end

        function namesWithoutAReferenceAreNumbered(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4));
            testCase.add(fig, struct("a", 0.4));
            testCase.verifyEqual(names(bar), ["Case 1" "Case 2"]);
        end

        function twoCasesDoNotShareAName(testCase)
            [bar, fig] = testCase.makeBar();
            bar.setBase(struct("a", 0));
            testCase.add(fig, struct("a", 1));
            testCase.add(fig, struct("a", 2));
            testCase.add(fig, struct("a", 1));
            testCase.verifyEqual(names(bar), ["a = 1" "a = 2" "a = 1 (2)"]);
        end

        function pressingACaseReportsItsValues(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4, "b", 2));
            testCase.add(fig, struct("a", 0.5, "b", 2));
            testCase.Chosen = {};
            press(fig, 1);
            testCase.assertNumElements(testCase.Chosen, 1);
            testCase.verifyEqual(testCase.Chosen{1}, struct("a", 0.4, "b", 2));
            b = caseButtons(fig);
            testCase.verifyEqual([b.Value], [true false]);
            % Pressing the case that is current chooses it again.
            press(fig, 1);
            testCase.verifyNumElements(testCase.Chosen, 2);
            b = caseButtons(fig);
            testCase.verifyEqual([b.Value], [true false]);
            testCase.verifyNotEmpty(bar.cases());
        end

        function theCurrentCaseHasExactlyThePresentValues(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4, "b", 2));
            testCase.add(fig, struct("a", 0.5, "b", 2));
            bar.markCurrent(struct("a", 0.5, "b", 2));
            testCase.verifyEqual(current(fig), [false true]);
            bar.markCurrent(struct("a", 0.5 + eps, "b", 2));
            testCase.verifyEqual(current(fig), [false false]);
            bar.markCurrent(struct("a", 0.4, "b", 2));
            testCase.verifyEqual(current(fig), [true false]);
            bar.markCurrent(struct("b", 2));
            testCase.verifyEqual(current(fig), [false false]);
        end

        function aCaseOfAnotherModelIsGreyedAndKept(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4, "c", 2));
            testCase.add(fig, struct("a", 0.5));
            b = caseButtons(fig);
            ink = b(1).FontColor;
            testCase.Chosen = {};
            bar.setModelNames(["a" "b"]);
            testCase.verifyNotEqual(b(1).FontColor, ink);
            testCase.verifyEqual(b(2).FontColor, ink);
            testCase.verifyNumElements(bar.cases(), 2);
            press(fig, 1);
            testCase.verifyEmpty(testCase.Chosen);
            testCase.verifySubstring(testCase.Said(end), "c");
            testCase.verifyEqual(current(fig), [false true]);
            bar.setModelNames(["a" "b" "c"]);
            testCase.verifyEqual(b(1).FontColor, ink);
            press(fig, 1);
            testCase.verifyNumElements(testCase.Chosen, 1);
        end

        function theMenuReplacesAndDeletes(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4));
            testCase.add(fig, struct("a", 0.5));
            testCase.Present = struct("a", 7);
            menu(fig, 1, "Replace with present values");
            s = bar.cases();
            testCase.verifyEqual(string(s(1).Values.a), "7");
            testCase.verifyEqual(s(1).Name, "Case 1", "the name stays");
            testCase.verifyEqual(current(fig), [true false]);
            menu(fig, 1, "Delete");
            testCase.verifyEqual(names(bar), "a = 0.5");
            testCase.verifyNumElements(caseButtons(fig), 1);
            testCase.verifyNumElements(findall(fig, "Type", "uicontextmenu"), 1);
        end

        function renameHappensInATextField(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4));
            testCase.add(fig, struct("a", 0.5));
            menu(fig, 2, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            testCase.assertNumElements(field, 1);
            testCase.verifyEqual(string(field.Value), "a = 0.5");
            field.Value = 'Hopf';
            field.ValueChangedFcn(field, []);
            testCase.verifyEqual(names(bar), ["Case 1" "Hopf"]);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-case-field"));
            b = caseButtons(fig);
            testCase.verifyEqual(string({b.Text}), ["Case 1" "Hopf"]);
            % A name that is taken gets a number; an empty one keeps the old.
            menu(fig, 1, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            field.Value = 'Hopf';
            field.ValueChangedFcn(field, []);
            testCase.verifyEqual(names(bar), ["Hopf (2)" "Hopf"]);
            menu(fig, 1, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            field.Value = '   ';
            field.ValueChangedFcn(field, []);
            testCase.verifyEqual(names(bar), ["Hopf (2)" "Hopf"]);
            % Enter on an unchanged field fires nothing, so OK closes it.
            menu(fig, 2, "Rename");
            ok = findall(fig, "Tag", "pc-case-ok");
            ok.ButtonPushedFcn(ok, []);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-case-field"));
            testCase.verifyEqual(names(bar), ["Hopf (2)" "Hopf"]);
        end

        function theTextFieldKeepsTheRowWhole(testCase)
            [~, fig] = testCase.makeBar(480, 60);
            for k = 1:6
                testCase.add(fig, struct("alpha", k));
            end
            menu(fig, 2, "Rename");
            settle();
            outer = findall(fig, "Tag", "pc-case-rows");
            testCase.verifyEqual(outer.ColumnWidth, {'1x'});
            testCase.verifyEqual(numel(outer.Children), numel(outer.RowHeight));
            ok = findall(fig, "Tag", "pc-case-ok");
            p = getpixelposition(ok, true);
            testCase.verifyGreaterThan(p(3), 30);
            testCase.verifyLessThanOrEqual(p(1) + p(3), 481);
            last = caseButtons(fig);
            p = getpixelposition(last(end), true);
            testCase.verifyGreaterThan(p(3), 30);
            testCase.verifyLessThanOrEqual(p(1) + p(3), 481);
        end

        function anotherActionClosesTheTextField(testCase)
            [~, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.4));
            testCase.add(fig, struct("a", 0.5));
            menu(fig, 1, "Rename");
            menu(fig, 2, "Rename");
            testCase.verifyNumElements(findall(fig, "Tag", "pc-case-field"), 1);
            press(fig, 1);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-case-field"));
            b = caseButtons(fig);
            testCase.verifyEqual(string({b.Visible}), ["on" "on"]);
        end

        function casesSurviveJsonBitForBit(testCase)
            values = struct("a", 0.1, "A", -0, "big", Inf, "low", -Inf, ...
                "tiny", 4.9e-324, "third", 1/3);
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, values);
            menu(fig, 1, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            odd = "say ""hi"" \ caf" + string(char(233));
            field.Value = char(odd);
            field.ValueChangedFcn(field, []);
            testCase.verifyRoundTrip(bar, odd, values);
            % Two cases with different names of parameters.
            testCase.add(fig, struct("z", pi));
            testCase.verifyRoundTrip(bar, odd, values);
        end

        function noCaseSurvivesJson(testCase)
            bar = testCase.makeBar();
            [other, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            other.setCases(jsondecode(jsonencode(bar.cases())));
            testCase.verifyEmpty(other.cases());
            testCase.verifyEmpty(caseButtons(fig));
        end

        function casesInASessionObjectSurvive(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 0.1, "b", -0));
            app = struct("cases", bar.cases());
            text = string(jsonencode(app, PrettyPrint = true));
            back = jsondecode(native2unicode(unicode2native(text, "UTF-8"), "UTF-8"));
            other = testCase.makeBar();
            other.setCases(back.cases);
            testCase.verifyEqual(other.cases(), bar.cases());
        end

        function setCasesNumbersDoubledNames(testCase)
            bar = testCase.makeBar();
            s = struct("Name", {"x", "x", ""}, "Values", struct("a", 1));
            bar.setCases(s);
            testCase.verifyEqual(names(bar), ["x" "x (2)" "Case 3"]);
        end

        function badCasesAreRefusedAndNothingChanges(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            before = bar.cases();
            bad = {5, struct("Name", "x"), struct("Name", "x", "Values", 3), ...
                struct("Name", "x", "Values", struct("a", "one")), ...
                struct("Name", "x", "Values", struct("a", [1 2]))};
            for k = 1:numel(bad)
                testCase.verifyError(@() bar.setCases(bad{k}), ...
                    "phasecont:app:badOption", "case " + k);
            end
            testCase.verifyEqual(bar.cases(), before);
        end

        function errorsOfTheCallbacksGoToTheStatus(testCase)
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            bar = phasecont.app.CaseBar(uigridlayout(fig, [1 1]), ...
                @() noValues(), ...
                @(v) testCase.choose(v), @(t) testCase.say(t));
            b = findall(fig, "Tag", "pc-case-add");
            b.ButtonPushedFcn(b, []);
            testCase.verifySubstring(testCase.Said(end), "no values here");
            testCase.verifyEmpty(bar.cases());
        end

        function aChoiceThatFailsLeavesTheButtonsAsTheyWere(testCase)
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            bar = phasecont.app.CaseBar(uigridlayout(fig, [1 1]), ...
                @() testCase.Present, @(v) noValues(), @(t) testCase.say(t));
            testCase.add(fig, struct("a", 1));
            testCase.add(fig, struct("a", 2));
            press(fig, 1);
            testCase.verifySubstring(testCase.Said(end), "no values here");
            testCase.verifyEqual(current(fig), [false true]);
            testCase.verifyNumElements(bar.cases(), 2);
        end

        function aModelWithoutParametersGreysEveryCase(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            testCase.Chosen = {};
            bar.setModelNames(strings(1, 0));
            press(fig, 1);
            testCase.verifyEmpty(testCase.Chosen);
            testCase.verifyEqual(current(fig), false);
        end

        function aTickKeepsTheTextFieldWhereItIs(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            menu(fig, 1, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            row = field.Parent;
            bar.markCurrent(struct("a", 2));
            testCase.verifyTrue(isvalid(row));
            testCase.verifyEqual(field.Parent, row);
        end

        function aDeletedBarRaisesNothingFromItsCallbacks(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            b = caseButtons(fig);
            add = findall(fig, "Tag", "pc-case-add");
            items = b(1).ContextMenu.Children;
            calls = [{add.ButtonPushedFcn, b(1).ValueChangedFcn}, ...
                {items.MenuSelectedFcn}];
            menu(fig, 1, "Rename");
            field = findall(fig, "Tag", "pc-case-field");
            ok = findall(fig, "Tag", "pc-case-ok");
            calls = [calls, {field.ValueChangedFcn, ok.ButtonPushedFcn}];
            delete(bar);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-case-bar"));
            testCase.verifyEmpty(findall(fig, "Type", "uicontextmenu"));
            testCase.Said = strings(1, 0);
            testCase.Chosen = {};
            for k = 1:numel(calls)
                calls{k}([], []);
            end
            testCase.verifyEmpty(testCase.Chosen);
            testCase.verifyEmpty(testCase.Said);
        end

        function aChoiceThatDeletesTheBarRaisesNothing(testCase)
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            host = uigridlayout(fig, [1 1]);
            holder = containers.Map();
            holder("bar") = phasecont.app.CaseBar(host, @() testCase.Present, ...
                @(v) delete(holder("bar")), @(t) testCase.say(t));
            testCase.add(fig, struct("a", 1));
            testCase.Said = strings(1, 0);
            press(fig, 1);
            testCase.verifyEmpty(testCase.Said);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-case-bar"));
        end

        function theMenusGoWithTheHost(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            testCase.add(fig, struct("a", 2));
            delete(bar.Panel.Parent);
            testCase.verifyEmpty(findall(fig, "Type", "uicontextmenu"));
            delete(bar);
            testCase.verifyEmpty(findall(fig, "Type", "uicontextmenu"));
        end

        function textThatIsNotARealNumberIsRefused(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            before = bar.cases();
            for text = ["1i" "1+2i" "1,5"]
                testCase.verifyError(@() bar.setCases(struct("Name", "x", ...
                    "Values", struct("a", text))), "phasecont:app:badOption", text);
            end
            testCase.verifyEqual(bar.cases(), before);
        end

        function aMissingNameIsNumbered(testCase)
            bar = testCase.makeBar();
            bar.setCases(struct("Name", string(missing), "Values", struct("a", 1)));
            testCase.verifyEqual(names(bar), "Case 1");
            other = testCase.makeBar();
            other.setCases(jsondecode(jsonencode(bar.cases())));
            testCase.verifyEqual(other.cases(), bar.cases());
        end

        function replaceWithNoParametersKeepsTheValues(testCase)
            [bar, fig] = testCase.makeBar();
            testCase.add(fig, struct("a", 1));
            before = bar.cases();
            testCase.Present = struct();
            menu(fig, 1, "Replace with present values");
            testCase.verifyEqual(bar.cases(), before);
            testCase.verifySubstring(testCase.Said(end), "no parameters");
        end

        function aWideNameStaysInsideTheBar(testCase)
            [bar, fig] = testCase.makeBar(480, 60);
            wide = [string(repmat('W', 1, 12)), string(repmat('M', 1, 10)) + " = 1", ...
                strjoin(repmat("long name", 1, 15))];
            wide = [wide(1), "OMEGA = 100000, MU = 2", wide(2:end)];
            bar.setCases(struct("Name", cellstr(wide), "Values", struct("a", 1)));
            settle();
            bar.relayout();
            settle();
            b = caseButtons(fig);
            for k = 1:numel(b)
                p = getpixelposition(b(k), true);
                testCase.verifyLessThanOrEqual(p(1) + p(3), 481, wide(k));
            end
            % The whole name of a button that is cut short is in its tooltip.
            testCase.verifySubstring(strjoin(string(b(4).Tooltip), newline), wide(4));
        end

        function aNewCaseIsScrolledIntoView(testCase)
            [bar, fig] = testCase.makeBar(480, 60);
            bar.setCases(struct("Name", cellstr("a = " + (1:30)), ...
                "Values", struct("a", 1)));
            settle();
            fixtures.waitForPlaced(findall(fig, "Tag", "pc-case-add"));
            outer = findall(fig, "Tag", "pc-case-rows");
            testCase.assertGreaterThan(numel(outer.RowHeight), 2);
            testCase.add(fig, struct("a", 77));
            settle();
            % A slow view reports the scrolled place late.
            clock = tic;
            while outer.ScrollableViewportLocation(2) >= 1 && toc(clock) < 60
                pause(0.1);
                drawnow
            end
            where = outer.ScrollableViewportLocation;
            testCase.verifyLessThan(where(2), 1, "scrolled down");
        end

        function manyCasesWrapInRows(testCase)
            [bar, fig] = testCase.makeBar(480, 30);
            heights = [];
            bar.HeightChangedFcn = @(h) note(h);
            for k = 1:12
                testCase.add(fig, struct("alpha", 100.125 + k, "beta", -k/7));
            end
            settle();
            bar.relayout();
            settle();
            testCase.verifyEqual(bar.Height, 56);
            testCase.verifyEqual(heights, 56, "told once, when the second row came");
            outer = findall(fig, "Tag", "pc-case-rows");
            testCase.verifyGreaterThan(numel(outer.RowHeight), 2);
            testCase.verifyTrue(all(cellfun(@(h) isequal(h, 26), outer.RowHeight)));
            testCase.verifyEqual(string(outer.Scrollable), "on");
            b = [findall(fig, "Tag", "pc-case-add"); findall(fig, "Tag", "pc-case")];
            for k = 1:numel(b)
                p = getpixelposition(b(k), true);
                testCase.verifyLessThanOrEqual(p(1) + p(3), 481, string(b(k).Text));
            end
            % A wider window takes more cases in a row.
            narrow = numel(outer.RowHeight);
            fig.Position(3) = 830;
            % A slow hidden window takes the new width late, or reports the
            % old one again.
            clock = tic;
            while true
                settle();
                bar.relayout();
                if numel(outer.RowHeight) < narrow || toc(clock) >= 90
                    break
                end
                if fig.Position(3) ~= 830
                    fig.Position(3) = 830;
                end
            end
            testCase.verifyLessThan(numel(outer.RowHeight), narrow);

            function note(h)
                heights(end+1) = h;
            end
        end
    end

    methods (Access = private)
        function verifyRoundTrip(testCase, bar, name, values)
            s = bar.cases();
            text = jsonencode(s);
            [other, fig] = testCase.makeBar();
            other.setCases(jsondecode(text));
            testCase.verifyEqual(other.cases(), s);
            testCase.verifyEqual(s(1).Name, name);
            testCase.Chosen = {};
            press(fig, 1);
            testCase.assertNumElements(testCase.Chosen, 1);
            got = testCase.Chosen{1};
            testCase.verifyEqual(fieldnames(got), fieldnames(values));
            for n = string(fieldnames(values)).'
                testCase.verifyEqual(typecast(got.(n), "uint64"), ...
                    typecast(values.(n), "uint64"), n);
            end
        end
    end
end

function h = caseButtons(fig)
% The case buttons in the order of the cases.
h = findall(fig, "Tag", "pc-case");
[~, order] = sort(arrayfun(@(b) b.UserData, h));
h = reshape(h(order), 1, []);
end

function press(fig, k)
b = caseButtons(fig);
% A click turns a state button over and then calls it.
b(k).Value = ~b(k).Value;
b(k).ValueChangedFcn(b(k), []);
end

function menu(fig, k, item)
b = caseButtons(fig);
m = findall(b(k).ContextMenu, "Type", "uimenu", "Text", item);
m.MenuSelectedFcn(m, []);
end

function n = names(bar)
s = bar.cases();
n = reshape([s.Name], 1, []);
end

function v = current(fig)
b = caseButtons(fig);
v = [b.Value];
end

function settle()
for k = 1:4
    pause(0.25);
    drawnow
end
end

function v = noValues()
v = struct();
error("phasecont:app:test", "no values here");
end
