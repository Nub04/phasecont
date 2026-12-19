classdef LatexStudioTest < matlab.unittest.TestCase
    % Tests phasecont.app.LatexStudio through its methods, with the figure
    % hidden.
    %   - Editing, Digits, saving and opening need no binary.
    %   - Insert figure and Insert table need the pckern gateway and are
    %     filtered when it has not been built.
    %   - Compile needs latexmk and is filtered when it is not installed.
    % The Branch menu and the toolbar callbacks are not driven here, since
    % they need a clicked window.

    properties
        HasGateway (1,1) logical = false
        HasLatexmk (1,1) logical = false
        Dir
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            bin = fixtures.binFolder(root);
            if isfile(fullfile(bin, "pckern." + mexext))
                testCase.applyFixture( ...
                    matlab.unittest.fixtures.PathFixture(char(bin)));
                testCase.HasGateway = true;
            end
            [status, ~] = system("latexmk -norc -v");
            testCase.HasLatexmk = status == 0;
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods (Test)
        % ---- editing ------------------------------------------------------

        function startsWithAnArticle(testCase)
            app = testCase.makeApp();
            testCase.verifySubstring(app.Source, "\usepackage{pgfplots}");
            testCase.verifySubstring(app.Source, "\usepackage{booktabs}");
            testCase.verifySubstring(app.Source, "\begin{document}");
            testCase.verifyTrue(endsWith(app.Source, "\end{document}"));
            testCase.verifyEqual(app.File, "");
        end

        function setSourceKeepsLines(testCase)
            app = testCase.makeApp();
            app.setSource(["first"; "second"]);
            testCase.verifyEqual(app.Source, "first" + newline + "second");
            app.setSource("one" + newline + "two" + newline + "three");
            testCase.verifyEqual(app.Source, "one" + newline + "two" + newline + "three");
        end

        function newDocumentResetsText(testCase)
            app = testCase.makeApp();
            app.setSource("something else");
            app.newDocument();
            testCase.verifySubstring(app.Source, "\documentclass{article}");
        end

        function saveAndOpenRoundTrip(testCase)
            app = testCase.makeApp();
            text = "\documentclass{article}" + newline + "caf" + char(233) + newline + "\end{document}";
            app.setSource(text);
            file = string(fullfile(testCase.Dir, "round.tex"));
            app.saveFile(file);
            testCase.verifyEqual(app.File, file);
            app.setSource("replaced");
            app.openFile(file);
            testCase.verifyEqual(app.Source, text);
            testCase.verifyEqual(app.File, file);
        end

        function emojiFileKeepsItsBytesThroughOpenAndSave(testCase)
            % U+1F600 is the UTF-8 bytes F0 9F 98 80 and the code units
            % 55357 56832; fileread turned it into the code unit 26.
            emoji = uint8([240 159 152 128]);
            bytes = [uint8(char("% smile ")), emoji, uint8(char(newline)), uint8(char("\end{document}")), uint8(char(newline))];
            src = fullfile(testCase.Dir, "emoji.tex");
            fid = fopen(src, "w");
            fwrite(fid, bytes, "uint8");
            fclose(fid);
            app = testCase.makeApp();
            app.openFile(src);
            units = double(char(app.Source));
            at = strfind(units, [55357 56832]);
            testCase.verifyNotEmpty(at);
            testCase.verifyEmpty(find(units == 26, 1));
            out = fullfile(testCase.Dir, "emoji_out.tex");
            app.saveFile(out);
            fid = fopen(out, "r");
            back = fread(fid, Inf, "*uint8")';
            fclose(fid);
            testCase.verifyEqual(back, bytes);
        end

        function bomFileKeepsItsBytesThroughOpenAndSave(testCase)
            % 1.0.0 read the file with fileread and kept a leading byte order
            % mark (bytes EF BB BF); the bytes must be the same after save.
            bytes = [uint8([239 187 191]), uint8(char("\end{document}")), uint8(char(newline))];
            src = fullfile(testCase.Dir, "bom.tex");
            fid = fopen(src, "w");
            fwrite(fid, bytes, "uint8");
            fclose(fid);
            app = testCase.makeApp();
            app.openFile(src);
            out = fullfile(testCase.Dir, "bom_out.tex");
            app.saveFile(out);
            fid = fopen(out, "r");
            back = fread(fid, Inf, "*uint8")';
            fclose(fid);
            testCase.verifyEqual(back, bytes);
        end

        function openMissingFileFails(testCase)
            app = testCase.makeApp();
            testCase.verifyError( ...
                @() app.openFile(fullfile(testCase.Dir, "absent.tex")), ...
                "phasecont:app:openFailed");
        end

        function saveToBadFolderFails(testCase)
            app = testCase.makeApp();
            testCase.verifyError( ...
                @() app.saveFile(fullfile(testCase.Dir, "no", "such", "a.tex")), ...
                "phasecont:app:saveFailed");
        end

        function openerMustBeAHandle(testCase)
            testCase.verifyError( ...
                @() phasecont.app.LatexStudio(Visible = "off", Opener = 3), ...
                "phasecont:app:badOpener");
        end

        % ---- digits and insert --------------------------------------------

        function digitsHasNoDefault(testCase)
            app = testCase.makeApp();
            testCase.verifyTrue(isnan(app.Digits));
            app.setDigits(6);
            testCase.verifyEqual(app.Digits, 6);
        end

        function digitsNaNIsATypedError(testCase)
            % NaN used to raise MATLAB:string:CannotConvertMissingElementToChar
            % (app DEF-3). The field keeps its last value.
            app = testCase.makeApp();
            app.setDigits(6);
            testCase.verifyError(@() app.setDigits(NaN), "phasecont:latex:badDigits");
            testCase.verifyEqual(app.Digits, 6);
        end

        function digitsRangeIsCheckedAtInsert(testCase)
            testCase.assumeGateway();
            app = testCase.makeApp();
            app.setDigits(0);
            testCase.verifyEqual(app.Digits, 0);
            testCase.verifyError(@() app.insertTable(testCase.epBranch()), ...
                "phasecont:latex:badDigits");
            app.setDigits(18);
            testCase.verifyEqual(app.Digits, 18);
            testCase.verifyError(@() app.insertTable(testCase.epBranch()), ...
                "phasecont:latex:badDigits");
        end

        function insertNeedsDigits(testCase)
            app = testCase.makeApp();
            before = app.Source;
            testCase.verifyError(@() app.insertFigure(testCase.epBranch()), ...
                "phasecont:latex:missingDigits");
            testCase.verifyError(@() app.insertTable(testCase.epBranch()), ...
                "phasecont:latex:missingDigits");
            testCase.verifyEqual(app.Source, before);
        end

        function insertFigureGoesBeforeEnd(testCase)
            testCase.assumeGateway();
            app = testCase.makeApp();
            app.setDigits(6);
            app.insertFigure(testCase.epBranch(), Title = "Branch");
            src = app.Source;
            testCase.verifySubstring(src, "\begin{axis}");
            testCase.verifySubstring(src, "\addplot");
            testCase.verifyTrue(endsWith(src, "\end{document}"));
            testCase.verifyLessThan(strfind(src, "\begin{tikzpicture}"), ...
                strfind(src, "\end{document}"));
            testCase.verifyEqual(count(src, "\end{document}"), 1);
        end

        function insertTableGoesBeforeEnd(testCase)
            testCase.assumeGateway();
            app = testCase.makeApp();
            app.setDigits(4);
            app.insertTable(testCase.epBranch());
            src = app.Source;
            testCase.verifySubstring(src, "\toprule");
            testCase.verifySubstring(src, "LP1");
            testCase.verifyTrue(endsWith(src, "\end{document}"));
        end

        function insertWithoutEndDocumentAppends(testCase)
            testCase.assumeGateway();
            app = testCase.makeApp();
            app.setSource("before");
            app.setDigits(4);
            app.insertTable(testCase.epBranch());
            testCase.verifyTrue(startsWith(app.Source, "before"));
            testCase.verifySubstring(app.Source, "\toprule");
            testCase.verifyTrue(contains(app.Source, "\bottomrule"));
        end

        function insertTakesTheLastEndDocument(testCase)
            testCase.assumeGateway();
            app = testCase.makeApp();
            app.setSource(["\begin{document}"; "\end{document}"; "% notes"; "\end{document}"]);
            app.setDigits(4);
            app.insertTable(testCase.epBranch());
            src = app.Source;
            ends = strfind(src, "\end{document}");
            testCase.verifyEqual(numel(ends), 2);
            testCase.verifyGreaterThan(strfind(src, "\toprule"), ends(1));
            testCase.verifyLessThan(strfind(src, "\toprule"), ends(2));
        end

        % ---- compile ------------------------------------------------------

        function compileNeedsText(testCase)
            app = testCase.makeApp();
            app.setSource("");
            testCase.verifyError(@() app.compile(), "phasecont:app:empty");
        end

        function missingLatexmkRaises(testCase)
            app = phasecont.app.LatexStudio(Visible = "off", ...
                Executable = "phasecont-no-such-latexmk");
            testCase.addTeardown(@() delete(app));
            testCase.verifyError(@() app.compile(), "phasecont:latex:engineNotFound");
        end

        function timeoutMustBePositive(testCase)
            testCase.verifyError(@() phasecont.app.LatexStudio( ...
                Visible = "off", Timeout = 0), ?MException);
        end

        function compileShowsATimeout(testCase)
            testCase.assumeLatexmk();
            testCase.assumeTrue(fixtures.canBoundLatexmk(), ...
                "Java cannot start latexmk, so no time limit can be enforced");
            app = phasecont.app.LatexStudio(Visible = "off", Timeout = 3);
            testCase.addTeardown(@() delete(app));
            app.setSource(["\documentclass{article}"; "\begin{document}"; ...
                "\def\a{\a}\a"; "\end{document}"]);
            r = app.compile();
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyFalse(r.Ok);
            testCase.verifySubstring(app.Status, "stopped after 3 s");
            testCase.verifyError(@() app.openPdf(), "phasecont:app:noPdf");
        end

        % ---- build folders of the studio ----------------------------------

        function secondCompileRemovesTheFirstFolder(testCase)
            stub = testCase.stubLatexmk();
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            testCase.addTeardown(@() delete(app));
            app.setSource("x");
            r1 = app.compile();
            testCase.addTeardown(@() removeIfThere(r1.Folder));
            testCase.verifyTrue(r1.Ok);
            testCase.verifyTrue(isfile(r1.Pdf));
            r2 = app.compile();
            testCase.addTeardown(@() removeIfThere(r2.Folder));
            testCase.verifyTrue(r2.Ok);
            testCase.verifyNotEqual(r1.Folder, r2.Folder);
            testCase.verifyFalse(isfolder(r1.Folder));
            testCase.verifyTrue(isfolder(r2.Folder));
            testCase.verifyTrue(isfile(r2.Pdf));
            testCase.verifyTrue(isfile(app.Result.Pdf));
        end

        function deleteRemovesTheLastFolder(testCase)
            stub = testCase.stubLatexmk();
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            app.setSource("x");
            r = app.compile();
            testCase.addTeardown(@() removeIfThere(r.Folder));
            testCase.verifyTrue(isfolder(r.Folder));
            delete(app);
            testCase.verifyFalse(isfolder(r.Folder));
        end

        function failedCompileKeepsItsFolder(testCase)
            % A run without a PDF keeps its folder, whose log the window shows.
            stub = testCase.stubLatexmk();
            fclose(fopen(stub + ".fail", "w"));
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            testCase.addTeardown(@() delete(app));
            app.setSource("x");
            r = app.compile();
            testCase.addTeardown(@() removeIfThere(r.Folder));
            testCase.verifyFalse(r.Ok);
            testCase.verifyTrue(isfolder(r.Folder));
        end

        function failedFolderGoesAfterTheNextSuccess(testCase)
            stub = testCase.stubLatexmk();
            fclose(fopen(stub + ".fail", "w"));
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            testCase.addTeardown(@() delete(app));
            app.setSource("x");
            r1 = app.compile();
            testCase.addTeardown(@() removeIfThere(r1.Folder));
            delete(stub + ".fail");
            r2 = app.compile();
            testCase.addTeardown(@() removeIfThere(r2.Folder));
            testCase.verifyTrue(r2.Ok);
            testCase.verifyFalse(isfolder(r1.Folder));
            testCase.verifyTrue(isfolder(r2.Folder));
        end

        function onlyOwnFoldersUnderTempdirMayGo(testCase)
            keep = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            outside = fullfile(keep.Folder, "userdata");
            mkdir(outside);
            fclose(fopen(fullfile(outside, "main.tex"), "w"));
            may = @phasecont.app.LatexStudio.mayRemove;
            testCase.verifyFalse(may(string(outside)));
            testCase.verifyFalse(may(string(tempdir)));
            testCase.verifyFalse(may(string(fullfile(tempdir, "..", "x"))));
            testCase.verifyFalse(may(""));
            % a folder directly under tempdir that the studio did not make
            % has no main.tex, so it stays too
            other = string(tempname(tempdir));
            mkdir(other);
            testCase.addTeardown(@() removeIfThere(other));
            testCase.verifyFalse(may(other));
            fclose(fopen(fullfile(other, "main.tex"), "w"));
            testCase.verifyTrue(may(other));
            testCase.verifyTrue(isfolder(outside));
            % a real folder reached through ".." has no parent equal to
            % tempdir as text, so the parent rule refuses it
            via = string(tempname(tempdir));
            mkdir(via);
            testCase.addTeardown(@() removeIfThere(via));
            [~, viaName] = fileparts(char(via));
            fclose(fopen(fullfile(via, "main.tex"), "w"));
            viaPath = fullfile(tempdir, viaName, "..", viaName);
            testCase.verifyTrue(isfolder(viaPath));
            testCase.verifyFalse(may(string(viaPath)));
            % a folder one level deeper than tempdir, with main.tex
            nested = fullfile(via, "b");
            mkdir(nested);
            fclose(fopen(fullfile(nested, "main.tex"), "w"));
            testCase.verifyFalse(may(string(nested)));
        end

        function dotDotPartIsRefusedEvenWhenParentMatches(testCase)
            % Shadow tempdir with a value that itself holds "..", so the
            % text of the parent equals it and only the "." / ".." rule
            % can refuse the folder.
            keep = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            root = keep.Folder;
            mkdir(fullfile(root, "x"));
            mkdir(fullfile(root, "t", "made"));
            fclose(fopen(fullfile(root, "t", "made", "main.tex"), "w"));
            shadow = fullfile(root, "shadow");
            mkdir(shadow);
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(shadow));
            may = @phasecont.app.LatexStudio.mayRemove;
            % control: a plain tempdir value accepts the folder
            writeTempdir(shadow, fullfile(root, "t"));
            rehash
            testCase.assertEqual(string(tempdir), string(fullfile(root, "t")), ...
                "the shadow tempdir is not in use");
            testCase.verifyTrue(may(string(fullfile(root, "t", "made"))));
            % same folder, named through ".." in both tempdir and the path
            fake = fullfile(root, "x", "..", "t");
            writeTempdir(shadow, fake);
            rehash
            testCase.assertEqual(string(tempdir), string(fake), ...
                "the shadow tempdir is not in use");
            via = string(fullfile(fake, "made"));
            testCase.verifyTrue(isfolder(via));
            testCase.verifyFalse(may(via));
        end

        function noPdfBeforeCompile(testCase)
            app = testCase.makeApp();
            testCase.verifyError(@() app.openPdf(), "phasecont:app:noPdf");
        end

        function noErrorsBeforeCompile(testCase)
            app = testCase.makeApp();
            testCase.verifyError(@() app.selectError(1), "phasecont:app:noSuchError");
        end

        function compileMakesAPdf(testCase)
            testCase.assumeLatexmk();
            rec = containers.Map();
            app = testCase.makeApp(Opener = @(p) record(rec, p));
            app.setSource(["\documentclass{article}"; "\begin{document}"; ...
                "Hello"; "\end{document}"]);
            r = app.compile();
            testCase.verifyTrue(r.Ok);
            testCase.verifyTrue(isfile(r.Pdf));
            testCase.verifyEqual(app.Result.Pdf, r.Pdf);
            testCase.verifySubstring(app.Status, "Compiled");
            app.openPdf();
            testCase.verifyEqual(string(rec("path")), r.Pdf);
        end

        function compileShowsTheErrorLine(testCase)
            testCase.assumeLatexmk();
            app = testCase.makeApp();
            app.setSource(["\documentclass{article}"; "\begin{document}"; ...
                "\phasecontBadCommand"; "\end{document}"]);
            r = app.compile();
            testCase.verifyFalse(r.Ok);
            testCase.verifyGreaterThanOrEqual(numel(r.Errors), 1);
            testCase.verifyEqual(r.Errors(1).Line, 3);
            lines = app.selectError(1);
            marked = lines(startsWith(lines, ">"));
            testCase.verifyEqual(numel(marked), 1);
            testCase.verifySubstring(marked, "\phasecontBadCommand");
            testCase.verifySubstring(app.Status, "failed");
            testCase.verifyError(@() app.openPdf(), "phasecont:app:noPdf");
        end

        function insertedFigureAndTableCompile(testCase)
            testCase.assumeGateway();
            testCase.assumeLatexmk();
            app = testCase.makeApp();
            app.setDigits(6);
            app.insertFigure(testCase.epBranch());
            app.insertTable(testCase.epBranch());
            r = app.compile();
            testCase.verifyTrue(r.Ok, r.Log);
            testCase.verifyTrue(isfile(r.Pdf));
        end
    end

    methods (Access = private)
        function app = makeApp(testCase, options)
            arguments
                testCase
                options.Opener = []
            end
            app = phasecont.app.LatexStudio(Visible = "off", Opener = options.Opener);
            testCase.addTeardown(@() delete(app));
        end

        function stub = stubLatexmk(testCase)
            % Stands in for latexmk: it writes out/main.pdf unless a file named
            % like the stub plus ".fail" exists. The -v probe writes nothing.
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            if ispc
                stub = string(fullfile(tmp.Folder, "pcstublatexmk.bat"));
                body = ["@echo off"; "if not ""%1""==""-pdf"" exit /b 0"; ...
                    "if exist """ + stub + ".fail"" exit /b 1"; ...
                    "mkdir out"; "echo x> out\main.pdf"; "exit /b 0"];
            else
                stub = string(fullfile(tmp.Folder, "pcstublatexmk"));
                body = ["#!/bin/sh"; "[ ""$1"" = -pdf ] || exit 0"; ...
                    "[ -e " + stub + ".fail ] && exit 1"; ...
                    "mkdir out"; "echo x > out/main.pdf"; "exit 0"];
            end
            fid = fopen(stub, "w");
            fprintf(fid, "%s\n", body);
            fclose(fid);
            if ~ispc
                fileattrib(char(stub), "+x");
            end
        end

        function assumeGateway(testCase)
            testCase.assumeTrue(testCase.HasGateway, ...
                "pckern has not been built (run buildtool mex)");
        end

        function assumeLatexmk(testCase)
            testCase.assumeTrue(testCase.HasLatexmk, "latexmk is not installed");
        end

        function br = epBranch(~)
            p = @(label, a, u) phasecont.Point(U = u, P = [0; a], Label = label);
            sp = [p("LP", 5, [1; 2]); p("H", 6, [3; 4]); p("XYZ", 7, [5; 6])];
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 2, ...
                "Alpha", [5; 6; 7], "U", [1 2; 3 4; 5 6], ...
                "Stable", [true; true; true], "Specials", sp));
        end
    end
end

function record(map, path)
% Stands in for the system viewer: remember the path it was given.
map("path") = path;
end

function removeIfThere(folder)
if isfolder(folder)
    rmdir(folder, "s");
end
end

function writeTempdir(folder, value)
% Write a tempdir.m into FOLDER that returns VALUE.
fid = fopen(fullfile(folder, "tempdir.m"), "w");
fprintf(fid, "function d = tempdir()\nd = '%s';\nend\n", value);
fclose(fid);
end
