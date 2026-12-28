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

    properties (Constant)
        Bistable = "init x=0.5, y=0.5" + newline + "x'=x-x^3" + newline + ...
            "y'=-y" + newline + "done" + newline
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + ...
            "x'=s*(y-x)" + newline + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
    end

    methods
        function st = pointsStudio(testCase, src)
            % A hidden Studio on a model from source, with the engine loaded.
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(testCase.Root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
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
            testCase.verifyEqual(string({plane.Children.Title}), ["2D" "3D" "Time"]);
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
            % R2026b also writes the gallery entry of the new desktop to
            % resources/extensions.json; the R2025b packager writes only
            % DesktopToolset.xml. Releases are packaged on R2026b
            % (release.yml), so the file is required there.
            extFile = fullfile(folder, "fsroot", "resources", "extensions.json");
            if ~isMATLABReleaseOlderThan("R2026b") || isfile(extFile)
                ext = jsondecode(fileread(extFile));
                gallery = ext.mw.desktop.apps.my_apps.items;
                testCase.verifyEqual(string(gallery.name), "PhaseContStudio");
                testCase.verifyEqual(string(gallery.type), "GalleryItem");
                testCase.verifyEqual(string(gallery.action.callback), "PhaseContStudio");
            end
            % The root of the package is on the MATLAB path, so the
            % callback resolves after installation.
            % R2026b writes the root as <matlabPath>/</matlabPath>; the
            % R2025b packager writes it as an empty <matlabPath></matlabPath>
            % (next to <matlabPath>/examples</matlabPath>), seen in CI run
            % 50747095512. Releases are packaged on R2026b.
            config = fileread(fullfile(folder, "metadata", "configuration.xml"));
            root = contains(config, "<matlabPath>/</matlabPath>");
            if isMATLABReleaseOlderThan("R2026b")
                root = root || contains(config, "<matlabPath></matlabPath>");
            end
            testCase.verifyTrue(root, "configuration.xml as written: " + newline + string(config));
        end

        % ---- Points panel: one search through phasecont.equilibria ----

        function pointsPanelListsEveryPointWithItsType(testCase)
            st = testCase.pointsStudio(testCase.Bistable);
            pp = st.Plane;
            pp.setWindow([-2 2 -2 2]);
            tbl = findobj(st.Panels.Points, "Tag", "pc-auto-table");
            testCase.verifyEqual(size(tbl.Data), [3 3]);
            pts = pp.AutoEquilibria;
            testCase.verifyNumElements(pts, 3);
            for j = 1:3
                testCase.verifyEqual(tbl.Data{j, 1}, pts(j).U(1));
                testCase.verifyEqual(tbl.Data{j, 2}, pts(j).U(2));
                testCase.verifyEqual(string(tbl.Data{j, 3}), pts(j).Type);
            end
            x = sort([tbl.Data{:, 1}]);
            testCase.verifyEqual(x, [-1 0 1], AbsTol = 1e-9);
            % (0, 0) has eigenvalues 1 and -1; (+-1, 0) have -2 and -1.
            types = string(tbl.Data(:, 3));
            at0 = abs([tbl.Data{:, 1}]) < 1e-6;
            testCase.verifyEqual(types(at0), "saddle");
            testCase.verifyTrue(all(startsWith(types(~at0), "stable node")));
        end

        function theSearchIsOnePublicCall(testCase)
            % The plane makes the call phasecont.equilibria(m, Window = ...)
            % that a script makes: 25 per axis in 2D, 9 per axis in 3D, the
            % other variables at the slice, the parameters of the app.
            st = testCase.pointsStudio(testCase.Lorenz);
            pp = st.Plane;
            pp.setZAxis("(none)");
            pp.setWindow([-30 30 -30 30]);
            pp.setSlice("z", 5);
            want = phasecont.equilibria(pp.Model, Window = [-30 30 -30 30], ...
                Variables = ["x" "y"], At = pp.Slice, Grid = 25, Params = pp.Params);
            testCase.verifyTrue(isequaln(pp.AutoEquilibria, want));
            pp.setZAxis("z");
            pp.setZWindow([-5 60]);
            want = phasecont.equilibria(pp.Model, Window = [-30 30; -30 30; -5 60], ...
                Variables = ["x" "y" "z"], At = pp.Slice, Grid = 9, Params = pp.Params);
            testCase.verifyNumElements(want, 3);
            testCase.verifyTrue(isequaln(pp.AutoEquilibria, want));
            testCase.verifyNumElements(findobj(st.Panels.Points, "Tag", "pc-auto-table").Data(:, 1), 3);
        end

        function selectingARowHighlightsThePointAndSeedsTheRun(testCase)
            st = testCase.pointsStudio(testCase.Bistable);
            pp = st.Plane;
            pp.setWindow([-2 2 -2 2]);
            testCase.verifyEqual(pp.SelectedIndex, 0);
            testCase.verifyEmpty(pp.SelectedPoint);
            testCase.verifyEmpty(st.SelectedPoint);
            testCase.verifyEmpty(findobj(pp.Axes, "Tag", "pc-selected-point"));
            tbl = findobj(st.Panels.Points, "Tag", "pc-auto-table");
            % A click on a row of the table is the same as selectPoint.
            tbl.CellSelectionCallback(tbl, struct("Indices", [2 1]));
            testCase.verifyEqual(pp.SelectedIndex, 2);
            testCase.verifySameHandle(pp.SelectedPoint.Model, pp.Model);
            testCase.verifyEqual(pp.SelectedPoint.U, pp.AutoEquilibria(2).U);
            testCase.verifyEqual(st.SelectedPoint.U, pp.AutoEquilibria(2).U);
            h = findobj(pp.Axes, "Tag", "pc-selected-point");
            testCase.verifyNumElements(h, 1);
            testCase.verifyEqual([h.XData h.YData], pp.AutoEquilibria(2).U(:).');
            testCase.verifyEqual(h.Parent, pp.Axes);
            % The ring sits above the other marks.
            testCase.verifyEqual(pp.Axes.Children(1), h);
            % Another row moves it; the status line names the point.
            pp.selectPoint(3);
            h = findobj(pp.Axes, "Tag", "pc-selected-point");
            testCase.verifyNumElements(h, 1);
            testCase.verifyEqual([h.XData h.YData], pp.AutoEquilibria(3).U(:).');
            testCase.verifyTrue(contains(pp.Status, "Point P2"));
            % The ring follows the theme: it is redrawn and stays selected.
            st.setTheme("dark");
            testCase.verifyEqual(pp.SelectedIndex, 3);
            testCase.verifyNumElements(findobj(pp.Axes, "Tag", "pc-selected-point"), 1);
            % Zero clears; a row that is not there is an error.
            pp.selectPoint(0);
            testCase.verifyEqual(pp.SelectedIndex, 0);
            testCase.verifyEmpty(findobj(pp.Axes, "Tag", "pc-selected-point"));
            testCase.verifyError(@() pp.selectPoint(4), "phasecont:app:badPoint");
            testCase.verifyError(@() pp.selectPoint(1.5), "MATLAB:validators:mustBeInteger");
        end

        function aNewSearchClearsTheSelection(testCase)
            st = testCase.pointsStudio(testCase.Bistable);
            pp = st.Plane;
            pp.setWindow([-2 2 -2 2]);
            pp.selectPoint(1);
            pp.setWindow([-2.5 2.5 -2 2]);
            testCase.verifyEqual(pp.SelectedIndex, 0);
            testCase.verifyEmpty(st.SelectedPoint);
            testCase.verifyEmpty(findobj(pp.Axes, "Tag", "pc-selected-point"));
            % With the search off the list is empty and nothing can be picked.
            pp.showEquilibria(false);
            testCase.verifyError(@() pp.selectPoint(1), "phasecont:app:badPoint");
        end

        function selectingAPointIn3DMarksItInThreeDimensions(testCase)
            st = testCase.pointsStudio(testCase.Lorenz);
            pp = st.Plane;
            pp.setWindow([-30 30 -30 30]);
            pp.setZAxis("z");
            pp.setZWindow([-5 60]);
            pp.selectPoint(2);
            h = findobj(pp.Axes, "Tag", "pc-selected-point");
            testCase.verifyNumElements(h, 1);
            testCase.verifyEqual([h.XData h.YData h.ZData], pp.AutoEquilibria(2).U(:).');
        end
    end
end
