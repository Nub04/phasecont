classdef FitDataFileTest < matlab.unittest.TestCase
    % A .mat data file of the Fit panel that somebody else made. MATLAB runs
    % code of a .mat file when it loads it, so only the data of the file is
    % loaded.

    properties (Constant)
        Ran = "pcFitDataRan"
    end

    properties
        Folder
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (TestMethodSetup)
        function makeFolder(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Folder = string(f.Folder);
            testCase.forget();
            testCase.addTeardown(@() testCase.forget());
        end
    end

    methods
        function forget(testCase)
            if isappdata(0, testCase.Ran)
                rmappdata(0, testCase.Ran);
            end
        end

        function file = withAFigure(testCase, version)
            % One numeric matrix beside a saved figure whose CreateFcn sets a
            % flag when the figure is built again.
            data = [0 1; 1 2; 2 4];
            g = figure(Visible = "off");
            g.CreateFcn = "setappdata(0, '" + testCase.Ran + "', true)";
            file = testCase.Folder + "/data" + erase(version, "-v") + ".mat";
            save(file, "data", "g", version);
            delete(g);
            drawnow
            testCase.forget();
            testCase.addTeardown(@() close("all", "force"));
        end

        function file = withNames(testCase, names)
            % A 7.3 file with the data, the figure of withAFigure and
            % variables under NAMES.
            data = [0 1; 1 2; 2 4];
            g = figure(Visible = "off");
            g.CreateFcn = "setappdata(0, '" + testCase.Ran + "', true)";
            extra = 1;
            other = 2;
            file = char(testCase.Folder + "/names" + numel(names) + ".mat");
            save(file, "data", "g", "extra", "other", "-v7.3");
            delete(g);
            drawnow
            testCase.forget();
            old = ["extra" "other"];
            fid = H5F.open(file, "H5F_ACC_RDWR", "H5P_DEFAULT");
            for k = 1:numel(names)
                H5L.move(fid, char("/" + old(k)), fid, char("/" + names(k)), ...
                    "H5P_DEFAULT", "H5P_DEFAULT");
            end
            H5F.close(fid);
            testCase.addTeardown(@() close("all", "force"));
        end
    end

    methods (Test)
        function aVersion73FileLoadsOnlyItsData(testCase)
            file = testCase.withAFigure("-v7.3");
            [t, Y] = phasecont.app.FitPanel.readData(file);
            drawnow
            testCase.verifyEqual(t, [0; 1; 2]);
            testCase.verifyEqual(Y, [1; 2; 4]);
            testCase.verifyFalse(isappdata(0, testCase.Ran), ...
                "a variable that is not the data was built");
        end

        function aVersion73FileTakesPlainNumbers(testCase)
            % A sparse matrix and a table, which were taken before, are
            % refused now: FitMatFileTest.
            file = testCase.Folder + "/n.mat";
            note = "text"; flag = true; opts = struct("a", 1); list = {1, 2};
            for data = {single([0 1; 1 2]), int16([0 1; 1 2])}
                d = data{1};
                save(file, "d", "note", "flag", "opts", "list", "-v7.3");
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyEqual(t, [0; 1], class(data{1}));
                testCase.verifyEqual(Y, [1; 2], class(data{1}));
            end
        end

        function aVersion73FileWithoutExactlyOneNumberIsRefused(testCase)
            file = testCase.Folder + "/two.mat";
            a = [0 1]; b = [0 2]; note = "text";
            save(file, "a", "b", "-v7.3");
            testCase.verifyError(@() phasecont.app.FitPanel.readData(file), ...
                "phasecont:app:badOption");
            save(file, "note", "-v7.3");
            testCase.verifyError(@() phasecont.app.FitPanel.readData(file), ...
                "phasecont:app:badOption");
        end

        function anOlderFileIsReadAsBefore(testCase)
            file = testCase.Folder + "/old.mat";
            data = [0 1; 1 2]; note = "text";
            save(file, "data", "note", "-v7");
            [t, Y] = phasecont.app.FitPanel.readData(file);
            testCase.verifyEqual(t, [0; 1]);
            testCase.verifyEqual(Y, [1; 2]);
        end

        function aNameThatLoadTakesForAPatternLoadsNothingElse(testCase)
            % MATLAB gives no variable such a name, but a 7.3 file can hold
            % one, and load takes g* for a pattern and -regexp for an
            % option.
            for odd = {"g*", ["-regexp" ".*"]}
                file = testCase.withNames(odd{1});
                S = phasecont.app.FitPanel.loadData(file);
                drawnow
                testCase.verifyFalse(isappdata(0, testCase.Ran), ...
                    "the figure was built");
                testCase.verifyTrue(isfield(S, "data"));
                testCase.verifyFalse(isfield(S, "g"));
            end
        end

        function aVersion73FileWithNothingInItIsRefused(testCase)
            file = testCase.Folder + "/none.mat";
            nothing = struct();
            save(file, "-struct", "nothing", "-v7.3");
            testCase.verifyError(@() phasecont.app.FitPanel.readData(file), ...
                "phasecont:app:badOption");
        end

        function theHelpAndTheTooltipSayThatAMatFileCanRunCode(testCase)
            sentence = "A .mat file can run code when MATLAB loads it";
            flat = @(s) regexprep(string(s), "\s*\n\s*%?\s*", " ");
            testCase.verifySubstring(flat(help("phasecont.app.FitPanel")), sentence);
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            m = phasecont.Model.fromSource("x'=-x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            phasecont.app.PhasePlane(m, Studio = st, Visible = "off");
            field = findall(st.Figure, "Tag", "pc-fit-data-field");
            testCase.assertNumElements(field, 1);
            testCase.verifySubstring(strjoin(string(field.Tooltip), " "), sentence);
        end
    end
end
