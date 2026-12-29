classdef SessionWriteTest < matlab.unittest.TestCase
    % Writing and reading session files: a failed write keeps the old file,
    % the message names the reason, and a byte order mark is accepted.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function [s, folder] = session(testCase)
            m = phasecont.Model.fromEquations("x' = a + x^2", ...
                Params = struct(a = -1), Init = struct(x = -1));
            testCase.addTeardown(@() delete(m));
            s = phasecont.Session(m, {phasecont.equilibrium(m, -1)});
            folder = string(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
        end

        function verifyOnly(testCase, folder, names)
            d = dir(folder);
            d = d(~[d.isdir]);
            testCase.verifyEqual(sort(string({d.name})), sort(string(names)));
        end
    end

    methods (Test)
        function aFailedWriteKeepsTheOldBytes(testCase)
            [~, folder] = testCase.session();
            file = fullfile(folder, "a.pcsession.json");
            writelines("the old file", file);
            old = readBytes(file);
            short = @(fid, bytes, type) fwrite(fid, bytes(1:end-3), type);
            testCase.verifyError(@() phasecont.internal.sessionCodec.replaceFile( ...
                file, uint8('the new file'), short), "phasecont:session:badFile");
            testCase.verifyEqual(readBytes(file), old);
            testCase.verifyOnly(folder, "a.pcsession.json");
        end

        function aSaveThatCannotTakeTheOldNameKeepsTheOldFile(testCase)
            % Windows does not rename over a file that is open.
            testCase.assumeTrue(ispc);
            [s, folder] = testCase.session();
            file = fullfile(folder, "a.pcsession.json");
            writelines("the old file", file);
            old = readBytes(file);
            fid = fopen(file, "r");
            closer = onCleanup(@() fclose(fid));
            testCase.verifyError(@() save(s, file), "phasecont:session:badFile");
            testCase.verifyEqual(readBytes(file), old);
            testCase.verifyOnly(folder, "a.pcsession.json");
        end

        function aSaveKeepsTheRightsOfTheFile(testCase)
            % A file that only its owner may read stays so. The saved file
            % is a new one, which would get the rights of any new file.
            [s, folder] = testCase.session();
            file = fullfile(folder, "a.pcsession.json");
            save(s, file);
            if ispc
                % Without the rights of the first other account in the list.
                testCase.assumeTrue(usejava("jvm"));
                path = java.io.File(char(file)).toPath();
                options = javaArray('java.nio.file.LinkOption', 0);
                list = @() java.nio.file.Files.getAttribute(path, "acl:acl", options);
                rights = java.util.ArrayList(list());
                owner = java.nio.file.Files.getOwner(path, options);
                k = 0;
                while k < rights.size() && rights.get(k).principal().equals(owner)
                    k = k + 1;
                end
                testCase.assumeLessThan(k, rights.size(), "only the owner has rights");
                rights.remove(rights.get(k));
                java.nio.file.Files.setAttribute(path, "acl:acl", rights, options);
                old = list();
                save(s, file);
                now = list();
                testCase.verifyTrue(old.equals(now), "before: " + string(old.toString()) ...
                    + newline + "after: " + string(now.toString()));
            else
                names = ["GroupRead" "GroupWrite" "OtherRead" "OtherWrite"];
                p = filePermissions(file);
                for name = names
                    p.(name) = false;
                end
                save(s, file);
                p = filePermissions(file);
                testCase.verifyTrue(p.Readable && p.Writable);
                for name = names
                    testCase.verifyFalse(p.(name), name);
                end
            end
            testCase.verifyNumElements(phasecont.Session.load(file).Items, 1);
            testCase.verifyOnly(folder, "a.pcsession.json");
        end

        function aSaveThatMovesKeepsTheRightsOfTheFile(testCase)
            % Where File.Replace cannot be used, movefile gives the name to
            % the new file, which has the rights of any new file. Here the
            % old file goes away while the new one is written, so that
            % movefile is the step that runs.
            testCase.assumeTrue(ispc && usejava("jvm"), "access lists of Windows");
            [~, folder] = testCase.session();
            file = fullfile(folder, "a.txt");
            writelines("old", file);
            path = java.io.File(char(file)).toPath();
            options = javaArray('java.nio.file.LinkOption', 0);
            list = @() java.nio.file.Files.getAttribute(path, "acl:acl", options);
            rights = java.util.ArrayList(list());
            owner = java.nio.file.Files.getOwner(path, options);
            k = 0;
            while k < rights.size() && rights.get(k).principal().equals(owner)
                k = k + 1;
            end
            testCase.assumeLessThan(k, rights.size(), "only the owner has rights");
            rights.remove(rights.get(k));
            java.nio.file.Files.setAttribute(path, "acl:acl", rights, options);
            old = list();
            writer = @(fid, bytes, type) deleteAndWrite(file, fid, bytes, type);
            phasecont.internal.sessionCodec.replaceFile(file, uint8('new'), writer);
            testCase.verifyEqual(readBytes(file), uint8('new'));
            now = list();
            testCase.verifyTrue(old.equals(now), string(now.toString()));
            testCase.verifyOnly(folder, "a.txt");
        end

        function aGoodSaveLeavesOneFile(testCase)
            [s, folder] = testCase.session();
            file = fullfile(folder, "a.pcsession.json");
            save(s, file);
            save(s, file);
            testCase.verifyOnly(folder, "a.pcsession.json");
            testCase.verifyNumElements(phasecont.Session.load(file).Items, 1);
        end

        function extraAppFieldsGoIntoTheOneWrite(testCase)
            [s, folder] = testCase.session();
            one = fullfile(folder, "one.json");
            two = fullfile(folder, "two.json");
            app = struct("T", 3, "direction", "Both");
            s.saveWithApp(one, app);
            save(s, two);
            phasecont.internal.sessionCodec.appendApp(two, app);
            stamp = @(f) regexprep(string(fileread(f)), """created"": ""[^""]*""", "");
            testCase.verifyEqual(stamp(one), stamp(two));
        end
        function theReasonOfAFailedSaveIsNamed(testCase)
            [s, folder] = testCase.session();
            file = fullfile(folder, "ro.pcsession.json");
            writelines("the old file", file);
            fileattrib(file, "-w");
            testCase.addTeardown(@() fileattrib(file, "+w"));
            old = readBytes(file);
            msg = messageOf(@() save(s, file));
            testCase.verifySubstring(msg, "denied");
            testCase.verifyEqual(readBytes(file), old);
            msg = messageOf(@() save(s, fullfile(folder, "no", "a.json")));
            testCase.verifySubstring(msg, "No such file or directory");
            msg = messageOf(@() save(s, folder));
            testCase.verifySubstring(msg, "is a folder");
            testCase.verifyOnly(folder, "ro.pcsession.json");
        end

        function openingAFolderSaysSo(testCase)
            [~, folder] = testCase.session();
            testCase.verifyError(@() phasecont.Session.load(folder), ...
                "phasecont:session:badFile");
            testCase.verifySubstring(messageOf(@() phasecont.Session.load(folder)), ...
                "is a folder");
        end
        function aByteOrderMarkIsAccepted(testCase)
            [s, folder] = testCase.session();
            file = fullfile(folder, "bom.pcsession.json");
            s.saveWithApp(file, struct("T", 7));
            fid = fopen(file, "r");
            bytes = fread(fid, Inf, "*uint8").';
            fclose(fid);
            fid = fopen(file, "w");
            fwrite(fid, [uint8([239 187 191]) bytes], "uint8");
            fclose(fid);
            testCase.verifyNumElements(phasecont.Session.load(file).Items, 1);
            testCase.verifyEqual(phasecont.internal.sessionCodec.readApp(file).T, 7);
            phasecont.internal.sessionCodec.appendApp(file, struct("direction", "Both"));
            app = phasecont.internal.sessionCodec.readApp(file);
            testCase.verifyEqual(app.T, 7);
            testCase.verifyEqual(app.direction, 'Both');
            testCase.verifyNumElements(phasecont.Session.load(file).Items, 1);
        end
    end
end

function bytes = readBytes(file)
fid = fopen(file, "r");
bytes = fread(fid, Inf, "*uint8").';
fclose(fid);
end

function n = deleteAndWrite(file, fid, bytes, type)
% fwrite, after the file that is to be replaced went away.
delete(file);
n = fwrite(fid, bytes, type);
end

function msg = messageOf(f)
msg = "no error";
try
    f();
catch err
    msg = string(err.message);
end
end
