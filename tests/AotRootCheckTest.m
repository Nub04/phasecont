classdef AotRootCheckTest < matlab.unittest.TestCase
    % The AOT cache folder holds libraries that MATLAB loads and folders that
    % PhaseCont removes. On Windows a folder that is a junction to another
    % place is refused.

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (TestMethodSetup)
        function moveTheTempFolder(testCase)
            % tempdir is read once, from TMP on Windows.
            testCase.assumeTrue(ispc, "junctions are a thing of Windows");
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(f.Folder);
            old = getenv("TMP");
            testCase.addTeardown(@() AotRootCheckTest.useTemp(old));
            AotRootCheckTest.useTemp(testCase.Temp);
            testCase.assertTrue(startsWith(string(tempdir), testCase.Temp, "IgnoreCase", true));
        end
    end

    methods (Static)
        function useTemp(folder)
            setenv("TMP", folder);
            clear("tempdir");
        end
    end

    methods
        function target = junction(testCase)
            % tempdir/phasecont-aot as a junction to a folder of its own.
            target = testCase.Temp + filesep + "elsewhere";
            mkdir(target);
            link = testCase.Temp + filesep + "phasecont-aot";
            [status, out] = system("mklink /J """ + link + """ """ + target + """");
            testCase.assertEqual(status, 0, out);
            testCase.addTeardown(@() java.nio.file.Files.delete( ...
                java.io.File(char(link)).toPath()));
        end
    end

    methods (Test)
        function aJunctionIsRefused(testCase)
            testCase.junction();
            testCase.verifyError(@() phasecont.internal.aotCacheRoot(), ...
                "phasecont:aot:cacheFolder");
        end

        function theSweepLeavesWhatAJunctionPointsTo(testCase)
            % Junctions named like a staging folder and like a key.
            root = testCase.Temp + filesep + "root";
            mkdir(root);
            names = ["stage1" string(repmat('a', 1, 80)) + "_x"];
            later = posixtime(datetime("now", TimeZone = "UTC")) + 3 * 24 * 3600;
            kept = strings(1, 0);
            for name = names
                target = testCase.Temp + filesep + "outside" + numel(kept);
                mkdir(target);
                kept(end + 1) = fullfile(target, "pcaot_x." + mexext); %#ok<AGROW>
                writelines("keep", kept(end));
                link = root + filesep + name;
                [status, out] = system("mklink /J """ + link + """ """ + target + """");
                testCase.assertEqual(status, 0, out);
                testCase.addTeardown(@() java.nio.file.Files.delete( ...
                    java.io.File(char(link)).toPath()));
            end
            [~, report] = phasecont.internal.aotCacheTrim(root, 0, 0, strings(1, 0), ...
                @() later);
            testCase.verifyEqual(sort(report.Skipped), sort(names));
            testCase.verifyTrue(all(isfile(kept)));
        end

        function aJunctionIsALinkAndAFolderIsNot(testCase)
            target = testCase.junction();
            testCase.verifyTrue(phasecont.internal.isFolderLink( ...
                testCase.Temp + filesep + "phasecont-aot"));
            testCase.verifyFalse(phasecont.internal.isFolderLink(target));
            testCase.verifyFalse(phasecont.internal.isFolderLink( ...
                testCase.Temp + filesep + "not there"));
        end

        function anOwnFolderIsUsed(testCase)
            want = fullfile(string(tempdir), "phasecont-aot");
            testCase.verifyEqual(phasecont.internal.aotCacheRoot(), want);
            testCase.verifyTrue(isfolder(want));
            % A second call finds it there.
            testCase.verifyEqual(phasecont.internal.aotCacheRoot(), want);
        end

        function aModelRunsOnTheJitThenAndNothingIsBuiltThere(testCase)
            testCase.assumeTrue(phasecont.internal.hasGateway(), "pckern is not built");
            target = testCase.junction();
            source = "x'=-x" + newline + "done" + newline;
            m = testCase.verifyWarning(@() phasecont.Model.fromSource(source, ...
                Evaluator = "aot"), "phasecont:aot:compile");
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.Evaluator, "jit");
            testCase.verifyEqual(m.rhs(2), -2);
            testCase.verifyNumElements(dir(target), 2);
        end
    end
end
