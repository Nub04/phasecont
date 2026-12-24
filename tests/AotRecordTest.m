classdef AotRecordTest < matlab.unittest.TestCase
    % A cached AOT library is reused only when it matches the record of its
    % size and SHA-256. A cut off, damaged or unrecorded one is built again,
    % since loading a cut off library can end the MATLAB process.

    properties
        Model
        Lib
        Good
        Record
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.assumeNotEmpty( ...
                mex.getCompilerConfigurations("C", "Selected"), ...
                "no mex C compiler is selected (run mex -setup C)");
        end
    end

    methods (TestMethodSetup)
        function buildOne(testCase)
            % A library of its own for each test, so no other test has it
            % loaded.
            clear aotCompileBudget
            testCase.addTeardown(@() clear("aotCompileBudget"));
            testCase.addTeardown(@() phasecont.internal.aotHook([]));
            tag = "/* record-" + string(java.util.UUID.randomUUID()) + " */";
            phasecont.internal.aotHook(@(text) text + newline + tag + newline);
            testCase.Model = phasecont.Model.fromSource("par a=1" + newline + ...
                "x'=-a*x" + newline + "done" + newline);
            testCase.Lib = phasecont.internal.aotBuild(testCase.Model.Id);
            folder = fileparts(testCase.Lib);
            testCase.addTeardown(@() testCase.removeFolder(folder));
            testCase.Record = fullfile(folder, "library.sha256");
            testCase.Good = testCase.bytes(testCase.Lib);
        end
    end

    methods (Static)
        function b = bytes(file)
            fid = fopen(file, "r");
            b = fread(fid, Inf, "*uint8");
            fclose(fid);
        end

        function removeFolder(folder)
            [~, ~] = rmdir(folder, "s");
        end

        function put(file, b)
            fid = fopen(file, "w");
            fwrite(fid, b, "uint8");
            fclose(fid);
        end
    end

    methods
        function verifyRebuilt(testCase)
            lib = phasecont.internal.aotBuild(testCase.Model.Id);
            testCase.verifyEqual(lib, testCase.Lib);
            testCase.assertTrue(isfile(lib));
            testCase.verifyTrue(testCase.matchesRecord());
        end

        function tf = matchesRecord(testCase)
            b = testCase.bytes(testCase.Lib);
            md = java.security.MessageDigest.getInstance('SHA-256');
            md.update(typecast(b, "int8"));
            want = numel(b) + " " + ...
                sprintf("%02x", typecast(int8(md.digest()), "uint8"));
            tf = string(fileread(testCase.Record)) == want;
        end
    end

    methods (Test)
        function theRecordHoldsSizeAndDigest(testCase)
            testCase.verifyTrue(testCase.matchesRecord());
        end

        function aCutOffLibraryIsBuiltAgain(testCase)
            testCase.put(testCase.Lib, testCase.Good(1:min(end, 4096)));
            testCase.verifyRebuilt();
            testCase.verifyGreaterThan(numel(testCase.bytes(testCase.Lib)), 4096);
        end

        function zeroedBytesOfTheSameSizeAreSeen(testCase)
            b = testCase.Good;
            b(floor(end/2):end) = 0;
            testCase.put(testCase.Lib, b);
            testCase.verifyRebuilt();
            testCase.verifyNotEqual(testCase.bytes(testCase.Lib), b);
        end

        function aLibraryWithoutARecordIsBuiltAgain(testCase)
            delete(testCase.Record);
            testCase.put(testCase.Lib, testCase.Good(1:100));
            testCase.verifyRebuilt();
        end

        function aDamagedRecordIsWrittenAgain(testCase)
            testCase.put(testCase.Record, zeros(70, 1, "uint8"));
            testCase.verifyRebuilt();
        end

        function aReadOnlyDamagedLibraryIsBuiltAgain(testCase)
            testCase.put(testCase.Lib, testCase.Good(1:min(end, 4096)));
            java.io.File(char(testCase.Lib)).setWritable(false);
            testCase.verifyRebuilt();
        end

        function aFolderThatCannotBeEvictedKeepsItsRecord(testCase)
            % A loaded library cannot be deleted on Windows. The trim must
            % then leave the whole folder, or the next run finds a library
            % without its record and cannot replace it.
            testCase.assumeTrue(ispc, "a loaded library can be deleted on Unix");
            root = string(tempname);
            mkdir(root);
            testCase.addTeardown(@() testCase.removeFolder(root));
            folder = fullfile(root, string(repmat('a', 1, 80)) + "_loaded");
            mkdir(folder);
            lib = fullfile(folder, "pcaot_loaded." + mexext);
            record = fullfile(folder, "library.sha256");
            testCase.put(lib, testCase.Good);
            testCase.put(record, testCase.bytes(testCase.Record));
            testCase.addTeardown(@() delete(testCase.Model));
            phasecont.internal.gateway("model_compile", testCase.Model.Id, ...
                jsonencode(struct("evaluator", "aot", "aot_lib", char(lib))));
            [fits, report] = phasecont.internal.aotCacheTrim(root, 1, 1, strings(1, 0));
            testCase.verifyFalse(fits);
            testCase.verifyEmpty(report.Evicted);
            testCase.verifyTrue(isfile(lib));
            testCase.verifyTrue(isfile(record));
        end

        function anIntactLibraryIsNotBuiltAgain(testCase)
            d1 = dir(testCase.Lib);
            pause(1.1);
            phasecont.internal.aotBuild(testCase.Model.Id);
            d2 = dir(testCase.Lib);
            testCase.verifyEqual(d2.datenum, d1.datenum);
        end

        function aDamagedLibraryNeverReachesTheLoader(testCase)
            testCase.put(testCase.Lib, testCase.Good(1:min(end, 4096)));
            m = testCase.verifyWarningFree(@() phasecont.Model.fromSource( ...
                "par a=1" + newline + "x'=-a*x" + newline + "done" + newline, ...
                Evaluator = "aot"));
            testCase.verifyEqual(m.Evaluator, "aot");
            testCase.verifyEqual(m.rhs(2), -2);
        end

        function theCheckTakesLittleTime(testCase)
            phasecont.internal.aotBuild(testCase.Model.Id);
            t = zeros(1, 20);
            for k = 1:numel(t)
                tic
                phasecont.internal.aotBuild(testCase.Model.Id);
                t(k) = toc;
            end
            a = zeros(1, 20);
            for k = 1:numel(a)
                tic
                testCase.matchesRecord();
                a(k) = toc;
            end
            big = tempname + ".bin";
            testCase.addTeardown(@() delete(big));
            testCase.put(big, uint8(randi([0 255], 4 * 1024^2, 1)));
            h = zeros(1, 5);
            for k = 1:numel(h)
                tic
                b = testCase.bytes(big);
                md = java.security.MessageDigest.getInstance('SHA-256');
                md.update(typecast(b, "int8"));
                md.digest();
                h(k) = toc;
            end
            fprintf("AOTTIME library %d bytes, cache hit %.2f ms, read and hash %.2f ms, 4 MiB %.1f ms\n", ...
                numel(testCase.Good), 1000 * median(t), 1000 * median(a), 1000 * median(h));
            testCase.verifyLessThan(median(a), 0.02);
        end
    end
end
