classdef EaseSaveTest < matlab.unittest.TestCase
    % The list "Save picture" of the plane: the plot or the diagram. The
    % file dialog is replaced by the test; the windows are hidden.

    properties (Constant)
        Fold = "par mu=1" + newline + "x'=mu-x^2" + newline + "y'=-y" + newline + ...
            "init x=1,y=0.5" + newline + "done" + newline
    end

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
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p] = open(testCase)
            m = phasecont.Model.fromSource(testCase.Fold);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
            p.addTrajectory(0, 0.5);
        end

        function file = save(testCase, st, what, name)
            % WHAT 1 is the plot, 2 the diagram.
            file = string(fullfile(testCase.Temp, name));
            st.PutFile = @(~, ~, ~) deal(char(name), char(string(testCase.Temp) + filesep));
            testCase.pick(st, what);
        end

        function pick(testCase, st, what)
            b = findobj(st.Figure, "Tag", "pc-save-picture");
            testCase.assertNumElements(b, 1);
            b.Value = what;
            b.ValueChangedFcn(b, struct());
            testCase.verifyEqual(b.Value, 0, "the list says Save picture again");
        end
    end

    methods (Test)
        function thePlaneIsSavedAsPngPdfAndJpg(testCase)
            [st, p] = testCase.open();
            open = numel(findall(groot, "Type", "figure"));
            for name = ["a.png" "a.jpg"]
                file = testCase.save(st, 1, name);
                testCase.assertTrue(isfile(file), name);
                info = imfinfo(file);
                testCase.verifyGreaterThan(info.Width, 300);
                testCase.verifySubstring(p.Status, "Saved the picture of the phase plane to ");
                testCase.verifySubstring(p.Status, char(name));
            end
            file = testCase.save(st, 1, "a.pdf");
            testCase.assertTrue(isfile(file));
            id = fopen(file);
            head = fread(id, 4, "*char").';
            fclose(id);
            testCase.verifyEqual(head, '%PDF');
            % The copy that was exported is closed again.
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), open);
        end

        function theTimeTabIsSavedWhenItIsShown(testCase)
            [st, p] = testCase.open();
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
            file = testCase.save(st, 1, "t.png");
            testCase.assertTrue(isfile(file));
            testCase.verifySubstring(p.Status, "Saved the picture of the time plot to ");
        end

        function aCancelledDialogDoesNothing(testCase)
            [st, p] = testCase.open();
            before = p.Status;
            st.PutFile = @(~, ~, ~) deal(0, 0);
            testCase.pick(st, 1);
            testCase.verifyEqual(p.Status, before);
        end

        function anotherEndingSaysWhatToWrite(testCase)
            [st, p] = testCase.open();
            file = testCase.save(st, 1, "a.txt");
            testCase.verifyFalse(isfile(file));
            testCase.verifySubstring(p.Status, ".png, .pdf or .jpg");
        end

        function theDiagramIsSaved(testCase)
            [st, p] = testCase.open();
            file = testCase.save(st, 2, "d.png");
            testCase.verifyFalse(isfile(file));
            testCase.verifySubstring(p.Status, "no branches yet");
            pt = p.findEquilibrium(1, 0);
            br = phasecont.continuation(p.Model, pt, Free = "mu", Bounds = [-1 2]);
            st.Runner.loadBranches({br});
            file = testCase.save(st, 2, "d.png");
            testCase.assertTrue(isfile(file));
            testCase.verifySubstring(p.Status, "Saved the picture of the diagram to ");
        end
    end
end
