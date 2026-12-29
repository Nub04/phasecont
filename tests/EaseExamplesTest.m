classdef EaseExamplesTest < matlab.unittest.TestCase
    % Tests the menu "Examples and recent" of phasecont.app.Studio and the
    % Open button for model files (docs/SPEC.md, section 8ao). The windows
    % are hidden. No test reads or writes the MATLAB preferences: a test
    % that needs the recent files gives the window a store of its own.

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function st = window(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function [st, held] = windowWithStore(testCase)
            st = testCase.window();
            held = containers.Map("KeyType", "char", "ValueType", "any");
            held("list") = {};
            st.RecentStore = @(varargin) mapStore(held, varargin{:});
        end

        function box = menu(testCase, st)
            box = findobj(st.Figure, "Tag", "pc-tool-examples");
            testCase.assertNumElements(box, 1);
        end

        function pick(testCase, st, data)
            box = testCase.menu(st);
            box.Value = char(data);
            box.ValueChangedFcn(box, struct());
        end

        function file = write(testCase, name, text)
            file = fullfile(testCase.Temp, name);
            fid = fopen(file, "w");
            fprintf(fid, "%s", text);
            fclose(fid);
        end
    end

    methods (Test)
        function aBrokenModelFileOpenedOnTheLatexTabIsSaid(testCase)
            st = testCase.window();
            st.openAsked(testCase.write("good.ode", "u'=-u" + newline + "done" + newline));
            st.show("LaTeX");
            tabs = findobj(st.Figure, "Tag", "pc-view-tabs");
            testCase.assertEqual(string(tabs.SelectedTab.Title), "LaTeX");
            st.openAsked(testCase.write("broken.ode", "u'=-u+" + newline + "done" + newline));
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Workspace");
            testCase.verifySubstring(st.Status, "broken.ode");
            testCase.verifySubstring(st.Status, "editor");
            testCase.verifyEqual(st.Model.Variables, "u");
        end

        function theDiagramStandsBesideThePlaneAt1450(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openExample(1);
            st.Figure.Position = [60 60 1450 850];
            st.applyLayout();
            testCase.verifyEqual(string(st.LayoutMode), "wide");
        end

        function theMenuLeavesTheModelNameWholeAt1100(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openExample(3);
            st.Figure.Position = [60 60 1100 700];
            st.applyLayout();
            label = findobj(st.Figure, "Tag", "pc-model-name");
            menu = findobj(st.Figure, "Tag", "pc-tool-examples");
            % A hidden window places its controls a little later, on a slow
            % computer much later. Until then the label has its default width,
            % 31 pixels.
            clock = tic;
            drawnow;
            name = getpixelposition(label, true);
            while name(3) <= 31 && toc(clock) < 90
                pause(0.1);
                drawnow;
                name = getpixelposition(label, true);
            end
            testCase.assertGreaterThan(name(3), 31, "the window did not lay out");
            box = getpixelposition(menu, true);
            % "Model: rabbits_and_sheep.ode" is about 170 pixels wide.
            testCase.verifyGreaterThanOrEqual(name(3), 200);
            testCase.verifyGreaterThanOrEqual(box(3), 150);
        end

        function theMenuListsTheExamplesThatShip(testCase)
            st = testCase.window();
            box = testCase.menu(st);
            testCase.verifyEqual(string(box.Items{1}), "Examples and recent");
            testCase.verifyEqual(string(box.Items(2:end)), ["van der Pol" "Pitchfork" ...
                "Rabbits and sheep" "Pendulum" "Lorenz" "Logistic map" ...
                "Morris-Lecar" "FitzHugh-Nagumo"]);
            testCase.verifyEqual(string(box.Enable), "on");
            testCase.verifyNotEmpty(box.Tooltip);
        end

        function everyExampleOpensAsItIsWritten(testCase)
            st = testCase.window();
            variables = {["x" "y"], "x", ["x" "y"], ["theta" "omega"], ...
                ["x" "y" "z"], "x", ["v" "w"], ["v" "w"]};
            for k = 1:8
                testCase.pick(st, "example:" + k);
                testCase.assertNotEmpty(st.Model, "example " + k);
                testCase.verifyEqual(st.Model.Variables, variables{k}, "example " + k);
                testCase.verifyEmpty(st.Model.Diagnostics, "example " + k);
                testCase.verifySubstring(st.Status, "Opened the example ", "example " + k);
                testCase.verifyEqual(string(testCase.menu(st).Value), "", "example " + k);
            end
        end

        function theFirstRunOfEveryExampleMoves(testCase)
            % A start on an equilibrium would show a dot and no run.
            st = testCase.window();
            for k = 1:8
                testCase.pick(st, "example:" + k);
                runs = st.Plane.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), st.Plane.Items));
                testCase.assertNotEmpty(runs, "example " + k);
                travelled = max(max(runs{1}.X, [], 1) - min(runs{1}.X, [], 1));
                testCase.verifyGreaterThan(travelled, 0.1, "example " + k);
            end
        end

        function aMapExampleRunsAtOnce(testCase)
            st = testCase.window();
            testCase.pick(st, "example:6");
            testCase.verifyTrue(st.Model.IsMap);
            runs = st.Plane.Items;
            testCase.verifyTrue(any(cellfun(@(c) isa(c, "phasecont.Trajectory"), runs)));
        end

        function aHiddenWindowKeepsNoRecentFiles(testCase)
            st = testCase.window();
            testCase.verifyEmpty(st.recentStore());
            testCase.verifyEmpty(st.recentFiles());
            f = testCase.write("quiet.ode", "x'=-x" + newline + "done" + newline);
            testCase.verifyTrue(st.openAsked(f));
            testCase.verifyEmpty(st.recentFiles());
        end

        function recentFilesAreTheLastEightNewestFirst(testCase)
            [st, held] = testCase.windowWithStore();
            files = strings(1, 10);
            for k = 1:10
                files(k) = testCase.write("m" + k + ".ode", ...
                    "x'=-" + k + "*x" + newline + "done" + newline);
                st.Editor.openAsked(files(k));
            end
            testCase.verifyEqual(string(held("list")).', fliplr(string(dirPath(files(3:10)))));
            st.Editor.openAsked(files(5));
            list = string(held("list"));
            testCase.verifyEqual(numel(list), 8);
            testCase.verifyEqual(list(1), dirPath(files(5)));
            items = string(testCase.menu(st).Items);
            testCase.verifyEqual(items(10), "Recent: m5.ode");
            testCase.verifyEqual(items(end), "Clear the list");
            % An example is in the menu already.
            testCase.pick(st, "example:1");
            testCase.verifyEqual(numel(string(held("list"))), 8);
            testCase.verifyFalse(any(contains(string(held("list")), "van_der_pol")));
        end

        function aRecentFileOpensFromTheMenu(testCase)
            [st, held] = testCase.windowWithStore();
            one = testCase.write("one.ode", "x'=-x" + newline + "done" + newline);
            two = testCase.write("two.ode", "u'=v" + newline + "v'=-u" + newline + "done" + newline);
            st.Editor.openAsked(one);
            st.Editor.openAsked(two);
            testCase.pick(st, "recent:" + dirPath(one));
            testCase.verifyEqual(st.Model.Variables, "x");
            list = string(held("list"));
            testCase.verifyEqual(list(1), dirPath(one));
        end

        function aSessionOpenedByTheButtonIsRemembered(testCase)
            [st, held] = testCase.windowWithStore();
            testCase.pick(st, "example:1");
            file = fullfile(testCase.Temp, "s.json");
            st.saveSession(file);
            testCase.verifyEmpty(string(held("list")));
            testCase.verifyTrue(st.openAsked(file));
            testCase.verifyEqual(string(held("list")), dirPath(file));
        end

        function twoFilesOfOneNameShowTheirFolders(testCase)
            st = testCase.windowWithStore();
            for folder = ["left" "right"]
                mkdir(fullfile(testCase.Temp, folder));
                f = testCase.write(fullfile(folder, "same.ode"), "x'=-x" + newline + "done" + newline);
                st.Editor.openAsked(f);
            end
            items = string(testCase.menu(st).Items);
            testCase.verifyTrue(any(items == "Recent: same.ode (left)"));
            testCase.verifyTrue(any(items == "Recent: same.ode (right)"));
        end

        function aRecentFileThatIsGoneIsTakenOffAndSaid(testCase)
            [st, held] = testCase.windowWithStore();
            f = testCase.write("gone.ode", "x'=-x" + newline + "done" + newline);
            st.Editor.openAsked(f);
            full = dirPath(f);
            delete(f);
            testCase.pick(st, "recent:" + full);
            testCase.verifySubstring(st.Status, "gone.ode is no longer there");
            testCase.verifyEmpty(string(held("list")));
            testCase.verifyFalse(any(startsWith(string(testCase.menu(st).Items), "Recent")));
        end

        function clearTheListEmptiesIt(testCase)
            [st, held] = testCase.windowWithStore();
            f = testCase.write("c.ode", "x'=-x" + newline + "done" + newline);
            st.Editor.openAsked(f);
            testCase.pick(st, "clear");
            testCase.verifyEmpty(string(held("list")));
            testCase.verifySubstring(st.Status, "Cleared the list of recent files.");
            testCase.verifyEqual(numel(testCase.menu(st).Items), 9);
        end

        function theMenuIsOffWhileTheWindowIsBusy(testCase)
            st = testCase.window();
            st.claimBusy("replay");
            testCase.verifyEqual(string(testCase.menu(st).Enable), "off");
            st.releaseBusy("replay");
            testCase.verifyEqual(string(testCase.menu(st).Enable), "on");
        end

        function theOpenButtonOpensAModelFile(testCase)
            st = testCase.window();
            f = testCase.write("open_me.ode", "a'=-a" + newline + "done" + newline);
            testCase.verifyTrue(st.openAsked(char(f)));
            testCase.verifyEqual(st.Model.Variables, "a");
            testCase.verifyNotEmpty(st.Plane);
            button = findobj(st.Figure, "Tag", "pc-tool-open");
            testCase.verifySubstring(string(button.Tooltip), "model file");
        end

        function aWindowWithoutAnEditorOpensAnExampleAndRefusesAModelAtOpen(testCase)
            st = testCase.window("Live", "Plane");
            testCase.pick(st, "example:1");
            testCase.verifyEqual(st.Model.Variables, ["x" "y"]);
            f = testCase.write("other.ode", "a'=-a" + newline + "done" + newline);
            testCase.verifyFalse(st.openAsked(f));
            testCase.verifySubstring(st.Status, "other.ode is not a session file.");
            testCase.verifyEqual(st.Model.Variables, ["x" "y"]);
        end
    end
end

function list = mapStore(held, list)
% A store of recent files that lives in a map, in place of the preferences.
if nargin < 2
    list = held("list");
else
    held("list") = list;
end
end

function p = dirPath(files)
% The full paths as the window keeps them.
p = strings(size(files));
for k = 1:numel(files)
    d = dir(files(k));
    p(k) = fullfile(d.folder, d.name);
end
end
