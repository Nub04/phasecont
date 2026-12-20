classdef StudioTest < matlab.unittest.TestCase
    % Tests the shell of phasecont.app.Studio (the layout, the theme
    % switch, Visible = "off" and delete) and the registration of its
    % launcher in the Apps gallery of the package. The shell needs no
    % engine, so these tests do not load pckern.

    properties
        Root
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(testCase.Root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(testCase.Root, "scripts")));
        end
    end

    methods (TestMethodSetup)
        function makeTemp(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods (Test)
        function hiddenWindowHasEveryPanel(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyEqual(string(app.Figure.Visible), "off");
            testCase.verifyEqual(app.Figure.Name, 'PhaseCont Studio');
            names = phasecont.app.Studio.PanelNames;
            testCase.verifyEqual(sort(string(fieldnames(app.Panels))'), sort(names));
            for n = names
                p = app.Panels.(n);
                testCase.verifyTrue(isvalid(p), n);
                testCase.verifyEqual(string(p.Title), n, "title of " + n);
            end
            % The panels the owner asked for are present, and Ensemble and
            % Fit sit next to Run.
            testCase.verifyTrue(all(ismember(["Ensemble" "Fit" "Run" "Diagram" "Plane"], names)));
            testCase.verifyEqual(string(app.Panels.Run.Parent.Tag), "pc-run-tabs");
            testCase.verifyEqual(string(app.Panels.Fit.Parent.Tag), "pc-run-tabs");
        end

        function modelPanelHasThreeTabs(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            tabs = findobj(app.Figure, "Tag", "pc-model-tabs");
            testCase.verifyEqual(string({tabs.Children.Title}), ["Equations" "Table" "Source"]);
            plane = findobj(app.Figure, "Tag", "pc-plane-tabs");
            testCase.verifyEqual(string({plane.Children.Title}), ["2D" "3D"]);
        end

        function planeAndDiagramHaveAxes(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            axes = findobj(app.Figure, "Type", "axes");
            testCase.verifyEqual(numel(axes), 3);
            testCase.verifyTrue(all(arrayfun(@(a) isa(a, "matlab.ui.control.UIAxes"), axes)));
        end

        function themeSwitchSetsTheFigureTheme(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            box = findobj(app.Figure, "Tag", "pc-theme");
            app.setTheme("dark");
            testCase.verifyEqual(app.Theme, "dark");
            testCase.verifyEqual(app.ActiveTheme, "dark");
            testCase.verifyEqual(string(app.Figure.Theme.BaseColorStyle), "dark");
            testCase.verifyEqual(string(box.Value), "Dark");
            app.setTheme("light");
            testCase.verifyEqual(app.ActiveTheme, "light");
            testCase.verifyEqual(string(box.Value), "Light");
        end

        function autoThemeReturnsTheOpeningTheme(testCase)
            % The theme at opening is what MATLAB chose; "auto" restores it.
            probe = uifigure(Visible = "off");
            opening = string(probe.Theme.BaseColorStyle);
            delete(probe);
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyEqual(app.Theme, "auto");
            testCase.verifyEqual(app.ActiveTheme, opening);
            other = setdiff(["light" "dark"], opening);
            app.setTheme(other);
            testCase.verifyEqual(app.ActiveTheme, other);
            app.setTheme("auto");
            testCase.verifyEqual(app.ActiveTheme, opening);
            testCase.verifyEqual(app.Theme, "auto");
        end

        function themeBoxCallbackChangesTheme(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            box = findobj(app.Figure, "Tag", "pc-theme");
            box.Value = "Dark";
            box.ValueChangedFcn(box, struct());
            testCase.verifyEqual(app.Theme, "dark");
            testCase.verifyEqual(app.ActiveTheme, "dark");
        end

        function themeOptionAtOpening(testCase)
            app = phasecont.app.Studio(Visible = "off", Theme = "dark");
            testCase.addTeardown(@() delete(app));
            testCase.verifyEqual(app.ActiveTheme, "dark");
            testCase.verifyError(@() phasecont.app.Studio(Visible = "off", Theme = "blue"), ...
                "MATLAB:validators:mustBeMember");
        end

        function badThemeIsRefused(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyError(@() app.setTheme("blue"), "MATLAB:validators:mustBeMember");
            testCase.verifyEqual(app.Theme, "auto");
        end

        function statusLineShowsTheText(testCase)
            app = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.setStatus("hello");
            label = findobj(app.Figure, "Tag", "pc-status");
            testCase.verifyEqual(string(label.Text), "hello");
            testCase.verifyEqual(app.Status, "hello");
        end

        function deleteFreesTheFigure(testCase)
            before = numel(findall(groot, "Type", "figure"));
            timersBefore = numel(timerfindall);
            app = phasecont.app.Studio(Visible = "off");
            fig = app.Figure;
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before + 1);
            delete(app);
            testCase.verifyFalse(isvalid(app));
            testCase.verifyFalse(isvalid(fig));
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
            testCase.verifyEqual(numel(timerfindall), timersBefore);
            testCase.verifyEmpty(findall(groot, "Tag", "pc-studio"));
        end

        function closingTheWindowDeletesTheApp(testCase)
            app = phasecont.app.Studio(Visible = "off");
            fig = app.Figure;
            fig.CloseRequestFcn(fig, struct());
            testCase.verifyFalse(isvalid(app));
            testCase.verifyFalse(isvalid(fig));
        end

        function deleteTwiceAndUseAfterClose(testCase)
            app = phasecont.app.Studio(Visible = "off");
            app.delete();
            testCase.verifyWarningFree(@() app.delete());
            app2 = phasecont.app.Studio(Visible = "off");
            fig = app2.Figure;
            delete(fig);   % the figure goes first, as when MATLAB closes it
            testCase.verifyError(@() app2.setTheme("dark"), "phasecont:app:closed");
            testCase.verifyEqual(app2.ActiveTheme, "");
            delete(app2);
        end

        function manyWindowsAreIndependent(testCase)
            a = phasecont.app.Studio(Visible = "off");
            b = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.addTeardown(@() delete(a));
            a.setTheme("dark");
            b.setTheme("light");
            testCase.verifyEqual(a.ActiveTheme, "dark");
            testCase.verifyEqual(b.ActiveTheme, "light");
            delete(a);
            testCase.verifyTrue(isvalid(b.Figure));
        end

        function launcherOpensTheStudioWindow(testCase)
            before = findall(groot, "Type", "figure");
            PhaseContStudio;
            opened = setdiff(findall(groot, "Tag", "pc-studio"), before);
            testCase.addTeardown(@() delete(opened(isvalid(opened))));
            testCase.verifyEqual(numel(opened), 1);
            testCase.verifyEqual(opened.Name, 'PhaseCont Studio');
            opened.CloseRequestFcn(opened, struct());
            testCase.verifyFalse(isvalid(opened));
        end

        function launcherIsOneShortFile(testCase)
            lines = readlines(fullfile(testCase.Root, "toolbox", "PhaseContStudio.m"));
            code = lines(~startsWith(strtrim(lines), "%") & strlength(strtrim(lines)) > 0);
            testCase.verifyEqual(code, ["function PhaseContStudio"; "phasecont.app.Studio;"; "end"]);
        end

        function packageRegistersTheLauncherInTheAppsGallery(testCase)
            bin = fullfile(testCase.Temp, "bin");
            mkdir(fullfile(bin, "win64"));
            for name = ["pckern.mexw64" "pckern.dll"]
                fid = fopen(fullfile(bin, "win64", name), "w");
                fwrite(fid, uint8(1:50), "uint8");
                fclose(fid);
            end
            lic = fullfile(testCase.Temp, "licenses.txt");
            writelines("made-up license text", lic);
            out = fullfile(testCase.Temp, "out", "Studio-1.1.0.mltbx");
            packageToolbox(Root = testCase.Root, ...
                StageFolder = fullfile(testCase.Temp, "package", "PhaseCont"), ...
                OutputFile = out, Version = "1.1.0", ...
                Identifier = "5b1f7c2e-9d34-4a6b-8e0f-123456789abc", ...
                BinFolder = bin, Platforms = "win64", LicensesFile = lic);
            zipFile = fullfile(testCase.Temp, "copy.zip");
            copyfile(out, zipFile);
            folder = fullfile(testCase.Temp, "unpacked");
            unzip(zipFile, folder);

            % The launcher is a package file and the gallery entry names it.
            testCase.verifyTrue(isfile(fullfile(folder, "fsroot", "PhaseContStudio.m")));
            manifest = fileread(fullfile(folder, "metadata", "filesystemManifest.xml"));
            testCase.verifyTrue(contains(manifest, 'name="/PhaseContStudio.m"'));
            toolset = parseFile(matlab.io.xml.dom.Parser, ...
                fullfile(folder, "fsroot", "DesktopToolset.xml"));
            tools = getElementsByTagName(toolset, "tool");
            testCase.verifyEqual(getLength(tools), 1);
            tool = item(tools, 0);
            testCase.verifyEqual(string(getAttribute(tool, "app_file_path")), "PhaseContStudio.m");
            testCase.verifyEqual(string(getTextContent(item(getElementsByTagName(tool, "callback"), 0))), ...
                "PhaseContStudio");
            parent = item(getElementsByTagName(tool, "parent_tool"), 0);
            testCase.verifyEqual(string(getAttribute(parent, "id")), "my_apps");
            ext = jsondecode(fileread(fullfile(folder, "fsroot", "resources", "extensions.json")));
            gallery = ext.mw.desktop.apps.my_apps.items;
            testCase.verifyEqual(string(gallery.name), "PhaseContStudio");
            testCase.verifyEqual(string(gallery.type), "GalleryItem");
            testCase.verifyEqual(string(gallery.action.callback), "PhaseContStudio");
            % The root of the package is on the MATLAB path, so the
            % callback resolves after installation.
            config = fileread(fullfile(folder, "metadata", "configuration.xml"));
            testCase.verifyTrue(contains(config, "<matlabPath>/</matlabPath>"));
        end
    end
end
